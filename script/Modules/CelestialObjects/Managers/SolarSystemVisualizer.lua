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
local NebulaCloudSystem   = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
local SpatialComponents   = require("Modules.Spatial.Components")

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

    -- Animated star material with sun texture
    local material = Materials.Star:instance()

    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes({ { mesh = mesh, material = material } })
    else
        entity:add(RenderComp({ { mesh = mesh, material = material } }))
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

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializePlanet(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local planetRNG = RNG.Create(seed)

    local mesh = sphere("detailed", detailedSphere)
    -- The atmosphere: a larger sphere seen from inside.
    local meshAtmo = sphere("atmosphere", function()
        local m = Primitive.IcoSphere(5, 1.5)
        m:computeNormals()
        m:invert()
        return m
    end)

    -- Generate procedural planet colors
    local genColor = function(rng)
        local h = rng:getUniformRange(0, 0.5)
        local l = Math.Saturate(rng:getUniformRange(0.2, 0.3) + 0.05 * rng:getExp())
        local s = rng:getUniformRange(0.1, 0.3)
        local c = Color.FromHSL(h, s, l)
        return Vec3f(c.r, c.g, c.b)
    end

    local genOptions = {
        surfaceFreq  = 4 + planetRNG:getExp(),
        surfacePower = 1 + 0.5 * planetRNG:getExp(),
        surfaceCoef  = (planetRNG:getVec4(0.05, 1.00) ^ Vec4f(2, 2, 2, 2)):normalize(),
        color1       = genColor(planetRNG),
        color2       = genColor(planetRNG),
        color3       = genColor(planetRNG),
        color4       = genColor(planetRNG),
        oceanLevel   = planetRNG:getUniform() ^ 1.5,
        cloudLevel   = planetRNG:getUniformRange(-0.2, 0.15),
        atmoScale    = 1.1,
    }

    local texRes = Config.game.planetTexRes or 1024
    local texSurface = GenUtil.ShaderToTexCube(texRes, TexFormat.RGBA16F, 'gen/planet', {
        seed  = planetRNG:getUniform(),
        freq  = genOptions.surfaceFreq,
        power = genOptions.surfacePower,
        coef  = genOptions.surfaceCoef
    })

    local matPlanet = Materials.PlanetSurface:instance()
    local matAtmo = Materials.PlanetAtmosphere:instance()
    matPlanet:setTexture("surface", texSurface)
    PlanetMaterials.planet(matPlanet, matAtmo, genOptions)

    -- Add gen component for shader var lookups
    local planetGenCmp = CelestialComponents.Gen.Planet(genOptions)
    entity:add(planetGenCmp)

    -- Add cloud motion simulation component if not present
    if not entity:get(CelestialComponents.Simulation.CloudMotion) then
        entity:add(CelestialComponents.Simulation.CloudMotion(1, 1))
    end

    -- Set meshes on existing RenderComponent or add one
    local renderCmp = entity:get(RenderComp)
    if renderCmp then
        renderCmp:setMeshes({
            { mesh = mesh,     material = matPlanet },
            { mesh = meshAtmo, material = matAtmo },
        })
    else
        entity:add(RenderComp({
            { mesh = mesh,     material = matPlanet },
            { mesh = meshAtmo, material = matAtmo },
        }))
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
    rb:setPos(transform:getPos())
    rb:setScale(transform:getScale())
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
end

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializeMoon(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local moonRNG = RNG.Create(seed)

    local mesh = sphere("moon", function() return Primitive.IcoSphere(4) end)

    -- Moon color palette
    local bodies = {
        { highland = Vec3f(0.72, 0.72, 0.72), maria = Vec3f(0.25, 0.25, 0.25) },
        { highland = Vec3f(0.74, 0.72, 0.68), maria = Vec3f(0.28, 0.27, 0.24) },
        { highland = Vec3f(0.76, 0.74, 0.70), maria = Vec3f(0.30, 0.28, 0.25) },
    }
    local body = moonRNG:choose(bodies)

    local function perturbColor(color, rng, amount)
        return Vec3f(
            Math.Clamp(color.x + rng:getUniformRange(-amount, amount), 0, 1),
            Math.Clamp(color.y + rng:getUniformRange(-amount, amount), 0, 1),
            Math.Clamp(color.z + rng:getUniformRange(-amount, amount), 0, 1)
        )
    end

    local moonOptions = {
        craterDensity     = 0.1,
        craterSharpness   = 0.47,
        mariaAmount       = 0.45,
        mountainHeight    = 1.0,
        mountainScale     = 1.0,
        proceduralBlend   = 0.85,
        brightRayStrength = 0.40,
        highlandColor     = perturbColor(body.highland, moonRNG, moonRNG:getUniformRange(0.002, 0.04)),
        mariaColor        = perturbColor(body.maria, moonRNG, moonRNG:getUniformRange(0.002, 0.06)),
        heightMult        = 0.045,
        enableAtmosphere  = false,
    }

    local texRes = Config.game.moonTexRes or 1024
    local texSurface = GenUtil.ShaderToTexCube(texRes, TexFormat.RGBA16F, 'gen/moon', {
        seed              = moonRNG:getUniform(),
        craterDensity     = moonOptions.craterDensity,
        craterSharpness   = moonOptions.craterSharpness,
        mariaAmount       = moonOptions.mariaAmount,
        mountainHeight    = moonOptions.mountainHeight,
        mountainScale     = moonOptions.mountainScale,
        proceduralBlend   = moonOptions.proceduralBlend,
        brightRayStrength = moonOptions.brightRayStrength,
    })

    -- Add gen component for shader var lookups
    entity:add(CelestialComponents.Gen.Moon(moonOptions))

    local matMoon = Materials.MoonSurface:instance()
    matMoon:setTexture("surface", texSurface)
    PlanetMaterials.moon(matMoon, moonOptions)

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
    rb:setPos(transform:getPos())
    rb:setScale(transform:getScale())
    rbCmp:setRigidBody(rb)
    physicsWorld:addRigidBody(rb)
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

    -- Create render component with custom batch render function
    local renderCmp = entity:get(RenderComp)
    if not renderCmp then
        renderCmp = RenderComp()
        entity:add(renderCmp)
    end
    local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh)
    renderCmp:setRenderFn(renderFn)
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
    PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, planetScale)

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
            innerRadius, outerRadius, seed)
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
    })
    -- Ore along the ring, from its composition and profile
    local ringComp = entity:get(CelestialComponents.Composition)
    FrameScheduler:checkpoint()
    AsteroidOre.assignBelt(asteroids, ringComp and ringComp:getComposition(), seed, ringProfile.ore)
    FrameScheduler:checkpoint()
    beltEntity:add(CelestialComponents.AsteroidBeltData(asteroids, orbitRadius, width, lodMesh, tiltRad))
    local beltRenderCmp = beltEntity:get(RenderComp)
    if not beltRenderCmp then
        beltRenderCmp = RenderComp()
        beltEntity:add(beltRenderCmp)
    end
    local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(asteroids, lodMesh)
    beltRenderCmp:setRenderFn(renderFn)
    beltRenderCmp:setShadowFn(shadowFn)
    beltRenderCmp:setVisible(true)
    Registry:attachEntity(entity, beltEntity)

    Log.Info("Materialized planet ring: orbit=%.0f, width=%.0f, tilt=%.1f deg, %d rocks",
        orbitRadius, width, inclination, beltCount)
end

return SolarSystemVisualizer
