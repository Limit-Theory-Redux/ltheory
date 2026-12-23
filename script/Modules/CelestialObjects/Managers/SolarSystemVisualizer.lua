local Registry            = require("Core.ECS.Registry")
local PlanetMaterials     = require("Shared.Rendering.PlanetMaterials")
local PlanetRecipes       = require("Shared.Rendering.PlanetRecipes")
local RingRecipes         = require("Shared.Rendering.RingRecipes")
local PlanetBake          = require("Shared.Rendering.PlanetBake")
local Items               = require("Shared.Registries.Items")
local Entity              = require("Core.ECS.Entity")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local Materials           = require("Shared.Registries.Materials")

local Primitive           = require("Shared.Gen.Primitive")
local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local Loaded = require("Shared.Helpers.Loaded")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local SpatialComponents   = require("Modules.Spatial.Components")
local Eclipses = require("Modules.CelestialObjects.Managers.Eclipses")

---@class (exact) SolarSystemVisualizer
---@field planetsMade integer|nil
---@field moonsMade integer|nil
local SolarSystemVisualizer = {}

--- Walk the entity hierarchy and add visual representations (meshes, materials, rigid bodies)
--- to generated celestial entities that currently have no visual data.
---@param universe Entity The root universe entity from UniverseManager:createUniverse()
---@param physicsWorld Physics The physics world to add rigid bodies to
function SolarSystemVisualizer:materialize(universe, physicsWorld)
    -- Pre-load asteroid mesh pool (loads from cache or generates once)
    AsteroidMeshPool:init(8, 42)
    -- Planets are walked innermost first; the first two have the stations.
    -- Counted only while a whole system is made: a body made on its own
    -- (materializeEntity) gets the full texture
    self.planetsMade = 0
    self.moonsMade = 0
    self:_walkEntity(universe, physicsWorld)
    self.planetsMade = nil
    self.moonsMade = nil
end

--- Materialize one celestial body made outside a universe (a scenario's moon,
--- say) and its children: meshes, materials, and a rigid body added to the
--- physics world. Its Transform must hold its position and scale (radius).
---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:materializeEntity(entity, physicsWorld)
    self:_walkEntity(entity, physicsWorld)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_walkEntity(entity, physicsWorld)
    local name = tostring(entity)

    -- Belt/ring entities that already carry a render fn (e.g. the rocks
    -- emitted by _materializeAsteroidRing) must not be re-materialized by
    -- the walk when it recurses into the ring's children - that would
    -- generate a SECOND, default-radius belt over the real one.
    local existingRender = entity:get(RenderComp)
    if existingRender and existingRender:getRenderFn() then
        existingRender:setVisible(true)
        goto recurse_children
    end

    if name:find("StarEntity") then
        self:_materializeStar(entity, physicsWorld)
    elseif name:find("PlanetEntity") then
        self:_materializePlanet(entity, physicsWorld)
    elseif name:find("MoonEntity") then
        self:_materializeMoon(entity, physicsWorld)
    elseif name:find("AsteroidBeltEntity") then
        self:_materializeAsteroidBelt(entity, physicsWorld)
    elseif name:find("AsteroidRingEntity") then
        self:_materializeAsteroidRing(entity, physicsWorld)
    else
        -- Hide entities with empty RenderComponents (e.g. AsteroidRingEntity)
        -- to prevent the renderer from iterating nil meshes
        local renderCmp = entity:get(RenderComp)
        if renderCmp and not renderCmp:getMeshes() and not renderCmp:getRenderFn() then
            renderCmp:setVisible(false)
        end
    end

    ::recurse_children::
    -- Recurse into children
    local childrenCmp = entity:get(CoreComponents.Children)
    if childrenCmp then
        local ls = Loaded.get("UI.LoadingScreen")
        for child in childrenCmp:iterChildren() do
            self:_walkEntity(child, physicsWorld)
            if ls and ls.tick then ls.tick() end
        end
    end
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeStar(entity, physicsWorld)
    local mesh = Primitive.IcoSphere(5)

    -- Animated star material with sun texture
    local material = Materials.Star:instance()

    -- Analytical corona shell (plus rare pulsar beams / magnetar flares / wind nebula / dust disc)
    local seedCmp = entity:get(CoreComponents.Seed)
    local starSeed = seedCmp and seedCmp:getSeed() or 1
    local rng = RNG.Create(starSeed + 709)
    local typeCmp = entity:get(CoreComponents.Type)
    local starType = typeCmp and typeCmp:getSubtype() or "MainSequence"

    local coronaColor = Vec3f(1.0, 0.85, 0.6)
    local activity, halo = 0.72, 4.0
    local beams, spin, tilt, flares, wind, disc = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
    local prominences = 0.55
    if starType == "RedGiant" then
        coronaColor = Vec3f(1.0, 0.35, 0.12)
        activity, halo = 0.85, 4.5
        flares = 0.25
        prominences = 0.90
    elseif starType == "WhiteDwarf" then
        coronaColor = Vec3f(0.8, 0.88, 1.0)
        activity, halo = 0.55, 6.0
        prominences = 0.0
        -- Rare white-dwarf pulsar / magnetar visual variation
        local roll = rng:getUniform()
        if roll < 0.35 then
            beams = 0.85
            spin = 0.18 + rng:getUniform() * 0.25
            tilt = 0.45 + rng:getUniform() * 0.35
            flares = 0.45
        elseif roll < 0.60 then
            wind = 0.65
            halo = 5.5
        end
    else
        local roll = rng:getUniform()
        if roll < 0.10 then
            -- Protostar dust disc
            disc = 0.75
            halo = 5.5
        elseif roll < 0.18 then
            -- Active flare star
            flares = 0.55
            activity = 0.90
            prominences = 0.75
        end
    end

    local coronaMesh = Primitive.IcoSphere(3, halo)
    local coronaMat = Materials.StarCorona:instance()
    local cp = coronaMat:params()
    cp.color = coronaColor
    cp.activity = activity
    cp.halo = halo
    cp.seed = rng:getUniform()
    cp.beams = beams
    cp.spin = spin
    cp.tilt = tilt
    cp.flares = flares
    cp.wind = wind
    cp.disc = disc
    cp.prominences = prominences
    coronaMat:commit()

    local meshes = {
        { mesh = mesh, material = material },
        { mesh = coronaMesh, material = coronaMat },
    }

    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes(meshes)
    else
        entity:add(RenderComp(meshes))
    end

    -- Create kinematic rigid body for raycasting/interaction
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if not rbCmp then
        rbCmp = PhysicsComponents.RigidBody()
        entity:add(rbCmp)
    end

    local transform = entity:get(PhysicsComponents.Transform)
    local rb = RigidBody.CreateSphereFromMesh(mesh)
    rb:setKinematic(true)
    if transform then
        rb:setPos(transform:getPos())
        rb:setScale(transform:getScale())
    end
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializePlanet(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local planetRNG = RNG.Create(seed)

    local mesh = Primitive.IcoSphere(5)

    local typeCmp = entity:get(CoreComponents.Type)
    local planetType = typeCmp and typeCmp:getSubtype()
    -- Drawn from an RNG of its own, so the terrain is the same whatever the type
    local recipe = assert(PlanetRecipes.make(planetType, RNG.Create(seed + 7919)),
        "no recipe for this planet type")
    -- No air, no halo, and only a breath of the surface's own scattering
    local airless = not entity:get(CelestialComponents.Atmosphere)
    local atmoScale = airless and 1.03 or recipe.look.atmoScale

    -- Full resolution for the two planets with stations by them, half for
    -- the rest: each is a cube map of its own (1024: ~64 MB with mips)
    local texRes = Config.game.planetTexRes or 1024
    if self.planetsMade then
        self.planetsMade = self.planetsMade + 1
        if self.planetsMade > 2 then texRes = math.max(256, math.floor(texRes / 2)) end
    end
    local maps = PlanetBake.bake(recipe, planetRNG, texRes)
    local matPlanet = Materials.PlanetBaked:instance()
    local matAtmo = not airless and Materials.PlanetAir:instance() or nil
    PlanetMaterials.baked(matPlanet, matAtmo, maps, recipe.look, atmoScale, airless)

    -- Add cloud motion simulation component if not present
    if not entity:get(CelestialComponents.Simulation.CloudMotion) then
        entity:add(CelestialComponents.Simulation.CloudMotion(1, 1))
    end

    -- Set meshes on existing RenderComponent or add one
    local meshes = { { mesh = mesh, material = matPlanet } }
    if matAtmo then
        -- 1% margin keeps icosphere facet chords strictly outside the analytical atmoScale sphere
        local meshAtmo = Primitive.IcoSphere(5, atmoScale * 1.01)
        meshes[#meshes + 1] = { mesh = meshAtmo, material = matAtmo }
    end
    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes(meshes)
    else
        entity:add(RenderComp(meshes))
    end

    -- Setup physics rigid body
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if not rbCmp then
        rbCmp = PhysicsComponents.RigidBody()
        entity:add(rbCmp)
    end

    local transform = entity:get(PhysicsComponents.Transform)
    local rb = RigidBody.CreateSphereFromMesh(mesh)
    rb:setKinematic(true)
    if transform then
        rb:setPos(transform:getPos())
        rb:setScale(transform:getScale())
    end
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeMoon(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local moonRNG = RNG.Create(seed)

    local mesh = Primitive.IcoSphere(4)

    -- Coloured by the mineral it holds
    local Moons = require("Modules.CelestialObjects.Managers.Moons")
    local def = Items:getDefinition((Moons.mineral(entity)))
    local recipe = PlanetRecipes.moon(def and def.displayName, RNG.Create(seed + 7919))
    -- Full resolution (capped at 512: ~16 MiB with mips) for the first two moons,
    -- half for the rest (~4 MiB at 256), matching _materializePlanet.
    local texRes = math.min(Config.game.moonTexRes or 512, 512)
    if self.moonsMade then
        self.moonsMade = self.moonsMade + 1
        if self.moonsMade > 2 then texRes = math.max(256, math.floor(texRes / 2)) end
    end
    local maps = PlanetBake.bake(recipe, moonRNG, texRes)
    local matMoon = Materials.PlanetBaked:instance()
    PlanetMaterials.baked(matMoon, nil, maps, recipe.look, 1.03, true)

    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes({ { mesh = mesh, material = matMoon } })
    else
        entity:add(RenderComp({ { mesh = mesh, material = matMoon } }))
    end

    -- Setup physics rigid body
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if not rbCmp then
        rbCmp = PhysicsComponents.RigidBody()
        entity:add(rbCmp)
    end

    local transform = entity:get(PhysicsComponents.Transform)
    local rb = RigidBody.CreateSphereFromMesh(mesh)
    rb:setKinematic(true)
    if transform then
        rb:setPos(transform:getPos())
        rb:setScale(transform:getScale())
    end
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

--- Materialize an asteroid belt with batch rendering
---@param entity Entity
---@param _physicsWorld Physics
function SolarSystemVisualizer:_materializeAsteroidBelt(entity, _physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 12345
    local transform = entity:get(PhysicsComponents.Transform)

    -- Compute orbit radius from belt position (rebased = relative to star at origin)
    local pos = transform and transform:getPos() or Position(0, 0, 0)
    local orbitRadius = math.sqrt(pos.x * pos.x + pos.y * pos.y + pos.z * pos.z)
    if orbitRadius < 100 then
        local orbitCmp = entity:get(SpatialComponents.Orbit)
        orbitRadius = orbitCmp and orbitCmp:getOrbitRadius() or 10000
    end

    -- Belt asteroids are generated in absolute world space (centered at star origin)
    -- Reset entity position to (0,0,0) so the renderer's offset doesn't double them
    if transform then
        transform:setPos(Position(0, 0, 0))
    end

    -- Width from spatial component
    local widthCmp = entity:get(SpatialComponents.Width)
    local width = widthCmp and widthCmp:getWidth() or (orbitRadius * 0.1)

    -- Inclination
    local inclCmp = entity:get(SpatialComponents.Inclination)
    local inclination = inclCmp and inclCmp:getInclination() or 0

    -- Density from component
    local densityCmp = entity:get(CelestialComponents.Density)
    local density = densityCmp and densityCmp:getDensity() or 0.5

    -- Asteroid count: proportional to belt circumference and density
    local circumference = 2 * math.pi * orbitRadius
    local count = math.min(8000, math.max(1200, math.floor(circumference * density * 0.004)))

    -- Get shared asteroid mesh from pool (no per-belt generation)
    local lodMesh = AsteroidMeshPool:getFromSeed(seed)

    -- Generate asteroid positions: most of a belt is sparse scatter (a
    -- full orbit's worth of rocks), so some of them are gathered into
    -- dense fields a ship can fly to and mine (Config.game.asteroidFields)
    local asteroids, fields = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = orbitRadius,
        width = width,
        count = count,
        inclination = math.rad(inclination),
        seed = seed,
        minScale = 0.1,   -- ~1km asteroid
        maxScale = 5.0,   -- ~50km asteroid
        fields = Config.game.asteroidFields,
    })

    Log.Info("Materialized asteroid belt: %d asteroids (%d fields), orbit=%.0f, width=%.0f",
        count, #fields, orbitRadius, width)

    -- Store asteroid data + mesh as a component for other systems (spawning, map, labels)
    local beltCmp = CelestialComponents.AsteroidBelt(asteroids, orbitRadius, width, lodMesh)
    beltCmp:setFields(fields)
    entity:add(beltCmp)

    -- Create render component with custom batch render function
    local renderCmp = entity:get(RenderComp)
    if not renderCmp then
        renderCmp = RenderComp()
        entity:add(renderCmp)
    end
    renderCmp:setRenderFn(AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh, entity))
    renderCmp:setVisible(true)
end

--- Materialize a planetary asteroid ring (same logic as belt but smaller scale)
---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeAsteroidRing(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 54321
    local transform = entity:get(PhysicsComponents.Transform)

    -- Ring orbit radius: use parent planet scale * multiplier
    -- (ring has no Orbit component to avoid OrbitalSystem moving it)
    local parentCmp = entity:get(CoreComponents.Parent)
    local parentEntity = parentCmp and parentCmp:getParent() or nil
    local planetScale = 1000
    if parentEntity then
        local pTransform = parentEntity:get(PhysicsComponents.Transform)
        if pTransform then planetScale = pTransform:getScale() end
    end
    -- Deterministic ring radius from seed
    local ringRng = RNG.Create(seed + 777)
    local orbitRadius = planetScale * (2.0 + ringRng:getUniform() * 3.0)

    local widthCmp = entity:get(SpatialComponents.Width)
    local width = widthCmp and widthCmp:getWidth() or (orbitRadius * 0.2)
    -- Cap width
    width = math.min(width, orbitRadius * 0.3)

    local inclCmp = entity:get(SpatialComponents.Inclination)
    local inclination = inclCmp and inclCmp:getInclination() or 0
    local tiltRad = math.rad(inclination)

    local densityCmp = entity:get(CelestialComponents.Density)
    local density = densityCmp and densityCmp:getDensity() or 0.5

    -- The ring entity is the SHADER BAND: a flat annulus rendered with
    -- the procedural PlanetRing material (same as PlanetTest's ring).
    -- The individual ROCKS are a separate concern - they belong to the
    -- asteroid BELT system (AsteroidBeltEntity + AsteroidBeltRenderer),
    -- which the generator emits as its own entity.
    local innerRadius = orbitRadius - width * 0.5
    local outerRadius = orbitRadius + width * 0.5
    -- Volumetric bounding cylinder spanning +-3 sigma vertically (matching
    -- AsteroidBeltRenderer's vertical rock spread); planetring.glsl raymarches
    -- the continuous 3D ring density field inside, with planet umbra shadows
    -- and exact scene-depth occlusion around asteroids and ships.
    local sigma = width * 0.015
    local mesh = Primitive.Ring(innerRadius, outerRadius, 128, 1, sigma * 6.4)

    -- rMin, rMax, sigma, planetRadius and the seed are this ring's parameters;
    -- the rest (rotationSpeed, twistFactor, debug off) are the PlanetRing defaults.
    local matRing = Materials.PlanetRing:instance()
    local typeCmp = entity:get(CoreComponents.Type)
    local planetTypeCmp = parentEntity and parentEntity:get(CoreComponents.Type)
    local look = RingRecipes.make(typeCmp and typeCmp:getSubtype(), planetTypeCmp and planetTypeCmp:getSubtype(),
        RNG.Create(seed + 7919))
    PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, look, sigma, planetScale)

    local renderCmp = entity:get(RenderComp)
    if not renderCmp then
        renderCmp = RenderComp()
        entity:add(renderCmp)
    end
    renderCmp:setMeshes({ { mesh = mesh, material = matRing } })
    renderCmp:setVisible(true)

    -- Tilt the band against the planet axis (matching the generated
    -- inclination). The band is attached to the planet; when the planet
    -- orbits, OrbitalSystem's follower pass keeps the ring transform at
    -- the planet's current position.
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if not rbCmp then
        rbCmp = PhysicsComponents.RigidBody()
        entity:add(rbCmp)
    end
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    if transform then rb:setPos(transform:getPos()) end
    rb:setRot(Quat.FromAxisAngle(Vec3f(1, 0, 0), tiltRad))
    rbCmp:setRigidBody(rb)
    if parentEntity then Eclipses.setRing(parentEntity, entity, innerRadius, outerRadius, RingRecipes.shadow(look)) end
    if physicsWorld then
        physicsWorld:addRigidBody(rb)
    end

    -- ROCKS: the ring band is populated by the asteroid BELT system
    -- (AsteroidBeltEntity + AsteroidBeltRenderer), the same system that
    -- renders star-system belts. The belt entity is a child of the ring
    -- so it shares the ring's parent-tracking (follows the planet), and
    -- its render origin resolves through that parent to the planet's
    -- current position.
    local beltEntity = Entity.Create("AsteroidBeltEntity", CoreComponents.Seed(seed + 99))
    local beltTransform = beltEntity:get(PhysicsComponents.Transform)
    if beltTransform and transform then beltTransform:setPos(transform:getPos()) end
    local lodMesh = AsteroidMeshPool:getFromSeed(seed)
    local beltCount = math.min(1000, math.max(150, math.floor(density * 1000)))
    local asteroids = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = orbitRadius,
        width = width,
        count = beltCount,
        inclination = tiltRad,
        seed = seed,
        minScale = 0.1,  -- ~1km rock
        maxScale = 5.0,  -- ~50km rock
    })
    beltEntity:add(CelestialComponents.AsteroidBelt(asteroids, orbitRadius, width, lodMesh))
    Registry:attachEntity(entity, beltEntity)
    local beltRenderCmp = beltEntity:get(RenderComp)
    if not beltRenderCmp then
        beltRenderCmp = RenderComp()
        beltEntity:add(beltRenderCmp)
    end
    beltRenderCmp:setRenderFn(AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh, beltEntity))
    beltRenderCmp:setVisible(true)

    Log.Info("Materialized planet ring: orbit=%.0f, width=%.0f, tilt=%.1f deg, %d rocks",
        orbitRadius, width, inclination, beltCount)
end

return SolarSystemVisualizer
