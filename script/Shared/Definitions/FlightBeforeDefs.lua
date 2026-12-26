---The flight that `FlightProfileDefs` replaces, to compare the two: every profile at its former top
---speed, with three times that at full boost, and quicker turns that start and stop at once in every ship.
---The rest of a profile (mass, response time) is the same in both.

local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")

-- m/s
local MAX_SPEED = {
    [Enums.FlightProfile.Solo]      = 300,
    [Enums.FlightProfile.Drone]     = 360,
    [Enums.FlightProfile.Freighter] = 220,
    [Enums.FlightProfile.Warship]   = 205,
    [Enums.FlightProfile.Capital]   = 205,
    [Enums.FlightProfile.Bulk]      = 120,
}
local BOOST_GAIN = 2
-- deg/s: the full rates of a turn and a roll.
local TURN_RATE = {
    [Enums.FlightProfile.Solo]      = { 90, 150 },
    [Enums.FlightProfile.Drone]     = { 140, 72 },
    [Enums.FlightProfile.Freighter] = { 40, 65 },
    [Enums.FlightProfile.Warship]   = { 25, 40 },
    [Enums.FlightProfile.Capital]   = { 3.5, 6 },
    [Enums.FlightProfile.Bulk]      = { 8, 13 },
}
local TURN_BUILD_S, TURN_EASE_S, ROLL_BUILD_S = 0.25, 0.125, 0.5

---@class FlightBeforeDefs
local FlightBefore = {}

---Gives `profile` the former numbers.
---@param profile FlightProfile
local function revert(profile)
    local maxSpeed = ScaleConfig:toGameUnits(MAX_SPEED[profile.id], "starSystem")
    -- The thrust holds the top speed against the drag.
    local ratio = maxSpeed / profile.maxSpeed
    for _, field in ipairs({ "thrustForward", "thrustRight", "thrustUp" }) do
        profile[field] = profile[field] * ratio
    end
    profile.maxSpeed, profile.driveSpeed, profile.boostGain = maxSpeed, maxSpeed, BOOST_GAIN
    profile.turnBuildS, profile.turnEaseS, profile.rollBuildS = TURN_BUILD_S, TURN_EASE_S, ROLL_BUILD_S
    profile.pilotTurnRate, profile.pilotRollRate = unpack(TURN_RATE[profile.id])
    profile.directSteering = true
end

---A copy of a registered profile with the former numbers; it isn't registered itself.
---@param id FlightProfileId
---@return FlightProfile
function FlightBefore.of(id)
    local profile = FlightProfileRegistry:get(id)
    local copy = setmetatable({}, getmetatable(profile))
    for field, value in pairs(profile) do copy[field] = value end
    revert(copy)
    return copy
end

---Gives every registered profile the former numbers.
function FlightBefore.restore()
    for id in pairs(MAX_SPEED) do revert(FlightProfileRegistry:get(id)) end
end

return FlightBefore
