-- Types --
---@type MaterialType
local MaterialType = require("Shared.Types.MaterialType")

local CelestialComponents = require("Modules.CelestialObjects.Components")
local SimClock = require("Shared.Helpers.SimClock")
local RockScanLook = require("Shared.Rendering.RockScanLook")
local HullCut = require("Shared.Rendering.HullCut")

-- Every material is a `MaterialType`: the shader, the fixed-function state
-- (the blend mode picks the scene bucket; cull and depth default to those of
-- the scene pass of the bucket), the `MaterialParams` defaults, default
-- textures and an optional `perDraw` callback.
--
--   * `MaterialParams` (shader group 1) is written once per instance:
--     `local p = mat:params(); p.heightMult = 2; mat:commit()`.
--   * `perDraw(entity, user)` fills `drawUser` (a `Vec4f[7]`, shader group 2)
--     of each drawn mesh, for values that change from frame to frame or from
--     entity to entity. It runs only for the meshes that survive culling.
--   * `mWorld`, `mWorldIT` and the body's scale (`drawScale.x`) are in the
--     draw block for every mesh, no callback needed.
--
-- See res/shader/include/draw_block.glsl.

---@class Materials
---@field Asteroid MaterialType
MaterialType {
    name     = "Asteroid",
    shader   = { "wvp", "material/asteroid" },
    state    = { blend = BlendMode.Disabled },
    textures = {
        texDiffuse = { tex = Cache.Texture('rock') },
    },
}

---@class Materials
---@field AsteroidProc MaterialType
-- A procedural asteroid (AsteroidProcMesh): surfA..E per variant, written by
-- AsteroidProcMesh.writeSurface (the defaults are a plain S-type rock). Per draw: drawUser[0].x
-- how fine its ground is, by the Asteroid Detail setting.
local UserSettings
MaterialType {
    name     = "AsteroidProc",
    shader   = { "wvp", "material/asteroid_proc" },
    state    = { blend = BlendMode.Disabled },
    defaults = {
        surfA = Vec4f(1.0, 0.0, 0.5, 0.0),
        surfB = Vec4f(0.178, 0.157, 0.133, 0.9),
        surfC = Vec4f(0.196, 0.169, 0.139, 0.0),
        surfD = Vec4f(0.5, 0.3, 0.5, 10000),
        surfE = Vec4f(0.4, 0.4, 0.6, 0.35),
        veinXform = Vec4f(0, 0, 0, 0),
        own = Vec4f(0, 0, 0, 0),
    },
    textures = {
        texNoise   = { sampler = Samplers.LinearMipRepeat }, -- as texVeins
        texVeins   = { sampler = Samplers.LinearClamp }, -- AsteroidOre.writeMaterial sets it
    },
    perDraw = function(_, user)
        UserSettings = UserSettings or require("Shared.UserSettings")
        user[0].x = UserSettings.asteroidGround()
    end,
}

---@class Materials
---@field AsteroidScan MaterialType
-- The scan view over an `AsteroidProc` rock, drawn on its mesh (`RockScanLayer` writes it from the rock's own
-- material); as the rock, from both sides: some of its stones' faces are turned inward. Per draw: drawUser[0].x how
-- far it has come over the rock, 0..1.
MaterialType {
    name     = "AsteroidScan",
    shader   = { "wvp", "material/asteroid_scan" },
    state    = { blend = BlendMode.Alpha },
    textures = {
        texNoise = { sampler = Samplers.LinearMipRepeat },
        texVeins = { sampler = Samplers.LinearClamp },
    },
    perDraw  = function(entity, user)
        user[0].x = RockScanLook.shownOn(entity)
    end,
}

---@class Materials
---@field Metal MaterialType
MaterialType {
    name     = "Metal",
    shader   = { "wvp", "material/metal" },
    state    = { blend = BlendMode.Disabled },
    -- The paint stripes (`paintAttrib`, `paintColor`) were never set from Lua;
    -- zero is what the shader has always run with.
    textures = {
        texDiffuse = { tex = Cache.Texture('metal/01_d') },
        texNormal  = { tex = Cache.Texture('metal/01_n') },
        texSpec    = { tex = Cache.Texture('metal/01_s') },
    },
    -- drawUser[5], drawUser[6]: the plane that cuts it (`HullCut`).
    perDraw    = HullCut.write,
}

-- What the hull's per-draw reads, resolved on its first draw (they load after the materials), so no
-- draw goes through `require`.
local Salvage, HullMaterials

---@class Materials
---@field ShipHull MaterialType
-- A generated hull, procedural over the metal: plating, paint, accent stripes, lit windows and
-- engine glow (res/shader/fragment/material/shiphull.glsl). Per design: the hull style's colours
-- and the design's seed (`panel.w`), see ShipGenerator; per ship: whether it is burnt out, its
-- damage, and its age and upkeep (its wear).
MaterialType {
    name     = "ShipHull",
    shader   = { "wvp", "material/shiphull" },
    state    = { blend = BlendMode.Disabled },
    defaults = {
        hullColor   = Vec4f(0.45, 0.47, 0.5, 0.6),
        accentColor = Vec4f(0.8, 0.45, 0.15, 0.0),
        panel       = Vec4f(5.0, 0.25, 0.35, 0.0),
        windows     = Vec4f(1.8, 0.35, 2.0, 0.0),
        glowColor   = Vec4f(1.0, 0.8, 0.5, 4.0),
        engine      = Vec4f(0.4, 0.7, 1.0, 3.5),
        features    = Vec4f(1.0, 1.0, 0.0, 0.3),
        pattern     = Vec4f(0.0, 0.25, 0.0, 0.0),
        livery      = Vec4f(0.0, 10.0, 0.0, 0.0),
        liveryColor = Vec4f(0.3, 0.3, 0.3, 0.0),
    },
    textures = {
        texDiffuse = { tex = Cache.Texture('metal/01_d') },
        texNormal  = { tex = Cache.Texture('metal/01_n') },
        texSpec    = { tex = Cache.Texture('metal/01_s') },
    },
    -- drawUser[0]: x 1 for a burnt-out hull (a wreck's hulk), y seconds since it burnt (its embers
    -- cool), 0 for a ship in service. drawUser[1]: x its damage (0..1), y seconds since it was last
    -- hit, z where its scorch lies (`HullDamageComponent`); 0 for a whole hull. drawUser[2]: x its
    -- age (0..1), y its upkeep (0..1), z where its patches and chips lie, w 1 for a turret (its
    -- ship's wear, its muzzles scorched; `HullMaterials.wearOf`). drawUser[3]: the colour its emitters
    -- glow in, w its brightness (a laser turret's), 0 for none (`HullMaterials.emitterOf`). drawUser[4]:
    -- x how hard its drives burn, y how hot their bells are (0..1; `HullMaterials.drivesOf`). drawUser[5],
    -- drawUser[6]: the plane that cuts it on its way through an opening (`HullCut`).
    perDraw  = function(entity, user)
        ---@cast entity Entity
        if not Salvage then
            Salvage = require("Modules.Salvage.Components")
            HullMaterials = require("Shared.Helpers.HullMaterials")
        end
        local burnt = entity:get(Salvage.Burnt)
        if burnt then
            user[0].x, user[0].y = 1, SimClock:now() - burnt:getSince()
        else
            user[0].x, user[0].y = 0, 0
        end
        local damage = entity:get(Salvage.HullDamage)
        if damage then
            user[1].x, user[1].y, user[1].z = damage:getDamage(), math.min(damage:sinceHit(), 1e4), damage:getSeed()
        else
            user[1].x, user[1].y, user[1].z = 0, 1e4, 0
        end
        user[2].x, user[2].y, user[2].z, user[2].w = HullMaterials.wearOf(entity)
        user[3].x, user[3].y, user[3].z, user[3].w = HullMaterials.emitterOf(entity)
        user[4].x, user[4].y = HullMaterials.drivesOf(entity, SimClock:now())
        HullCut.write(entity, user)
    end,
}

---@class Materials
---@field DebugColor MaterialType
MaterialType {
    name     = "DebugColor",
    shader   = { "wvp", "material/solidcolor" },
    state    = { blend = BlendMode.Disabled },
    defaults = { color = Vec3f(1.0, 0.0, 1.0) },
}

---@class Materials
---@field PlanetSurface MaterialType
-- Per instance: a planet's or a moon's look (`PlanetMaterials.planet`: palette, sea, ice, lava,
-- clouds, air, style); the shaders derive rPlanet/rAtmo from the draw's scale, so a rescaled body stays right.
MaterialType {
    name     = "PlanetSurface",
    shader   = { "wvp", "material/planet" },
    state    = { blend = BlendMode.Disabled },
    defaults = { heightMult = 1.0, ringDepth = 1.0 },
    textures = {
        surface = { sampler = Samplers.LinearMipClamp }, -- set per planet
        cityData = { sampler = Samplers.Point },          -- its settlements, set per planet
        cityLights = { sampler = Samplers.LinearMipClamp }, -- its settlements' light maps, set per planet
        climate = { sampler = Samplers.LinearClamp },       -- its climate map (`PlanetClimate`), set per planet
        cloudNoise = { sampler = Samplers.LinearMipRepeat }, -- its clouds' shape close up (`CloudNoise`)
    },
    -- drawUser[0].x: the time of the cloud motion
    perDraw  = function(entity, user)
        ---@cast entity Entity
        local motion = entity:get(CelestialComponents.Simulation.CloudMotion)
        user[0].x = motion and motion:getTime() or 0
    end,
}

---@class Materials
---@field PlanetAtmosphere MaterialType
-- Per instance: atmoScale, the air's sky, haze and thickness (air), and its clouds and weather
-- (`PlanetMaterials.planet`, `PlanetMaterials.weather`).
MaterialType {
    name   = "PlanetAtmosphere",
    shader = { "wvp", "material/atmosphere" },
    state  = { blend = BlendMode.Alpha },
    textures = {
        surface = { sampler = Samplers.LinearMipClamp },
        climate = { sampler = Samplers.LinearClamp },
        cloudNoise = { sampler = Samplers.LinearMipRepeat },
        cloudScreen = { sampler = Samplers.Point }, -- its clouds near the eye, marched this frame (`PlanetClouds`)
        sceneDepth = { sampler = Samplers.Point },  -- the scene's linear depth (`PlanetMaterials.sceneDepth`)
    },
}

---@class Materials
---@field PlanetRing MaterialType
-- Per instance: rMin, rMax, planetRadius, depthScale, ringAlbedo, thickness and seed; enableDebug/debugMode
-- for tests.
MaterialType {
    name     = "PlanetRing",
    shader   = { "wvp", "material/planetring" },
    state    = { blend = BlendMode.Alpha },
    defaults = {
        planetRadius  = 0,    -- no planet: no shadow on the ring, no planetshine
        rotationSpeed = 0,    -- radians per second of the clumps at the inner edge (the belt's rocks stand still)
        thickness     = 0,    -- no volume: the ring is flat at every distance
        depthScale    = 3,    -- its densest zones' optical depth (a dense ring's)
        ringAlbedo    = 0.6,  -- its particles' single-scattering albedo (icy)
        enableDebug   = 0,
        debugMode     = 0,
    },
    -- drawUser[0].x: the time of the ring rotation
    perDraw  = function(entity, user)
        ---@cast entity Entity
        user[0].x = entity:get(CelestialComponents.Simulation.PlanetaryRingMotion):getTime()
    end,
}

---@class Materials
---@field Star MaterialType
-- Per instance: the star's look (`PlanetMaterials.star`: its temperature, convection cells, spots, limb
-- darkening, shape, style).
MaterialType {
    name     = "Star",
    shader   = { "wvp", "material/star" },
    state    = { blend = BlendMode.Disabled },
    -- drawUser[0].x: time
    perDraw  = function(_, user)
        user[0].x = Engine:getTime()
    end,
}

---@class Materials
---@field StarCorona MaterialType
-- Per instance: the star's colour and temperature, its corona, prominences and outer layers, and the
-- shell's size (`PlanetMaterials.star`); drawn on a shell round the star, added to what is behind it.
MaterialType {
    name     = "StarCorona",
    shader   = { "wvp", "material/starcorona" },
    state    = { blend = BlendMode.Additive },
    -- drawUser[0].x: time
    perDraw  = function(_, user)
        user[0].x = Engine:getTime()
    end,
}

---@class Materials
---@field StarGas MaterialType
-- Per instance: what kind of gas, its volume, its star's look and the shell's size
-- (`PlanetMaterials.starGas`); drawn on a shell round the star over what is behind it.
MaterialType {
    name     = "StarGas",
    shader   = { "wvp", "material/stargas" },
    state    = { blend = BlendMode.Alpha },
    textures = {
        gasVolume = { sampler = Samplers.LinearMipClamp }, -- PlanetMaterials.starGas sets them
        fogNoise  = { sampler = Samplers.LinearMipRepeat },
    },
    -- drawUser[0].x: time, .y: how finely it is marched (0..1, by the volumetric quality)
    perDraw  = function(_, user)
        user[0].x = Engine:getTime()
        user[0].y = Math.Clamp(((GameState.render.volumeQuality or 3) - 1) / 2, 0, 1)
    end,
}

---@class Materials
---@field BlackHole MaterialType
-- Per instance: its disc's temperature, brightness and tilt and the shell's size (`PlanetMaterials.star`);
-- its horizon, disc and the sky bent round it, drawn on a shell round it over what is behind it.
MaterialType {
    name     = "BlackHole",
    shader   = { "wvp", "material/blackhole" },
    state    = { blend = BlendMode.Alpha },
    -- drawUser[0].x: time
    perDraw  = function(_, user)
        user[0].x = Engine:getTime()
    end,
}
