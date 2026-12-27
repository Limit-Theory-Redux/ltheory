-- Converts the metres a scenario is authored in to game units.
-- A scenario laid out for a faster ship sets a layout scale: every authored length shrinks by it,
-- so the flights take as long as they were laid out for.
-- Design: doc/script/nav/navigation-sandbox.md
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")

-- The Solo's top speed, in metres per second, that the scenarios flagged `speedScaled` were laid out for.
local LAYOUT_SOLO_SPEED_MS = 8800

---@class Metres
local Metres = {}

local layoutScale = 1
local durationScale = 1

---@return number The Solo's top speed over the speed the speed-scaled scenarios were laid out for
function Metres.soloSpeedScale()
    local maxSpeed = FlightProfileRegistry:get(Enums.FlightProfile.Solo).maxSpeed
    return ScaleConfig:toRealMeters(maxSpeed, "starSystem") / LAYOUT_SOLO_SPEED_MS
end

---Sets the factor that authored lengths are scaled by from now on; 1 leaves them as written.
---The authored durations (the bodies' circle periods, the time limit) stretch by `durations`, for a
---scale above the Solo's speed scale: the bodies then move as fast relative to the shorter lengths
---as they were laid out to.
---@param scale number
---@param durations number 1 leaves them as written
function Metres.setLayoutScale(scale, durations)
    layoutScale = scale
    durationScale = durations
end

---@param metres number Authored length
---@return number Metres, for an API that takes them
function Metres.scaled(metres)
    return metres * layoutScale
end

---@return number The factor authored lengths are scaled by; 1 when they are as written
function Metres.layoutScale()
    return layoutScale
end

---@param seconds number Authored duration
---@return number Seconds
function Metres.duration(seconds)
    return seconds * durationScale
end

---@param metres number Authored length
---@return number Game units
function Metres.length(metres)
    return ScaleConfig:toGameUnits(metres * layoutScale, "starSystem")
end

---@param gameUnits number
---@return number Authored metres
function Metres.toMetres(gameUnits)
    return ScaleConfig:toRealMeters(gameUnits, "starSystem") / layoutScale
end

---@param v number[] { x, y, z } in metres
---@return Position
function Metres.position(v)
    return Position(Metres.length(v[1]), Metres.length(v[2]), Metres.length(v[3]))
end

return Metres
