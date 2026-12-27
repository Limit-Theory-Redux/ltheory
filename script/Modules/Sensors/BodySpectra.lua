-- The spectra of natural bodies, from their physical numbers: a star's own
-- light, and what a planet, a moon or a rock makes of it.
--
-- Everything but a star follows one law: the light a body sends out is the
-- light per area, in solar constants (the Sun's light at 1 AU), over its disc.
-- So the starlight it reflects falls with the square of its distance from the
-- star, and so does the heat it gives back, which its temperature says.
--
-- Strengths are given at 10 km, as the sensor model's are. They are first
-- values to tune.

local StarHeat = require("Modules.CelestialObjects.StarHeat")
local Spectrum = require("Modules.Sensors.Spectrum")

local BodySpectra = {}

---@class BodySpectraConstants
local B = {
    size = 20,            -- metres: a body this big, white and in the Sun's light at 1 AU, gives `light`
    light = 0.04,
    -- A star of the Sun's luminosity; another goes by the root of the root of its luminosity. The
    -- stars' luminosities lie a factor of 10^12 apart, and even the least of them, a brown dwarf's
    -- millionth of the Sun's, has to be heard all over its system (`SensorModelTest`).
    star = 5e21,
    starPower = 0.25,
    magnetic = 0.1,       -- a magnetic field's hum, as light per area, whatever the star does
    magneticDecade = 5.5, -- where it is on the axis
    magneticWidth = 0.3,
}
BodySpectra.constants = B

local COLDEST = 3 -- K: nothing is colder than space

local magnetic = Spectrum.hump(B.magneticDecade, B.magneticWidth)

--- How strong the light a body sends out is.
---@param radius number metres
---@param flux number light per area of its disc, in solar constants
---@return number
function BodySpectra.strength(radius, flux)
    return B.light * (radius / B.size) ^ 2 * flux
end

--- A star's spectrum: a black body's hump at its temperature, by its luminosity.
---@param luminosity number the Sun's 1
---@param kelvin number
---@return number[]
function BodySpectra.star(luminosity, kelvin)
    local row = Spectrum.new()
    Spectrum.add(row, Spectrum.thermal(math.max(COLDEST, kelvin)), B.star * luminosity ^ B.starPower)
    return row
end

---@class BodyLight
---@field flux number a star's light where the body is, in solar constants
---@field kelvin number the star's temperature

---@class BodyFacts
---@field radius number metres
---@field albedo number the share of the light it reflects
---@field kelvin number its temperature
---@field magnetic boolean whether it has a magnetic field
---@field lights BodyLight[] the stars that light it

--- The spectrum of a body that is no star: each star's light it reflects, its
--- own heat, and a hum at the low end if it has a magnetic field.
---@param facts BodyFacts
---@return number[]
function BodySpectra.body(facts)
    local row = Spectrum.new()
    for _, light in ipairs(facts.lights) do
        Spectrum.add(row, Spectrum.thermal(math.max(COLDEST, light.kelvin)),
            BodySpectra.strength(facts.radius, facts.albedo * light.flux))
    end
    Spectrum.add(row, Spectrum.thermal(math.max(COLDEST, facts.kelvin)),
        BodySpectra.strength(facts.radius, StarHeat.radiated(facts.kelvin)))
    if facts.magnetic then
        Spectrum.add(row, magnetic, BodySpectra.strength(facts.radius, B.magnetic))
    end
    return row
end

return BodySpectra
