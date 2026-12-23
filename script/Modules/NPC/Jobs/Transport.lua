local Action = require("Modules.NPC.Actions.Action")
local Actions = require("Modules.NPC.Actions")
local Factions = require("Modules.NPC.Factions")
local NpcWarp = require("Modules.NPC.Managers.NpcWarp")

--- Hauler job (Legacy Jobs/Transport, without the economy yet): a run
--- between stops, a while at each to trade, then out through a gate (or the
--- job ends and Think plans another run). Runs from the factions its role
--- fears (`fleeFrom`): traders from pirates, pirate merchants from security
--- and the player. Traders stop at stations, pirate merchants at hideouts.
---@class (exact) NpcTransport: NpcAction
---@field stops (NpcPoint|TransportStop)[] places, or stations to dock at
---@field exitGate JumpGatePlacement|nil
---@field name string
---@field next integer
---@field scan number
---@field leaving JumpGatePlacement|nil
local Transport = Subclass("NpcTransport", Action, function(self, stops, exitGate, name)
    self.stops = stops       -- positions {x, y, z}, or { dock = place } for a station to dock at
    self.exitGate = exitGate -- JumpGatePlacement or nil
    self.name = name or "Hauling cargo"
end)

local SCAN_INTERVAL = 0.5

--- At one of the player's outposts a trader buys from the owner's listings
--- (MarketSystem:npcBuy): what it pays goes to the owner, less nothing.
---@class (exact) NpcBuyListings: NpcAction
---@field dock StationDock
local BuyListings = Subclass("NpcBuyListings", Action, function(self, dock) self.dock = dock end)
function BuyListings:getName() return "Trading" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function BuyListings:onUpdate(npc, _ctx, _dt)
    local dock = self.dock
    if dock and dock.entity:isValid() and npc.pilot.docked == dock then
        local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
        local spent, units = MarketSystem:npcBuy(dock.entity, dock.key)
        if units > 0 then
            Log.Debug("NPC: %s bought %d units for %d at %s", npc.label, units, spent, dock.label or "an outpost")
        end
    end
    self:finish(npc)
end

--- Load real cargo from a station's stock into the hauler's manifest so its
--- hold reflects actual inter-station trade (and spills on destruction).
--- Goods a hauler takes on or hands over at a station.
---@class (exact) CargoOrder
---@field id integer the item
---@field units integer
---@field fromOrderBook boolean|nil bought against a posted order
---@field maxPrice integer|nil the most it pays a unit (order-book buys)

--- A stop on a haul: a station, and what changes hands there.
---@class (exact) TransportStop
---@field dock StationDock
---@field load CargoOrder[]|nil
---@field deliver CargoOrder[]|nil

---@class (exact) NpcLoadCargo: NpcAction
---@field dock StationDock
---@field order CargoOrder
local LoadCargo = Subclass("NpcLoadCargo", Action, function(self, dock, order)
    self.dock = dock
    self.order = order
end)
function LoadCargo:getName() return "Loading cargo" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function LoadCargo:onUpdate(npc, _ctx, _dt)
    local dock, order = self.dock, self.order
    if dock and order and dock.entity and dock.entity:isValid() and npc.pilot.docked == dock then
        local Manifests = require("Modules.Economy.Managers.Manifests")
        local loaded = 0
        if order.fromOrderBook and dock.key then
            local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
            local bought, spent = MarketSystem:npcBuyItem(
                dock.entity, dock.key, order.id, order.units, order.maxPrice or 0)
            loaded = bought
            if bought > 0 then
                Log.Debug("NPC: %s bought %d x item %d for %d from player order at %s",
                    npc.label, bought, order.id, spent, dock.label or "station")
            end
        else
            local Economy = require("Modules.Economy.Components")
            local stockCmp = dock.entity:get(Economy.Stock)
            if stockCmp then
                local available = stockCmp:count(order.id)
                local take = math.min(available, order.units)
                if take > 0 then
                    loaded = stockCmp:remove(order.id, take)
                end
            end
        end
        if loaded > 0 then
            npc.manifest = npc.manifest or {}
            Manifests.merge(npc.manifest, { { id = order.id, units = loaded } })
            dock.entity.marketRefreshedAt = nil
            Log.Debug("NPC: %s loaded %d x item %d at %s",
                npc.label, loaded, order.id, dock.label or "station")
        end
    end
    self:finish(npc)
end

--- Deliver real cargo from the hauler's manifest into the destination station,
--- filling active player buy orders on the station's order book first.
---@class (exact) NpcDeliverCargo: NpcAction
---@field dock StationDock
---@field order CargoOrder
local DeliverCargo = Subclass("NpcDeliverCargo", Action, function(self, dock, order)
    self.dock = dock
    self.order = order
end)
function DeliverCargo:getName() return "Unloading cargo" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function DeliverCargo:onUpdate(npc, _ctx, _dt)
    local dock, order = self.dock, self.order
    if dock and order and dock.entity and dock.entity:isValid() and npc.pilot.docked == dock and npc.manifest then
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
        for i = #npc.manifest, 1, -1 do
            local stack = npc.manifest[i]
            if stack.id == order.id and stack.units > 0 then
                local qty = math.min(stack.units, order.units)
                local delivered = 0
                if dock.key then
                    local soldToPlayer = MarketSystem:npcSell(dock.entity, dock.key, stack.id, qty)
                    delivered = delivered + soldToPlayer
                end
                local rem = qty - delivered
                if rem > 0 and not dock.outpost then
                    delivered = delivered + StationTradeSystem:deliver(dock.entity, stack.id, rem)
                end
                if delivered > 0 then
                    stack.units = stack.units - delivered
                    if stack.units <= 0 then table.remove(npc.manifest, i) end
                    dock.entity.marketRefreshedAt = nil
                    Log.Debug("NPC: %s delivered %d x item %d at %s",
                        npc.label, delivered, order.id, dock.label or "station")
                end
                break
            end
        end
    end
    self:finish(npc)
end

--- At its hideout a pirate merchant unloads its cargo of parts (its
--- manifest, Config.game.manifests) into the hideout's stock, where the
--- pirates' rebuild orders take what they want: the supply line a player
--- can cut. A merchant shot down on the way drops a share of it instead.
---@class (exact) NpcUnloadParts: NpcAction
---@field dock StationDock the hideout
local UnloadParts = Subclass("NpcUnloadParts", Action, function(self, dock) self.dock = dock end)
function UnloadParts:getName() return "Unloading" end
---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function UnloadParts:onUpdate(npc, ctx, _dt)
    local dock = self.dock
    if dock and dock.entity:isValid() and npc.pilot.docked == dock and npc.manifest then
        local Attrition = require("Modules.Economy.Managers.Attrition")
        local now = (ctx and ctx.game and ctx.game.simTime) or 0
        if Attrition:canResupply(dock.entity, now) then
            local Manifests = require("Modules.Economy.Managers.Manifests")
            local worth = Manifests.unload(dock.entity, npc.manifest)
            if npc.plunderSubsidy and npc.plunderSubsidy > 0 then
                Attrition:spend(dock.entity, npc.plunderSubsidy)
            end
            Attrition:recordResupply(dock.entity, now)
            npc.manifest = nil
            npc.plunderSubsidy = nil
            Log.Debug("NPC: %s unloaded %d credits' worth of parts at %s", npc.label, worth, dock.label or "a hideout")
        end
    end
    self:finish(npc)
end

function Transport:getName() return self.name end

function Transport:onStart(_npc, _ctx)
    self.next = 1
    self.scan = 0
end

--- Watching for threats the whole time, also on the way and while trading
---@param npc NpcRecord
---@param ctx NpcSystem
---@param dt number
function Transport:onUpdatePassive(npc, ctx, dt)
    self.scan = (self.scan or 0) - dt
    if self.scan > 0 or ctx:isFleeing(npc) or npc.pilot.docked
        or NpcWarp.isActive(npc) then return end
    self.scan = SCAN_INTERVAL
    local stats = npc.pilot.stats
    local range = stats.fleeRange or 3
    local threat = ctx:findShip(npc, range, stats.fleeFrom or { Factions.Pirate })
    if threat then
        if (npc.faction == Factions.Trader or npc.role == "pirateMerchant") and ctx.broadcastDistress then
            ctx:broadcastDistress(npc, threat)
        end
        npc.pilot:pushAction(Actions.Flee(threat, range * 2.5))
    end
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function Transport:onUpdate(npc, ctx, _dt)
    local stop = self.stops[self.next]
    if stop then
        self.next = self.next + 1
        -- (a stop is a station's `{ dock, load, deliver }`, or just a place:
        -- a table or an engine Position, which has no other fields to ask)
        if type(stop) == "table" and stop.dock then
            -- A station: dock, trade a while, undock (pushed in reverse: Deliver runs before Load)
            npc.pilot:pushAction(Actions.Undock())
            for _, order in ipairs(stop.load or {}) do
                npc.pilot:pushAction(LoadCargo(stop.dock, order))
            end
            for _, order in ipairs(stop.deliver or {}) do
                npc.pilot:pushAction(DeliverCargo(stop.dock, order))
            end
            if stop.dock.outpost and not stop.deliver then
                npc.pilot:pushAction(BuyListings(stop.dock))
            end
            if stop.dock.hideout and npc.role == "pirateMerchant" then
                npc.pilot:pushAction(UnloadParts(stop.dock))
            end
            npc.pilot:pushAction(Actions.Wait(ctx.rng:getUniformRange(6, 12), "Trading"))
            npc.pilot:pushAction(Actions.DockAt(stop.dock))
        else
            npc.pilot:pushAction(Actions.Wait(ctx.rng:getUniformRange(6, 12), "Trading"))
            npc.pilot:pushAction(Actions.MoveTo(stop, 0.6, self.name))
        end
        return
    end

    if self.exitGate then
        self.exitGate, self.leaving = nil, self.exitGate
        npc.pilot:pushAction(Actions.LeaveSystem(self.leaving))
        return
    end
    self:finish(npc)
end

return Transport
