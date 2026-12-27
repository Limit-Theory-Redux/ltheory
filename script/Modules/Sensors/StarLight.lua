-- The light of the stars at a place, which bodies and hulls reflect.

local Registry = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local StarHeat = require("Modules.CelestialObjects.StarHeat")
local PhysicsComponents = require("Modules.Physics.Components")

local StarLight = {}

--- The Sun's light at 1 AU.
---@type BodyLight[]
StarLight.SUN = { { flux = 1, kelvin = 5772 } }

--- The light of every star at a place.
---@param pos Position
---@return BodyLight[]
---@return number flux all of it, in solar constants
function StarLight.at(pos)
    local lights, flux = {}, 0
    for star in Registry:view(CelestialComponents.Star) do
        local luminosity = star:get(CelestialComponents.Luminosity)
        local temperature = star:get(CelestialComponents.Temperature)
        if luminosity and temperature then
            local distance = pos:distance(star:get(PhysicsComponents.Transform):getPos())
            local light = { flux = StarHeat.flux(luminosity:getLuminosity(), distance),
                kelvin = temperature:getTemperature() }
            lights[#lights + 1] = light
            flux = flux + light.flux
        end
    end
    return lights, flux
end

return StarLight
