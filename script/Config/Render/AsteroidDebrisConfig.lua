-- Asteroid debris: the small rocks, gravel and dust round the camera inside an
-- asteroid belt or ring (AsteroidDebrisSystem, doc/script/asteroid-debris.md).
-- Sizes and distances in metres or kilometres, converted to game units here.
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function km(k) return metres(k * 1000) end
Config.render.asteroidDebris = {
    -- The Asteroid Detail setting (GameState.render.asteroidDetail) is an index
    -- into UserSettings.asteroidDetails, whose entries name a quality below.
    qualities = {
        -- Slots per rock tier (at full density), its mesh LODs (near, far:
        -- AsteroidMeshPool LOD index, 1 = finest), the motes, how many of
        -- the field's small rock shapes are drawn, whether the rocks cast
        -- into the star's shadow map, and the rubble's physics bodies (at
        -- most) and how far round the player's ship its rocks are kept (a cube
        -- of lattice cells this many each way; drawn in the sphere inside it)
        Low = {
            boulders = { slots = 700,  lods = { 6, 7 } },
            rocks    = { slots = 900,  lods = { 7, 8 } },
            gravel   = { slots = 600,  lods = { 8, 8 } },
            pocketRocks  = { slots = 900,  lods = { 7, 8 } },
            pocketGravel = { slots = 900,  lods = { 8, 8 } },
            motes = 600, variants = 3, rubblePool = 12, rubbleCells = 2,
        },
        Medium = {
            boulders = { slots = 1400, lods = { 5, 7 } },
            rocks    = { slots = 1800, lods = { 6, 8 } },
            gravel   = { slots = 1400, lods = { 8, 8 } },
            pocketRocks  = { slots = 1800, lods = { 6, 8 } },
            pocketGravel = { slots = 1800, lods = { 8, 8 } },
            motes = 1400, variants = 4, rubblePool = 24, rubbleCells = 3,
        },
        High = {
            boulders = { slots = 2600, lods = { 5, 6 } },
            rocks    = { slots = 2400, lods = { 6, 8 } },
            gravel   = { slots = 2000, lods = { 8, 8 } },
            pocketRocks  = { slots = 1800, lods = { 6, 8 } },
            pocketGravel = { slots = 1800, lods = { 8, 8 } },
            motes = 2000, variants = 5, shadows = true, rubblePool = 48, rubbleCells = 4,
        },
    },

    -- The rock tiers. Each is a cube of slots `cell` wide that wraps round the
    -- camera, cut into `buckets`^3 boxes the CPU culls; a rock is seen out to
    -- half the cube and shrinks away over the last `fade` of that. `radius`
    -- is the rocks' range (radius^power skews them small); `near` is how far
    -- its finer mesh is drawn; `noShadows` keeps it out of the star's
    -- shadow map (too small and many to be worth it). A rock this far out should be a few
    -- pixels at most, or its fade shows.
    tiers = {
        -- No debris rock is bigger than about 15 m: it has no body, and a ship flies through it, so a
        -- bigger one would look solid and not be (the field's own rocks have bodies near the ship).
        { name = "boulders", cell = km(20), buckets = 8, radius = { metres(6), metres(15) },  power = 2.2,
          near = km(1.5), density = 0.5 },
        { name = "rocks",    cell = km(5), buckets = 6, radius = { metres(3), metres(12) },  power = 2.0,
          near = metres(300), density = 0.6, noShadows = true, rubbleSized = true },
        { name = "gravel",   cell = km(1), buckets = 4, radius = { metres(0.5), metres(5) }, power = 1.6,
          near = metres(80), density = 0.6, noShadows = true },
        -- Only in rubble pockets (`pocket`): more rocks and gravel, as dense as
        -- the pocket is there. Tiers of the rubble's size (`rubbleSized`) leave
        -- the sphere the rubble is drawn in to it (its rocks are the ones the
        -- ship can hit): none within half its radius, all from its rim.
        { name = "pocketRocks",  cell = km(2.5), buckets = 5, radius = { metres(2), metres(25) },  power = 2.2,
          near = metres(200), density = 1.0, pocket = true, noShadows = true, rubbleSized = true },
        { name = "pocketGravel", cell = metres(500), buckets = 4, radius = { metres(0.4), metres(4) }, power = 1.8,
          near = metres(60), density = 1.0, pocket = true, noShadows = true },
    },

    -- Rubble pockets (AsteroidPockets): `count` per field (by its seed), `radius`
    -- at most `maxShare` of the field's width, within `across` of its
    -- band and `offPlane` sigmas of its plane; all of their density inside
    -- `core` of their radius. The other tiers gain `boost` x a pocket's
    -- density. Their dust is a blob of the space fog `hazeRadius` x a pocket
    -- wide, `haze` x the space haze's density, for the `hazeBlobs` nearest; its grains
    -- send on `hazeColor` of the light that meets them.
    pockets = {
        count = { 6, 10 }, radius = { km(4), km(10) }, maxShare = 0.15, across = 0.7, offPlane = 0.5,
        core = 0.35, boost = 1.5,
        haze = 120, hazeRadius = 1.15, hazeBlobs = 3, hazeColor = { 0.62, 0.57, 0.50 },
    },

    -- Rubble: rocks round the player's ship in a pocket that it can push aside
    -- and that hit its shield (AsteroidRubbleSystem). They lie on a lattice of
    -- `cell` cells, up to `perCell` each as dense as the pocket is
    -- there, `radius` skewed small by `power`. Seen within the
    -- quality's `rubbleCells` (shrinking away over its last `fade`), bodies
    -- within `bodies`; past
    -- `fastCells` cells a second the ship flies too fast for either and only
    -- its hits are found. A body's mass is `massShare` of the ship's at the
    -- largest radius (by volume below it), slowing by `drag`.
    rubble = {
        cell = metres(80), perCell = 1, radius = { metres(1.5), metres(12) }, power = 2.0,
        fade = 0.3, bodies = metres(150), fastCells = 6,
        massShare = 0.04, drag = { 0.01, 0.05 }, restitution = 0.7,
        -- What a rock does to a ship that hits it, by their closing speed
        -- (m/s): below `minSpeed` a nudge; above, damage = the rock's
        -- kinetic energy (MJ, at `density` kg/m^3) x `damagePerMJ`, at most
        -- `maxDamage`, to the shield first, then the hull; from
        -- `shatterSpeed` the rock breaks up (gone, in sparks). The ship is a
        -- sphere of `shipShare` of its bounding radius (a hull is long).
        impact = {
            minSpeed = 80, density = 2500, damagePerMJ = 0.00003, maxDamage = 25, shipShare = 0.6,
            shatterSpeed = 400, cooldown = 4,
            spark = { of = "rock", color = { 1.6, 1.2, 0.8 }, intensity = 4.0, radius = metres(40), duration = 0.35 },
        },
    },
    fade = 0.3,

    -- The rocks cast into the star's shadow cascades no wider than this
    -- (half extent): the one round the ship
    shadowCascadeMax = km(5),

    -- A field's band (AsteroidBeltDataComponent:densityAt) has all its
    -- density from this much of its peak: only its rims thin out
    bandFull = 0.3,
    -- A field's own density (its rules' `density` aspect, 0.1 to 1 in the standard system) scales the
    -- tiers' outside rubble pockets: a field of this density draws them at their own density, a
    -- denser one more (up to every slot), a sparser one fewer.
    densityReference = 0.5,

    -- Clusters: two octaves of world-space noise (lattice sizes: a
    -- tier's cell must divide them or divide into them by a whole number) set
    -- how much of a field's density a place gets: `floor` between clusters,
    -- all of it in them (noise from `edge[1]` to `edge[2]`).
    cluster = {
        lattice = { km(20), km(5) },
        weights = { 0.65, 0.35 },
        floor = 0.1,
        edge = { 0.42, 0.56 },
    },

    -- Rubble round the big rocks near the camera (the belt rocks spawned as
    -- entities, nearest first): their density gains `strength`, falling off
    -- over `reach` x the rock's radius plus `beyond` from its surface.
    halo = { count = 16, strength = 1.6, reach = 0.8, beyond = km(4), refresh = 0.25 },

    -- A dense field's lane (`DenseFieldLayout`) has no debris in it; what was swept out lies along its edge, this
    -- dense there, thinning out over a quarter of its radius.
    lane = { swept = 1.2 },

    -- The rocks keep clear of the player's ship: none within `clear` x its
    -- radius, all of them from twice that.
    clear = 1.5,

    -- How fast the small rocks turn: periods from `spin[1]` to `spin[2]`
    -- seconds, the smallest the fastest.
    spin = { 25, 240 },

    -- Motes: specks of the field's dust in a cube `cell` wide round the
    -- camera, lit by the star (forward scattering `g`, plus `ambient`),
    -- streaking with the camera's motion over `streakTime` seconds. They fade in between the
    -- two speeds of `fadeIn` (multiples of the player's ship's max speed); round a ship at rest
    -- `rest` of them glint in the star's light.
    motes = {
        cell = metres(250), widthPx = 1.5, brightness = 2.2, g = 0.6, ambient = 0.04,
        streakTime = 0.04, maxStreak = metres(40), fadeIn = { 0.02, 0.15 }, rest = 0.35,
    },
}
