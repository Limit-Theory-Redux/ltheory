-- How the computed sounds (`Config.Gen.Rulesets.Sound.GameSounds`) are played: loudness in dB, distances in metres,
-- times in seconds, frequencies in Hz.

local Type = Enums.Weapon.Type

Config.audio.mix = {
    -- What a slider at its end lets through of a group.
    trims = { effects = -6, interface = 0 },
    -- The loudness every music track is brought to, and how loud each is as a file (LUFS).
    music = {
        loudness = -20,
        most = 6, -- the most a quiet track is raised
        tracks = {
            ["LTR_Eve.ogg"] = -13.5,
            ["LTR_Exploration_Doodle.mp3"] = -16.4,
            ["LTR_Explorer.ogg"] = -18.8,
            ["LTR_Harmonic_Universe_Redux_Ambient.ogg"] = -18.1,
            ["LTR_Haunted_Sector.ogg"] = -16.4,
            ["LTR_Memories.ogg"] = -23.8,
            ["LTR_Parallax_Universe.ogg"] = -20.3,
            ["LTR_Peaceful_Void.ogg"] = -19.1,
            ["LTR_Stellar_Lullaby.ogg"] = -25.1,
            ["LTR_Surpassing_The_Limit_Redux_Ambient_Long_Fade.ogg"] = -16.5,
        },
        -- In a fight it steps back, and returns once nobody has shot or been hit for `hold`.
        fight = { dip = 6, down = 0.3, hold = 5, back = 4 },
    },

    -- The music of a battle: it goes by the heat, how many ships shoot around the ear. One within the first of `near`
    -- metres counts whole, one past the second not at all, and the player being hit for `struck` ships, each for
    -- `remember` seconds. Heat and danger rise and fall over `rise` and `fall` seconds.
    battle = {
        path = "./res/sound/system/audio/battle/LTR_Battle_%s_%s.ogg", -- the piece and the part
        -- Every file is some whole bars of its piece, `bar` seconds each. The blow in a strike comes as late in its
        -- file as a bar is begun early.
        pieces = {
            { name = "Siege", bar = 4007040 / 48000 / 24 },   -- slow and crushing
            { name = "Hunt", bar = 3590656 / 48000 / 24 },    -- rolling, three to the beat
            { name = "Machine", bar = 3106560 / 48000 / 24 }, -- heavy and mechanical, with iron
            { name = "March", bar = 3637888 / 48000 / 24 },   -- a heavy step
            { name = "Seven", bar = 3193728 / 48000 / 32 },   -- seven to the bar, restless
            { name = "Forge", bar = 3214976 / 48000 / 24 },   -- mechanical and darker
            { name = "Stalk", bar = 4126592 / 48000 / 24 },   -- three to the beat, the slowest
        },
        -- How many seconds a part takes to come in and to go.
        parts = {
            Ground = { comes = 0.6, goes = 4 },   -- the great war drums that carry it
            Drive = { comes = 0.4, goes = 1.5 },  -- a second row of drums
            Bass = { comes = 0.5, goes = 3 },
            Motion = { comes = 0.8, goes = 2.5 }, -- a low figure that runs on
            Chords = { comes = 1, goes = 3 },
            Tune = { comes = 0.1, goes = 2.5 },
            Crown = { comes = 0.1, goes = 2.5 },  -- heavy blasts and a second voice
            Danger = { comes = 1, goes = 3 },     -- a heart, and a voice that leans in
        },
        -- Who plays in a battle, one of the `spare` left out by chance, and the heat at which the first, the second and
        -- so on joins.
        heat = { joins = { 1.2, 1.7, 2.4, 4.6, 6.5, 10.5, 15 },
            who = { names = { "Ground", "Drive", "Bass", "Motion", "Chords", "Tune", "Crown" },
                spare = { "Motion", "Chords" } } },
        -- How loud the strike is that opens a piece and the one that closes it, in dB.
        strike = { opens = -1, closes = -2 },
        -- Danger, from 0 to 1, rises from the first to the second share of the hull left, and from the first to the
        -- second number of foes for each on the player's side, once there are this many foes.
        danger = { joins = { 0.4 }, who = { names = { "Danger" }, spare = {} },
            hull = { 0.6, 0.2 }, odds = { 1.5, 3.5 }, foes = 3 },
        -- One leaves below this share of what it joined at, after it stayed for `stay` bars; at least `apart` bars lie
        -- between two that join. All stop after `calm` seconds without anybody, and a fight within `lull` seconds after
        -- that is still the same battle, unless it is more than `away` metres off.
        leaves = 0.6, stay = 4, apart = 1, calm = 6, lull = 60, away = 30000,
        near = { 4000, 14000 }, struck = 3, remember = 4, rise = 3.5, fall = 3,
        -- How loud all are, and how much quieter when it is only warm, in dB.
        gain = -4.5, swell = 5,
    },

    -- What the ear is in: how open the world around is, how loud the cabin hums and the engine is, and the room
    -- shots are heard in (its size from 0, a cabin, to 1, a hall without end).
    cockpit = { world = 2500, engine = 9000, hum = 3, ship = 0, room = { gain = -9, size = 0.35 } },
    outside = { world = 20000, engine = 20000, hum = -10, ship = 0, room = { gain = -7, size = 0.75 } },

    -- The player's engine. Power opens a sound rather than speeding it up: `muffle` runs from closed to open, the
    -- pitch by two semitones at most, and what is closed is `quiet` dB down.
    engine = {
        idle = { gain = -6, muffle = 3000 },
        thrust = { gain = 4, rise = 0.45, fall = 0.8, muffle = { 250, 14000 }, pitch = { 0.94, 1 }, quiet = 26 },
        boost = { gain = 4, rise = 0.3, fall = 1.1, muffle = { 180, 14000 }, pitch = { 0.92, 1 }, quiet = 30 },
        -- By the share of the top speed; it goes on rising while the ship boosts.
        speed = {
            gain = -1, rise = 1.4, fall = 2.2, muffle = { 250, 5000, 14000 }, pitch = { 0.9, 1, 1.08 }, quiet = 24,
        },
        turn = { gain = -1, rise = 0.18, fall = 0.4, muffle = { 500, 14000 }, pitch = { 0.98, 1 }, quiet = 28 },
        -- Under a full load that comes suddenly the hull groans, now and then.
        stress = { gain = -4, load = 0.75, every = 9 },
        -- A larger ship is deeper: its pitch falls by `deeper` octaves with each doubling of its radius from `radius`
        -- on, down to `lowest`.
        size = { radius = 15, deeper = 0.06, lowest = 0.72 },
        -- Others' engines near the ear: how many are heard, and up to how many hull radii at full strength.
        others = { most = 6, gain = -6, reach = 5, every = 0.4 },
    },

    travel = {
        charge = { gain = -1 },
        launch = { gain = 0 },
        run = { gain = 2, rise = 1.2, muffle = { 400, 14000 }, pitch = { 0.92, 1 } },
        drop = { gain = 0 },
        -- Others' jumps: up to how many hull radii at full strength, and at least how many metres.
        others = { gain = -2, reach = 20, least = 1500 },
    },

    -- What each weapon sounds like: `sound` for a shot; for one that fires faster than `fast`, or a beam, `loop`,
    -- and `sound` once more when it stops. `pitch` and `gain` make kin of one sound.
    guns = {
        fast = 0.15,
        reach = { sm = 300, m = 700, l = 1500, xl = 3000 },
        -- Between the shots of a loop at most this passes before it counts as stopped.
        gap = 0.22,
        -- The player's own are in front of everything: louder, and the world steps back by `under` dB while they
        -- fire or are hit (`front`).
        own = 5, others = -5,
        -- Of others' guns with a lasting sound the loudest this many are heard; of single shots of a kind this many
        -- at once, each for about as long as it sounds, so that no kind takes the places of the others.
        most = { loops = 6, Laser = 4, Autocannon = 1, Railgun = 2, Ion = 2, Undock = 1 },
        seconds = { Laser = 0.6, Autocannon = 0.45, Railgun = 3.4, Ion = 0.7, Undock = 1.5 },
        -- Damage above this many points makes a shot louder, three dB for each doubling, up to `louder`.
        damage = 20, louder = 7,
        kinds = {
            [Type.Autocannon]        = { sound = "Autocannon", loop = "AutocannonBurst" },
            [Type.LaserBolt]         = { sound = "Laser", loop = "LaserBurst" },
            [Type.FlakCannon]        = { sound = "Autocannon", pitch = 0.82, gain = 1 },
            [Type.Railgun]           = { sound = "Railgun" },
            [Type.Plasma]            = { sound = "Laser", pitch = 0.78, gain = 2 },
            [Type.IonCannon]         = { sound = "Ion", gain = 1 },
            [Type.Disruptor]         = { sound = "Ion", pitch = 0.74, gain = 3 },
            [Type.XLLongChargeLaser] = { loop = "Beam", pitch = 0.6, gain = 3 },
            [Type.ParticleBeam]      = { loop = "Beam", pitch = 0.7, gain = 1 },
            [Type.ArcProjector]      = { loop = "Beam", pitch = 0.92, gain = -1 },
        },
        -- Weapons not named above: by what they fire.
        beam = { loop = "Beam", pitch = 0.76, gain = -3 },
        -- A beam shorter than `lasts` is a shot, and what it fires in one go is one.
        pulse = { sound = "Laser", pitch = 1.06, gain = 1, lasts = 0.5, together = 0.18 },
        -- What a beam that got no lasting sound is heard as.
        instead = "Laser",
        projectile = { sound = "Laser" },
        -- A guided one leaves its rail with a clang and a hiss.
        missile = { sound = "Undock", pitch = 1.35, gain = -3 },
    },

    hits = {
        -- One target's hits that follow within this are one.
        together = 0.11,
        -- A hit of this many points is played as it is; each doubling is three dB more or less, within `range`.
        damage = 15, range = { -9, 3 },
        own = 5, others = -7, reach = 600,
        -- As the guns' `most` and `seconds`.
        most = { ShieldHit = 2, HullHit = 2 }, seconds = 0.6,
        -- A beam's contact goes on until none has been told for this long.
        contact = { gain = -2, last = 0.35 },
        -- A blow this large a share of the hull's strength dulls the ears.
        heavy = 0.08,
    },

    -- By size, the radius of the fireball: the first that is large enough.
    blasts = {
        -- `hush`: how far others' guns and hits step back for it up close, in dB; they return over `back`.
        { size = 180, sound = "BlastSmall", gain = -2 },
        { size = 700, sound = "BlastMedium", gain = 1, hush = 3 },
        { size = 2200, sound = "BlastLarge", gain = 5, hush = 7 },
        { size = math.huge, sound = "BlastHuge", gain = 8, hush = 10 },
        back = 1.8,
        -- At full strength up to this many of its radii, within `reach`.
        radii = 3, reach = { 300, 20000 },
        most = 2, seconds = 2.4,
        -- What blows out of a hull before its end.
        breach = -5,
        -- Nearer than this many of its radii it dulls the ears.
        stun = 2,
    },

    -- While the player shoots or is hit the world steps back, and comes back once that is over.
    front = { under = -5, down = 0.05, hold = 0.35, back = 0.7 },

    -- Dulled ears: all but what is closest closes to `muffle`, stays so for `hold`, and opens again over `back`.
    stun = { muffle = 650, down = 0.04, hold = 0.35, back = 1.6 },

    work = {
        mining = { gain = 0, contact = -5 },
        rock = { gain = 0 },
        -- Another unit in the hold: a splinter, not oftener than `every`.
        splinter = { gain = -8, pitch = 1.35, every = 2.5 },
        empty = { gain = -5 },
        pulse = { gain = 1 },
        -- The nearest finds answer one after another.
        echo = { gain = 0, most = 4, first = 0.25, apart = 0.38, reach = 100000 },
        dock = { gain = 2 },
        undock = { gain = 2 },
    },

    signals = {
        radio = { gain = -8, every = 1.5 },
        -- Its next comes the sooner the nearer the missile is, but not before the last has died away.
        missile = { gain = -4, every = { 0.4, 1.4 }, share = 0.22 },
        job = { gain = -5 },
        money = { gain = -5, every = 2 },
    },

    -- The screens. Of what happens within one frame the highest `rank` is heard; the same is not heard again within
    -- `every`.
    screens = {
        moments = {
            hover       = { sound = "ScreenHover", rank = 0, gain = 0, every = 0.05 },
            step        = { sound = "ScreenStep", rank = 1, gain = 0, every = 0.05 },
            typing      = { sound = "ScreenTyping", rank = 1, gain = 0 },
            click       = { sound = "ScreenClick", rank = 2, gain = 0 },
            confirm     = { sound = "ScreenConfirm", rank = 3, gain = 0 },
            back        = { sound = "ScreenBack", rank = 3, gain = 0 },
            tab         = { sound = "ScreenTab", rank = 4, gain = 0 },
            pick        = { sound = "ScreenPick", rank = 4, gain = 0 },
            pickMany    = { sound = "ScreenPickMany", rank = 5, gain = 0 },
            mapFly      = { sound = "ScreenMapFly", rank = 6, gain = 0 },
            deny        = { sound = "ScreenDeny", rank = 7, gain = 0 },
            orderGo     = { sound = "ScreenOrderGo", rank = 8, gain = 0 },
            orderStop   = { sound = "ScreenOrderStop", rank = 8, gain = 0 },
            orderGuard  = { sound = "ScreenOrderGuard", rank = 8, gain = 0 },
            orderAttack = { sound = "ScreenOrderAttack", rank = 9, gain = 0 },
            news        = { sound = "ScreenNews", rank = 9, gain = 0 },
            contact     = { sound = "ScreenContact", rank = 9, gain = 0 },
            mapClose    = { sound = "ScreenMapClose", rank = 10, gain = 0 },
            menuClose   = { sound = "ScreenMenuClose", rank = 11, gain = 0 },
            menuOpen    = { sound = "ScreenMenuOpen", rank = 12, gain = 0 },
            mapOpen     = { sound = "ScreenMapOpen", rank = 13, gain = 0 },
        },
        -- What goes on behind an open screen (as `engine.thrust`).
        stream = { gain = 0, rise = 0.6, fall = 0.25, muffle = { 1200, 20000 }, pitch = { 1, 1 }, quiet = 24 },
    },
}
