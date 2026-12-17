-- Asteroid belts (around a star system) and rings (around a planet) for UniverseManager: the
-- entity with its place, size, density, composition and profile, from a ruleset's `asteroidBelts`
-- and `asteroidRings` aspects; a ring's optics from `asteroidRings.optics`.
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local RingOptics = require("Config.Gen.Rulesets.Shared.RingOptics")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class AsteroidFieldGenerator
local AsteroidFieldGenerator = {}

---How a ring of `ringType` takes the light, by the ruleset's `asteroidRings.optics` (`Shared/RingOptics`
---without one): its class, the normal optical depth of its densest bands, its particles' albedo and its
---full thickness (game units). Drawn with `rng` in `context` (the planet's type as `planetType`); with
---`class`, of that class.
---@param rng RNG
---@param cfg Ruleset|nil
---@param context GenerationContext
---@param ringType GenAsteroidRingTypes
---@param class string|nil
---@return string class, number depth, number albedo, number thickness
function AsteroidFieldGenerator.ringOptics(rng, cfg, context, ringType, class)
    local optics = cfg and cfg.asteroidRings and cfg.asteroidRings.optics or RingOptics
    class = class or RuleEvaluator.evaluate(rng, optics.class, context, "asteroidRings.optics.class")
    local rules = optics.classes[class] or optics.classes.faint
    local depth = 10 ^ RuleEvaluator.evaluate(rng, rules.depth, context, "asteroidRings.optics.depth")
    local albedoRule = rules.albedo[ringType] or rules.albedo[Enums.Gen.AsteroidRingTypes.Rocky]
    local albedo = RuleEvaluator.evaluate(rng, albedoRule, context, "asteroidRings.optics.albedo")
    local thickness = RuleEvaluator.evaluate(rng, rules.thickness, context, "asteroidRings.optics.thickness")
    return class, depth, albedo, ScaleConfig:toGameUnits(thickness, "asteroidRing")
end

--- A belt's type (the ruleset's `type` aspect, Rocky without one) and its composition (the
--- `composition` rule's list of { id, weight } for the type). Drawn after the belt's other aspects,
--- so that they leave those draws as they were; the type's conditions see the belt's own orbit.
---@return string type, table|nil composition
local function beltComposition(rng, cfg, context, orbitAU)
    local planetOrbit = context:get("orbitRadius")
    context:set("orbitRadius", orbitAU)
    local beltType = RuleEvaluator.evaluateOr(rng, cfg.asteroidBelts.aspects.type, context,
        "asteroidBelts.aspects.type", Enums.Gen.AsteroidBeltTypes.Rocky)
    context:set("orbitRadius", planetOrbit)
    context:set("asteroidBeltType", beltType)
    local composition = RuleEvaluator.evaluate(rng, cfg.asteroidBelts.aspects.composition, context,
        "asteroidBelts.aspects.composition")
    context:set("beltComposition", composition)
    return beltType, composition
end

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

    local beltOrbitRadius = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.orbitRadius, context,
        "asteroidBelts.aspects.orbitRadius")
    if not beltOrbitRadius or beltOrbitRadius < 0.1 then
        beltOrbitRadius = 2.0 + bRNG:getUniform() * 8.0  -- 2-10 AU fallback
    end
    context:set("beltOrbit", beltOrbitRadius)

    local inclination = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.inclination, context,
        "asteroidBelts.aspects.inclination") or 0
    context:set("beltInclination", inclination)

    local density = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.density, context,
        "asteroidBelts.aspects.density") or 0.5
    context:set("beltDensity", density)

    local widthAU = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.width, context,
        "asteroidBelts.aspects.width") or 1.0
    context:set("beltWidth", widthAU)

    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local beltOffset = scaleConfig:auToGameUnits(beltOrbitRadius, "starSystem")
    local beltPos = Position(parentPos.x + beltOffset, parentPos.y, parentPos.z)
    belt:get(PhysicsComponents.Transform):setPos(beltPos)
    belt:add(SpatialComponents.Orbit(beltOffset))
    Log.Info("Asteroid belt: orbitAU=%.2f, offset=%.0f, pos=(%.0f, %.0f, %.0f)",
        beltOrbitRadius, beltOffset, beltPos.x, beltPos.y, beltPos.z)
    -- What its rocks are made of (Config.gen.asteroidProfiles, by name or the table), when the ruleset picks one
    local beltProfile = cfg.asteroidBelts.aspects.profile
        and RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.profile, context, "asteroidBelts.aspects.profile")
    if rawtype(beltProfile) == "string" then beltProfile = Config.gen.asteroidProfiles[beltProfile] end
    if rawtype(beltProfile) == "table" then belt:add(CelestialComponents.AsteroidProfile(beltProfile)) end
    local beltType, composition = beltComposition(bRNG, cfg, context, beltOrbitRadius)
    belt:add(CoreComponents.Type(beltType))
    belt:add(CelestialComponents.Composition(composition))
    belt:add(CelestialComponents.Density(density))
    local beltWidthGame = math.min(scaleConfig:auToGameUnits(widthAU, "starSystem"), beltOffset * 0.2)
    belt:add(SpatialComponents.Width(beltWidthGame))
    belt:add(SpatialComponents.Inclination(inclination))

    return belt
end

--- An asteroid ring of `ringType`, around the planet at the context's `parentPosition`.
---@param scaleConfig UniverseScaleConfig
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@param ringType GenAsteroidRingTypes
---@return Entity|nil
function AsteroidFieldGenerator.ring(scaleConfig, rng, cfg, context, ringType)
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

    local density = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.density, context,
        "asteroidRings.aspects.density") or 0.5
    context:set("ringDensity", density)

    -- The `composition` rule's list of { id, weight } for its type
    context:set("asteroidRingType", ringType)
    local composition = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.composition, context,
        "asteroidRings.aspects.composition")
    context:set("ringComposition", composition)

    local widthAU = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.width, context,
        "asteroidRings.aspects.width") or 0.1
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
    ring:add(CoreComponents.Type(ringType))
    ring:add(CelestialComponents.Composition(composition))
    local ringProfile = cfg.asteroidRings.aspects.profile
        and RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.profile, context, "asteroidRings.aspects.profile")
    if rawtype(ringProfile) == "string" then ringProfile = Config.gen.asteroidProfiles[ringProfile] end
    if rawtype(ringProfile) == "table" then ring:add(CelestialComponents.AsteroidProfile(ringProfile)) end
    ring:add(CelestialComponents.Density(density))
    local ringWidthGame = math.min(scaleConfig:auToGameUnits(widthAU, "planet"), ringRadius * 0.5)
    ring:add(SpatialComponents.Width(ringWidthGame))
    ring:add(SpatialComponents.Inclination(ringInclination))
    -- How it takes the light, drawn after its other aspects so that they leave those draws as they were
    local class, depth, albedo, thickness = AsteroidFieldGenerator.ringOptics(rRNG, cfg, context, ringType)
    ring:add(CelestialComponents.RingOptics(class, depth, albedo))
    ring:add(CelestialComponents.Thickness(thickness))

    return ring
end

return AsteroidFieldGenerator
