local Component = require("Core.ECS.Component")

---@class (exact) AsteroidBeltComponent: Component
---@field _asteroidData BeltAsteroidRecord[]
---@field _orbitRadius number
---@field _width number
---@field _lodMesh LodMesh|nil
---@field _fields AsteroidField[]
---@field _buckets integer[][]|nil
---@field _numBuckets integer|nil
---@overload fun(self: AsteroidBeltComponent, asteroidData: BeltAsteroidRecord[], orbitRadius: number, width: number, lodMesh?: LodMesh): AsteroidBeltComponent
---@overload fun(asteroidData: BeltAsteroidRecord[], orbitRadius: number, width: number, lodMesh?: LodMesh): AsteroidBeltComponent
local AsteroidBeltComponent = Subclass("AsteroidBeltComponent", Component, function(self, asteroidData, orbitRadius, width, lodMesh)
    self:setComponentName("AsteroidBelt")

    self._asteroidData = asteroidData or {}
    self._orbitRadius  = orbitRadius or 0
    self._width        = width or 0
    self._lodMesh      = lodMesh
    ---@type AsteroidField[] the belt's dense clusters (AsteroidBeltRenderer.generateBeltAsteroids)
    self._fields       = {}
end)

---@return AsteroidField[]
function AsteroidBeltComponent:getFields()         return self._fields end
---@param v AsteroidField[]
function AsteroidBeltComponent:setFields(v)        self._fields = v or {} end

---@return BeltAsteroidRecord[]
function AsteroidBeltComponent:getAsteroidData()  return self._asteroidData end
---@return number
function AsteroidBeltComponent:getOrbitRadius()    return self._orbitRadius end
---@return number
function AsteroidBeltComponent:getWidth()          return self._width end
---@return LodMesh|nil
function AsteroidBeltComponent:getLodMesh()        return self._lodMesh end

---@param v BeltAsteroidRecord[]
function AsteroidBeltComponent:setAsteroidData(v)  self._asteroidData = v end
---@param v number
function AsteroidBeltComponent:setOrbitRadius(v)   self._orbitRadius = v end
---@param v number
function AsteroidBeltComponent:setWidth(v)         self._width = v end
---@param v LodMesh|nil
function AsteroidBeltComponent:setLodMesh(v)       self._lodMesh = v end

---@return integer
function AsteroidBeltComponent:getCount()
    return #self._asteroidData
end

--- Build angular buckets for fast spatial lookup (call once after generation)
---@param numBuckets? integer
function AsteroidBeltComponent:buildBuckets(numBuckets)
    numBuckets = numBuckets or 360
    self._buckets = {}
    self._numBuckets = numBuckets
    for i = 1, numBuckets do self._buckets[i] = {} end

    for i, a in ipairs(self._asteroidData) do
        local angle = math.atan2(a.pz, a.px) -- -pi to pi
        local bucket = math.floor((angle + math.pi) / (2 * math.pi) * numBuckets) + 1
        bucket = math.max(1, math.min(numBuckets, bucket))
        table.insert(self._buckets[bucket], i)
    end
end

--- Get asteroid indices in a range of angular buckets
---@param angleMin number
---@param angleMax number
---@return integer[]
function AsteroidBeltComponent:getAsteroidsInAngleRange(angleMin, angleMax)
    if not self._buckets then self:buildBuckets() end
    ---@type integer[]
    local result = {}
    local nb = self._numBuckets or 360
    local buckets = self._buckets
    if not buckets then return result end
    local b1 = math.floor((angleMin + math.pi) / (2 * math.pi) * nb) + 1
    local b2 = math.floor((angleMax + math.pi) / (2 * math.pi) * nb) + 1
    b1 = math.max(1, math.min(nb, b1))
    b2 = math.max(1, math.min(nb, b2))

    if b1 <= b2 then
        for b = b1, b2 do
            for _, idx in ipairs(buckets[b]) do
                table.insert(result, idx)
            end
        end
    else
        -- Wraps around (e.g., 350° to 10°)
        for b = b1, nb do
            for _, idx in ipairs(buckets[b]) do
                table.insert(result, idx)
            end
        end
        for b = 1, b2 do
            for _, idx in ipairs(buckets[b]) do
                table.insert(result, idx)
            end
        end
    end
    return result
end

return AsteroidBeltComponent
