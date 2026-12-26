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
-- deg/s: the pitch and yaw rate the player's full steering asks for. Far below what the torque
-- gives (thousands of degrees a second at the hull's inertia), so a piloted ship turns at a rate a
-- player can aim with, and the torque only sets how quickly it gets there.
local SOLO_PILOT_TURN_RATE = 90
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
    approachGapRadii = SOLO_APPROACH_GAP_RADII,
}

---A profile in the Solo's mould: `mass` and the torque scaled with it (a heavier ship turns as a
---lighter one does with its inertia; its size slows it further, the inertia growing with it), a top
---speed of its own, the thrust that holds it against the same drag.
---@param id FlightProfileId
---@param name string
---@param mass number kg
---@param maxSpeedReal number m/s
---@param turn number The torque per kilogram, relative to the Solo's (under 1 turns slower)
---@param pilotTurnRate number deg/s, the pitch and yaw rate a player's full steering asks for
local function heavier(id, name, mass, maxSpeedReal, turn, pilotTurnRate)
    local thrust = forwardThrust(mass, SOLO_LINEAR_DRAG, maxSpeedReal)
    local torque = SOLO_TORQUE * mass / SOLO_MASS * turn
    FlightProfile {
        id            = id,
        name          = name,
        mass          = mass,
        linearDrag    = SOLO_LINEAR_DRAG,
        angularDrag   = SOLO_ANGULAR_DRAG,
        thrustForward = thrust,
        thrustRight   = thrust * SOLO_RIGHT_RATIO * 0.6,
        thrustUp      = thrust * SOLO_UP_RATIO * 0.6,
        torquePitch   = torque,
        torqueYaw     = torque,
        torqueRoll    = torque * SOLO_ROLL_RATIO,
        maxSpeed      = ScaleConfig:toGameUnits(maxSpeedReal, "starSystem"),
        pilotTurnRate = pilotTurnRate,
        approachGapRadii = SOLO_APPROACH_GAP_RADII,
    }
end

-- Haulers and miners: heavy, slower, sluggish to turn and to slide.
heavier(Enums.FlightProfile.Freighter, "Freighter", 20000, 220, 0.7, 40)
-- Frigates: heavier still, the slowest, turning ponderously.
heavier(Enums.FlightProfile.Warship, "Warship", 40000, 205, 0.5, 25)
-- Drones: light, the fastest, quick to turn.
heavier(Enums.FlightProfile.Drone, "Drone", 1200, 360, 1.8, 140)
-- Big working ships (freighters, tankers, barges): ten times a hauler's mass, slow, and slow to turn,
-- as a frigate's mass turns, with the same free travel drive.
heavier(Enums.FlightProfile.Bulk, "Bulk", 200000, 120, 0.5, 8)
-- A dreadnought, four kilometres long: the heaviest and the slowest, half a minute and more to turn a quarter
-- round. (Its torque has all of that length to move.)
heavier(Enums.FlightProfile.Dreadnought, "Dreadnought", 800000, 100, 60, 2.5)
-- The warships between them, each slower to turn than the smaller one. (Their torque grows with the square of their
-- length, for the rate a player's steering asks for.)
heavier(Enums.FlightProfile.Corvette, "Corvette", 25000, 260, 0.8, 40)
heavier(Enums.FlightProfile.Destroyer, "Destroyer", 90000, 180, 3, 15)
heavier(Enums.FlightProfile.Cruiser, "Cruiser", 160000, 160, 8.5, 10)
