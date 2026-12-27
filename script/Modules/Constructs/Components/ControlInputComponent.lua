local Component = require("Core.ECS.Component")

---@alias ControlAxis number A normalised control value in [-1, 1]

--- What a ship is asked to do this frame. Whatever steers the ship writes it, and
--- actuation systems read it. Axes are levels the writer sets every frame; the drive
--- request is an edge that the travel drive system consumes.
---@class ControlInputComponent: Component
---@overload fun(): ControlInputComponent
local ControlInputComponent = Subclass("ControlInputComponent", Component, function(self)
    self:setComponentName("ControlInput")

    self._thrustForward = 0
    self._thrustRight   = 0
    self._thrustUp      = 0
    self._pitch         = 0
    self._yaw           = 0
    self._roll          = 0
    self._boost         = 0 -- [0, 1]

    -- The share of the ship's torque the turning axes were worked out for; nil for the one it has as they act.
    self._turnGain      = nil

    self._driveRequest  = Enums.TravelDriveRequest.None
    self._driveSpeedCap = nil -- speed multiplier >= 1 the drive may reach, nil for no cap
    -- The share of the drive's local top multiplier the pilot asks for, on a log scale (0: the ship's
    -- own top speed, 1: the drive's full speed where it is); nil for full speed.
    self._driveThrottle = nil
end)

-- GETTERS
---@return ControlAxis
function ControlInputComponent:getThrustForward() return self._thrustForward end
---@return ControlAxis
function ControlInputComponent:getThrustRight() return self._thrustRight end
---@return ControlAxis
function ControlInputComponent:getThrustUp() return self._thrustUp end
---@return ControlAxis
function ControlInputComponent:getPitch() return self._pitch end
---@return ControlAxis
function ControlInputComponent:getYaw() return self._yaw end
---@return ControlAxis
function ControlInputComponent:getRoll() return self._roll end
---@return number
function ControlInputComponent:getBoost() return self._boost end
---@return number|nil
function ControlInputComponent:getTurnGain() return self._turnGain end
---@return integer
function ControlInputComponent:getDriveRequest() return self._driveRequest end
---@return number|nil
function ControlInputComponent:getDriveSpeedCap() return self._driveSpeedCap end
---@return number|nil
function ControlInputComponent:getDriveThrottle() return self._driveThrottle end

-- SETTERS
---@param v ControlAxis
function ControlInputComponent:setThrustForward(v) self._thrustForward = v end
---@param v ControlAxis
function ControlInputComponent:setThrustRight(v) self._thrustRight = v end
---@param v ControlAxis
function ControlInputComponent:setThrustUp(v) self._thrustUp = v end
---@param v ControlAxis
function ControlInputComponent:setPitch(v) self._pitch = v end
---@param v ControlAxis
function ControlInputComponent:setYaw(v) self._yaw = v end
---@param v ControlAxis
function ControlInputComponent:setRoll(v) self._roll = v end
---@param v number
function ControlInputComponent:setBoost(v) self._boost = v end
---@param v number|nil
function ControlInputComponent:setTurnGain(v) self._turnGain = v end
---@param v integer Enums.TravelDriveRequest
function ControlInputComponent:setDriveRequest(v) self._driveRequest = v end
---@param v number|nil
function ControlInputComponent:setDriveSpeedCap(v) self._driveSpeedCap = v end
---@param v number|nil 0..1, nil for full speed
function ControlInputComponent:setDriveThrottle(v) self._driveThrottle = v end

--- Zero every axis; the drive request and cap are left alone.
function ControlInputComponent:clearAxes()
    self._thrustForward = 0
    self._thrustRight   = 0
    self._thrustUp      = 0
    self._pitch         = 0
    self._yaw           = 0
    self._roll          = 0
    self._boost         = 0
    self._turnGain      = nil
end

return ControlInputComponent
