-- The travel drive's effects in the world (JumpEffectSystem) and the arrival's shockwave
-- (JumpShockwaveSystem), for every ship: the player's, NPCs' and virtual ships'. Sizes are in ship
-- radii; times in seconds. The player's own view (the ring, streaks and blink over the screen) is
-- Config.render.speedFeel's.
Config.render.travelFx = {
    -- The colour of the drive's light (linear, HDR)
    color      = { 0.45, 0.7, 1.0 },
    -- ... and of its arrival
    arriveColor = { 0.7, 0.85, 1.0 },

    -- The spool-up: its engines flaring, and a gathering glow round the ship (`glow` of the
    -- strength; 0 leaves the engines alone to show it)
    charge = {
        size     = 3.0,  -- the glow's half size
        strength = 0.35,
        glow     = 0,
        flare    = 1.2,  -- the engine flare's half width
    },
    -- The jump out: the faint wake it leaves along the way it goes
    depart = {
        wakeLength = 300, wakeWidth = 0.35, wakeLife = 0.5, wakeStrength = 0.35,
    },
    -- The arrival: a faint streak shrinking in behind the ship (its glow blooming and thinning out
    -- is the moment)
    arrive = {
        streakLength = 120, streakWidth = 0.4, streakLife = 0.35, streakStrength = 0.4,
    },

    -- Far away: an effect is drawn at least this share of its distance across (it stays a point of
    -- light), and not at all beyond `maxDistance` (game units) or when it would be smaller still.
    minAngularSize = 0.004,
    -- A streak is never thinner than this share of its distance (it stays a line).
    minWidth       = 0.0015,
    maxDistance    = 2.0e6,
    -- The most effects drawn in a frame (nearest kept), and the most kept alive at once
    maxDraws    = 96,
    maxEffects  = 256,
    -- A ship with no body radius to go by is sized as this
    virtualRadius = 0.012,

    -- The sheath round a ship under way (TravelSheathSystem): its hull wrapped in light streaming
    -- past it. `inflate` is how far out of the hull it lies; the snap in drags it out behind the ship
    -- by up to `stretchIn`. Its glowing gas gathers round the ship as a cocoon while the drive
    -- charges (from `gatherFrom` of its strength) and collapses into a spear in `collapseS` after
    -- the jump; at the drop out the spear's gas slows down with the ship and breaks up round it,
    -- gone by `outS`, and the hull's grains drift `drift` off it and up to `stretchOut` on ahead
    -- (radii). Drawn for the
    -- nearest `maxSheaths` ships, up to `maxDistance` radii away.
    sheath = {
        inflate    = 0.05,
        stretchIn  = 6,
        stretchOut = 0.8,
        drift      = 0.25,
        outS       = 1.6,
        gatherFrom = 0.15,
        collapseS  = 0.25,
        -- The drive paths (DriveTraceSystem), soft ribbons of gas along the lines ships flew
        -- (effect/drive_path.glsl): `width` of the ship's radius across, spreading by `spread` of
        -- it as they age, at `strength`; the structure of space they light up in cells of `cell`
        -- (world units); drawn `window` of the ship's radii each way from their point nearest the
        -- eye, within `maxDistance` radii, never thinner than `minWidth` of their distance.
        paths = {
            width = 2.5, spread = 3.0, strength = 0.25, cell = 0.03,
            window = 1500, maxDistance = 4000, minWidth = 0.002,
            -- Near the eye (within `near` of the ship's radii) a trail is gas in the volume pass
            -- instead, its stretch `nearWindow` radii each way from its point nearest the eye,
            -- marched in at most `nearSteps`, at `nearDensity`; the ribbon takes over toward `near`.
            near = 400, nearWindow = 120, nearSteps = 6, nearDensity = 0.3,
        },
        maxSheaths = 12,
        maxDistance = 600,
        -- The glowing gas round them (light/travel_volume.glsl), the largest on screen first:
        -- `style` 1 a turbulent cloud, 2 a bow-shock cone, 0 none (LTHEORY_SHEATH_STYLE overrides
        -- it for a run); the hull's own streams are drawn at `lanes` of their strength beneath it
        volume = {
            style      = 1,
            lanes      = 0.35,
            -- The residual behind the cloud: the gas the ship leaves behind, trailing off over
            -- `length` of the hull's half lengths, at `density` of the cloud's (length 0: none)
            residual   = { length = 4.0, density = 0.3 },
            -- The ship's size shapes its gas, on a log scale of its radius (world units): at
            -- `sizeSmall` and below a wedge with a long, thin, fast wake, at `sizeLarge` and above a
            -- blunt bubble with heavy billows and a wider, slower wake
            -- How thick the gas is (x its shape's density): less is fainter and more see-through
            density    = 0.7,
            sizeSmall  = 0.005,
            sizeLarge  = 0.04,
            -- How it is drawn, by the Volumetric Quality setting's quality (`quality` for one it has
            -- none of, as Ultra: the gas at full resolution costs tens of ms where it fills the
            -- screen; LTHEORY_GAS_QUALITY overrides it for a run):
            --   resolution  1 / this of the screen's is marched, then upsampled by depth
            --   maxSteps    the most steps a ray takes through one ship's gas
            --   stepRadii   a step's length through the gas, in the hull's radius
            --   skip        how many steps' length a step through empty space takes
            --   temporal    each frame marches half the pixels (a checkerboard), the rest as before
            --   maxVolumes  the most ships drawn with it (the nearest; at most `HullFieldAtlas.SLOTS`)
            --   maxTrails   the most drive trails near the eye drawn as gas (the rest as ribbons)
            --   trailResolution  how many times coarser than the ships' gas they are marched (their
            --               own pass: soft gas without fine detail)
            --   minPixels   a ship or trace smaller than this on screen (its radius) has none; a
            --               small one takes fewer steps
            quality = "high",
            qualities = {
                low    = { resolution = 3, maxSteps = 14, stepRadii = 0.6, skip = 3.0, temporal = true,
                           maxVolumes = 4, maxTrails = 0, minPixels = 28 },
                medium = { resolution = 2, maxSteps = 20, stepRadii = 0.5, skip = 2.5, temporal = true,
                           maxVolumes = 6, maxTrails = 1, trailResolution = 2, minPixels = 18 },
                high   = { resolution = 2, maxSteps = 28, stepRadii = 0.45, skip = 2.0, temporal = false,
                           maxVolumes = 8, maxTrails = 2, trailResolution = 2, minPixels = 10 },
            },
        },
    },

    -- The arrival's shockwave pushes ships near it away (JumpShockwaveSystem)
    shockwave = {
        radius   = 40,   -- ship radii of the arriving ship
        speed    = 25,   -- arriving-ship radii a second given to a ship at its centre, falling to 0 at the edge
        time     = 0.35, -- seconds the push is spread over
        shake    = 0.6,  -- the player's camera jolt at its centre (trauma), falling off out to 3x the radius
    },
}
