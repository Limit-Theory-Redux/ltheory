---How a ship flies with the modules and the cargo it has now. Its class's flight profile
---(`FlightProfileDefs`) is the ship as it is built: its default loadout of the starting designs sound, its
---hold empty. From there the engines move its forward thrust and its top speed, with the travel drive too,
---the maneuvering thrusters its reverse, sideways and vertical thrust and its turning, each by what they give
---against what the built ones gave; no ship falls below what a bare hull still has (`BareHullDefs`). Its mass
---is its hull's, its modules' and its cargo's: the drag, a force of the hull's shape, slows a heavier ship
---less, so it takes longer to reach the same top speed, slides further and turns more slowly.
---Design: doc/script/fitting.md

local BareHull = require("Shared.Definitions.BareHullDefs")

local FittedFlight = {}

-- What the thrusters move: a profile's field -> the fold's (`FittedStats`), and the bare hull's share.
local THRUSTERS = {
    thrustReverse = { from = "reverse", least = BareHull.thrust },
    thrustRight = { from = "strafe", least = BareHull.thrust },
    thrustUp = { from = "lift", least = BareHull.thrust },
    torquePitch = { from = "pitch", least = BareHull.turn },
    torqueYaw = { from = "yaw", least = BareHull.turn },
    torqueRoll = { from = "roll", least = BareHull.turn },
}

---What a stat is of the one the ship was built with, `least` at least; 1 for a stat it was built without.
---@param now number
---@param built number
---@param least number
---@return number
local function share(now, built, least)
    if built <= 0 then return 1 end
    return math.max(least, now / built)
end

-- No ship weighs less than this share of its class's mass.
local LEAST_MASS = 0.1

---@param class FlightProfile
---@param built FittedStats
---@param stats FittedStats
---@param cargo number kg
---@return number kg
local function massOf(class, built, stats, cargo)
    return math.max(LEAST_MASS * class.mass, class.mass - built.mass + stats.mass + cargo)
end

---@param stats FittedStats
---@param built FittedStats
---@return boolean Whether the ship's modules make it fly as it was built
local function asBuilt(stats, built)
    if stats.thrust ~= built.thrust or stats.boost ~= built.boost then return false end
    for _, thruster in pairs(THRUSTERS) do
        if stats[thruster.from] ~= built[thruster.from] then return false end
    end
    return true
end

---The profile a ship flies by: its class's own while it flies as built, else `own`, filled in.
---@param class FlightProfile The profile of the ship as built
---@param built FittedStats What its class stands for (`Loadouts.classStats`)
---@param stats FittedStats The fold of the modules it has
---@param cargo number kg in its hold
---@param own table The ship's own profile, kept from change to change
---@return FlightProfile
function FittedFlight.profileOf(class, built, stats, cargo, own)
    local mass = massOf(class, built, stats, cargo)
    if mass == class.mass and asBuilt(stats, built) then return class end
    for field, value in pairs(class) do own[field] = value end
    local engines = share(stats.thrust, built.thrust, BareHull.thrust)
    own.thrustForward = class.thrustForward * engines
    -- The top speed is where the drag holds the thrust.
    own.maxSpeed = class.maxSpeed * engines
    own.driveSpeed = class.driveSpeed * engines
    own.boostGain = stats.boost
    for field, thruster in pairs(THRUSTERS) do
        own[field] = class[field] * share(stats[thruster.from], built[thruster.from], thruster.least)
    end
    local lightness = class.mass / mass
    own.mass, own.linearDrag = mass, class.linearDrag * lightness
    own.pilotTurnRate = class.pilotTurnRate * own.torquePitch / class.torquePitch * lightness
    own.pilotRollRate = class.pilotRollRate * own.torqueRoll / class.torqueRoll * lightness
    return own
end

return FittedFlight
