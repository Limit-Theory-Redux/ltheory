local Component = require("Core.ECS.Component")

---The player's steering state on the ship they fly: the yaw, pitch and roll steering last given, as
---shares of the rate full steering asks for, which follow their target in the ship's time
---(Input/SteeringResponse.lua), how fast each changes, and how far the travel drive holds the turning
---back (0: not at all, 1: as much as a running drive does).
---@class ShipFlightControlComponent: Component
---@overload fun(): ShipFlightControlComponent
local ShipFlightControlComponent = Subclass("ShipFlightControlComponent", Component, function(self)
    self:setComponentName("ShipFlightControl")

    self._yaw         = 0
    self._pitch       = 0
    self._roll        = 0
    self._yawSpeed, self._pitchSpeed, self._rollSpeed = 0, 0, 0
    self._driveHold   = 0
end)

-- GETTERS
function ShipFlightControlComponent:getYaw()          return self._yaw end
function ShipFlightControlComponent:getPitch()        return self._pitch end
function ShipFlightControlComponent:getRoll()         return self._roll end
---@return number yaw, number pitch, number roll How fast each axis changes, per second
function ShipFlightControlComponent:getSpeeds()       return self._yawSpeed, self._pitchSpeed, self._rollSpeed end
-- (0 too for a component made before this file was reloaded into a running game)
function ShipFlightControlComponent:getDriveHold()    return self._driveHold or 0 end

-- SETTERS
function ShipFlightControlComponent:setYaw(v)          self._yaw = v end
function ShipFlightControlComponent:setPitch(v)        self._pitch = v end
function ShipFlightControlComponent:setRoll(v)         self._roll = v end
function ShipFlightControlComponent:setDriveHold(v)    self._driveHold = v end
function ShipFlightControlComponent:setSpeeds(yaw, pitch, roll)
    self._yawSpeed, self._pitchSpeed, self._rollSpeed = yaw, pitch, roll
end

---Centre the axes, so the next steering starts from rest.
function ShipFlightControlComponent:reset()
    self._yaw, self._pitch, self._roll = 0, 0, 0
    self._yawSpeed, self._pitchSpeed, self._rollSpeed = 0, 0, 0
end

return ShipFlightControlComponent
