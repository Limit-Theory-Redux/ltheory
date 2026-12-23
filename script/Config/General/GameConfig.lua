local BalanceData = require("Shared.Data.BalanceData")
-- Distances: one game unit is 10 km. Write them as Units.km(...) / Units.m(...)
-- (Shared/Units.lua); tools/ci/config_units.py rejects a bare number for a
-- distance-named setting. A setting named like one that is not a distance
-- says what it is in a tag at its comment: [radii] [ratio] [jumps] [screen].
local Units = require("Shared.Units")
local Copy = require("Shared.Copy")
local npcsData = BalanceData.npcs()
local missionsData = BalanceData.missions()

Config.game = {
    autoTarget             = false,

    droneType              = 1, -- 1 = mining drone, 2 = combat drone
    droneSpeed             = 50,

    weaponGroup            = 1,

    enemies                = 0,

    ---@return ConfigGameShipFlight
    shipFlight = (function()
        local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

        -- Define desired real-world values
        local maxSpeedReal    = 8800     -- m/s max speed (~8.8 km/s for fighter)
        local lateralRatio    = 0.5      -- lateral/vertical thrust vs forward
        local verticalRatio   = 0.25     -- vertical thrust vs forward

        -- Convert to game units using ScaleConfig
        local maxSpeedGame = ScaleConfig:toGameUnits(maxSpeedReal, "starSystem")

        -- Derive physics values
        -- Mass from hull config (Solo = index 1)
        local mass = 5000
        local drag = 2.0
        local thrust = maxSpeedGame * mass * drag

        return {
            -- Auto-computed from desired speed/acceleration
            thrustForward  = thrust,
            thrustRight    = thrust * lateralRatio,
            thrustUp       = thrust * verticalRatio,

            -- Auto-computed physics
            linearDrag     = drag,
            angularDrag    = 20.0,

            -- Steering is a rate request, not an acceleration one
            -- (ShipFlightSystem.applySteering): the fastest the ship will
            -- turn, in radians a second, and how hard it pushes to get there
            -- (torque = clamp(rate error x gain) x torque). The rate is what
            -- stops a held turn from winding the ship up into a spin; the
            -- gain is the responsiveness -- higher snaps to the rate, lower
            -- eases into it.
            maxTurnRate    = 1.8,
            turnRateGain   = 6.0,
            -- How fast the turn rate can change (rad/s²; fitted modules
            -- scale it), and the roll rate as a share of maxTurnRate. The
            -- rate is set on the body directly, so the hull's size and
            -- shape do not change how it handles.
            maxTurnAccel   = 8.0,
            rollRateShare  = 0.6,

            -- Bumps (Meridian:softenCollisions): the hull is light to turn,
            -- so a contact off its centre would set it spinning far faster
            -- than it can steer out of. A step in contact may change its
            -- turn rate by at most `bumpSpin` rad/s, and its speed by at
            -- most `bumpSpeedShare` of what it was (or `bumpSpeedMin`
            -- game units/s, if more): a knock, not a tumble. Hulls bounce
            -- off with `restitution` of their closing speed.
            bumpSpin       = 0.35,
            bumpSpeedShare = 0.6,
            bumpSpeedMin   = 0.05,
            restitution    = 0.15,

            -- How the mouse steers (chase and first person).
            --   "virtual": a virtual joystick. Moving the mouse moves a stick
            --     (shown on the HUD); how far it is from the centre is the
            --     turn rate, so centred is straight ahead and the same place
            --     is always the same turn. It stays where it is left. Full
            --     deflection is `stickRadius` of the window height of mouse
            --     travel; within `stickDeadZone` of the centre the ship holds
            --     its heading. Reads only the mouse's movement, so it works
            --     with a confined cursor and over remote desktop.
            --   "movement": push the mouse to hold a turn, which decays back
            --     to straight when the mouse stops (`steeringDecay`).
            --   "cursor": the OS cursor's distance from the middle of the
            --     screen is the turn rate (chase only; needs a cursor that
            --     stays where it is put).
            chaseSteering  = "virtual",
            stickRadius    = 0.22,  -- [screen]
            stickDeadZone  = 0.18,
            stickCurve     = 1.6,
            steeringDecay  = 4.0,

            -- Input inversion
            invertYaw      = false,
            invertPitch    = false,

            -- Reference values for other systems
            maxSpeedGame   = maxSpeedGame,
        }
    end)(),

    -- Ship hull classes (from legacy, indexed by Enums.ShipHulls)
    -- Solo=1, Small=2, Compact=3, Medium=4, Large=5, VeryLarge=6
    shipHulls = {
        -- Scaled for globalScale 0.0001 (1 game unit = 10km)
        -- Solo ~50m, Small ~100m, Compact ~150m, Medium ~200m, Large ~300m, VeryLarge ~500m
        scale  = { 0.005, 0.01, 0.015, 0.02, 0.03, 0.05 },
        radius = { 0.003, 0.005, 0.008, 0.012, 0.018, 0.025 },
        mass   = { 5000, 10000, 18000, 30000, 50000, 100000 },
        drag   = { 2.0, 2.0, 2.0, 2.0, 2.0, 2.0 },
    },

    -- Gravity wells (Modules/Physics/Systems/GravityWellSystem.lua): every
    -- star, planet and moon with a zone. A well's depth runs 0 at its zone's
    -- edge to 1 at the body's surface (on a log scale: the zones are far
    -- bigger than the bodies), and it is what the drive, interdiction and
    -- the sensors go by.
    gravityWells = {
        -- The pull, as a share of the ship's own forward thrust at the
        -- surface, falling with the square of the distance. Never more than
        -- the thrust can climb out of; it fades out just above the surface
        -- (`floor`: none within `floor[1]` radii of it, all of it from
        -- `floor[2]`), so a ship left alone settles into a low hover
        -- instead of falling in.
        pull         = { moon = 0.10, planet = 0.22, star = 0.35 },
        maxPull      = 0.4,
        floor        = { 0.12, 0.45 },
        -- The travel drive takes longer to charge deep in a well: up to
        -- this many times longer again at the surface.
        charge       = { moon = 0.8, planet = 1.6, star = 2.5 },
        -- A hostile armed ship this close (metres), that can see you, stops
        -- the drive charging, and pulls you out of warp, while you are at
        -- least `minDepth` into a well.
        interdiction = { range = 30000, minDepth = 0.25 },
        -- Deep in a well the body's mass and glare hide a ship: other ships
        -- see it only (1 - masking x depth) as far (the player's sensors
        -- hear ships deep in one over more noise: SensorModel.wellBackground).
        masking      = 0.55,
        -- How a well feels: a low tone crossing its edge (`edgeGain`), a
        -- slow thrum every `thrumEvery` seconds from `thrumDepth` in (louder
        -- deeper), and darker edges of the view (Config.render.speedFeel
        -- vignette.well).
        cue          = { edgeGain = 0.55, thrumDepth = 0.35, thrumGain = 0.45, thrumEvery = 6.0 },
    },

    travelDrive = {
        chargeRequired  = 3.0,      -- seconds holding T to activate
        speedMultiplier = 30000000, -- open-space cruise multiplier (~0.2 AU/s at 1000 m/s base)
        rampUpSpeed     = 0.3,
        rampDownSpeed   = 1.5,

        -- Max speed multiplier per zone type
        maxSpeedByZone = {
            moon      = 2000,
            planet    = 15000,
            star      = 200000,
            openSpace = 30000000,
        },

        -- The drive drops out by itself just short of a planet, moon or star
        -- in the ship's path (TravelDriveSystem): far enough out that the
        -- ship, coasting down under its drag, stops clear of the surface.
        -- Smaller things -- stations, rocks, ships -- the ship passes
        -- through while the drive is engaged.
        dropOut = {
            margin   = 0.25, -- clearance kept above the surface, in radii
            reaction = 0.4,  -- seconds of travel allowed on top of the coast
        },
        -- While the drive is engaged the asteroid rocks are only drawn, not
        -- there to hit (AsteroidFieldSystem), except within this distance of
        -- where the autopilot is taking the ship; none are put back closer to
        -- the ship than `asteroidClearance` beyond its hull.
        asteroidKeepRadius = Units.km(600),
        asteroidClearance  = Units.m(500),
        -- Warping to an asteroid field: how far out past its edge the ship
        -- drops out, so it stops cleanly short of entering the rocks
        fieldStandoff      = Units.km(220),
    },

    -- The galaxy around the played star system: other systems as nodes, and
    -- the jump-gate network between them (Modules/Navigation). Only the
    -- played system is generated in full; the others are names, seeds and
    -- positions until something travels there.
    galaxy = {
        systemCount       = { min = 10, max = 16 }, -- including the played system
        -- Nodes closer than this fraction of the universe radius are re-rolled
        -- (up to `placementTries` times), so systems don't clump.
        minSeparation     = 0.25,
        placementTries    = 30,
        -- On top of the spanning tree that keeps every system reachable: links
        -- to each system's nearest neighbours, while both ends have room.
        nearestLinks      = 2,
        maxLinksPerSystem = 4,
        -- A neighbour farther than this many times the system's nearest one
        -- gets no extra link (keeps the graph local; the tree still links it).
        maxLinkStretch    = 2.5,
        -- A link that is still the only way between two parts of the galaxy
        -- gets a second route beside it, so one closed gate never cuts a
        -- system off. Systems with this many links are passed over for it
        -- unless every choice is that full.
        maxLinksSecondRoute = 5,
        -- The star-system ruleset of each system other than the one the game
        -- started in (which is the scenario's), picked by weight from the
        -- system's seed. Frontier: three to six planets and one or two
        -- belts (the career's start); Standard: three to eight planets and up
        -- to three belts, so more GPU memory (each planet past the first two
        -- has a half-size surface texture). Planet types by orbit:
        -- Config/Gen/Rulesets/PlanetTables.lua.
        rulesets = {
            { name = "Frontier",                   weight = 4 },
            { name = "StandardSolarSystem",        weight = 2 },
            { name = "StandardBinarySolarSystem",  weight = 1 },
            { name = "StandardTrinarySolarSystem", weight = 1 },
            { name = "ShatteredBelt",              weight = 1 },
            { name = "GiantsHarbour",              weight = 1 },
            { name = "FrostReach",                 weight = 1 },
            { name = "DyingStar",                  weight = 1 },
        },
    },

    -- The jump drive (a capital's C module, res/data/modules.toml): from the
    -- galaxy map, to any system within its reach (the fit's jumpRange, in
    -- shares of the galaxy's radius), gate or no gate, with a navigator
    -- aboard (`navigators` below). It charges for `spoolTime` seconds
    -- (docking calls it off) and burns one of the `embers` in the hold, the
    -- first of them there is; the navigator then rests for `cooldown`
    -- seconds, times the ember's `rest`, and times `restless` more unless
    -- they drink a `draught` before the crossing. `tear`: the chance that
    -- the ember leaves a rift where the ship was, which stays open for
    -- `tearLasts` seconds. `strain`: how much of a stray's roughness it lets
    -- through. The ship arrives in the system's open space, not
    -- at a gate.
    jumpDrive = {
        spoolTime     = 10,
        cooldown      = 120,
        embers = {
            { item = "Hallowed Ember", rest = 0.5, tear = 0, strain = 0 },
            { item = "Void Ember",     rest = 1,   tear = 0, strain = 1 },
            { item = "Cut Ember",      rest = 1,   tear = 0.3, strain = 1.3 },
        },
        draught       = "Quieting Draught",
        restless      = 2.5,
        tearLasts     = 5400,
    },

    -- Licensed navigators (Modules/Navigation/Managers/Navigators.lua), leased
    -- from the Vesperate at lawful stations: `fee` once and `perHour` after,
    -- how fast they take a ship into a jump (`spool`) and how long they rest
    -- after one (`rest`). With one aboard, gate tolls are cut by `tollCut`,
    -- and a guttering gate takes a capital ship for `passage` credits. One
    -- lost with the ship is replaced after `insuredWait` seconds.
    navigators = {
        grades = {
            { rank = "Second Hand", text = "Steady, and slow to wake", fee = 12000, perHour = 1500, spool = 1, rest = 1 },
            { rank = "Helm", text = "Quick into a jump, soon ready for the next", fee = 40000, perHour = 4000,
                spool = 1.25, rest = 0.6 },
        },
        tollCut     = 0.25,
        passage     = 5000,
        insuredWait = 1200,
        -- Unlicensed navigators: `fee` once, then `share` of what the player
        -- earns. `tear`, `drift` and `longDrift` are the chances that a
        -- crossing leaves a rift, or ends in the wrong system (`longDrift`
        -- beyond half of the drive's reach); `pursuit`, how hard the
        -- Proctors look for them.
        strays = {
            { rank = "Runaway", text = "Raw talent, no training", fee = 5000, perHour = 0, share = 0.04,
                spool = 1.1, rest = 0.8, tear = 0.25, drift = 0.12, longDrift = 0.25, anywhere = false, pursuit = 1 },
            { rank = "Washout", text = "Safe on short jumps, panics on long ones", fee = 3000, perHour = 0, share = 0.03,
                spool = 1, rest = 1.2, tear = 0.08, drift = 0.03, longDrift = 0.5, anywhere = false, pursuit = 1 },
            { rank = "Defector", text = "The best there is, and hunted for it", fee = 30000, perHour = 0, share = 0.08,
                spool = 1.3, rest = 0.5, tear = 0, drift = 0, longDrift = 0, anywhere = false, pursuit = 2 },
            { rank = "Unspoken", text = "Perfect jumps. Something else picks the way", fee = 15000, perHour = 0, share = 0.06,
                spool = 1.5, rest = 0.3, tear = 0.15, drift = 0.1, longDrift = 0.1, anywhere = true, pursuit = 1 },
        },
        -- A station in rough space has a stray this often; they move on
        -- after `strayStay` seconds
        strayChance = 0.35,
        strayStay   = 7200,
        -- The chance that a stray aboard is recognised: docking at a lawful
        -- station, in a security scan, when a crossing leaves a rift; and
        -- the standing it costs with the Vesperate and the realm here
        noticedBy   = { dock = 0.12, scan = 0.35, tear = 0.5 },
        noticedStanding = 0.08,
    },

    -- The Vesperate's hunters (Modules/NPC/Proctors.lua): once a stray has
    -- been noticed they come `every` so many seconds, `ships` strong, ask
    -- for them, and wait `grace` seconds. Handing the stray over, to them or
    -- at a lawful station, pays `payShare` of what one of their kind asks to
    -- come aboard (less than it, so nobody deals in them), and `standing`.
    proctors = {
        every    = { 900, 1800 },
        ships    = { 2, 3 },
        distance = Units.km(50),
        grace    = 45,
        payShare = 0.8,
        standing = 0.1,
    },

    -- Pirate raids led by a stray, away from any gate
    -- (Modules/NPC/StrayRaids.lua): `every` so many seconds of play, the
    -- warship by the system's hostility level (from 0; "": none), `guards`
    -- raiders with it, `distance` from the hauler they come for. They cross
    -- out after `stay` seconds, or `spool` seconds after the warship falls
    -- below `fleeAt` of its hull.
    strayRaids = {
        every    = { 3600, 7200 },
        ships    = { "", "pirateRaider", "pirateDestroyer", "pirateCruiser", "pirateCruiser", "pirateBattleship" },
        guards   = { 1, 2 },
        distance = Units.km(30),
        stay     = 420,
        spool    = 20,
        fleeAt   = 0.35,
    },

    -- Jump gates in the played system, one per link of its node.
    jumpGates = {
        -- How many of the system's points of interest (planets, asteroid
        -- belts) the gates gather at; the gates are shared out between them.
        pointsOfInterest = { min = 1, max = 2 },
        radius           = Units.km(4),  -- ring radius
        -- Distance from a planet, in planet radii (stations sit at 2.5).
        planetDistance   = 4.0,  -- [radii]
        -- Distance from an asteroid belt's centre line, in belt widths.
        beltDistance     = 0.75,  -- [ratio]
        -- Distance from the star, in star radii, when the system has no
        -- planets or belts.
        starDistance     = 6.0,  -- [radii]
        -- Up or down from the point of interest's plane, as a fraction of
        -- the distance above.
        heightJitter     = 0.15,
        -- F (interact) jumps through the nearest gate within this distance of its
        -- centre; a course's autopilot jumps on its own once this close.
        activationRange  = Units.km(80),
        -- A gate takes a ship only out of warp speed and below this many
        -- times its normal top speed (the autopilot slows for it), and
        -- spools up for this long before the jump.
        entrySpeed       = 1.6,
        spoolTime        = 1.5,
        -- Seconds added to the spool when the ship has just left warp, so a
        -- gate is never entered straight out of warp
        postWarpDelay    = 3.0,
        -- Where a jump arrives: this many ring radii out from the arrival
        -- gate, on the side away from the system the ship came from.
        arrivalDistance  = 4.0,  -- [radii]
        -- Seconds the screen fades back in after a jump.
        fadeTime         = 1.0,
        -- Seconds the view fades into the loading screen before the system
        -- is left (the world keeps moving under it: no cut to black).
        departFade       = 0.9,
        -- Arriving: this many seconds nothing sees the ship while it holds
        -- still (below `graceSpeed`, a share of its top speed) and its guns
        -- are quiet; moving or firing ends it.
        arrivalGrace     = 10.0,
        graceSpeed       = 0.05,
    },

    -- Factions (Modules/NPC/Factions.lua): a faction is also the ship's
    -- Targetable team. `hostileTo`: the factions its ships attack.
    factions = {
        player   = { name = "You",      color = { 0.3, 1.0, 0.45 }, hostileTo = { pirate = true } },
        security = { name = "Security", color = { 0.35, 0.65, 1.0 }, hostileTo = { pirate = true } },
        -- Traders' own ships are unarmed; their mercenaries fight pirates
        trader   = { name = "Trader",   color = { 0.85, 0.85, 0.7 }, hostileTo = { pirate = true } },
        pirate   = { name = "Pirate",   color = { 1.0, 0.3, 0.25 },
                     hostileTo = { player = true, security = true, trader = true } },
        -- (its Proctors fight the player over a stray: Modules/NPC/Proctors.lua)
        vesperate = { name = "The Vesperate", color = { 0.80, 0.66, 1.0 }, hostileTo = { pirate = true } },
    },

    -- The galaxy's realms and pirate clans (Modules/NPC/Polities.lua), their
    -- names procedural (Modules/NPC/FactionNames.lua). Realms hold
    -- constellations round their capitals, clans the fringes; each system's
    -- hostility follows from who holds it and how firmly (control 0..1).
    polities = {
        realms = { perSystems = 5, min = 2, max = 3 }, -- one per this many systems
        clans  = { perSystems = 6, min = 2, max = 3 },
        lawfulShare = 0.65,           -- of the systems, held by realms at the start
        control = {
            capital = 1.0,
            jitter = 0.05,
            borderPenalty = 0.08,     -- per clan system next door
            clan = { 0.55, 0.85 },
        },
        -- Of the rest of a generated system's hold, the share the guild
        -- holds (the remainder goes to the strongest neighbour of the other side)
        guildCut = 0.5,
        -- The owner's share to hostility: a realm's system is Secure from
        -- `secureFrom`, Guarded from `guardedFrom`, else Contested; a clan's
        -- is Lawless from `lawlessFrom`, else Contested. Either way only
        -- while it leads its strongest rival by `margin`; a close race is
        -- Contested
        levels = { secureFrom = 0.7, guardedFrom = 0.4, lawlessFrom = 0.4, interdictedFrom = 0.78, margin = 0.15 },
        -- The border war, a round every `tick` seconds (the system being
        -- played sits out; it is decided when the player leaves). Tuned with
        -- a headless run over random galaxies: about one system changes
        -- hands per hour, realms holding about two thirds (tools/polity-sim.lua).
        tick = 720,
        regen = 0.3,                  -- toward the owner's target, per round
        realmTarget = { perJump = 0.12, min = 0.55 }, -- 1 at the capital, less per jump from it
        clanTarget = 0.8,
        raid = 0.10,                  -- a realm system loses, per clan system's control next door
        patrol = 0.075,               -- a clan system loses, per realm system's control next door
        support = 0.02,               -- a realm system gains, per realm system's control next door
        noise = 0.06,
        -- Each round, each clan may raid a realm system next to one of its
        -- own, each realm purge a clan system next to one of its own: a
        -- hit to its control (times 0.5..1 by the striker's own control),
        -- `focus` of the time on the weakest there (a campaign follows through)
        raids  = { chance = 0.90, hit = { 0.32, 0.50 }, focus = 0.14 },
        purges = { chance = 0.72, hit = { 0.30, 0.48 }, focus = 0.12 },
        flipMargin = 0.12,            -- a rival's share past the owner's by this...
        flipRounds = 3,               -- ...this many rounds in a row takes the system
        flipTo = 0.66,                -- the new owner's share at least
        grace = 32,                   -- rounds a system just taken is left alone
        capitalFloor = 0.5,
        minClanSystems = 1,           -- below this, a clan rises in the weakest realm system
        -- The player's doings, in the system being played
        killShift = 0.012,            -- a pirate destroyed: toward the realm
        securityKillShift = 0.02,     -- a security ship destroyed: toward the clans
        hideoutShift = 0.1,           -- a hideout found out
        -- Pairwise bilateral diplomacy & guild-backed resilience (Modules/NPC/Polities.lua)
        diplomacy = {
            exhaustionBorder = 0.003,
            exhaustionBorderCap = 0.010,
            exhaustionStrikeAttacker = 0.018,
            exhaustionStrikeDefender = 0.025,
            exhaustionTransferWinner = 0.04,
            exhaustionTransferLoser = 0.07,
            exhaustionDecayWar = 0.009,
            exhaustionDecayPeace = 0.035,
            truceThreshold = 0.80,
            truceChance = 0.25,
            truceRounds = { 8, 14 },
            truceRelief = 0.45,
            escalateOpposite = 0.40,
            escalateClan = 0.28,
            escalateRealm = 0.18,
            deescalateRealm = 0.015,
            coolPact = 0.04,
            allianceSupportMult = 1.25,
            guildDefenseScale = 0.60,
            guildRegenScale = 0.60,
        },
    },

    -- The player's influence: their share of each system's contest
    -- (Modules/NPC/Polities.lua `gain`), how they win a system without a
    -- fleet. Every gain is times the system's `resist` (1 on the fringe, less
    -- toward a realm's capital), and `spill` of it goes to each system next
    -- door. Tuned with tools/polity-sim.lua: a border system in 2-4 hours of
    -- steady work.
    influence = {
        gains = {
            contract = 0.03,          -- a station contract done
            shortage = 1.5,           -- ...times this when it filled a real shortage
            bountyPerTier = 0.01,     -- a bounty voucher cashed, per tier
            tradePer10k = 0.005,      -- per 10k cr bought or sold at a station
            tradeWanted = 2.0,        -- ...times this for goods the station is short of
            outpost = 0.004,           -- each of your outposts in the system, per minute
            chart = 0.0075,            -- a signal or anomaly resolved, a site found
            intel = 0.01,             -- a lead or a chart sold
            hideout = 0.06,           -- a pirate hideout revealed
            relief = 0.15,            -- a relief appeal met (times its severity)
            equityPer10 = 0.005,      -- per round, per 10% stake in a station there
            majority = 0.05,          -- per round, per station you hold the majority of
            -- A pirate's (the Black Flag, or a feared name: Influence.terrorizes)
            terror = 0.02,            -- a ship shot down
            terrorSecurity = 0.03,    -- ...a security ship
            plunder = 0.03,           -- a ship that gave up its cargo
        },
        spill = 0.25,                 -- of a gain, to each system next door
        resist = { perJump = 0.43, fringe = 3, min = 0.14, clan = 0.90 },
        decay = 0.04,                 -- of your share, each round you did nothing there
        guildTarget = 0.12,           -- the guild's share drifts toward this...
        guildRegen = 0.15,            -- ...by this much of the gap each round
        guildFromTrade = 0.25,        -- the guild's cut of your trade's influence
        ledgerKeep = 0.8,             -- the ledger of recent gains keeps this each round
        claimRounds = 2,              -- rounds your share must lead before you can claim
        claim = { base = 30000, tariffHours = 1.5, standingPerShare = 0.25 },
        -- A polity you take share from charges you more at its markets:
        -- tax and fees times 1 + perTaken x the share taken lately (at most
        -- `max`); `takenKeep` of it stays each round. Below `embargoBelow`
        -- standing its markets will not trade with you (docking still does,
        -- until hostile)
        tariff = { perTaken = 2.0, max = 3.0 },
        takenKeep = 0.9,
        embargoBelow = -0.15,
    },

    -- Relief appeals (Modules/Economy/Managers/Relief.lua): every `scan`
    -- seconds the galaxy's crises post appeals, at most `maxAppeals` open,
    -- each for `deadline` seconds (a range). A shortage is a basket good
    -- below `shortageBelow` of what a station keeps (asking enough to bring
    -- it to `fillTo`, `units` at most); a rebuild is a station of the system
    -- being played with `rebuildOrders` or more ships' parts awaited; a
    -- blockade is a realm's system whose clans' share rose `blockadeRise` in
    -- `blockadeRounds` rounds (meet it with `kills` pirate kills there).
    -- Goods handed in pay `payMult` times their base price. A funded convoy
    -- costs `convoyMult` times the goods (`mercPerKill` a kill for a
    -- blockade) plus `convoyPerJump` a jump, arrives after `convoyTime` +
    -- `convoyJumpTime` a jump, is lost at `convoyLoss` by the system's
    -- hostility (refunding `convoyRefund`), and counts `convoyWeight`.
    -- The owner and guild answer too: by the deadline they would have met
    -- it all, and what they met is theirs. A met appeal leaves the system
    -- `grateful` for `gratitude` seconds: your share there does not fade
    -- and your contracts there count `gratefulContracts` times.
    -- Station equity (Modules/Economy/Managers/StationEquity.lua): a
    -- station's worth is what it keeps and holds at base prices, times
    -- `valueMult`, over 100 shares; each share held adds `premium` to the
    -- next one's price; selling back loses `sellCut`. A realm sells at most
    -- `capitalMax` shares of a station in its capital; past `takenFrom`
    -- shares, each share bought counts `takenWeight` / 100 as share taken
    -- from the owner. Dividends: `yieldPerHour` of the scarcity-adjusted
    -- capped-stock worth, paid every `dividendEvery` seconds and bounded
    -- across all stakes by `maxDividendsPerHour`. Investing pays
    -- `investLabour` times the materials of an expansion
    -- (Config.game.demand.construction).
    equity = {
        valueMult = 0.08,
        premium = 0.01,
        sellCut = 0.1,
        capitalMax = 49,
        takenFrom = 25,
        takenWeight = 0.5,
        yieldPerHour = 0.005,
        maxDividendsPerHour = 4000,
        dividendEvery = 600,
        investLabour = 0.6,
    },

    relief = {
        scan = 120,
        maxAppeals = 6,
        deadline = { 2700, 5400 },
        shortageBelow = 0.25,
        fillTo = 0.6,
        units = { 20, 300 },
        rebuildOrders = 2,
        blockadeRise = 0.1,
        blockadeRounds = 3,
        kills = { 4, 8 },
        payMult = 1.3,
        convoyMult = 1.6,
        mercPerKill = 2500,
        convoyPerJump = 400,
        convoyTime = 240,
        convoyJumpTime = 300,
        convoyLoss = { 0.02, 0.05, 0.15, 0.3, 0.45 },
        convoyRefund = 0.5,
        convoyWeight = 0.6,
        gratitude = 86400,
        gratefulContracts = 1.5,
        standing = 0.06,
    },

    -- The player's standing with each faction (Modules/NPC/Reputation.lua),
    -- on Legacy's disposition scale (dispoMin..dispoMax, thresholds below).
    reputation = {
        initial = { security = 0.2, trader = 0.3, pirate = -0.6, vesperate = 0.1 },
        killPenalty    = 0.25, -- destroying a ship of a faction
        enemyKillBonus = 0.05, -- ...to each faction hostile to it
        damagePenalty  = 0.01, -- per hit on a ship of a faction
        -- An attack asks before it can turn a faction hostile: when the next
        -- kill plus this many hits would cross Config.game.dispoHostileThreshold
        hostilityWarningHits = 3,
        -- Grudges cool: a standing below its kind's starting one creeps back
        -- this much a minute, once the player has done that faction no harm
        -- for `calm` seconds. Never for a realm the player's Black Flag is
        -- at war with.
        drift = { perMinute = 0.004, calm = 600 },
        -- Reparations lift a hostile standing to `margin` above the hostile
        -- line, at `perPoint` credits for each whole point of standing.
        reparations = { perPoint = 250000, margin = 0.05 },
    },

    -- How dangerous each star system is (galaxy map colour, arrival banner,
    -- and which NPCs it has: ships per role of Config.game.npc.roles; escorts
    -- come with the ships they guard). Which level a system is follows from
    -- who holds it (`polities` above).
    -- Security / hostility tiers and NPC ship roles (res/data/npcs.toml)
    hostility = npcsData.hostility,
    npc       = npcsData.npc,

    -- The player's targets (Meridian:maxTargets, TargetsPanel): how
    -- many the ship can hold, base + perMount for each weapon or tool mount,
    -- kept within min..cap. The guns spread over the ones being attacked.
    targeting = {
        base     = 1,
        perMount = 1,
        min      = 2,
        cap      = 8,
    },

    -- Mining (Modules/NPC/Managers/MiningField.lua, Jobs/Mining.lua): rocks
    -- picked from each belt, their ore by weight, units by rock size.
    mining = {
        rocksPerBelt    = 24,
        unitsPerScale   = 0.004, -- a rock of this scale holds one unit
        regrowPerSecond = 0.02,  -- units a rock grows back per second
        timePerUnit     = 3.0,   -- seconds a miner takes per unit of common ore
        -- Fallback cut-time multipliers (authoritative values live in res/data/ores.toml [cut_time])
        rarity = { common = 1.0, uncommon = 1.3, rare = 2.2, exotic = 4.5 },
        sellTime        = 8.0,   -- seconds docked to sell the hold
        -- A station holding this many targets of an ore wants no more of it;
        -- when no station of the system wants any ore of its belts, the NPC
        -- miners haul instead (an export out through a gate, or goods between
        -- the stations), coming back to the rocks when one runs short
        surplusAt       = 1.25,
        playerRange     = Units.km(50),   -- how far off a rock's surface the mining laser reaches (x scanRange)
        rockRadiusScale = 1.4,   -- [ratio] a rock's surface reaches this far out, in its scale (the
                                 -- meshes are lumpy: well past a sphere of radius `scale`)
        playerScanInterval = 0.3, -- seconds between looks for a rock in reach
        -- What the rocks hold is data: res/data/ores.toml
    },

    -- Moons (Modules/CelestialObjects/Managers/Moons.lua): one deposit each
    -- of a moon mineral found nowhere else (res/data/ores.toml
    -- [composition.moon_icy], [composition.moon_rocky]). A mining laser
    -- cannot cut a moon: it takes a Lunar Lance (tool kind "moon") on a hull
    -- with a lance frame (the Bakunawa). The lance reaches `lanceRange` off the
    -- surface; the ship must hold below `anchorSpeed` (a share of its top
    -- speed) to fire, spends `deploySeconds` anchoring and charging, and is
    -- held in place until the lance stops. Only the trade hubs deal in the
    -- `minerals`, and only a hub supplied by a lunar operation (`ops`)
    -- runs a line that needs them.
    -- A moon is listed and labelled only near its planet: within `showWithin`
    -- times its orbit of the planet's centre.
    moons = {
        icyChance  = 0.4,
        units      = 600,  -- units a moon's deposit holds untouched
        regrowPerSecond = 0.1,
        showWithin = 2.5,
        lanceRange = Units.km(1500),
        anchorSpeed = 0.08,
        deploySeconds = 6.0,
        -- Seconds the anchor takes to let go once the lance stops: until
        -- then the ship stays held, nose on the body
        releaseSeconds = 4.0,
        minerals = { "Helium-3", "Cryonite", "Titanite", "Neodymite", "Mournsilver" },
        -- A realm holding at least `minRealmSystems` systems runs one moon
        -- mining operation in its capital (Modules/Economy/Managers/LunarOps.lua):
        -- a Bakunawa anchored off a moon there, and the capital's trade hub
        -- runs the refinery lines of that mineral. It brings in
        -- `unitsPerHour`, kept on the hub's shelves up to `fill` times what
        -- the hub likes to hold.
        ops = {
            minRealmSystems = 3,
            unitsPerHour = 150,
            fill = 2.0,
            role = "lunarOperation",
            standoff = Units.km(700), -- off the moon's surface, where a Bakunawa anchors
            beamRange = Units.km(6000), -- its lance is drawn while the player is this close to it
        },
    },

    -- What gates burn (Modules/Navigation/Managers/Gatefire.lua). A gate's
    -- tank holds `tank` units; it burns `burnPerHour` all the time and
    -- `perPassage` for each ship, by hull class. Under `guttering` of a tank
    -- it gutters; empty, it is down to its embers: `emberTraffic` of the
    -- freight still moves, and large ships queue for `queue` seconds.
    gatefire = {
        tank         = 120,
        burnPerHour  = 5,
        perPassage   = { S = 0.05, M = 0.1, L = 0.25, C = 2.5 },
        guttering    = 0.3,
        emberTraffic = 0.25,
        queue        = 40,
        -- Credits a passage, by hull class; `gutteringToll` times that when
        -- the gate is not bright, and capital ships are refused then
        toll          = { S = 0, M = 100, L = 400, C = 2500 },
        gutteringToll = 2,
        -- The most the Vesperate gets into one tank in an hour, and how
        -- often the live system's gates are seen to, seconds (long enough
        -- for a whole unit)
        fillPerHour  = 40,
        tick         = 100,
        -- The share of an attacker's border pressure that comes through a
        -- gate in each state
        war = { bright = 1, guttering = 0.6, ember = 0.4, dark = 0 },
        -- A station's fuel contract: what it pays over the price, and the
        -- most units it asks for
        contract = { premium = { 1.6, 2.2 }, units = 60 },
        -- The chance that a hauler with remnant or gatefire is robbed on the
        -- way, by the hostility of the system it runs for (off-screen)
        convoyLoss = { 0, 0, 0.04, 0.08, 0.15, 0.25 },
        -- Raids on gates between systems at war (GateRaids): seconds between
        -- them, the share of a tank left in a drained one, and how often one
        -- is put out instead, and for how long
        raids = {
            every      = { 7200, 10800 },
            drainTo    = 0.1,
            darkChance = 0.3,
            darkFor    = { 1800, 5400 },
            relight    = { units = 20, pay = 12000 },
        },
    },

    -- Remnant in the economy (Modules/Economy/Managers/RemnantOps.lua). A
    -- system whose rifts hold at least `minUnits` between them refines Raw
    -- Remnant at its trade hub, and its miners rake the rifts for it. The
    -- crust of a rift grows back by `regrowPerHour` of all it can hold. A
    -- miner takes `timePerUnit` seconds a unit, leaves `keepShare` of the
    -- crust where it is, only sets out for `minLoad` units or more, and
    -- keeps away from a rift stirred past `leaveAt` (0..1).
    remnant = {
        minUnits      = 10,
        regrowPerHour = 0.5,
        timePerUnit   = 12.0,
        keepShare     = 0.35,
        minLoad       = 2,
        leaveAt       = 0.6,
    },

    -- Planets (Modules/CelestialObjects/Managers/Planets.lua): one deposit
    -- each, by the planet's type (res/data/ores.toml [composition.planet_*]).
    -- Only a Planetary Lance (tool kind "planet") on a hull with a planet
    -- frame (the Jormungandr) cuts one; it reaches `lanceRange` off the
    -- surface, anchors as a Lunar Lance does (Config.game.moons), and cuts
    -- moons too. Only the trade hubs deal in the `minerals` found on
    -- planets alone, and no station line runs on them: they are the
    -- player's to sell or refine.
    planets = {
        units      = 2400,  -- units a planet's deposit holds untouched
        regrowPerSecond = 0.25,
        lanceRange = Units.km(4000),
        minerals   = {
            "Diamond", "Resonant Quartz", "Lumen Spore", "Umbrite", "Metallic Hydrogen",
            "Saintglass", "Marrowgold", "Abyssal Wax", "Censer Resin", "Sapstone", "Cinderspar",
            "Ichorite", "Nightglass", "Blackwater", "Palefire", "Weepvine", "Hollow Amber",
        },
    },

    -- Credits (Modules/Economy/Managers/PlayerWallet.lua): bounties and repairs.
    -- A bounty is paid for the killing blow on a ship whose faction the
    -- `bountyIssuer` is hostile to (an outlaw), by the ship's role.
    -- The economies of the systems the player is not in, kept going cheaply
    -- (Modules/Economy/Managers/GalaxyEconomy.lua): every `interval` seconds
    -- each system's stations run their lines (at most `maxRunsPerStep` runs
    -- a line), feed their people and build, and its ships run as flows: its
    -- hostility level's miners (each leg of a run `legSeconds`) and traders,
    -- a gate hauler's run every `haulerCycle` seconds (at most
    -- `maxRunsPerSystem` a step). At most `maxCatchUp` seconds are made up
    -- at a time.
    -- Freight (Modules/Economy/Managers/Freight.lua): all that comes into a
    -- system or leaves it, on haulers through the gates. A trader jumping in
    -- brings what a station is short of (below `importBelow` of its target)
    -- and no station of the system makes, up to `importTo` of the target:
    -- an import stays dear, so a local one stays the better buy. A trader
    -- takes a station's surplus (beyond `exportAbove` of its target, at least
    -- `minExportWorth` of it) out through a gate, `exportChance` of the time
    -- it could also run goods between the system's stations. Each run is up
    -- to `budget` credits' worth at base prices, at most `maxLines` goods.
    -- The markets beyond are wide but not bottomless: they take
    -- `galaxyDepth` targets of a good (trade.targetValue's worth) and work
    -- through what was shipped with a half-life of `galaxyHours`. Without a
    -- limit a miner flooding every ore of the system in turn sold into all
    -- of it (~31k an hour, economy-sim --prospector --smart).
    freight = {
        importBelow    = 0.35,
        importTo       = 0.6,
        exportAbove    = 1.0,
        galaxyDepth        = 2.5,
        galaxyDepthByItem  = {
            ["Xenon Gas"]        = 3.0,
            ["Fullerene Vapor"]  = 3.0,
            ["Neutron Flux"]     = 3.0,
            ["Higgs Condensate"] = 3.0,
        },
        galaxyHours        = 3.0,
        minExportWorth     = 1500,
        exportChance       = 0.5,
        budget             = { 12000, 28000 },
        maxLines           = 8,
        maxLineBudgetShare = 0.5,
        -- Never carried between systems (it crumbles on the way)
        homeOnly           = { "Raw Remnant" },
        -- Only from a neighbouring system with some to spare: the markets
        -- beyond the galaxy have none
        neighboursOnly     = { "Refined Remnant", "Gatefire" },
    },

    -- What the goods are for (Modules/Economy/Managers/Demand.lua). Every
    -- `tick` seconds each station's people use `population.basket` (units a
    -- thousand of them use an hour); the people number
    -- `population.byArchetype` to start, have room for `room` times that,
    -- grow `grow` an hour while supplied toward the room and leave at
    -- `shrink` an hour times the share of their needs unmet, never below
    -- `min` of the start. An NPC ship docking draws `upkeep.basket` (units an
    -- hour flown) and replaces a worn fitting (at most `wearMaxPrice`) at
    -- `wear` an hour. Every `construction.every` hours a system starts
    -- expanding its most crowded station (at most `maxOpen` at once, up to
    -- `maxRoom` times its people): a bill of materials the station wants on
    -- top of its stock and builds with as it comes in, leaving `keep` of what
    -- its lines keep (what has not come in `maxWait` hours is shipped in);
    -- built, it has room for `room` more of the start.
    -- A station keeps `stockHours` of what it uses (smoothed over
    -- `rateHours`) on top of its targets, so it bids for it and the haulers
    -- bring it in.
    demand = {
        enabled    = true,
        tick       = 10,
        stockHours = 12,
        rateHours  = 6,
        population = {
            byArchetype = { tradeHub = 4000, shipyard = 2500, refinery = 1500, outpost = 800, hideout = 600 },
            basket = {
                { "Water", 6 }, { "Oxygen", 3 }, { "Biomass", 2 }, { "Energy Cell", 10 },
                { "Polymer Composite", 0.5 },
                -- Metal goods (tools, fittings, appliances) wear out and
                -- are replaced: a steady draw on the ores behind them
                { "Aluminum", 8 }, { "Iron", 6 }, { "Copper", 6 }, { "Steel", 6 },
            },
            room   = 1.1,
            grow   = 0.005,
            shrink = 0.05,
            min    = 0.5,
        },
        upkeep = {
            basket = {
                { "Energy Cell", 3 }, { "Hydrogen", 1.5 }, { "Steel", 0.3 }, { "Micronite", 0.1 },
                { "Polymer Composite", 0.2 },
            },
            wear         = 0.04,
            wearMaxPrice = 8000,
        },
        construction = {
            every   = { 6, 12 },
            maxOpen = 2,
            maxRoom = 2.5,
            keep    = 0.5,
            maxWait = 24,
            projects = {
                { name = "Habitat ring", room = 0.25, bill = {
                    { "Steel", 150 }, { "Aluminum", 200 }, { "Glassiron", 40 }, { "Polymer Composite", 150 },
                    { "Silicon", 100 } } },
                { name = "Docking arm", room = 0.15, bill = {
                    { "Steel", 200 }, { "Iron", 150 }, { "Copper", 100 }, { "Micronite", 40 }, { "Aluminum", 100 } } },
                { name = "Fabrication bay", room = 0.2, bill = {
                    { "Steel", 120 }, { "Micronite", 60 }, { "Silicon", 120 }, { "Copper", 120 }, { "Platinum", 20 },
                    { "Runed Core", 2 } } },
            },
        },
        -- Steady high-tech station consumption for exotic gases and flux
        -- (thruster grids, shield arrays, jump-gate & reactor stabilization).
        -- Only draws surplus above `keep` * targetStock so local crafting and
        -- regular trade are never starved and population `unmet` is unaffected.
        exoticOps = {
            keep = 0.5,
            surplusBoost = 0.5,
            overflowBoost = 70.0,
            byArchetype = { tradeHub = 1.0, shipyard = 0.65, refinery = 0.45, outpost = 0.15, hideout = 0.10 },
            basket = {
                { "Xenon Gas", 65 },
                { "Fullerene Vapor", 65 },
                { "Neutron Flux", 42 },
                { "Higgs Condensate", 50 },
            },
        },
    },

    galaxyEconomy = {
        interval       = 60,
        maxCatchUp     = 6 * 3600,
        maxRunsPerStep = 200,
        legSeconds     = 60,
        haulerCycle    = 255,
        maxRunsPerSystem = 40,
        -- A system never visited has 1..this many provisional stations
        provisionalStations = 3,
        -- Milliseconds a frame may spend on a pass (it is spread over frames)
        frameBudget    = 0.5,
    },

    -- Market events (Modules/Economy/Managers/MarketEvents.lua): every so
    -- often something happens in a system within `range` jumps of the
    -- player -- a refinery fire, a mining boom -- and for a while every
    -- station there values some goods at `factor` times what it would
    -- (easing in and out over `ramp` of the time). Posted as news within
    -- `newsRange` jumps. Each kind picks `count` goods of its `groups`.
    marketEvents = {
        interval         = { 240, 480 },   -- seconds between events
        maxActive        = 4,
        range            = 3,  -- [jumps]
        newsRange        = 3,  -- [jumps]
        ramp             = 0.15,
        systemCooldown   = 480,  -- seconds after an event ends before the same system can fire again
        kindCooldown     = 1800, -- seconds for a recently fired/ended event kind to recover full weight
        kindPenalty      = 0.2,  -- minimum weight multiplier immediately after a kind fires or ends
        famineStockRatio = 0.40, -- consumable stock below this share of target boosts famine
        -- Hard caps and per-signal steps for live-system world-state weight multipliers
        worldBoosts    = { raids = 2.5, boom = 2.0, famine = 2.5 },
        worldBoostStep = { raids = 0.5, boom = 0.35, famine = 0.5 },
        kinds = {
            { id = "fire", weight = 3, groups = { "Refined Materials" }, count = { 1, 2 },
              factor = { 1.6, 2.4 }, duration = { 900, 1800 },
              title = "Refinery fire in %s", text = "Output halted: %s prices climbing" },
            { id = "boom", weight = 3, groups = { "Ore", "Raw Materials" }, count = { 1, 2 },
              factor = { 0.45, 0.7 }, duration = { 900, 2100 },
              title = "Mining boom in %s", text = "Rich strikes flood the market: %s prices falling" },
            { id = "famine", weight = 2, groups = { "Consumable" }, count = { 1, 2 },
              factor = { 1.8, 2.6 }, duration = { 600, 1500 },
              title = "Supply crisis in %s", text = "Stores running low: %s wanted at any price" },
            -- Only in the systems the player is not in: in the live one the
            -- real losses drive the demand for parts (`attrition`)
            { id = "raids", weight = 2, groups = { "Module", "Weapon" }, count = { 2, 3 }, offscreenOnly = true,
              factor = { 1.4, 1.9 }, duration = { 900, 1800 },
              title = "Pirate raids around %s", text = "Security re-arming: %s in demand" },
            { id = "gasGlut", weight = 1, groups = { "Gases" }, count = { 1, 2 },
              factor = { 0.5, 0.75 }, duration = { 900, 1800 },
              title = "Gas glut in %s", text = "A new skimmer fleet: %s cheap" },
            { id = "dataRush", weight = 1, groups = { "Data" }, count = { 1, 1 },
              factor = { 1.5, 2.2 }, duration = { 600, 1200 },
              title = "Research rush in %s", text = "The labs pay well for %s" },
        },
    },

    -- The law (Modules/NPC/Wanted.lua). Crimes against lawful ships (the
    -- `lawful` factions) heat up the system they happen in; heat makes
    -- stars at `stars` and cools at `decay` a second (`awayDecay` while the
    -- player is in another system). One star: security attacks on sight
    -- and a lawful station takes the fine (`finePerHeat`) before docking;
    -- `refuseAt` stars: lawful stations refuse to dock; `huntersAt`: security
    -- hunters come every `hunterInterval` seconds. Every crime is a little
    -- standing with the pirates (`pirateStanding` a point of heat).
    wanted = {
        lawful    = { security = true, trader = true },
        crimes    = { hit = 3, kill = 35, killSecurity = 50, demand = 25, contraband = 20, stolen = 12 },
        stars     = { 10, 30, 60, 100, 160 },
        maxHeat   = 200,
        decay     = 0.06,
        awayDecay = 0.15,
        finePerHeat = 40,
        refuseAt  = 3,
        huntersAt = 3,
        hunterInterval = { 150, 300 },
        pirateStanding = 0.003,
    },

    -- A name made: the pirates' Infamy and the hunters' Renown
    -- (Modules/NPC/Ladder.lua) climb the same six ranks at the same marks
    -- (`at` points), each with names of its own. From rank `huntedFrom` on
    -- either, the other side hunts the player (the realms' bounty hunters,
    -- the clans' revenge), at a price on their head of `perPoint` credits a
    -- point. Rank 4 is each side's big step: the Black Flag, or a realm's
    -- deputy.
    fame = {
        at = { 0, 100, 300, 700, 1500, 3000 },
        huntedFrom = 3,
    },

    -- Infamy (Modules/NPC/Infamy.lua): `perHeat` for each heat a crime
    -- raises, `per1kFenced` for each 1000 cr sold to a fence, `job` for a
    -- smuggling run or a hideout's contract. Its ranks: `blackFlag` is the
    -- one that may found a pirate faction, `terrorFrom` the one from which
    -- the player's piracy moves systems their way before founding.
    infamy = {
        names = { "Drifter", "Cutthroat", "Raider", "Captain", "Scourge", "Dread Admiral" },
        perHeat = 1.0,
        per1kFenced = 4,
        job = 25,
        perPoint = 20,
        blackFlag = 4,
        terrorFrom = 3,
    },

    -- Renown (Modules/NPC/Renown.lua), the bounty hunter's mirror of
    -- infamy: `perTier` for each tier of the vouchers cashed, `perKill` for
    -- each hostile pirate's bounty, `job` for a realm's contract. Bounties
    -- pay `payoutPerRank` more a rank past the first; from `deputyFrom` a
    -- realm vouches for the player: the lawful charter costs
    -- `deputyDiscount` less. It stands still under the Black Flag.
    renown = {
        names = { "Freelancer", "Tracker", "Bloodhound", "Headhunter", "Manhunter", "Reaper" },
        perTier = 15,
        perKill = 3,
        job = 25,
        perPoint = 20,
        payoutPerRank = 0.12,
        deputyFrom = 4,
        deputyDiscount = 0.5,
    },

    -- The pirate's ways past the Black Flag (Modules/NPC/PirateLord.lua).
    -- Storming a rival clan's revealed hideout brings out its warlord
    -- (pirate stats times `bossHealth`/`bossShield`) and `guards` guards
    -- (`guardHealth`), `distance` from the player; all dead, the hideout
    -- is the player's: `share` of the system moves from the clan,
    -- `standing` off with the clan, `infamy` earned. The player's own fence (a seized hideout, or a Black Flag
    -- outpost) pays `rate` of base for stolen goods and `contrabandSell`
    -- for contraband, and sells contraband at `contrabandBuy`. Every
    -- `plunder.every` seconds a Black Flag's raiders bring `perSystem`
    -- credits of hot `goods` home from each system it holds, `perBorder`
    -- more for each neighbouring realm system. Once a terror
    -- (Influence.terrorizes) from infamy rank `Config.game.fame.huntedFrom`
    -- the realms' bounty hunters come every `interval` seconds (`perRank` sooner each rank
    -- past it, at least `minInterval`), `squad` strong plus one a rank up to
    -- `maxSquad`, `distance` out, sturdier by `healthPerRank` a rank, but
    -- never in a system the player holds.
    pirateLord = {
        storm   = { bossHealth = 4.5, bossShield = 3.5, guards = 4, guardHealth = 1.5,
                    share = 0.3, standing = 0.3, infamy = 150, distance = 2.6 },
        fence   = { rate = 0.85, contrabandSell = 1.0, contrabandBuy = 1.20 },
        plunder = { every = 600, perSystem = 1500, perBorder = 1000,
                    goods = { "Steel", "Copper", "Aluminum", "Energy Cell", "Polymer Composite", "Micronite" } },
        hunters = { interval = 900, perRank = 150, minInterval = 360,
                    squad = 2, maxSquad = 5, distance = 3.0, healthPerRank = 0.15 },
    },

    -- Piracy (Meridian:hailTarget, H): hail a targeted cargo ship
    -- within `hailRange` and demand its cargo. Whether it gives in turns on
    -- `threat`: the player's ship (hull + shields, more for each gun)
    -- against it and its escorts. Below `fightBelow` an escorted ship
    -- fights, an unescorted one runs; between, it may do either; it gives in
    -- at `complyAt` and above. Giving in drops `share` of a cargo roll (its
    -- loot table, rolled `rolls` times, scrap left out). Every demand of a
    -- lawful ship is a crime (Config.game.wanted.crimes.demand).
    piracy = {
        hailRange  = Units.km(60),
        roles      = { trader = true, blockadeRunner = true, miner = true, pirateMiner = true, worker = true, pirateMerchant = true },
        gunWeight  = 0.35,
        armedWeight = 1.5,
        fightBelow = 0.8,
        complyAt   = 2.0,
        rolls      = 3,
        share      = 0.6,
        leave      = { "Hull Scrap", "Salvaged Electronics" },
    },

    -- Stolen goods and contraband (Modules/Economy/Managers/StolenGoods.lua).
    -- What the player takes from a lawful ship -- a demand, its wreck -- is
    -- hot for `hotTime` seconds: no lawful market buys it. Contraband (the
    -- `contrabandGroup`) never is. A security ship within `scanRange` of
    -- the player for `scanTime` seconds scans the hold (each ship once in
    -- `scanCooldown`, and the player at most once in `playerCooldown`,
    -- whichever ship); hot goods or contraband found are confiscated, and it
    -- is a crime. Cloaked or wanted (they shoot instead), no scan.
    smuggling = {
        hotTime         = 1800,
        contrabandGroup = "Contraband",
        scanRange       = Units.km(30),
        scanTime        = 4.0,
        scanCooldown    = 600,
        playerCooldown  = 300,
    },

    -- Pirate hideouts: in a system at least `minHostility` dangerous, one
    -- station in `chance` is secretly the pirates'. It looks like any other
    -- until the player comes within `revealRange` of it, or the pirates are
    -- no longer hostile (they tell you). It docks the player when the
    -- pirates are not hostile, or when the player is wanted in its system.
    -- It rebuilds the pirates lost in its system (`attrition`) and takes no
    -- lawful imports: its goods come with the pirate merchants, who unload
    -- their cargo of parts there (`manifests`), and with the pirates who
    -- bring home what they took from the haulers they shot down -- the supply
    -- lines a player can cut.
    -- Its fence buys stolen goods at `fenceRate` of their base price and
    -- contraband at `contrabandSell`, sells contraband at `contrabandBuy`;
    -- a bribe clears the player's heat everywhere for `bribeFactor` times
    -- the fines. Its job board (ContractBoard) posts pirate work.
    hideouts = {
        minHostility   = 3,
        chance         = 0.75,
        revealRange    = Units.km(120),
        fenceRate      = 0.6,
        -- Per-hideout merchant part resupply cooldowns (seconds) and plunder-backed
        -- cargo scaling (bonus budget = min(funds * scale, cap)). Without plunder
        -- revenue, deliveries wait `merchantCooldown`; fenced plunder unlocks
        -- earlier runs at `merchantPlunderCooldown` with scaled-up cargo.
        merchantCooldown        = 5400,
        merchantPlunderCooldown = 600,
        merchantPlunderScale    = 8.0,
        merchantPlunderCap      = 32000,
        contrabandSell = 0.85,
        contrabandBuy  = 1.0,
        contrabandMinSpread = 0.10,
        -- Contraband items fences stock for sale (Xeno Relics remain contraband for scans/buybacks only)
        contrabandForSale = { "Combat Stims", "Unlicensed Arms", "Cut Remnant", "Cut Ember" },
        -- Deterministic per-system, per-item contraband demand multiplier bounds and hostility shift
        contrabandDemand = { min = 0.75, max = 1.35, hostilityBias = 0.04 },
        -- Finite per-hideout, per-item contraband stock cap and restock interval (seconds per unit)
        contrabandStock = { cap = 20, restockEvery = 600 },
        -- Smugglers' fittings the fence sells (into the hangar; blackMarket in modules.toml)
        fittings       = { "Shadow Hold", "Enhanced Shadow Hold", "Reliquary Hold", "Falseface Beacon",
            "Black Ledger", "Hushbox", "Cutting Still" },
        bribeFactor    = 2.0,
        -- Finding one (Modules/Sensors/SignalTracker.lua): a station scanned
        -- (analysed) within `analyseRange` gives itself away if it is the
        -- hideout. A lead marks where it is, roughly: the uncertainty is a
        -- share of the distance from where the lead came -- a pirate's home
        -- vector read by analysing it (`vectorShare`), a nav log from a
        -- pirate the player killed (`navLogShare`, `navLogChance` of the
        -- time), a tip bought at a lawful station's bounty board
        -- (`tipPrice` credits, `tipShare`).
        analyseRange   = Units.km(20000),
        vectorShare    = 0.25,
        navLogChance   = 0.35,
        navLogShare    = 0.1,
        tipPrice       = 1500,
        tipShare       = 0.3,
        -- `procure`: the parts of the pirate ships the hideout is rebuilding
        -- (gun-running), else what its lines are short of
        weights        = { raid = 3, hit = 2, smuggle = 3, procure = 2 },
        raid  = { base = 3000, perEscort = 1500, escorts = { 0, 2 }, time = 1200 },
        hit   = { base = 6000, perEscort = 2000, escorts = { 1, 2 }, time = 1500 },
        smuggle = { units = { 4, 16 }, rewardShare = 1.2, base = 1500, perJump = 1500,
                    collateral = 1.0, time = { base = 600, perJump = 420 } },
        standing = 0.04,
    },

    -- Price history (Modules/Economy/Managers/PriceHistory.lua): every
    -- station's price for each good it deals in, every `interval` seconds,
    -- the last `samples` kept (the market tab's chart).
    priceHistory = {
        interval = 60,
        samples  = 90,
    },

    -- How a career grows (Modules/Economy/Managers/PlayerBlueprints.lua): the
    -- schematics it starts with, what running one teaches, and the
    -- limited-run copies won from bounty targets.
    progression = {
        -- A new career owns every schematic of these classes whose run makes at
        -- most `maxOutputValue` (the basic alloys and materials, so a miner can
        -- turn to industry at once), plus any named in `include`
        starterSchematics = { classes = { "Factory" }, maxOutputValue = 350, include = { "Waste Recycler" } },
        -- Mastery of an owned schematic, by completed runs: faster runs, a
        -- smaller station cut, a chance of a unit over. A tier's `runs` is for
        -- a run of `refSeconds`; a recipe needs `runs * (refSeconds / duration)
        -- ^ exponent` runs (rounded, at least `minRuns`, at most `maxRuns`), so
        -- a quick refinery batch takes many runs and an hours-long hull a
        -- couple. The names are what the Industry tab shows.
        mastery = {
            refSeconds = 300,
            exponent = 0.5,
            tiers = {
                { tier = "Master",  runs = 10, minRuns = 2, maxRuns = 60, speed = 1.2, fee = 0.6, bonusChance = 0.1 },
                { tier = "Skilled", runs = 3,  minRuns = 1, maxRuns = 20, speed = 1.1, fee = 0.8, bonusChance = 0.0 },
                { tier = "Core",    runs = 0,  minRuns = 0, maxRuns = 0,  speed = 1.0, fee = 1.0, bonusChance = 0.0 },
            },
        },
        -- Overclocked copies (BPCs): this much faster, and the station's cut times
        -- `fee` (0: none)
        copies = { speed = 1.25, fee = 0.0 },
        -- A bounty target's wreck: `chance` of a copy of a Factory or Hullworks
        -- schematic whose run makes at least `minOutputValue`, for `runs` runs
        copyDrops = { chance = 0.45, runs = { 1, 3 }, minOutputValue = 400 },
    },

    -- the Academy (Modules/Progression/Academy.lua): a new pilot's
    -- roadmap through every trade. Chapter 1 opens the rest, which can be
    -- done in any order. A task's `event` is what counts towards it and
    -- `goal` how many; its reward and the chapter's are claimed with a button
    -- (credits anywhere, items docked: they go to that station's storage).
    -- Every chapter claimed, the pilot picks one of `graduation.hulls`.
    academy = {
        chapters = {
            {
                id = "firstLight", title = "First Light", blurb = "Fly, mine and sell: the oldest trade there is.",
                reward = { credits = 1500, items = { { name = "Tractor Beam Mk I", count = 1 } } },
                tasks = {
                    { id = "mineOre", text = "Mine 20 units of ore", event = "mine", goal = 20, credits = 300,
                      hint = "Fly to an asteroid belt, target a rock and fire the Mining Laser Mk I." },
                    { id = "sellOre", text = "Sell ore on a station market", event = "sellOre", goal = 1, credits = 300,
                      hint = "Dock, open the Market tab and sell from your hold." },
                    { id = "setHome", text = "Set a home station", event = "home", goal = 1, credits = 300,
                      hint = "Docked, press SET HOME. The Home link on the HUD then flies you back." },
                },
            },
            {
                id = "shopFloor", title = "Shop Floor", blurb = "Turn rock into metal, and metal into goods.",
                reward = { credits = 2000, items = { { name = "Nebula Siphon", count = 1 } }, blueprintRuns = 3 },
                tasks = {
                    { id = "reprocess", text = "Reprocess ore into metal", event = "reprocess", goal = 1, credits = 500,
                      hint = "Industry tab: reprocess the ore in your hold or storage." },
                    { id = "factoryRun", text = "Finish a factory run", event = "factoryRun", goal = 1, credits = 500,
                      hint = "Industry tab: pick a licensed recipe and START JOB." },
                    { id = "skilled", text = "Reach Skilled on any recipe", event = "skilled", goal = 1,
                      credits = 500, hint = "Quick recipes need more runs, but each run is short." },
                    { id = "unlock", text = "Buy a new recipe license", event = "unlock", goal = 1, credits = 500,
                      hint = "Industry tab: choose an unlicensed recipe and buy its license." },
                },
            },
            {
                id = "prospector", title = "Prospector", blurb = "Clouds, moons, starlight and signals.",
                reward = { credits = 2500, items = { { name = "Ember Repeater", count = 2 } } },
                tasks = {
                    { id = "siphonGas", text = "Siphon 10 units of gas", event = "gas", goal = 10, credits = 600,
                      items = { { name = "Sunwell Collector", count = 1 } },
                      hint = "Fit the Nebula Siphon and fly into a gas cloud." },
                    { id = "moonSurvey", text = "Survey a moon's deposit", event = "moonSurvey", goal = 1, credits = 600,
                      hint = "Fly near a moon and fire a Lodestar Scanner: a Bakunawa's Lunar Lance can cut what it finds." },
                    { id = "collectSolar", text = "Collect 10 units in a radiation zone", event = "solar", goal = 10,
                      credits = 600, hint = "Fit the Sunwell Collector and fly into a pulsar or radiation zone." },
                    { id = "identifySignal", text = "Identify a signal", event = "signal", goal = 1, credits = 600,
                      hint = "Pulse with {key:General.SensorPulse|Z}, move, and pulse again until the signal resolves." },
                },
            },
            {
                id = "hiredGuns", title = "Hired Guns", blurb = "Guns, pirates and the price on their heads.",
                reward = { credits = 3000, items = { { name = "Gravewrought Plating", count = 1 } } },
                tasks = {
                    { id = "fitGun", text = "Fit a gun to your ship", event = "fitGun", goal = 1, credits = 800,
                      hint = Copy.stationTabLabel("refit") .. " tab: put an Ember Repeater on a free mount." },
                    { id = "killPirate", text = "Destroy a pirate ship", event = "killPirate", goal = 1, credits = 800,
                      hint = "Pirates fly in contested and lawless systems. Lock one and fire." },
                    { id = "collectLoot", text = "Collect loot from a wreck", event = "loot", goal = 1, credits = 800,
                      hint = "Fly close to the canister a destroyed ship leaves." },
                    { id = "claimBounty", text = "Kill a bounty target", event = "bounty", goal = 1, credits = 800,
                      hint = "Bounties tab: accept a contract, then hunt the target down." },
                    { id = "cashVoucher", text = "Cash a bounty voucher", event = "voucher", goal = 1, credits = 800,
                      hint = "Bounties tab at a lawful station: CLAIM REWARDS." },
                },
            },
            {
                id = "tradeLanes", title = "Trade Lanes", blurb = "Contracts, cargo and the next system over.",
                reward = { credits = 3000, items = { { name = "Vault Pod", count = 1 } } },
                tasks = {
                    { id = "courier", text = "Complete a courier contract", event = "courier", goal = 1, credits = 800,
                      hint = "Contracts tab: carry a package to another station." },
                    { id = "procure", text = "Complete a procurement contract", event = "procure", goal = 1,
                      credits = 800, hint = "Contracts tab: bring the goods a station is asking for." },
                    { id = "trade", text = "Buy goods in one system, sell them in another", event = "trade",
                      goal = 1, credits = 800, hint = "The Sector tab's Best spreads shows what pays to carry." },
                    { id = "jump", text = "Jump to another system", event = "jump", goal = 1, credits = 800,
                      hint = "Open the map with {key:General.CycleMapMode|M} and fly through a jump gate." },
                },
            },
            {
                id = "farSide", title = "Far Side", blurb = "Wrecks, data, anomalies and those in need.",
                reward = { credits = 3000, items = { { name = "Lodestar Scanner", count = 1 } } },
                tasks = {
                    { id = "salvageSite", text = "Salvage at a salvage site", event = "salvage", goal = 1,
                      credits = 800, hint = "Identify a salvage signal, fly there and work it with the Tractor Beam Mk I." },
                    { id = "decode", text = "Decode data at a station", event = "decode", goal = 1, credits = 800,
                      hint = "Industry tab: decode salvaged data." },
                    { id = "anomaly", text = "Find an unstable anomaly", event = "anomaly", goal = 1, credits = 800,
                      hint = "Anomalies show as signals: pulse to find them." },
                    { id = "relief", text = "Help a relief appeal", event = "relief", goal = 1, credits = 800,
                      hint = "Relief tab: deliver what a station needs, or fund a convoy." },
                },
            },
        },
        -- The last reward: one of these hulls, with its kit, in the storage of
        -- the station it is claimed at
        graduation = {
            hulls = {
                { hull = "Griffin", role = "Fighter", note = "Heavier guns and the first bay weapon.",
                  items = { { name = "Starbolt Turret", count = 2 } } },
                { hull = "Scarab", role = "Miner", note = "A big ore hold and a faster beam.",
                  items = { { name = "Mining Laser Mk II", count = 1 } } },
                { hull = "Phoenix", role = "Harvester", note = "Built to work gas clouds and starlight.",
                  items = { { name = "Nebula Siphon Mk II", count = 1 }, { name = "Sunwell Collector Mk II", count = 1 } } },
            },
        },
    },

    -- What the fighting costs (Modules/Economy/Managers/Attrition.lua): a
    -- lawful ship shot down opens a rebuild order at one of the system's
    -- stations for the parts below. The station bids for them over the odds
    -- and its lines make them, it takes them out of stock as they come in,
    -- and the role's replacement waits until the ship is built (or until
    -- `maxWait`, when the parts nobody brought are shipped in from outside).
    -- A pirate's order goes to the system's hideout (Config.game.hideouts),
    -- whose parts come with the pirate merchants; a system with no hideout
    -- gets its pirates from outside, as ever. Roles not listed are not rebuilt.
    attrition = {
        enabled       = true,
        targetBoost   = 1.0,   -- a part still wanted counts this many times on top of the target
        buildSeconds  = 60,    -- from the last part in to the ship out
        maxWait       = 600,   -- seconds before the faction ships the rest in itself
        maxOpen       = 8,     -- orders at once in a system; past it, losses are shipped in
        respawnNeedsParts = true, -- a lost ship's replacement waits for its order
        -- About 20k of parts for a patrol ship, 7-16k for the civilians
        losses = {
            security = {
                { "Steel", 40 }, { "Gravewrought Plating", 2 }, { "Ember Repeater", 2 },
                { "Aegis Cell", 1 }, { "Wingbeat Thruster", 1 }, { "Runed Core", 1 },
            },
            mercenary = {
                { "Steel", 20 }, { "Gravewrought Plating", 1 }, { "Ember Repeater", 1 },
                { "Aegis Cell", 1 },
            },
            trader = {
                { "Steel", 60 }, { "Gravewrought Plating", 1 }, { "Vault Pod", 2 },
                { "Wingbeat Thruster", 1 }, { "Runed Core", 1 },
            },
            blockadeRunner = {
                { "Steel", 55 }, { "Gravewrought Plating", 2 }, { "Aegis Cell", 2 },
                { "Emberwake Burner", 1 }, { "Vault Pod", 2 }, { "Wingbeat Thruster", 2 },
            },
            miner = {
                { "Steel", 40 }, { "Mining Laser Mk I", 1 }, { "Vault Pod", 1 }, { "Wingbeat Thruster", 1 },
            },
            worker = {
                { "Steel", 20 }, { "Wingbeat Thruster", 1 }, { "Runed Core", 1 },
            },
            -- The pirates' (at a hideout): lighter, cheaper ships
            pirate = {
                { "Steel", 15 }, { "Gravewrought Plating", 1 }, { "Ember Repeater", 1 },
            },
            pirateScout = {
                { "Steel", 8 }, { "Ember Repeater", 1 },
            },
            pirateMerchant = {
                { "Steel", 30 }, { "Vault Pod", 1 }, { "Wingbeat Thruster", 1 },
            },
            pirateMiner = {
                { "Steel", 35 }, { "Mining Laser Mk I", 1 }, { "Vault Pod", 1 }, { "Wingbeat Thruster", 1 },
            },
        },
    },

    economy = {
        startingCredits = 1000,
        hullRepairCost  = 2.0,   -- credits per point of hull where the station has no plating
        -- Repairs are made of Gravewrought Plating out of the docked station's
        -- stock (Modules/Economy/Managers/Repairs.lua): this many hull points
        -- a plate, at the station's own valuation of plating (dearer when it
        -- is short). With none on its shelves it repairs at `hullRepairCost`
        -- times `noPlatingMarkup` instead.
        hullPerPlating  = 45,    -- Hull Scrap per 45 hull points repaired at station
        noPlatingMarkup = 2.0,
        bountyIssuer    = "security",
        -- Base pirate bounties; live kills scale by system hostility, Renown,
        -- and bounded consecutive kill streak (`combatStreak`), keeping
        -- Level 3-4 hunting in the 32k-46k cr/h band.
        bounties        = {
            pirate = 525, pirateMerchant = 350, pirateMiner = 350, pirateScout = 250,
            pirateRaider = 950, pirateDestroyer = 1400, pirateCruiser = 2200,
            pirateBattleship = 7000, pirateDreadnought = 14000,
        },
        defaultBounty   = 450,   -- an outlaw of a role not listed
        -- Bounded combat kill-streak & hostility bounty scaling
        -- (Modules/NPC/Renown.lua, Meridian:onCombatKill): consecutive hostile
        -- kills add `step` per kill after the first up to `maxBonus`, reset on
        -- dock, ship destruction, or `timeout` seconds without a kill.
        -- Combined with Renown:payout() and hostility scaling, clamped to
        -- `maxTotalMult` so late-game farming cannot cause runaway inflation.
        combatStreak    = {
            step              = 0.08,  -- +8% per consecutive hostile kill past the first
            maxBonus          = 0.72,  -- hard cap +72% (1.72x at 10 consecutive kills)
            timeout           = 360,   -- seconds of inactivity before streak resets
            hostilityStep     = 0.08,  -- +8% per system hostility level above 1
            maxHostilityBonus = 0.32,  -- hard cap +32% (1.32x in Interdicted space)
            maxTotalMult      = 2.85,  -- hard cap on renown * streak * hostility
        },
    },

    -- Station shops (Modules/Economy/Systems/StationTradeSystem.lua). A
    -- station's price for a thing is its equilibrium price (ItemDefs) scaled
    -- by how far its shelves are from the target it likes to keep, so what
    -- its factories make gets cheaper and what they eat gets dearer.
    --
    -- Measured with `luajit tools/economy-sim.lua --config
    -- tools/economy-presets/tuning.lua` (8 seeds, 2 days), which runs this
    -- economy headless. Retune with the tool, not by eye.
    -- Target late-game (Level 3-4) career bands:
    --   active bounty hunting with combat streaks (--hunter --hideout): 32k-46k cr/h
    --   military & station contracts (--contractor): 28k-42k cr/h
    --   extraction & crafting careers: 26k-48k cr/h
    trade = {
        targetValue     = 12000, -- credits' worth of each thing a station likes to keep
        moonMineralTargetValue = 72000, -- deeper target book for high-value moon minerals
        targetValueByGroup = {
            ["Ore"]               = 12000,
            ["Gases"]             = 12000,
            ["Raw Materials"]     = 18000,
            ["Consumable"]        = 12000,
            ["Refined Materials"] = 12000,
            ["Components"]        = 12000,
        },
        minTargetUnits  = 4,     -- ...but at least this many units of it
        priceSoftness   = 25,    -- units added to both sides of the scarcity ratio
        minScarcity     = 0.35,  -- a glut never takes the price below this much of equilibrium
        maxScarcity     = 2.5,   -- ...nor a shortage above this much
        spread          = 0.09,  -- the house's cut either side of the price
        buyCeiling      = 4.0,   -- a station stops buying a thing at this many targets
        buyCeilingByGroup = {
            ["Ore"]               = 60.0,
            ["Gases"]             = 70.0,
            ["Raw Materials"]     = 70.0,
            ["Consumable"]        = 50.0,
            ["Refined Materials"] = 12.0,
            ["Components"]        = 8.0,
            ["Data"]              = 8.0,
        },
        defaultPrice    = 100,   -- for an item with no equilibrium price
        startStockMin   = 0.4,   -- a new station opens with this fraction of target...
        startStockMax   = 1.4,   -- ...to this much
        -- Frontier risk pricing by system hostility (0..4), and how much of what
        -- they cannot make reaches the stations of the systems the player is not
        -- in (GalaxyEconomy, importScale). Dangerous systems pay more for
        -- finished goods/consumables/refined materials, and offer cheaper raw
        -- frontier resources (creating a lucrative two-way blockade-runner loop).
        hostility = {
            importScale    = { [0] = 1.0, [1] = 1.0, [2] = 0.85, [3] = 0.55, [4] = 0.20, [5] = 0.05 },
            finishedMult   = { [0] = 1.0, [1] = 1.0, [2] = 1.03, [3] = 1.12, [4] = 1.28, [5] = 1.45 },
            rawMult        = { [0] = 1.0, [1] = 1.0, [2] = 0.98, [3] = 0.92, [4] = 0.85, [5] = 0.78 },
            hideoutBuyMult = 1.20, -- hideouts pay extra for weapons, modules, constructs & consumables
            hideoutRawMult = 0.85, -- hideouts fence plundered raw materials cheaply
        },
    },

    -- The market (Modules/Economy/Systems/MarketSystem.lua). Every station
    -- has an order book and a price is whatever someone will pay: a station
    -- bids for what its lines need and offers what it is sitting on, priced
    -- from `trade` below (its own opinion of what things are worth), and
    -- everyone else trades against those orders or posts their own. A trade
    -- happens at the price of the order that was already there, so
    -- undercutting works.
    market = {
        brokerFee      = 0.02,   -- of an order's value, to place it (not refunded)
        salesTax       = 0.03,   -- of what a sale brings in
        orderLifetime  = 3600.0, -- game seconds an order stands for
        refreshInterval = 45.0,  -- game seconds between a station re-posting its orders
        stationMargin  = 0.07,   -- how far a station's own orders sit either side of its valuation
                                 -- (tightened so intra-system trading clears bid-ask + salesTax)
        orderShare     = 0.5,    -- the share of its shortfall or surplus it puts on the book at once
        depth          = 4,      -- ...in this many steps, each at its valuation after the ones before
        reserveShare   = 0.5,    -- the share of its target it keeps back rather than offering
        scrapFactor             = 0.04, -- what a station pays for untraded junk / waste nobody bid for
        scrapMaxPrice           = 12,   -- cap on per-unit scrap buyout for untraded junk / waste
        bulkLiquidationFactor   = 0.22, -- initial overflow buyout share of live station valuation for traded commodities
        bulkLiquidationMaxPrice = 24,   -- cap on per-unit bulk liquidation before glut decay
        exoticBidFloorMult      = 0.16, -- minimum share of live valuation on exotic buy bids at buyCeiling
        exoticBidDecayPower     = 2.0,  -- diminishing-returns exponent on exotic buy bids from target to buyCeiling
        overflowCeilingMult     = 3.0,  -- generous overflow storage cap as a multiple of buyCeiling (Waste is uncapped)
        remoteJumps             = 3,    -- jumps away whose books can still be read (a module may raise it)
    },

    -- Stations making things (Modules/Economy/Systems/ProductionSystem.lua).
    -- The recipes are res/data/recipes.toml; `timeScale`
    -- compresses Legacy's durations (4 s to 4 hours) into a session.
    production = {
        timeScale      = 20.0, -- game seconds of production per real second
        stockCeiling   = 1.5,  -- a line stops once its outputs pile past this many targets
                               -- (at 3 what a station makes sat at the glut price for good)
        maxLineInputValue = 18000, -- credits' worth of input per run a station can keep up with
        -- Goods too scarce to keep a station's line fed: they come out of
        -- wrecks and closed rifts. Recipes that take them are the player's
        -- to run. (Raw Remnant: but for a hub its system's miners supply,
        -- RemnantOps.)
        noStationLines = { "Raw Remnant", "Voidpearl", "Stilled Hour", "Runed Lattice" },
        -- Hands. A line runs only when it has `workersPerLine` of them: a
        -- station's own standing crew plus the workers docked there
        -- (Jobs/Work). A Lawless system spawns none, so its factories stand
        -- idle until someone flies workers in.
        workersPerLine = 1,
        stationCrew    = 3,     -- hands a station has of its own (one spare for a rented
                                -- line at a station of three lines in a Secure system)
        shiftSeconds   = 240.0, -- how long a worker stays docked
        linesMin       = 2,    -- default/outpost recipes besides the powerplant
        linesMax       = 3,
        refineryChance = 0.6,  -- a line is a refinery this often, else a factory
        solarChance    = 0.75, -- the powerplant is a solar array this often (it needs no fuel)
        localRefineryChance = 0.85, -- a refinery line runs on a locally mined ore this often
        hullworksChance  = 0.25, -- the chance an allowed non-shipyard station also builds hulls
        -- Per-archetype industrial scale: larger structures run more lines,
        -- keep a larger standing crew, and offer more rentable factory bays.
        archetypes = {
            tradeHub = { linesMin = 5, linesMax = 6, flexBays = 1, crew = 7, rentableLines = 5, budgetMult = 1.2 },
            shipyard = { linesMin = 3, linesMax = 4, hullworks = 2, flexBays = 1, crew = 7, rentableLines = 6, budgetMult = 2.5 },
            refinery = { linesMin = 4, linesMax = 5, factories = 1, flexBays = 0, crew = 6, rentableLines = 4, budgetMult = 1.1 },
            hideout  = { linesMin = 2, linesMax = 2, refineries = 1, hullworks = 1, flexBays = 1, crew = 5, rentableLines = 3, budgetMult = 1.2 },
            outpost  = { linesMin = 2, linesMax = 3, flexBays = 0, crew = 3, rentableLines = 3, budgetMult = 1.0 },
        },
        -- Profit & demand-driven station crafting (ProductionSystem + GalaxyEconomy)
        minProfitRatio     = 0.95,  -- skip idle line when live output < input * ratio (unless urgent/short)
        urgentStockRatio   = 0.70,  -- below this share of target, produce even on thin/negative margin
        flexRetoolCooldown = 300.0, -- real seconds (5 min) between Flex Assembly Bay recipe switches
    },

    -- Fitting out a ship (Modules/Constructs/Systems/ShipFittingSystem.lua).
    -- Weapons go in the hull's mounts, modules in its slots; every one of
    -- them is an item bought or made (res/data/modules.toml).
    -- Refitting is free, but only at a station, out of its hangar.
    fitting = {
        startingHull  = "Harpy", -- the hull a new game flies (Shared/Definitions/HullDefs.lua)
        -- What a new game's first ship comes fitted with, by fitting name.
        -- Every ship after it starts empty: a fit belongs to the ship it is
        -- on (Modules/Constructs/Managers/PlayerFleet.lua).
        startingModules = { "Aegis Cell" },
        -- ...and on its mounts (the mining laser is a tool on a mount)
        startingWeapons = { "Mining Laser Mk I" },
    },

    -- The player's own industry (Modules/Economy/Managers/PlayerFactories.lua):
    -- a hangar at every station used, and lines rented from the station's own
    -- floor. A rented line takes its inputs from the hangar and puts the
    -- outputs back in it; the station takes a cut of each finished run.
    factory = {
        rentableLines     = 3,     -- lines a station will rent out
        rentShare         = 0.03,  -- the station's cut of what a run's non-waste outputs are worth
        rentMinFee        = 3,     -- ...but never less than this
        playerSpeedBonus  = 1.25,  -- throughput multiplier on player-leased and player-owned lines
        playerBonusChance = 0.08,  -- base chance per run of +1 primary output unit on player lines
        -- A permanent schematic (Managers/PlayerBlueprints.lua licenseCost)
        -- costs what this many runs of it earn at equilibrium prices, scaled
        -- by output value tier (`paybackTiers`, checked highest threshold
        -- first, falling back to `paybackRuns`) so top-tier schematics take
        -- 15 to 45 real minutes of production to pay back while starter
        -- schematics stay affordable.
        licence = {
            paybackRuns    = { Factory = 8, Hullworks = 3, Powerplant = 1100 },
            paybackTiers   = {
                { minOutputValue = 350000, Factory = 1.5, Hullworks = 1.5, Powerplant = 10  },
                { minOutputValue = 150000, Factory = 2,   Hullworks = 2,   Powerplant = 20  },
                { minOutputValue =  40000, Factory = 8,   Hullworks = 4,   Powerplant = 60  },
                { minOutputValue =  10000, Factory = 10,  Hullworks = 4,   Powerplant = 150 },
            },
            minMarginShare = 0.08, -- a thin-margin recipe is priced off this share of its output a run
            minimum        = 400,
        },
        hangarCapacity    = 25000, -- mass a hangar holds (the ship's hold is 2,400)
        -- Salvaging an item for parts (Managers/ItemSalvage): a random share
        -- of its recipe's inputs back, between these
        salvage           = { minShare = 0.25, maxShare = 0.60 },
        offlineCatchUpMax = 3600,  -- seconds of production credited on coming back
        reprocessBaseYield = 0.72, -- base mineral recovery at NPC stations
        reprocessOutpostYield = 0.92, -- bonus yield at player-owned outposts (0% tax)
        reprocessTax      = 0.05,  -- station reprocessing fee share of output value
    },

    -- What the player's ship can carry (mass, Modules/Economy/Components/StockComponent).
    cargo = {
        holdCapacity = 2400, -- the gunship's hold: ~400 units of ore
    },

    -- Docking (F): stations belong to `owner` and take ships whose faction
    -- it isn't hostile to (for the player: standing with the owner).
    docking = {
        owner       = "security",
        rangeFactor = 4.0, -- [radii] dock from this many station radii away
    },

    -- The player's cloak (X; Legacy Elements/Components/Cloak): while it is
    -- on, weapons can't lock on, NPCs notice the ship only at a fraction of
    -- their range, and the ship's own turrets hold fire. It runs on its own
    -- charge, which drains while cloaked and refills while not.
    cloak = {
        maxCharge      = 15.0, -- seconds of cloak when full
        rechargeRate   = 0.5,  -- seconds of cloak regained per second
        minCharge      = 3.0,  -- needed to switch it on
        detection      = 0.2,  -- NPCs see a cloaked ship this fraction as far
    },

    -- The player's own stations (Modules/Economy/Managers/PlayerStations.lua).
    -- Each kind is deployed from its kit; all have a hangar, a market whose
    -- orders are the owner's (NPCs that are not hostile to the player trade
    -- there), and the owner's own production lines in its specialisation.
    outposts = {
        kinds = {
            refinery = {
                name = "Refinery Outpost", kit = "RefineryOutpostKit",
                classes = { "Refinery", "Powerplant" }, lines = 4,
                description = "Refines ore and makes energy: four lines of its own.",
            },
            manufacturing = {
                name = "Manufacturing Outpost", kit = "ManufacturingOutpostKit",
                classes = { "Factory", "Hullworks", "Powerplant" }, lines = 4,
                description = "Builds parts, modules, weapons, hulls and power: four lines of its own.",
            },
            trading = {
                name = "Trading Post", kit = "StarbaseFabricator",
                classes = {}, lines = 0,
                description = "A market and storage, and nothing else to run.",
            },
            hideout = {
                name = "Asteroid Hideout", kit = "HideoutAnchorKit",
                classes = { "Refinery", "Factory", "Powerplant" }, lines = 2,
                isHideout = true,
                description = "A concealed carved-cave asteroid hideout with a built-in fence, two private lines, and safe harbor even while wanted.",
            },
        },
        -- The order the kinds are offered in
        order = { "refinery", "manufacturing", "trading" },
        -- Where they may stand: slots on the ring generated stations sit on
        -- around each planet, and along each asteroid belt
        orbitSlots = 6,
        beltSlots = 8,
        -- How close the ship must be to a slot to deploy there, and how far a
        -- slot must be from any other station or gate to be free (game units)
        deployRange = Units.km(40),
        minSpacing = Units.km(12),
        -- The market: miners sell into the owner's bids for their ore at or
        -- above this share of its base price (they go elsewhere for less);
        -- traders buy from the owner's listings at up to this share of the
        -- base price, spending up to `traderBudget` a visit
        minerMinPrice = 0.6,
        traderMaxMarkup = 1.3,
        traderBudget = 20000,
        -- While the player is in another system the outpost's market still
        -- trades: the system's miners bring this many units an hour into
        -- each bid for one of its belt ores, and traders call this often
        offscreen = { minerUnitsPerHour = 240, traderVisitsPerHour = 3 },
        -- Activity-linked NPC docking & export brokerage rebates earned per
        -- interval (seconds) from rolling trade volume and wholesale export
        -- throughput, with diminishing returns per additional outpost and a
        -- global cap. Concealed hideouts (isHideout = true) earn zero public
        -- docking or export rebates.
        dockingBonus = {
            interval          = 60,
            rollingWindowSec  = 600,
            tradeRate         = 0.04,
            exportRebateRate  = 0.05,
            maxPerOutpostHour = {
                trading       = 2400,
                manufacturing = 1800,
                refinery      = 1500,
                hideout       = 0,
            },
            diminishingDecay  = 0.70,
            globalHourlyCap   = 4500,
        },
        -- Automated regional wholesale export channel for player outposts and
        -- rented factory hangars. Prices stay below equilibrium and local
        -- shortage bids so manual hauling remains more profitable per unit.
        wholesale = {
            priceFactor             = 0.94,
            maxLocalBidShare        = 0.92,
            settlementSeconds       = 120,
            perSystemCreditsPerHour = 100000,
            globalCreditsPerHour    = 600000,
            galaxyDepthScale        = 0.35,
        },
        -- Recurring operating upkeep per hour (deducted every dockingBonus.interval)
        upkeepPerHour = {
            trading       = 1000,
            manufacturing = 800,
            refinery      = 600,
            hideout       = 300,
        },
        -- An outpost's size, as a share of a generated station's
        scale = 0.8,
        -- Its defences: an armed platform beside it, in the player's colours,
        -- that engages whatever the player is hostile to. The outpost itself
        -- cannot be destroyed; the platform can. Repairs at the outpost cost
        -- the hull rate (economy.hullRepairCost), and a platform shot down
        -- costs `rebuildCost` to put back.
        defense = {
            maxHealth = 1500, maxShield = 400, shieldRegen = 12,
            scale = 0.04, sizeClass = "large",
            offset = 2.2,         -- [radii] from the outpost's centre, in its radii
            rebuildCost = 60000,
        },
    },

    -- Sensors (Meridian:mapNpcs): a ship within `range` game units
    -- (10 km each; times the fitted scanRange stat) is identified on the maps,
    -- the overview and in space. Beyond it, it is only a signature: a marker at
    -- a rough position (off by `noiseShare` of the distance, at most
    -- `maxNoise`, drawn afresh every `refresh` seconds) with a strength by
    -- hull size, and no name or faction -- something to hunt down.
    --
    -- How loud a ship is (NpcSystem:loudness, 0..1: its size, and firing,
    -- mining, running hard; a pirate lying in wait among the rocks is quiet)
    -- scales all three: it is identified within range x (0.6 + 0.8 x loud),
    -- shows as a signature at all within detectRange x (0.25 + loud), and is
    -- uncertain by noiseShare x (1.5 - loud) of the distance. The fit's
    -- scanRange widens both ranges, signatureRange the second,
    -- signatureAccuracy divides the error.
    --
    -- A signal stays put where the sensors place it (Modules/Sensors/
    -- SignalTracker.lua): the truth is somewhere in a sphere round the
    -- estimate, and scans and pulses shrink it. Passive listening only
    -- charts what is close (`scan.passiveShare` of the identify range);
    -- further out, a signal is charted by scanning it.
    --
    -- To scale: 1 AU is about 15 million game units, so these are a planet's
    -- neighbourhood (identify, ~1M km) and a good part of the system (detect,
    -- ~3 AU for an ordinary ship, ~1.4 AU for a pirate hiding in a field).
    sensors = {
        range       = Units.km(6e5),  -- ~600k km base identify range (scaled by scanRange & loudness)
        detectRange = Units.km(2.5e7),  -- ~0.17 AU base radar signature threshold (scaled by scanRange * signatureRange)
        noiseShare  = 0.10,
        maxNoise    = 3.5e5,  -- ~3.5M km max signature offset
        refresh     = 5,
        -- The sensor model runs this often (seconds); a pulse, a new target
        -- or a contact come or gone runs it at once (SensorSystem)
        evaluateEvery = 0.25,
        markers     = 6,   -- signals marked in the view, nearest first (the selected one and bounties always)
        -- Loudness under each threshold reads as this word
        strength    = { { 0.25, "Faint" }, { 0.5, "Moderate" }, { 0.8, "Strong" }, { 9, "Loud" } },
        -- The scan (G): on the selected signal, or the locked target. Its
        -- reach is `reach` x the thing's identify range; its strength there
        -- is reach / distance (at most `maxStrength`, nothing below
        -- `minStrength`). It first locates the signal (the uncertainty
        -- shrinks by e^-(locateRate x strength) a second, down to
        -- `locatedShare` of the distance, at least `locatedFloor`), then
        -- identifies it (`identifyTime` seconds at strength 1, by kind).
        -- Scanned again within `analyseReach` x the identify range, it is
        -- analysed (`analyseTime`): extra readings. A hostile ship scanned
        -- for `noticeAfter` seconds notices (Config.game.sensors.pulse.quiet).
        scan = {
            passiveShare = 0.25,
            reach        = 4.0,  -- [ratio]
            minStrength  = 0.15,
            maxStrength  = 3.0,
            locateRate   = 0.6,
            locatedShare = 0.02,
            locatedFloor = 500,
            identifyTime = { ship = 3, anomaly = 6, salvage = 5, zone = 5, station = 4 },
            analyseReach = 1.5,  -- [ratio]
            analyseTime  = { ship = 4, anomaly = 8, salvage = 6, zone = 6, station = 6 },
            noticeAfter  = 1.5,
        },
        -- The pulse (Z): every signal heard is narrowed to `single` of its
        -- uncertainty; one pulsed again from somewhere else within
        -- `fixWindow` seconds is triangulated, down to `best` of it once the
        -- two bearings are `goodAngle` degrees apart. Every `cooldown`
        -- seconds at most. Hostile ships within `heardRange` hear it and go
        -- quiet (`quiet.loudness` less for `quiet.time` seconds); within
        -- `attackRange` x their own detect range they come for the player.
        pulse = {
            cooldown    = 8,
            single      = 0.6,
            best        = 0.12,
            goodAngle   = 20,
            fixWindow   = 240,
            heardRange  = Units.km(6e6),
            attackRange = 2,  -- [ratio]
            quiet       = { loudness = 0.3, time = 60 },
        },
        -- Approach (the overview's, on a signal) flies to the estimate, aimed
        -- afresh every `reaim` seconds, and stops `arrival` x the
        -- uncertainty short of it.
        approach = { reaim = 1.5, arrival = 0.3 },
        -- Bounty targets beyond sensor range are not tracked live: the
        -- contract has a last sighting, reported when the target passes
        -- within `stationRange` of a lawful station or `patrolRange` of a
        -- security ship, or is loud (`loudAbove`, firing), checked every
        -- `interval` seconds. The search area round it is `base` plus
        -- `drift` a second of its age, at most `max`. A new contract's
        -- first sighting is `initialAge` seconds old.
        leads = {
            interval     = 20,
            stationRange = Units.km(3e5),
            patrolRange  = Units.km(2e5),
            loudAbove    = 0.75,
            base         = 5.0e4,
            drift        = 60,
            max          = 6.0e5,
            initialAge   = 120,
        },
        -- Ion trails: pirates hauling plunder home and pirate merchants leave
        -- a trail, a crumb every `drop` seconds that lasts `life` seconds,
        -- seen within `detectRange` (x scanRange). The first one the player
        -- comes within `noticeRange` of is announced (again after `renotify`).
        trails = {
            drop        = 8,
            life        = 900,
            detectRange = Units.km(3e6),
            noticeRange = Units.km(6e5),
            renotify    = 180,
        },
    },

    -- Unstable anomalies (Modules/Exploration/Managers/UnstableAnomalies.lua).
    -- Each one's signal swells and fades: loud for about `loudShare` of a
    -- cycle `period` seconds long (plus up to `periodSpread`), at
    -- `quietLoudness` the rest of the time. It is heard further, scanned
    -- faster and pulsed better while loud. Going through one with less
    -- than `riskBelow` seconds left risks a rough transit, at most
    -- `maxRisk` of the time, that takes `damage` of the hull. After a
    -- wormhole pair collapses, it waits `respawnCooldown` seconds before
    -- being pruned and replaced by a new galaxy-wide pair.
    anomalies = {
        period          = 70,
        periodSpread    = 50,
        loudShare       = 0.4,
        quietLoudness   = 0.12,
        riskBelow       = 900,
        maxRisk         = 0.6,
        damage          = 0.3,
        respawnCooldown = 300,
    },

    -- Testing aids. revealShips: every NPC ship is identified whatever the
    -- sensors say, hostiles are drawn big and red on the maps, listed first
    -- in the overview, and marked at the screen's edge; and a census of the
    -- NPCs is logged every `censusInterval` seconds (how many there are, how
    -- many the maps list, the nearest hostile). Off for normal play.
    debug = {
        revealShips    = false,
        -- Log every NPC removal and why, and the call stack of anything
        -- else that destroys an NPC ship's entity
        traceNpcLoss   = false,
        -- The always-on timings of the scripts' scopes (Shared/Tools/
        -- LuaTimers.lua; shown in the render info overlay, Ctrl+Shift+F3):
        -- `log` writes the slowest `top` to the log every `logEvery` seconds
        -- (nil: only in a headless run)
        luaTimers      = { log = nil, logEvery = 10, top = 15 },
    },

    -- The stations' bounty board (Modules/Economy/Managers/BountyBoard.lua):
    -- named pirates in the system, at this many times their usual bounty
    -- Bounty contracts (Modules/Economy/Managers/BountyBoard.lua). A
    -- contract's target is a named pirate built for it, of a difficulty
    -- (`tiers`, Petty to Kingpin): tougher, bigger and better escorted up the
    -- list. Killing it gives a voucher, cashed on docking at any station that
    -- is not a pirate's (lost if the ship is), worth the tier's bundle:
    -- credits, standing with security, commendations (spent on the bounty
    -- board's requisitions). Its wreck drops prizes: Mk II fittings, with
    -- `prize` chance (over 1: one sure, the rest a chance of another), a gun
    -- `weaponShare` of the time.
    --
    -- A badly hurt target may run for a gate (`flee`: below this share of
    -- its hull); one that gets away, or kills the player, comes back a tier
    -- up as a nemesis (posted again, or hunting the player). Once the
    -- player's renown (Config.game.renown) reaches rank
    -- `Config.game.fame.huntedFrom`, pirates come for them in systems of
    -- hostility `revenge.minHostility` or more, every `revenge.interval`
    -- seconds or so, led by a nemesis if there is one.
    -- Bounties & station contracts (res/data/missions.toml)
    bounties  = missionsData.bounties,
    contracts = missionsData.contracts,

    -- Faction gear (Modules/NPC/FactionRanks.lua). Every realm and clan has
    -- a gear line of its own (`lines`, by kind; res/data/modules.toml
    -- `line`), four fittings awarded at ranks 1 to 4. Rank comes from merit
    -- with that faction: `merit.contract` for each of its contracts done (by
    -- kind), `merit.bounty` a tier for each bounty voucher cashed at its
    -- stations. Merit `ranks` reaches each rank. A rank's fitting is handed
    -- over at the faction's next dock, into the hangar there; from then on
    -- its docks sell it, at `priceFactor` of its price, to a player whose
    -- standing is not hostile.
    factionGear = {
        lines = {
            security = { "bulwark", "lance", "vanguard" },
            pirate   = { "reaver", "shade", "corsair" },
        },
        ranks = { 12, 36, 75, 130 },
        titles = {
            security = { "Recognized", "Trusted", "Honored", "Sworn" },
            pirate   = { "Known", "Blooded", "Made", "Bloodsworn" },
        },
        merit = {
            contract = { courier = 5, procure = 5, mining = 5, salvage = 6, survey = 6, escort = 8,
                         smuggle = 7, raid = 8, hit = 10 },
            bounty = 3,
        },
        priceFactor = 1.0,
        -- A ship of a faction with a gear line, shot down by the player, may
        -- leave one of the line's fittings in its wreck. How tough it was
        -- (hull + shields as spawned) picks the tier: the first whose
        -- `upTo` it is under. `chance` is the drop's, `rank` the best rank
        -- it can be; `topShare` of drops are that rank, the rest one lower.
        drops = {
            tiers = {
                { upTo = 450,  chance = 0.03, rank = 1 },
                { upTo = 1300, chance = 0.06, rank = 2 },
                { upTo = 3200, chance = 0.12, rank = 3 },
                { upTo = math.huge, chance = 0.25, rank = 4 },
            },
            topShare = 0.6,
        },
    },

    -- The player's own faction's gear line, "sovereign" (res/data/modules.toml;
    -- Modules/NPC/SovereignResearch.lua). `hub`: what making one of the
    -- player's stations the research hub costs (credits, and item names and
    -- units from that station's storage). `ranks`: each rank's research, in
    -- order: its cost the same way, the systems the faction must hold, and
    -- the minutes it takes. `buildFactor`: building a researched fitting at
    -- the hub costs its price times this.
    sovereignGear = {
        hub = { credits = 75000, items = { { "Steel", 120 }, { "Salvaged Electronics", 60 }, { "Optics Matrix", 10 } } },
        ranks = {
            { credits = 60000, minutes = 8, systems = 1,
              items = { { "Polymer Composite", 60 }, { "Capacitor Cell", 15 } } },
            { credits = 140000, minutes = 15, systems = 2,
              items = { { "Superconductor Coil", 20 }, { "Guidance Chip", 15 }, { "Sublight Thruster Assembly", 6 } } },
            { credits = 280000, minutes = 25, systems = 3,
              items = { { "Plasma Injector", 25 }, { "Optics Matrix", 20 }, { "Exotic Stabilizer", 6 } } },
            { credits = 480000, minutes = 40, systems = 5,
              items = { { "Carbon-Titanium Alloy", 30 }, { "Quantum Core Lattice", 6 }, { "Overcharged Core Fragment", 4 }, { "Xeno Relics", 4 } } },
        },
        buildFactor = 0.8,
        -- Projects researched at the hub, one at a time like the ranks
        -- (Modules/NPC/SovereignResearch.lua). A project with a `group` is
        -- one of three to specialise in: researching it shuts the others.
        -- `path` limits a project to the lawful or the pirate faction;
        -- `requires` names one that must be done first. Effects: `scale`
        -- multiplies, `add` adds, per key (what each key reaches is listed
        -- with SovereignResearch:scale / :bonus); ship keys reach the
        -- player's ship's fit (ShipFittingSystem).
        projects = {
            -- Doctrine: how the faction holds its systems
            { id = "doctrine_bastion", category = "Doctrine", group = "doctrine", name = "Bastion Doctrine",
              text = "Your holds dig in: fortifying costs 40% less and gains half again, garrisons reinforce "
                  .. "half again as fast, and raids on your systems bite 30% less.",
              credits = 120000, minutes = 12, systems = 1,
              items = { { "Steel", 200 }, { "Polymer Composite", 60 } },
              scale = { fortifyCost = 0.6, fortifyGain = 1.5, garrison = 1.5, borderLoss = 0.7 } },
            { id = "doctrine_mercantile", category = "Doctrine", group = "doctrine", name = "Mercantile Doctrine",
              text = "Your systems pay: tariffs and tribute up 25%, and claiming a system costs 25% less.",
              credits = 120000, minutes = 12, systems = 1,
              items = { { "Salvaged Electronics", 80 }, { "Guidance Chip", 10 } },
              scale = { tariff = 1.25, claimCost = 0.75 } },
            { id = "doctrine_vanguard", category = "Doctrine", group = "doctrine", name = "Vanguard Doctrine",
              text = "Your fleets: 20% stronger and 20% cheaper to keep, and the ships defending a system "
                  .. "you besiege come out 20% weaker.",
              credits = 120000, minutes = 12, systems = 1,
              items = { { "Capacitor Cell", 30 }, { "Sublight Thruster Assembly", 4 } },
              scale = { fleetPower = 1.2, fleetUpkeep = 0.8, siegeDefenders = 0.8 } },
            -- Stations: every one of the player's own
            { id = "station_refinery", category = "Stations", name = "Refinery Upgrade",
              text = "Reprocessing at your stations yields 4% more.",
              credits = 70000, minutes = 8, systems = 1,
              items = { { "Steel", 150 }, { "Capacitor Cell", 10 } },
              add = { reprocessYield = 0.04 } },
            { id = "station_industry", category = "Stations", name = "Assembly Lines",
              text = "Your production lines at your own stations run 30% faster.",
              credits = 90000, minutes = 10, systems = 1,
              items = { { "Polymer Composite", 80 }, { "Guidance Chip", 12 } },
              scale = { industrySpeed = 1.3 } },
            { id = "station_storage", category = "Stations", name = "Storage Expansion",
              text = "Storage at each of your stations holds twice as much.",
              credits = 80000, minutes = 8, systems = 1,
              items = { { "Steel", 250 }, { "Carbon-Titanium Alloy", 10 } },
              scale = { storage = 2 } },
            -- Hulls: a refit of every ship the player flies
            { id = "hull_freighter", category = "Hull refit", group = "hull", name = "Freighter Refit",
              text = "Every ship you fly: 35% more hold, and mining 15% faster.",
              credits = 150000, minutes = 15, systems = 2,
              items = { { "Carbon-Titanium Alloy", 20 }, { "Sublight Thruster Assembly", 4 }, { "Xeno Relics", 2 } },
              scale = { holdCapacity = 1.35 }, ship = { scale = { miningRate = 1.15 } } },
            { id = "hull_pathfinder", category = "Hull refit", group = "hull", name = "Pathfinder Refit",
              text = "Every ship you fly: scanners 25% further, signatures 20% further, warp spools 25% "
                  .. "faster, and a jump drive reaches 20% further.",
              credits = 150000, minutes = 15, systems = 2,
              items = { { "Optics Matrix", 20 }, { "Guidance Chip", 15 }, { "Xeno Relics", 2 } },
              ship = { scale = { scanRange = 1.25, signatureRange = 1.2, warpSpool = 1.25, jumpRange = 1.2 } } },
            { id = "hull_gunship", category = "Hull refit", group = "hull", name = "Gunship Refit",
              text = "Every ship you fly: guns 12% harder, shields 15% deeper, hull 10% stronger.",
              credits = 150000, minutes = 15, systems = 2,
              items = { { "Plasma Injector", 15 }, { "Capacitor Cell", 25 }, { "Xeno Relics", 2 } },
              ship = { scale = { weaponDamage = 1.12, maxShield = 1.15, maxHealth = 1.1 } } },
            -- Intelligence
            { id = "scanner_arrays", category = "Intelligence", name = "Scanner Arrays",
              text = "Post scanner arrays in the systems you hold (the Factions tab, in the system): raids "
                  .. "there bite half as hard, and you hear of every one at once.",
              credits = 100000, minutes = 10, systems = 2,
              items = { { "Optics Matrix", 15 }, { "Salvaged Electronics", 60 } } },
            -- Diplomacy
            { id = "envoys", category = "Diplomacy", name = "Envoy Corps",
              text = "Reparations cost 40% less, and grudges against you cool twice as fast and sooner.",
              credits = 90000, minutes = 10, systems = 1,
              items = { { "Guidance Chip", 10 }, { "Optics Matrix", 5 } },
              scale = { reparations = 0.6, drift = 2, calm = 0.5 } },
            -- Logistics
            { id = "logistics", category = "Logistics", name = "Logistics Office", requires = "station_industry",
              text = "Hire Foremen at your stations (the Logistics tab): they run free lines on their own, "
                  .. "keeping refined goods and parts in stock at what you have been using.",
              credits = 120000, minutes = 12, systems = 1,
              items = { { "Guidance Chip", 20 }, { "Polymer Composite", 60 } } },
            { id = "trade_network", category = "Logistics", name = "Trade Network", requires = "logistics",
              text = "Quartermasters sell surplus to stations up to the couriers' reach away when they pay "
                  .. "better, after the courier's fee: paid when it lands.",
              credits = 180000, minutes = 15, systems = 2,
              items = { { "Guidance Chip", 30 }, { "Superconductor Coil", 10 }, { "Xeno Relics", 2 } } },
            { id = "pooled_storage", category = "Logistics", name = "Pooled Storage", requires = "station_storage",
              text = "Every station of yours shares one store, half again the size of their storage put "
                  .. "together: what is in one is in all.",
              credits = 400000, minutes = 30, systems = 4,
              items = { { "Quantum Core Lattice", 4 }, { "Superconductor Coil", 30 }, { "Carbon-Titanium Alloy", 40 } } },
            -- The Black Flag's (seized dens serve as hubs too)
            { id = "pirate_tribute", category = "Black Flag", path = "pirate", name = "Tribute Collectors",
              text = "Tribute from your systems up 25%, and your raiders' hauls 30% richer.",
              credits = 100000, minutes = 10, systems = 2,
              items = { { "Salvaged Electronics", 60 }, { "Capacitor Cell", 15 } },
              scale = { tariff = 1.25, plunder = 1.3 } },
            { id = "pirate_fences", category = "Black Flag", path = "pirate", name = "Fence Network",
              text = "Your fences pay 8% more of what stolen goods are worth, and 10% more for contraband.",
              credits = 90000, minutes = 10, systems = 1,
              items = { { "Guidance Chip", 8 }, { "Salvaged Electronics", 40 } },
              add = { fenceRate = 0.08, contrabandSell = 0.1 } },
        },
        -- Reverse-engineering a captured realm's or clan's fitting into its
        -- Mk II pattern (res/data/modules.toml `pattern`): the fitting is
        -- used up, plus these per rank of it
        patterns = { creditsPerRank = 25000, minutesPerRank = 4 },
        -- A scanner array posted in a held system, and what it does there
        arrays = { credits = 40000, items = { { "Optics Matrix", 6 }, { "Salvaged Electronics", 25 } },
                   borderLoss = 0.5 },
        -- Pooled storage: the shared store is this times the storage of the
        -- stations in it put together
        poolFactor = 1.5,
    },

    -- Logistics staff at the player's own stations
    -- (Modules/Economy/Managers/Logistics.lua, doc/logistics-automation.md)
    logistics = {
        -- A Foreman runs this many of a station's free lines, for a signing
        -- fee and a wage per game hour
        foreman = { lines = 2, hire = 12000, wagePerHour = 900 },
        -- Seconds of game time between plans
        planEvery = 60,
        -- What is kept in stock: use per hour (averaged over `window` game
        -- hours) times `hours`, at least `floor`, for anything used recently
        -- (above `minRate` units an hour)
        buffer = { hours = 3, window = 3, floor = 10, minRate = 0.5 },
        -- The most runs one Foreman's job is given at a time
        maxRuns = 20,
        -- How far a shortfall is followed back through its inputs
        depth = 4,
        -- Minimum projected net output-to-input ratio required for Foremen
        -- auto-leasing and Quartermaster auto-procurement (manual approvals
        -- override this guard)
        minProfitRatio = 1.0,
        -- The Quartermaster: one to a network (a station, or every station
        -- sharing Pooled Storage). Buys from the NPC stations of its own
        -- system what nobody of the player's can make, once it has been short
        -- for `grace` seconds; a buy dearer than the threshold (the player
        -- sets it, from `threshold`) waits for approval
        -- (`crewGrace`: times as long when a Crew chief has crews after it)
        quartermaster = { hire = 30000, wagePerHour = 1500, grace = 300, threshold = 25000,
                          thresholdStep = 5000, maxThreshold = 500000, denyFor = 1800, crewGrace = 4 },
        -- What the Quartermaster buys further off comes by courier: from up to
        -- `maxJumps` jumps away, a fee of `perJump` of the price for each
        -- jump, and `secondsPerJump` of game time on the way
        courier = { maxJumps = 2, perJump = 0.06, secondsPerJump = 180 },
        -- Regional input brokerage for scarce crafting inputs when local asks
        -- are empty: charges a transit spread over base price and respects
        -- courier travel delays so local mining and refining retain an edge.
        brokerage = {
            transitSpread           = 0.06,
            transitSeconds          = 150,
            perSystemCreditsPerHour = 120000,
            globalCreditsPerHour    = 600000,
            galaxyDepthScale        = 0.35,
        },
        -- Surplus, sold to the stations of the system when the player says
        -- so: what is over `keepFactor` times an item's target (or over
        -- `keepMin` of what has none), down to `minPriceShare` of its base price
        surplus = { keepFactor = 2, keepMin = 50, minPriceShare = 0.8 },
        -- A Crew chief sends the station's miners and harvesters after the
        -- raw material the network is shortest of, in their own system
        crewChief = { hire = 15000, wagePerHour = 800 },
        -- A Security chief sends the station's warships with its crews:
        -- each escort beats off `escortCover` of the ambushes on its crew,
        -- and is lost itself in `escortLoss` of those it fights
        security = { hire = 20000, wagePerHour = 1000, escortCover = 0.75, escortLoss = 0.1 },
        -- Staff rank up with the game hours they work at a station (lost
        -- when they go). A rank above Green, each: Foremen's lines
        -- `foremanSpeed` faster, the Quartermaster's courier fee
        -- `courierDiscount` less, crews a Crew chief sent `crewYield` more a
        -- cycle off-screen, escorts `escortCover` likelier to beat off pirates
        skill = {
            ranks = { 0, 2, 6, 15, 40 },
            names = { "Green", "Trained", "Seasoned", "Veteran", "Master" },
            foremanSpeed = 0.05, courierDiscount = 0.1, crewYield = 0.06, escortCover = 0.04,
        },
        -- A station's role: its lines of that class run `bonus` faster. The
        -- first is free; changing it costs `change`
        roles = { bonus = 0.25, change = 25000 },
    },

    -- The action bar (Modules/Constructs/Managers/ActionBar.lua): how many
    -- slots, on the number keys from 1
    actionBar = {
        slots = 8,
    },

    -- What wrecks leave (Modules/Economy/Systems/LootSystem.lua; what is in
    -- them: res/data/loot.toml). The player's ship draws canisters in from
    -- `tractorRange` and loads them at `collectRange` (game units).
    -- What the haulers carry (Modules/Economy/Managers/Manifests.lua). A
    -- trader comes in with `value` credits' worth of `kinds` goods of
    -- `groups`; a pirate merchant with the parts the pirates' rebuilds call
    -- for (attrition.losses, in proportion), which it unloads at the hideout.
    -- A miner's cargo is its ore. When a ship is destroyed, `survival` of each
    -- stack it carried comes through as loot and the rest burns. A pirate
    -- that kills a lawful hauler in a system with a hideout takes that share
    -- aboard and flies it home to the hideout (Jobs/Pillage) instead.
    manifests = {
        survival = { 0.2, 0.3 },
        roles = {
            blockadeRunner = { value = { 9000, 18000 }, kinds = { 2, 3 },
                               groups = { "Module", "Weapon", "Refined Materials", "Consumable" } },
            pirateMerchant = { value = { 4800, 5600 }, pirateParts = true },
        },
    },

    loot = {
        lifetime            = 300,   -- seconds a canister floats before it is gone
        tractorRange        = Units.km(15),
        collectRange        = Units.km(1.2),
        pullSpeed           = 0.6,   -- units/s at the edge of the range (3x close in)
        fullWarningInterval = 5,     -- seconds between "hold full" warnings at one canister
        scale               = 0.006,
        color               = { 1.0, 0.75, 0.25 },
        lightRadius         = Units.km(0.8),
        lightIntensity      = 2.0,
    },

    -- The ships that work for the player (Modules/Economy/Managers/
    -- PlayerForces.lua): combat drones, built (res/data/recipes.toml: the
    -- Assault Drone recipe) and launched from an outpost's hangar, and
    -- mercenaries hired at an outpost. Each guards its home outpost or
    -- patrols all of the player's outposts in the system (the Forces tab).
    -- They fly as npc.roles.drone and npc.roles.hiredMercenary.
    forces = {
        maxPerBase        = 6,     -- ships/crew one station or outpost can be home to
        maxPerOutpost     = 6,     -- legacy alias for maxPerBase
        guardRadius       = Units.km(55),   -- how far around its base a guard flies
        wageInterval      = 60,    -- seconds of game time between paydays
        -- Off-screen, each work cycle of a miner, harvester or trader may be
        -- ambushed by pirates, by its work system's danger: the crew and its
        -- cargo are lost unless an escort beats them off (Security chief)
        ambush = { [0] = 0, [1] = 0.001, [2] = 0.0025, [3] = 0.005, [4] = 0.009 },
        drone = { item = "Assault Drone", role = "drone", label = "Assault Drone" },
        mercenary = {
            role = "hiredMercenary",
            label = "Mercenary Escort",
            hireCost = 8000,       -- credits, once
            wagePerHour = 1500,    -- credits per hour of game time
            description = "Armed gunship — guards base, patrols outposts, or escorts you.",
        },
        miner = {
            role = "hiredMiner",
            label = "Autonomous Miner",
            hireCost = 6000,
            wagePerHour = 900,
            cycleSeconds = 180,
            unitsPerCycle = 18,
            description = "Mines asteroid belts — deposits ore to storage or auto-sells.",
        },
        trader = {
            role = "hiredTrader",
            label = "Autonomous Trader",
            hireCost = 9000,
            wagePerHour = 1100,
            cycleSeconds = 200,
            profitPerCycle = 2400,
            supplyBudget = 4500,
            description = "Trades local markets for profit or supplies your factory jobs.",
        },
        worker = {
            role = "hiredWorker",
            label = "Station Crew",
            hireCost = 3500,
            wagePerHour = 500,
            description = "Staffs home station — adds +1 Workforce for rented industry lines.",
        },
        harvester = {
            role = "hiredHarvester",
            label = "Salvager & Harvester",
            hireCost = 7500,
            wagePerHour = 1050,
            cycleSeconds = 210,
            unitsPerCycle = 6,
            -- With no gas at home (or not what it was sent after) it works
            -- a system up to `maxJumps` away, `travelPerJump` seconds each
            -- way a jump added to every cycle
            maxJumps = 2,
            travelPerJump = 90,
            description = "Strips wrecks & gas/solar zones — deposits or auto-sells loot.",
        },
        -- A crew put into a Bakunawa: the hire takes a Bakunawa Hull and a
        -- Lunar Lance out of the home station's storage (given back on
        -- dismissal). It anchors off a moon of its home system and its
        -- deliveries are shuttled home every cycle, seen or not.
        lunar = {
            role = "hiredLunar",
            label = "Lunar Extraction Crew",
            hireCost = 12000,
            wagePerHour = 1800,
            cycleSeconds = 300,
            unitsPerCycle = 14,
            hull = "Bakunawa Hull",
            tool = "Lunar Lance",
            description = "Takes a Bakunawa Hull + Lunar Lance from storage; anchors off a home moon for its minerals.",
        },
    },

    -- The star burns what flies too close (Exploration/Managers/StarHazard):
    -- within `outer` of its radius (from its centre) the radiation drains
    -- the shields, then the hull, harder the closer (the square of the way
    -- in, full at `inner`). At full heat the shields go at `shieldDrain` of
    -- their maximum a second and the hull at `hullBurn` of its own: a few
    -- seconds of shield and ten of hull. It can destroy the ship.
    starHazard = {
        outer       = 12.0,
        inner       = 2.0,
        shieldDrain = 0.35,
        hullBurn    = 0.10,
    },

    -- Dense asteroid fields gathered out of each star system's belt: a belt
    -- spreads its rocks around a whole orbit, far too thin to mine, so
    -- these clusters are where the rocks are. Each is listed in the
    -- overview (Asteroids) to fly to; the overview's asteroid radar
    -- (overview.asteroidRange) reaches 450 km.
    -- (CelestialObjects/Systems/AsteroidBeltRenderer.generateBeltAsteroids,
    -- Exploration/Managers/AsteroidFields.lua)
    ---@type AsteroidFieldSpec
    asteroidFields = {
        count         = 5,    -- fields per belt, spread around it
        rocksPerField = 140,
        maxShare      = 0.6,  -- of the belt's rocks, at most
        radiusMin     = Units.km(350),
        radiusMax     = Units.km(700),
        flatten       = 0.4,  -- vertical spread, as a fraction of the radius
    },

    -- The overview (R): what is in the system, nearest first
    -- (Modules/Navigation/Systems/SystemOverview.lua,
    -- UI/HmGui/Views/Gameplay/OverviewPanel.lua).
    overview = {
        refreshInterval  = 0.25, -- seconds between rebuilds of the list
        -- Base asteroid radar range (game units, 10 km each) and cap, scaled
        -- by the ship's `scanRange` stat and boosted further by a Lodestar Scanner.
        asteroidRange    = Units.km(450),
        maxAsteroids     = 60,
        surveyRangeBonus = 2.2,  -- [ratio]
        surveyMaxBonus   = 2.0,
        maxRows          = 18,   -- rows in view at once; the wheel scrolls the rest
    },

    -- The player's armed ship in the travel scenarios (those with stations):
    -- a small gunship whose turrets engage hostile ships by themselves.
    playerGunship = {
        enabled = true,
        scale = 0.02,
        maxHealth = 1500, maxShield = 300, shieldRegen = 15,
        -- Turning torque multiplier: "auto" keeps the fighter's turning feel
        -- (scaled by (radius / fighter radius)², see ShipFlightSystem); a
        -- number sets it directly, if the gunship turns too fast or slow.
        turnScale = "auto",
    },

    autoPilot = {
        -- The nearest the autopilot stops to a target, in game units (10 km
        -- each), whatever its size, unless the caller asks for closer (a
        -- dock, a gate, a deploy). Otherwise it stops at 1.5 target radii.
        minStandOff       = Units.km(5),
        travelDriveDelay  = 5.0,    -- seconds before auto-engaging travel drive
        enableTravelDrive = true,   -- auto-engage travel drive during autopilot
    },

    -- Salvage Sites and Resource Zones (Gas Fields, Pulsar / Radiation Anomalies)
    -- are configured in res/data/salvage.toml and res/data/zones.toml
    -- (loaded by script/Shared/Data/ExplorationData.lua).

    chaseCamera = {
        minRadius      = 0.5,    -- [radii] Min zoom (multiplier on ship radius)
        maxRadius      = 8.0,    -- [radii] Max zoom
        defaultRadius  = 1.0,    -- [radii] Default zoom
        zoomSpeed      = 0.15,   -- Zoom per scroll tick
    },

    -- Orbit camera (chase view of the player ship)
    orbitCamera = {
        distance     = Units.m(150),    -- Default follow distance
        minDistance  = Units.m(50),
        maxDistance  = Units.km(50),
        smoothing    = 0.1,
        zoomSpeed    = 0.01,
        zoomRatio    = 0.15,     -- Each zoom step changes the distance by this fraction (overrides zoomSpeed)
    },

    -- Free camera (unattached fly-around view)
    freeCamera = {
        moveSpeed      = 1.0,
        fastMultiplier = 100.0,
        mouseSensitivity = 0.003,
    },

    -- Offscreen fleet command (Modules/NPC/PlayerArmy.lua): tick intervals,
    -- threat-gated patrol bounty offsets, raid cooldowns, attrition, and
    -- invasion garrison defence weights.
    playerArmy = {
        garrisonInterval        = 42.0,   -- seconds between garrison ticks
        patrolInterval          = 42.0,   -- seconds between patrol ticks
        raidInterval            = 34.0,   -- seconds between raid ticks
        invadeInterval          = 28.0,   -- seconds between invasion ticks

        garrisonFortifyBase     = 0.03,
        garrisonFortifyMaxBonus = 0.06,
        garrisonFortifyDivisor  = 3000.0,

        patrolMinHostility      = 2,      -- minimum system hostility when no rival borders the system
        patrolBaseRate          = 10.0,   -- sqrt(power) * baseRate * hostilityScale
        patrolHostilityStep     = 0.25,   -- hostilityScale = 1 + (hostility - 1) * step
        patrolUpkeepCap         = 0.75,   -- [ratio] max share of per-tick fleet upkeep offset by patrol bounties
        patrolHourlyCap         = 24000,  -- max credits/hour across all patrolling fleets (< active hunting band)
        patrolAttritionPerHost  = 0.015,  -- hull attrition share per hostility level on active patrol ticks

        raidBaseRate            = 48.0,   -- sqrt(power) * raidBaseRate * min(1.5, ratio)
        raidCooldown            = 300.0,  -- seconds per system before another raid yields full loot
        raidDrainBase           = 0.06,
        raidDrainPerRatio       = 0.08,
        raidDrainMax            = 0.22,
        raidAttritionFactor     = 0.08,
        raidAttritionMax        = 0.28,

        invadeBasePower         = 220.0,
        invadeControlWeight     = 520.0,
        invadeHostilityWeight   = 90.0,
        invadeCoreBonus         = 140.0,  -- extra garrison power for realm core systems (<= 1 jump from capital)
        invadeMinRatio          = 0.72,
        invadeDrainBase         = 0.10,
        invadeDrainPerRatio     = 0.05,
        invadeDrainMax          = 0.18,   -- caps drain at 0.18/tick (>= 5 ticks / 140s to break full control)
        invadeCaptureThreshold  = 0.18,
        invadeAttritionFactor   = 0.14,
        invadeAttritionMax      = 0.35,
        invadeRepulsedAttrition = 0.26,
        invadeRetreatHealthPct  = 28,
    },

    -- Texture quality (cube map resolution for planet/moon surfaces). The game sets
    -- these from the Texture Quality setting (`UserSettings.applyTextureQuality`).
    planetTexRes       = 1024,
    moonTexRes         = 512,
    -- The view samples of a planet's air, and whether its clouds and bands
    -- drift and cast shadows (or only turn with it)
    planetAirSteps     = 16,
    planetMotion       = true,

    dispoMin               = -1.0,
    dispoNeutral           = 0.0,
    dispoMax               = 1.0,
    dispoHostileThreshold  = -0.3333333,
    dispoFriendlyThreshold = 0.3333333,
    dispoName              = { "hostile",
        "neutral",
        "friendly" },
}
