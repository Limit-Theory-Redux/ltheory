-- A stand-in spectrum for what has none of its own (a wreck, a lone asteroid, a
-- hull without modules): three narrow humps, by its power draw, its heat, and
-- the light it reflects, as if it were in the Sun's light at 1 AU.

local BodySpectra = require("Modules.Sensors.BodySpectra")
local SensorKinds = require("Modules.Sensors.SensorKinds")
local Spectrum = require("Modules.Sensors.Spectrum")

local PlaceholderSpectra = {}

---@class PlaceholderSpectraConstants
local C = {
    powerPerMw = 0.1,   -- 0.1 x power draw
    heatPerMw = 0.05,   -- 0.05 x power draw x (1 + 3 x how hot it runs)
    hotHeat = 3,
    -- Where the humps are on the axis. They are further apart than a stretch is wide
    -- (`Spectrum.WINDOW`), so an object is heard by its strongest one alone.
    powerDecade = 9,
    heatDecade = 13,
    lightDecade = 14.7,
    width = 0.15,
}
PlaceholderSpectra.constants = C

local POWER = Spectrum.hump(C.powerDecade, C.width)
local HEAT = Spectrum.hump(C.heatDecade, C.width)
local LIGHT = Spectrum.hump(C.lightDecade, C.width)

--- How strong a power draw is heard, at 10 km.
---@param mw number
---@return number
function PlaceholderSpectra.powerStrength(mw)
    return C.powerPerMw * mw
end

--- The shapes of the power and the heat hump.
PlaceholderSpectra.POWER, PlaceholderSpectra.HEAT = POWER, HEAT

--- How strong the heat of a power draw is, at 10 km.
---@param mw number
---@param hot number how hot it runs, 0 to 1
---@return number
function PlaceholderSpectra.heatStrength(mw, hot)
    return C.heatPerMw * mw * (1 + C.hotHeat * hot)
end

--- How strong each hump of an object is, at 10 km. A cloak hides its light.
---@param o SensorObject
---@return number power, number heat, number light
function PlaceholderSpectra.strengths(o)
    local mw = o.mw or 0
    local cloaked = o.kind == "ship" and o.activity == "cloak"
    return PlaceholderSpectra.powerStrength(mw),
        PlaceholderSpectra.heatStrength(mw, o.hot or 0),
        cloaked and 0 or BodySpectra.strength(o.radius or 0, SensorKinds[o.kind].reflects)
end

--- A spectrum of these three humps.
---@param power number
---@param heat number
---@param light number
---@param row number[]|nil written over, instead of a new one
---@return number[]
function PlaceholderSpectra.row(power, heat, light, row)
    if row then Spectrum.clear(row) else row = Spectrum.new() end
    Spectrum.add(row, POWER, power)
    Spectrum.add(row, HEAT, heat)
    Spectrum.add(row, LIGHT, light)
    return row
end

--- An object's stand-in spectrum now.
---@param o SensorObject
---@return number[]
function PlaceholderSpectra.of(o)
    return PlaceholderSpectra.row(PlaceholderSpectra.strengths(o))
end

return PlaceholderSpectra
