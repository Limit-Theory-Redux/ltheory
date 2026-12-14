-- Asteroid belts (around a star system) and rings (around a planet) for UniverseManager: the
-- entity with its place, size, density, composition and profile, from a ruleset's `asteroidBelts`
-- and `asteroidRings` aspects.
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

---@class AsteroidFieldGenerator
local AsteroidFieldGenerator = {}

--- An asteroid belt, orbiting the star system.
---@param scaleConfig UniverseScaleConfig
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function AsteroidFieldGenerator.belt(scaleConfig, rng, cfg, context)
    local bSeed = rng:get64()
    local belt = CelestialEntities.AsteroidBelt(bSeed)
    if not belt then
        Log.Error("Failed to create AsteroidBelt")
        return nil
    end

    local bRNG = RNG.Create(bSeed)
    if not bRNG then
        Log.Error("Failed to create RNG for AsteroidBelt")
        return nil
    end

    local beltOrbitRadius = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.orbitRadius, context, "asteroidBelts.aspects.orbitRadius")
    if not beltOrbitRadius or beltOrbitRadius < 0.1 then
        beltOrbitRadius = 2.0 + bRNG:getUniform() * 8.0  -- 2-10 AU fallback
    end
    context:set("beltOrbit", beltOrbitRadius)

    local inclination = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.inclination, context, "asteroidBelts.aspects.inclination") or 0
    context:set("beltInclination", inclination)

    local density = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.density, context, "asteroidBelts.aspects.density") or 0.5
    context:set("beltDensity", density)

    local composition = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.composition, context, "asteroidBelts.aspects.composition") or
        { type = Enums.Gen.AsteroidRingTypes.Rocky }
    context:set("beltComposition", composition)

    local widthAU = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.width, context, "asteroidBelts.aspects.width") or 1.0
    context:set("beltWidth", widthAU)

    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local beltOffset = scaleConfig:auToGameUnits(beltOrbitRadius, "starSystem")
    local beltPos = Position(parentPos.x + beltOffset, parentPos.y, parentPos.z)
    belt:get(PhysicsComponents.Transform):setPos(beltPos)
    belt:add(SpatialComponents.Orbit(beltOffset))
    Log.Info("Asteroid belt: orbitAU=%.2f, offset=%.0f, pos=(%.0f, %.0f, %.0f)",
        beltOrbitRadius, beltOffset, beltPos.x, beltPos.y, beltPos.z)
    belt:add(CoreComponents.Type(composition.type))
    belt:add(CelestialComponents.Composition(composition))
    -- What its rocks are made of (Config.gen.asteroidProfiles, by name or the table), when the ruleset picks one
    local beltProfile = cfg.asteroidBelts.aspects.profile
        and RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.profile, context, "asteroidBelts.aspects.profile")
    if rawtype(beltProfile) == "string" then beltProfile = Config.gen.asteroidProfiles[beltProfile] end
    if rawtype(beltProfile) == "table" then belt:add(CelestialComponents.AsteroidProfile(beltProfile)) end
    belt:add(CelestialComponents.Density(density))
    local beltWidthGame = math.min(scaleConfig:auToGameUnits(widthAU, "starSystem"), beltOffset * 0.2)
    belt:add(SpatialComponents.Width(beltWidthGame))
    belt:add(SpatialComponents.Inclination(inclination))

    return belt
end

--- An asteroid ring, around the planet at the context's `parentPosition`.
---@param scaleConfig UniverseScaleConfig
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function AsteroidFieldGenerator.ring(scaleConfig, rng, cfg, context)
    local rSeed = rng:get64()
    local ring = CelestialEntities.AsteroidRing(rSeed)
    if not ring then
        Log.Error("Failed to create AsteroidRing")
        return nil
    end

    local rRNG = RNG.Create(rSeed)
    if not rRNG then
        Log.Error("Failed to create RNG for AsteroidRing")
        return nil
    end

    local orbitRadius = context:get("orbitRadius") or 1.0
    context:set("ringOrbit", orbitRadius)

    local density = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.density, context, "asteroidRings.aspects.density") or 0.5
    context:set("ringDensity", density)

    local composition = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.composition, context, "asteroidRings.aspects.composition") or
        { type = Enums.Gen.AsteroidRingTypes.Rocky }
    context:set("ringComposition", composition)

    local widthAU = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.width, context, "asteroidRings.aspects.width") or 0.1
    context:set("ringWidth", widthAU)

    local parentIncl = context:get("inclination") or 0
    local ringInclination = parentIncl + rRNG:getUniformRange(-3, 3)
    context:set("ringInclination", ringInclination)

    -- Ring orbits around the planet, not the star.
    -- Use planet scale * multiplier for ring radius (like Saturn's rings = ~1.5-3x planet radius)
    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local planetScale = context:get("planetScale") or 1000
    local ringRadius = planetScale * (2.0 + rRNG:getUniform() * 3.0)  -- 2-5x planet radius
    -- Ring entity sits at planet center (no Orbit component — ring radius stored on AsteroidBeltComponent)
    ring:get(PhysicsComponents.Transform):setPos(parentPos)
    ring:add(CoreComponents.Type(composition.type))
    ring:add(CelestialComponents.Composition(composition))
    local ringProfile = cfg.asteroidRings.aspects.profile
        and RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.profile, context, "asteroidRings.aspects.profile")
    if rawtype(ringProfile) == "string" then ringProfile = Config.gen.asteroidProfiles[ringProfile] end
    if rawtype(ringProfile) == "table" then ring:add(CelestialComponents.AsteroidProfile(ringProfile)) end
    ring:add(CelestialComponents.Density(density))
    local ringWidthGame = math.min(scaleConfig:auToGameUnits(widthAU, "planet"), ringRadius * 0.5)
    ring:add(SpatialComponents.Width(ringWidthGame))
    ring:add(SpatialComponents.Inclination(ringInclination))

    return ring
end

return AsteroidFieldGenerator
