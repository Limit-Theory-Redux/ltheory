--! this can be split up better
require("Shared.Definitions.FlightProfileDefs")
require("Shared.Definitions.ZoneTagDefs")
require("Shared.Definitions.MarketTagDefs")
require("Shared.Definitions.CostProfileDefs")
require("Shared.Definitions.ApproachSpecDefs")

local function metres(m)
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(m, "starSystem")
end

Config.game = {
    boostCost              = 20,

    autoTarget             = false,

    droneType              = 1, -- 1 = mining drone, 2 = combat drone
    droneDamage            = 10,
    droneTarget            = nil,
    droneSize              = 75,
    droneSpeed             = 50,
    droneRange             = 5000,

    missileDamage          = 80,
    missileTarget          = nil,
    missileSize            = 100,
    missileSpeed           = 100,
    missileRange           = 10000,

    torpedoDamage          = 250,
    torpedoTarget          = nil,
    torpedoSize            = 64,
    torpedoSpeed           = 30,
    torpedoRange           = 14000,

    weaponGroup            = 1,

    shieldColor            = Color(0.2, 0.5, 1.0, 1.0),

    enemies                = 0,
    friendlies             = 0,
    squadSizeEnemy         = 8,
    squadSizeFriendly      = 8,

    spawnDistance          = 2000,
    friendlySpawnCount     = 10,
    timeScaleShipEditor    = 0.0,

    aiFire                 = function(dt, rng) return rng:getExp() ^ 2 < dt end,

    autonavRanges          = { 200, -- Unknown
        0,                          -- Reserved
        0,                          -- Star Sector
        0,                          -- Star System
        2000,                       -- Zone
        1e7,                        -- Star (TODO: radius + offset)
        10000,                      -- Planet (TODO: radius + offset)
        300,                        -- Asteroid
        500,                        -- Jumpgate
        2000,                       -- Station
        100 },                      -- Ship

    dockRange              = 50,

    -- Ship flight limits are per-ship data: Shared/Definitions/FlightProfileDefs.lua.
    -- The player's input settings:
    playerFlight = {
        invertYaw   = false,
        invertPitch = false,

        -- How steering input becomes a share of the turn rate full steering asks for
        -- (Input/SteeringResponse.lua): the ship's flight profile's `pilotTurnRate`, under the
        -- travel drive `travelDrive.turnShare` of it.
        -- The Throttle setting's default (Settings > Interface): true holds a set speed, false
        -- thrusts while the key is held.
        holdSpeed           = true,
        -- Hold speed (Modules/Constructs/Managers/SetSpeed.lua). A held key moves the set speed by
        -- `setSpeedRate` ship accelerations (top speed times linear drag, per second) away from zero,
        -- `setSpeedBrakeRate` towards it: never slower than the ship, at 1 and 2. The thrust closes
        -- the gap to the set speed over about `setSpeedResponseS` seconds. A stick or trigger within
        -- `setSpeedDeadZone` of rest moves nothing.
        setSpeedRate        = 1.0,
        setSpeedBrakeRate   = 2.0,
        setSpeedResponseS   = 0.2,
        setSpeedDeadZone    = 0.15,
        -- The Steering Sensitivity and Steering Curve settings' defaults (GameState.input):
        -- 0.5 is 1x; 0 is a linear response, 1 a cube.
        steeringSensitivity = 0.5,
        steeringCurve       = 0.5,
        -- Chase camera: the cursor's offset from the screen's centre steers, as a share of the
        -- half-screen. No turn within this share of the half-height of the centre (on both axes,
        -- the same distance on screen).
        chaseDeadZone       = 0.04,
        -- Roll (Q/E, the triggers): full roll input asks for the flight profile's `pilotRollRate`,
        -- times the Roll Sensitivity setting (its default here, 0.5 is 1x). It builds up to that over
        -- the profile's `rollBuildS` and eases off over its `turnEaseS`, so a tap rolls the ship a
        -- little and holding the key builds the roll up smoothly. No roll within `rollDeadZone` of centre.
        rollSensitivity     = 0.5,
        rollDeadZone        = 0.05,
    },

    -- Aiming the weapons by hand (Modules/Player/Managers/PlayerAim.lua). The Aim Assist settings
    -- (GameState.input.aimAssist, aimAssistCone) start at `assist` and `coneDeg`.
    playerAim = {
        assist             = 0.5, -- 0 off .. 1 full: how far the guns' aim is pulled to the lead
        coneDeg            = 4,   -- the assist cone's half-angle round the aim ray
        coneMinDeg         = 1,
        coneMaxDeg         = 12,
        -- The cone per kind of weapon, against the setting's: a beam has no lead to find, a missile seeks.
        coneScale          = { projectile = 1, beam = 0.8, missile = 1.5 },
        fireToleranceDeg   = 2,    -- a gun fires once it points within this of where it is asked to
        -- How long the shots take to go between hitting what is under the cursor and moving with the ship.
        carryBlendS        = 0.2,
        pickConeDeg        = 25,   -- Target nearest the reticle: within this of the aim ray
        pickRangeM         = 30000,
        lockConeDeg        = 4,    -- Lock what you look at: within this of the middle of the view, or of the cursor
        stepHoldS          = 0.5,  -- a controller's lock button held this long steps on through the targets
        missile            = { lockS = 1.2, seekerConeDeg = 10 },
        -- The hand-fired mining laser: it turns this far off the nose; its assist cone, against the setting's;
        -- and the share of its rate from which the reticle shows it on a vein.
        mining             = { gimbalDeg = 20, coneScale = 2.5, onVeinShare = 0.9 },
    },

    -- Battles (Modules/Factions/Systems/BattleSystem.lua) and what the player hears of them
    -- (Modules/Player/Managers/BattleReports.lua).
    battles = {
        tickS       = 2,
        lookPerFrame = 60, -- ships looked at a frame, so that a system full of them causes no hitch
        newPerFrame = 8,   -- of those, at most about this many new to a fight, whose weapons are added up then
        minShips    = 10, -- armed ships in a fight that make it a battle, `minSide` of them on each side
        minSide     = 3,
        engageM     = 50e3, -- m: ships within this of the enemy they are after are in the fight
        joinM       = 40e3, -- m: fights of the same factions this near each other are one
        hitS        = 20,   -- s a hit counts as fighting
        calmS       = 60,   -- s without a fight until a battle is over
        trendS      = 60,   -- s the balance's change is taken over
        -- The share of the shots at a target of each size that hit (as `DormantShipSystem.hitBySize`).
        hitBySize   = { small = 0.6, medium = 1, large = 1 },
        -- And the part of it at a large hull this narrow (a destroyer's), up to all of it at a radius of `fullM`:
        -- heavy bolts scatter wider than its shield from the range large ships fight at.
        hitNarrow   = { share = 0.6, radiusM = 180, fullM = 370 },
        -- The damage a second a pair of a ship's guns deals in a fight far from the camera when every shot hits: what
        -- of a pair its hull lets bear, about the same over the four styles. `heavyAndLine` against ships of any
        -- size, `pointDefense` against all but large ones. A frigate has a pair of each: 120, the rate its far
        -- fights were calibrated with (`Testbeds/Battle`, its twin mode).
        farPairs    = { heavyAndLine = 32, pointDefense = 56 },
        -- What the player is told: a witness reports again after `reportS`; a report is forgotten after
        -- `forgetS`; a guess is off by up to `guess` of the strength either way.
        reportS     = 30,
        forgetS     = 900,
        guess       = 0.25,
        witnessM    = 100e3, -- m: ships and stations this near a battle see it
        seenShare   = 0.5,   -- of the strength the player's sensor has to make out for a picture of its own
    },

    -- The admirals of war fleets (Modules/Factions/Systems/AdmiralSystem.lua, Shared/Strategy/AdmiralPlan.lua).
    admirals = {
        tickS         = 2,    -- between looks at who commands and which ships lack their order
        thinkS        = 10,   -- between an admiral's decisions
        sightM        = 60e3, -- m: what a wing or a station of theirs sees of the enemy
        memoryS       = 180,  -- s an enemy ship out of sight is reckoned with where it was seen
        placeM        = 50e3, -- m: enemies this near a place fight for it
        fightM        = 30e3, -- m: enemies this near the fleet are in its fight
        wingSize      = 8,
        crewLearns    = 0.5,  -- of the experience its captain has from a ship destroyed, the rest of the crew's
        betterBy      = 1.1,  -- times as good for the post one must be to take it from who has it
        -- Odds are a fight's balance (`CombatPower.balance`, 0.5: even).
        acceptOdds    = 0.58, -- that they attack at
        quitOdds      = 0.18, -- under which they withdraw
        homeStand     = 0.4,  -- of the above for one with stations here
        boldShift     = 0.1,  -- what a bold (or careful) character moves both by
        patienceS     = 1200, -- s of holding until they ask for the least
        patienceShift = 0.14, -- by which that is less
        goalShift     = 0.05, -- what one sent to take a system allows more, one sent to hold it less
        resolve       = 0.1,  -- what they allow the place they are at over another
        farM          = 400e3, -- m at which a place is worth half
        regroupS      = 1800, -- s until a fleet that withdrew can come again
        stationShare  = 0.1,  -- of a station's hull counted in a fight: its guns fall silent long before it does
        anchorS       = 600,  -- s that a home fleet lies at its base before its group goes on patrol
        anchorShift   = 0.5,  -- by which a bold one makes that shorter, a careful one longer
        lookS         = 150,  -- s that a patrol stays at each place it calls at
        patrolStops   = 4,    -- stations it calls at, at most, `stopsApartM` from each other
        stopsApartM   = 200e3,
        fleetValue    = 0.6,  -- an enemy fleet's in the open, against a plain station's
        stationValue  = { Shipyard = 1.6 },
        swornValue    = 0.6,  -- of that for a station of a faction sworn to theirs
    },

    -- The home fleets of the system's factions (Modules/Factions/Systems/HomeFleetSystem.lua).
    homeFleets = {
        tickS        = 15,   -- between looks at which ships a group is short of
        orderS       = 1800, -- s an ordered ship may take
        budgetFactor = 1.1,  -- of its price now, set aside for a ship
        berthRadii   = 4,    -- of the base's radius to where its groups lie, and `berthOffM` more
        berthOffM    = 4e3,
        groupGapM    = 6e3,  -- m between two groups at one base
        gapRadii     = 0.5,  -- of each hull's radius left free on either side of it
    },

    -- Captains in a realm's service, the player among them (Modules/Factions/Managers/Commissions.lua).
    commissions = {
        tickS       = 5,    -- between looks at what is owed, who is promoted and who gets orders
        standing    = "Friendly", -- the player's with the realm, to be taken on
        wingAt      = 10,   -- experience of war for the lead of a wing, with `wingTrust` of the realm's trust
        wingTrust   = 0.5,
        wing        = { { kind = "Fighter", count = 3 } },
        squadronAt  = 20,   -- experience of war for a squadron (`BattleGroupDefs.Squadron`) in the wing's place
        admiralAt   = 30,   -- experience of war for the player to lead the fleet, if they are the best for it
        pay         = { Pilot = 500, WingLeader = 1000, Admiral = 2000 }, -- cr for an order carried out
        killShare   = 0.1,  -- of an enemy ship's worth (`HunterWaveDefs.worthOf`), to who destroyed it
        orderS      = 1800, -- s an order may take
        restS       = 120,  -- s between an order done and the next
        reachM      = 20e3, -- m from where an order sends them that they are there
        leaveM      = 60e3, -- m past which they have left it
        guardS      = 240,  -- s they stay where they are sent, unless what they fight is gone before
        signUpS     = 600,  -- s between independent captains who take service for a war, `perRealm` at most
        perRealm    = 2,
        signUpBold  = 0.5,  -- the aggression it takes
    },

    -- The history's leaders and officers in the live game (Modules/Factions/Systems/OfficerSystem.lua).
    officers = {
        tickS      = 2,   -- between looks at who holds which post
        movesInS   = 180, -- s until the next holder of an office is there, or one who lost their home has another
        guardShift = 0.3, -- what a careful governor spends more on guards, a bold one less
    },

    -- The radio calls of ships and stations near the player (Modules/Comms/Systems/RadioSystem.lua).
    radio = {
        perMinute        = 12, -- calls a minute at most, `burst` of them one after the other
        burst            = 3,
        senderS          = 45, -- s until a ship speaks again, unless it has something more urgent to say
        stationPerMinute = 4,  -- calls a minute between a station and the ships that dock there
        -- How far each channel is heard, m; a distress call carries this share of the system's reach.
        rangeM           = { traffic = 50e3, open = 25e3 },
        distressReach    = 0.4,
        fightQuietS      = 10, -- s without traffic calls after a call from a fight or a hit on the player
        hitLookS         = 5,  -- s until another hit on the same ship is looked at
        maxQueue         = 16,
        staleS           = 5,  -- s a call waits for its turn at most
        tickS            = 0.5,
        noRepeat         = 8,  -- calls until the same words are used again
        keep             = 40, -- calls kept
    },

    -- Physics tuning for ship-scale contacts, set by apps with ship flight.
    physics = (function()
        local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

        -- m: the physics engine scales its tolerances by this; about a ship's size
        local lengthUnitReal = 100
        -- s: a ship's soft-CCD distance covers this much travel at its speed cap
        local ccdFrameTime = 1 / 60

        return {
            lengthUnit              = ScaleConfig:toGameUnits(lengthUnitReal, "starSystem"),
            contactNaturalFrequency = 1920, -- Hz

            ---Soft-CCD prediction distance for a body whose speed is capped at `speedCap`.
            ---@param speedCap number gameunits/s
            ---@return number gameunits
            softCcdDistance = function(speedCap) return speedCap * ccdFrameTime end,
        }
    end)(),

    -- Ship hull geometry (from legacy, indexed by Enums.ShipHulls)
    -- Solo=1, Small=2, Compact=3, Medium=4, Large=5, VeryLarge=6, Heavy=7
    shipHulls = {
        -- A hull's radius, by a ship kind's hull class: Solo 15 m (the light ships, a fighter some
        -- 30 m long), Small 25 m, Compact 45 m, Medium 90 m (a frigate), Large 400 m, VeryLarge
        -- 1 km and Heavy, the last, 700 m; a kind whose generator sets its size (`radiusM`) has that one instead
        scale  = { metres(15), metres(25), metres(45), metres(90), metres(400), metres(1000), metres(700) },
    },

    -- The aimed scan of every ship's sensor (`SensorDials`), whoever flies it. It reaches 3 times (the root
    -- of its gain) as far as the sensor model's: who a 15 m ship is from 4.5 km and its cargo from 450 m,
    -- further for a bigger one
    sensors = {
        scanGain    = 9,
        scanConeDeg = 40, -- round the nose
    },

    -- Realms that settle systems while the game runs, and the player's own expeditions (`ExpeditionSystem`)
    expeditions = {
        lookS = 600, everyS = 144000,   -- how often a leader looks, and how long until its next one at least (seconds)
        -- An expedition of difficulty 1 with new gates costs this, `parts` stations' worth in the history
        price = 215000, parts = 4, fundMost = 3,
        incomePerHour = 5500,           -- what a realm saves for it a system it holds stations in
        -- How far beyond its era's reach a realm dares: by the end of the history every way within it is open
        stretch = 1.5,
        underWay = 0.85,                -- with this share of the money the realm is at it as the game begins
        ship = "ExpeditionShip", guardKind = "Fighter", guards = 2, standM = 4000, guardM = 400,
        -- The charge: this times the way's difficulty, within limits (seconds)
        chargeS = 600, chargeLeastS = 300, chargeMostS = 1800, lateS = 900,
        outpostS = 1200, gateS = 2400,  -- what building takes at the far end
        -- What can go wrong: scattered (and the time to gather, or how far off a ship comes out), a damaged drive (the
        -- time its repair takes, or how much longer it charges until it docks), cargo lost
        scattered = 0.3, gatherS = 600, scatterM = 400000,
        damaged = 0.2, repairS = 900, damagedCharge = 1.5,
        lostMost = 0.25,
        homeS = 600,                    -- the slow jump to a working gate's beacon
    },

    -- What a derelict gate takes to work again, at both ends (`GateMendSystem`): about a third of a new pair's worth
    mendGate = {
        reachM = 3000,  -- how near a ship has to be to give it goods
        edgeM  = 120000, -- how near the place at the system's edge, where no gate stands yet
        newX   = 10 / 3, -- a new pair takes this many times the goods
        buildS = 2400,   -- how long a new pair is built once its goods are there; a derelict one as much less
        goods  = { { "RefinedMaterials", "Steel", 160 }, { "RefinedMaterials", "Copper", 120 },
            { "Data", "InfolyticChip", 90 }, { "Equipment", "ShipComputer", 10 },
            { "Miscellaneous", "EnergyCell", 180 } },
    },

    -- The wormholes that open by themselves for a while (`PassingWormholeSystem`), in the system the player is in
    passingWormholes = {
        everyS    = 10800,          -- one opens about this often (seconds)
        leastS    = 900,            -- and never sooner than this after the last one closed
        jumps     = { 4, 14 },      -- how many links away the system it leads to is, always in another cluster
        wildShare = 0.5,            -- how often that is one nobody lives in
        lifeS     = { 2100, 3300 }, -- how long it stands open (seconds)
        warnS     = { 600, 180, 60 }, -- the time left the player is warned at
        findShare = 0.5,            -- how often the realm that holds the system learns from it, and what that is worth
        findWorth = 2,              -- against a stable wormhole
        lookRadii = 12,             -- how near a ship has a good look at it (its radii)
    },

    -- A wormhole a ship opens by itself (`WormholeDriveSystem`), to a system next door.
    wormholeDrive = {
        chargeS    = 180,   -- seconds it charges, for each jump again
        gatherS    = 60,    -- the last of them, in which it shows
        -- Damage past the shield of this share of what its hull and its own plates take (`ShipFit.strengthOf`) empties
        -- a full charge; what a shield takes counts `travelDrive.shieldHitShare` of that. More than of the travel
        -- drive's: it charges 36 times as long
        hitShare   = 0.25,
        -- None opens nearer than this to a station's hull (metres), nor within so many radii of a planet's, a moon's or
        -- a star's surface; at either end
        stationM   = 30000,
        bodyRadii  = 3,
        fleetM     = 30000, -- how near the ships of its wing have to be to go through with it (metres)
        -- They go in groups of so many, so far apart (seconds), for so long at most, then the ship itself
        group      = 3,
        groupGapS  = 0.5,
        fleetS     = 12,
        lingerS    = 3,     -- how long it stands open after the last one
        giveUpS    = 60,    -- how long it waits for its own ship, which may have flown past it
        -- At the far end: how long the gas gathers before others come out, how long it stands open at least, and how
        -- far beside the gate to the same system it opens (metres)
        exitGatherS = 20,
        exitOpenS   = 12,
        exitAsideM  = 60000,
    },

    travelDrive = {
        chargeRequired  = 5.0,     -- seconds the drive charges, in every ship
        -- Hits knock charge out of a drive that charges or runs (`TravelDriveSystem:onHit`): damage past the shield of
        -- this share of what the hull and its own plates take (`ShipFit.strengthOf`), by the ship's size class, empties
        -- a full drive (a kind can have its own, `ShipKindDefs`' `driveStrength`). What a shield takes counts
        -- `shieldHitShare` of that
        hitShare        = { small = 0.12, medium = 0.08, large = 0.05 },
        shieldHitShare  = 1 / 3,
        -- The share of its turn rate a ship steered by hand keeps while the drive runs: a bit harder to
        -- steer, every ship alike (`PlayerController:driveTurnShare`)
        turnShare       = 0.7,
        -- The traces a drive leaves where a ship jumps out or drops out (DriveTraceSystem): gone in
        -- `lifeS`, at most `max` kept (the oldest give way). A trace has a point wherever the ship's way
        -- bent by `bendDeg`, at most `maxPoints` (the oldest go)
        traces          = { lifeS = 150, max = 256, bendDeg = 1.5, maxPoints = 64 },
        -- The multiplier falls toward a lower cap with this rate (1/s): the autopilot's braking onto a
        -- goal, slow enough for the ship to keep turning onto it. With `drag` it sets the braking time
        -- (`TravelDriveMath.brakingTime`), and with that how fast a ship may close on a body
        -- (`TravelDriveMath.bodyCap`)
        rampDownSpeed   = 2.0,
        -- The drag (1/s) a ship's velocity follows its drive with, in place of the drag of its flight
        -- profile: 1 / drag is the drive's response time, the same for every ship however heavy (how
        -- fast it builds up speed is the profile's own, `driveDoubleS`)
        drag            = 1.0,
        -- A drive switched off away from a goal (the player's) drops the ship to its normal top speed
        -- in this many seconds
        snapOutS        = 0.35,
        -- No drive runs or charges closer to a station's hull than a ship flies in this many seconds at its
        -- top speed (`FlightProfileHelper.stationGap`): the last stretch takes about as long in every ship
        stationStretchS = 20,

        -- The drive's multiplier near a body is the height over its surface covered in a braking time
        -- (`TravelDriveMath.bodyCap`: every approach takes about as long, a moon's as a star's), at
        -- least the multiplier here for its zone (at its surface; the drive hands over just above it);
        -- the open-space one is the most anywhere: about 1 AU/s at the Solo's top speed
        maxSpeedByZone = {
            [Enums.GravityWellZone.Moon]      = 2,
            [Enums.GravityWellZone.Planet]    = 2,
            [Enums.GravityWellZone.Star]      = 2,
            [Enums.GravityWellZone.OpenSpace] = 5e8,
        },
    },

    -- The deep simulation of NPC lives, each part switched on its own (all off by default):
    people = {
        -- Crews eat rations (`ProvisionsSystem`) and stations keep a larder of them for visiting crews
        -- (`MarketMakerSystem`). Off: crews need no food and stations buy no rations for them.
        provisions = false,
        -- What happens to people moves their morale and their opinions of others, and they remember it
        -- (`PeopleManager:experience`). Off: morale and opinions stay where they start, nothing is remembered.
        morale = false,
        -- Crews are paid a share of what their post earns, and spend their savings at the system's
        -- settlements (`PeopleManager:reportEarnings`, `CrewSystem`). Off: the owner keeps the earnings.
        wages = false,
        -- How old a person is who enters the world grown up, in the history's years (`PeopleManager:bornFor`).
        grown = { youngest = 22, oldest = 45 },
        -- The chance of each person aboard to die with their ship or station; the others are free for a new
        -- post (`CrewSystem`).
        deathChance = 0.5,
    },

    -- The mining lasers a ship is fitted with (`MiningLaserComponent`), from the one a ship is lent
    -- (`lasers[1]`) up. A module of each is sold at the stations (`PlayerRefit`) for its `price` in
    -- credits, or, at 0, for what a part of its type and size costs (`ShipPrices.modulePrice`). Each:
    -- how far it reaches, how many units of ore a second it takes on a rock's vein, and its
    -- capacitor, which empties in `burnS` of firing and, once empty, refills in `rechargeS` before the
    -- laser fires again. Off a vein it takes `veinFloor` of that rate; it takes the whole rate within
    -- `veinCos` of a vein's direction.
    mining = {
        lasers = {
            { model = "MkI", name = "Mining Laser Mk I", price = 0,
              rangeM = 1500, rate = 1.2, burnS = 10, rechargeS = 6 },
            { model = "MkII", name = "Mining Laser Mk II", price = 15000,
              rangeM = 2000, rate = 2.0, burnS = 14, rechargeS = 5 },
            { model = "MkIII", name = "Mining Laser Mk III", price = 45000,
              rangeM = 2600, rate = 3.2, burnS = 20, rechargeS = 4 },
            -- For slots of size m, then of size l: each time one that cuts fast from close by, and one that
            -- reaches far and hardly has to refill.
            { model = "Quarry", name = "Quarry mining laser", price = 35000,
              rangeM = 1800, rate = 5.0, burnS = 12, rechargeS = 6 },
            { model = "Lance", name = "Lance mining laser", price = 45000,
              rangeM = 3200, rate = 3.6, burnS = 24, rechargeS = 4 },
            { model = "Strip", name = "Strip mining laser", price = 80000,
              rangeM = 2200, rate = 10.0, burnS = 12, rechargeS = 6 },
            { model = "Harpoon", name = "Harpoon mining laser", price = 100000,
              rangeM = 4000, rate = 7.2, burnS = 24, rechargeS = 4 },
        },
        veinFloor = 0.35,
        veinCos = 0.85,
        -- Finding ore (`Prospecting`), the same for the player and captains.
        prospect = {
            -- The pulse: how far it reaches (metres) and how long it takes to sweep out there, how long
            -- its finds stay marked and how many (the nearest), and how long after one a ship can pulse
            -- again.
            rangeM = 8000, sweepS = 1.5, holdS = 90, most = 24, cooldownS = 8,
            -- The share of the rocks whose ore a pulse takes right, and the units from which a rock's
            -- signal shows a second and a third bar.
            sureOre = 0.75, bars = { 60, 250 },
            -- The close scan: from how near a rock's surface (metres), within what angle of the ship's
            -- nose and for how long; and how often it looks for the rock ahead.
            scan = { rangeM = 1200, coneDeg = 12, holdS = 3, lookS = 0.25 },
            -- The most rocks a faction keeps in mind in a system: half of them big ones (three bars), half
            -- small.
            factionRocks = 64,
            -- What living there has taught a faction: this many rocks of each ore, the nearest its stations.
            startRocks = 4,
            -- A captain looks for ore from places over an ore field, and at one of them again only after
            -- this many seconds; it reckons with finding what it looks for there in `searchShare` of them.
            searchAgainS = 1200, searchShare = 0.5,
            -- In the belts and rings it looks at this many large rocks in each of this many stretches for
            -- each ore, the nearest a station.
            bandStretches = 3, bandRocks = 3,
        },
    },

    -- The player in a game with an economy (`PlayerManager`): what they start with, and how close to a
    -- station's hull they can ask to dock.
    player = {
        name = "Captain",
        startCredits = 10000,
        holdCapacity = 120,
        -- Hull radii off a station's surface within which the dock key works.
        dockRangeRadii = 6,
    },

    -- The player's death, and who they go on as (`Succession`).
    succession = {
        -- Seconds of watching before the choice comes, and the most names in it.
        watchS = 6, choices = 3,
        -- Credits anyone starts over with at least; in the guided start the first time as many as a new game has.
        leastCredits = 2500,
        -- The share of the standing with each realm, good or bad, that an own captain or an heir keeps.
        standingKept = 0.5,
        -- The kinds a free captain is offered with.
        freeKinds = { "Hauler", "Miner" },
        -- Seconds the picture takes to go dark on a choice; it comes back as a new game's does.
        darkenS = 0.6,
    },

    -- Saves (`Core/Save`, `States/GameSave`): an autosave every this many minutes of play, into the
    -- oldest of the rotating autosave slots, written in the background. 0 turns autosaves off.
    save = {
        autosaveMinutes = 10,
    },

    autoPilot = {
        enableTravelDrive = true,   -- auto-engage travel drive during autopilot
        -- The planner keeps the ship this many hull radii from a body of each kind
        safeRadiusFactor  = { star = 2, planet = 1.5, moon = 1.5, station = 1.5 },
    },

    chaseCamera = {
        minRadius      = 0.5,    -- Min zoom (multiplier on ship radius)
        maxRadius      = 8.0,    -- Max zoom
        defaultRadius  = 1.0,    -- Default zoom
        zoomSpeed      = 0.15,   -- Zoom per scroll tick
        -- Speed trail: the camera pulls back by up to maxLag times the rest distance, on a log
        -- curve from trailReferenceRatio times the ship's max speed up to the full travel drive
        maxLag              = 1.5,
        trailReferenceRatio = 0.1,
    },

    -- Orbit camera (chase view of the player ship)
    orbitCamera = {
        distance     = 0.015,    -- Default follow distance
        minDistance  = 0.005,
        maxDistance  = 5.0,
        smoothing    = 0.1,
        zoomSpeed    = 0.01,
        zoomRatio    = 0.15,     -- Each zoom step changes the distance by this fraction (overrides zoomSpeed)
    },

    -- Free camera (unattached fly-around view)
    freeCamera = {
        moveSpeed      = 1.0,
        fastMultiplier = 100.0,
        -- Radians a point of mouse motion turns the view (times the Mouse Sensitivity setting).
        mouseSensitivity = 0.0015,
    },

    -- Texture quality (cube map resolution for planet/moon surfaces). The game sets
    -- both from the Texture Quality setting (`UserSettings.applyTextureQuality`).
    planetTexRes       = 1024,
    moonTexRes         = 1024,

    dispoMin               = -1.0,
    dispoNeutral           = 0.0,
    dispoMax               = 1.0,
    dispoHostileThreshold  = -0.3333333,
    dispoFriendlyThreshold = 0.3333333,
    dispoName              = { "hostile",
        "neutral",
        "friendly" },
}
