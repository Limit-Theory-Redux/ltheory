local Action = require("Modules.NPC.Actions.Action")
local Actions = require("Modules.NPC.Actions")
local Factions = require("Modules.NPC.Factions")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local EconomyComponents = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
local OreData = require("Shared.Data.OreData")
local Productions = require("Shared.Registries.Productions")
local LunarOps = require("Modules.Economy.Managers.LunarOps")
local Loaded = require("Shared.Helpers.Loaded")
local Logistics = require("Modules.Economy.Managers.Logistics")

--- Autonomous in-system job runner for player-hired industrial & economic crew:
---   * `miner`     -- mines asteroid rocks, then deposits ore into home hangar
---                    (`Deposit`, auto-selling overflow) or sells for credits (`Sell`).
---   * `trader`    -- runs profitable inter-station arbitrage (`Sell`) or buys
---                    missing factory inputs into home hangar (`Deposit`).
---   * `worker`    -- flies to home station, docks to provide +1 Workforce hand
---                    for a full shift, briefly undocks, and resumes.
---   * `harvester` -- flies to Salvage Sites or Gas/Radiation Resource Zones
---                    (or belt fallback), harvests tier-appropriate salvage/gas,
---                    and deposits at home hangar or sells for credits.
---   * `lunar`     -- holds its post anchored off a moon (Meridian:lunarPost);
---                    its minerals are shuttled home in the background.
---
--- All player workers watch for nearby pirates and flee (while broadcasting
--- distress so nearby security / player guards can respond).

local SCAN_INTERVAL = 0.5

local HARVEST_POOL_BY_TIER = {
    [0] = { "Hull Scrap", "Nitrogen", "Helium" },
    [1] = { "Hull Scrap", "Salvaged Electronics", "Nitrogen", "Helium" },
    [2] = { "Hull Scrap", "Salvaged Electronics", "Nitrogen", "Helium", "Encrypted Field Array" },
    [3] = { "Salvaged Electronics", "Encrypted Field Array", "Proton Condensate", "Xenon Gas", "Radioactive Isotopes" },
    [4] = { "Salvaged Electronics", "Proton Condensate", "Xenon Gas", "Fullerene Vapor", "Higgs Condensate" },
}

---@param ctx NpcSystem
---@return number
local function nowOf(ctx)
    return (ctx and ctx.game and ctx.game.simTime) or 0
end

---@param ctx NpcSystem
---@return number
local function systemHostility(ctx)
    if ctx and ctx.game and ctx.game.currentHostility then
        local _, idx = ctx.game:currentHostility()
        if idx ~= nil then return idx end
    end
    return 1
end

---@param ctx NpcSystem
---@param homeKey string|nil
---@return StationDock|nil
local function findHomeDock(ctx, homeKey)
    if not homeKey or not ctx or not ctx.places then return nil end
    for _, dock in ipairs(ctx.places.docks or {}) do
        if dock.key == homeKey and dock.entity and dock.entity:isValid() then
            return dock
        end
    end
    return nil
end

---@param npc NpcRecord
---@return NpcCargo
local function ensureCargo(npc)
    if not npc.cargo then
        local stats = npc.pilot and npc.pilot.stats
        local cap = (stats and (stats.cargo or stats.cargoCapacity)) or 32
        npc.cargo = { capacity = cap, count = 0 }
    end
    return npc.cargo
end

---@param station Entity|nil
---@param itemId integer
---@param isOutpost PlayerStation|false|nil the dock's outpost: priced as an import
---@return integer
local function itemUnitPrice(station, itemId, isOutpost)
    if station and station:isValid() and not isOutpost then
        local p = StationTradeSystem:basePrice(station, itemId)
        if p and p > 0 then return math.max(1, math.floor(p + 0.5)) end
    end
    local def = Items:getDefinition(itemId)
    return math.max(1, math.floor((def and def.startEquilibriumPrice) or 20))
end

---@param hostility number
---@param seed number
---@return ItemDefinition|nil
local function pickTierHarvest(hostility, seed)
    local h = math.max(0, math.min(4, math.floor(hostility or 1)))
    local names = HARVEST_POOL_BY_TIER[h] or HARVEST_POOL_BY_TIER[1]
    for offset = 0, #names - 1 do
        local name = names[((math.abs(math.floor(seed)) + offset) % #names) + 1]
        local def = Items:getByName(name)
        if def then return def end
    end
    return Items:getByName("Hull Scrap") or Items:getByName("Steel")
end

------------------------------------------------------------------------------
-- Atomic Worker Actions
------------------------------------------------------------------------------

--- Deposit or sell cargo aboard a hired miner/harvester at the docked station.
---@class (exact) PlayerDeliverCargo: NpcAction
---@field label string
local DeliverCargo = Subclass("PlayerDeliverCargo", Action, function(self, label)
    self.label = label or "Unloading cargo"
end)
function DeliverCargo:getName() return self.label end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function DeliverCargo:onUpdate(npc, ctx, _dt)
    local unit = npc.unit
    local cargo = ensureCargo(npc)
    local units = cargo.count or 0
    local itemId = cargo.itemId
    if unit and units > 0 and itemId then
        if unit.kind == PlayerForces.Kind.Miner then
            local bonus = Logistics:crewBonus(unit)
            if bonus > 0 then
                units = math.floor(units * (1 + bonus))
            end
        end
        local dock = npc.pilot and npc.pilot.docked
        local station = dock and dock.entity
        local unitPrice = itemUnitPrice(station, itemId, dock and dock.outpost)
        local def = Items:getDefinition(itemId)
        local itemName = (def and def.displayName) or cargo.item or "cargo"

        local now = nowOf(ctx)
        if unit.order == PlayerForces.Order.Deposit then
            local hangar = PlayerFactories:hangar(unit.homeKey)
            local added = hangar and hangar:add(itemId, units) or 0
            unit.delivered = (unit.delivered or 0) + added
            if added > 0 then
                PlayerForces.recordLedger(unit, now, "deposit",
                    string.format("Deposited %d %s into storage", added, itemName),
                    0, added, added * unitPrice)
            end
            local overflow = units - added
            if overflow > 0 then
                if station and station:isValid() and not (dock and dock.outpost) then
                    StationTradeSystem:deliver(station, itemId, overflow)
                end
                local cr = overflow * unitPrice
                PlayerWallet:add(cr, unit.name .. " overflow sale")
                unit.earned = (unit.earned or 0) + cr
                PlayerForces.recordLedger(unit, now, "sale",
                    string.format("Sold %d %s (overflow)", overflow, itemName), cr, overflow)
            end
            Log.Debug("PlayerWorker: %s deposited %d %s (%d overflow sold)", unit.name, added, itemName, overflow)
        else
            if station and station:isValid() and not (dock and dock.outpost) then
                StationTradeSystem:deliver(station, itemId, units)
                station.marketRefreshedAt = nil
            end
            local cr = units * unitPrice
            PlayerWallet:add(cr, unit.name .. " sales")
            unit.earned = (unit.earned or 0) + cr
            PlayerForces.recordLedger(unit, now, "sale",
                string.format("Sold %d %s", units, itemName), cr, units)
            Log.Debug("PlayerWorker: %s sold %d %s for %d cr", unit.name, units, itemName, cr)
        end

        unit.cycles = (unit.cycles or 0) + 1
        unit.lastTick = now
    end
    cargo.count = 0
    cargo.itemId = nil
    cargo.item = nil
    self:finish(npc)
end

--- Harvester collects salvage or gas at a target site/zone.
---@class (exact) PlayerCollectHarvest: NpcAction
---@field itemId integer
---@field itemName string
---@field units integer
local CollectHarvest = Subclass("PlayerCollectHarvest", Action, function(self, itemId, itemName, units)
    self.itemId = itemId
    self.itemName = itemName
    self.units = units
end)
function CollectHarvest:getName() return "Securing haul" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function CollectHarvest:onUpdate(npc, _ctx, _dt)
    local cargo = ensureCargo(npc)
    if self.itemId and self.units and self.units > 0 then
        local bonus = npc.unit and Logistics:crewBonus(npc.unit) or 0
        local boosted = math.floor(self.units * (1 + bonus))
        local take = math.min(boosted, cargo.capacity or boosted)
        cargo.itemId = self.itemId
        cargo.item = self.itemName
        cargo.count = take
    end
    self:finish(npc)
end

--- Hired trader buys missing factory inputs at an NPC station.
---@class (exact) PlayerBuySupply: NpcAction
---@field dock StationDock
---@field itemId integer
---@field qty integer
---@field itemName string
local BuySupply = Subclass("PlayerBuySupply", Action, function(self, dock, itemId, qty, itemName)
    self.dock = dock
    self.itemId = itemId
    self.qty = qty
    self.itemName = itemName
end)
function BuySupply:getName() return "Buying supplies" end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function BuySupply:onUpdate(npc, ctx, _dt)
    local unit = npc.unit
    local dock = self.dock
    local cargo = ensureCargo(npc)
    if unit and dock and dock.entity and dock.entity:isValid() and npc.pilot.docked == dock then
        local stockCmp = dock.entity:get(EconomyComponents.Stock)
        if stockCmp then
            local avail = stockCmp:count(self.itemId)
            local price = itemUnitPrice(dock.entity, self.itemId, nil)
            local affordable = math.floor(PlayerWallet:get() / math.max(1, price))
            local take = math.min(self.qty, avail, affordable)
            if take > 0 then
                local cost = take * price
                if PlayerWallet:remove(cost, unit.name .. " supply buy") then
                    local removed = stockCmp:remove(self.itemId, take)
                    if removed > 0 then
                        if removed < take then
                            PlayerWallet:add((take - removed) * price, unit.name .. " supply refund")
                        end
                        dock.entity.marketRefreshedAt = nil
                        cargo.itemId = self.itemId
                        cargo.item = self.itemName
                        cargo.count = removed
                        PlayerForces.recordLedger(unit, nowOf(ctx), "buy",
                            string.format("Bought %d %s for factory", removed, self.itemName or "goods"),
                            -removed * price, removed)
                        Log.Debug("PlayerWorker: %s bought %d %s for %d cr", unit.name, removed, self.itemName or "goods", removed * price)
                    else
                        PlayerWallet:add(cost, unit.name .. " supply refund")
                    end
                end
            end
        end
    end
    self:finish(npc)
end

--- Hired trader deposits purchased factory inputs into home hangar.
---@class (exact) PlayerDepositSupply: NpcAction
local DepositSupply = Subclass("PlayerDepositSupply", Action)
function DepositSupply:getName() return "Stocking storage" end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function DepositSupply:onUpdate(npc, ctx, _dt)
    local unit = npc.unit
    local cargo = ensureCargo(npc)
    local units = cargo.count or 0
    if unit and units > 0 and cargo.itemId then
        local now = nowOf(ctx)
        local dock = npc.pilot and npc.pilot.docked
        local unitPrice = itemUnitPrice(dock and dock.entity, cargo.itemId, dock and dock.outpost)
        local hangar = PlayerFactories:hangar(unit.homeKey)
        local added = hangar and hangar:add(cargo.itemId, units) or 0
        unit.delivered = (unit.delivered or 0) + added
        if added > 0 then
            PlayerForces.recordLedger(unit, now, "deposit",
                string.format("Stocked %d %s into storage", added, cargo.item or "goods"),
                0, added, added * unitPrice)
        end
        local overflow = units - added
        if overflow > 0 then
            local cr = overflow * unitPrice
            PlayerWallet:add(cr, unit.name .. " supply overflow")
            unit.earned = (unit.earned or 0) + cr
            PlayerForces.recordLedger(unit, now, "sale",
                string.format("Sold %d %s (overflow)", overflow, cargo.item or "goods"), cr, overflow)
        end
        unit.cycles = (unit.cycles or 0) + 1
        unit.lastTick = now
        Log.Debug("PlayerWorker: %s stocked %d %s into %s", unit.name, added, cargo.item or "goods", tostring(unit.homeKey))
    end
    cargo.count = 0
    cargo.itemId = nil
    cargo.item = nil
    self:finish(npc)
end

--- Hired trader loads arbitrage cargo from a source station (working capital
--- settled on delivery so traders keep earning even if the player wallet is low).
---@class (exact) PlayerTradeLoad: NpcAction
---@field dock StationDock
---@field itemId integer
---@field qty integer
---@field srcPrice number what it cost a unit
---@field itemName string
---@field srcLedger GalaxyLedger|nil optional offscreen neighbor ledger for fallback trade
local TradeLoad = Subclass("PlayerTradeLoad", Action, function(self, dock, itemId, qty, srcPrice, itemName, srcLedger)
    self.dock = dock
    self.itemId = itemId
    self.qty = qty
    self.srcPrice = srcPrice
    self.itemName = itemName
    self.srcLedger = srcLedger
end)
function TradeLoad:getName() return "Loading trade cargo" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function TradeLoad:onUpdate(npc, _ctx, _dt)
    local dock = self.dock
    local cargo = ensureCargo(npc)
    if dock and dock.entity and dock.entity:isValid() and npc.pilot.docked == dock then
        if self.srcLedger then
            local avail = math.floor(self.srcLedger.stock[self.itemId] or 0)
            local take = math.min(self.qty, avail)
            if take > 0 then
                self.srcLedger.stock[self.itemId] = math.max(0, (self.srcLedger.stock[self.itemId] or 0) - take)
                cargo.itemId = self.itemId
                cargo.item = self.itemName
                cargo.count = take
                cargo.buyPrice = self.srcPrice
            end
        else
            local stockCmp = dock.entity:get(EconomyComponents.Stock)
            if stockCmp then
                local avail = stockCmp:count(self.itemId)
                local take = math.min(self.qty, avail)
                if take > 0 then
                    local removed = stockCmp:remove(self.itemId, take)
                    if removed > 0 then
                        dock.entity.marketRefreshedAt = nil
                        cargo.itemId = self.itemId
                        cargo.item = self.itemName
                        cargo.count = removed
                        cargo.buyPrice = self.srcPrice
                    end
                end
            end
        end
    end
    self:finish(npc)
end

--- Hired trader delivers arbitrage cargo and credits net profit to PlayerWallet.
---@class (exact) PlayerTradeDeliver: NpcAction
---@field dock StationDock
---@field dstLedger GalaxyLedger|nil optional offscreen neighbor ledger for fallback trade
---@field sellPrice number|nil optional quoted destination price for fallback trade
local TradeDeliver = Subclass("PlayerTradeDeliver", Action, function(self, dock, dstLedger, sellPrice)
    self.dock = dock
    self.dstLedger = dstLedger
    self.sellPrice = sellPrice
end)
function TradeDeliver:getName() return "Selling trade cargo" end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function TradeDeliver:onUpdate(npc, ctx, _dt)
    local unit = npc.unit
    local dock = self.dock
    local cargo = ensureCargo(npc)
    local units = cargo.count or 0
    local itemId = cargo.itemId
    if unit and units > 0 and itemId and dock and dock.entity and dock.entity:isValid() and npc.pilot.docked == dock then
        local sellPrice = self.sellPrice or itemUnitPrice(dock.entity, itemId, dock.outpost)
        if self.dstLedger then
            self.dstLedger.stock[itemId] = (self.dstLedger.stock[itemId] or 0) + units
        elseif not dock.outpost then
            StationTradeSystem:deliver(dock.entity, itemId, units)
            dock.entity.marketRefreshedAt = nil
        end
        local buyPrice = cargo.buyPrice or math.floor(sellPrice * 0.85)
        local spread = math.max(1, sellPrice - buyPrice)
        local kc = PlayerForces.configOf(unit.kind)
        local maxProfit = (kc and kc.profitPerCycle --[[@as number|nil]]) or 2400
        local profit = math.max(1, math.min(math.floor(maxProfit), math.floor(spread * units)))
        local now = nowOf(ctx)
        PlayerWallet:add(profit, unit.name .. " trade profit")
        unit.earned = (unit.earned or 0) + profit
        unit.cycles = (unit.cycles or 0) + 1
        unit.lastTick = now
        PlayerForces.recordLedger(unit, now, "trade",
            string.format("Traded %d %s", units, cargo.item or "cargo"), profit, units)
        Log.Debug("PlayerWorker: %s earned %d cr trading %d %s", unit.name, profit, units, cargo.item or "cargo")
    end
    cargo.count = 0
    cargo.itemId = nil
    cargo.item = nil
    cargo.buyPrice = nil
    self:finish(npc)
end

--- Station Crew shift while docked at home station (NpcSystem:dock registers
--- `hiredWorker` on `WorkforceComponent`, providing +1 active hand).
---@class (exact) PlayerCrewShift: NpcAction
---@field seconds number
---@field left number
---@overload fun(self: PlayerCrewShift, seconds: number): PlayerCrewShift
---@overload fun(seconds: number): PlayerCrewShift
local CrewShift = Subclass("PlayerCrewShift", Action, function(self, seconds)
    self.seconds = seconds
    self.left = seconds
end)
function CrewShift:getName() return "Working station shift" end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param dt number
function CrewShift:onUpdate(npc, ctx, dt)
    if not npc.pilot.docked then
        self:finish(npc)
        return
    end
    self.left = self.left - dt
    if self.left <= 0 then
        local unit = npc.unit
        if unit then
            local now = nowOf(ctx)
            unit.cycles = (unit.cycles or 0) + 1
            unit.lastTick = now
            PlayerForces.recordLedger(unit, now, "shift", "Completed station shift (+1 hand)", 0)
        end
        self:finish(npc)
    end
end

------------------------------------------------------------------------------
-- Route / Target Pickers
------------------------------------------------------------------------------

--- Buying a leased line's input at the cheapest station, for home.
---@class (exact) PlayerSupplyRun
---@field srcDock StationDock
---@field homeDock StationDock
---@field itemId integer
---@field itemName string
---@field qty integer

--- A trade between two of the system's stations (or a bounded outpost /
--- adjacent-system fallback when fewer than two NPC stations exist).
---@class (exact) PlayerProfitRun
---@field srcDock StationDock
---@field dstDock StationDock
---@field itemId integer
---@field itemName string
---@field srcPrice number
---@field dstPrice number
---@field srcUnits integer
---@field score number
---@field qty integer|nil set once picked
---@field fallback boolean|nil
---@field srcLedger GalaxyLedger|nil
---@field dstLedger GalaxyLedger|nil
---@field sellPrice number|nil

--- Where a harvester works a cycle.
---@class (exact) PlayerHarvestTarget
---@field position NpcPoint
---@field radius number
---@field item ItemDefinition|nil
---@field units integer|nil set once picked
---@field label string

---@param npc NpcRecord
---@param ctx NpcSystem
---@param unit PlayerUnit
---@param homeDock StationDock|nil
---@return PlayerSupplyRun|nil
local function pickSupplyRun(npc, ctx, unit, homeDock)
    if not homeDock then return nil end
    local leases = PlayerFactories:leases(unit.homeKey)
    if not leases or #leases == 0 then return nil end
    local hangar = PlayerFactories:hangar(unit.homeKey)
    if not hangar then return nil end

    local kc = PlayerForces.configOf(unit.kind)
    local budget = math.min((kc and kc.supplyBudget) or 4500, PlayerWallet:get())
    if budget <= 0 then return nil end

    for _, lease in ipairs(leases) do
        local recipe = Productions:getDefinition(lease.id)
        if recipe then
            local runs = lease.runs or 3
            for _, entry in ipairs(recipe.inputs) do
                local id = entry.item.id
                local need = entry.count * runs - hangar:count(id)
                local room = hangar:getRoomFor(id)
                local want = math.min(need, room)
                if want >= 1 then
                    local bestDock, bestPrice, bestAvail = nil, math.huge, 0
                    for _, dock in ipairs(ctx.places.docks or {}) do
                        if dock ~= homeDock and not dock.outpost and not dock.hideout and ctx:canDock(npc, dock) then
                            local stockCmp = dock.entity:get(EconomyComponents.Stock)
                            local avail = stockCmp and stockCmp:count(id) or 0
                            if avail >= 1 then
                                local p = itemUnitPrice(dock.entity, id, nil)
                                if p < bestPrice then
                                    bestDock, bestPrice, bestAvail = dock, p, avail
                                end
                            end
                        end
                    end
                    if bestDock and bestPrice <= budget then
                        local cap = ensureCargo(npc).capacity or 32
                        local qty = math.min(want, bestAvail, cap, math.floor(budget / math.max(1, bestPrice)))
                        if qty >= 1 then
                            return {
                                srcDock = bestDock,
                                homeDock = homeDock,
                                itemId = id,
                                itemName = entry.item.displayName or "materials",
                                qty = qty,
                            }
                        end
                    end
                end
            end
        end
    end
    return nil
end

--- Bounded fallback arbitrage for single-station or player-outpost systems
--- using player outpost markets or adjacent non-embargoed GalaxyEconomy ledgers.
---@param npc NpcRecord
---@param ctx NpcSystem
---@param unit PlayerUnit
---@param npcDocks StationDock[]
---@param outposts StationDock[]
---@return PlayerProfitRun|nil
local function pickFallbackProfitRun(npc, ctx, unit, npcDocks, outposts)
    local anchor = npcDocks[1] or outposts[1]
    if not anchor then return nil end

    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local systemId = unit.systemId or (ctx.game and ctx.game.currentSystemId) or 1
    if ctx.game and ctx.game.galaxy and not PlayerForces.galaxy then
        PlayerForces.galaxy = ctx.game.galaxy
    end

    ---@type { key: string, ledger: GalaxyLedger }[]
    local neighborLedgers = {}
    for _, sys in ipairs(PlayerForces.around(systemId, 1)) do
        if sys.jumps > 0 then
            for ledgerKey, ledger in pairs(GalaxyEconomy.stations) do
                if ledger.systemId == sys.id and not ledger.isHideout
                    and not MarketSystem.playerRates(ledgerKey).embargo then
                    neighborLedgers[#neighborLedgers + 1] = { key = ledgerKey, ledger = ledger }
                    if #neighborLedgers >= 8 then break end
                end
            end
        end
        if #neighborLedgers >= 8 then break end
    end
    table.sort(neighborLedgers, function(a, b) return a.key < b.key end)

    ---@type PlayerProfitRun[]
    local candidates = {}

    -- 1. Single NPC dock: sell surplus to a player outpost or adjacent GalaxyEconomy market
    if #npcDocks == 1 then
        local srcDock = npcDocks[1]
        local dstOutpost = outposts[1]
        for _, row in ipairs(StationTradeSystem:listing(srcDock.entity)) do
            local id = row.item.id
            if row.units >= 2 and row.value > 0 then
                local srcPrice = row.value
                if dstOutpost then
                    local outpostPrice = itemUnitPrice(dstOutpost.entity, id, dstOutpost.outpost)
                    if outpostPrice > srcPrice * 1.05 then
                        local margin = (outpostPrice - srcPrice) / math.max(1, srcPrice)
                        candidates[#candidates + 1] = {
                            srcDock = srcDock,
                            dstDock = dstOutpost,
                            itemId = id,
                            itemName = row.item.displayName or "cargo",
                            srcPrice = srcPrice,
                            dstPrice = outpostPrice,
                            srcUnits = row.units,
                            score = margin * math.min(row.units, 30),
                            fallback = true,
                            sellPrice = outpostPrice,
                        }
                    end
                end
                for _, nb in ipairs(neighborLedgers) do
                    if nb.ledger.target[id] then
                        local bid = GalaxyEconomy:quote(nb.ledger, id)
                        local want = math.floor((nb.ledger.target[id] or 0) * 1.5 - (nb.ledger.stock[id] or 0))
                        if bid and bid > srcPrice * 1.05 and want >= 1 then
                            local margin = (bid - srcPrice) / math.max(1, srcPrice)
                            candidates[#candidates + 1] = {
                                srcDock = srcDock,
                                dstDock = dstOutpost or srcDock,
                                itemId = id,
                                itemName = row.item.displayName or "cargo",
                                srcPrice = srcPrice,
                                dstPrice = bid,
                                srcUnits = math.min(row.units, want),
                                score = margin * math.min(row.units, want, 30),
                                fallback = true,
                                dstLedger = nb.ledger,
                                sellPrice = bid,
                            }
                        end
                    end
                end
            end
        end
    end

    -- 2. Outpost-only or no local NPC surplus: bounded 1-jump neighbor GalaxyEconomy arbitrage
    if #candidates == 0 and #neighborLedgers >= 2 then
        for _, src in ipairs(neighborLedgers) do
            local checked = 0
            for id, rawUnits in pairs(src.ledger.stock) do
                if checked >= 24 then break end
                local srcUnits = math.floor(rawUnits or 0)
                if srcUnits >= 2 and src.ledger.target[id] then
                    checked = checked + 1
                    local _, ask = GalaxyEconomy:quote(src.ledger, id)
                    if ask and ask > 0 then
                        for _, dst in ipairs(neighborLedgers) do
                            if dst ~= src and dst.ledger.target[id] then
                                local bid = GalaxyEconomy:quote(dst.ledger, id)
                                local want = math.floor((dst.ledger.target[id] or 0) * 1.5 - (dst.ledger.stock[id] or 0))
                                if bid and bid > ask * 1.05 and want >= 1 then
                                    local def = Items:getDefinition(id)
                                    local margin = (bid - ask) / math.max(1, ask)
                                    candidates[#candidates + 1] = {
                                        srcDock = anchor,
                                        dstDock = anchor,
                                        itemId = id,
                                        itemName = (def and def.displayName) or "cargo",
                                        srcPrice = ask,
                                        dstPrice = bid,
                                        srcUnits = math.min(srcUnits, want),
                                        score = margin * math.min(srcUnits, want, 30),
                                        fallback = true,
                                        srcLedger = src.ledger,
                                        dstLedger = dst.ledger,
                                        sellPrice = bid,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if #candidates == 0 then return nil end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    local topN = math.min(3, #candidates)
    local idx = ctx.rng and ctx.rng:getInt(1, topN) or 1
    local pick = candidates[idx]
    local kc = PlayerForces.configOf(unit.kind)
    local budget = (kc and kc.supplyBudget --[[@as number|nil]]) or 4500
    local cap = ensureCargo(npc).capacity or 32
    local qty = math.max(1, math.min(cap, math.floor(pick.srcUnits * 0.4), math.floor(budget / math.max(1, pick.srcPrice))))
    pick.qty = qty
    return pick
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param unit PlayerUnit
---@return PlayerProfitRun|nil
local function pickProfitRun(npc, ctx, unit)
    ---@type StationDock[]
    local docks = {}
    ---@type StationDock[]
    local outposts = {}
    for _, dock in ipairs(ctx.places.docks or {}) do
        if dock.entity and dock.entity:isValid() and not dock.hideout and ctx:canDock(npc, dock) then
            if dock.outpost then
                outposts[#outposts + 1] = dock
            else
                docks[#docks + 1] = dock
            end
        end
    end
    if #docks < 2 then
        return pickFallbackProfitRun(npc, ctx, unit, docks, outposts)
    end

    ---@type PlayerProfitRun[]
    local candidates = {}
    for _, srcDock in ipairs(docks) do
        local src = srcDock.entity
        for _, row in ipairs(StationTradeSystem:listing(src)) do
            local id = row.item.id
            if row.units >= 2 and row.value > 0 then
                local srcPrice = row.value
                for _, dstDock in ipairs(docks) do
                    if dstDock ~= srcDock and StationTradeSystem:trades(dstDock.entity, id) then
                        local dstPrice = StationTradeSystem:basePrice(dstDock.entity, id)
                        if dstPrice and dstPrice > srcPrice * 1.05 then
                            local margin = (dstPrice - srcPrice) / math.max(1, srcPrice)
                            candidates[#candidates + 1] = {
                                srcDock = srcDock,
                                dstDock = dstDock,
                                itemId = id,
                                itemName = row.item.displayName or "cargo",
                                srcPrice = srcPrice,
                                dstPrice = dstPrice,
                                srcUnits = row.units,
                                score = margin * math.min(row.units, 30),
                            }
                        end
                    end
                end
            end
        end
    end

    if #candidates == 0 then return nil end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    local topN = math.min(3, #candidates)
    local idx = ctx.rng and ctx.rng:getInt(1, topN) or 1
    local pick = candidates[idx]
    local budget = 7500
    local cap = ensureCargo(npc).capacity or 32
    local qty = math.max(1, math.min(cap, math.floor(pick.srcUnits * 0.4), math.floor(budget / math.max(1, pick.srcPrice))))
    pick.qty = qty
    return pick
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param unit PlayerUnit
---@return PlayerHarvestTarget|nil
local function pickHarvestTarget(npc, ctx, unit)
    local h = systemHostility(ctx)
    local kc = PlayerForces.configOf(unit.kind)
    local units = (kc and kc.unitsPerCycle) or 6
    local seed = unit.id * 47 + (unit.cycles or 0) + 1

    -- 1. Live ResourceZones (gas clouds / radiation vents) or SalvageSites
    ---@type PlayerHarvestTarget[]
    local targets = {}
    local zonesMod = Loaded.get("Modules.Exploration.Managers.ResourceZones")
    if zonesMod and zonesMod.zones then
        for _, z in ipairs(zonesMod.zones) do
            if z.position and (z.remaining or 0) > 0 and z.kind ~= "rift" then
                local zoneItemName = (z --[[@as { itemName?: string }]]).itemName
                local def = zoneItemName and Items:getByName(zoneItemName) or pickTierHarvest(h, seed)
                targets[#targets + 1] = {
                    position = z.position,
                    radius = (z.radius or 0.5) * 0.5 + 0.2,
                    item = def,
                    label = z.kind == "radiation" and "Collecting radiation" or "Scooping gas",
                }
            end
        end
    end
    local salvageMod = Loaded.get("Modules.Exploration.Managers.SalvageSites")
    if salvageMod and salvageMod.sites then
        for _, site in ipairs(salvageMod.sites) do
            if site.position and not site.cleared then
                targets[#targets + 1] = {
                    position = site.position,
                    radius = 0.35,
                    item = pickTierHarvest(h, seed),
                    label = "Salvaging wreck",
                }
            end
        end
    end
    -- A Crew chief's pick: the zones with it, else it from any target
    if unit.focus and #targets > 0 then
        ---@type PlayerHarvestTarget[]
        local focused = {}
        for _, t in ipairs(targets) do
            if t.item and t.item.id == unit.focus then focused[#focused + 1] = t end
        end
        if #focused == 0 then
            local def = Items:getDefinition(unit.focus)
            for _, t in ipairs(targets) do
                if def and not (t.label == "Scooping gas" or t.label == "Collecting radiation") then
                    t.item = def
                    focused[#focused + 1] = t
                end
            end
        end
        if #focused > 0 then targets = focused end
    end
    if #targets > 0 then
        local idx = ctx.rng and ctx.rng:getInt(1, #targets) or ((seed % #targets) + 1)
        local t = targets[idx]
        t.units = units
        return t
    end

    -- 2. Fallback: asteroid rock or POI in the system (a Crew chief's pick, if any)
    local focus = unit.focus and Items:getDefinition(unit.focus) or nil
    if ctx.mining then
        local rock = ctx.mining:findRock(npc.body:getPos())
        if rock then
            return {
                position = rock.position,
                radius = (rock.radius or 0.2) * 1.5 + 0.15,
                item = focus or pickTierHarvest(h, seed),
                units = units,
                label = "Salvaging belt debris",
            }
        end
    end
    local pois = ctx.places and ctx.places.pointsOfInterest or {}
    if #pois > 0 then
        local p = pois[((seed % #pois) + 1)]
        return {
            position = p,
            radius = 0.6,
            item = focus or pickTierHarvest(h, seed),
            units = units,
            label = "Harvesting deep space",
        }
    end
    return nil
end

------------------------------------------------------------------------------
-- Main Repeat Job
------------------------------------------------------------------------------

---@param _npc NpcRecord
---@param _ctx NpcSystem
---@return NpcAction|nil
return function(_npc, _ctx)
    local job = Actions.Repeat(
        ---@param worker NpcRecord
        ---@param system NpcSystem
        ---@return NpcAction[]|nil
        function(worker, system)
        local unit = worker.unit
        if not unit then return nil end
        -- A Lunar Extraction Crew holds its post off its moon; what it cuts
        -- is shuttled home in the background (PlayerForces.worksUnseen)
        if unit.kind == PlayerForces.Kind.Lunar then
            local best = LunarOps.best(unit.systemId, unit.homeKey, unit.id)
            local def = best and Items:getDefinition(best)
            return { Actions.Wait(60, "Cutting " .. (def and def.displayName or "the moon")) }
        end
        local cargo = ensureCargo(worker)
        local homeDock = findHomeDock(system, unit.homeKey)

        -- 1. MINER
        if unit.kind == PlayerForces.Kind.Miner then
            if worker.rock and worker.rock.claimed == worker then worker.rock.claimed = nil end
            if (cargo.count or 0) > 0 then
                local dock = (unit.order == PlayerForces.Order.Deposit and homeDock)
                    or system:sellDock(worker, cargo.itemId, cargo.count)
                    or homeDock
                if not dock then
                    cargo.count = 0
                else
                    return {
                        Actions.DockAt(dock),
                        Actions.Wait(Config.game.mining.sellTime,
                            unit.order == PlayerForces.Order.Deposit and "Depositing ore" or "Selling ore"),
                        DeliverCargo(unit.order == PlayerForces.Order.Deposit and "Depositing ore" or "Selling ore"),
                        Actions.Undock(),
                    }
                end
            end

            -- (a Crew chief's pick first: only that ore while the belts have it)
            local rock = unit.focus and system.mining
                and system.mining:findRock(worker.body:getPos(), nil, { [unit.focus] = true }) or nil
            if not rock then
                local preferred = system.oreDemand and system:oreDemand(worker) or nil
                rock = system.mining and system.mining:findRock(worker.body:getPos(), preferred)
            end
            if not rock then return { Actions.Wait(15, "Scanning belts") } end
            rock.claimed = worker
            worker.rock = rock
            local dock = (unit.order == PlayerForces.Order.Deposit and homeDock)
                or system:sellDock(worker, rock.itemId, cargo.capacity or 1)
                or homeDock
            ---@type NpcAction[]
            local list = {
                Actions.MoveTo(rock.position, rock.radius * 1.5 + 0.1, "Flying to belt"),
                Actions.MineAt(rock, Config.game.mining.timePerUnit * OreData.cutTime(rock.itemId)),
            }
            if dock then
                list[#list + 1] = Actions.DockAt(dock)
                list[#list + 1] = Actions.Wait(Config.game.mining.sellTime,
                    unit.order == PlayerForces.Order.Deposit and "Depositing ore" or "Selling ore")
                list[#list + 1] = DeliverCargo(unit.order == PlayerForces.Order.Deposit and "Depositing ore" or "Selling ore")
                list[#list + 1] = Actions.Undock()
            end
            return list

        -- 2. TRADER
        elseif unit.kind == PlayerForces.Kind.Trader then
            if unit.order == PlayerForces.Order.Deposit and homeDock then
                local supply = pickSupplyRun(worker, system, unit, homeDock)
                if supply then
                    return {
                        Actions.DockAt(supply.srcDock),
                        Actions.Wait(4, "Buying " .. supply.itemName),
                        BuySupply(supply.srcDock, supply.itemId, supply.qty, supply.itemName),
                        Actions.Undock(),
                        Actions.DockAt(supply.homeDock),
                        Actions.Wait(4, "Stocking " .. supply.itemName),
                        DepositSupply(),
                        Actions.Undock(),
                    }
                end
            end
            local route = pickProfitRun(worker, system, unit)
            if route then
                ---@type NpcAction[]
                local list = {
                    Actions.DockAt(route.srcDock),
                    Actions.Wait(4, "Loading " .. route.itemName),
                    TradeLoad(route.srcDock, route.itemId, route.qty, route.srcPrice, route.itemName, route.srcLedger),
                    Actions.Undock(),
                }
                if route.fallback and route.srcDock == route.dstDock then
                    local gates = system.places and system.places.gates
                    if gates and #gates > 0 and gates[1].position then
                        list[#list + 1] = Actions.MoveTo(gates[1].position, 0.8, "Flying to jumpgate")
                        list[#list + 1] = Actions.Wait(15, "Inter-system trade transit")
                    else
                        list[#list + 1] = Actions.Wait(25, "Inter-system trade transit")
                    end
                end
                list[#list + 1] = Actions.DockAt(route.dstDock)
                list[#list + 1] = Actions.Wait(4, "Selling " .. route.itemName)
                list[#list + 1] = TradeDeliver(route.dstDock, route.dstLedger, route.sellPrice)
                list[#list + 1] = Actions.Undock()
                return list
            end
            return { Actions.Wait(15, "Checking markets") }

        -- 3. STATION CREW (WORKFORCE)
        elseif unit.kind == PlayerForces.Kind.Worker then
            local dock = homeDock or system:nearestDock(worker)
            if not dock then return { Actions.Wait(15, "Awaiting station berth") } end
            local shift = (Config.game.production and Config.game.production.shiftSeconds) or 120
            return {
                Actions.DockAt(dock),
                CrewShift(shift),
                Actions.Undock(),
                Actions.Wait(4, "Shift handover"),
            }

        -- 4. HARVESTER (SALVAGE & GAS/RADIATION)
        elseif unit.kind == PlayerForces.Kind.Harvester then
            if (cargo.count or 0) > 0 then
                local dock = (unit.order == PlayerForces.Order.Deposit and homeDock)
                    or system:sellDock(worker, cargo.itemId, cargo.count)
                    or homeDock
                if not dock then
                    cargo.count = 0
                else
                    return {
                        Actions.DockAt(dock),
                        Actions.Wait(Config.game.mining.sellTime,
                            unit.order == PlayerForces.Order.Deposit and "Depositing haul" or "Selling haul"),
                        DeliverCargo(unit.order == PlayerForces.Order.Deposit and "Depositing haul" or "Selling haul"),
                        Actions.Undock(),
                    }
                end
            end

            local target = pickHarvestTarget(worker, system, unit)
            if not target or not target.item then return { Actions.Wait(15, "Scanning sites") } end
            local dock = (unit.order == PlayerForces.Order.Deposit and homeDock)
                or system:sellDock(worker, target.item.id, target.units)
                or homeDock
            ---@type NpcAction[]
            local list = {
                Actions.MoveTo(target.position, target.radius, "Flying to harvest site"),
                Actions.Wait(22, target.label),
                CollectHarvest(target.item.id, target.item.displayName, target.units),
            }
            if dock then
                list[#list + 1] = Actions.DockAt(dock)
                list[#list + 1] = Actions.Wait(Config.game.mining.sellTime,
                    unit.order == PlayerForces.Order.Deposit and "Depositing haul" or "Selling haul")
                list[#list + 1] = DeliverCargo(unit.order == PlayerForces.Order.Deposit and "Depositing haul" or "Selling haul")
                list[#list + 1] = Actions.Undock()
            end
            return list
        end

        return nil
    end, "Crew duty")

    -- Watch for pirates and flee when undocked
    ---@param worker NpcRecord
    ---@param system NpcSystem
    ---@param dt number
    function job:onUpdatePassive(worker, system, dt)
        self.scan = (self.scan or 0) - dt
        if self.scan > 0 or system:isFleeing(worker) or worker.pilot.docked then return end
        self.scan = SCAN_INTERVAL
        local stats = worker.pilot.stats
        local range = stats.fleeRange or 3.5
        local threat = system:findShip(worker, range, stats.fleeFrom or { Factions.Pirate })
        if threat then
            if system.broadcastDistress then
                system:broadcastDistress(worker, threat)
            end
            worker.pilot:pushAction(Actions.Flee(threat, range * 2.5))
        end
    end

    return job
end
