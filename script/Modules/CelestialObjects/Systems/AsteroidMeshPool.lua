--- AsteroidMeshPool — shared pool of asteroid LodMeshes.
--- Legacy: loads pre-generated meshes from res/mesh/asteroid/; if not found on
--- disk, generates and saves them for next time (`get`, `getFromSeed`).
--- Procedural: variants rolled by AsteroidProcMesh, grouped by size class,
--- generated once per run (`variantSet`).
--- Config.gen.asteroids.style (and styleByUse) picks which a use draws from.
---@class AsteroidMeshPool
local AsteroidMeshPool = {}

local AsteroidVariantSet = require("Modules.CelestialObjects.Systems.AsteroidVariantSet")

local pool = {}
local poolSize = 0

local MESH_DIR = "res/mesh/asteroid"
-- Procedural meshes saved by earlier runs (not in git; keyed by the spec's fingerprint)
local PROC_CACHE_DIR = "res/mesh/asteroid_proc"
local LOD_COUNT = 8

--- LOD distance ranges (RAW units) — single source of truth shared by the
--- pool, the generator (AsteroidMesh.lua, via getLodRanges()) and
--- AsteroidBeltRenderer. LodMesh:add squares these internally; get()
--- takes the squared distance. LOD 0 = highest detail, used up to 2000
--- units from the camera.
local LOD_RANGES = {
    { 0,       2000 },
    { 2000,    8000 },
    { 8000,    30000 },
    { 30000,   100000 },
    { 100000,  500000 },
    { 500000,  2000000 },
    { 2000000, 10000000 },
    { 10000000, 1e16 },
}

--- Expose the LOD ranges (single source of truth) for the belt renderer,
--- benchmark tooling and the asteroid mesh generator.
---@return table Array of { min, max } raw-unit ranges (LOD 0 first)
function AsteroidMeshPool.getLodRanges()
    return LOD_RANGES
end

--- Initialize the pool with N asteroid mesh variants
---@param count number Number of variants (default 8)
---@param baseSeed number Base seed for generation (default 42)
function AsteroidMeshPool:init(count, baseSeed)
    count = count or 8
    baseSeed = baseSeed or 42

    if poolSize >= count then return end

    Log.Info("AsteroidMeshPool: loading %d asteroid mesh variants...", count)

    for i = 1, count do
        local lodMesh = LodMesh.Create()
        local allLoaded = true

        -- Try loading pre-cached LOD meshes from disk
        for lod = 0, LOD_COUNT - 1 do
            local path = string.format("%s/asteroid_%02d_lod%d.mesh", MESH_DIR, i, lod)
            if File.Exists(path) then
                local mesh = Mesh.Load(path)
                local r = LOD_RANGES[lod + 1]
                lodMesh:add(mesh, r[1], r[2])
            else
                allLoaded = false
                break
            end
        end

        if allLoaded then
            pool[i] = lodMesh
            Log.Info("  Variant %d: loaded from cache", i)
        else
            -- Generate and save
            Log.Info("  Variant %d: generating (first run)...", i)
            local seed = baseSeed + i * 7919
            local GenerateAsteroidMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidMesh")
            pool[i] = GenerateAsteroidMesh(seed, LOD_RANGES)

            -- Save each LOD level to disk for next time
            -- Query by the MIDPOINT of each RAW distance range, squared
            -- (get() takes squared distance; add() squares the range ends).
            for lod = 0, LOD_COUNT - 1 do
                local r = LOD_RANGES[lod + 1]
                local mid = (r[1] + r[2]) * 0.5
                local mesh = pool[i]:get(mid * mid)
                if mesh then
                    local path = string.format("%s/asteroid_%02d_lod%d.mesh", MESH_DIR, i, lod)
                    mesh:save(path)
                end
            end
            Log.Info("  Variant %d: saved to cache", i)
        end
    end

    poolSize = count
    Log.Info("AsteroidMeshPool: %d variants ready", poolSize)
end

--- Get a mesh variant by index (1-based, wraps around)
---@param index number
---@return LodMesh
function AsteroidMeshPool:get(index)
    if poolSize == 0 then self:init() end
    return pool[((index - 1) % poolSize) + 1]
end

--- Get a mesh variant based on a seed (deterministic selection)
---@param seed number
---@return LodMesh
function AsteroidMeshPool:getFromSeed(seed)
    if poolSize == 0 then self:init() end
    local idx = (math.abs(tonumber(seed) or 0) % poolSize) + 1
    return pool[idx]
end

--- Get pool size
---@return number
function AsteroidMeshPool:getSize()
    return poolSize
end

--- Clear the pool
function AsteroidMeshPool:clear()
    pool = {}
    poolSize = 0
    self.sets = nil
end

--- The generator a use draws from: Config.gen.asteroids.styleByUse[use], else
--- Config.gen.asteroids.style. LTHEORY_ASTEROIDS=legacy|procedural overrides both.
---@param use string|nil "belt" | "ring" | "field" | "ore"
---@return string "procedural"|"legacy"
function AsteroidMeshPool.styleFor(use)
    local env = os.getenv("LTHEORY_ASTEROIDS")
    if env == "legacy" or env == "procedural" then return env end
    local c = Config.gen.asteroids
    if not c then return "legacy" end
    return (use and c.styleByUse[use]) or c.style or "legacy"
end

local function legacySet(self)
    if poolSize == 0 then self:init() end
    local variants = {}
    for i = 1, poolSize do variants[i] = { lodMesh = pool[i] } end
    return AsteroidVariantSet("legacy", variants)
end

--- Generate the procedural variants (Config.gen.asteroids.pool per size class).
--- A variant whose generation fails is replaced by a legacy mesh.
local function proceduralSet(self)
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local c = Config.gen.asteroids
    local variants, totalMs, failed, cached = {}, 0, 0, 0
    local t0 = TimeStamp.Now()
    for ci, cls in ipairs(AsteroidProcMesh.SIZE_CLASSES) do
        for i = 1, c.pool[cls] or 0 do
            local seed = c.pool.seed + ci * 100003 + i * 7919
            local ok, spec = pcall(AsteroidProcMesh.roll, seed, { sizeClass = cls })
            local lodMesh, stats
            if ok then
                ok, lodMesh, stats = pcall(AsteroidProcMesh.generate, spec, LOD_RANGES, PROC_CACHE_DIR)
            end
            if ok and lodMesh then
                variants[#variants + 1] = { lodMesh = lodMesh, spec = spec, sizeClass = cls }
                totalMs = totalMs + stats.ms
                if stats.cached then cached = cached + 1 end
            else
                failed = failed + 1
                Log.Warn("AsteroidMeshPool: procedural variant %s/%d failed (%s), using a legacy mesh",
                    cls, i, tostring(ok and "no mesh" or lodMesh or spec))
                variants[#variants + 1] = { lodMesh = self:getFromSeed(seed), sizeClass = cls }
            end
        end
    end
    Log.Info("AsteroidMeshPool: %d procedural variants in %.0f ms (%d from the disk cache, %d fell back to legacy)",
        #variants, t0:getElapsedMs(), cached, failed)
    return AsteroidVariantSet("procedural", variants)
end

--- The variants a use draws from (built once per style and shared).
---@param use string|nil see styleFor
---@param style string|nil forces a style
---@return AsteroidVariantSet
function AsteroidMeshPool:variantSet(use, style)
    style = style or AsteroidMeshPool.styleFor(use)
    self.sets = self.sets or {}
    local set = self.sets[style]
    if not set then
        if style == "procedural" then
            local ok, res = pcall(proceduralSet, self)
            if ok then
                set = res
            else
                Log.Warn("AsteroidMeshPool: procedural pool failed (%s), using legacy", tostring(res))
                set = legacySet(self)
            end
        else
            set = legacySet(self)
        end
        self.sets[style] = set
    end
    return set
end

return AsteroidMeshPool
