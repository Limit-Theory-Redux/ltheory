-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) RockIndex
---@field Create fun(): RockIndex
RockIndex = {}

---@return RockIndex
function RockIndex.Create() end

-- Forgets every rock; the grid's cubes are `cell_size` on a side.
---@param cellSize number
function RockIndex:clear(cellSize) end

-- The next rock, resting at `x, y, z` from the belt's origin.
---@param x number
---@param y number
---@param z number
function RockIndex:add(x, y, z) end

-- Rocks added.
---@return integer
function RockIndex:getCount() end

-- Finds the `k` rocks nearest `x, y, z` within `radius`. Returns how many.
---@param x number
---@param y number
---@param z number
---@param radius number
---@param k integer
---@return integer
function RockIndex:nearest(x, y, z, radius, k) end

-- Finds every rock within `radius` of `x, y, z`. Returns how many.
---@param x number
---@param y number
---@param z number
---@param radius number
---@return integer
function RockIndex:within(x, y, z, radius) end

-- The rock (0-based, the order added) the last query found `i`th.
---@param i integer
---@return integer
function RockIndex:getFound(i) end

-- Its squared distance from where the query asked.
---@param i integer
---@return number
function RockIndex:getFoundDistSq(i) end
