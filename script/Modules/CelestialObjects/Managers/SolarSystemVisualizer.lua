local Registry            = require("Core.ECS.Registry")
local PlanetMaterials     = require("Shared.Rendering.PlanetMaterials")
local Entity              = require("Core.ECS.Entity")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local Materials           = require("Shared.Registries.Materials")

local Primitive           = require("Shared.Gen.Primitive")
local GenUtil             = require("Core.ECS.Mesh.Util.GenUtil")
local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local Loaded = require("Shared.Helpers.Loaded")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local SpatialComponents   = require("Modules.Spatial.Components")
local Eclipses = require("Modules.CelestialObjects.Managers.Eclipses")

---@class SolarSystemVisualizer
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

--- A color from hue, saturation and lightness ranges, as the shader wants it
--- (before its tone curve: lightness 0.1 comes out dark, 0.3 bright).
---@param rng RNG
---@param h1 number hue range
---@param h2 number
---@param s1 number saturation range
---@param s2 number
---@param l1 number lightness range
---@param l2 number
---@return Vec3f
local function hsl(rng, h1, h2, s1, s2, l1, l2)
    local c = Color.FromHSL(rng:getUniformRange(h1, h2), rng:getUniformRange(s1, s2), rng:getUniformRange(l1, l2))
    return Vec3f(c.r, c.g, c.b)
end

local PT = Enums.Gen.PlanetTypes

--- How each planet type looks (planet.glsl's MaterialParams): its four
--- colors and what it has of sea, cloud, ice, bands and glow, and how thick
--- its air looks (`atmoScale`: how thick, a thick one hazes the whole face;
--- `atmoTint`: its colour, x the Rayleigh coefficients, (1, 1, 1) a blue
--- sky, more red than blue an orange haze). `rng` is the planet's own, apart from the one its
--- terrain is drawn from.
---@class PlanetLook
---@field atmoScale? number
---@field atmoTint? Vec3f
---@field color1? Vec3f
---@field color2? Vec3f
---@field color3? Vec3f
---@field color4? Vec3f
---@field seaLevel? number
---@field oceanColor? Vec3f
---@field cloudCover? number
---@field highlands? number
---@field iceCaps? number
---@field [string] unknown

---@type table<string, fun(rng: RNG): PlanetLook>
local LOOKS = {
    [PT.Ocean] = function(rng)
        return { atmoScale = 1.1, color1 = hsl(rng, 0.22, 0.3, 0.35, 0.5, 0.1, 0.14), color2 = hsl(rng, 0.09, 0.12, 0.35, 0.45, 0.15, 0.19),
                 color3 = hsl(rng, 0.25, 0.3, 0.3, 0.4, 0.08, 0.11), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.3, oceanColor = Vec3f(0.01, 0.07, 0.2), cloudCover = 0.9, highlands = 0.4, iceCaps = 0.14 }
    end,
    [PT.Desert] = function(rng)
        return { atmoTint = Vec3f(1.8, 1.0, 0.45), atmoScale = 1.02, color1 = hsl(rng, 0.06, 0.09, 0.6, 0.75, 0.12, 0.16), color2 = hsl(rng, 0.02, 0.05, 0.6, 0.75, 0.08, 0.11),
                 color3 = hsl(rng, 0.09, 0.12, 0.4, 0.5, 0.17, 0.2), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.1, highlands = 0.6, iceCaps = 0.04 }
    end,
    [PT.Icy] = function(rng)
        return { atmoTint = Vec3f(0.9, 1.0, 1.1), atmoScale = 1.03, color1 = hsl(rng, 0.54, 0.6, 0.2, 0.3, 0.16, 0.2), color2 = hsl(rng, 0.5, 0.56, 0.25, 0.35, 0.1, 0.13),
                 color3 = hsl(rng, 0.55, 0.6, 0.1, 0.15, 0.24, 0.27), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.6, oceanColor = Vec3f(0.45, 0.6, 0.72), cloudCover = 0.25, highlands = 0.5, iceCaps = 0.4 }
    end,
    [PT.Barren] = function(rng)
        return { atmoScale = 1.02, color1 = hsl(rng, 0.05, 0.1, 0.05, 0.12, 0.1, 0.13), color2 = hsl(rng, 0.05, 0.1, 0.05, 0.12, 0.06, 0.08),
                 color3 = hsl(rng, 0.05, 0.1, 0.03, 0.06, 0.16, 0.19), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.0, highlands = 0.5 }
    end,
    [PT.Lava] = function(rng)
        return { atmoTint = Vec3f(3.0, 0.9, 0.3), atmoScale = 1.02, color1 = hsl(rng, 0.0, 0.04, 0.1, 0.2, 0.04, 0.06), color2 = hsl(rng, 0.0, 0.05, 0.15, 0.25, 0.06, 0.08),
                 color3 = hsl(rng, 0.03, 0.06, 0.2, 0.3, 0.09, 0.11), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.25, cloudTint = Vec3f(0.4, 0.36, 0.34), highlands = 0.3,
                 glowColor = Vec3f(1.0, 0.25, 0.02), glow = 1.0 }
    end,
    [PT.Toxic] = function(rng)
        return { atmoTint = Vec3f(2.6, 1.6, 0.3), atmoScale = 1.04, color1 = hsl(rng, 0.11, 0.15, 0.5, 0.65, 0.1, 0.13), color2 = hsl(rng, 0.08, 0.11, 0.5, 0.6, 0.07, 0.1),
                 color3 = Vec3f(0, 0, 0), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 2.2, cloudTint = Vec3f(0.6, 0.48, 0.14) }
    end,
    [PT.GasGiant] = function(rng)
        return { atmoTint = Vec3f(2.2, 1.4, 0.6), atmoScale = 1.02, color1 = hsl(rng, 0.07, 0.1, 0.5, 0.65, 0.13, 0.17), color2 = hsl(rng, 0.03, 0.07, 0.6, 0.75, 0.08, 0.11),
                 color3 = hsl(rng, 0.1, 0.13, 0.35, 0.5, 0.18, 0.21), color4 = hsl(rng, 0.02, 0.05, 0.5, 0.65, 0.05, 0.08),
                 style = 1, seaLevel = 1.0, cloudCover = 0.0 }
    end,
    [PT.IceGiant] = function(rng)
        return { atmoTint = Vec3f(0.6, 1.0, 1.1), atmoScale = 1.02, color1 = hsl(rng, 0.5, 0.55, 0.5, 0.65, 0.12, 0.15), color2 = hsl(rng, 0.56, 0.61, 0.6, 0.75, 0.08, 0.11),
                 color3 = hsl(rng, 0.48, 0.52, 0.35, 0.45, 0.17, 0.2), color4 = hsl(rng, 0.6, 0.64, 0.6, 0.75, 0.05, 0.08),
                 style = 1, seaLevel = 1.0, cloudCover = 0.0 }
    end,
    -- Earth-like: the colors the terrain was always drawn in, with some
    -- high ground and a little polar ice
    [PT.Rocky] = function(_rng) return { highlands = 0.25, iceCaps = 0.1 } end,

    -- A hot Jupiter: dark banded soot by day, the night side aglow with its heat
    [PT.HotJupiter] = function(rng)
        return { atmoTint = Vec3f(3.0, 1.0, 0.4), atmoScale = 1.04, color1 = hsl(rng, 0.0, 0.04, 0.4, 0.55, 0.06, 0.09), color2 = hsl(rng, 0.03, 0.07, 0.45, 0.6, 0.04, 0.06),
                 color3 = hsl(rng, 0.06, 0.09, 0.3, 0.45, 0.1, 0.13), color4 = hsl(rng, 0.95, 1.0, 0.4, 0.5, 0.03, 0.05),
                 style = 1, seaLevel = 1.0, cloudCover = 0.0,
                 glowColor = Vec3f(0.9, 0.22, 0.05), glow = 0.45, glowMode = 1 }
    end,
    -- A super-puff: pale, soft bands under a haze
    [PT.SuperPuff] = function(rng)
        local h = rng:getUniformRange(0.0, 0.88)
        return { atmoTint = Vec3f(1.2, 1.1, 1.0), atmoScale = 1.08, color1 = hsl(rng, h, h + 0.04, 0.2, 0.3, 0.2, 0.24), color2 = hsl(rng, h + 0.03, h + 0.07, 0.25, 0.35, 0.17, 0.2),
                 color3 = hsl(rng, h, h + 0.05, 0.1, 0.2, 0.25, 0.28), color4 = hsl(rng, h + 0.05, h + 0.1, 0.2, 0.3, 0.14, 0.17),
                 style = 1, seaLevel = 1.0, cloudCover = 1.6, cloudTint = Vec3f(0.85, 0.82, 0.8) }
    end,
    -- An eyeball: desert face-on (color1/2), green ring (color3/4), ice beyond
    [PT.Eyeball] = function(rng)
        return { atmoTint = Vec3f(1.1, 1.0, 0.9), atmoScale = 1.06, color1 = hsl(rng, 0.05, 0.09, 0.55, 0.7, 0.13, 0.17), color2 = hsl(rng, 0.02, 0.05, 0.55, 0.7, 0.09, 0.12),
                 color3 = hsl(rng, 0.22, 0.3, 0.35, 0.5, 0.09, 0.12), color4 = hsl(rng, 0.25, 0.33, 0.3, 0.45, 0.06, 0.09),
                 style = 2, seaLevel = 0.45, oceanColor = Vec3f(0.01, 0.08, 0.18), cloudCover = 0.45, highlands = 0.0 }
    end,
    -- Iron: bright bare metal, sharp highlights
    [PT.Iron] = function(rng)
        return { atmoScale = 1.02, color1 = hsl(rng, 0.55, 0.62, 0.04, 0.08, 0.16, 0.19), color2 = hsl(rng, 0.03, 0.07, 0.15, 0.25, 0.1, 0.12),
                 color3 = hsl(rng, 0.55, 0.6, 0.03, 0.06, 0.22, 0.25), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.0, highlands = 0.6,
                 sparkle = 0.5, sparkleColor = Vec3f(0.9, 0.92, 1.0) }
    end,
    -- A Titan: orange haze over dark methane lakes
    [PT.Methane] = function(rng)
        return { atmoTint = Vec3f(3.2, 1.2, 0.25), atmoScale = 1.05, color1 = hsl(rng, 0.07, 0.1, 0.4, 0.55, 0.1, 0.13), color2 = hsl(rng, 0.05, 0.08, 0.4, 0.5, 0.06, 0.09),
                 color3 = hsl(rng, 0.09, 0.12, 0.3, 0.4, 0.14, 0.17), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.55, oceanColor = Vec3f(0.03, 0.025, 0.02), cloudCover = 1.7, cloudTint = Vec3f(0.85, 0.5, 0.18),
                 highlands = 0.3, iceCaps = 0.08 }
    end,
    -- Carbon: graphite and tar, glinting with diamond
    [PT.Carbon] = function(rng)
        return { atmoTint = Vec3f(1.5, 1.2, 0.9), atmoScale = 1.03, color1 = hsl(rng, 0.6, 0.7, 0.03, 0.08, 0.05, 0.07), color2 = hsl(rng, 0.05, 0.1, 0.1, 0.2, 0.03, 0.05),
                 color3 = hsl(rng, 0.6, 0.65, 0.03, 0.06, 0.1, 0.12), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.6, oceanColor = Vec3f(0.012, 0.01, 0.008), cloudCover = 0.3, cloudTint = Vec3f(0.45, 0.42, 0.4),
                 highlands = 0.5, sparkle = 1.0, sparkleColor = Vec3f(0.85, 0.95, 1.0) }
    end,
    -- Hycean: deep warm ocean, a thick pale hydrogen sky
    [PT.Hycean] = function(rng)
        return { atmoTint = Vec3f(0.9, 1.0, 1.0), atmoScale = 1.12, color1 = hsl(rng, 0.45, 0.5, 0.3, 0.4, 0.08, 0.1), color2 = hsl(rng, 0.42, 0.48, 0.3, 0.4, 0.1, 0.12),
                 color3 = Vec3f(0, 0, 0), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.05, oceanColor = hsl(rng, 0.5, 0.56, 0.7, 0.85, 0.08, 0.12), cloudCover = 1.25,
                 cloudTint = Vec3f(0.9, 0.95, 1.0) }
    end,
    -- Shattered: dark crust split by glowing fissures
    [PT.Shattered] = function(rng)
        return { atmoTint = Vec3f(2.5, 1.0, 0.4), atmoScale = 1.02, color1 = hsl(rng, 0.02, 0.06, 0.1, 0.2, 0.06, 0.08), color2 = hsl(rng, 0.0, 0.04, 0.1, 0.2, 0.04, 0.06),
                 color3 = hsl(rng, 0.05, 0.08, 0.1, 0.15, 0.1, 0.12), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.0, highlands = 0.4,
                 glowColor = Vec3f(1.0, 0.42, 0.08), glow = 1.3, glowMode = 4 }
    end,
    -- Crystal: pale spires, a prismatic sheen, glints everywhere
    [PT.Crystal] = function(rng)
        local h = rng:getUniformRange(0.45, 0.85)
        return { atmoTint = Vec3f(1.0, 0.8, 1.3), atmoScale = 1.04, color1 = hsl(rng, h, h + 0.05, 0.2, 0.35, 0.18, 0.22), color2 = hsl(rng, h + 0.05, h + 0.1, 0.25, 0.4, 0.12, 0.15),
                 color3 = hsl(rng, h, h + 0.05, 0.1, 0.2, 0.26, 0.3), color4 = Vec3f(0, 0, 0),
                 seaLevel = 1.0, cloudCover = 0.35, cloudTint = Vec3f(0.85, 0.9, 1.0), highlands = 0.7,
                 sparkle = 1.2, sparkleColor = Vec3f(0.9, 0.95, 1.0), prism = 0.45 }
    end,
    -- Living: overgrown land and teeming shallows, glowing after dark
    [PT.Living] = function(rng)
        local h = rng:getUniformRange(0.2, 0.42)
        local bio = Color.FromHSL(rng:getUniformRange(0.42, 0.6), 0.9, 0.55)
        return { atmoTint = Vec3f(0.8, 1.1, 1.0), atmoScale = 1.1, color1 = hsl(rng, h, h + 0.05, 0.5, 0.65, 0.08, 0.11), color2 = hsl(rng, h - 0.05, h, 0.45, 0.6, 0.05, 0.08),
                 color3 = hsl(rng, h + 0.05, h + 0.1, 0.4, 0.55, 0.11, 0.14), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.5, oceanColor = Vec3f(0.0, 0.08, 0.12), cloudCover = 0.8, highlands = 0.3, iceCaps = 0.05,
                 glowColor = Vec3f(bio.r, bio.g, bio.b), glow = 0.7, glowMode = 3 }
    end,
    -- An ecumenopolis: grey city to the poles, a few districts still lit
    [PT.Ecumenopolis] = function(rng)
        return { atmoTint = Vec3f(1.6, 1.2, 0.8), atmoScale = 1.06, color1 = hsl(rng, 0.55, 0.62, 0.04, 0.08, 0.12, 0.15), color2 = hsl(rng, 0.05, 0.1, 0.08, 0.15, 0.08, 0.1),
                 color3 = hsl(rng, 0.08, 0.12, 0.2, 0.3, 0.06, 0.08), color4 = Vec3f(0, 0, 0),
                 seaLevel = 0.75, oceanColor = Vec3f(0.02, 0.04, 0.05), cloudCover = 0.55, cloudTint = Vec3f(0.7, 0.68, 0.65),
                 highlands = 0.4, glowColor = Vec3f(1.0, 0.72, 0.38), glow = 1.1, glowMode = 2 }
    end,
}

---@param entity Entity
---@param physicsWorld Physics
function SolarSystemVisualizer:_materializePlanet(entity, physicsWorld)
    local seedCmp = entity:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    local planetRNG = RNG.Create(seed)

    local mesh = Primitive.IcoSphere(5)
    local meshAtmo = Primitive.IcoSphere(5, 1.5)
    meshAtmo:computeNormals()
    meshAtmo:invert()

    -- Generate procedural planet colors
    ---@param rng RNG
    ---@return Vec3f
    local genColor = function(rng)
        local h = rng:getUniformRange(0, 0.5)
        local l = Math.Saturate(rng:getUniformRange(0.2, 0.3) + 0.05 * rng:getExp())
        local s = rng:getUniformRange(0.1, 0.3)
        local c = Color.FromHSL(h, s, l)
        return Vec3f(c.r, c.g, c.b)
    end

    ---@type PlanetGenOptions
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

    -- Its type's look on top (a planet with no type keeps the look above).
    -- Drawn from an RNG of its own, so the terrain is the same either way.
    local typeCmp = entity:get(CoreComponents.Type)
    local planetType = typeCmp and typeCmp:getSubtype()
    local look = planetType and LOOKS[planetType] and LOOKS[planetType](RNG.Create(seed + 7919))
    if look then
        for key, value in pairs(look) do genOptions[key] = value end
    end
    -- No air, no halo, and only a breath of the surface's own scattering
    local airless = planetType ~= nil and not entity:get(CelestialComponents.Atmosphere)
    if airless then genOptions.atmoScale = 1.03 end

    -- Full resolution for the two planets with stations by them, half for
    -- the rest: each is a cube map of its own (1024: ~64 MB with mips)
    local texRes = Config.game.planetTexRes or 1024
    if self.planetsMade then
        self.planetsMade = self.planetsMade + 1
        if self.planetsMade > 2 then texRes = math.max(256, math.floor(texRes / 2)) end
    end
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
    local meshes = { { mesh = mesh, material = matPlanet } }
    if not airless then meshes[#meshes + 1] = { mesh = meshAtmo, material = matAtmo } end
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

    -- Moon color palette
    local bodies = {
        { highland = Vec3f(0.72, 0.72, 0.72), maria = Vec3f(0.25, 0.25, 0.25) },
        { highland = Vec3f(0.74, 0.72, 0.68), maria = Vec3f(0.28, 0.27, 0.24) },
        { highland = Vec3f(0.76, 0.74, 0.70), maria = Vec3f(0.30, 0.28, 0.25) },
    }
    local body = moonRNG:choose(bodies)

    ---@param color Vec3f
    ---@param rng RNG
    ---@param amount number
    ---@return Vec3f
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

    -- Full resolution (capped at 512: ~16 MiB with mips) for the first two moons,
    -- half for the rest (~4 MiB at 256), matching _materializePlanet.
    local texRes = math.min(Config.game.moonTexRes or 512, 512)
    if self.moonsMade then
        self.moonsMade = self.moonsMade + 1
        if self.moonsMade > 2 then texRes = math.max(256, math.floor(texRes / 2)) end
    end
    local texSurface = GenUtil.ShaderToTexCube(texRes, TexFormat.RGBA16F, 'gen/moon', {
        seed              = moonRNG:getUniform(),
        craterDensity     = moonOptions.craterDensity,
        craterSharpness   = moonOptions.craterSharpness,
        mariaAmount       = moonOptions.mariaAmount,
        mountainHeight    = moonOptions.mountainHeight,
        mountainScale     = moonOptions.mountainScale,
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
    PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, 1, sigma, planetScale)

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
    if parentEntity then Eclipses.setRing(parentEntity, entity, innerRadius, outerRadius) end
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
