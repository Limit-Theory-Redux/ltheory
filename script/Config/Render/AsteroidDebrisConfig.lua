-- Asteroid debris: the small rocks, gravel and dust round the camera inside an
-- asteroid belt or ring (AsteroidDebrisSystem, doc/script/asteroid-debris.md).
-- Sizes and distances in game units (1 = 10 km).
Config.render.asteroidDebris = {
    -- The Asteroid Detail setting (GameState.render.asteroidDetail) is an index
    -- into UserSettings.asteroidDetails, whose entries name a quality below.
    qualities = {
        -- Slots per rock tier (at full density), its mesh LODs (near, far:
        -- AsteroidMeshPool LOD index, 1 = finest), the motes, how many of
        -- the field's small rock shapes are drawn, and whether the rocks cast
        -- into the star's shadow map
        Low = {
            boulders = { slots = 700,  lods = { 6, 7 } },
            rocks    = { slots = 900,  lods = { 7, 8 } },
            gravel   = { slots = 600,  lods = { 8, 8 } },
            motes = 600, variants = 3,
        },
        Medium = {
            boulders = { slots = 1400, lods = { 5, 7 } },
            rocks    = { slots = 1800, lods = { 6, 8 } },
            gravel   = { slots = 1400, lods = { 8, 8 } },
            motes = 1400, variants = 4,
        },
        High = {
            boulders = { slots = 2600, lods = { 4, 6 } },
            rocks    = { slots = 3200, lods = { 5, 7 } },
            gravel   = { slots = 2600, lods = { 7, 8 } },
            motes = 2600, variants = 6, shadows = true,
        },
    },

    -- The rock tiers. Each is a cube of slots `cell` wide that wraps round the
    -- camera, cut into `buckets`^3 boxes the CPU culls; a rock is seen out to
    -- half the cube and shrinks away over the last `fade` of that. `radius`
    -- is the rocks' range (radius^power skews them small); `near` is how far
    -- (units) its finer mesh is drawn. A rock this far out should be a few
    -- pixels at most, or its fade shows.
    tiers = {
        { name = "boulders", cell = 2.0, buckets = 8, radius = { 0.003, 0.025 },   power = 2.2,
          near = 0.15, density = 0.8 },
        { name = "rocks",    cell = 0.5, buckets = 6, radius = { 0.0003, 0.003 },  power = 2.0,
          near = 0.03, density = 1.0 },
        { name = "gravel",   cell = 0.1, buckets = 4, radius = { 0.00005, 0.0005 }, power = 1.6,
          near = 0.008, density = 1.0 },
    },
    fade = 0.3,

    -- The rocks cast into the star's shadow cascades no wider than this
    -- (half extent, units): the one round the ship
    shadowCascadeMax = 0.5,

    -- A field's band (AsteroidBeltDataComponent:densityAt) has all its
    -- density from this much of its peak: only its rims thin out
    bandFull = 0.3,

    -- Clusters: two octaves of world-space noise (lattice sizes in units, a
    -- tier's cell must divide them or divide into them by a whole number) set
    -- how much of a field's density a place gets: `floor` between clusters,
    -- all of it in them (noise from `edge[1]` to `edge[2]`).
    cluster = {
        lattice = { 2.0, 0.5 },
        weights = { 0.65, 0.35 },
        floor = 0.3,
        edge = { 0.40, 0.58 },
    },

    -- Rubble round the big rocks near the camera (the belt rocks spawned as
    -- entities, nearest first): their density gains `strength`, falling off
    -- over `reach` x the rock's radius plus `beyond` (units) from its surface.
    halo = { count = 16, strength = 1.2, reach = 0.6, beyond = 0.3, refresh = 0.25 },

    -- The rocks keep clear of the player's ship: none within `clear` x its
    -- radius, all of them from twice that.
    clear = 1.5,

    -- How fast the small rocks turn: periods from `spin[1]` to `spin[2]`
    -- seconds, the smallest the fastest.
    spin = { 25, 240 },

    -- Motes: specks of the field's dust in a cube `cell` wide round the
    -- camera, lit by the star (forward scattering `g`, plus `ambient`),
    -- streaking with the camera's motion over `streakTime` seconds.
    motes = {
        cell = 0.025, widthPx = 1.5, brightness = 2.2, g = 0.6, ambient = 0.04,
        streakTime = 0.04, maxStreak = 0.004,
    },
}
