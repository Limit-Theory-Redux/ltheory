---Segment raycast wrapper over the physics world.
---Casts origin->target, skips ignored and NULL bodies by advancing past them
---(bounded by maxIgnoredHits), and returns a normalized hit record
---(RaycastHit). Used for line-of-sight and impact
---checks.
local ffi = require("ffi")

local NULL_RIGID_BODY = nil
local hasNullRigidBody = false
local nullRigidBodyChecked = false
local ROOT_EPSILON = 0.000001
local DEFAULT_ADVANCE_EPSILON = 0.001
local DEFAULT_MAX_IGNORED_HITS = 8

---@class (exact) RaycastHelper
---@overload fun(): RaycastHelper
local RaycastHelper = Class("RaycastHelper", function() end)

---@param body RigidBody|nil
---@return boolean
local function isNullBody(body)
    if body == nil then
        return true
    end
    if not nullRigidBodyChecked then
        nullRigidBodyChecked = true
        local ok, nullBody = pcall(ffi.cast, "RigidBody*", nil)
        if ok then
            NULL_RIGID_BODY = nullBody
            hasNullRigidBody = true
        end
    end
    return hasNullRigidBody and body == NULL_RIGID_BODY
end

---@class (exact) RaycastOptions
---@field ignoreBody? RigidBody a body the ray goes through
---@field ignoredBodies? RigidBody[] more of them
---@field shouldIgnore? fun(body: RigidBody): boolean true: the ray goes through it
---@field originEpsilon? number start this far along the ray
---@field advanceEpsilon? number past an ignored hit, carry on from this far beyond it
---@field maxIgnoredHits? integer give up after going through this many

---@class (exact) RaycastHit
---@field body RigidBody
---@field position Position where it hit
---@field normal Vec3f the surface there
---@field t number how far along the ray (0 to 1) from `rayOrigin`
---@field rayOrigin Position where the ray that hit started

---@param body RigidBody
---@param options RaycastOptions
---@return boolean
local function isIgnoredBody(body, options)
    if options.ignoreBody and body == options.ignoreBody then
        return true
    end
    if options.shouldIgnore and options.shouldIgnore(body) then
        return true
    end
    for _, ignoredBody in ipairs(options.ignoredBodies or {}) do
        if body == ignoredBody then
            return true
        end
    end
    return false
end

---@param ray { tMin: number, tMax: number, px: number, py: number, pz: number, dirx: number, diry: number, dirz: number }
---@param origin Position|Vec3f
---@param target Position|Vec3f
local function setRay(ray, origin, target)
    ray.tMin = 0
    ray.tMax = 1
    ray.px = origin.x
    ray.py = origin.y
    ray.pz = origin.z
    ray.dirx = target.x - origin.x
    ray.diry = target.y - origin.y
    ray.dirz = target.z - origin.z
end

---@param result RayCastResult
---@param rayOrigin Position
---@return RaycastHit|nil
local function makeHit(result, rayOrigin)
    local body = result.body
    if not body or isNullBody(body) then
        return nil
    end

    return {
        body = body,
        position = Position(result.posx, result.posy, result.posz),
        normal = Vec3f(result.normx, result.normy, result.normz),
        t = result.t,
        rayOrigin = rayOrigin,
    }
end

---@param world Physics
---@param origin Position|Vec3f
---@param target Position|Vec3f
---@param options RaycastOptions|nil
---@return RaycastHit|nil
function RaycastHelper:castSegment(world, origin, target, options)
    assert(world and origin and target)
    options = options or {}

    local dx = target.x - origin.x
    local dy = target.y - origin.y
    local dz = target.z - origin.z
    local lengthSquared = dx * dx + dy * dy + dz * dz
    if lengthSquared < ROOT_EPSILON then
        return nil
    end

    local length = math.sqrt(lengthSquared)
    local invLength = 1 / length
    local nx = dx * invLength
    local ny = dy * invLength
    local nz = dz * invLength
    local originEpsilon = options.originEpsilon or 0
    local advanceEpsilon = options.advanceEpsilon or DEFAULT_ADVANCE_EPSILON
    local maxIgnoredHits = options.maxIgnoredHits or DEFAULT_MAX_IGNORED_HITS
    -- Double precision: far from the origin a Vec3f ray start is kilometres off
    local rayOrigin = Position(
        origin.x + nx * originEpsilon,
        origin.y + ny * originEpsilon,
        origin.z + nz * originEpsilon)
    ---@type Ray
    local ray = Ray()
    local ignoredHits = 0

    while ignoredHits < maxIgnoredHits do
        local remainingX = target.x - rayOrigin.x
        local remainingY = target.y - rayOrigin.y
        local remainingZ = target.z - rayOrigin.z
        if remainingX * remainingX + remainingY * remainingY + remainingZ * remainingZ < ROOT_EPSILON then
            return nil
        end

        setRay(ray, rayOrigin, target)
        local hit = makeHit(world:rayCast(ray), rayOrigin)
        if not hit then
            return nil
        end

        if not isIgnoredBody(hit.body, options) then
            return hit
        end

        ignoredHits = ignoredHits + 1

        local nextOrigin = Position(
            hit.position.x + nx * advanceEpsilon,
            hit.position.y + ny * advanceEpsilon,
            hit.position.z + nz * advanceEpsilon)
        local progressX = nextOrigin.x - rayOrigin.x
        local progressY = nextOrigin.y - rayOrigin.y
        local progressZ = nextOrigin.z - rayOrigin.z
        if progressX * nx + progressY * ny + progressZ * nz <= 0 then
            return hit
        end
        rayOrigin = nextOrigin
    end

    return nil
end

return RaycastHelper()
