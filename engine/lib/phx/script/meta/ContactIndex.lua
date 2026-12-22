-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) ContactIndex
---@field Create fun(): ContactIndex
ContactIndex = {}

---@return ContactIndex
function ContactIndex.Create() end

-- Forgets every contact; the grid's cubes are `cell_size` on a side from now on.
---@param cellSize number
function ContactIndex:clear(cellSize) end

-- A contact at `x, y, z`, known to the caller as `index`.
---@param index integer
---@param x number
---@param y number
---@param z number
function ContactIndex:add(index, x, y, z) end

-- Contacts added.
---@return integer
function ContactIndex:getCount() end

-- Finds the contacts within `radius` of `x, y, z`, nearest first. Returns how many.
---@param x number
---@param y number
---@param z number
---@param radius number
---@return integer
function ContactIndex:query(x, y, z, radius) end

-- The caller's index of the `i`th contact the last query found (0-based, nearest first).
---@param i integer
---@return integer
function ContactIndex:getFound(i) end

-- How far the `i`th contact the last query found is from where it asked.
---@param i integer
---@return number
function ContactIndex:getFoundDistance(i) end
