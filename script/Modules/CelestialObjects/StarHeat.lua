local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

--- A star's heat at a distance (`Config.game.starHeat`): its flux, L / d^2 in solar constants (the Sun's
--- light at 1 AU), against the warning's and the damage's thresholds, which rise with its luminosity.
--- `StarHeatSystem` applies it to ships; navigation plans round its warning radius. And how warm a
--- star keeps a body.
--- Design: doc/script/stars.md
local StarHeat = {}

---The Sun's light at 1 AU, W/m^2.
StarHeat.SOLAR_CONSTANT = 1361

local STEFAN_BOLTZMANN = 5.6704e-8

local auUnits

---Game units in an AU.
---@return number
local function au()
    auUnits = auUnits or ScaleConfig:auToGameUnits(1)
    return auUnits
end

---The flux at `distance` (game units) from the centre of a star of `luminosity` (the Sun's 1).
---@param luminosity number
---@param distance number
---@return number solar constants
function StarHeat.flux(luminosity, distance)
    local d = math.max(distance, 1) / au()
    return luminosity / (d * d)
end

---A body's equilibrium temperature: the starlight it takes in, given back as heat over its whole
---surface (no greenhouse warming).
---@param watts number the starlight it is in, W/m^2
---@param albedo number the share of it that it reflects
---@return number kelvin 20 to 3000
function StarHeat.temperature(watts, albedo)
    local kelvin = ((1 - albedo) * watts / (4 * STEFAN_BOLTZMANN)) ^ 0.25
    return math.max(20, math.min(3000, kelvin))
end

---The heat a body gives off over its whole surface, per area of its disc.
---@param kelvin number its temperature
---@return number solar constants
function StarHeat.radiated(kelvin)
    return 4 * STEFAN_BOLTZMANN * kelvin ^ 4 / StarHeat.SOLAR_CONSTANT
end

---A threshold's flux for a star of `luminosity`: the larger of its own and its share per luminosity.
---@param threshold { flux: number, perLuminosity: number }
---@param luminosity number
---@return number
function StarHeat.threshold(threshold, luminosity)
    return math.max(threshold.flux, threshold.perLuminosity * luminosity)
end

---The distance (game units) from a star's centre at which a threshold's flux is reached.
---@param threshold { flux: number, perLuminosity: number }
---@param luminosity number
---@return number
function StarHeat.radius(threshold, luminosity)
    return math.sqrt(luminosity / StarHeat.threshold(threshold, luminosity)) * au()
end

---Damage a second at `flux` from a star of `luminosity`: none up to the damage threshold, then
---`perSecond` x (flux / threshold - 1), at most `maxPerSecond`.
---@param cfg table `Config.game.starHeat`
---@param luminosity number
---@param flux number
---@return number
function StarHeat.damagePerSecond(cfg, luminosity, flux)
    local over = flux / StarHeat.threshold(cfg.damage, luminosity) - 1
    if over <= 0 then return 0 end
    return math.min(cfg.maxPerSecond, cfg.perSecond * over)
end

return StarHeat
