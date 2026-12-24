-- The travel drive's effects in the world (JumpEffectSystem) and the arrival's shockwave
-- (JumpShockwaveSystem), for every ship: the player's, NPCs' and virtual ships'. Sizes are in ship
-- radii; times in seconds. The player's own view (the ring, streaks and blink over the screen) is
-- Config.render.speedFeel's.
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function km(k) return metres(k * 1000) end
Config.render.travelFx = {
    -- The colour of the drive's light (linear, HDR)
    color      = { 0.45, 0.7, 1.0 },
    -- ... and of its arrival
    arriveColor = { 0.7, 0.85, 1.0 },

    -- The spool-up: its engines flaring
    charge = {
        size     = 3.0,  -- how near the eye it fades out (half of it, radii)
        strength = 0.35,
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
    -- light), and not at all beyond `maxDistance` or when it would be smaller still.
    minAngularSize = 0.004,
    -- A streak is never thinner than this share of its distance (it stays a line).
    minWidth       = 0.0015,
    maxDistance    = km(2.0e7),
    -- The most effects drawn in a frame (nearest kept), and the most kept alive at once
    maxDraws    = 96,
    maxEffects  = 256,
    -- A ship with no body radius to go by is sized as this
    virtualRadius = metres(120),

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
        -- The trails (DriveTraceSystem), the gas ships leave along the way they flew
        -- (effect/drive_path.glsl), at `strength`: behind a ship under way it opens out over `opens` of
        -- its radii; drawn within `maxDistance` of them (fading out toward it), at most `maxDraws`
        -- straight stretches a frame, the nearest first.
        paths = { strength = 0.25, opens = 14, maxDistance = 4000, maxDraws = 48 },
        maxSheaths = 12,
        maxDistance = 600,
        -- The glowing gas round them (light/travel_volume.glsl), the largest on screen first; the
        -- hull's own streams are drawn at `lanes` of their strength beneath it
        volume = {
            lanes      = 0.35,
            -- How far behind the stern it narrows into the trail (the hull's half lengths)
            wake       = 6.0,
            -- The ship's size shapes its gas, on a log scale of its radius: at
            -- `sizeSmall` and below a wedge with a long, thin, fast wake, at `sizeLarge` and above a
            -- fuller sheath with heavy billows and a wider, slower wake
            -- How thick the gas is (x its shape's density): less is fainter and more see-through
            density    = 1.1,
            -- How bright the gas of the ship the eye is in is, seen from its cockpit (0: none)
            cockpit    = 0.7,
            sizeSmall  = metres(50),
            sizeLarge  = metres(400),
            -- How it is drawn, by the Volumetric Quality setting's quality (`quality` for one it has
            -- none of, as Ultra: the gas at full resolution costs tens of ms where it fills the
            -- screen; LTHEORY_GAS_QUALITY overrides it for a run):
            --   resolution  1 / this of the screen's is marched, then upsampled by depth
            --   maxSteps    the most steps a ray takes through one ship's gas
            --   stepRadii   a step's length through the gas, in the hull's radius
            --   skip        how many steps' length a step through empty space takes
            --   temporal    each frame marches half the pixels (a checkerboard), the rest as before
            --   maxVolumes  the most ships drawn with it (the nearest; at most `HullFieldAtlas.SLOTS`)
            --   minPixels   a ship smaller than this on screen (its radius) has none; a
            --               small one takes fewer steps
            quality = "high",
            qualities = {
                low    = { resolution = 3, maxSteps = 14, stepRadii = 0.42, skip = 3.0, temporal = true,
                           maxVolumes = 4, minPixels = 28 },
                medium = { resolution = 2, maxSteps = 20, stepRadii = 0.34, skip = 2.5, temporal = true,
                           maxVolumes = 6, minPixels = 18 },
                high   = { resolution = 2, maxSteps = 28, stepRadii = 0.28, skip = 2.0, temporal = false,
                           maxVolumes = 8, minPixels = 10 },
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
