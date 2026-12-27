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

---Fills the values the hull's shader cuts by (`drawUser[5]`, `drawUser[6]`).
---@param entity Entity
---@param user ffi.cdata* A `Vec4f[7]`
function HullCut.write(entity, user)
    local plane = count > 0 and cuts[entity.id]
    if not plane then
        user[6].w = 0
        return
    end
    local n = plane.normal
    user[5].x, user[5].y, user[5].z = n.x, n.y, n.z
    user[5].w = HullCut.distance(plane, CameraManager:getEye())
    user[6].x, user[6].w = plane.gone, plane.width
end

return HullCut
