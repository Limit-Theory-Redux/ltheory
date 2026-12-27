local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.ShortageConfig")
local CargoList = require("Shared.Helpers.CargoList")
local EntityName = require("Shared.Helpers.EntityName")
local MarketRules = require("Shared.Economy.MarketRules")
local Shortages = require("Shared.Economy.Shortages")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

-- Design: doc/script/economy.md ("Shortages")

---Tells when a station runs short of something it needs, and when it has enough again (`ShortageBegan`,
---`ShortageEnded`). It goes by the station's store against the stock it keeps, not by prices, which move a few
---percent, and only where the store is fuller as a rule or a loss is known to have emptied it: many a store is always
---low. Inputs only `optional` lines use don't count.
---
---What is lost in the system is remembered for a while (`Shortages.remember`), so a shortage that follows names it;
---one from a game loaded since doesn't.
---
---Runs at PreSim: every `everyS` seconds each station is looked at once, one a step.
---@class ShortageSystem
---@overload fun(self: ShortageSystem): ShortageSystem class internal
---@overload fun(): ShortageSystem class external
local ShortageSystem = Class("ShortageSystem", function(self)
    self.profiler = QuickProfiler("ShortageSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("StationRaidEnded", function(e) self:onStationRaided(e) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("StationLost", function(e) self:onStationLost(e) end)
    WorldEvents:subscribe("ConvoyEnded", function(e) self:onConvoyEnded(e) end)
end)

---Forgets what was lost and whom it was to look at next: another system, or another game.
function ShortageSystem:clear()
    ---@type ShortageCause[]
    self.causes = {}
    ---@type integer[] The stations still to look at in this round, by entity id
    self.queue = {}
    ---@type integer|nil The history's system the stations are in
    self.system = nil
    self.nextAt = 0
    self.lastNow = 0
end

---@param cause ShortageCause Without its time
function ShortageSystem:remember(cause)
    if #cause.cargo == 0 then return end
    cause.at = MarketplaceSystem:now()
    Shortages.remember(self.causes, cause, Config)
end

---@param e table
function ShortageSystem:onStationRaided(e)
    if e.outcome == "robbed" then self:remember({ kind = "raid", cargo = e.cargo or {}, station = e.station.id }) end
end

---A ship lost with goods it was taking to a station.
---@param e table
function ShortageSystem:onShipLost(e)
    local r = e.record
    local to, by = Registry:alive(r.jobTo), r.killerFaction
    if not to or not to:get(Economy.MarketMaker) then return end
    self:remember({ kind = "ship", cargo = CargoList.of(r.cargo or {}), station = to.id, name = r.name,
        from = EntityName.of(r.jobFrom), killer = by and liveHistory().factionOf[by.id],
        raiders = by and FactionManager:isMarauders(by) or nil })
end

---Everything the station's lines made is missing from now on.
---@param e table
function ShortageSystem:onStationLost(e)
    local production = e.station:get(Economy.Production)
    if not production then return end
    self:remember({ kind = "station", cargo = CargoList.of(MarketRules.flows(production:getLines()).outputs),
        name = EntityName.of(e.station, "A station") })
end

---A convoy that was lost as it brought goods here.
---@param e table
function ShortageSystem:onConvoyEnded(e)
    local here = liveHistory().system
    local to = e.traded and e.home or e.away
    if e.outcome == "lost" and here and to == here then
        self:remember({ kind = "convoy", cargo = e.cargo, killer = e.killer, raiders = e.raiders })
    end
end

---Looks at a station's stores.
---@param station Entity
---@param now number
function ShortageSystem:look(station, now)
    local maker, production = station:get(Economy.MarketMaker), station:get(Economy.Production)
    local inventory = station:get(Economy.Inventory)
    if not maker or not production or not inventory then return end
    local shortage = station:get(Economy.Shortage) or station:add(Economy.Shortage())
    local flows, items = MarketRules.flows(production:getLines()), {}
    for itemId in pairs(flows.chain) do items[#items + 1] = itemId end
    table.sort(items)
    for _, itemId in ipairs(items) do
        local target = MarketRules.targetOf(flows, itemId, maker:getStockCycles(), maker:getResupplyS())
        if target > 0 then
            local fill = InventoryManager:count(inventory, itemId) / target
            local change, detail = Shortages.look(shortage.watch, itemId, fill, now, Config, function(since)
                return Shortages.causeOf(self.causes, station.id, itemId, since, Config)
            end)
            if change == "began" then
                WorldEvents:report("ShortageBegan", { station = station, item = itemId, fill = fill, cause = detail })
            elseif change == "ended" then
                WorldEvents:report("ShortageEnded", { station = station, item = itemId, lasted = detail })
            end
        end
    end
    -- A line taken down needs nothing any more.
    for itemId in pairs(shortage.watch) do
        if not flows.chain[itemId] then shortage.watch[itemId] = nil end
    end
end

function ShortageSystem:onPreSim()
    local now = MarketplaceSystem:now()
    -- The clock runs back when another game starts.
    if now < self.lastNow or liveHistory().system ~= self.system then self:clear() end
    self.lastNow, self.system = now, liveHistory().system
    if #self.queue == 0 then
        if now < self.nextAt then return end
        self.nextAt = now + Config.everyS
        for station in Registry:iterEntities(Economy.MarketMaker) do self.queue[#self.queue + 1] = station.id end
        return
    end
    self.profiler:start()
    local station = Registry:alive(table.remove(self.queue))
    if station then self:look(station, now) end
    self.profiler:stop()
end

return ShortageSystem()
