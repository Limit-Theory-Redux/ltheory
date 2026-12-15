-- (Loaded after GenConfig.lua, which creates Config.gen: config files load by name.)
-- Lengths are authored in metres and converted to game units here.
local function metres(m)
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(m, "starSystem")
end

-- Procedural asteroid meshes (AsteroidMeshPool, Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh):
-- archetypes rolled from the seed (rubble piles, contact binaries, elongated, cratered,
-- shards, metallic) with compositions that colour them.
Config.gen.asteroids = {
    -- The procedural meshes, shared by every belt and ring: up to `perArchetype` rocks
    -- of each type per size class, built when a field's palette first needs one
    -- (field profiles below pick the palettes).
    pool = {
        seed = 4242,
        perArchetype = 3,
    },
    -- Size classes by an instance's radius: small below `small`, large from `large`, medium between
    sizeClass = { small = metres(600), large = metres(1800) },

    -- Voxel grid per LOD (AsteroidMeshPool's LOD ranges, nearest first): the nearest
    -- fine enough for chips and caves up close, the rest the legacy meshes' grids
    -- (96 / 1.5^n), so a belt of mostly distant rocks draws no more vertices than before
    lodResolutions = { 144, 64, 43, 28, 19, 13, 8, 6 },
    -- The mesh each level of a belt's instanced rocks draws (InstanceField's levels: a radius on
    -- screen of 32 px and up, then 16, 8, 4... at 720 lines): the LOD whose grid has a cell
    -- every ~1.5 px across the rock at that size
    beltLodMap = { 2, 4, 6, 7, 8, 8, 8, 8 },
    -- Rocks spawned as entities near the player draw the coarsest LOD whose grid has a cell
    -- every `lodPixelsPerCell` pixels across them on screen (AsteroidFieldSystem:updateLods); at
    -- most `fieldFinestMax` at once draw the finest (the nearest first), the rest one coarser
    lodPixelsPerCell = 1.5,
    fieldFinestMax = 4,
    -- Every procedural mesh is scaled to this bounding radius, so an instance's
    -- scale is its radius (as the sphere colliders assume)
    radius = 1.0,
    -- Self-rotation (AsteroidSpinSystem): a rock's period in minutes by size class (log-uniform
    -- between the two); the axis is random, so rocks tumble
    -- between the two); the axis is random, so rocks tumble. Every period divides `cycleSeconds`,
    -- so the GPU's float clock (time mod the cycle) and the physics' agree for ever.
    spin = { periodMinutes = { small = { 1.5, 8 }, medium = { 4, 25 }, large = { 12, 90 } }, cycleSeconds = 86400 },
    -- Chips and strata per size class (x the archetype's own): at small sizes they read as noise
    detail = { small = 0.35, medium = 1.0, large = 1.0 },
    -- Bump to regenerate the procedural disk cache after a generator change
    cacheVersion = 2,
    -- A carved cave (`roll(seed, { carve = ... })`; a carve table overrides any of these). Lengths
    -- are in the rock's own units (about 1 across its lobes): a mouth on the surface, a bent tunnel
    -- of `capsules` capsules to a chamber deep near the middle, and thin light shafts from the
    -- chamber to the surface. `noise` widens every wall (a share of its radius, never narrower),
    -- `noiseFreq` is its frequency. `wall` is the rock kept round the tunnel and chamber beyond the
    -- surface noise. The mouth flares into a funnel: from the tunnel's radius `flareDepth` tunnel
    -- radii (and half the surface noise) under the surface to `flare` tunnel radii at the rim, its
    -- outline wandering round the axis by `outline` of the flare and broken into blocks of up to
    -- `rimBlocks` of it. A path that would break out of the rock is rolled again up to `rerolls`
    -- times, then the cave becomes a shallow `dent` at the mouth (a funnel `depth` deep to a rim of
    -- `radius`, its foot `core` tunnel radii wide, its axis tilted up to `tilt`), then none.
    carve = {
        tunnelR = 0.075,
        capsules = { 3, 5 },
        bend = { 0.12, 0.32 },
        chamberR = { 0.13, 0.3 },
        chamberShape = { 0.7, 1.0 },
        shafts = { 0, 3 },
        shaftR = { 0.016, 0.026 },
        noise = 0.3,
        noiseFreq = 7.0,
        wall = 0.03,
        flare = { 1.9, 2.7 },
        flareDepth = { 1.5, 2.5 },
        outline = 0.45,
        rimBlocks = 0.5,
        rerolls = 3,
        dent = { depth = 0.09, radius = 0.24, core = 0.6, tilt = 0.4 },
    },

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
        C = { id = 0, rock = { 0.11, 0.105, 0.10 }, regolith = { 0.13, 0.12, 0.11 }, albedo = { 0.70, 0.88 },
              regolithAmount = { 0.5, 0.9 }, veins = { 0.0, 0.0 }, ice = { 0.0, 0.0 }, jitter = 0.04 },
        S = { id = 1, rock = { 0.24, 0.20, 0.16 }, regolith = { 0.27, 0.23, 0.18 }, albedo = { 0.75, 0.88 },
              regolithAmount = { 0.3, 0.7 }, veins = { 0.0, 0.15 }, ice = { 0.0, 0.0 }, jitter = 0.06 },
        M = { id = 2, rock = { 0.20, 0.20, 0.21 }, regolith = { 0.18, 0.17, 0.16 }, albedo = { 0.75, 0.88 },
              regolithAmount = { 0.1, 0.4 }, veins = { 0.45, 0.85 }, ice = { 0.0, 0.0 }, jitter = 0.03 },
        D = { id = 3, rock = { 0.12, 0.085, 0.07 }, regolith = { 0.14, 0.10, 0.08 }, albedo = { 0.70, 0.88 },
              regolithAmount = { 0.3, 0.6 }, veins = { 0.0, 0.0 }, ice = { 0.35, 0.7 }, jitter = 0.05 },
    },

    -- Veins (AsteroidProcMesh.veins): fractures filled with mineral, as real veins are: sets of
    -- roughly parallel cracks at their own angles, crossing; sheets through the rock, baked per
    -- mesh into a volume the surface reads where it cuts them. Rock units (radius ~1).
    veins = {
        resolution = 64,               -- the volume's grid (RG16F)
        sets = { 2, 3 },               -- crack sets per rock
        perSet = { 3, 7 },             -- veins per set
        spread = 0.35,                 -- how far a vein turns off its set's orientation
        faceClearance = 0.7,           -- a crack's plane keeps > ~45 degrees off the rock's broad faces
        length = { 0.6, 1.6 },         -- a vein's length, x the rock's reach
        segments = 14,
        thickness = { 0.002, 0.008 },  -- half-thickness: mostly hairlines, a few thicker (power law)
        pulse = { 0.5, 1.3, 0.4 },     -- thickness along a vein: a random walk between min and max, step
        bend = 0.05,                   -- smooth bending across the crack, x the vein's length
        stepChance = 0.06,             -- per segment: the vein steps aside (en echelon), eased in
        step = 0.012,                  -- how far, x the rock's reach
    },
    -- Ore (AsteroidOre): which ore a rock carries, its deposits, how ore spreads along a belt.
    ore = {
        -- A rock outside a belt: ore by its composition ({ item name, weight })
        byComposition = {
            C = { { "SilicateOre", 5 }, { "AluminumOre", 2 }, { "BerylliumOre", 1 } },
            S = { { "SilicateOre", 4 }, { "IronOre", 3 }, { "AluminumOre", 2 }, { "CopperOre", 1 } },
            M = { { "IronOre", 6 }, { "CopperOre", 3 }, { "ThoriumOre", 0.5 } },
            D = { { "SilicateOre", 3 }, { "BerylliumOre", 2 }, { "ThoriumOre", 1 } },
        },
        -- A belt whose composition names no ores
        defaultMix = { { "SilicateOre", 5 }, { "IronOre", 4 }, { "AluminumOre", 1 } },
        -- Regions along a belt: how many swells per turn, and the share an ore keeps between them
        regions = 3,
        regionFloor = 0.15,
        -- Deposit sites per rock (poor .. rich) and their angular reach (radians)
        deposits = { 2, 7 },
        reach = { 0.35, 0.75 },
        -- How each ore shows (as in real rock): its veins filled with the ore mineral (speck), with
        -- pale gangue (quartz, calcite) through them, the more of it the poorer the rock; metallic ores
        -- with a sheen; the oxidation stain round the veins (rust, malachite) and how strong; and the
        -- rock compositions the ore is found in
        looks = {
            -- index: the slot in the belt shader's `oreLooks` (include/asteroid_instance, at most
            -- AS_ORE_LOOKS); looks may share one.
            -- speck: the ore mineral, the bulk of a rich rock's veins (specular hematite, chalcopyrite,
            -- bauxite, beryl, thorianite); kept apart from the rock in brightness, not only in hue
            SilicateOre  = { index = 0, gangue = { 0.62, 0.60, 0.56 }, speck = { 0.66, 0.64, 0.58 },
                             stain = { 0.40, 0.38, 0.34 }, stainAmount = 0.0, in_ = { "C", "S", "D" } },
            IronOre      = { index = 1, gangue = { 0.55, 0.52, 0.47 }, speck = { 0.50, 0.47, 0.46 }, metal = true,
                             stain = { 0.50, 0.22, 0.08 }, stainAmount = 0.9, in_ = { "M", "S" } },
            CopperOre    = { index = 2, gangue = { 0.60, 0.58, 0.53 }, speck = { 0.56, 0.40, 0.18 }, metal = true,
                             stain = { 0.15, 0.42, 0.28 }, stainAmount = 0.8, in_ = { "M", "S" } },
            AluminumOre  = { index = 3, gangue = { 0.55, 0.50, 0.45 }, speck = { 0.60, 0.44, 0.30 },
                             stain = { 0.48, 0.32, 0.20 }, stainAmount = 0.6, in_ = { "S", "C" } },
            BerylliumOre = { index = 4, gangue = { 0.60, 0.60, 0.56 }, speck = { 0.28, 0.55, 0.48 },
                             stain = { 0.30, 0.40, 0.32 }, stainAmount = 0.2, in_ = { "C", "D" } },
            ThoriumOre   = { index = 5, gangue = { 0.58, 0.55, 0.50 }, speck = { 0.07, 0.06, 0.05 },
                             stain = { 0.55, 0.46, 0.16 }, stainAmount = 0.6, in_ = { "D", "M" } },
            -- Volatiles in icy belts: frost along the cracks
            WaterIce     = { index = 6, gangue = { 0.62, 0.68, 0.74 }, speck = { 0.70, 0.76, 0.82 },
                             stain = { 0.5, 0.55, 0.6 }, stainAmount = 0.0, in_ = { "D", "C" } },
            Hydrogen     = { index = 6, gangue = { 0.62, 0.68, 0.74 }, speck = { 0.70, 0.76, 0.82 },
                             stain = { 0.5, 0.55, 0.6 }, stainAmount = 0.0, in_ = { "D", "C" } },
            Helium       = { index = 6, gangue = { 0.62, 0.68, 0.74 }, speck = { 0.70, 0.76, 0.82 },
                             stain = { 0.5, 0.55, 0.6 }, stainAmount = 0.0, in_ = { "D", "C" } },
        },
        -- Rocks of a belt or ring that become entities near the player can be mined (Item,
        -- Quantity and Yield from their ore); what is taken stays taken when the rock goes and
        -- comes back, and is saved with its field. Off: only ore fields are mineable.
        mineableBelts = true,
        -- Ore units a mineable belt rock holds per metre of its radius, times its richness
        -- (at least 10)
        unitsPerMetre = 0.3,
        -- Seconds a mined-out belt rock takes to grow back to full (its regrowth, also while it
        -- is not an entity)
        regrowSeconds = 1800,
    },
}

-- Asteroid field profiles: what a belt or ring is made of. Plain tables, so a
-- ruleset's `asteroidBelts.aspects.profile` / `asteroidRings.aspects.profile`
-- rule can pick one by name (Fixed, or Weighted between several, whose weights
-- conditions may override by name); without one a field uses Default. Every
-- field is optional and falls back to Default's.
--   archetypes  type weights per size class
--   materials   weights of the compositions (C/S/M/D), times each type's own
--   albedo      x every surface's brightness
--   sizes       rock radius (metres, converted): min, max, and power (larger skews small)
--   detail      chips and strata per size class
--   ore         ore along the field: regions per turn, the share an ore keeps
--               between its regions, richness range; `mix` ({ item name, weight })
--               replaces the field's composition
--   palette     mesh variants per size class the field draws from
Config.gen.asteroidProfiles = {
    Default = {
        name = "Default",
        archetypes = Config.gen.asteroids.archetypeWeights,
        materials = { C = 1, S = 1, M = 1, D = 1 },
        albedo = 1.0,
        -- 25 m to 3.5 km, most a few hundred metres (the small rocks round a ship are the debris'
        -- `AsteroidDebrisConfig`, up to 15 m)
        sizes = { min = metres(25), max = metres(3500), power = 3 },
        detail = Config.gen.asteroids.detail,
        ore = { regions = 3, regionFloor = 0.15, richness = { 0.4, 1.2 } },
        palette = { small = 8, medium = 8, large = 6 },
    },
    -- A metal-rich belt: dense metallic and stony fragments, iron and copper
    MetalRich = {
        name = "MetalRich",
        archetypes = {
            small  = { chunk = 4, shard = 4, metallic = 3, slab = 1 },
            medium = { chunk = 4, metallic = 4, shard = 2, crag = 1 },
            large  = { metallic = 4, chunk = 3, crag = 2 },
        },
        materials = { C = 0.2, S = 1, M = 3, D = 0 },
        albedo = 1.05,
        ore = { regions = 4, regionFloor = 0.1, richness = { 0.6, 1.4 },
                mix = { { "IronOre", 5 }, { "CopperOre", 3 }, { "ThoriumOre", 0.5 } } },
    },
    -- An icy ring: dark primitive rubble and crags, frost, volatiles
    Icy = {
        name = "Icy",
        archetypes = {
            small  = { rubble = 4, chunk = 3, slab = 2 },
            medium = { rubble = 3, crag = 3, chunk = 2, binary = 1 },
            large  = { crag = 4, rubble = 2, cratered = 2 },
        },
        materials = { C = 1, S = 0.2, M = 0, D = 4 },
        albedo = 0.9,
        ore = { regions = 2, regionFloor = 0.2, richness = { 0.3, 1.0 },
                mix = { { "SilicateOre", 2 }, { "BerylliumOre", 1 } } },
    },
    -- A rubble belt: loose aggregates and crags, few clean faces
    Rubble = {
        name = "Rubble",
        archetypes = {
            small  = { rubble = 5, chunk = 2 },
            medium = { rubble = 4, crag = 3, binary = 1 },
            large  = { crag = 4, rubble = 3, cratered = 1 },
        },
        materials = { C = 3, S = 1, M = 0.3, D = 1 },
        sizes = { min = metres(20), max = metres(2500), power = 3.5 },
    },
}
