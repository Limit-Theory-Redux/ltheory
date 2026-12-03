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
-- Procedural meshes saved by earlier runs (keyed by the spec's fingerprint), in the
-- player's data folder: the game's own folder may be read-only (an installed or
-- packaged game). Nil when there is no data folder: then nothing is cached.
local function procCacheDir()
    local files = Config.paths and Config.paths.files
    return files and (files .. "cache/asteroid_proc") or nil
end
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

-- Procedural meshes by key, built when a field first needs them (false: failed)
local procMeshes = {}

local function nameHash(str)
    local h = 7
    for i = 1, #str do h = (h * 131 + str:byte(i)) % 2147483629 end
    return h
end

--- A procedural mesh, shared by every field that draws it: the `i`th rock of
--- `archetype` in `sizeClass`, with chips and strata at `detail`. Built (or loaded
--- from the disk cache) on first use; nil when generation failed.
---@return table|nil { lodMesh, spec }
function AsteroidMeshPool:procMesh(sizeClass, archetype, i, detail)
    local key = string.format("%s:%s:%d:%.2f", sizeClass, archetype, i, detail)
    local entry = procMeshes[key]
    if entry ~= nil then return entry or nil end
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local seed = Config.gen.asteroids.pool.seed + nameHash(sizeClass .. archetype) % 100003 + i * 7919
    local ok, spec = pcall(AsteroidProcMesh.roll, seed, { sizeClass = sizeClass, archetype = archetype, detail = detail })
    local lodMesh, stats
    if ok then ok, lodMesh, stats = pcall(AsteroidProcMesh.generate, spec, LOD_RANGES, procCacheDir()) end
    if ok and lodMesh then
        local vok, veins = pcall(require("Modules.CelestialObjects.Systems.AsteroidOre").veinsFor, spec, stats.xform)
        if not vok then Log.Warn("AsteroidMeshPool: veins of %s failed (%s)", key, tostring(veins)) end
        entry = { lodMesh = lodMesh, spec = spec, veins = vok and veins or nil }
        if not stats.cached then
            Log.Info("AsteroidMeshPool: generated %s in %.0f ms", key, stats.ms)
        end
    else
        Log.Warn("AsteroidMeshPool: procedural %s failed (%s)", key, tostring(ok and "no mesh" or lodMesh or spec))
        entry = false
    end
    procMeshes[key] = entry
    return entry or nil
end

--- A field profile (Config.gen.asteroidProfiles) with Default's values where it has none.
---@param profile table|string|nil
---@return table
function AsteroidMeshPool.profile(profile)
    local profiles = Config.gen.asteroidProfiles
    if rawtype(profile) == "string" then profile = profiles[profile] end
    local base = profiles.Default
    if not profile or profile == base then return base end
    local out = {}
    for k, v in pairs(base) do out[k] = v end
    for k, v in pairs(profile) do out[k] = v end
    return out
end

--- The variants a field of `profile` draws from: its palette, per size class so
--- many meshes of the types its profile weights, each with a composition its
--- materials weight and a surface of its own (the meshes are shared between
--- fields; the surfaces are the field's). A mesh that failed is replaced by a
--- legacy one.
---@param profile table|string|nil
---@param seed integer
---@return AsteroidVariantSet
function AsteroidMeshPool:beltSet(profile, seed)
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local c = Config.gen.asteroids
    profile = AsteroidMeshPool.profile(profile)
    local rng = RNG.Create(seed)
    local variants = {}
    local t0 = TimeStamp.Now()
    for _, cls in ipairs(AsteroidProcMesh.SIZE_CLASSES) do
        local weights = profile.archetypes[cls] or c.archetypeWeights[cls]
        for _ = 1, (profile.palette and profile.palette[cls]) or 6 do
            local archetype = AsteroidProcMesh.pickWeighted(rng, AsteroidProcMesh.ARCHETYPES, weights)
            local i = rng:getInt(1, c.pool.perArchetype)
            local entry = self:procMesh(cls, archetype, i, (profile.detail or c.detail)[cls] or 1)
            -- Its composition: the profile's materials times the type's own leaning
            local own = c.compositionWeights[archetype] or {}
            local mix, total = {}, 0
            for _, comp in ipairs(AsteroidProcMesh.COMPOSITIONS) do
                mix[comp] = (profile.materials[comp] or 0) * ((own[comp] or 0) + 0.25)
                total = total + mix[comp]
            end
            if total <= 0 then mix = profile.materials end
            local composition = AsteroidProcMesh.pickWeighted(rng, AsteroidProcMesh.COMPOSITIONS, mix)
            if entry then
                variants[#variants + 1] = {
                    lodMesh = entry.lodMesh,
                    veins = entry.veins,
                    sizeClass = cls,
                    spec = {
                        archetype = archetype, composition = composition, sizeClass = cls, shape = entry.spec.shape,
                        surface = AsteroidProcMesh.rollSurface(rng:get31(), composition, profile.albedo),
                    },
                }
            else
                variants[#variants + 1] = { lodMesh = self:getFromSeed(seed + #variants), sizeClass = cls }
            end
        end
    end
    Log.Info("AsteroidMeshPool: field palette %s: %d variants in %.0f ms", profile.name or "?", #variants, t0:getElapsedMs())
    return AsteroidVariantSet("procedural", variants)
end

local function proceduralSet(self)
    return self:beltSet(Config.gen.asteroidProfiles.Default, Config.gen.asteroids.pool.seed)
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
