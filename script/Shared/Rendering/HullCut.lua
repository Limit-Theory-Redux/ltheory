local CameraManager = require("Modules.Cameras.Managers.CameraManager")

---Hulls drawn only as far as they are in front of a plane: ships on their way through an opening. What is past it
---is left out, in the scene and in the star's shadow, and the opening's gas burns along the cut
---(res/shader/include/hull_cut.glsl). A ship's hull and each of its parts that is an entity of its own (turrets,
---moving parts) are cut by the same plane. Nothing is looked up while no hull is cut.
---@class HullCut
local HullCut = {}

---@class HullCutPlane
---@field at Position A point of the plane
---@field normal Vec3f Unit length, toward the side that shows
---@field width number How wide the line of gas along the cut is (game units)
---@field gone number How far the ship has gone through (0..1)
---@field inside number|nil The radius of the opening round `at` through which what is past the plane shows too

---@type table<integer, HullCutPlane>
local cuts = {}
local count = 0

---Cuts the hulls of `ids` (entity ids) by `plane`, which its owner may go on changing.
---@param ids integer[]
---@param plane HullCutPlane
function HullCut.set(ids, plane)
    for _, id in ipairs(ids) do
        if not cuts[id] then count = count + 1 end
        cuts[id] = plane
    end
end

---Draws the hulls of `ids` whole again.
---@param ids integer[]
function HullCut.lift(ids)
    for _, id in ipairs(ids) do
        if cuts[id] then count = count - 1 end
        cuts[id] = nil
    end
end

function HullCut.clear()
    cuts, count = {}, 0
end

---The plane that cuts an entity's hull, or nil.
---@param id integer
---@return HullCutPlane|nil
function HullCut.of(id)
    if count == 0 then return nil end
    return cuts[id]
end

---How far the plane is from the eye along its normal (camera-relative places in front of it are farther).
---@param plane HullCutPlane
---@param eye Position
---@return number
function HullCut.distance(plane, eye)
    local n, p = plane.normal, plane.at
    return (p.x - eye.x) * n.x + (p.y - eye.y) * n.y + (p.z - eye.z) * n.z
end

---An axis across the plane's normal, as the shader makes it (include/hull_cut `cutAxis`).
---@param n Vec3f
---@return number, number, number
local function axisOf(n)
    if math.abs(n.y) < 0.9 then
        local l = math.sqrt(n.x * n.x + n.z * n.z)
        return -n.z / l, 0, n.x / l
    end
    local l = math.sqrt(n.y * n.y + n.z * n.z)
    return 0, n.z / l, -n.y / l
end

-- With a part that shows past the plane, the line's width goes by the opening (its radii), and stands for it.
local INSIDE_LINE = 0.05

---Fills the values the hull's shader cuts by (`drawUser[5]`, `drawUser[6]`).
---@param entity Entity
---@param user ffi.cdata* A `Vec4f[7]`
function HullCut.write(entity, user)
    local plane = count > 0 and cuts[entity.id]
    if not plane then
        user[6].w = 0
        return
    end
    local n, eye = plane.normal, CameraManager:getEye()
    local off = HullCut.distance(plane, eye)
    user[5].x, user[5].y, user[5].z, user[5].w = n.x, n.y, n.z, off
    user[6].x, user[6].w = plane.gone, plane.width
    if not plane.inside then return end
    -- The opening's middle, from the foot of the eye on the plane, along the axes `cutAxis` makes there.
    local ax, ay, az = axisOf(n)
    local bx, by, bz = n.y * az - n.z * ay, n.z * ax - n.x * az, n.x * ay - n.y * ax
    local dx, dy, dz = plane.at.x - eye.x - n.x * off, plane.at.y - eye.y - n.y * off, plane.at.z - eye.z - n.z * off
    user[6].y, user[6].z = dx * ax + dy * ay + dz * az, dx * bx + dy * by + dz * bz
    user[6].w = -INSIDE_LINE * plane.inside
end

return HullCut
