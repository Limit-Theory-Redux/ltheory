---Flight profile definitions: one per ship class.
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
-- drive is for distance), reached in about three seconds (1 / drag is the time constant).
local SOLO_MAX_SPEED   = 300 -- m/s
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
local SOLO_PILOT_TURN_RATE = 90
-- deg/s: the roll rate of a full roll input, a nimble ship's: once round in under three seconds.
local SOLO_PILOT_ROLL_RATE = 150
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
    approachGapRadii = SOLO_APPROACH_GAP_RADII,
}

---What sets a heavier ship's profile apart from the Solo's.
---@class HeavierProfile
---@field mass number kg
---@field maxSpeed number m/s
---@field responseS number Seconds: the time constant (1 / drag) the ship follows its thrust with, so how
---ponderously it picks up speed, brakes and slides. It coasts `maxSpeed * responseS` from full speed
---@field turn number The torque per kilogram, relative to the Solo's. With the hull's size it sets the
---rate the torque can hold, which is well above `pilotTurnRate`. Under the travel drive, which steers with
---a share of the torque, the nose has to come round faster than the drive brakes: with less than about 12
---times the square of the largest hull's radius in kilometres, a ship flies past goals not straight ahead
---@field pilotTurnRate number deg/s, the pitch and yaw rate of full steering
---@field pilotRollRate number deg/s, the roll rate of a full roll input: a big ship's about 1.6 times its
---turn rate, as the Solo's

---A profile in the Solo's mould: the torque scaled with the mass, and the thrust that holds the top speed
---against the drag of its response time.
---@param id FlightProfileId
---@param name string
---@param args HeavierProfile
local function heavier(id, name, args)
    local linearDrag = 1 / args.responseS
    local thrust = forwardThrust(args.mass, linearDrag, args.maxSpeed)
    local torque = SOLO_TORQUE * args.mass / SOLO_MASS * args.turn
    FlightProfile {
        id            = id,
        name          = name,
        mass          = args.mass,
        linearDrag    = linearDrag,
        angularDrag   = SOLO_ANGULAR_DRAG,
        thrustForward = thrust,
        thrustRight   = thrust * SOLO_RIGHT_RATIO * 0.6,
        thrustUp      = thrust * SOLO_UP_RATIO * 0.6,
        torquePitch   = torque,
        torqueYaw     = torque,
        torqueRoll    = torque * SOLO_ROLL_RATIO,
        maxSpeed      = ScaleConfig:toGameUnits(args.maxSpeed, "starSystem"),
        pilotTurnRate = args.pilotTurnRate,
        pilotRollRate = args.pilotRollRate,
        approachGapRadii = SOLO_APPROACH_GAP_RADII,
    }
end

-- Haulers and miners: heavy, slower, sluggish to turn and to slide.
heavier(Enums.FlightProfile.Freighter, "Freighter",
    { mass = 20000, maxSpeed = 220, responseS = 2, turn = 0.7, pilotTurnRate = 40, pilotRollRate = 65 })
-- Frigates: heavier still, slower, turning ponderously.
heavier(Enums.FlightProfile.Warship, "Warship",
    { mass = 40000, maxSpeed = 205, responseS = 4, turn = 0.5, pilotTurnRate = 25, pilotRollRate = 40 })
-- Capital ships: as fast as a frigate once under way, the slowest to get there and to turn. A hull up to
-- two kilometres long needs the strong torque.
heavier(Enums.FlightProfile.Capital, "Capital",
    { mass = 40000, maxSpeed = 205, responseS = 10, turn = 20, pilotTurnRate = 3.5, pilotRollRate = 6 })
-- Drones: light, the fastest, quick to turn.
heavier(Enums.FlightProfile.Drone, "Drone",
    { mass = 1200, maxSpeed = 360, responseS = 1, turn = 1.8, pilotTurnRate = 140, pilotRollRate = 72 })
-- Big working ships (freighters, tankers, barges): ten times a hauler's mass, slow, and slow to turn,
-- with the same free travel drive.
heavier(Enums.FlightProfile.Bulk, "Bulk",
    { mass = 200000, maxSpeed = 120, responseS = 8, turn = 5, pilotTurnRate = 8, pilotRollRate = 13 })
-- A dreadnought, four kilometres long: the heaviest and the slowest, most of a minute to turn a quarter round. (Its
-- torque has all of that length to move.)
heavier(Enums.FlightProfile.Dreadnought, "Dreadnought",
    { mass = 800000, maxSpeed = 100, responseS = 13, turn = 60, pilotTurnRate = 2, pilotRollRate = 3 })
-- The warships between them, and the corvette, a hunter: each slower to pick up speed and to turn than the smaller one.
-- (Their torque grows with the square of their length.)
heavier(Enums.FlightProfile.Corvette, "Corvette",
    { mass = 25000, maxSpeed = 260, responseS = 2.5, turn = 0.8, pilotTurnRate = 22, pilotRollRate = 35 })
heavier(Enums.FlightProfile.Destroyer, "Destroyer",
    { mass = 90000, maxSpeed = 180, responseS = 5, turn = 3, pilotTurnRate = 10, pilotRollRate = 16 })
heavier(Enums.FlightProfile.Cruiser, "Cruiser",
    { mass = 160000, maxSpeed = 160, responseS = 7, turn = 8.5, pilotTurnRate = 6, pilotRollRate = 10 })
