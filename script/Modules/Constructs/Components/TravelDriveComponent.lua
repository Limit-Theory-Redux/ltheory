local Component = require("Core.ECS.Component")
local StateMachine = require("Shared.Helpers.StateMachine")

--- Travel drive lifecycle:
---
---   idle -----> charging -----> active -----> decelerating -----> idle
---     |            |               |                 |
---     |--active--->|               '--idle---------->|
---     |            '--idle / decel-------------------|
---     '---------------------------------active/chg---'
---@enum TravelDriveState
local TravelDriveState = {
    Idle         = "idle",
    Charging     = "charging",
    Active       = "active",
    Decelerating = "decelerating",
}

local DRIVE_TRANSITIONS = {
    [TravelDriveState.Idle]         = { [TravelDriveState.Charging] = true, [TravelDriveState.Active] = true },
    [TravelDriveState.Charging]     = { [TravelDriveState.Active] = true, [TravelDriveState.Decelerating] = true, [TravelDriveState.Idle] = true },
    [TravelDriveState.Active]       = { [TravelDriveState.Decelerating] = true, [TravelDriveState.Idle] = true },
    [TravelDriveState.Decelerating] = { [TravelDriveState.Idle] = true, [TravelDriveState.Active] = true, [TravelDriveState.Charging] = true },
}

---@class (exact) TravelDriveComponent: Component
---@field _fsm StateMachine
---@field _state string
---@field _chargeTime number
---@field _currentMult number
---@field _activeTime number
---@field _chargeNeeded number|nil seconds this charge needs
---@field phased boolean|nil
---@field State table<string, TravelDriveState>
local TravelDriveComponent = Subclass("TravelDriveComponent", Component, function(self)
    self:setComponentName("TravelDrive")

    self._fsm         = StateMachine.new("TravelDrive", TravelDriveState.Idle, DRIVE_TRANSITIONS)
    self._state       = TravelDriveState.Idle
    self._chargeTime  = 0
    self._currentMult = 1.0
    self._activeTime  = 0
end)

---@class (exact) TravelDriveComponent
---@overload fun(): TravelDriveComponent

TravelDriveComponent.State = TravelDriveState

-- GETTERS
function TravelDriveComponent:getState()       return self._fsm:get() end
function TravelDriveComponent:getChargeTime()   return self._chargeTime end
function TravelDriveComponent:getCurrentMult()  return self._currentMult end
function TravelDriveComponent:getActiveTime()   return self._activeTime end

-- STATE TRANSITIONS
---@param to string TravelDriveState
---@param why string|nil
---@return boolean moved
function TravelDriveComponent:transition(to, why)
    local ok = self._fsm:to(to, why)
    if ok then self._state = self._fsm:get() end
    return ok
end

---@param v string TravelDriveState
function TravelDriveComponent:setState(v)
    self:transition(v)
end

--- Force back to idle without transition checks (reset / docking / respawn).
function TravelDriveComponent:resetState()
    self._fsm:reset(TravelDriveState.Idle)
    self._state = TravelDriveState.Idle
end

---@param v number
function TravelDriveComponent:setChargeTime(v)  self._chargeTime = v end
---@param v number
function TravelDriveComponent:setCurrentMult(v) self._currentMult = v end
---@param v number
function TravelDriveComponent:setActiveTime(v)  self._activeTime = v end
--- Seconds this charge needs (longer deep in a gravity well).
---@param v number|nil
function TravelDriveComponent:setChargeNeeded(v) self._chargeNeeded = v end

--- Get charge progress (0-1)
---@return number
function TravelDriveComponent:getChargeProgress()
    local cfg = Config.game.travelDrive
    local st = self._fsm:get()
    if st == TravelDriveState.Charging then
        return self._chargeTime / (self._chargeNeeded or cfg.chargeRequired)
    elseif st == TravelDriveState.Active then
        return 1.0
    end
    return 0.0
end

--- Is the drive currently active (providing speed boost)?
---@return boolean
function TravelDriveComponent:isActive()
    return self._fsm:is(TravelDriveState.Active)
end

return TravelDriveComponent
