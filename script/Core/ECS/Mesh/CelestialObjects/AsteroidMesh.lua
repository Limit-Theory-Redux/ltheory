-- Generator Utilities
local GenUtil = require('Core.ECS.Mesh.Util.GenUtil')

-- Utilities
local QuickProfiler = require('Shared.Tools.QuickProfiler')
local profiler = QuickProfiler("Generate Asteroid", false, false, false)

local LOD_COUNT = 8
local INITIAL_RES = 96
local LACUNARITY = 1.5
local OCCLUSION_RADIUS = 0.1

---@class (exact) AsteroidMeshJob
---@field lodMesh LodMesh
---@field _lodRanges number[][]
---@field _densityArgs { octaves: integer, seed: number, smoothness: number }
---@field _res number
---@field _lodIndex integer
---@field _density Tex3D|nil
---@field _mesh Mesh|nil
---@field _bakeJob MeshBakeJob|nil
---@field __index AsteroidMeshJob
local AsteroidMeshJob = {}
AsteroidMeshJob.__index = AsteroidMeshJob

function AsteroidMeshJob:_beginNextLod()
    local density = GenUtil.ShaderToTex3D('sdf/asteroid', floor(self._res), TexFormat.R32F, self._densityArgs)
    local field = SDF.FromTex3D(density)
    field:computeNormals()
    local mesh = field:toMesh()
    self._density = density
    self._mesh = mesh
    self._bakeJob = mesh:occlusionJob(density, OCCLUSION_RADIUS)
end

function AsteroidMeshJob:_completeCurrentLod()
    local mesh = self._mesh
    if mesh then
        local range = self._lodRanges[self._lodIndex]
        mesh:center()
        self.lodMesh:add(mesh, range[1], range[2])
    end
    self._density = nil
    self._mesh = nil
    self._bakeJob = nil
    self._res = self._res / LACUNARITY
    self._lodIndex = self._lodIndex + 1
end

--- Advance asteroid LOD occlusion baking by up to `budget` seconds of estimated
--- GPU work without blocking. Returns `true` once all LODs are ready.
---@param budget? number
---@return boolean
function AsteroidMeshJob:step(budget)
    if self._lodIndex > LOD_COUNT then
        return true
    end
    if not self._bakeJob then
        self:_beginNextLod()
    end
    local job = self._bakeJob
    if job and job:step(budget or 0.004) then
        self:_completeCurrentLod()
    end
    return self._lodIndex > LOD_COUNT
end

---@return number
function AsteroidMeshJob:progress()
    if self._lodIndex > LOD_COUNT then
        return 1.0
    end
    local done = self._lodIndex - 1
    local cur = self._bakeJob and self._bakeJob:progress() or 0.0
    return (done + cur) / LOD_COUNT
end

--- Finish any remaining LODs synchronously and return the completed `LodMesh`.
---@return LodMesh
function AsteroidMeshJob:finish()
    while self._lodIndex <= LOD_COUNT do
        if not self._bakeJob then
            self:_beginNextLod()
        end
        local job = self._bakeJob
        if job then
            job:finish()
        end
        self:_completeCurrentLod()
    end
    return self.lodMesh
end

---@param seed GameSeed
---@param lodRanges number[][]|nil Array of { min, max } raw-unit distance
--- ranges (LOD 0 first); defaults to the shared AsteroidMeshPool.LOD_RANGES
--- when omitted (lazy require avoids a load-order cycle).
---@return AsteroidMeshJob
local function GenerateAsteroidMeshJob(seed, lodRanges)
    local rng = RNG.Create(seed)
    local resolvedRanges = lodRanges
        or require("Modules.CelestialObjects.Systems.AsteroidMeshPool").getLodRanges()
    return setmetatable({
        lodMesh      = LodMesh.Create(),
        _lodRanges   = resolvedRanges,
        _densityArgs = {
            octaves    = 8,
            seed       = rng:getUniformRange(0, 1000),
            smoothness = 2.5,
        },
        _res         = INITIAL_RES,
        _lodIndex    = 1,
        _density     = nil,
        _mesh        = nil,
        _bakeJob     = nil,
    }, AsteroidMeshJob)
end

---@param seed GameSeed
---@param lodRanges number[][]|nil Array of { min, max } raw-unit distance
--- ranges (LOD 0 first); defaults to the shared AsteroidMeshPool.LOD_RANGES
--- when omitted (lazy require avoids a load-order cycle).
---@return LodMesh
local function GenerateAsteroidMesh(seed, lodRanges)
    -- Start Profiler
    profiler:start()

    -- Create RNG from seed
    --TODO: Replace use of RNG, If RNG Cache is created
    local rng = RNG.Create(seed)
    -- Create Mesh
    local asteroidMesh = LodMesh.Create()
    -- The asteroid density field's shader parameters
    local densityArgs = {
        octaves    = 8,
        seed       = rng:getUniformRange(0, 1000),
        smoothness = 2.5,
    }

    local res = INITIAL_RES -- resolution
    local lac = LACUNARITY

    -- LOD distances come from AsteroidMeshPool.LOD_RANGES (single source of
    -- truth): each LOD covers a raw-unit range from the camera; LodMesh:add
    -- squares these internally, and get() takes the squared distance.
    lodRanges = lodRanges
        or require("Modules.CelestialObjects.Systems.AsteroidMeshPool").getLodRanges()

    for i = 1, LOD_COUNT do
        local density = GenUtil.ShaderToTex3D('sdf/asteroid', floor(res), TexFormat.R32F, densityArgs)
        local field = SDF.FromTex3D(density)
        field:computeNormals()
        local mesh = field:toMesh()
        mesh:computeOcclusion(density, OCCLUSION_RADIUS)
        mesh:center()
        asteroidMesh:add(mesh, lodRanges[i][1], lodRanges[i][2])
        res = res / lac
    end

    -- Stop profiler
    profiler:stop()
    return asteroidMesh
end

---@class (exact) AsteroidMeshModule
---@field generateJob fun(seed: GameSeed, lodRanges?: number[][]): AsteroidMeshJob
---@overload fun(seed: GameSeed, lodRanges?: number[][]): LodMesh

local AsteroidMesh = setmetatable({
    generateJob = GenerateAsteroidMeshJob,
}, {
    ---@param _ { generateJob: fun(seed: GameSeed, lodRanges?: number[][]): AsteroidMeshJob }
    ---@param seed GameSeed
    ---@param lodRanges? number[][]
    ---@return LodMesh
    __call = function(_, seed, lodRanges)
        return GenerateAsteroidMesh(seed, lodRanges)
    end,
}) --[[@as AsteroidMeshModule]]

return AsteroidMesh
