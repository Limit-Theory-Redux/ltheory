-- The travel drive's effects in the world (JumpEffectSystem) and the arrival's shockwave
-- (JumpShockwaveSystem), for every ship: the player's, NPCs' and virtual ships'. Sizes are in ship
-- radii; times in seconds. The player's own view (the ring, streaks and blink over the screen) is
-- Config.render.speedFeel's.
Config.render.travelFx = {
    -- The colour of the drive's light (linear, HDR)
    color      = { 0.45, 0.7, 1.0 },
    -- ... and of its arrival flash and shockwave
    arriveColor = { 0.7, 0.85, 1.0 },

    -- The spool-up: a gathering glow round the ship and its engines flaring
    charge = {
        size     = 3.0,  -- the glow's half size
        strength = 1.0,
        flare    = 4.0,  -- the engine flare's half width
    },
    -- The jump out: a flash, a ring punched across the way it goes and the wake it leaves along it
    depart = {
        flashSize = 6.0, flashLife = 0.6,
        punchRadius = 4, punchLife = 0.45,
        wakeLength = 300, wakeWidth = 1.0, wakeLife = 1.2,
    },
    -- Under way: a warp streak trailing the ship, as long as it flies in `streakTimeS` (at most
    -- `maxLength`), brighter the faster the drive runs
    travel = {
        streakTimeS = 0.08, maxLength = 400, width = 1.2,
        minWidth = 0.0015, -- a streak is never thinner than this share of its distance (it stays a line)
        fullMult = 500, -- the drive multiplier at which the streak is at full strength
    },
    -- The arrival: a flash, a streak shrinking in behind the ship and the shockwave
    arrive = {
        flashSize = 8.0, flashLife = 0.8,
        streakLength = 120, streakWidth = 1.4, streakLife = 0.5,
        shockRadius = 40, shockLife = 1.8,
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

    -- The arrival's shockwave pushes ships near it away (JumpShockwaveSystem)
    shockwave = {
        radius   = 40,   -- ship radii of the arriving ship
        speed    = 25,   -- arriving-ship radii a second given to a ship at its centre, falling to 0 at the edge
        time     = 0.35, -- seconds the push is spread over
        shake    = 0.6,  -- the player's camera jolt at its centre (trauma), falling off out to 3x the radius
    },
}
