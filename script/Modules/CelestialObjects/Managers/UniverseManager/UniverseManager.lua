local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local SpatialEntities = require("Modules.Spatial.Entities")
local SpatialComponents = require("Modules.Spatial.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local RulesetValidator = require("Modules.CelestialObjects.Managers.UniverseManager.RulesetValidator")
local PositionCalculator = require("Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
local StarLook = require("Modules.CelestialObjects.StarLook")
local Items = require("Shared.Registries.Items")

---@class UniverseManager
---@field profiler QuickProfiler
---@field rulesets table<string, Ruleset>
---@field scaleConfig UniverseScaleConfig
local UniverseManager = Class("UniverseManager", function(self)
    self:registerVars()
end)

function UniverseManager:registerVars()
    self.profiler = QuickProfiler("UniverseManager", false, false)
    self.rulesets = {}
    self.scaleConfig = UniverseScaleConfig
end

--- Register a ruleset for universe generation
---@param name string
---@param ruleset Ruleset
function UniverseManager:registerRuleset(name, ruleset)
    for _, problem in ipairs(RulesetValidator.validate(ruleset, name)) do Log.Warn("Ruleset: %s", problem) end
    self.rulesets[name] = ruleset
    ruleset.name = name
end

--- Create a universe with the specified ruleset and seed
---@param ruleset string|Ruleset
---@param seed number
---@param known table<string, any>|nil What is known before generation (a galaxy system's density,
--- habitability, ...: `createGalaxySystem`), put into the generation context for the rules
---@param world Physics|nil The physics world the bodies made with the universe go in (a ruleset's
--- override asteroids, which are ore rocks); without one those are left out
---@return Entity|nil
function UniverseManager:createUniverse(ruleset, seed, known, world)
    --self.profiler:start()
    self.overrideWorld = world
    local cfg = self:_resolveRuleset(ruleset)
    local universeSeed = seed or cfg.seed
    if not universeSeed then
        Log.Error("No seed provided for universe generation")
        return nil
    end

    local rng = RNG.Create(universeSeed)
    if not rng then
        Log.Error("Failed to create master RNG")
        return nil
    end

    Log.Debug("Creating universe with seed '%s' and ruleset '%s'", tostring(universeSeed), cfg.name)

    local universe = CelestialEntities.Universe(rng:get64())
    if not universe then
        Log.Error("Failed to create Universe entity")
        return nil
    end

    universe:add(CoreComponents.Type("None"))
    self:_applyOverrides(rng, universe, cfg.overrides and cfg.overrides.universe)

    local context = GenerationContext()
    for key, value in pairs(known or {}) do context:set(key, value) end
    -- Its (first) system's age and first star, drawn from the seed alone, as the galaxy knows them.
    self.primary = StarLook.primary(cfg, universeSeed, context)
    local sysCount = RuleEvaluator.evaluate(rng, cfg.starSystems.count, context)
    Log.Debug("Generating %d star systems", sysCount)

    for i = 1, sysCount do
        local starSystem = self:_generateStarSystem(rng, cfg, context, i)
        if starSystem then
            Registry:attachEntity(universe, starSystem)
            Log.Debug("Attached StarSystem %d to Universe", i)
        end
    end

    --self.profiler:stop()
    return universe
end

--- Generate a galaxy (where its systems are, their links and clusters, each system's ruleset) from a
--- galaxy ruleset, a ruleset with a `galaxy` section (`Config.Gen.Rulesets.Galaxies`). Plain data: a
--- game keeps it (and saves it) and builds the systems it needs with `createGalaxySystem`.
---@param ruleset Ruleset A galaxy ruleset
---@param seed number
---@param settings table|nil New Game's galaxy settings (`GalaxySettings.apply`)
---@return GalaxyGraph
function UniverseManager:createGalaxy(ruleset, seed, settings)
    if settings then
        ruleset = require("Config.Gen.Rulesets.Galaxy.GalaxySettings").apply(ruleset, settings)
    end
    local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")
    -- A plain number seed: the galaxy's RNG and its saved seed.
    local graph = GalaxyGenerator.generate(ruleset, tonumber(seed) or 1)
    Log.Info("Generated galaxy '%s' (%s, %dD): %d systems, %d links, %d clusters in %.0f ms",
        graph.ruleset, graph.shape, graph.dims, #graph.systems, #graph.links, #graph.clusters,
        graph.stats.totalS * 1000)
    return graph
end

--- Create a universe holding one system of a galaxy: generated by the system's ruleset from its own
--- seed, with what the galaxy knows of it in the generation context (density, galacticRadius, region,
--- habitability, danger, linkCount, clusterSize, resource<Kind>), at its place in the galaxy.
---@param graph GalaxyGraph
---@param id integer The system's id
---@return Entity|nil
function UniverseManager:createGalaxySystem(graph, id)
    local system = graph.systems[id]
    if not system then
        Log.Error("Galaxy has no system %s", tostring(id))
        return nil
    end
    local ruleset = require("Config.Gen.Rulesets")[system.ruleset]
    if not ruleset then
        Log.Error("Galaxy system %d: no ruleset '%s'", id, tostring(system.ruleset))
        return nil
    end
    local context = GenerationContext()
    require("Shared.Galaxy.GalaxyGenerator").describe(context, graph, system)
    local known = context:getAll()
    known.galaxyPosition = { x = system.x, y = system.y, z = system.z }
    known.galaxySystem = id
    return self:createUniverse(ruleset, system.seed, known)
end

--- Resolve a ruleset by name or direct reference
---@param ruleset string|Ruleset
---@return Ruleset
function UniverseManager:_resolveRuleset(ruleset)
    if type(ruleset) == "string" then
        local s = self.rulesets[ruleset]
        if not s then error("Ruleset not registered: " .. ruleset) end
        return s
    end
    return ruleset
end

--- Apply override configurations to an entity
---@param rng RNG
---@param parent Entity
---@param overrides table|nil
function UniverseManager:_applyOverrides(rng, parent, overrides)
    if not overrides or not parent then return end
    for _, def in ipairs(overrides) do
        local entity = self:_overrideEntity(rng:get64(), def)
        if entity then self:_overrideComponents(entity, def); Registry:attachEntity(parent, entity) end
    end
end

---An override's entity: an `"Asteroid"` with an `item` is an ore rock (`OreField.createRock`: its
---mesh, body and ore, `quantity` of it, `radius` game units across, 50 when nil); any other type
---is that celestial entity, at `position`. An unknown type, or a rock without a physics world to
---put its body in, is warned about and left out.
---@return Entity|nil
function UniverseManager:_overrideEntity(seed, def)
    if def.type == "Asteroid" and def.item then
        if not self.overrideWorld then
            Log.Warn("Override asteroid (%s) left out: no physics world for its body", def.item.id or "?")
            return nil
        end
        local OreField = require("Shared.Helpers.OreField")
        return OreField.createRock(self.overrideWorld, seed, def.position or Position(0, 0, 0), def.radius or 50,
            def.item, def.quantity or 0)
    end
    local make = CelestialEntities[def.type]
    if not make then
        Log.Warn("Override of unknown type %s left out", tostring(def.type))
        return nil
    end
    local entity = make(seed)
    if def.position then
        entity:get(PhysicsComponents.Transform):setPos(def.position)
    end
    return entity
end

---Adds an override's `components` (by name, from the Core, Spatial and Celestial modules).
function UniverseManager:_overrideComponents(entity, def)
    for compName, value in pairs(def.components or {}) do
        local component = CoreComponents[compName] or SpatialComponents[compName] or CelestialComponents[compName]
        if component then
            entity:add(component(value))
        else
            Log.Warn("Unknown component %s for entity %s", compName, def.type)
        end
    end
end

--- Generate a star system
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@param systemIndex number
---@return Entity|nil
function UniverseManager:_generateStarSystem(rng, cfg, context, systemIndex)
    context:set("systemIndex", systemIndex)
    local ssSeed = rng:get64()
    local starSystem = CelestialEntities.StarSystem(ssSeed)
    if not starSystem then
        Log.Error("Failed to create StarSystem with seed: %s", tostring(ssSeed))
        return nil
    end

    local ssRNG = RNG.Create(ssSeed)
    if not ssRNG then
        Log.Error("Failed to create RNG for StarSystem with seed: %s", tostring(ssSeed))
        return nil
    end

    -- Set star system aspects
    local starCount = RuleEvaluator.evaluate(ssRNG, cfg.stars.count, context)
    context:set("starCount", starCount)

    local aspects = {
        { key = "systemType",        rule = cfg.starSystems.aspects.type,       label = "starSystems.aspects.type" },
        { key = "systemAge",         rule = cfg.starSystems.aspects.age,        label = "starSystems.aspects.age" },
        { key = "systemMetallicity", rule = cfg.starSystems.aspects.metallicity, label = "starSystems.aspects.metallicity" },
        { key = "stability",         rule = cfg.starSystems.aspects.stability,  label = "starSystems.aspects.stability" }
    }
    for _, aspect in ipairs(aspects) do
        local value = RuleEvaluator.evaluate(ssRNG, aspect.rule, context, aspect.label)
        -- The first system's age: its primary's (`StarLook.primary`), as the galaxy knows it.
        if aspect.key == "systemAge" and systemIndex == 1 and self.primary then value = self.primary.age end
        if value then
            context:set(aspect.key, value)
        else
            Log.Warn("Failed to evaluate aspect %s", aspect.key)
        end
    end

    starSystem:add(CoreComponents.Type(context:get("systemType") or "Single"))
    starSystem:add(CelestialComponents.Age(context:get("systemAge") or 4.6e9))
    starSystem:add(CelestialComponents.Metallicity(context:get("systemMetallicity") or 0.02))
    starSystem:add(CelestialComponents.Stability(context:get("stability") or Enums.Gen.StarSystem.Stability.Stable))

    -- Set position: a galaxy system's own place in the galaxy (light years), else one drawn
    local systemPosition = context:get("galaxyPosition")
    if systemPosition then
        local ly = self.scaleConfig:toGameUnits(self.scaleConfig.units.LIGHT_YEAR_TO_METERS, "starSystem")
        systemPosition = Position(systemPosition.x * ly, systemPosition.y * ly, systemPosition.z * ly)
    else
        systemPosition = PositionCalculator.universePosition(
            ssRNG,
            self.scaleConfig.universe.distributionType,
            self.scaleConfig.universe.radius,
            self.scaleConfig.universe.gridSpacing,
            self.scaleConfig.universe.gridJitter,
            systemIndex
        )
    end
    starSystem:get(PhysicsComponents.Transform):setPos(systemPosition)
    context:set("parentPosition", systemPosition)

    -- Generate stars
    for i = 1, starCount do
        context:set("starIndex", i)
        local star = self:_generateStar(ssRNG, cfg, context)
        if star then
            Registry:attachEntity(starSystem, star)
        end
    end

    -- Generate planets
    local planetCount = RuleEvaluator.evaluate(ssRNG, cfg.planets.count, context)
    context:set("planetCount", planetCount)
    local orbits = self:_calculateOrbits(ssRNG, cfg.planets.aspects.orbitRadius, planetCount)
    for i = 1, planetCount do
        context:set("orbitRadius", orbits[i])
        local planet = self:_generatePlanet(ssRNG, cfg, context)
        if planet then
            Registry:attachEntity(starSystem, planet)
        end
    end

    -- Generate asteroid belt (star-system orbiting, separate from planet rings)
    local hasAsteroidBelt = RuleEvaluator.evaluate(ssRNG, cfg.asteroidBelts.count, context)
    -- Lua treats 0 as truthy - a Fixed(0) count must mean "no belt"
    if hasAsteroidBelt and hasAsteroidBelt ~= 0 then
        local belt = self:_generateAsteroidBelt(ssRNG, cfg, context)
        if belt then
            Registry:attachEntity(starSystem, belt)
        end
    end

    -- The system's economy: planned from a seed of its own, drawn last, so that it leaves the bodies'
    -- draws as they were. The spawner builds it into a scene (SpawnerSystem:populate).
    local EconomyPlanner = require("Modules.Spawning.Managers.EconomyPlanner")
    local layout = EconomyPlanner.plan(cfg.economy, ssRNG:get31(), planetCount or 0, context)
    if layout then starSystem:add(require("Modules.Spawning.Components").EconomyLayout(layout)) end

    self:_applyOverrides(ssRNG, starSystem, cfg.overrides and cfg.overrides.starSystem)
    return starSystem
end

--- Calculate orbital radii for planets
---@param rng RNG
---@param rule table
---@param count number
---@return table
function UniverseManager:_calculateOrbits(rng, rule, count)
    local orbits = {}
    local min = rule.min or 0.7
    local max = rule.max or 4.0
    for i = 1, count do
        local t = (i - 1) / math.max(1, count - 1)
        local radius = math.exp(math.log(min) + (math.log(max) - math.log(min)) * t)
        table.insert(orbits, radius)
    end
    table.sort(orbits)
    return orbits
end

--- Compute gravity and mass for a celestial body
---@param size number Earth radii
---@param density number kg/m^3
---@return number, number
local function computeGravity(size, density)
    local G = 6.67430e-11
    local earthRadius = 6.371e6
    local radius = size * earthRadius
    local mass = density * (4 / 3) * math.pi * radius ^ 3
    local gravity = (G * mass) / (radius ^ 2) / 9.81
    return math.max(0.05, math.min(5.0, gravity)), mass
end

--- Compute rotation period
---@param basePeriod number hours: the body's day before its size and orbit stretch it
---@param size number
---@param orbitRadius number
---@return number
local function computeRotationPeriod(basePeriod, size, orbitRadius)
    return math.max(8, math.min(100, basePeriod / math.max(1.0, size) * (1 + orbitRadius * 0.1)))
end

-- The orbit's angles in degrees, each its own for every body: from the ruleset's aspect, else anywhere
-- round the orbit. In this order, so a seed gives the same orbits.
local ORBIT_ANGLES = { "longitudeOfAscendingNode", "argumentOfPeriapsis", "meanAnomaly" }

---Sets the body's own orbit into `context`: its angles (`ORBIT_ANGLES`), its inclination and its
---eccentricity, each from the ruleset's aspect for `bodyKind` when it has one, else drawn within the
---bounds given (degrees, and an eccentricity range).
---@param rng RNG
---@param cfg table The ruleset
---@param context GenerationContext
---@param bodyKind "planet"|"moon"
---@param inclination { [1]: number, [2]: number } Degrees, when the ruleset has no inclination aspect
---@param eccentricity { [1]: number, [2]: number } When the ruleset has no eccentricity aspect
local function resolveOrbitalParams(rng, cfg, context, bodyKind, inclination, eccentricity)
    local aspects = bodyKind == "moon" and cfg.moons.aspects or cfg.planets.aspects
    local function aspect(key)
        return aspects[key] and RuleEvaluator.evaluate(rng, aspects[key], context, bodyKind .. ".aspects." .. key) or nil
    end
    for _, key in ipairs(ORBIT_ANGLES) do
        context:set(key, aspect(key) or rng:getUniformRange(0, 360))
    end
    context:set("inclination", aspect("inclination") or rng:getUniformRange(inclination[1], inclination[2]))
    context:set("eccentricity", aspect("eccentricity") or rng:getUniformRange(eccentricity[1], eccentricity[2]))
end

---Where a body is on the orbit `resolveOrbitalParams` put in `context`, relative to its parent, and
---that orbit's elements (`OrbitComponent:setElements`), so the body moves on along the orbit it was
---placed on.
---@param context GenerationContext
---@param semiMajorAxis gameunit
---@return Position offset
---@return table elements
local function orbitPlace(context, semiMajorAxis)
    local elements = PositionCalculator.elements(context:get("eccentricity"), context:get("inclination"),
        context:get("longitudeOfAscendingNode"), context:get("argumentOfPeriapsis"), context:get("meanAnomaly"))
    return PositionCalculator.orbitalPosition(semiMajorAxis, elements), elements
end

--- A body's equilibrium temperature (K): the starlight it takes in, given back as heat over its
--- whole surface (no greenhouse warming).
---@param starLuminosity number in suns
---@param orbitRadius number AU
---@param albedo number the share of the light it reflects
---@return number
local function computeTemperature(starLuminosity, orbitRadius, albedo)
    local sigma = 5.6704e-8
    local flux = 1361 * starLuminosity / math.max(1e-4, orbitRadius * orbitRadius) -- W/m^2
    local temp = ((1 - albedo) * flux / (4 * sigma)) ^ 0.25
    return math.max(20, math.min(3000, temp))
end

--- Attach a spatial zone to an entity
---@param parent Entity
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@param bodyKind string
local function attachZone(self, parent, rng, cfg, context, bodyKind)
    local zone = SpatialEntities.Zone()
    if not zone then return end
    zone:get(SpatialComponents.Shape):setShape(Enums.ZoneShape.Sphere)
    local radiusRule = bodyKind == "planet" and cfg.planetZoneRadius
        or bodyKind == "moon" and cfg.moonZoneRadius
        or cfg.starZoneRadius
    local zoneRadiusReal = RuleEvaluator.evaluate(rng, radiusRule, context) or 1.0
    local zoneRadiusGame = self.scaleConfig:toGameUnits(zoneRadiusReal, "zone")
    zone:get(SpatialComponents.Shape):setRadius(zoneRadiusGame)
    Registry:attachEntity(parent, zone)
end

--- Generate a star
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function UniverseManager:_generateStar(rng, cfg, context)
    local starSeed = rng:get64()
    local star = CelestialEntities.Star(starSeed)
    if not star then
        Log.Error("Failed to create Star")
        return nil
    end

    local starRNG = RNG.Create(starSeed)
    if not starRNG then
        Log.Error("Failed to create RNG for Star")
        return nil
    end

    -- Its type (the ruleset's rule), then its body by its type's rules: its temperature, radius and
    -- mass; its luminosity follows from its radius and temperature.
    local starType = RuleEvaluator.evaluate(starRNG, cfg.stars.aspects.type, context, "stars.aspects.type")
        or Enums.Gen.StarTypes.G
    -- The first system's first star: its primary, as the galaxy knows it (`StarLook.primary`).
    local primary = context:get("starIndex") == 1 and context:get("systemIndex") == 1 and self.primary
    if primary then starType = primary.type end
    context:set("starType", starType)
    local body = StarLook.body(cfg, starType)
    local label = "stars.bodies." .. tostring(starType)
    local function draw(key, default)
        local v = body[key] and RuleEvaluator.evaluate(starRNG, body[key], context, label .. "." .. key)
        if v == nil then return default end
        return v
    end
    local kelvin, radius, mass = draw("temperature", 5772), draw("radius", 1), draw("mass", 1)
    if primary then kelvin = primary.temperature end
    -- R^2 T^4, unless its type's body has a luminosity of its own (a neutron star's, a black hole's).
    local luminosity = body.luminosity and draw("luminosity", nil) or StarLook.luminosity(radius, kelvin)
    context:set("starTemperature", kelvin)
    context:set("starRadius", radius)
    context:set("starMass", mass)
    context:set("luminosity", luminosity)
    -- A ruleset may leave the star's place out: the system's centre.
    local position = RuleEvaluator.evaluateOr(starRNG, cfg.stars.aspects.position, context,
        "stars.aspects.position", Position(0, 0, 0))
    context:set("position", position)

    star:add(CoreComponents.Type(starType))
    star:add(CelestialComponents.Luminosity(luminosity))
    star:add(CelestialComponents.Temperature(kelvin))
    star:get(PhysicsComponents.Mass):setMass(mass)
    -- Its look, with an RNG of its own: its look's rules move nothing else.
    star:add(CelestialComponents.Gen.Star(StarLook.draw(RNG.Create(starSeed + 1), body.look or {}, context, kelvin,
        label .. ".look")))

    -- The star's place off the system's centre is in AU, as the orbits are (a binary's or trinary's
    -- stars close round the centre, the planets farther out).
    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local offset = context:get("position")
    local au = self.scaleConfig:auToGameUnits(1, "starSystem")
    local absPos = Position(parentPos.x + offset.x * au, parentPos.y + offset.y * au, parentPos.z + offset.z * au)
    star:get(PhysicsComponents.Transform):setPos(absPos)
    star:get(PhysicsComponents.Transform):setScale(self.scaleConfig:solarRadiiToGameUnits(radius, "star"))

    attachZone(self, star, starRNG, cfg, context, "star")
    return star
end

--- Generate a planet
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function UniverseManager:_generatePlanet(rng, cfg, context)
    local pSeed = rng:get64()
    local planet = CelestialEntities.Planet(pSeed)
    if not planet then
        Log.Error("Failed to create Planet")
        return nil
    end

    local pRNG = RNG.Create(pSeed)
    if not pRNG then
        Log.Error("Failed to create RNG for Planet")
        return nil
    end

    local orbitRadius = context:get("orbitRadius") or 1.0
    local starLuminosity = context:get("luminosity") or 1.0
    -- The starlight it gets, Earth's 1: where its type's rules place it (hot, temperate, past the frost line).
    context:set("insolation", starLuminosity / math.max(0.01, orbitRadius * orbitRadius))
    local planetType = RuleEvaluator.evaluate(pRNG, cfg.planets.aspects.type, context, "planets.aspects.type") or Enums.Gen.PlanetTypes.Rocky
    context:set("planetType", planetType)

    -- Its body, by its type's rules.
    local body = PlanetLook.body(cfg, planetType)
    local label = "planets.bodies." .. tostring(planetType)
    local function draw(key, default)
        local v = body[key] and RuleEvaluator.evaluate(pRNG, body[key], context, label .. "." .. key)
        if v == nil then return default end
        return v
    end
    local size = draw("size", 1.0)
    context:set("planetSize", size)
    local density, albedo, day = draw("density", 5500), draw("albedo", 0.3), draw("day", 24)

    local gravity, _ = computeGravity(size, density)
    context:set("gravity", gravity)
    local period = computeRotationPeriod(day, size, orbitRadius)
    context:set("rotationPeriod", period)

    -- Without the ruleset's aspects, the system's stability bounds the orbit's tilt and stretch.
    local stability = context:get("stability") or Enums.Gen.StarSystem.Stability.Stable
    local ecc = stability == Enums.Gen.StarSystem.Stability.Stable and 0.01 + orbitRadius * 0.005
        or stability == Enums.Gen.StarSystem.Stability.Unstable and 0.05 + orbitRadius * 0.01
        or 0.1 + orbitRadius * 0.02
    local maxInc = stability == Enums.Gen.StarSystem.Stability.Stable and 3.0
        or stability == Enums.Gen.StarSystem.Stability.Unstable and 8.0
        or 15.0
    resolveOrbitalParams(pRNG, cfg, context, "planet", { 0, maxInc }, { 0, math.min(0.2, ecc) })

    local temp = computeTemperature(starLuminosity, orbitRadius, albedo)
    context:set("temperature", temp)

    local orbitalRadiusGame = self.scaleConfig:auToGameUnits(orbitRadius, "starSystem")
    local planetRelPos, planetElements = orbitPlace(context, orbitalRadiusGame)
    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local planetAbsPos = Position(parentPos.x + planetRelPos.x, parentPos.y + planetRelPos.y, parentPos.z + planetRelPos.z)

    planet:add(CoreComponents.Type(planetType))
    planet:add(SpatialComponents.Orbit(orbitalRadiusGame))
    planet:get(SpatialComponents.Orbit):setElements(planetElements)
    planet:add(CelestialComponents.Temperature(temp))
    local planetScaleGame = self.scaleConfig:earthRadiiToGameUnits(size, "planet")
    planet:get(PhysicsComponents.Transform):setScale(planetScaleGame)
    planet:get(PhysicsComponents.Transform):setPos(planetAbsPos)
    context:set("planetScale", planetScaleGame)
    planet:add(CelestialComponents.Gravity(gravity))
    planet:add(CelestialComponents.RotationPeriod(period))
    planet:add(CelestialComponents.Eccentricity(context:get("eccentricity")))
    planet:add(SpatialComponents.Inclination(context:get("inclination")))

    -- Tidal locking: planets within ~0.3 AU are tidally locked to their star
    local tidallyLocked = orbitRadius < 0.3
    if tidallyLocked then
        planet:add(CelestialComponents.TidalLock(true))
        -- Tidally locked planets have extremely long "rotation" (same as orbital period)
        -- Override rotation period to match orbital period
        planet:get(CelestialComponents.RotationPeriod):setRotationPeriod(
            365.25 * 24 * math.sqrt(orbitRadius ^ 3)  -- Kepler period in hours
        )
    end

    if draw("magnetic", false) then
        planet:add(CelestialComponents.MagneticField())
    end
    -- Close in, a small world's air is stripped by its star (a giant keeps its own). A ruleset's
    -- own atmosphere aspect decides for every type (a showcase's planet always has one).
    local hasAtmosphere
    if cfg.planets.aspects.atmosphere then
        hasAtmosphere = RuleEvaluator.evaluate(pRNG, cfg.planets.aspects.atmosphere, context, "planets.aspects.atmosphere")
    else
        hasAtmosphere = draw("atmosphere", false)
    end
    if hasAtmosphere and orbitRadius < 0.2 and size < 3 then
        hasAtmosphere = false
    end
    if hasAtmosphere then
        planet:add(CelestialComponents.Atmosphere())
    end

    -- Its look, by its type's look rules, with an RNG of its own (a look's rules can change
    -- without moving the rest of the system). A world without air has no sky and no clouds.
    local look = PlanetLook.draw(RNG.Create(pSeed + 1), body.look or {}, context, label .. ".look")
    if not hasAtmosphere then PlanetLook.withoutAir(look) end
    planet:add(CelestialComponents.Gen.Planet(look))

    attachZone(self, planet, pRNG, cfg, context, "planet")

    local asteroidRingType = RuleEvaluator.evaluate(pRNG, cfg.asteroidRings.aspects.type, context, "asteroidRings.aspects.type")
    if asteroidRingType and asteroidRingType ~= Enums.Gen.AsteroidRingTypes.None then
        -- Set parent position to planet for ring placement
        local savedParentPos = context:get("parentPosition")
        context:set("parentPosition", planetAbsPos)
        local ring = self:_generateAsteroidRing(pRNG, cfg, context)
        context:set("parentPosition", savedParentPos) -- restore
        if ring then
            Registry:attachEntity(planet, ring)
        end
    end

    local moonCount = RuleEvaluator.evaluate(pRNG, cfg.moons.count, context) or 0
    for i = 1, moonCount do
        local moonContext = GenerationContext()
        moonContext:set("parentPosition", planetAbsPos)
        moonContext:set("planetType", planetType)
        moonContext:set("planetSize", size)
        moonContext:set("gravity", gravity)
        moonContext:set("rotationPeriod", period)
        moonContext:set("temperature", temp)

        local moon = self:_generateMoon(pRNG, cfg, moonContext)
        if moon then
            Registry:attachEntity(planet, moon)
        end
    end

    self:_applyOverrides(pRNG, planet, cfg.overrides and cfg.overrides.planet)
    return planet
end

--- Generate a moon
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function UniverseManager:_generateMoon(rng, cfg, context)
    local mSeed = rng:get64()
    local moon = CelestialEntities.Moon(mSeed)
    if not moon then
        Log.Error("Failed to create Moon")
        return nil
    end

    local mRNG = RNG.Create(mSeed)
    if not mRNG then
        Log.Error("Failed to create RNG for Moon")
        return nil
    end

    local planetType = context:get("planetType")
    local planetSize = context:get("planetSize")
    local planetGravity = context:get("gravity")
    local planetRotation = context:get("rotationPeriod")
    local parentPos = context:get("parentPosition")

    local moonOrbitRadius, err = RuleEvaluator.evaluate(mRNG, cfg.moons.aspects.orbitalRadius, context, "moons.aspects.orbitalRadius")
    if not moonOrbitRadius then
        Log.Error("Missing or invalid moon orbitalRadius rule: %s", err or "Rule is nil")
        return nil
    end
    context:set("orbitRadius", moonOrbitRadius)

    -- Its type, by its planet's (the ruleset's rule), and its body, by its type's rules.
    local moonType = cfg.moons.aspects.type
        and RuleEvaluator.evaluate(mRNG, cfg.moons.aspects.type, context, "moons.aspects.type")
        or Enums.Gen.MoonTypes.Rocky
    context:set("moonType", moonType)
    local body = PlanetLook.moonBody(cfg, moonType)
    local label = "moons.bodies." .. tostring(moonType)
    local function draw(key, default)
        local v = body[key] and RuleEvaluator.evaluate(mRNG, body[key], context, label .. "." .. key)
        if v == nil then return default end
        return v
    end
    local size = draw("size", 0.1)
    context:set("moonSize", size)
    local hasAir = draw("atmosphere", false)

    context:set("gravity", planetGravity)
    context:set("rotationPeriod", planetRotation)
    resolveOrbitalParams(mRNG, cfg, context, "moon", { 0, 5 }, { 0, 0.05 })

    local orbitalRadiusGame = self.scaleConfig:kmToGameUnits(moonOrbitRadius, "moon")
    local moonRelPos, moonElements = orbitPlace(context, orbitalRadiusGame)
    local moonAbsPos = Position(parentPos.x + moonRelPos.x, parentPos.y + moonRelPos.y, parentPos.z + moonRelPos.z)

    moon:add(CoreComponents.Type(moonType))
    moon:get(PhysicsComponents.Transform):setScale(self.scaleConfig:earthRadiiToGameUnits(size, "moon"))
    moon:get(PhysicsComponents.Transform):setPos(moonAbsPos)
    moon:add(SpatialComponents.Orbit(orbitalRadiusGame))
    moon:get(SpatialComponents.Orbit):setElements(moonElements)
    moon:add(SpatialComponents.Inclination(context:get("inclination")))
    moon:add(CelestialComponents.Gravity(planetGravity))
    moon:add(CelestialComponents.RotationPeriod(planetRotation))
    moon:add(CelestialComponents.Temperature(context:get("temperature") or 150))
    if context:get("magneticField") then
        moon:add(CelestialComponents.MagneticField())
    end

    -- Its look, with an RNG of its own: its look's rules move nothing else.
    local look = PlanetLook.draw(RNG.Create(mSeed + 1), body.look or {}, context, label .. ".look")
    if not hasAir then PlanetLook.withoutAir(look) end
    moon:add(CelestialComponents.Gen.Moon(look))

    attachZone(self, moon, mRNG, cfg, context, "moon")
    return moon
end

--- Generate an asteroid belt
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function UniverseManager:_generateAsteroidBelt(rng, cfg, context)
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
    local beltOffset = self.scaleConfig:auToGameUnits(beltOrbitRadius, "starSystem")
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
    local beltWidthGame = math.min(self.scaleConfig:auToGameUnits(widthAU, "starSystem"), beltOffset * 0.2)
    belt:add(SpatialComponents.Width(beltWidthGame))
    belt:add(SpatialComponents.Inclination(inclination))

    return belt
end

--- Generate an asteroid ring
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@return Entity|nil
function UniverseManager:_generateAsteroidRing(rng, cfg, context)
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
    local ringWidthGame = math.min(self.scaleConfig:auToGameUnits(widthAU, "planet"), ringRadius * 0.5)
    ring:add(SpatialComponents.Width(ringWidthGame))
    ring:add(SpatialComponents.Inclination(ringInclination))

    return ring
end

return UniverseManager()
