local Items = require("Shared.Registries.Items")
local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local FieldRock = require("Modules.CelestialObjects.Components").FieldRock
local Sight = require("Modules.Sights.Components").Sight
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Prospecting = require("Modules.Economy.Managers.Prospecting")

-- Design: doc/script/economy.md

---@class TradeOffer
---@field source Entity The station that asks for the item
---@field destination Entity The station that bids for it
---@field itemId integer
---@field buyPrice integer The source's best ask
---@field sellPrice integer The destination's best bid
---@field supply integer What the source asks at that price
---@field demand integer What the destination bids for in all
---@field contract table|nil A Supply project's haul contract on the route's destination and item: { project, data, fee }

---@class OreBuyer
---@field station Entity A station that bids for the ore, or an industry ship that takes it
---@field itemId integer
---@field sellPrice integer
---@field demand integer
---@field useRate number What the station's production uses of the item per simulated second
---@field contract table|nil A Mine method's contract on it

---@class MiningOffer: OreBuyer
---@field rock { id: integer } The rock's entity, or a belt's or ring's rock by its number (`RockSite.id`)
---@field left integer What the rock holds

---@class PatrolOffer
---@field station Entity The station to patrol at (a Secure or Guard project's)
---@field threat number
---@field payout number What a patrol of `duration` earns
---@field duration number Seconds
---@field slots integer How many ships its threat calls for
---@field standing boolean|nil A Guard project's standing guards
---@field contract table The project contract it is: { project, data, contract }

---@class SweepOffer A security job at a danger hotspot, posted by a Secure project of whom it hurt,
---or an escort of a laden ship through danger, by the ship's Escort project
---@field spot DangerHotspot|nil The hotspot (a sweep or a defense)
---@field ward Entity|nil The ship to escort (an escort)
---@field faction Entity|nil
---@field defense boolean An attacker was seen there just now: the job is to go to it at once
---@field payout number
---@field duration number Seconds
---@field slots integer
---@field contract table The project contract it is: { project, data, contract }

---@class SaleBid
---@field station Entity
---@field itemId integer
---@field price integer
---@field demand integer

---The work a star system offers, gathered every `refreshS` seconds instead of by every agent on every
---decision: trade routes (an item asked for at one station for less than another bids, with the fee
---of a Supply project's haul contract on it), mining runs (a rock's item bid for at a station), the
---bids an agent with cargo can sell to, salvage, and security: the patrols, guards, sweeps, defenses
---and escorts that Secure, Guard and Escort projects post as contracts (doc/script/projects.md), each
---offer with its contract. Agents take work from it and weigh it by their own place, hold and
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
    ---@type table<integer, OreBuyer[]> Ore -> who a mining run can sell it to
    self.oreBuyers = {}
    ---@type table<integer, SaleBid[]> Item id -> the stations that bid for it
    self.bids = {}
    ---@type table<integer, boolean> Item id -> whether a station sells it
    self.sold = {}
    ---@type PatrolOffer[]
    self.patrols = {}
    self.security = {}
    self.sweeps = {}
    -- A rescue: how many captains may answer one call, and the seconds they reckon it takes.
    self.rescueSlots = 2
    self.rescueS = 90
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
    local asks, bids, sold = {}, {}, {}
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
                sold[itemId] = true
            end
            if quote.bestBid then
                bids[itemId] = bids[itemId] or {}
                table.insert(bids[itemId], { station = station, itemId = itemId, price = quote.bestBid, demand = quote.demand })
            end
        end
    end

    -- An industry ship at work on a rock takes that ore from other miners too (`OnboardRefining`): a
    -- buyer of it, at its feed price, for the room it has left. Not an order on a market: the ore is
    -- handed over in space and paid by its owner.
    local refiners = {}
    for ship, refinery in Registry:iterEntities(Economy.OnboardRefinery) do
        if refinery.feeding and Registry:hasEntity(ship) then refiners[#refiners + 1] = { ship = ship, refinery = refinery } end
    end
    table.sort(refiners, function(x, y) return x.ship.id < y.ship.id end)
    for _, entry in ipairs(refiners) do
        local ship, refinery = entry.ship, entry.refinery
        local ore = refinery.feeding
        if refinery.feedRoom > 0 and refinery.feedPrice > 0 then
            bids[ore] = bids[ore] or {}
            table.insert(bids[ore], { station = ship, itemId = ore, price = math.floor(refinery.feedPrice),
                demand = refinery.feedRoom, feed = true })
        end
    end

    local trades = {}
    -- Supply projects' haul contracts: a fee a unit delivered to a station's bid, out of their escrow.
    local contracts = require("Modules.Projects.Managers.ProjectMethods").contracts("haul")
    for _, ask in ipairs(asks) do
        for _, bid in ipairs(bids[ask.itemId] or {}) do
            local contract = contracts[bid.station.id .. ":" .. ask.itemId]
            -- A contract kept to routes from one station (Produce: the owner's) pays on those only;
            -- one for mining runs (Mine) on none.
            local terms = contract and contract.data.contract
            if terms and ((terms.from and terms.from ~= ask.station.id) or terms.mine) then contract = nil end
            local contractFee = contract and contract.fee or 0
            -- An industry ship takes ore from miners only, not from haulers that buy it.
            if not bid.feed and bid.station.id ~= ask.station.id and bid.price + contractFee > ask.price then
                trades[#trades + 1] = {
                    source = ask.station, destination = bid.station, itemId = ask.itemId,
                    buyPrice = ask.price, sellPrice = bid.price, supply = ask.supply, demand = bid.demand,
                    contract = contract,
                }
            end
        end
    end

    -- Who buys each ore.
    local oreBuyers = {}
    for _, itemId in ipairs(Prospecting.ores()) do
        for _, bid in ipairs(bids[itemId] or {}) do
            local production = not bid.feed and bid.station:get(Economy.Production)
            local useRate = production and production:getRates()[itemId] or 0
            -- A Mine method's contract pays its fee on mining runs to the station.
            local contract = (not bid.feed and contracts[bid.station.id .. ":" .. itemId]) or nil
            if contract and not contract.data.contract.mine then contract = nil end
            oreBuyers[itemId] = oreBuyers[itemId] or {}
            table.insert(oreBuyers[itemId], { station = bid.station, itemId = itemId, sellPrice = bid.price,
                demand = bid.demand, useRate = useRate, contract = contract })
        end
    end

    -- Mining: the rocks of the ore fields, and of the belts' and rings' those a faction has found. A big sight's ore
    -- is far from everything: nobody is sent there.
    local mining = {}
    local function offerRock(rock, itemId, left)
        for _, buyer in ipairs(left > 0 and oreBuyers[itemId] or {}) do
            mining[#mining + 1] = {
                rock = rock, station = buyer.station, itemId = itemId, sellPrice = buyer.sellPrice,
                left = left, demand = buyer.demand, useRate = buyer.useRate, contract = buyer.contract,
            }
        end
    end
    for rock, _, item, quantity in Registry:iterEntities(Economy.Yield, Economy.Item, Economy.Quantity) do
        if not rock:get(FieldRock) and not rock:get(Sight) then
            offerRock(rock, item:getItem(), quantity:getQuantity())
        end
    end
    for _, found in ipairs(Prospecting.foundInBands()) do offerRock(found.site, found.itemId, found.units) end
    self.oreBuyers = oreBuyers

    -- Salvage: what is left in wrecks (the scrap of their hulls, the cargo they carried and the parts
    -- that came through), for the stations that bid for it.
    local salvage = {}
    local Salvage = require("Modules.Salvage.Components")
    local scrapId = Items.Waste.Scrap.id
    local function offerSalvage(wreck, itemId, left)
        if left <= 0 then return end
        for _, bid in ipairs(bids[itemId] or {}) do
            if not bid.feed then
                salvage[#salvage + 1] = {
                    wreck = wreck, station = bid.station, itemId = itemId, sellPrice = bid.price, left = left,
                    demand = bid.demand,
                }
            end
        end
    end
    for wreck, data in Registry:iterEntities(Salvage.Wreck) do
        offerSalvage(wreck, scrapId, math.floor(data:getScrap()))
        for itemId, quantity in pairs(data:getCargo()) do offerSalvage(wreck, itemId, quantity) end
    end

    -- Security: the contracts of Secure, Guard, Escort and Rescue projects (`SecurityProjectSystem` and
    -- `RescueProjectSystem` open them).
    local patrols, sweeps = {}, {}
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local Entity = require("Core.ECS.Entity")
    local security = require("Modules.Projects.Managers.ProjectMethods").securityContracts()
    local keys = {}
    for key in pairs(security) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local entry = security[key]
        local c = entry.contract
        local owner = Entity(entry.data.ownerId)
        local faction = Registry:hasEntity(owner) and FactionManager:factionOf(owner) or nil
        if c.kind == "patrol" then
            local station = Entity(c.station)
            if Registry:hasEntity(station) then
                patrols[#patrols + 1] = {
                    station = station, threat = threats:threatOf(station), payout = c.payout, duration = c.duration,
                    slots = c.slots, standing = c.standing, contract = entry,
                }
            end
        elseif c.kind == "sweep" then
            local spot = threats:getHotspot(c.spot)
            faction = faction or (spot and spot.faction)
            if spot and faction and Registry:hasEntity(faction) then
                sweeps[#sweeps + 1] = {
                    spot = spot, faction = faction, defense = c.defense, payout = c.payout, duration = c.duration,
                    slots = c.slots, contract = entry,
                }
            end
        elseif c.kind == "escort" or c.kind == "rescue" then
            local ward, rescue = Entity(c.ward), c.kind == "rescue"
            if Registry:hasEntity(ward) then
                sweeps[#sweeps + 1] = {
                    ward = ward, faction = FactionManager:factionOf(ward), payout = c.payout,
                    duration = c.duration or self.rescueS, slots = rescue and self.rescueSlots or 1, rescue = rescue,
                    contract = entry,
                }
            end
        end
    end
    self.security = security

    self.trades, self.mining, self.bids, self.patrols, self.salvage = trades, mining, bids, patrols, salvage
    self.sweeps, self.sold = sweeps, sold
    self.profiler:stop()
end

---The security contract whose jobs claim `key` (`patrol:<station>`, `sweep:<spot or ward>`) as last
---posted: `{ project, data, contract }`, or nil.
---@param key string
---@return table|nil
function JobBoardSystem:securityContract(key)
    return self.security and self.security[key] or nil
end

---@return TradeOffer[]
function JobBoardSystem:getTrades()
    return self.trades
end

---@return MiningOffer[]
function JobBoardSystem:getMining()
    return self.mining
end

---Who a mining run can sell each ore to.
---@return table<integer, OreBuyer[]>
function JobBoardSystem:getOreBuyers()
    return self.oreBuyers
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

---Whether a station of the system sells the item.
---@param itemId integer
---@return boolean
function JobBoardSystem:isSold(itemId)
    return self.sold[itemId] == true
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
            local fee = offer.contract and offer.contract.fee or 0
            local value = math.max(0, open) * (offer.sellPrice + fee - offer.buyPrice)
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

---The largest load one trade job still offers after the claims on it (its open quantity's mass): what a
---hold bought for the work would carry on the best of them (`SpawnerSystem:upkeepFleets`).
---@param claimed fun(key: string): integer The agent system's claims
---@return number mass
function JobBoardSystem:largestTradeLoad(claimed)
    local largest = 0
    for _, offer in ipairs(self.trades) do
        local key = offer.source.id .. ":" .. offer.itemId
        local open = math.min(offer.supply - claimed("ask:" .. key),
            offer.demand - claimed("bid:" .. offer.destination.id .. ":" .. offer.itemId))
        local definition = Items:getDefinition(offer.itemId)
        largest = math.max(largest, math.max(0, open) * (definition and definition.mass or 0))
    end
    return largest
end

---The largest load of a material an industry ship could refine for one bid, after the claims on it (the
---bid's open quantity's mass), counting only materials whose ore the fields hold: what a faction would
---buy one for (`SpawnerSystem:upkeepFleets`).
---@param claimed fun(key: string): integer The agent system's claims
---@return number mass
function JobBoardSystem:largestRefineLoad(claimed)
    local OnboardRecipes = require("Shared.Economy.OnboardRecipes")
    local mined = {}
    for _, offer in ipairs(self.mining) do mined[offer.itemId] = true end
    local largest = 0
    for ore in pairs(mined) do
        local recipe = OnboardRecipes.forOre(ore)
        local definition = recipe and Items:getDefinition(recipe.output)
        for _, bid in ipairs(recipe and self.bids[recipe.output] or {}) do
            local open = bid.demand - claimed("bid:" .. bid.station.id .. ":" .. recipe.output)
            largest = math.max(largest, math.max(0, open) * (definition and definition.mass or 0))
        end
    end
    return largest
end

return JobBoardSystem()
