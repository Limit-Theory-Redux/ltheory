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
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")

---@class (exact) UniverseManager
---@field profiler QuickProfiler
---@field rulesets table<string, Ruleset>
---@field scaleConfig UniverseScaleConfig
---@overload fun(): UniverseManager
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
    RulesetValidator.validate(ruleset)
    self.rulesets[name] = ruleset
    ruleset.name = name
end

--- Create a universe with the specified ruleset and seed
---@param ruleset string|Ruleset
---@param seed GameSeed|number|nil
---@return Entity|nil
function UniverseManager:createUniverse(ruleset, seed)
    --self.profiler:start()
    local cfg = self:_resolveRuleset(ruleset)
    local universeSeed = seed or cfg.seed
    if not universeSeed then
        Log.Error("No seed provided for universe generation")
        return nil
    end

    local rng = RNG.Create(universeSeed --[[@as integer]])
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

    local context = GenerationContext() --[[@as GenerationContext]]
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
---@param overrides { type: string, position?: Position, components?: table<string, number|string|boolean|Position> }[]|nil
function UniverseManager:_applyOverrides(rng, parent, overrides)
    if not overrides or not parent then return end
    for _, def in ipairs(overrides) do
        local entity = CelestialEntities[def.type](rng:get64())
        if not entity then
            Log.Error("Failed to create entity of type %s", def.type)
            return
        end
        if def.position then
            entity:get(PhysicsComponents.Transform):setPos(def.position)
        end
        for compName, value in pairs(def.components or {}) do
            local component = CoreComponents[compName] or SpatialComponents[compName] or CelestialComponents[compName]
            if component then
                local compCtor = component --[[@as fun(val: unknown): Component]]
                entity:add(compCtor(value))
            else
                Log.Warn("Unknown component %s for entity %s", compName, def.type)
            end
        end
        Registry:attachEntity(parent, entity)
    end
end

--- Generate a star system
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@param systemIndex number
---@return Entity|nil
function UniverseManager:_generateStarSystem(rng, cfg, context, systemIndex)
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

    -- Set position
    local systemPosition = PositionCalculator.universePosition(
        ssRNG,
        self.scaleConfig.universe.distributionType,
        self.scaleConfig.universe.radius,
        self.scaleConfig.universe.gridSpacing,
        self.scaleConfig.universe.gridJitter,
        systemIndex
    )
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
    local planetCount = (RuleEvaluator.evaluate(ssRNG, cfg.planets.count, context) --[[@as integer|nil]]) or 0
    context:set("planetCount", planetCount)
    local orbits = self:_calculateOrbits(ssRNG, cfg.planets.aspects.orbitRadius, planetCount)
    for i = 1, planetCount do
        context:set("orbitRadius", orbits[i])
        context:set("planetIndex", i)
        local planet = self:_generatePlanet(ssRNG, cfg, context)
        if planet then
            Registry:attachEntity(starSystem, planet)
        end
    end
    context:set("planetIndex", nil)

    -- Asteroid belts (around the star, apart from the planets' rings). The
    -- count rule may give a number or a yes/no (a Chance rule); Lua treats 0
    -- as truthy, so a Fixed(0) must mean none.
    local beltCount = RuleEvaluator.evaluate(ssRNG, cfg.asteroidBelts.count, context)
    if beltCount == true then beltCount = 1 elseif not beltCount or beltCount == false then beltCount = 0 end
    beltCount = math.floor(tonumber(beltCount) or 0)
    -- Each in its own gap between planet orbits, clear of both
    local gaps = self:_beltGaps(orbits)
    for _ = 1, beltCount do
        local gap = table.remove(gaps, #gaps > 0 and ssRNG:getInt(1, #gaps) or 1)
        if gap then
            context:set("beltGapOrbit", gap.orbit)
            context:set("beltGapWidth", gap.width)
        else
            context:set("beltGapOrbit", nil)
            context:set("beltGapWidth", nil)
        end
        local belt = self:_generateAsteroidBelt(ssRNG, cfg, context)
        if belt then
            Registry:attachEntity(starSystem, belt)
        end
    end
    context:set("beltGapOrbit", nil)
    context:set("beltGapWidth", nil)

    self:_applyOverrides(ssRNG, starSystem, cfg.overrides and cfg.overrides.starSystem)
    return starSystem
end

--- Where belts can go: between two planets whose orbits are far enough apart
--- (the outer at least 1.6 times the inner), and beyond the outermost. Each
--- gap is `{ orbit, width }` in AU: its middle (geometric) and how wide a
--- belt may be there without reaching either planet.
---@param orbits number[] the planets' orbits, ascending
---@return { orbit: number, width: number }[]
function UniverseManager:_beltGaps(orbits)
    ---@type { orbit: number, width: number }[]
    local gaps = {}
    for i = 1, #orbits - 1 do
        local inner, outer = orbits[i], orbits[i + 1]
        if outer >= inner * 1.6 then
            gaps[#gaps + 1] = { orbit = math.sqrt(inner * outer), width = (outer - inner) * 0.35 }
        end
    end
    local last = orbits[#orbits]
    if last then
        gaps[#gaps + 1] = { orbit = last * 1.6, width = last * 0.35 }
    else
        gaps[#gaps + 1] = { orbit = 2.7, width = 1.0 }
    end
    return gaps
end

--- Calculate orbital radii for planets
---@param _rng RNG
---@param rule { min?: number, max?: number }
---@param count number
---@return number[]
function UniverseManager:_calculateOrbits(_rng, rule, count)
    ---@type number[]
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

--- What each planet type is made of: density (kg/m3), albedo, its day
--- (base hours), whether it keeps a magnetic field (above a size, in Earth
--- radii; nil never), and its size range (Earth radii; nil: by orbit, below).
local PT = Enums.Gen.PlanetTypes
---@type table<string, { density: number, albedo: number, day: number, field?: number, size?: number[], giant?: boolean }>
local PLANET_PHYSICS = {
    [PT.Rocky]    = { density = 5500, albedo = 0.3,  day = 24, field = 0.5 },
    [PT.Desert]   = { density = 5500, albedo = 0.3,  day = 24 },
    [PT.Icy]      = { density = 2000, albedo = 0.6,  day = 50, field = 0.3 },
    [PT.GasGiant] = { density = 1300, albedo = 0.5,  day = 10, field = 0 },
    [PT.Lava]     = { density = 5500, albedo = 0.1,  day = 24, field = 0.8, size = { 0.4, 1.4 } },
    [PT.Ocean]    = { density = 4000, albedo = 0.25, day = 24, field = 0.5, size = { 0.8, 2.0 } },
    [PT.Barren]   = { density = 5000, albedo = 0.12, day = 60,              size = { 0.3, 1.0 } },
    [PT.Toxic]    = { density = 5200, albedo = 0.75, day = 90,              size = { 0.7, 1.4 } },
    [PT.IceGiant] = { density = 1600, albedo = 0.3,  day = 16, field = 0,   size = { 3.5, 5.0 } },
    -- Inflated by its star's heat: bigger than a Jupiter, and as dark as soot
    [PT.HotJupiter] = { density = 600, albedo = 0.05, day = 10, field = 0, size = { 9.0, 14.0 }, giant = true },
    -- A giant's girth on a Neptune's mass
    [PT.SuperPuff]  = { density = 100, albedo = 0.4,  day = 12, field = 0, size = { 6.0, 9.0 }, giant = true },
    [PT.Eyeball]    = { density = 5300, albedo = 0.3, day = 24, field = 0.8, size = { 0.8, 1.6 } },
    [PT.Iron]       = { density = 8000, albedo = 0.15, day = 60, field = 0.3, size = { 0.3, 0.9 } },
    [PT.Methane]    = { density = 1900, albedo = 0.22, day = 70,             size = { 0.4, 1.0 } },
    [PT.Carbon]     = { density = 6000, albedo = 0.05, day = 20, field = 0.6, size = { 1.2, 2.2 } },
    [PT.Hycean]     = { density = 2500, albedo = 0.3, day = 20, field = 0.8, size = { 1.6, 2.6 } },
    [PT.Shattered]  = { density = 6500, albedo = 0.1, day = 30,              size = { 0.6, 1.3 } },
    [PT.Crystal]    = { density = 4500, albedo = 0.55, day = 30, field = 0.7, size = { 0.7, 1.5 } },
    [PT.Living]     = { density = 5200, albedo = 0.2, day = 26, field = 0.5, size = { 0.9, 1.5 } },
    [PT.Ecumenopolis] = { density = 5400, albedo = 0.25, day = 24, field = 0.5, size = { 0.9, 1.3 } },
}

--- Compute gravity and mass for a celestial body
---@param size number
---@param bodyType string
---@return number, number
local function computeGravity(size, bodyType)
    local G = 6.67430e-11
    local earthRadius = 6.371e6
    local radius = size * earthRadius
    local density = (PLANET_PHYSICS[bodyType] or PLANET_PHYSICS[PT.Rocky]).density
    local mass = density * (4 / 3) * math.pi * radius ^ 3
    local gravity = (G * mass) / (radius ^ 2) / 9.81
    return math.max(0.05, math.min(5.0, gravity)), mass
end

--- Compute rotation period
---@param bodyType string
---@param size number
---@param orbitRadius number
---@return number
local function computeRotationPeriod(bodyType, size, orbitRadius)
    local basePeriod = (PLANET_PHYSICS[bodyType] or PLANET_PHYSICS[PT.Rocky]).day
    return math.max(8, math.min(100, basePeriod / math.max(1.0, size) * (1 + orbitRadius * 0.1)))
end

--- Resolve orbital parameters
---@param rng RNG
---@param cfg Ruleset
---@param context GenerationContext
---@param bodyKind string
local function resolveOrbitalParams(rng, cfg, context, bodyKind)
    local aspects = bodyKind == "moon" and cfg.moons.aspects or cfg.planets.aspects
    local params = {
        longitudeOfAscendingNode = rng:getUniformRange(0, 360),
        argumentOfPeriapsis = rng:getUniformRange(0, 360),
        meanAnomaly = rng:getUniformRange(0, 360),
    }
    for key, default in pairs(params) do
        local val = aspects and aspects[key] and RuleEvaluator.evaluate(rng, aspects[key], context, bodyKind .. ".aspects." .. key)
        context:set(key, val or default)
    end
end

--- Compute temperature
---@param starLuminosity number
---@param orbitRadius number
---@param planetType string
---@return number
local function computeTemperature(starLuminosity, orbitRadius, planetType)
    local sigma = 5.6704e-8
    local AU = 1.496e11
    local distance = orbitRadius * AU
    local albedo = (PLANET_PHYSICS[planetType] or PLANET_PHYSICS[PT.Rocky]).albedo
    local solarConstant = 1361
    local luminosityFactor = starLuminosity * solarConstant
    local temp = ((1 - albedo) * luminosityFactor / (16 * math.pi * sigma * (distance ^ 2))) ^ 0.25
    return math.max(100, math.min(500, temp))
end

--- Determine if a body has a magnetic field
---@param bodyType string
---@param size number
---@return boolean
local function hasMagneticField(bodyType, size)
    local above = (PLANET_PHYSICS[bodyType] or {}).field
    return above ~= nil and size > above
end

--- Attach a spatial zone to an entity
---@param self UniverseManager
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
    local zoneRadiusReal = (RuleEvaluator.evaluate(rng, radiusRule, context) --[[@as number|nil]]) or 1.0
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

    local aspects = {
        { key = "starType",   rule = cfg.stars.aspects.type,       label = "stars.aspects.type",      default = Enums.Gen.StarTypes.MainSequence },
        { key = "starMass",   rule = cfg.stars.aspects.mass,       label = "stars.aspects.mass",      default = 1.0 },
        { key = "luminosity", rule = cfg.stars.aspects.luminosity, label = "stars.aspects.luminosity", default = 1.0 },
        { key = "position",   rule = cfg.stars.aspects.position,   label = "stars.aspects.position",  default = Position(0, 0, 0) }
    }

    for _, aspect in ipairs(aspects) do
        local val = RuleEvaluator.evaluate(starRNG, aspect.rule, context, aspect.label) or aspect.default
        context:set(aspect.key, val)
    end

    star:add(CoreComponents.Type(context:get("starType")))
    star:add(CelestialComponents.Luminosity(context:get("luminosity") or 1.0))
    local starMass = context:get("starMass") or 1.0
    star:get(PhysicsComponents.Mass):setMass(starMass)

    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local starRelPos = context:get("position") or Position(0, 0, 0)
    local absPos = Position(
        parentPos.x + starRelPos.x,
        parentPos.y + starRelPos.y,
        parentPos.z + starRelPos.z
    )
    star:get(PhysicsComponents.Transform):setPos(absPos)
    star:get(PhysicsComponents.Transform):setScale(self.scaleConfig:getStarRadius(starMass))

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

    ---@type number
    local orbitRadius = context:get("orbitRadius") or 1.0
    local planetType = (RuleEvaluator.evaluate(pRNG, cfg.planets.aspects.type, context, "planets.aspects.type") --[[@as string|nil]]) or Enums.Gen.PlanetTypes.Rocky
    context:set("planetType", planetType)

    ---@type number
    local size
    if planetType == Enums.Gen.PlanetTypes.Rocky or planetType == Enums.Gen.PlanetTypes.Desert then
        size = math.min(2.0, math.max(0.5, (0.5 + orbitRadius * 0.3) * pRNG:getUniformRange(0.8, 1.2)))
    elseif planetType == Enums.Gen.PlanetTypes.Icy then
        size = math.min(5.0, math.max(1.0, (1.0 + orbitRadius * 0.5) * pRNG:getUniformRange(0.8, 1.3)))
    elseif planetType == Enums.Gen.PlanetTypes.GasGiant then
        size = math.min(10.0, math.max(5.0, (6.0 + orbitRadius * 0.3) * pRNG:getUniformRange(0.85, 1.15)))
    elseif PLANET_PHYSICS[planetType] and PLANET_PHYSICS[planetType].size then
        local range = PLANET_PHYSICS[planetType].size
        if range then
            size = pRNG:getUniformRange(range[1], range[2])
        else
            size = 1.0
        end
    else
        size = 1.0
    end
    context:set("planetSize", size)

    local gravity, _ = computeGravity(size, planetType)
    context:set("gravity", gravity)
    local period = computeRotationPeriod(planetType, size, orbitRadius)
    context:set("rotationPeriod", period)

    local stability = context:get("stability") or Enums.Gen.StarSystem.Stability.Stable
    local ecc = stability == Enums.Gen.StarSystem.Stability.Stable and 0.01 + orbitRadius * 0.005
        or stability == Enums.Gen.StarSystem.Stability.Unstable and 0.05 + orbitRadius * 0.01
        or 0.1 + orbitRadius * 0.02
    context:set("eccentricity", math.min(0.2, math.max(0.0, ecc)))

    local inc = stability == Enums.Gen.StarSystem.Stability.Stable and 0.0
        or stability == Enums.Gen.StarSystem.Stability.Unstable and 5.0
        or 10.0
    context:set("inclination", math.min(10.0, math.max(0.0, inc)))

    resolveOrbitalParams(pRNG, cfg, context, "planet")

    local starLuminosity = context:get("luminosity") or 1.0
    local temp = computeTemperature(starLuminosity, orbitRadius, planetType)
    context:set("temperature", temp)

    local orbitalRadiusGame = self.scaleConfig:auToGameUnits(orbitRadius, "starSystem")
    local planetRelPos = PositionCalculator.orbitalPosition(
        orbitalRadiusGame,
        context:get("eccentricity") or 0,
        context:get("inclination") or 0,
        context:get("longitudeOfAscendingNode") or 0,
        context:get("argumentOfPeriapsis") or 0,
        context:get("meanAnomaly") or 0
    )
    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local planetAbsPos = Position(parentPos.x + planetRelPos.x, parentPos.y + planetRelPos.y, parentPos.z + planetRelPos.z)

    planet:add(CoreComponents.Type(planetType))
    planet:add(SpatialComponents.Orbit(orbitalRadiusGame))
    planet:add(CelestialComponents.Temperature(temp))
    local planetScaleGame = self.scaleConfig:earthRadiiToGameUnits(size, "planet")
    planet:get(PhysicsComponents.Transform):setScale(planetScaleGame)
    planet:get(PhysicsComponents.Transform):setPos(planetAbsPos)
    context:set("planetScale", planetScaleGame)
    planet:add(CelestialComponents.Gravity(gravity))
    planet:add(CelestialComponents.RotationPeriod(period))
    planet:add(CelestialComponents.Eccentricity(context:get("eccentricity") or 0))
    planet:add(SpatialComponents.Inclination(context:get("inclination") or 0))

    -- Tidal locking: planets within ~0.3 AU are tidally locked to their star
    -- (and some kinds are by what they are, wherever they orbit)
    local tidallyLocked = orbitRadius < 0.3 or PlanetTables.alwaysLocked[planetType] == true
    if tidallyLocked then
        planet:add(CelestialComponents.TidalLock(true))
        -- Tidally locked planets have extremely long "rotation" (same as orbital period)
        -- Override rotation period to match orbital period
        planet:get(CelestialComponents.RotationPeriod):setRotationPeriod(
            365.25 * 24 * math.sqrt(orbitRadius ^ 3)  -- Kepler period in hours
        )
    end

    if hasMagneticField(planetType, size) then
        planet:add(CelestialComponents.MagneticField())
    end
    -- Close-in planets lose atmospheres (< 0.2 AU for rocky, always for desert)
    local hasAtmosphere = RuleEvaluator.evaluate(pRNG, cfg.planets.aspects.atmosphere, context, "planets.aspects.atmosphere")
    if hasAtmosphere and orbitRadius < 0.2 and not PlanetTables.keepsAir[planetType] then
        hasAtmosphere = false -- too close to star, atmosphere stripped
    end
    if hasAtmosphere then
        planet:add(CelestialComponents.Atmosphere())
    end

    attachZone(self, planet, pRNG, cfg, context, "planet")

    local asteroidRingType = RuleEvaluator.evaluate(pRNG, cfg.asteroidRings.aspects.type, context, "asteroidRings.aspects.type")
    if asteroidRingType and asteroidRingType ~= Enums.Gen.AsteroidRingTypes.None then
        -- The ring's own composition rule is ByType over this (parentKey
        -- "ringType"), so it has to be in the context before the ring is built
        context:set("ringType", asteroidRingType)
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
    for _ = 1, moonCount do
        local moonContext = GenerationContext() --[[@as GenerationContext]]
        moonContext:set("parentPosition", planetAbsPos)
        moonContext:set("eccentricity", context:get("eccentricity"))
        moonContext:set("inclination", context:get("inclination"))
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
    local planetGravity = context:get("gravity")
    local planetRotation = context:get("rotationPeriod")
    local parentPos = context:get("parentPosition")

    local moonOrbitRadius, err = RuleEvaluator.evaluate(mRNG, cfg.moons.aspects.orbitalRadius, context, "moons.aspects.orbitalRadius")
    if not moonOrbitRadius then
        Log.Error("Missing or invalid moon orbitalRadius rule: %s", err or "Rule is nil")
        return nil
    end
    context:set("orbitRadius", moonOrbitRadius)

    local giant = planetType == Enums.Gen.PlanetTypes.GasGiant
        or (PLANET_PHYSICS[planetType] and PLANET_PHYSICS[planetType].giant)
    local size = giant and mRNG:getUniformRange(0.1, 0.5)
        or planetType == Enums.Gen.PlanetTypes.Icy and mRNG:getUniformRange(0.05, 0.3)
        or mRNG:getUniformRange(0.05, 0.2)
    context:set("moonSize", size)

    context:set("gravity", planetGravity)
    context:set("rotationPeriod", planetRotation)
    context:set("inclination", context:get("inclination") or mRNG:getUniformRange(0, 5))
    context:set("eccentricity", context:get("eccentricity") or mRNG:getUniformRange(0, 0.05))
    resolveOrbitalParams(mRNG, cfg, context, "moon")

    local orbitalRadiusGame = self.scaleConfig:kmToGameUnits(moonOrbitRadius --[[@as number]], "moon")
    local moonRelPos = PositionCalculator.orbitalPosition(
        orbitalRadiusGame,
        context:get("eccentricity") or 0,
        context:get("inclination") or 0,
        context:get("longitudeOfAscendingNode") or 0,
        context:get("argumentOfPeriapsis") or 0,
        context:get("meanAnomaly") or 0
    )
    local pPos = parentPos or Position()
    local moonAbsPos = Position(pPos.x + moonRelPos.x, pPos.y + moonRelPos.y, pPos.z + moonRelPos.z)

    moon:add(CoreComponents.Type("Moon"))
    moon:get(PhysicsComponents.Transform):setScale(self.scaleConfig:earthRadiiToGameUnits(size, "moon"))
    moon:get(PhysicsComponents.Transform):setPos(moonAbsPos)
    moon:add(SpatialComponents.Orbit(orbitalRadiusGame))
    moon:add(SpatialComponents.Inclination(context:get("inclination") or 0))
    moon:add(CelestialComponents.Gravity(planetGravity or 1.0))
    moon:add(CelestialComponents.RotationPeriod(planetRotation or 24.0))
    moon:add(CelestialComponents.Temperature(context:get("temperature") or 150))
    if context:get("magneticField") then
        moon:add(CelestialComponents.MagneticField())
    end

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

    -- In the gap between planets the system left for it, if it did
    local beltOrbitRadius = context:get("beltGapOrbit")
        or (RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.orbitRadius, context, "asteroidBelts.aspects.orbitRadius") --[[@as number|nil]])
    if not beltOrbitRadius or beltOrbitRadius < 0.1 then
        beltOrbitRadius = 2.0 + bRNG:getUniform() * 8.0  -- 2-10 AU fallback
    end
    context:set("beltOrbit", beltOrbitRadius)

    local inclination = (RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.inclination, context, "asteroidBelts.aspects.inclination") --[[@as number|nil]]) or 0
    context:set("beltInclination", inclination)

    local density = (RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.density, context, "asteroidBelts.aspects.density") --[[@as number|nil]]) or 0.5
    context:set("beltDensity", density)

    -- The belt's type (rocky or icy) decides what it is made of: the
    -- composition rule is ByType over it (parentKey "beltType").
    local beltType = cfg.asteroidBelts.aspects.type
        and (RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.type, context, "asteroidBelts.aspects.type") --[[@as string|nil]])
        or Enums.Gen.AsteroidRingTypes.Rocky
    context:set("beltType", beltType)

    local composition = RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.composition, context, "asteroidBelts.aspects.composition") --[[@as RuleCompositionEntry[]|nil]]
    context:set("beltComposition", composition)

    local widthAU = (RuleEvaluator.evaluate(bRNG, cfg.asteroidBelts.aspects.width, context, "asteroidBelts.aspects.width") --[[@as number|nil]]) or 1.0
    -- No wider than its gap allows: it must not reach the planets either side
    local gapWidth = context:get("beltGapWidth")
    if gapWidth then widthAU = math.min(widthAU, gapWidth) end
    context:set("beltWidth", widthAU)

    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    local beltOffset = self.scaleConfig:auToGameUnits(beltOrbitRadius, "starSystem")
    local beltPos = Position(parentPos.x + beltOffset, parentPos.y, parentPos.z)
    belt:get(PhysicsComponents.Transform):setPos(beltPos)
    belt:add(SpatialComponents.Orbit(beltOffset))
    Log.Info("Asteroid belt: orbitAU=%.2f, offset=%.0f, pos=(%.0f, %.0f, %.0f)",
        beltOrbitRadius, beltOffset, beltPos.x, beltPos.y, beltPos.z)
    belt:add(CoreComponents.Type(beltType))
    belt:add(CelestialComponents.Composition(composition))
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

    local density = (RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.density, context, "asteroidRings.aspects.density") --[[@as number|nil]]) or 0.5
    context:set("ringDensity", density)

    local ringType = context:get("ringType") or Enums.Gen.AsteroidRingTypes.Rocky
    local composition = RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.composition, context, "asteroidRings.aspects.composition") --[[@as RuleCompositionEntry[]|nil]]
    context:set("ringComposition", composition)

    local widthAU = (RuleEvaluator.evaluate(rRNG, cfg.asteroidRings.aspects.width, context, "asteroidRings.aspects.width") --[[@as number|nil]]) or 0.1
    context:set("ringWidth", widthAU)

    ---@type number
    local parentIncl = context:get("inclination") or 0
    local ringInclination = parentIncl + rRNG:getUniformRange(-3, 3)
    context:set("ringInclination", ringInclination)

    -- Ring orbits around the planet, not the star.
    -- Use planet scale * multiplier for ring radius (like Saturn's rings = ~1.5-3x planet radius)
    local parentPos = context:get("parentPosition") or Position(0, 0, 0)
    ---@type number
    local planetScale = context:get("planetScale") or 1000
    local ringRadius = planetScale * (2.0 + rRNG:getUniform() * 3.0)  -- 2-5x planet radius
    -- Ring entity sits at planet center (no Orbit component — ring radius stored on AsteroidBeltComponent)
    ring:get(PhysicsComponents.Transform):setPos(parentPos)
    ring:add(CoreComponents.Type(ringType))
    ring:add(CelestialComponents.Composition(composition))
    ring:add(CelestialComponents.Density(density))
    local ringWidthGame = math.min(self.scaleConfig:auToGameUnits(widthAU, "planet"), ringRadius * 0.5)
    ring:add(SpatialComponents.Width(ringWidthGame))
    ring:add(SpatialComponents.Inclination(ringInclination))

    return ring
end

return UniverseManager()
