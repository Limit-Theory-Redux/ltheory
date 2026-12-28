-- The attitude a ship takes where a flight ends: what a spec says, and the direction it gives.
-- Design: doc/script/nav/navigation.md

local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local NavAgentHelper      = require("Shared.Helpers.NavAgentHelper")
local NavTarget           = require("Shared.Helpers.NavTarget")
local PhysicsComponents   = require("Modules.Physics.Components")
local Registry            = require("Core.ECS.Registry")

---Exactly one of `lookAt`, `direction` and `relativeDirection`.
---@class NavArrivalFacing
---@field lookAt NavTarget|nil Where the nose points: an entity, as it moves, or a point
---@field direction Vec3d|nil A direction of the nose in world axes (+y up), any length but 0
---@field relativeDirection Vec3d|nil A direction of the nose in the order's target entity's own axes (right, up, forward), any length but 0
---@field up Vec3d|nil Where the ship's up rolls toward, about the nose, in the axes of `relativeDirection` when that is given and in world axes otherwise, any length but 0. Without it, or along the nose, the roll is left alone

---@class ArrivalFacingState
---@field lookAtId EntityId|nil
---@field lookAtPos Position|nil
---@field direction { x: number, y: number, z: number }|nil Unit
---@field up { x: number, y: number, z: number }|nil Unit
---@field relative boolean Whether `direction` and `up` are in the target entity's axes

---@class ArrivalFacing
local ArrivalFacing = {}

-- Degrees: the nose is on its direction, and the up on its own, within this angle.
ArrivalFacing.ALIGN_DEG = 2

local ALIGN_COS = math.cos(math.rad(ArrivalFacing.ALIGN_DEG))

-- The sine of the least angle between an up and the nose's direction for the up to set a roll. It is
-- above the least the flight controller rolls toward, by more than the nose may be off by.
local UP_MIN_SIN = 0.1

-- The world holds a nose toward a point: a direction is given as a point this many ship radii away,
-- far enough that the ship's drift while it turns does not move the direction.
local FACING_POINT_RADII = 1000

---@return { x: number, y: number, z: number }
local function unit(v)
    local length = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    assert(length > 0 and length < math.huge, "arriveFacing: a direction has a finite length, not 0")
    return { x = v.x / length, y = v.y / length, z = v.z / length }
end

---Checks a spec and copies what it says.
---@param spec NavArrivalFacing
---@param hasTargetEntity boolean Whether the order flies to an entity
---@return ArrivalFacingState
function ArrivalFacing.From(spec, hasTargetEntity)
    local forms = (spec.lookAt and 1 or 0) + (spec.direction and 1 or 0) + (spec.relativeDirection and 1 or 0)
    assert(forms == 1, "arriveFacing: exactly one of lookAt, direction and relativeDirection")
    local up = spec.up and unit(spec.up) or nil
    if spec.lookAt then
        local id, point = NavTarget.Split(spec.lookAt, "arriveFacing")
        return { lookAtId = id, lookAtPos = point, up = up, relative = false }
    end
    local relative = spec.relativeDirection ~= nil
    assert(not relative or hasTargetEntity, "arriveFacing: relativeDirection is for an entity target, not a point")
    return { direction = unit(spec.relativeDirection or spec.direction), up = up, relative = relative }
end

---The facing that turns a ship to a target it flies to; nil for a target a ship is left beside.
---@param target NavTarget
---@return NavArrivalFacing|nil
function ArrivalFacing.ToTarget(target)
    local isEntity = rawtype(target) == "table" and target.isValid ~= nil
    if isEntity and (target:get(ConstructComponents.SpaceStation) or target:get(CelestialComponents.Asteroid)) then
        return { lookAt = target }
    end
    return nil
end

---@param id EntityId
---@return RigidBody|nil
local function bodyOfId(id)
    local entity = Registry:getEntityById(id)
    local body = entity and entity:get(PhysicsComponents.RigidBody)
    return body and body:getRigidBody()
end

---A vector of the facing's axes in world axes.
---@param facing ArrivalFacingState
---@param v { x: number, y: number, z: number }
---@param targetId EntityId|nil The order's target entity
---@return number|nil x nil when the axes are a target's and it is gone
---@return number|nil y
---@return number|nil z
local function inWorld(facing, v, targetId)
    if not facing.relative then return v.x, v.y, v.z end
    local body = targetId and bodyOfId(targetId)
    if not body then return nil end
    local rot = body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return right.x * v.x + up.x * v.y + forward.x * v.z,
        right.y * v.x + up.y * v.y + forward.y * v.z,
        right.z * v.x + up.z * v.y + forward.z * v.z
end

---The unit direction the nose of a ship at `from` takes, as of now.
---@param facing ArrivalFacingState
---@param from Position
---@param radius gameunit The ship's
---@param targetId EntityId|nil The order's target entity
---@return number|nil x nil when there is no direction: the faced thing is gone, or inside the ship
---@return number|nil y
---@return number|nil z
function ArrivalFacing.DirectionFrom(facing, from, radius, targetId)
    if facing.direction then return inWorld(facing, facing.direction, targetId) end
    local at = facing.lookAtPos
    if facing.lookAtId then
        local entity = Registry:getEntityById(facing.lookAtId)
        at = entity and EntityPosition.Get(entity)
    end
    if not at then return nil end
    local x, y, z = at.x - from.x, at.y - from.y, at.z - from.z
    local length = math.sqrt(x * x + y * y + z * z)
    if length <= radius then return nil end
    return x / length, y / length, z / length
end

---The unit direction the ship's nose takes where it is, as of now.
---@param facing ArrivalFacingState
---@param ship RigidBody
---@param targetId EntityId|nil The order's target entity
---@return number|nil x As in `DirectionFrom`
---@return number|nil y
---@return number|nil z
function ArrivalFacing.Direction(facing, ship, targetId)
    return ArrivalFacing.DirectionFrom(facing, ship:getPos(), ship:getBoundingRadius(), targetId)
end

---The up to roll toward with the nose along (x, y, z), a unit vector.
---@param facing ArrivalFacingState
---@param targetId EntityId|nil The order's target entity
---@return number|nil x Unit; nil when the roll is left alone
---@return number|nil y
---@return number|nil z
local function rollUp(facing, targetId, x, y, z)
    if not facing.up then return nil end
    local ux, uy, uz = inWorld(facing, facing.up, targetId)
    if not ux then return nil end
    local along = ux * x + uy * y + uz * z
    if 1 - along * along < UP_MIN_SIN * UP_MIN_SIN then return nil end
    return ux, uy, uz
end

---@param facing ArrivalFacingState
---@param ship RigidBody
---@param targetId EntityId|nil The order's target entity
---@return boolean Whether nothing is left to turn: the nose and the up are on their directions, or there are none
function ArrivalFacing.IsSettled(facing, ship, targetId)
    local x, y, z = ArrivalFacing.Direction(facing, ship, targetId)
    if not x then return true end
    local rot = ship:getRot()
    local nose = rot:getForward()
    if nose.x * x + nose.y * y + nose.z * z < ALIGN_COS then return false end
    local ux, uy, uz = rollUp(facing, targetId, x, y, z)
    if not ux then return true end
    -- The roll is about the nose: what it can reach is the part of the up across the nose.
    local along = ux * nose.x + uy * nose.y + uz * nose.z
    local ax, ay, az = ux - along * nose.x, uy - along * nose.y, uz - along * nose.z
    local shipUp = rot:getUp()
    return shipUp.x * ax + shipUp.y * ay + shipUp.z * az >= ALIGN_COS * math.sqrt(ax * ax + ay * ay + az * az)
end

---Where the ship comes to rest, braking with the thrust an autopilot counts on
---(`FlightProfileHelper.steeredThrust`): a point its braking distance ahead of it, along its velocity
---against its goal's frame, or else its gravity well. Where it is, at rest. A point any nearer would be
---overshot.
---@param ship Entity With a rigid body
---@param frameBody RigidBody|nil The body the goal rides on
---@return Position
function ArrivalFacing.StopPoint(ship, frameBody)
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local fx, fy, fz
    if frameBody then
        local frame = frameBody:getVelocity()
        fx, fy, fz = frame.x, frame.y, frame.z
    else
        fx, fy, fz = NavAgentHelper.carriedVelocityOf(ship)
    end
    local v, at = rb:getVelocity(), rb:getPos()
    local x, y, z = v.x - fx, v.y - fy, v.z - fz
    local braking = FlightProfileHelper.steeredThrust(ConstructComponents.FlightProfile.ProfileOf(ship)) / rb:getMass()
    -- The distance is speed² / (2 a), along the velocity: the velocity times speed / (2 a).
    local k = math.sqrt(x * x + y * y + z * z) / (2 * braking)
    return (Position(at.x + x * k, at.y + y * k, at.z + z * k))
end

---Turns the agent's nose, and its up, onto the facing as of now; lets go of what has no direction.
---@param nav NavWorld
---@param slot integer
---@param facing ArrivalFacingState
---@param ship RigidBody
---@param targetId EntityId|nil The order's target entity
function ArrivalFacing.Aim(nav, slot, facing, ship, targetId)
    local x, y, z = ArrivalFacing.Direction(facing, ship, targetId)
    nav:clearFacing(slot)
    if not x then return end
    local from, reach = ship:getPos(), FACING_POINT_RADII * ship:getBoundingRadius()
    nav:setFacing(slot, Position(from.x + x * reach, from.y + y * reach, from.z + z * reach))
    local ux, uy, uz = rollUp(facing, targetId, x, y, z)
    if ux then nav:setUp(slot, Vec3d(ux, uy, uz)) end
end

return ArrivalFacing
