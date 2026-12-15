local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local Docking = require("Modules.Docking.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")

-- Design: doc/script/economy.md (Wear)

---Repairs docked ships (`Config.game.wear`): a ship docked with its condition (`ConditionComponent`)
---under `repairBelow` is mended, fully at a shipyard and up to `stationCap` at any other station. A
---repair takes steel, `steelPerRepair` for a full one: the station's own first, at `labourFactor`
---times its asking price, then what others ask for it on the station's market, at most twice its
---start price, with the labour on top. The steel is used up and the ship's owner pays, booked as
---`repair`; with no steel to be had, or no credits, the ship stays worn. A repair mends the hull
---too, up to the new condition. Runs every `intervalS` at PreSim; a ship in space or in good
---condition costs it a docking check, nothing more.
---@class RepairSystem
local RepairSystem = Class("RepairSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function RepairSystem:registerVars()
    self.profiler = QuickProfiler("RepairSystem", false, false)
    self.intervalS = 2
    self.untilNext = 0
    -- Condition mended on docked ships and the steel it took, since the start (for the tests and
    -- the logs).
    self.mended, self.steel = 0, 0
end

function RepairSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function RepairSystem:onPreSim(e)
    self.untilNext = self.untilNext - e:deltaTime()
    if self.untilNext > 0 then return end
    self.untilNext = self.intervalS
    self:update()
end

function RepairSystem:update()
    self.profiler:start()
    local below = Config.game.wear.repairBelow
    for ship, condition in Registry:iterEntities(ConstructComponents.Condition) do
        if condition:get() < below and DockingSystem:isDocked(ship) then self:repair(ship, condition) end
    end
    self.profiler:stop()
end

---How far a station mends a ship: fully at a shipyard, `stationCap` elsewhere.
---@param station Entity
---@return number
function RepairSystem:capAt(station)
    local yard = require("Modules.Spawning.Systems.SpawnerSystem"):shipyardEntryOf(station)
    return yard and 1 or Config.game.wear.stationCap
end

---Mends a docked ship as far as the station's steel and its owner's credits go.
---@param ship Entity
---@param condition ConditionComponent
---@return number mended the condition put back
function RepairSystem:repair(ship, condition)
    local docking = ship:get(Docking.Docking)
    local station = docking and Entity(docking:getStation())
    if not station or not Registry:hasEntity(station) then return 0 end
    local cfg = Config.game.wear
    local target = self:capAt(station)
    local before = condition:get()
    local need = math.ceil((target - before) * cfg.steelPerRepair)
    local account, stationAccount = AccountManager:accountOf(ship), AccountManager:accountOf(station)
    if need <= 0 or not account or not stationAccount then return 0 end
    local steel = Items.RefinedMaterials.Steel.id
    local start = MarketplaceSystem:getStartPrice(steel)
    local got = 0
    -- The station's own steel, at its asking price with the labour.
    local stock = station:get(Economy.Inventory)
    if stock then
        local unit = math.ceil(math.max(1, MarketplaceSystem:getSuggestedAskPrice(station, steel)) * cfg.labourFactor)
        local affordable = math.floor(AccountManager:balanceOf(ship) / unit)
        local take = math.min(need, InventoryManager:count(stock, steel), affordable)
        if take > 0 and AccountManager:transfer(account, stationAccount, take * unit, "repair") then
            InventoryManager:remove(stock, steel, take)
            got = take
        end
    end
    -- What others ask for it on the station's market, the labour on top.
    local hold = ship:get(Economy.Inventory)
    local labour = math.ceil(start * (cfg.labourFactor - 1))
    if got < need and hold and station:get(Economy.Marketplace) then
        local affordable = math.floor(AccountManager:balanceOf(ship) / (start * 2 + labour))
        local want = math.min(need - got, affordable)
        local bought = want > 0 and MarketplaceSystem:buyNow(station, ship, steel, want, start * 2) or 0
        if bought > 0 then
            InventoryManager:remove(hold, steel, bought)
            AccountManager:transfer(account, stationAccount, bought * labour, "repair")
            got = got + bought
        end
    end
    if got <= 0 then return 0 end
    condition:set(math.min(target, before + got / cfg.steelPerRepair))
    local health = ship:get(CoreComponents.Health)
    if health and not health:isDestroyed() then
        local max = health:getMaxHealth()
        health:setCurrentHealth(math.max(health:getCurrentHealth(), max * condition:get()))
    end
    local mended = condition:get() - before
    self.mended, self.steel = self.mended + mended, self.steel + got
    return mended
end

return RepairSystem()
