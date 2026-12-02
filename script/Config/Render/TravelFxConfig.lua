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
    -- Under way: a faint warp streak trailing the ship, as long as it flies in `streakTimeS` (at
    -- most `maxLength`), brighter the faster the drive runs, up to `strength`
    travel = {
        streakTimeS = 0.08, maxLength = 400, width = 0.4, strength = 0.35,
        minWidth = 0.0015, -- a streak is never thinner than this share of its distance (it stays a line)
        fullMult = 500, -- the drive multiplier at which the streak is at full strength
    },
    -- The arrival: a faint streak shrinking in behind the ship (its glow blooming and thinning out
    -- is the moment)
    arrive = {
        streakLength = 120, streakWidth = 0.4, streakLife = 0.35, streakStrength = 0.4,
    },

    -- Far away: an effect is drawn at least this share of its distance across (it stays a point of
    -- light), and not at all beyond `maxDistance` (game units) or when it would be smaller still.
    minAngularSize = 0.004,
    maxDistance    = 2.0e6,
    -- The most effects drawn in a frame (nearest kept), and the most kept alive at once
    maxDraws    = 96,
    maxEffects  = 256,
    -- A ship with no body radius to go by is sized as this
    virtualRadius = 0.012,

    -- The sheath round a ship under way (TravelSheathSystem): its hull wrapped in light streaming
    -- past it. `inflate` is how far out of the hull it lies; the snap in drags it out behind the ship
    -- by up to `stretchIn`. Its glowing gas gathers round the ship as a ball while the drive charges
    -- (from `gatherFrom` of its strength), collapses into a spear in `collapseS` after the jump, and
    -- at the drop out blooms back into the ball in `bloomS` and thins out by `outS`: its grains
    -- drift `drift` off the hull and up to `stretchOut` on ahead of it (radii). Drawn for the
    -- nearest `maxSheaths` ships, up to `maxDistance` radii away.
    sheath = {
        inflate    = 0.05,
        stretchIn  = 6,
        stretchOut = 0.8,
        drift      = 0.25,
        outS       = 1.6,
        gatherFrom = 0.15,
        collapseS  = 0.25,
        bloomS     = 0.2,
        maxSheaths = 12,
        maxDistance = 600,
        -- The glowing gas round the nearest `maxVolumes` of them (light/travel_volume.glsl):
        -- `style` 1 a turbulent cloud, 2 a bow-shock cone, 0 none (LTHEORY_SHEATH_STYLE overrides
        -- it for a run); the hull's own streams are drawn at `lanes` of their strength beneath it
        volume = {
            style      = 1,
            maxVolumes = 3,
            lanes      = 0.35,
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
