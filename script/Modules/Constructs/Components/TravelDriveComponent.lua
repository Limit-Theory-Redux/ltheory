local Component = require("Core.ECS.Component")

---A ship whose drive runs with its wing's: the ship that leads it, and the way from the ship to its slot (game
---units).
---@class DriveWing
---@field lead Entity
---@field x number
---@field y number
---@field z number

---@class TravelDriveComponent: Component
---@overload fun(): TravelDriveComponent
local TravelDriveComponent = Subclass("TravelDriveComponent", Component, function(self)
    self:setComponentName("TravelDrive")

    self._state      = "idle"  -- idle, charging, active, decelerating
    self._chargeTime  = 0     -- seconds it has charged, less what hits knocked out
    self._lostCharge  = 0     -- seconds of charge hits have knocked out of a running drive
    self._strength    = nil   -- the damage to its hull that empties a full drive (the config's share of the hull when nil)
    self._currentMult = 1.0
    self._activeTime  = 0     -- seconds active, or into the drop out while decelerating
    self._dropMult    = 1.0   -- the multiplier the drop out started from
    self._settleTime  = 0     -- seconds the drive's drag goes on slowing the ship after it is let go
    self._held        = false -- whether a full charge waits before the drive runs
    self._wing        = nil   -- the leader whose drive carries this ship along, and how far its slot is off
    self._paceSpeed   = nil   -- the most speed the drive gives, for the slowest ship of the wing it carries
    self._paceDoubleS = nil   -- the least time its speed takes to double, for the same
    self._wantX, self._wantY, self._wantZ = 0, 0, 0 -- the velocity a running drive heads for
    self._reserved    = false -- whether it charges for something else (`WormholeDriveSystem`) and takes no request
    self._shake       = 0     -- how hard hits have just shaken the drive's field (0-1), dying down
end)

-- GETTERS
function TravelDriveComponent:getState()       return self._state end
function TravelDriveComponent:getChargeTime()   return self._chargeTime end
function TravelDriveComponent:getLostCharge()   return self._lostCharge end
---@return number|nil
function TravelDriveComponent:getStrength()     return self._strength end
function TravelDriveComponent:getCurrentMult()  return self._currentMult end
function TravelDriveComponent:getActiveTime()   return self._activeTime end
function TravelDriveComponent:getDropMult()     return self._dropMult end
function TravelDriveComponent:getSettleTime()   return self._settleTime end
function TravelDriveComponent:getShake()        return self._shake end
---@return boolean
function TravelDriveComponent:isHeld()          return self._held end
---@return boolean
function TravelDriveComponent:isReserved()      return self._reserved end
---@return DriveWing|nil
function TravelDriveComponent:getWing()         return self._wing end
---@return number|nil speed, number|nil doubleS
function TravelDriveComponent:getPace()         return self._paceSpeed, self._paceDoubleS end
---@return number, number, number
function TravelDriveComponent:getWanted()       return self._wantX, self._wantY, self._wantZ end

-- SETTERS
function TravelDriveComponent:setState(v)       self._state = v end
function TravelDriveComponent:setChargeTime(v)  self._chargeTime = v end
function TravelDriveComponent:setLostCharge(v)  self._lostCharge = v end
function TravelDriveComponent:setStrength(v)    self._strength = v end
function TravelDriveComponent:setCurrentMult(v) self._currentMult = v end
function TravelDriveComponent:setActiveTime(v)  self._activeTime = v end
function TravelDriveComponent:setDropMult(v)    self._dropMult = v end
function TravelDriveComponent:setSettleTime(v)  self._settleTime = v end
function TravelDriveComponent:setShake(v)       self._shake = v end
function TravelDriveComponent:setHeld(v)        self._held = v end
function TravelDriveComponent:setReserved(v)    self._reserved = v end
---@param v DriveWing|nil
function TravelDriveComponent:setWing(v)        self._wing = v end
---@param speed number|nil
---@param doubleS number|nil
function TravelDriveComponent:setPace(speed, doubleS) self._paceSpeed, self._paceDoubleS = speed, doubleS end
function TravelDriveComponent:setWanted(x, y, z) self._wantX, self._wantY, self._wantZ = x, y, z end

--- How full the drive is (0-1): how far it has charged, and what hits left of it once it runs.
---@return number
function TravelDriveComponent:getChargeProgress()
    local cfg = Config.game.travelDrive
    if self._state == "charging" then
        return self._chargeTime / cfg.chargeRequired
    elseif self._state == "active" then
        return (math.max(0, 1 - self._lostCharge / cfg.chargeRequired))
    end
    return 0.0
end

--- Is the drive currently active (providing speed boost)?
---@return boolean
function TravelDriveComponent:isActive()
    return self._state == "active"
end

return TravelDriveComponent
