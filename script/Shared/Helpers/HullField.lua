---A hull's distance field: a coarse 3D grid round a ship's hull mesh, each cell the signed distance
---from it to the hull (negative inside), in the hull's radius, and the hull's outward normal there.
---The light round a ship under its travel drive (light/travel_volume.glsl) reads it to hug the hull
---and flow round it.
---
---The engine bakes it (`HullField.Bake`, render/hull_field.rs), once a mesh and again when the mesh
---changes: ships of one design share their hull mesh and so its field. The ship generator bakes it
---as it makes the hull, so a ship's field is ready before its drive ever spools up.
local HullField = {}

local Native = Core.FFI.Gen.HullField

-- Cells across the hull's width; along its length the grid keeps the cells square, up to a limit.
local CELLS_ACROSS = 16
local MAX_CELLS_ALONG = 56
-- The most cells a field has along each axis (the size of a slot of `HullFieldAtlas`).
HullField.MAX_CELLS = { CELLS_ACROSS, CELLS_ACROSS, MAX_CELLS_ALONG }
-- Margin round the hull's box, in its radius: beside it, ahead of the nose (-z) and behind (+z).
local MARGIN_SIDE, MARGIN_FRONT, MARGIN_BACK = 1.6, 1.2, 4.5
-- The distances a field holds, in the hull's radius: from `LOW` (deep inside) to `LOW + SPAN`.
HullField.LOW, HullField.SPAN = -1.0, 5.0

-- The fields baked, by mesh: { version, field } (field false for a mesh with nothing in it). Weak,
-- so a mesh that is gone takes its field with it.
local fields = setmetatable({}, { __mode = "k" })

---The field of `mesh`, baked now if it has none yet or the mesh changed since; nil for a mesh with
---nothing in it. Mesh space throughout (the ship's scale and pose are the caller's).
---@param mesh Mesh
---@return { native: HullField, nx: integer, ny: integer, nz: integer, lo: number[], hi: number[], radius: number, middle: number, length: number, centerX: number, centerY: number }|nil field `middle` and `length` are the hull's middle along z and its half length, `centerX`, `centerY` its middle across
function HullField.of(mesh)
    local version = mesh:getVersion()
    local entry = fields[mesh]
    if entry and entry.version == version then return entry.field or nil end
    local started = os.clock()
    local native = Native.Bake(mesh, CELLS_ACROSS, MAX_CELLS_ALONG, MARGIN_SIDE, MARGIN_FRONT, MARGIN_BACK,
        HullField.LOW, HullField.SPAN)
    local field = false
    if native ~= nil then
        local lo, hi = native:lo(), native:hi()
        field = {
            native = native,
            nx = native:nx(), ny = native:ny(), nz = native:nz(),
            lo = { lo.x, lo.y, lo.z }, hi = { hi.x, hi.y, hi.z },
            radius = native:radius(), middle = native:middle(), length = native:length(),
            centerX = native:centerX(), centerY = native:centerY(),
        }
    end
    Log.Debug("[HullField] baked a %s field in %.2f ms", field and (field.nx .. "x" .. field.ny .. "x" .. field.nz) or "empty",
        (os.clock() - started) * 1000)
    fields[mesh] = { version = version, field = field }
    return field or nil
end

return HullField
