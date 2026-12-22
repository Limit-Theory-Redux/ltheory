-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) ShipPoints
---@field Create fun(): ShipPoints
ShipPoints = {}

---@return ShipPoints
function ShipPoints.Create() end

-- Forgets every point.
function ShipPoints:clear() end

-- The next point, in the hull's own space.
---@param x number
---@param y number
---@param z number
function ShipPoints:add(x, y, z) end

-- Points added.
---@return integer
function ShipPoints:getCount() end

-- Puts every point into the world, for the hull at `pos` turned by
-- `rot` and scaled by `scale`. Returns how many.
---@param pos Position
---@param rot Quat
---@param scale number
---@return integer
function ShipPoints:place(pos, rot, scale) end

-- Where the `i`th point went, the last `place`.
---@param i integer
---@return number
function ShipPoints:getX(i) end

---@param i integer
---@return number
function ShipPoints:getY(i) end

---@param i integer
---@return number
function ShipPoints:getZ(i) end
