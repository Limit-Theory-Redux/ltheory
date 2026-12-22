-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) SensorField
---@field Create fun(): SensorField
SensorField = {}

---@return SensorField
function SensorField.Create() end

-- Forgets the objects. `rock_distance` (metres): a rock this near an
-- object adds to its background; `glare_cos`: the cosine of the glare's
-- half-angle round the star; `glare_min_distance`: objects nearer than
-- this are not hidden by the glare.
---@param rockDistance number
---@param glareCos number
---@param glareMinDistance number
function SensorField:clear(rockDistance, glareCos, glareMinDistance) end

-- An object at `x, y, z` metres from the sensor; `kind` 1 planet,
-- 2 asteroid, 3 star, 0 anything else. Returns its index.
---@param x number
---@param y number
---@param z number
---@param radius number
---@param kind integer
---@return integer
function SensorField:add(x, y, z, radius, kind) end

-- Works out every object's surroundings.
function SensorField:evaluate() end

---@return integer
function SensorField:getCount() end

---@param i integer
---@return boolean
function SensorField:isBlocked(i) end

---@param i integer
---@return number
function SensorField:getEm(i) end

---@param i integer
---@return number
function SensorField:getHeat(i) end

---@param i integer
---@return number
function SensorField:getLight(i) end

---@param i integer
---@return integer
function SensorField:getBy(i) end

---@param i integer
---@return integer
function SensorField:getRocks(i) end

---@param i integer
---@return integer
function SensorField:getPlanetsBehind(i) end

-- Forgets the merge candidates.
function SensorField:clearCandidates() end

-- An unresolved signal at `x, y, z` metres from the sensor.
---@param x number
---@param y number
---@param z number
function SensorField:addCandidate(x, y, z) end

-- Groups the candidates (see the module notes); returns how many groups.
---@param resolutionDegrees number
---@return integer
function SensorField:groupCandidates(resolutionDegrees) end

-- The group of the `i`th candidate (0-based).
---@param i integer
---@return integer
function SensorField:getGroup(i) end
