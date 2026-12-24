---Which way a hull's surface faces at a point on it, where only its body is known: what a hit throws
---off leaves about that way.
local HullSide = {}

---The way out of the body at `at`: that of a rounded box round it, so a hit on a long hull's flank
---faces sideways, not along the line from its middle.
---@param body RigidBody
---@param at Position|Vec3f in the world
---@return Vec3f unit, in the world
function HullSide.at(body, at)
    local p, rot = body:getPos(), body:getRot()
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local o = rot:inverse():mulV(Vec3f(at.x - p.x, at.y - p.y, at.z - p.z))
    local function along(v, lower, upper)
        local half = math.max((upper - lower) * 0.5, 1e-9)
        local q = (v - (lower + upper) * 0.5) / half
        return q * q * q * q * q / half
    end
    local x, y = along(o.x, box.lowerx, box.upperx), along(o.y, box.lowery, box.uppery)
    local z = along(o.z, box.lowerz, box.upperz)
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-12 then return Vec3f(0, 1, 0) end
    return rot:mulV(Vec3f(x / length, y / length, z / length))
end

return HullSide
