local Component = require("Core.ECS.Component")

---The player's steering state on the ship they fly: the aim target that mouse movement moves (first
---person and the travel drive), and the yaw, pitch and roll steering last given, as shares of the
---rate full steering asks for, which follow their target at a limited rate
---(Input/SteeringResponse.lua).
---@class ShipFlightControlComponent: Component
---@overload fun(): ShipFlightControlComponent
local ShipFlightControlComponent = Subclass("ShipFlightControlComponent", Component, function(self)
    self:setComponentName("ShipFlightControl")

    self._targetYaw   = 0
    self._targetPitch = 0
    self._yaw         = 0
    self._pitch       = 0
    self._roll        = 0
end)

-- GETTERS
function ShipFlightControlComponent:getTargetYaw()   return self._targetYaw end
function ShipFlightControlComponent:getTargetPitch()  return self._targetPitch end
function ShipFlightControlComponent:getYaw()          return self._yaw end
function ShipFlightControlComponent:getPitch()        return self._pitch end
function ShipFlightControlComponent:getRoll()         return self._roll end

-- SETTERS
function ShipFlightControlComponent:setTargetYaw(v)   self._targetYaw = v end
function ShipFlightControlComponent:setTargetPitch(v)  self._targetPitch = v end
function ShipFlightControlComponent:setYaw(v)          self._yaw = v end
function ShipFlightControlComponent:setPitch(v)        self._pitch = v end
function ShipFlightControlComponent:setRoll(v)         self._roll = v end

---Centre the aim and the axes, so the next steering starts from rest.
function ShipFlightControlComponent:reset()
    self._targetYaw, self._targetPitch, self._yaw, self._pitch, self._roll = 0, 0, 0, 0, 0
end

return ShipFlightControlComponent
