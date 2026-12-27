local Component = require("Core.ECS.Component")

---@class GravityWellComponent: Component
---@overload fun(linearDrag: number): GravityWellComponent
--- The gravity well a ship is in, kept by `GravityWellSystem`. A ship outside every well is in open space.
--- `linearDrag` (1/s) is the drag the ship's rigid body has; the system needs it to carry the ship.
local GravityWellComponent = Subclass("GravityWellComponent", Component, function(self, linearDrag)
    assert(type(linearDrag) == "number" and linearDrag >= 0, "a gravity well needs the ship's linear drag")
    self:setComponentName("GravityWell")

    self._linearDrag   = linearDrag
    self._bodyEntity   = nil        -- Entity the well belongs to, nil in open space
    self._bodyName     = nil        -- display name of that body
    self._zoneType     = Enums.GravityWellZone.OpenSpace
    self._prevBodyPos  = nil        -- Position of the body on the previous update, nil on entry
    -- The velocity the system has carried the ship at, game units per second; zero in open space.
    self._carriedX, self._carriedY, self._carriedZ = 0, 0, 0
end)

-- GETTERS
---@return number
function GravityWellComponent:getLinearDrag() return self._linearDrag end
---@return Entity|nil
function GravityWellComponent:getBodyEntity() return self._bodyEntity end
---@return GravityWellZone
function GravityWellComponent:getZoneType() return self._zoneType end
---@return Position|nil
function GravityWellComponent:getPrevBodyPos() return self._prevBodyPos end

--- The velocity the ship is carried at, in world space.
---@return gameunit vx, gameunit vy, gameunit vz Game units per second
function GravityWellComponent:getCarriedVelocity() return self._carriedX, self._carriedY, self._carriedZ end

--- Name for display: the body and its zone type, or "Open Space".
---@return string
function GravityWellComponent:getZoneName()
    if not self._bodyEntity then return "Open Space" end
    return self._bodyName .. " (" .. Enums.GravityWellZoneNames[self._zoneType]:lower() .. ")"
end

-- SETTERS
---@param linearDrag number
function GravityWellComponent:setLinearDrag(linearDrag) self._linearDrag = linearDrag end

---@param v Position|nil
function GravityWellComponent:setPrevBodyPos(v) self._prevBodyPos = v end

---@param vx gameunit
---@param vy gameunit
---@param vz gameunit
function GravityWellComponent:setCarriedVelocity(vx, vy, vz)
    self._carriedX, self._carriedY, self._carriedZ = vx, vy, vz
end

--- Put the ship in the well of `bodyEntity`.
---@param bodyEntity Entity
---@param bodyName string
---@param zoneType GravityWellZone
function GravityWellComponent:enter(bodyEntity, bodyName, zoneType)
    self._bodyEntity = bodyEntity
    self._bodyName = bodyName
    self._zoneType = zoneType
end

--- Put the ship in open space and forget the body it followed. The carried velocity stays until the
--- system has taken it off the ship.
function GravityWellComponent:leave()
    self._bodyEntity = nil
    self._bodyName = nil
    self._zoneType = Enums.GravityWellZone.OpenSpace
    self._prevBodyPos = nil
end

return GravityWellComponent
