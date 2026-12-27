local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/player.md

---Charges the player for their warehouses (`PlayerWarehouse:update`) every `intervalS` economy
---seconds, loses the one at a station that is destroyed, and moves the one at a building site that is
---given up or destroyed to another station. Runs at PreSim.
---@class PlayerWarehouseSystem
local PlayerWarehouseSystem = Class("PlayerWarehouseSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerWarehouseSystem:registerVars()
    self.intervalS = 10
    self.lastAt = 0
end

function PlayerWarehouseSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("StationLost", function(e) PlayerWarehouse:onStationLost(e.station) end)
    WorldEvents:subscribe("SiteLost", function(e) PlayerWarehouse:onSiteLost(e.station, e.to) end)
end

function PlayerWarehouseSystem:onPreSim()
    local now = MarketplaceSystem:now()
    -- A clock behind the last run's is another game's, started or loaded since.
    if now >= self.lastAt and now - self.lastAt < self.intervalS then return end
    self.lastAt = now
    PlayerWarehouse:update(now)
end

return PlayerWarehouseSystem()
