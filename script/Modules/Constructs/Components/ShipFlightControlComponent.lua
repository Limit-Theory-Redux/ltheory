local Component = require("Core.ECS.Component")

---@class (exact) ShipFlightControlComponent: Component
---@field _targetYaw number
---@field _targetPitch number
---@field abilityThrustScale number|nil
---@field chaffStrength number|nil
---@field gravTetherScale number|nil
---@field gravTetherUntil number|nil
---@field fireControlTrack number|nil
---@field fireControlRange number|nil
---@field weaponOverclockDmg number|nil
---@field damageBarrierMult number|nil
---@field fitThrustScale number|nil
---@field fitTurnScale number|nil
---@field thrustInput number|nil
---@field boostInput number|boolean|nil
---@field torqueScale number|nil
---@field _auraApplied boolean|nil
---@overload fun(): ShipFlightControlComponent
local ShipFlightControlComponent = Subclass("ShipFlightControlComponent", Component, function(self)
    self:setComponentName("ShipFlightControl")

    self._targetYaw   = 0
    self._targetPitch = 0
end)

-- GETTERS
function ShipFlightControlComponent:getTargetYaw()   return self._targetYaw end
function ShipFlightControlComponent:getTargetPitch()  return self._targetPitch end

-- SETTERS
---@param v number
function ShipFlightControlComponent:setTargetYaw(v)   self._targetYaw = v end
---@param v number
function ShipFlightControlComponent:setTargetPitch(v)  self._targetPitch = v end

return ShipFlightControlComponent
