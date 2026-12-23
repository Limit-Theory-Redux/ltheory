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
---@field curseMult number|nil what a Baleful Eye leaves of the ship's gun damage
---@field curseUntil number|nil
---@field gazeMult number|nil what a Gorgon's beams leave of its speed and turning
---@field gazeUntil number|nil
---@field jamMult number|nil what a Banshee's wail leaves of its accuracy
---@field jamUntil number|nil
---@field rooted number|nil a Barrow Anchor is down: what it lets through of a hit
---@field shieldPatron Entity|nil the flagship whose Hollow Crown lends this ship its shield
---@field anchored boolean|nil a gun firing has cut the engines (BeamSystem)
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
