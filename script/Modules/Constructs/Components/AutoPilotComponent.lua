local Component = require("Core.ECS.Component")
local StateMachine = require("Shared.Helpers.StateMachine")

---@enum AutoPilotMode
local AutoPilotMode = {
    Idle     = "idle",
    Approach = "approach",
    Orbit    = "orbit",
}

local MODE_TRANSITIONS = {
    [AutoPilotMode.Idle]     = { [AutoPilotMode.Approach] = true, [AutoPilotMode.Orbit] = true },
    [AutoPilotMode.Approach] = { [AutoPilotMode.Idle] = true, [AutoPilotMode.Orbit] = true },
    [AutoPilotMode.Orbit]    = { [AutoPilotMode.Idle] = true, [AutoPilotMode.Approach] = true },
}

---@param self AutoPilotComponent
local function initAutoPilotComponent(self)
    self:setComponentName("AutoPilot")

    self._fsm          = StateMachine.new("AutoPilot", AutoPilotMode.Idle, MODE_TRANSITIONS)
    self._active       = false
    self._targetEntity = nil
    self._targetPos    = nil     -- Position (f64)
    self._arrivalRange = 0
    self._elapsed      = 0
    self._localOffsetX = nil     -- for tracking targets on orbiting bodies
    self._localOffsetZ = nil
    self._parentEntity = nil

    -- Computed nav data (written by AutoPilotSystem, read by map/HUD)
    self.interceptPos  = nil     -- predicted intercept position
    self.distance      = 0       -- distance to target
    self.eta           = 0       -- estimated time of arrival (seconds)
    self._etaAge       = nil     -- seconds since the eta was worked out
    self.targetVelX    = 0       -- computed target velocity
    self.targetVelY    = 0
    self.targetVelZ    = 0
    self._prevTargetPos = nil    -- for velocity computation
end

---@class (exact) AutoPilotComponent: Component
---@field _fsm StateMachine
---@field _active boolean
---@field _targetEntity Entity|nil
---@field _targetPos Position|nil
---@field _arrivalRange number
---@field _requestedArrival number|nil
---@field _elapsed number
---@field _mode string|nil
---@field _orbitRange number|nil
---@field _orbitNormal { x: number, y: number, z: number }|Vec3f|nil
---@field _localOffsetX number|nil
---@field _localOffsetZ number|nil
---@field _parentEntity Entity|nil
---@field _prevTargetPos Position|nil
---@field _detourBody Entity|string|nil
---@field _detourAxis { x: number, y: number, z: number }|Vec3f|nil
---@field _detourBestDist number|nil
---@field _detourStall number|nil
---@field detourPos Position|nil
---@field detourAround string|nil
---@field _stuckPrevDist number|nil
---@field _stuckTime number|nil
---@field interceptPos Position|nil
---@field distance number
---@field eta number
---@field _etaAge number|nil
---@field _avoidTime number|nil
---@field _avoidX number|nil
---@field _avoidY number|nil
---@field _avoidZ number|nil
---@field _avoidAmount number|nil
---@field targetVelX number
---@field targetVelY number
---@field targetVelZ number
---@field warpTargetMult number|nil
---@field warpBaseSpeed number|nil
---@field Mode table<string, AutoPilotMode>
local AutoPilotComponent = Subclass("AutoPilotComponent", Component, initAutoPilotComponent)

---@class (exact) AutoPilotComponent
---@overload fun(): AutoPilotComponent

AutoPilotComponent.Mode = AutoPilotMode

--- Clear transient flight/detour/avoidance/warp state whenever switching modes
--- or disengaging so stale state never leaks across autopilot engagements.
function AutoPilotComponent:clearFlightState()
    self._targetEntity = nil
    self._targetPos = nil
    self._requestedArrival = nil
    self._orbitRange = nil
    self._orbitNormal = nil
    self._parentEntity = nil
    self._localOffsetX = nil
    self._localOffsetZ = nil
    self._prevTargetPos = nil
    self._etaAge = nil
    self.eta = 0
    self._avoidTime = nil
    self._avoidX, self._avoidY, self._avoidZ = nil, nil, nil
    self._avoidAmount = nil
    self._detourBody = nil
    self._detourAxis = nil
    self._detourStall = 0
    self._detourBestDist = nil
    self.targetVelX = 0
    self.targetVelY = 0
    self.targetVelZ = 0
    self.warpTargetMult = nil
    self.warpBaseSpeed = nil
    self._elapsed = 0
end

--- Transition to a new AutoPilotMode (`idle`, `approach`, or `orbit`).
---@param mode string AutoPilotMode
---@param why string|nil
---@return boolean
function AutoPilotComponent:setMode(mode, why)
    local ok = self._fsm:to(mode, why)
    if ok then
        self._active = (mode ~= AutoPilotMode.Idle)
        self._mode = (mode == AutoPilotMode.Orbit) and "orbit" or nil
    end
    return ok
end

---@return string AutoPilotMode
function AutoPilotComponent:getMode()           return self._fsm:get() end

-- GETTERS
function AutoPilotComponent:isActive()         return not self._fsm:is(AutoPilotMode.Idle) end
function AutoPilotComponent:getTargetEntity()  return self._targetEntity end
function AutoPilotComponent:getTargetPos()     return self._targetPos end
function AutoPilotComponent:getArrivalRange()  return self._arrivalRange end
function AutoPilotComponent:getElapsed()       return self._elapsed end

-- SETTERS
---@param v boolean
function AutoPilotComponent:setActive(v)        self._active = v end
---@param v Entity|nil
function AutoPilotComponent:setTargetEntity(v)  self._targetEntity = v end
---@param v Position|nil
function AutoPilotComponent:setTargetPos(v)     self._targetPos = v end
---@param v number
function AutoPilotComponent:setArrivalRange(v)  self._arrivalRange = v end
---@param v number
function AutoPilotComponent:setElapsed(v)       self._elapsed = v end

--- Get target name for HUD display
---@return string
function AutoPilotComponent:getTargetName()
    if self._targetEntity then
        return tostring(self._targetEntity)
    elseif self._targetPos then
        return "Position"
    end
    return ""
end

return AutoPilotComponent
