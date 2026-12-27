---Constructor and validation for flight profiles.
---A profile is a ship's flight limits (mass, drag and the largest force and torque
---per axis, in engine units) and where it stops at a target. Registers with
---FlightProfileRegistry; Shared/Definitions/FlightProfileDefs.lua is the data source.

local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local NavConfig             = require("Config.Navigation.NavConfig")

---Target radii by kind of target, each above 1. A value below the planner's safe radius factor of a
---kind puts the stop inside the safe sphere (doc/script/nav/navigation.md).
---@class ApproachRadii
---@field planet number|nil From the centre
---@field moon number|nil From the centre
---@field asteroid number|nil From the centre
---@field station number|nil How far ahead of the station's nose its approach point is

---@class FlightProfileConstructor
---@field id FlightProfileId
---@field name string
---@field mass number kg
---@field linearDrag number 1/s; its inverse is the time constant the ship follows its thrust with
---@field angularDrag number 1/s
---@field thrustForward number Largest force along each ship axis, N in gameunits
---@field thrustRight number
---@field thrustUp number
---@field thrustReverse number|nil Largest force astern (`thrustForward` when nil)
---@field torquePitch number Largest torque about each ship axis
---@field torqueYaw number
---@field torqueRoll number
---@field maxSpeed number gameunits/s, the speed forward thrust settles at
---@field pilotTurnRate number deg/s: the pitch and yaw rate of full steering, by a player or an order
---(within what the torque can give, see ShipFlightSystem:maxTurnRates)
---@field pilotRollRate number deg/s: the roll rate of a player's full roll input (within the torque too)
---@field turnBuildS number Seconds a turn takes to build up, from rest to 90% of the rate asked for
---@field turnEaseS number Seconds a turn or a roll takes to ease out, until 10% of its rate is left
---@field rollBuildS number Seconds a roll takes to build up, as `turnBuildS`
---@field boostGain number Full boost adds this share of the forward thrust, and so of the top speed
---@field driveSpeed number gameunits/s: the speed the travel drive's open-space cap multiplies, so that a
---ship's trips don't depend on its top speed without the drive
---@field driveDoubleS number Seconds in which the ship's speed doubles, again and again, as the travel drive builds it up
---@field approachGapRadii number Ship radii: the least distance between the hulls at a stop given in target radii
---@field approachRadii ApproachRadii|nil Used in place of `NavConfig.approachRadii`, for the kinds it has

---@class FlightProfile: FlightProfileConstructor
---@overload fun(args: FlightProfileConstructor): FlightProfile
local FlightProfile = Class("FlightProfile")

local POSITIVE_FIELDS = {
    "mass", "linearDrag", "angularDrag",
    "thrustForward", "thrustRight", "thrustUp", "thrustReverse",
    "torquePitch", "torqueYaw", "torqueRoll",
    "maxSpeed", "pilotTurnRate", "pilotRollRate",
    "approachGapRadii",
    "turnBuildS", "turnEaseS", "rollBuildS", "boostGain", "driveSpeed", "driveDoubleS",
}

---@param name string The profile's, for the message
---@param radii any
local function assertApproachRadii(name, radii)
    assert(rawtype(radii) == "table",
        string.format("FlightProfile %s: approachRadii is a table of radii by kind of target", name))
    for kind, value in pairs(radii) do
        assert(NavConfig.approachRadii[kind],
            string.format("FlightProfile %s: approachRadii has no kind '%s'", name, tostring(kind)))
        assert(type(value) == "number" and value > 1 and value < math.huge,
            string.format("FlightProfile %s: approachRadii.%s must be a finite number above 1", name, kind))
    end
end

function FlightProfile.new(args)
    if not args.id or args.id <= 0 then
        Log.Warn("No valid ID set for FlightProfile")
        return nil
    elseif not args.name or #args.name == 0 then
        Log.Warn("No name set for FlightProfile: " .. tostring(args.id))
        return nil
    elseif FlightProfileRegistry:has(args.id) then
        Log.Warn("Attempting to recreate FlightProfile: " .. tostring(args.id))
        return FlightProfileRegistry:get(args.id)
    end

    local definition = setmetatable({}, FlightProfile)
    for field, value in pairs(args) do
        definition[field] = value
    end
    definition.thrustReverse = args.thrustReverse or args.thrustForward
    for _, field in ipairs(POSITIVE_FIELDS) do
        local value = definition[field]
        assert(type(value) == "number" and value > 0,
            string.format("FlightProfile %s: %s must be a positive number", args.name, field))
    end
    if args.approachRadii ~= nil then assertApproachRadii(args.name, args.approachRadii) end

    FlightProfileRegistry:new(args.id, definition)
    return definition
end

return FlightProfile
