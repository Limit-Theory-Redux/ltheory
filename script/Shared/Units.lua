--- Distances in this game, in one place.
---
--- The engine measures space in GAME UNITS, and ONE GAME UNIT IS 10 KM
--- (UniverseScaleConfig.globalScale = 0.0001: a real metre is 0.0001 units).
--- Not metres. A ship is ~0.02 units across, a big asteroid ~5, a station
--- dock ~1, a star system ~10^6.
---
--- So a distance in config or code is never a bare number that leaves the
--- reader to guess: write it in the unit you mean and let this turn it into
--- game units.
---
---     clearance = Units.m(500),     -- 0.05 game units
---     radarRange = Units.km(450),   -- 45 game units
---     detectRange = Units.au(0.17), -- ~2.5e6 game units
---
--- tools/ci/config_units.py fails the build on a distance-named setting in
--- Config/General/GameConfig.lua written as a bare number (see there for the
--- tags a setting that is not a distance carries instead).
--- To show a distance to the player: UniverseScaleConfig:formatDistance.
local Scale = require("Config.Gen.UniverseScaleConfig")

local Units = {}

--- Game units per real metre (0.0001).
Units.PER_METRE = Scale.globalScale
--- Game units per kilometre (0.1).
Units.PER_KM = Scale.globalScale * 1000

--- `n` metres in game units.
---@param n number
---@return gameunit
function Units.m(n)
    return n * Units.PER_METRE
end

--- `n` kilometres in game units.
---@param n number
---@return gameunit
function Units.km(n)
    return n * Units.PER_KM
end

--- `n` astronomical units in game units.
---@param n number
---@return gameunit
function Units.au(n)
    return n * Scale.units.AU_TO_METERS * Units.PER_METRE
end

--- A distance in game units, as kilometres.
---@param gu gameunit
---@return number
function Units.toKm(gu)
    return gu / Units.PER_KM
end

--- A distance in game units, as metres.
---@param gu gameunit
---@return number
function Units.toM(gu)
    return gu / Units.PER_METRE
end

return Units
