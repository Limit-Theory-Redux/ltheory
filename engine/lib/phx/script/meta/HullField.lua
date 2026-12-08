-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class HullField
HullField = {}

-- The field of `mesh`, its distances held from `low` to `low + span`
-- radii; none for a mesh with nothing in it.
---@param mesh Mesh
---@param cellsAcross integer
---@param maxAlong integer
---@param marginSide number
---@param marginFront number
---@param marginBack number
---@param low number
---@param span number
---@return HullField?
function HullField.Bake(mesh, cellsAcross, maxAlong, marginSide, marginFront, marginBack, low, span) end

---@return integer
function HullField:nx() end

---@return integer
function HullField:ny() end

---@return integer
function HullField:nz() end

-- The grid's near corner, mesh space.
---@return Vec3f
function HullField:lo() end

-- The grid's far corner, whole cells from its near one.
---@return Vec3f
function HullField:hi() end

-- Half the hull's widest side.
---@return number
function HullField:radius() end

-- The hull's middle along z.
---@return number
function HullField:middle() end

-- Half the hull's length along z.
---@return number
function HullField:length() end

-- The hull's middle along x.
---@return number
function HullField:centerX() end

-- The hull's middle along y.
---@return number
function HullField:centerY() end

-- Copies the cells into a slot of a larger RGBA8 grid `dst` (`width` by
-- `height` cells a layer, x fastest) whose corner is cell (`x`, `y`, 0)
-- and which is `sx` by `sy` by `sz` cells; the slot's cells beyond the
-- field read as far from any hull.
---@param dst integer[]
---@param dst_size integer
---@param width integer
---@param height integer
---@param x integer
---@param y integer
---@param sx integer
---@param sy integer
---@param sz integer
function HullField:writeSlot(dst, dst_size, width, height, x, y, sx, sy, sz) end
