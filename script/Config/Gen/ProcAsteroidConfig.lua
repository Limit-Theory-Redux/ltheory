-- (Loaded after GenConfig.lua, which creates Config.gen: config files load by name.)
-- Asteroid meshes (AsteroidMeshPool). Two generators share the pool's API:
--   legacy      the original one: one fractal-cell density, the same look for every
--               seed (Core.ECS.Mesh.CelestialObjects.AsteroidMesh), cached in res/mesh/asteroid
--   procedural  archetypes rolled from the seed (rubble piles, contact binaries,
--               elongated, cratered, shards, metallic) with compositions that colour
--               them (Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh)
-- `style` picks the generator everywhere; `styleByUse` overrides it per use. A
-- procedural variant that fails to generate falls back to a legacy mesh.
Config.gen.asteroids = {
    style = "procedural",
    -- Per use: belt (star-system belts), ring (planetary rings), field (rocks that
    -- become entities near the player), ore (mining scenarios and testbeds)
    styleByUse = {},

    -- The procedural pool: variants per size class, shared by every belt and ring.
    -- A rock picks a variant of its own size class by its seed.
    pool = {
        seed = 4242,
        small = 8,
        medium = 10,
        large = 6,
    },
    -- Size classes by an instance's scale (game units, the rock's radius):
    -- small below `small`, large from `large`, medium between
    sizeClass = { small = 0.8, large = 2.5 },

    -- Voxel grid of the most detailed LOD; each next LOD divides it by `lodFactor`
    resolution = 144,
    lodFactor = 1.5,
    -- Every procedural mesh is scaled to this bounding radius, so an instance's
    -- scale is its radius (as the sphere colliders assume)
    radius = 1.0,
    -- Bump to regenerate the procedural disk cache after a generator change
    cacheVersion = 2,

    -- Archetype weights per size class. Broken blocks (chunk, the original game's look)
    -- lead at every size, crags (ridged masses with caves) grow with size; large bodies
    -- also lean cratered, small ones to shards and slabs.
    archetypeWeights = {
        small  = { crag = 1.0, chunk = 6.0, slab = 2.0, shard = 3.0, elongated = 1.5, rubble = 1.0, binary = 0.5, metallic = 1.0, cratered = 0.3 },
        medium = { crag = 3.0, chunk = 5.0, slab = 1.5, shard = 1.5, elongated = 1.5, rubble = 1.5, binary = 1.0, metallic = 1.0, cratered = 1.0 },
        large  = { crag = 4.0, chunk = 3.0, slab = 0.5, shard = 0.5, elongated = 1.0, rubble = 1.0, binary = 1.0, metallic = 0.5, cratered = 2.5 },
    },

    -- Composition weights per archetype: C carbonaceous (dark), S silicate (tan),
    -- M metallic (veined, reflective), D icy (dark red crust, ice patches)
    compositionWeights = {
        chunk     = { C = 4, S = 4, M = 1, D = 1 },
        slab      = { C = 3, S = 4, M = 1 },
        crag      = { C = 4, S = 3, D = 1 },
        rubble    = { C = 5, S = 2, D = 2 },
        binary    = { S = 3, C = 3, D = 1 },
        elongated = { S = 4, C = 2, M = 1 },
        cratered  = { C = 4, S = 3, D = 1 },
        shard     = { S = 3, M = 2, C = 1 },
        metallic  = { M = 1 },
    },

    -- Surface per composition, near real asteroid albedos (C ~0.05-0.1, S ~0.15-0.25, M ~0.2)
    -- so rocks read dark against the sky. rock/regolith: linear tints (each variant jitters them by
    -- `jitter`); albedo scales the rock; regolith/veins/ice: amount ranges.
    compositions = {
        C = { id = 0, rock = { 0.11, 0.105, 0.10 }, regolith = { 0.13, 0.12, 0.11 }, albedo = { 0.8, 1.0 },
              regolithAmount = { 0.5, 0.9 }, veins = { 0.0, 0.0 }, ice = { 0.0, 0.0 }, jitter = 0.04 },
        S = { id = 1, rock = { 0.24, 0.20, 0.16 }, regolith = { 0.27, 0.23, 0.18 }, albedo = { 0.85, 1.0 },
              regolithAmount = { 0.3, 0.7 }, veins = { 0.0, 0.15 }, ice = { 0.0, 0.0 }, jitter = 0.06 },
        M = { id = 2, rock = { 0.20, 0.20, 0.21 }, regolith = { 0.18, 0.17, 0.16 }, albedo = { 0.85, 1.0 },
              regolithAmount = { 0.1, 0.4 }, veins = { 0.45, 0.85 }, ice = { 0.0, 0.0 }, jitter = 0.03 },
        D = { id = 3, rock = { 0.12, 0.085, 0.07 }, regolith = { 0.14, 0.10, 0.08 }, albedo = { 0.8, 1.0 },
              regolithAmount = { 0.3, 0.6 }, veins = { 0.0, 0.0 }, ice = { 0.35, 0.7 }, jitter = 0.05 },
    },
}
