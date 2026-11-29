local Items = require("Shared.Registries.Items")
local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local AccountManager = require("Modules.Economy.Managers.AccountManager")

-- Design: doc/script/economy.md

---@class TradeOffer
---@field source Entity The station that asks for the item
---@field destination Entity The station that bids for it
---@field itemId integer
---@field buyPrice integer The source's best ask
---@field sellPrice integer The destination's best bid
---@field supply integer What the source asks at that price
---@field demand integer What the destination bids for in all
---@field fee integer What the destination pays a unit delivered on top, under a freight contract, on a route
---@field contract table|nil A Supply project's haul contract on the route's destination and item: { project, data, fee }
---the spread alone doesn't pay (0: none)

---@class MiningOffer
---@field rock Entity
---@field station Entity A station that bids for the rock's item
---@field itemId integer
---@field sellPrice integer
---@field left integer What the rock holds
---@field demand integer What the station bids for in all
---@field useRate number What the station's production uses of the item per simulated second

---@class PatrolOffer
---@field station Entity A threatened station, which pays for its security
---@field threat number
---@field payout number What a patrol of `duration` earns
---@field duration number Seconds
---@field slots integer How many ships its threat calls for

---@class SweepOffer A security job at a danger hotspot, paid by the faction it hurt, or an escort
---of a laden ship through danger, paid by the ship's owner
---@field spot DangerHotspot|nil The hotspot (a sweep or a defense)
---@field ward Entity|nil The ship to escort (an escort)
---@field faction Entity|nil
---@field defense boolean An attacker was seen there just now: the job is to go to it at once
---@field payout number
---@field duration number Seconds
---@field slots integer

---@class SaleBid
---@field station Entity
---@field itemId integer
---@field price integer
---@field demand integer
---@field fee integer The station's freight fee a unit delivered (0: none)

---The work a star system offers, gathered every `refreshS` seconds instead of by every agent on every
---decision: trade routes (an item asked for at one station for less than another bids, with its freight
---fee: `MarketMakerSystem` contracts), mining runs
---(a rock's item bid for at a station), the bids an agent with cargo can sell to, and security: a
---patrol at each station whose threat (`ThreatSystem`) is at least `minThreat`, paid by the station
---by its threat. Agents take work from it and weigh it by their own place, hold and
---credits; what they plan to take they claim with the agent system, so `unfilledValue` is what is
---left. Runs at PreSim.
---@class JobBoardSystem
local JobBoardSystem = Class("JobBoardSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function JobBoardSystem:registerVars()
    self.profiler = QuickProfiler("JobBoardSystem", false, false)
    self.refreshS = 2
    self.nextRefreshAt = 0
    ---@type TradeOffer[]
    self.trades = {}
    ---@type MiningOffer[]
    self.mining = {}
    ---@type table<integer, SaleBid[]> Item id -> the stations that bid for it
    self.bids = {}
    ---@type PatrolOffer[]
    self.patrols = {}
    -- Security: a station posts a patrol from this threat, paying `payPerThreat` a threat (at most
    -- `maxPayout`) for `patrolS` seconds, and wants a ship for each `threatPerSlot` of its threat.
    self.minThreat = 1
    self.payPerThreat = 250
    self.maxPayout = 3000
    self.patrolS = 150
    self.threatPerSlot = 3
    -- A station spends at most this share of what it earns (`AccountManager:earningRate`) on
    -- security: a patrol pays no more than the share of its earnings over the patrol, split over the
    -- patrols it posts. A station that earns little can afford little protection.
    self.securityShare = 0.25
    -- Danger beyond the stations (`ThreatSystem` hotspots), paid by the faction it hurt: a **defense**
    -- job while an attacker was seen within `defenseWindowS` (short and well paid), else a **sweep**
    -- of a hotspot whose danger is `sweepDanger` or more. Each pays by the danger, at most its maximum
    -- and `sweepBudgetShare` of the faction's treasury.
    self.defenseWindowS = 30
    self.defenseS, self.defensePerDanger, self.defenseMax = 60, 500, 2500
    self.sweepDanger = 1
    self.sweepS, self.sweepPerDanger, self.sweepMax = 150, 250, 1500
    self.sweepBudgetShare = 0.02
    -- A standing guard: each faction's most earning station posts a guard job for its faction's own
    -- fighters while it posts no patrol of its own (its fleet then protects it unhired), for
    -- `guardSlots` ships, paying `guardPayout`.
    self.guardSlots = 2
    self.guardPayout = 50
    -- Escorts: an unarmed ship carrying cargo to its buyer through `escortDanger` or more (the
    -- hotspots its way passes) hires one escort, paying `escortShare` of the cargo's value per unit
    -- of danger (danger counted up to 3), at most `escortMax` and `escortBudgetShare` of its owner's
    -- balance, when that comes to `escortMinPayout` or more. `escortS` is the job's expected length.
    self.escortDanger = 0.5
    self.escortShare = 0.15
    self.escortMax = 1500
    self.escortBudgetShare = 0.05
    self.escortMinPayout = 50
    self.escortS = 120
    ---@type SweepOffer[]
    self.sweeps = {}
end

function JobBoardSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function JobBoardSystem:onPreSim(e)
    local now = MarketplaceSystem:now()
    if now >= self.nextRefreshAt then
        self:refresh()
        self.nextRefreshAt = now + self.refreshS
    end
end

---@return Entity[] stations The entities with a market and a body
local function markets()
    local stations = {}
    for entity in Registry:view(Economy.Marketplace) do
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then stations[#stations + 1] = entity end
    end
    table.sort(stations, function(a, b) return a.id < b.id end)
    return stations
end

---Gathers the offers again from the markets' books.
function JobBoardSystem:refresh()
    self.profiler:start()
    local stations = markets()
    local asks, bids = {}, {}
    for _, station in ipairs(stations) do
        local market = station:get(Economy.Marketplace)
        local items = {}
        for _, set in ipairs({ market:getAsks(), market:getBids() }) do
            for _, order in ipairs(set) do
                if Registry:hasEntity(order) then items[order:get(Economy.Item):getItem()] = true end
            end
        end
        for itemId in pairs(items) do
            local quote = MarketplaceSystem:quote(station, itemId)
            if quote.bestAsk then
                asks[#asks + 1] = { station = station, itemId = itemId, price = quote.bestAsk, supply = quote.askQuantity }
            end
            if quote.bestBid then
                local maker = station:get(Economy.MarketMaker)
                local fee = maker and maker:getFreightFees()[itemId] or 0
                bids[itemId] = bids[itemId] or {}
                table.insert(bids[itemId], { station = station, itemId = itemId, price = quote.bestBid, demand = quote.demand, fee = fee })
            end
        end
    end

    local trades = {}
    -- Supply projects' haul contracts: a fee a unit delivered to a station's bid, out of their escrow.
    local contracts = require("Modules.Projects.Managers.ProjectMethods").contracts("haul")
    for _, ask in ipairs(asks) do
        for _, bid in ipairs(bids[ask.itemId] or {}) do
            -- The fee is for freight the market wouldn't move: only a route without a margin carries it.
            local fee = bid.price > ask.price and 0 or bid.fee
            local contract = contracts[bid.station.id .. ":" .. ask.itemId]
            local contractFee = contract and contract.fee or 0
            if bid.station.id ~= ask.station.id and bid.price + fee + contractFee > ask.price then
                trades[#trades + 1] = {
                    source = ask.station, destination = bid.station, itemId = ask.itemId,
                    buyPrice = ask.price, sellPrice = bid.price, supply = ask.supply, demand = bid.demand, fee = fee,
                    contract = contract,
                }
            end
        end
    end

    local mining = {}
    for rock, _, item, quantity in Registry:iterEntities(Economy.Yield, Economy.Item, Economy.Quantity) do
        local left = quantity:getQuantity()
        if left > 0 then
            for _, bid in ipairs(bids[item:getItem()] or {}) do
                local production = bid.station:get(Economy.Production)
                local useRate = production and production:getRates()[item:getItem()] or 0
                mining[#mining + 1] = {
                    rock = rock, station = bid.station, itemId = item:getItem(), sellPrice = bid.price,
                    left = left, demand = bid.demand, useRate = useRate,
                }
            end
        end
    end

    -- Salvage: the scrap left in wrecks, for the stations that bid for scrap.
    local salvage = {}
    local Salvage = require("Modules.Salvage.Components")
    local scrapId = Items.Waste.Scrap.id
    for wreck, data in Registry:iterEntities(Salvage.Wreck) do
        local left = math.floor(data:getScrap())
        if left > 0 then
            for _, bid in ipairs(bids[scrapId] or {}) do
                salvage[#salvage + 1] = {
                    wreck = wreck, station = bid.station, itemId = scrapId, sellPrice = bid.price, left = left, demand = bid.demand,
                }
            end
        end
    end

    local patrols = {}
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    for _, station in ipairs(stations) do
        local threat = threats:threatOf(station)
        if threat >= self.minThreat then
            local slots = math.max(1, math.ceil(threat / self.threatPerSlot))
            local budget = self.securityShare * AccountManager:earningRate(station) * self.patrolS / slots
            local payout = math.floor(math.min(self.maxPayout, threat * self.payPerThreat, budget))
            if payout > 0 then
                patrols[#patrols + 1] = {
                    station = station, threat = threat, payout = payout, duration = self.patrolS, slots = slots,
                }
            end
        end
    end

    -- The standing guards.
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local posted, best = {}, {}
    for _, offer in ipairs(patrols) do posted[offer.station.id] = true end
    for _, station in ipairs(stations) do
        local faction = FactionManager:factionOf(station)
        if faction and not FactionManager:isMarauders(faction) then
            local rate = AccountManager:earningRate(station)
            if not best[faction.id] or rate > best[faction.id].rate then best[faction.id] = { station = station, rate = rate } end
        end
    end
    for _, entry in pairs(best) do
        if not posted[entry.station.id] then
            patrols[#patrols + 1] = {
                station = entry.station, threat = 0, payout = self.guardPayout, duration = self.patrolS,
                slots = self.guardSlots, standing = true,
            }
        end
    end

    local sweeps = {}
    local now = MarketplaceSystem:now()
    for _, spot in ipairs(threats:getHotspots()) do
        local faction, payer = spot.faction, spot.payer
        if faction and Registry:hasEntity(faction) and payer and Registry:hasEntity(payer)
            and spot.danger >= self.sweepDanger then
            local last = threats:lastAttacker(spot)
            local defense = last ~= nil and now - last.at <= self.defenseWindowS
            local perDanger, maxPay = self.sweepPerDanger, self.sweepMax
            if defense then perDanger, maxPay = self.defensePerDanger, self.defenseMax end
            local budget = AccountManager:balanceOf(payer) * self.sweepBudgetShare
            local payout = math.floor(math.min(maxPay, spot.danger * perDanger, budget))
            if payout > 0 then
                sweeps[#sweeps + 1] = {
                    spot = spot, faction = faction, defense = defense, payout = payout,
                    duration = defense and self.defenseS or self.sweepS,
                    slots = math.max(1, math.ceil(spot.danger / self.threatPerSlot)),
                }
            end
        end
    end

    self:postEscorts(sweeps, threats)

    self.trades, self.mining, self.bids, self.patrols, self.salvage = trades, mining, bids, patrols, salvage
    self.sweeps = sweeps
    self.profiler:stop()
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return body and body:getPos() or nil
end

---Adds an escort offer for each unarmed ship that carries, or is loading, cargo to sell through
---danger: posted while it still loads or leaves port, so an escort can meet it there.
---@param offers SweepOffer[]
---@param threats ThreatSystem
function JobBoardSystem:postEscorts(offers, threats)
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local WeaponControl = require("Modules.Constructs.Components").WeaponControl
    local Entity = require("Core.ECS.Entity")
    local EconomyAgentSystem = require("Modules.Economy.Systems.EconomyAgentSystem")
    for commander, agent in Registry:iterEntities(Economy.EconomyAgent) do
        local job = agent.job
        local ship = job and job.sellPrice and job.destination and PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and not ship:get(WeaponControl) and EconomyAgentSystem:escortable(ship, agent) then
            local buyer = job.destination and Entity(job.destination)
            local from, to = positionOf(ship), buyer and Registry:hasEntity(buyer) and positionOf(buyer)
            local danger = from and to and threats:dangerAlong(from, to) or 0
            if danger >= self.escortDanger then
                local value = (job.quantity or 0) * (job.sellPrice or 0)
                local payout = math.floor(math.min(self.escortMax, value * self.escortShare * math.min(danger, 3),
                    AccountManager:balanceOf(ship) * self.escortBudgetShare))
                if payout >= self.escortMinPayout then
                    offers[#offers + 1] = {
                        ward = ship, faction = FactionManager:factionOf(ship), payout = payout,
                        duration = self.escortS, slots = 1,
                    }
                end
            end
        end
    end
end

---@return TradeOffer[]
function JobBoardSystem:getTrades()
    return self.trades
end

---@return MiningOffer[]
function JobBoardSystem:getMining()
    return self.mining
end

---@return table[] The scrap in wrecks and the stations that bid for it
function JobBoardSystem:getSalvage()
    return self.salvage or {}
end

---@return PatrolOffer[]
function JobBoardSystem:getPatrols()
    return self.patrols
end

---@return SweepOffer[]
function JobBoardSystem:getSweeps()
    return self.sweeps
end

---How many unarmed agents (haulers, miners) of factions hostile to `faction` there are: a raider's prey.
---@param faction Entity
---@return integer
function JobBoardSystem:countRaidTargets(faction)
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local WeaponControl = require("Modules.Constructs.Components").WeaponControl
    local count = 0
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship and not ship:get(WeaponControl) and FactionManager:isHostile(faction, FactionManager:factionOf(ship)) then
            count = count + 1
        end
    end
    return count
end

---@param itemId integer
---@return SaleBid[]
function JobBoardSystem:getBids(itemId)
    return self.bids[itemId] or {}
end

---The value of the work nobody has claimed: a trade route's margin, a mining run's sale price, times
---the quantity left of it after the claims. A route counts its best lot once per source and item.
---@param kind "trade"|"mining"|"patrol"
---@param claimed fun(key: string): integer The agent system's claims
---@return number credits
function JobBoardSystem:unfilledValue(kind, claimed)
    local total, seen = 0, {}
    if kind == "trade" then
        for _, offer in ipairs(self.trades) do
            local key = offer.source.id .. ":" .. offer.itemId
            local open = math.min(offer.supply - claimed("ask:" .. key), offer.demand - claimed("bid:" .. offer.destination.id .. ":" .. offer.itemId))
            local value = math.max(0, open) * (offer.sellPrice + offer.fee - offer.buyPrice)
            seen[key] = math.max(seen[key] or 0, value)
        end
    elseif kind == "patrol" then
        for _, offer in ipairs(self.patrols) do
            -- A standing guard is the defense fleet's: it calls for no hired ship.
            if not offer.standing then
                local open = offer.slots - claimed("patrol:" .. offer.station.id)
                seen[offer.station.id] = math.max(0, open) * offer.payout
            end
        end
        for _, offer in ipairs(self.sweeps) do
            local id = offer.spot and offer.spot.id or offer.ward.id
            local open = offer.slots - claimed("sweep:" .. id)
            seen[id] = math.max(0, open) * offer.payout
        end
    else
        for _, offer in ipairs(self.mining) do
            local key = offer.station.id .. ":" .. offer.itemId
            local open = math.min(offer.left - claimed("rock:" .. offer.rock.id .. ":" .. offer.itemId), offer.demand - claimed("bid:" .. key))
            seen[key] = math.max(seen[key] or 0, math.max(0, open) * offer.sellPrice)
        end
    end
    for _, value in pairs(seen) do total = total + value end
    return total
end

return JobBoardSystem()
