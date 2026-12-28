---Where a hull's surface is, and which way it faces, where only its body is known.
local HullSide = {}

local RaycastHelper = require("Shared.Helpers.RaycastHelper")

---Where something that came near a hull flying along `way` meets its plates: straight on, or else toward the
---hull's middle. `at` itself where neither finds a plate.
---@param world Physics
---@param body RigidBody
---@param radius number The hull's bounding radius
---@param at Position
---@param way Vec3f Its velocity
---@return Position
function HullSide.platesAt(world, body, radius, at, way)
    local c = body:getPos()
    local dx, dy, dz = c.x - at.x, c.y - at.y, c.z - at.z
    local speed = math.sqrt(way.x * way.x + way.y * way.y + way.z * way.z)
    if speed > 0 then
        local k = (math.sqrt(dx * dx + dy * dy + dz * dz) + radius) / speed
        local onward = Position(at.x + way.x * k, at.y + way.y * k, at.z + way.z * k)
        local hit = RaycastHelper:castSegment(world, at, onward)
        if hit and hit.body == body then return hit.position end
    end
    local hit = RaycastHelper:castSegment(world, at, c)
    return hit and hit.body == body and hit.position or at
end

---How far `v` lies out between the bounds `lower` and `upper`: the pull of a rounded box's side on the way out of it.
local function along(v, lower, upper)
    local half = math.max((upper - lower) * 0.5, 1e-9)
    local q = (v - (lower + upper) * 0.5) / half
    return q * q * q * q * q / half
end

---The way out of the body at `at`, about the way what a hit throws off leaves: that of a rounded box round it,
---so a hit on a long hull's flank faces sideways, not along the line from its middle.
---@param body RigidBody
---@param at Position|Vec3f in the world
---@return Vec3f unit, in the world
function HullSide.at(body, at)
    local p, rot = body:getPos(), body:getRot()
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local o = rot:inverse():mulV(Vec3f(at.x - p.x, at.y - p.y, at.z - p.z))
    local x, y = along(o.x, box.lowerx, box.upperx), along(o.y, box.lowery, box.uppery)
    local z = along(o.z, box.lowerz, box.upperz)
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-12 then return (Vec3f(0, 1, 0)) end
    return rot:mulV(Vec3f(x / length, y / length, z / length))
end

return HullSide
