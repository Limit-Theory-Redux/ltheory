local FrameScheduler      = require("Shared.Tools.FrameScheduler")
local Registry            = require("Core.ECS.Registry")
local PlanetMaterials     = require("Shared.Rendering.PlanetMaterials")
local Entity              = require("Core.ECS.Entity")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")
local RenderComp          = require("Modules.Rendering.Components").Render
local Materials           = require("Shared.Registries.Materials")

local Primitive           = require("Shared.Generation.Meshes.Primitive")
local GenUtil             = require("Core.ECS.Mesh.Util.GenUtil")
local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidOre         = require("Modules.CelestialObjects.Systems.AsteroidOre")
-- Late: the asteroid bases' system builds on the constructs, which build on the celestial objects.
local function AsteroidBaseSystem() return require("Modules.Constructs.Systems.AsteroidBaseSystem") end
local NebulaCloudSystem   = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
local SpatialComponents   = require("Modules.Spatial.Components")
local PlanetClimate       = require("Modules.CelestialObjects.PlanetClimate")
local PlanetLook          = require("Modules.CelestialObjects.PlanetLook")
local PlanetSurfaceMaps   = require("Modules.CelestialObjects.PlanetSurfaceMaps")
local PlanetDrainage      = require("Modules.CelestialObjects.PlanetDrainage")
local StarLook            = require("Modules.CelestialObjects.StarLook")
local PlanetTerrainSystem = require("Modules.CelestialObjects.Systems.PlanetTerrainSystem")
local RuleEvaluator       = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext   = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local NearbyBodies        = require("Shared.Helpers.NearbyBodies")
local StarGasVolumes      = require("Modules.Rendering.Systems.StarGasVolumes")

---@class SolarSystemVisualizer
local SolarSystemVisualizer = {}

--- The kinds that get a visual representation, in the order they are materialized: a planet
--- before its moons and its ring, which read the planet.
local MATERIALIZED_KINDS = {
    { marker = CelestialComponents.Star,         materialize = "_materializeStar" },
    { marker = CelestialComponents.Planet,       materialize = "_materializePlanet" },
    { marker = CelestialComponents.Moon,         materialize = "_materializeMoon" },
    { marker = CelestialComponents.AsteroidBelt, materialize = "_materializeAsteroidBelt" },
    { marker = CelestialComponents.AsteroidRing, materialize = "_materializeAsteroidRing" },
}

-- The spheres the bodies are drawn with, made once and shared by every body: tessellated in Lua, a
-- detailed one took a good part of a frame, twice for each planet. None is changed after it is made.
local spheres = {}

---The shared sphere `key`, made by `make` the first time.
---@param key string
---@param make fun(): Mesh
---@return Mesh
local function sphere(key, make)
    local mesh = spheres[key]
    if not mesh then
        mesh = make()
        spheres[key] = mesh
    end
    return mesh
end

local function detailedSphere() return Primitive.IcoSphere(5) end

-- The corona's shell of a star whose gas has a larger one, in its radii.
local CORONA_HALO = 4

-- A star's surface: a sphere, or for one that turns fast enough to bulge, one with its poles `oblate` (a
-- share, in whole hundredths) closer.
local function starSphere(oblate)
    if oblate <= 0 then return sphere("detailed", detailedSphere) end
    return sphere("oblate" .. oblate, function()
        local m = detailedSphere()
        m:scale(1, 1 - oblate, 1)
        m:computeNormals()
        return m
    end)
end

-- A star's halo: a shell `scale` of its radii round it (its corona, its gas, a black hole's disc), seen from
-- outside or inside.
local function haloSphere(scale)
    return sphere("halo" .. scale, function()
        local m = Primitive.IcoSphere(4, scale)
        m:computeNormals()
        m:invert()
        return m
    end)
end

--- Add visual representations (meshes, materials, rigid bodies) to the generated celestial
--- entities that currently have no visual data.
---@param physicsWorld Physics The physics world to add rigid bodies to
function SolarSystemVisualizer:materialize(physicsWorld)
    -- Run as a task (a load), it lets frames be drawn between bodies (`FrameScheduler`), and tells
    -- `onProgress` how many of them are done.
    FrameScheduler:checkpoint()
    local lists, total, done = {}, 0, 0
    for k, kind in ipairs(MATERIALIZED_KINDS) do
        -- The bodies first: a view is not to be walked while bodies are materialized into it.
        local bodies = {}
        for entity in Registry:view(kind.marker) do bodies[#bodies + 1] = entity end
        lists[k], total = bodies, total + #bodies
    end
    for k, kind in ipairs(MATERIALIZED_KINDS) do
        for _, entity in ipairs(lists[k]) do
            local clock = TimeStamp.Now()
            -- A body's surface, generated over frames in a task, moves the count on as it goes.
            GenUtil.onStep = self.onProgress and function(part) self.onProgress(done + part, total) end or nil
            -- Entities that already carry a render fn (e.g. the belt that
            -- _materializeAsteroidRing emits) must not be materialized again: that would
            -- generate a SECOND, default-radius belt over the real one.
            local existingRender = entity:get(RenderComp)
            if existingRender and existingRender:getRenderFn() then
                existingRender:setVisible(true)
            else
                self[kind.materialize](self, entity, physicsWorld)
            end
            Log.Debug("SolarSystemVisualizer: %s in %.0f ms", kind.materialize, clock:getElapsed() * 1000)
            GenUtil.onStep = nil
            done = done + 1
            if self.onProgress then self.onProgress(done, total) end
            FrameScheduler:checkpoint()
        end
    end

    -- Local nebula and dust clouds round the planets (by their seeds)
    NebulaCloudSystem:populate(physicsWorld)

    self:_hideEmptyRenders()
end

--- Materialize one celestial body made outside a universe (a scenario's moon,
--- say) and its children: meshes, materials, and a rigid body added to the
--- physics world. Its Transform must hold its position and scale (radius).
---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:materializeEntity(entity, physicsWorld)
    -- Parent before children: a planet before its moons and its ring, which read the planet.
    local existingRender = entity:get(RenderComp)
    if existingRender and existingRender:getRenderFn() then
        existingRender:setVisible(true)
    else
        local materialized = false
        for _, kind in ipairs(MATERIALIZED_KINDS) do
            if entity:get(kind.marker) then
                self[kind.materialize](self, entity, physicsWorld)
                materialized = true
                break
            end
        end
        -- Without meshes or a render fn the renderer would iterate nil meshes
        if not materialized and existingRender
            and not existingRender:getMeshes() and not existingRender:getRenderFn() then
            existingRender:setVisible(false)
        end
    end

    local childrenCmp = entity:get(CoreComponents.Children)
    if childrenCmp then
        for child in childrenCmp:iterChildren() do
            self:materializeEntity(child, physicsWorld)
        end
    end
end

--- Hide render components that have neither meshes nor a render fn, to prevent the renderer from
--- iterating nil meshes.
function SolarSystemVisualizer:_hideEmptyRenders()
    for _, renderCmp in Registry:view(RenderComp) do
        if not renderCmp:getMeshes() and not renderCmp:getRenderFn() then
            renderCmp:setVisible(false)
        end
    end
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeStar(entity, physicsWorld)
    local mesh = sphere("detailed", detailedSphere)

    -- Its look, as its type's rules drew it when it was generated; a star made without one (a
    -- test's, a scenario's) gets its type's look from the shared rules, by its seed.
    local genCmp = entity:get(CelestialComponents.Gen.Star)
    if not genCmp then
        local seedCmp = entity:get(CoreComponents.Seed)
        local rng = RNG.Create(seedCmp and seedCmp:getSeed() or 0)
        local typeCmp = entity:get(CoreComponents.Type)
        local starType = Enums.Gen.StarTypes[typeCmp and typeCmp:getSubtype()] or Enums.Gen.StarTypes.G
        local context = GenerationContext()
        context:set("starType", starType)
        local body = StarLook.body(nil, starType)
        local temperature = entity:get(CelestialComponents.Temperature)
        local kelvin = temperature and temperature:getTemperature()
            or RuleEvaluator.evaluate(rng, body.temperature, context, "star.temperature") or 5772
        genCmp = CelestialComponents.Gen.Star(StarLook.draw(rng, body.look or {}, context, kelvin))
        entity:add(genCmp)
    end
    local look = genCmp:getLook()

    -- Its surface, and a shell round it for what stands over its limb; a black hole's horizon, disc and the sky
    -- it bends are all drawn on its shell.
    local meshes = {}
    if look.style == 2 then
        local hole = Materials.BlackHole:instance()
        PlanetMaterials.star(nil, nil, hole, look)
        meshes[1] = { mesh = haloSphere(look.halo), material = hole }
    else
        local surface = Materials.Star:instance()
        meshes[1] = { mesh = starSphere(look.oblate), material = surface }
        local corona, halo
        if look.activity > 0 or look.prominences > 0 or look.envelope > 0 then
            -- A star with gas round it has that on a larger shell of its own
            halo = look.gas > 0 and CORONA_HALO or look.halo
            corona = Materials.StarCorona:instance()
            meshes[2] = { mesh = haloSphere(halo), material = corona }
        end
        PlanetMaterials.star(surface, corona, nil, look, halo)
    end

    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes(meshes)
    else
        renderCmp = RenderComp(meshes)
        entity:add(renderCmp)
    end
    if look.gas > 0 then
        StarGasVolumes:request(look, function(volume, noise)
            if not entity:isValid() then return end
            local gas = Materials.StarGas:instance()
            PlanetMaterials.starGas(gas, look, volume, noise)
            -- A list of its own: how far the star reaches, for culling, is worked out once a list
            local withGas = { unpack(meshes) }
            withGas[#withGas + 1] = { mesh = haloSphere(look.halo), material = gas }
            renderCmp:setMeshes(withGas)
        end)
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
    rb:setPos(transform:getPos())
    rb:setScale(transform:getScale())
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

-- The atmosphere: a larger sphere seen from inside.
local function atmosphereSphere()
    local m = Primitive.IcoSphere(5, 1.5)
    m:computeNormals()
    m:invert()
    return m
end

---A body's look, as its type's rules drew it when it was generated; a body made without one (a
---test's, a scenario's) gets its type's look from the shared rules, by its seed.
---@param entity Entity
---@param rng RNG
---@param moon boolean
---@return PlanetLookValues
local function lookOf(entity, rng, moon)
    local Gen = moon and CelestialComponents.Gen.Moon or CelestialComponents.Gen.Planet
    local genCmp = entity:get(Gen)
    if not genCmp then
        local typeCmp = entity:get(CoreComponents.Type)
        local kind = typeCmp and typeCmp:getSubtype()
        local context = GenerationContext()
        local body
        if moon then
            kind = Enums.Gen.MoonTypes[kind] or Enums.Gen.MoonTypes.Rocky
            context:set("moonType", kind)
            body = PlanetLook.moonBody(nil, kind)
        else
            kind = kind or Enums.Gen.PlanetTypes.Rocky
            context:set("planetType", kind)
            body = PlanetLook.body(nil, kind)
        end
        local look = PlanetLook.draw(rng, body.look or {}, context)
        -- A body without air in its type's rules draws none.
        local air = body.atmosphere
        if air and air.type == Enums.Gen.Rule.Chance and (air.value or 0) <= 0 then PlanetLook.withoutAir(look) end
        genCmp = Gen(look)
        entity:add(genCmp)
    end
    return genCmp:getLook()
end

---Draws a planet or a moon: its surface baked from its look, its materials, its meshes and its
---rigid body.
---@param entity Entity
---@param physicsWorld Physics
---@param look PlanetLookValues
---@param mesh Mesh its surface
---@param withAir boolean draw its atmosphere's shell
---@param hull Mesh|nil the shape it collides with (a lumpy body's), else a sphere round it
function SolarSystemVisualizer:_materializeBody(entity, physicsWorld, look, mesh, withAir, hull)
    local matSurface = Materials.PlanetSurface:instance()
    local matAtmo = withAir and Materials.PlanetAtmosphere:instance() or nil
    -- Its drainage first: the bake carves its valleys.
    PlanetDrainage.prepare(look)
    PlanetSurfaceMaps.start(entity, matSurface, look)
    PlanetMaterials.planet(matSurface, matAtmo, look)
    PlanetClimate.start(entity, matSurface, look)

    -- The time its clouds and bands drift by, and its volcanoes' ash (a body under no air and without
    -- volcanoes has none of either).
    local drifts = withAir or look.air > 0 or (look.volcanoes or 0) > 0
    if drifts and not entity:get(CelestialComponents.Simulation.CloudMotion) then
        entity:add(CelestialComponents.Simulation.CloudMotion(1, 1))
    end

    local meshes = { { mesh = mesh, material = matSurface } }
    if matAtmo then meshes[2] = { mesh = sphere("atmosphere", atmosphereSphere), material = matAtmo } end
    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes(meshes)
    else
        entity:add(RenderComp(meshes))
    end
    -- Ground that is terrain becomes geometry close up (a lumpy body keeps its own shape).
    if look.style == PlanetLook.Styles.Terrain and not hull then
        PlanetTerrainSystem:attach(entity, look, matSurface, meshes)
    else
        PlanetTerrainSystem:drift(entity, look, matSurface)
    end

    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if not rbCmp then
        rbCmp = PhysicsComponents.RigidBody()
        entity:add(rbCmp)
    end
    local transform = entity:get(PhysicsComponents.Transform)
    local rb = hull and RigidBody.CreateConvexHullFromMesh(hull) or RigidBody.CreateSphereFromMesh(mesh)
    rb:setKinematic(true)
    rb:setPos(transform:getPos())
    rb:setScale(transform:getScale())
    -- A terrain body's ships are held over its ground, which may lie under its sphere (`GroundContactSystem`).
    if look.style == PlanetLook.Styles.Terrain and not hull then rb:setCollisionGroup(NearbyBodies.GROUND_GROUP) end
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializePlanet(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local look = lookOf(entity, RNG.Create(seedCmp and seedCmp:getSeed() or 0), false)
    -- Every planet keeps its atmosphere's shell (its shader draws nothing where there is no air).
    self:_materializeBody(entity, physicsWorld, look, sphere("detailed", detailedSphere), true)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeMoon(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local look = lookOf(entity, RNG.Create(seed), true)
    local lumpy = look.lumpy or 0
    -- Its hull is coarser than what is seen: enough to collide with.
    local hull = lumpy > 0 and Primitive.LumpySphere(3, seed, lumpy) or nil
    local mesh = hull and Primitive.LumpySphere(4, seed, lumpy)
        or sphere("moon", function() return Primitive.IcoSphere(4) end)
    self:_materializeBody(entity, physicsWorld, look, mesh, look.air > 0, hull)
end

--- Materialize an asteroid belt with batch rendering
---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeAsteroidBelt(entity, physicsWorld)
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
    local beltCfg = Config.render.belt
    local count = Math.Clamp(math.floor(circumference * density * beltCfg.beltPerUnit), beltCfg.beltMin, beltCfg.beltMax)

    -- What its rocks are made of: its ruleset's profile, or Default
    local profileCmp = entity:get(CelestialComponents.AsteroidProfile)
    local profile = AsteroidMeshPool.profile(profileCmp and profileCmp:getProfile())

    -- The profile's palette, from meshes shared with every other field
    local lodMesh = AsteroidMeshPool:beltSet(profile, seed)

    -- Generate asteroid positions (sizes from the profile: 0.1 ~1km .. 5 ~50km)
    local asteroids = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = orbitRadius,
        width = width,
        count = count,
        inclination = math.rad(inclination),
        seed = seed,
        minScale = profile.sizes.min,
        maxScale = profile.sizes.max,
        sizePower = profile.sizes.power,
    })

    -- Ore along the belt, from its composition and profile
    local compCmp = entity:get(CelestialComponents.Composition)
    AsteroidOre.assignBelt(asteroids, compCmp and compCmp:getComposition(), seed, profile.ore)

    Log.Info("Materialized asteroid belt: %d asteroids, orbit=%.0f, width=%.0f",
        count, orbitRadius, width)

    -- Store asteroid data + mesh as a component for other systems (spawning, map, labels)
    entity:add(CelestialComponents.AsteroidBeltData(asteroids, orbitRadius, width, lodMesh, math.rad(inclination)))
    -- No rock stands in an asteroid base's clearance.
    AsteroidBaseSystem():clearRolled(entity)

    -- Create render component with custom batch render function
    local renderCmp = entity:get(RenderComp)
    if not renderCmp then
        renderCmp = RenderComp()
        entity:add(renderCmp)
    end
    local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh)
    renderCmp:setRenderFn(renderFn, { BlendMode.Disabled })
    renderCmp:setShadowFn(shadowFn)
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
    -- How it takes the light and how thick it is (`RingOptics`, `Thickness`: AsteroidFieldGenerator.ring);
    -- a ring made without them is a dense icy one some 8 km thick
    local opticsCmp = entity:get(CelestialComponents.RingOptics)
    local thicknessCmp = entity:get(CelestialComponents.Thickness)
    local optics = {
        depth = opticsCmp and opticsCmp:getOpticalDepth() or 3,
        albedo = opticsCmp and opticsCmp:getAlbedo() or 0.6,
        thickness = thicknessCmp and thicknessCmp:getThickness() or ScaleConfig:toGameUnits(8e3, "asteroidRing"),
    }

    -- The ring entity is the SHADER BAND: a flat annulus rendered with
    -- the procedural PlanetRing material (same as PlanetTest's ring).
    -- The individual ROCKS are a separate concern - they belong to the
    -- asteroid BELT system (AsteroidBeltEntity + AsteroidBeltRenderer),
    -- which the generator emits as its own entity.
    local innerRadius = orbitRadius - width * 0.5
    local outerRadius = orbitRadius + width * 0.5
    local mesh = Primitive.Ring(innerRadius, outerRadius, 128)

    -- rMin, rMax, the planet's radius and the seed are this ring's parameters;
    -- the rest (rotationSpeed, debug off) are the PlanetRing defaults.
    local matRing = Materials.PlanetRing:instance()
    PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, planetScale, optics)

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
    rb:setPos(transform:getPos())
    rb:setRot(Quat.FromAxisAngle(Vec3f(1, 0, 0), tiltRad))
    rbCmp:setRigidBody(rb)
    if physicsWorld then
        physicsWorld:addRigidBody(rb)
    end

    -- The planet lies in the band's shadow: its surface material gets the ring
    -- (the band's normal is +y turned about +x by the tilt).
    local planetRender = parentEntity and parentEntity:get(RenderComp)
    local planetMat = planetRender and planetRender:getMeshes() and planetRender:getMeshes()[1]
    if planetMat and planetMat.material then
        PlanetMaterials.planetRing(planetMat.material, Vec3f(0, math.cos(tiltRad), math.sin(tiltRad)),
            innerRadius, outerRadius, seed, optics)
    end

    -- ROCKS: the ring band is populated by the asteroid BELT system
    -- (AsteroidBeltEntity + AsteroidBeltRenderer), the same system that
    -- renders star-system belts. The belt entity is a child of the ring
    -- so it shares the ring's parent-tracking (follows the planet), and
    -- its render origin resolves through that parent to the planet's
    -- current position.
    local beltEntity = CelestialEntities.AsteroidBelt(seed + 99)
    local beltTransform = beltEntity:get(PhysicsComponents.Transform)
    if beltTransform then beltTransform:setPos(transform:getPos()) end
    local ringProfileCmp = entity:get(CelestialComponents.AsteroidProfile)
    local ringProfile = AsteroidMeshPool.profile(ringProfileCmp and ringProfileCmp:getProfile())
    local lodMesh = AsteroidMeshPool:beltSet(ringProfile, seed)
    FrameScheduler:checkpoint()
    local beltCfg = Config.render.belt
    local beltCount = Math.Clamp(math.floor(density * beltCfg.ringMax), beltCfg.ringMin, beltCfg.ringMax)
    local asteroids = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = orbitRadius,
        width = width,
        count = beltCount,
        inclination = tiltRad,
        seed = seed,
        minScale = ringProfile.sizes.min,
        maxScale = ringProfile.sizes.max,
        sizePower = ringProfile.sizes.power,
        -- Its rocks fill its thickness (+-2 sigma), as its band does
        sigma = 0.25 * optics.thickness,
    })
    -- Ore along the ring, from its composition and profile
    local ringComp = entity:get(CelestialComponents.Composition)
    FrameScheduler:checkpoint()
    AsteroidOre.assignBelt(asteroids, ringComp and ringComp:getComposition(), seed, ringProfile.ore)
    FrameScheduler:checkpoint()
    beltEntity:add(CelestialComponents.AsteroidBeltData(asteroids, orbitRadius, width, lodMesh, tiltRad,
        0.25 * optics.thickness))
    AsteroidBaseSystem():clearRolled(beltEntity)
    local beltRenderCmp = beltEntity:get(RenderComp)
    if not beltRenderCmp then
        beltRenderCmp = RenderComp()
        beltEntity:add(beltRenderCmp)
    end
    local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh)
    beltRenderCmp:setRenderFn(renderFn, { BlendMode.Disabled })
    beltRenderCmp:setShadowFn(shadowFn)
    beltRenderCmp:setVisible(true)
    Registry:attachEntity(entity, beltEntity)

    Log.Info("Materialized planet ring: orbit=%.0f, width=%.0f, tilt=%.1f deg, %d rocks, depth=%.3g, albedo=%.2f, "
        .. "thickness=%.2f", orbitRadius, width, inclination, beltCount, optics.depth, optics.albedo, optics.thickness)
end

return SolarSystemVisualizer
