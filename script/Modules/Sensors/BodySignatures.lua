-- The signatures of a star system's natural bodies, from what the generator
-- made of them: a star's by its luminosity and temperature; a planet's, a
-- moon's and a belt rock's by its size, its albedo, its temperature and the
-- light of every star where it is (`BodySpectra`).
--
-- A body goes by the name discovery allows (`DiscoveryThings.shownName`), which
-- `update` keeps up with.

local Registry            = require("Core.ECS.Registry")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local StarHeat            = require("Modules.CelestialObjects.StarHeat")
local DiscoveryThings     = require("Modules.Discovery.Managers.DiscoveryThings")
local PhysicsComponents   = require("Modules.Physics.Components")
local BodySpectra         = require("Modules.Sensors.BodySpectra")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorKinds         = require("Modules.Sensors.SensorKinds")
local StarLight           = require("Modules.Sensors.StarLight")

local BodySignatures = {}

-- The bodies that go by a name, by what discovery calls them
local NAMED = { star = CelestialComponents.Star, planet = CelestialComponents.Planet, moon = CelestialComponents.Moon }
local NAMES_EVERY = 1 -- seconds
local untilNames = 0

-- What a component says, or nil without it.
local function valueOf(entity, component, getter)
    local c = entity:get(component)
    return c and c[getter](c)
end

--- The name of a body as the player knows it.
---@param entity Entity
---@param what string "star", "planet" or "moon"
---@return string|nil
local function nameOf(entity, what)
    return DiscoveryThings.shownName(entity, DiscoveryThings.fullName(what, entity))
end

--- The spectrum of a planet, a moon or a rock. One whose temperature isn't
--- given has the one its starlight gives it.
---@param entity Entity
---@param albedo number
---@return number[]
local function spectrumOf(entity, albedo)
    local lights, flux = StarLight.at(entity:get(PhysicsComponents.Transform):getPos())
    return BodySpectra.body {
        radius = entity:get(PhysicsComponents.Transform):getScale() / UniverseScaleConfig.globalScale,
        albedo = albedo,
        kelvin = valueOf(entity, CelestialComponents.Temperature, "getTemperature")
            or StarHeat.temperature(StarHeat.SOLAR_CONSTANT * flux, albedo),
        magnetic = entity:get(CelestialComponents.MagneticField) ~= nil,
        lights = lights,
    }
end

---@param entity Entity
---@return SensorSignatureArgs|nil
function BodySignatures.star(entity)
    local luminosity = valueOf(entity, CelestialComponents.Luminosity, "getLuminosity")
    local kelvin = valueOf(entity, CelestialComponents.Temperature, "getTemperature")
    if not (luminosity and kelvin) then return nil end
    return { kind = "star", label = "Star", name = nameOf(entity, "star"),
        spectrum = BodySpectra.star(luminosity, kelvin) }
end

-- A planet's or a moon's signature: to a sensor the two are one kind.
local function planetOrMoon(entity, what, label)
    local albedo = valueOf(entity, CelestialComponents.Albedo, "getAlbedo") or SensorKinds.planet.reflects
    return { kind = "planet", label = label, name = nameOf(entity, what), spectrum = spectrumOf(entity, albedo) }
end

---@param entity Entity
---@return SensorSignatureArgs
function BodySignatures.planet(entity) return planetOrMoon(entity, "planet", "Planet") end

---@param entity Entity
---@return SensorSignatureArgs
function BodySignatures.moon(entity) return planetOrMoon(entity, "moon", "Moon") end

---@param entity Entity
---@return SensorSignatureArgs
function BodySignatures.beltRock(entity)
    return { kind = "asteroid", label = "Belt rock", spectrum = spectrumOf(entity, SensorKinds.asteroid.reflects) }
end

--- Brings the names of the signed stars, planets and moons up to what the
--- player knows of them, once a second.
---@param dt number seconds since the last call
function BodySignatures.update(dt)
    untilNames = untilNames - dt
    if untilNames > 0 then return end
    untilNames = NAMES_EVERY
    for what, kind in pairs(NAMED) do
        for entity in Registry:view(kind) do
            local signature = entity:get(SensorComponents.SensorSignature)
            if signature then signature:getObject().name = nameOf(entity, what) end
        end
    end
end

return BodySignatures
