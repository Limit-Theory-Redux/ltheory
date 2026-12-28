---Flight profile definitions: one per ship class. A profile is a ship as it is built: the modules of its
---loadout sound and its hold empty. What it is fitted and loaded with moves it from there
---(`FittedFlight`), so a class's mass has to be more than its ships' modules weigh.
---Speeds are authored in real m/s and compressed to game units once, here.
---Thrust is derived so that forward thrust settles at the maximum speed against
---linear drag. Registers into FlightProfileRegistry.
---Loaded from Config/General/GameConfig.lua during config load.

local FlightProfile = require("Shared.Types.FlightProfile")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")

---@param mass number kg
---@param linearDrag number 1/s
---@param maxSpeedReal number m/s
---@return number Force in gameunits that holds `maxSpeedReal` against the drag
local function forwardThrust(mass, linearDrag, maxSpeedReal)
    return ScaleConfig:toGameUnits(maxSpeedReal, "starSystem") * mass * linearDrag
end

-- Solo fighter (~50 m hull). A top speed a pilot can fly among rocks and stations with (the travel
-- drive is for distance), reached in about three seconds (1 / drag is the time constant), and one that
-- leaves a fighter some time beside a huge ship: a battleship's length is seven seconds.
local SOLO_MAX_SPEED   = 200 -- m/s
-- m/s: what the travel drive multiplies (`FlightProfile.driveSpeed`).
local SOLO_DRIVE_SPEED = 300
-- Seconds in which the travel drive doubles the speed as it builds up: from the top speed to the most the
-- drive gives in half a minute.
local SOLO_DRIVE_DOUBLE_S = 1
-- Full boost adds this share of the thrust: twice the top speed.
local BOOST_GAIN       = 1
local SOLO_MASS        = 5000
local SOLO_LINEAR_DRAG = 1.0
local SOLO_ANGULAR_DRAG = 20.0
-- Torque is tuned by feel. The equilibrium turn rate is torque / (inertia * angularDrag),
-- with inertia tiny at small globalScale: angularDrag dominates the feel, torque sets
-- responsiveness.
local SOLO_TORQUE      = 50
-- Strafing and vertical thrust are fractions of the forward thrust.
local SOLO_RIGHT_RATIO = 0.25
local SOLO_UP_RATIO    = 0.25
-- Roll torque relative to pitch and yaw.
local SOLO_ROLL_RATIO  = 0.3
-- deg/s: the pitch and yaw rate of full steering, by a player or an order. Far below what the torque
-- gives (thousands of degrees a second at the hull's inertia), so a piloted ship turns at a rate a
-- player can aim with, and the torque only sets how quickly it gets there.
local SOLO_PILOT_TURN_RATE = 45
-- deg/s: the roll rate of a full roll input, once round in five seconds.
local SOLO_PILOT_ROLL_RATE = 75
-- Seconds a turn or a roll takes to build up and to ease out: the ship swings after the steering, even
-- the lightest, and comes out of a turn a little quicker than it goes in.
local SOLO_TURN_BUILD_S, SOLO_TURN_EASE_S = 0.9, 0.7
-- Ship radii between the hulls, at least, at a stop given in target radii. Above the two radii within
-- which a ship counts as arrived, so an arrived ship is still clear of the target.
local SOLO_APPROACH_GAP_RADII = 3

local soloThrust = forwardThrust(SOLO_MASS, SOLO_LINEAR_DRAG, SOLO_MAX_SPEED)

FlightProfile {
    id            = Enums.FlightProfile.Solo,
    name          = "Solo",
    mass          = SOLO_MASS,
    linearDrag    = SOLO_LINEAR_DRAG,
    angularDrag   = SOLO_ANGULAR_DRAG,
    thrustForward = soloThrust,
    thrustRight   = soloThrust * SOLO_RIGHT_RATIO,
    thrustUp      = soloThrust * SOLO_UP_RATIO,
    torquePitch   = SOLO_TORQUE,
    torqueYaw     = SOLO_TORQUE,
    torqueRoll    = SOLO_TORQUE * SOLO_ROLL_RATIO,
    maxSpeed      = ScaleConfig:toGameUnits(SOLO_MAX_SPEED, "starSystem"),
    pilotTurnRate = SOLO_PILOT_TURN_RATE,
    pilotRollRate = SOLO_PILOT_ROLL_RATE,
    turnBuildS    = SOLO_TURN_BUILD_S,
    turnEaseS     = SOLO_TURN_EASE_S,
    rollBuildS    = SOLO_TURN_BUILD_S,
    boostGain     = BOOST_GAIN,
    driveSpeed    = ScaleConfig:toGameUnits(SOLO_DRIVE_SPEED, "starSystem"),
    driveDoubleS  = SOLO_DRIVE_DOUBLE_S,
    approachGapRadii = SOLO_APPROACH_GAP_RADII,
}

-- A heavier ship's strafing and vertical thrust, as a share of its forward thrust, relative to the Solo's share.
local HEAVIER_SLIDE = 0.6
-- The same for the classes that fly on the plain thrusters of their size: as many newtons as the Solo's, because a
-- larger set of thrusters pushes no less than a smaller one.
local PLAIN_SLIDE = 2 / 3

---What sets a heavier ship's profile apart from the Solo's.
---@class HeavierProfile
---@field mass number kg
---@field maxSpeed number m/s
---@field driveSpeed number m/s, what the travel drive multiplies
---@field doubleS number Seconds in which the travel drive doubles the speed (`driveDoubleS`): the heavier the
---ship, the longer it takes to be fast
---@field responseS number Seconds: the time constant (1 / drag) the ship follows its thrust with, so how
---ponderously it picks up speed, brakes and slides. It coasts `maxSpeed * responseS` from full speed
---@field turn number The torque per kilogram, relative to the Solo's. With the hull's size it sets the
---rate the torque can hold, which is well above `pilotTurnRate`. Under the travel drive, which steers with
---a share of the torque, the nose has to come round faster than the drive brakes: with less than about 12
---times the square of the largest hull's radius in kilometres, a ship flies past goals not straight ahead
---@field pilotTurnRate number deg/s, the pitch and yaw rate of full steering
---@field pilotRollRate number deg/s, the roll rate of a full roll input: a big ship's about 1.6 times its
---turn rate, as the Solo's
---@field buildS number Seconds a turn or a roll takes to build up (`turnBuildS`)
---@field easeS number Seconds it takes to ease out: a turn runs on for about half of that at its rate
---@field slide number|nil How much of its forward thrust it strafes, climbs and sinks with, relative to the Solo's
---share (`HEAVIER_SLIDE` by default)

---A profile in the Solo's mould: the torque scaled with the mass, and the thrust that holds the top speed
---against the drag of its response time.
---@param id FlightProfileId
---@param name string
---@param args HeavierProfile
local function heavier(id, name, args)
    local linearDrag = 1 / args.responseS
    local thrust = forwardThrust(args.mass, linearDrag, args.maxSpeed)
    local torque = SOLO_TORQUE * args.mass / SOLO_MASS * args.turn
    local slide = args.slide or HEAVIER_SLIDE
    FlightProfile {
        id            = id,
        name          = name,
        mass          = args.mass,
        linearDrag    = linearDrag,
        angularDrag   = SOLO_ANGULAR_DRAG,
        thrustForward = thrust,
        thrustRight   = thrust * SOLO_RIGHT_RATIO * slide,
        thrustUp      = thrust * SOLO_UP_RATIO * slide,
        torquePitch   = torque,
        torqueYaw     = torque,
        torqueRoll    = torque * SOLO_ROLL_RATIO,
        maxSpeed      = ScaleConfig:toGameUnits(args.maxSpeed, "starSystem"),
        pilotTurnRate = args.pilotTurnRate,
        pilotRollRate = args.pilotRollRate,
        turnBuildS    = args.buildS,
        turnEaseS     = args.easeS,
        rollBuildS    = args.buildS,
        boostGain     = BOOST_GAIN,
        driveSpeed    = ScaleConfig:toGameUnits(args.driveSpeed, "starSystem"),
        driveDoubleS  = args.doubleS,
        approachGapRadii = SOLO_APPROACH_GAP_RADII,
    }
end

-- Haulers and miners: heavy, slower, sluggish to turn and to slide.
heavier(Enums.FlightProfile.Freighter, "Freighter",
    { mass = 20000, maxSpeed = 150, driveSpeed = 220, responseS = 2, turn = 0.7, pilotTurnRate = 26, pilotRollRate = 42,
        doubleS = 1.5, buildS = 1.5, easeS = 1.2, slide = PLAIN_SLIDE })
-- Frigates: heavier still, slower, turning ponderously.
heavier(Enums.FlightProfile.Warship, "Warship",
    { mass = 50000, maxSpeed = 120, driveSpeed = 205, responseS = 4, turn = 0.5, pilotTurnRate = 15, pilotRollRate = 24,
        doubleS = 2, buildS = 2.4, easeS = 2, slide = PLAIN_SLIDE })
-- Capital ships: half a frigate's top speed, the slowest to get there and to turn. A hull up to two
-- kilometres long needs the strong torque.
heavier(Enums.FlightProfile.Capital, "Capital",
    { mass = 400000, maxSpeed = 60, driveSpeed = 205, responseS = 10, turn = 20, pilotTurnRate = 3, pilotRollRate = 5,
        doubleS = 3, buildS = 6, easeS = 5 })
-- Drones: light, the fastest, quick to turn.
heavier(Enums.FlightProfile.Drone, "Drone",
    { mass = 1200, maxSpeed = 240, driveSpeed = 360, responseS = 1, turn = 1.8, pilotTurnRate = 140, pilotRollRate = 72,
        doubleS = 1, buildS = 0.25, easeS = 0.125 })
-- Big working ships (freighters, tankers, barges): ten times a hauler's mass, slow, and slow to turn,
-- with the same free travel drive.
heavier(Enums.FlightProfile.Bulk, "Bulk",
    { mass = 200000, maxSpeed = 60, driveSpeed = 120, responseS = 8, turn = 5, pilotTurnRate = 6, pilotRollRate = 10,
        doubleS = 3, buildS = 4, easeS = 3.2, slide = PLAIN_SLIDE })
-- A dreadnought, four kilometres long: the heaviest and the slowest, most of a minute to turn a quarter round. (Its
-- torque has all of that length to move.)
heavier(Enums.FlightProfile.Dreadnought, "Dreadnought",
    { mass = 800000, maxSpeed = 50, driveSpeed = 100, responseS = 13, turn = 60, pilotTurnRate = 2, pilotRollRate = 3,
        doubleS = 3.5, buildS = 8, easeS = 6.5 })
-- The warships between them, and the corvette, a hunter: each slower to pick up speed and to turn than the smaller one.
-- (Their torque grows with the square of their length.)
heavier(Enums.FlightProfile.Corvette, "Corvette",
    { mass = 25000, maxSpeed = 170, driveSpeed = 260, responseS = 2.5, turn = 0.8, pilotTurnRate = 22,
        pilotRollRate = 35, doubleS = 1.5, buildS = 1.7, easeS = 1.4 })
heavier(Enums.FlightProfile.Destroyer, "Destroyer",
    { mass = 90000, maxSpeed = 100, driveSpeed = 180, responseS = 5, turn = 3, pilotTurnRate = 10, pilotRollRate = 16,
        doubleS = 2.3, buildS = 3.1, easeS = 2.6 })
heavier(Enums.FlightProfile.Cruiser, "Cruiser",
    { mass = 160000, maxSpeed = 80, driveSpeed = 160, responseS = 7, turn = 8.5, pilotTurnRate = 6, pilotRollRate = 10,
        doubleS = 2.7, buildS = 4.1, easeS = 3.4 })
