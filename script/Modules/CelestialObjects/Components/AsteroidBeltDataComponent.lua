local Component = require("Core.ECS.Component")

---@class AsteroidBeltDataComponent: Component
---@overload fun(data: table, orbitRadius: number, width: number, lodMesh: LodMesh|nil, incl: number|nil, sigma: number|nil): AsteroidBeltDataComponent
local AsteroidBeltDataComponent = Subclass("AsteroidBeltDataComponent", Component,
    function(self, asteroidData, orbitRadius, width, lodMesh, inclination, sigma)
    self:setComponentName("AsteroidBeltData")

    self._asteroidData = asteroidData or {}
    self._orbitRadius  = orbitRadius or 0
    self._width        = width or 0
    self._lodMesh      = lodMesh
    -- The field's plane is turned about +x by this (radians), like
    -- AsteroidBeltRenderer.generateBeltAsteroids lays the rocks out
    self._inclination  = inclination or 0
    -- The rocks' spread across the plane (a gaussian's sigma, game units): a belt's 8% of its width, a
    -- planetary ring's its own few km (AsteroidBeltRenderer.generateBeltAsteroids)
    self._sigma        = sigma
end)

function AsteroidBeltDataComponent:getAsteroidData()  return self._asteroidData end
function AsteroidBeltDataComponent:getOrbitRadius()    return self._orbitRadius end
function AsteroidBeltDataComponent:getWidth()          return self._width end
function AsteroidBeltDataComponent:getLodMesh()        return self._lodMesh end
function AsteroidBeltDataComponent:getInclination()    return self._inclination end
function AsteroidBeltDataComponent:getSigma()          return self._sigma or 0.08 * self._width end

function AsteroidBeltDataComponent:setAsteroidData(v)  self._asteroidData, self._index, self._buckets = v, nil, nil end
function AsteroidBeltDataComponent:setOrbitRadius(v)   self._orbitRadius = v end
function AsteroidBeltDataComponent:setWidth(v)         self._width = v end
function AsteroidBeltDataComponent:setLodMesh(v)       self._lodMesh = v end

--- Marks rock `index` cleared: it keeps its place in the list (and its index), but is not one of the
--- field's rocks any more: not drawn, bucketed, nor made an entity (a base's clearance).
---@param index integer
function AsteroidBeltDataComponent:setCleared(index)
    local a = self._asteroidData[index]
    if a and not a.cleared then
        a.cleared = true
        self._index, self._buckets = nil, nil
    end
end

function AsteroidBeltDataComponent:getCount()
    return #self._asteroidData
end

--- Build angular buckets for fast spatial lookup (call once after generation)
function AsteroidBeltDataComponent:buildBuckets(numBuckets)
    numBuckets = numBuckets or 360
    self._buckets = {}
    self._numBuckets = numBuckets
    for i = 1, numBuckets do self._buckets[i] = {} end

    for i, a in ipairs(self._asteroidData) do
        if not a.cleared then
            local angle = math.atan2(a.pz, a.px) -- -pi to pi
            local bucket = math.floor((angle + math.pi) / (2 * math.pi) * numBuckets) + 1
            bucket = math.max(1, math.min(numBuckets, bucket))
            table.insert(self._buckets[bucket], i)
        end
    end
end

--- Get asteroid indices in a range of angular buckets
function AsteroidBeltDataComponent:getAsteroidsInAngleRange(angleMin, angleMax)
    if not self._buckets then self:buildBuckets() end
    local result = {}
    local nb = self._numBuckets
    local b1 = math.floor((angleMin + math.pi) / (2 * math.pi) * nb) + 1
    local b2 = math.floor((angleMax + math.pi) / (2 * math.pi) * nb) + 1
    b1 = math.max(1, math.min(nb, b1))
    b2 = math.max(1, math.min(nb, b2))

    if b1 <= b2 then
        for b = b1, b2 do
            for _, idx in ipairs(self._buckets[b]) do
                table.insert(result, idx)
            end
        end
    else
        -- Wraps around (e.g., 350° to 10°)
        for b = b1, nb do
            for _, idx in ipairs(self._buckets[b]) do
                table.insert(result, idx)
            end
        end
        for b = 1, b2 do
            for _, idx in ipairs(self._buckets[b]) do
                table.insert(result, idx)
            end
        end
    end
    return result
end

-- Angular buckets of the spatial index
local BUCKETS = 360

--- The rocks bucketed by their angle round the field's axis, with the extents of
--- the band they fill, for searches that need only the rocks near a point
--- (AsteroidFieldSystem). Angles and heights are in the field's own plane (its
--- rocks lie turned about +x by its inclination): `u` = x and `v` the other
--- in-plane axis, angle = atan2(v, u). Built on first use.
---@class AsteroidAngularIndex
---@field buckets integer[][] rock indices by bucket (1-based, from angle -pi)
---@field count integer buckets
---@field minR number the least and most distance of a rock from the axis
---@field maxR number
---@field maxH number the most distance of a rock from the plane
---@field cos number of the inclination
---@field sin number

---@return AsteroidAngularIndex
function AsteroidBeltDataComponent:angularIndex()
    local index = self._index
    if index then return index end
    local ci, si = math.cos(self._inclination or 0), math.sin(self._inclination or 0)
    local buckets = {}
    for i = 1, BUCKETS do buckets[i] = {} end
    local minR, maxR, maxH = math.huge, 0, 0
    for i, a in ipairs(self._asteroidData) do
        if not a.cleared then
            local v = -a.py * si + a.pz * ci
            local r = math.sqrt(a.px * a.px + v * v)
            minR, maxR = math.min(minR, r), math.max(maxR, r)
            maxH = math.max(maxH, math.abs(a.py * ci + a.pz * si))
            local b = math.floor((math.atan2(v, a.px) + math.pi) / (2 * math.pi) * BUCKETS) % BUCKETS + 1
            local list = buckets[b]
            list[#list + 1] = i
        end
    end
    index = { buckets = buckets, count = BUCKETS, minR = minR, maxR = maxR, maxH = maxH, cos = ci, sin = si }
    self._index = index
    return index
end

return AsteroidBeltDataComponent
