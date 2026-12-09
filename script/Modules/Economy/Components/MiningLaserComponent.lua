local Component = require("Core.ECS.Component")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---A mining laser on a ship: the ship can take mining jobs (`MiningSystem` runs them), and a laser
---fired by hand (`MiningSystem:beginManual`) works by its stats: its reach, the units of ore a second
---it takes on a vein, and its capacitor, which empties in `burnS` seconds of firing and refills in
---`rechargeS`. The stats default to `Config.game.mining.laser`; a better laser has others.
---@class MiningLaserComponent: Component
---@field rangeM number Metres
---@field rate number Units of ore a second on a vein
---@field burnS number Seconds of firing a full capacitor holds
---@field rechargeS number Seconds an empty capacitor takes to refill
---@overload fun(self: MiningLaserComponent, stats: table|nil): MiningLaserComponent subclass internal
---@overload fun(stats: table|nil): MiningLaserComponent subclass external
local MiningLaserComponent = Subclass("MiningLaserComponent", Component, function(self, stats)
    self:setComponentName("EconomyMiningLaser")
    local base = Config.game.mining.laser
    stats = stats or {}
    self.rangeM = stats.rangeM or base.rangeM
    self.rate = stats.rate or base.rate
    self.burnS = stats.burnS or base.burnS
    self.rechargeS = stats.rechargeS or base.rechargeS
end)

---@return gameunit
function MiningLaserComponent:getRange()
    return ScaleConfig:toGameUnits(self.rangeM, "starSystem")
end

---@return number units A second, on a vein
function MiningLaserComponent:getRate()
    return self.rate
end

---@return number seconds Of firing a full capacitor holds
function MiningLaserComponent:getBurnS()
    return self.burnS
end

---@return number seconds An empty capacitor takes to refill
function MiningLaserComponent:getRechargeS()
    return self.rechargeS
end

return MiningLaserComponent
