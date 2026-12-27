-- The spheres of the terrain planets and moons, as rays see them. Over ground that lies below the sphere a ship
-- can be under it: a ray from or to there passes that body's sphere, and is stopped by one under all its ground.

---@class GroundSphere
---@field rb RigidBody
---@field x number the body's centre
---@field y number
---@field z number
---@field radius number its sphere's
---@field low number under all its ground; its radius where no ground lies below the sphere

local GroundSpheres = {
    ---@type Physics|nil the world the spheres are in
    world = nil,
    ---@type GroundSphere[]
    list = {},
}

---Whether a point is under a body's sphere and over the sphere under its ground: in a low valley.
local function inLow(body, p)
    local x, y, z = p.x - body.x, p.y - body.y, p.z - body.z
    local d = x * x + y * y + z * z
    return d < body.radius * body.radius and d > body.low * body.low
end

---Whether an end of the segment is under a body's sphere, so that the bodies' colliders don't answer for it.
---@param world Physics
---@param a Position
---@param b Position
---@return boolean
function GroundSpheres.under(world, a, b)
    if world ~= GroundSpheres.world then return false end
    for _, body in ipairs(GroundSpheres.list) do
        if inLow(body, a) or inLow(body, b) then return true end
    end
    return false
end

---The nearer of `hit` and the first of the bodies the segment from `from` to `to` enters; `origin` is the
---whole ray's start, which with `to` says whose sphere it passes.
---@param hit table|nil a `RaycastHelper` hit from `from`, of anything but these bodies
---@return table|nil
function GroundSpheres.nearer(hit, origin, from, to)
    local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
    local a = dx * dx + dy * dy + dz * dz
    if a <= 0 then return hit end
    local best, found, r = hit and hit.t or math.huge, nil, 0
    for _, body in ipairs(GroundSpheres.list) do
        local radius = (inLow(body, origin) or inLow(body, to)) and body.low or body.radius
        local fx, fy, fz = from.x - body.x, from.y - body.y, from.z - body.z
        local b = 2 * (fx * dx + fy * dy + fz * dz)
        local c = fx * fx + fy * fy + fz * fz - radius * radius
        local t = nil
        if c <= 0 then
            t = 0
        elseif b < 0 and b * b >= 4 * a * c then
            t = (-b - math.sqrt(b * b - 4 * a * c)) / (2 * a)
        end
        if t and t <= 1 and t < best then best, found, r = t, body, radius end
    end
    if not found then return hit end
    local position = Position(from.x + dx * best, from.y + dy * best, from.z + dz * best)
    local nx, ny, nz = position.x - found.x, position.y - found.y, position.z - found.z
    local n = math.max(math.sqrt(nx * nx + ny * ny + nz * nz), r * 1e-9)
    return { body = found.rb, position = position, normal = Vec3f(nx / n, ny / n, nz / n), t = best,
        rayOrigin = from }
end

return GroundSpheres
