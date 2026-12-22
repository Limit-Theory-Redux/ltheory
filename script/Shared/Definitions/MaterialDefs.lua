-- Types --
local MaterialType = require("Shared.Types.MaterialType")

local CelestialComponents = require("Modules.CelestialObjects.Components")

-- Loaded at the first draw that needs them (they need the scene's modules),
-- once, not looked up in `require` for every draw
---@type { fill: fun(entity: Entity, user: DrawUserBuffer, first: integer), fillRing: fun(planet: Entity, user: DrawUserBuffer, slot: integer) }|nil
local EclipsesModule
---@type { Type: TypeComponent }|nil
local CoreComponentsModule
local function eclipses()
    EclipsesModule = EclipsesModule or require("Modules.CelestialObjects.Managers.Eclipses")
    return EclipsesModule
end
local function coreComponents()
    CoreComponentsModule = CoreComponentsModule or require("Modules.Core.Components")
    return CoreComponentsModule
end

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
    shader   = { "wvp_asteroid", "material/asteroid" },
    state    = { blend = BlendMode.Disabled },
    textures = {
        texDiffuse = { tex = Cache.Texture('rock') },
    },
    -- drawUser[0]: xyz = mineral albedo tint, w = roughness
    -- drawUser[1]: xyz = non-uniform local shape scale, w = fracture crevice glow
    ---@param entity Entity
    ---@param user DrawUserBuffer
    perDraw  = function(entity, user)
        ---@cast entity Entity
        local AsteroidVisuals = require("Shared.Helpers.AsteroidVisuals")
        local st = AsteroidVisuals.getEntityState(entity)
        if st then
            user[0].x, user[0].y, user[0].z, user[0].w = st.r, st.g, st.b, st.roughness
            user[1].x, user[1].y, user[1].z, user[1].w = st.sx, st.sy, st.sz, st.crackGlow or 0.0
        else
            user[0].x, user[0].y, user[0].z, user[0].w = 1.0, 1.0, 1.0, 1.0
            user[1].x, user[1].y, user[1].z, user[1].w = 1.0, 1.0, 1.0, 0.0
        end
    end,
}

local metalTextures = {
    texDiffuse = { tex = Cache.Texture('metal/01_d', false, true) },
    texNormal  = { tex = Cache.Texture('metal/01_n') },
    texSpec    = { tex = Cache.Texture('metal/01_s') },
}

---@type CloakVisuals|nil
local cloakVisuals
---@param entity Entity|nil
---@param user DrawUserBuffer
local function metalDraw(entity, user)
    cloakVisuals = cloakVisuals or require("Shared.Helpers.CloakVisuals")
    cloakVisuals.fillDrawUser(entity, user)
end

---@class Materials
---@field Metal MaterialType
MaterialType {
    name     = "Metal",
    shader   = { "wvp", "material/metal" },
    state    = { blend = BlendMode.Disabled },
    defaults = { diffuseTint = Vec3f(1.0, 1.0, 1.0) },
    textures = metalTextures,
    perDraw  = metalDraw,
}

-- Shared meshes can be drawn by ships at different throttle settings.
-- The preview renderer has no flight state and shows a cold, closed nozzle.
---@type EnginePlumeSystem|nil
local plumeSystem
---@param entity Entity|nil
---@param user DrawUserBuffer
local function driveDraw(entity, user)
    plumeSystem = plumeSystem or require("Modules.Rendering.Systems.EnginePlumeSystem")
    local id = entity and entity.id
    local st = id and plumeSystem.state[id]
    user[0].x = st and st.aperture or 0
    user[0].y = st and st.heat or 0
    user[0].z = st and st.throttle or 0
    user[0].w = (tonumber(id) or 0) % 101
    metalDraw(entity, user)
end

---@class Materials
---@field DriveMetal MaterialType
MaterialType {
    name     = "DriveMetal",
    shader   = { "wvp_drive", "material/metal" },
    state    = { blend = BlendMode.Disabled },
    defaults = { diffuseTint = Vec3f(1.0, 1.0, 1.0) },
    textures = metalTextures,
    perDraw  = driveDraw,
}

---@class Materials
---@field DriveGlow MaterialType
MaterialType {
    name     = "DriveGlow",
    shader   = { "wvp_drive", "material/driveglow" },
    state    = { blend = BlendMode.Disabled },
    defaults = { color = Vec3f(1.0, 1.0, 1.0) },
    perDraw  = driveDraw,
}

---@class Materials
---@field DebugColor MaterialType
MaterialType {
    name     = "DebugColor",
    shader   = { "wvp", "material/solidcolor" },
    state    = { blend = BlendMode.Disabled },
    defaults = { color = Vec3f(1.0, 0.0, 1.0) },
    perDraw  = metalDraw,
}

---@class Materials
---@field Beacon MaterialType
MaterialType {
    name     = "Beacon",
    shader   = { "wvp", "material/beacon" },
    state    = { blend = BlendMode.Disabled },
    defaults = { color = Vec3f(1.0, 0.85, 0.4) },
    perDraw  = metalDraw,
}

---@class Materials
---@field PlanetSurface MaterialType
-- Per instance: color1..4, atmoScale and the look of its type (from the planet's gen
-- options, PlanetMaterials.planet; the shaders derive rPlanet/rAtmo from the draw's
-- scale, so a rescaled body stays right). The defaults are the look before there were
-- planet types: a material that sets none of the type's fields looks as it always did.
MaterialType {
    name     = "PlanetSurface",
    timedPass = "Planet",
    shader   = { "wvp", "material/planet" },
    state    = { blend = BlendMode.Disabled },
    defaults = {
        heightMult = 1.0,
        cloudCover = 1.0,
        oceanColor = Vec3f(0.01, 0.13, 0.20),
        seaLevel   = 0.8,
        cloudTint  = Vec3f(1.0, 1.0, 1.0),
        atmoTint   = Vec3f(1.0, 1.0, 1.0),
    },
    textures = {
        surface = { sampler = Samplers.LinearMipClamp }, -- set per planet
    },
    -- drawUser[0].x: the time of the cloud motion; [1..3]: the moons that
    -- can shadow it; [4], [5].x: its ring's plane and band, for the ring's
    -- shadow (Eclipses)
    ---@param entity Entity
    ---@param user DrawUserBuffer
    perDraw  = function(entity, user)
        ---@cast entity Entity
        user[0].x = entity:get(CelestialComponents.Simulation.CloudMotion):getTime()
        local Eclipses = eclipses()
        Eclipses.fill(entity, user, 1)
        Eclipses.fillRing(entity, user, 4)
    end,
}

---@class Materials
---@field PlanetAtmosphere MaterialType
-- Per instance: atmoScale, atmoTint.
MaterialType {
    name   = "PlanetAtmosphere",
    timedPass = "Atmosphere",
    shader = { "wvp", "material/atmosphere" },
    state  = { blend = BlendMode.Alpha },
    defaults = { atmoTint = Vec3f(1.0, 1.0, 1.0) },
}

---@class Materials
---@field PlanetRing MaterialType
-- Per instance: rMin, rMax, ringHeight, planetRadius, seed; sceneDepth bound automatically.
MaterialType {
    name     = "PlanetRing",
    timedPass = "PlanetRing",
    shader   = { "wvp", "material/planetring" },
    state    = {
        blend      = BlendMode.Alpha,
        cull       = CullFace.Front,
        depthTest  = false,
        depthWrite = false,
    },
    defaults = {
        ringHeight    = 50,
        planetRadius  = 0,
        rotationSpeed = 2.0,
        twistFactor   = 0.25,
        enableDebug   = 0,
        debugMode     = 0,
        layers        = 1,
    },
    textures = {
        sceneDepth = { sampler = Samplers.Point },
    },
    -- drawUser[0].x: the time of the ring rotation
    ---@param entity Entity
    ---@param user DrawUserBuffer
    perDraw  = function(entity, user)
        ---@cast entity Entity
        user[0].x = entity:get(CelestialComponents.Simulation.PlanetaryRingMotion):getTime()
    end,
}

---@class Materials
---@field GasCloud MaterialType
-- True 3D raymarched volumetric gas cloud (`gascloud.glsl`), drawn inside a
-- front-culled unit sphere scaled to the cloud's live shrinking radius.
MaterialType {
    name     = "GasCloud",
    shader   = { "wvp", "material/gascloud" },
    state    = {
        blend      = BlendMode.Alpha,
        cull       = CullFace.Front,
        depthTest  = false,
        depthWrite = false,
    },
    defaults = {
        primaryColor = Vec3f(0.35, 0.72, 1.00),
        seed         = 1.0,
        accentColor  = Vec3f(0.75, 0.92, 1.00),
        density      = 1.0,
    },
    textures = {
        sceneDepth = { sampler = Samplers.Point },
    },
    -- drawUser[0]: x = time, y = fill (0..1), z = fade (0..1), w = harvestPulse (0..1)
    ---@param entity Entity
    ---@param user DrawUserBuffer
    perDraw  = function(entity, user)
        ---@cast entity Entity
        local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
        local t, fill, fade, pulse = ResourceZones.gasVisualParams(entity)
        user[0].x, user[0].y, user[0].z, user[0].w = t, fill, fade, pulse
    end,
}

---@class Materials
---@field MoonSurface MaterialType
-- Per instance: highlandColor and mariaColor.
MaterialType {
    name     = "MoonSurface",
    shader   = { "wvp", "material/moon" },
    state    = { blend = BlendMode.Disabled },
    defaults = { heightMult = 0.03, enableAtmosphere = 0.0 },
    textures = {
        surface = { sampler = Samplers.LinearMipClamp }, -- set per moon
    },
    -- drawUser[1..3]: its planet and sibling moons that can shadow it (Eclipses)
    perDraw  = function(entity, user)
        ---@cast entity Entity
        eclipses().fill(entity, user, 1)
    end,
}

---@class Materials
---@field Star MaterialType
MaterialType {
    name     = "Star",
    shader   = { "wvp", "material/star" },
    state    = { blend = BlendMode.Disabled },
    textures = {
        sunTex = { tex = Cache.Texture('surface/2k_sun') },
    },
    -- drawUser[0].x: time, [0].y: starTemp, [1].xyz: starTint
    ---@param entity Entity
    ---@param user DrawUserBuffer
    perDraw  = function(entity, user)
        ---@cast entity Entity
        local CoreComponents = coreComponents()
        user[0].x = Engine:getTime()

        local lumCmp = entity:get(CelestialComponents.Luminosity)
        local luminosity = lumCmp and lumCmp:getLuminosity() or 1.0
        user[0].y = 1.0 + math.log(math.max(0.1, luminosity)) * 0.3

        local typeCmp = entity:get(CoreComponents.Type)
        local starType = typeCmp and typeCmp:getSubtype() or "MainSequence"
        if starType == "RedGiant" then
            user[1].x, user[1].y, user[1].z = 1.0, 0.3, 0.1
        elseif starType == "WhiteDwarf" then
            user[1].x, user[1].y, user[1].z = 0.8, 0.85, 1.0
        else
            user[1].x, user[1].y, user[1].z = 1.0, 0.85, 0.6
        end
    end,
}

---@class Materials
---@field StarCorona MaterialType
-- Analytical star corona, pulsar beams, flares, wind nebula, and protostar disc
-- drawn additively on an inward-facing shell (`starcorona.glsl`).
MaterialType {
    name     = "StarCorona",
    timedPass = "StarCorona",
    shader   = { "wvp", "material/starcorona" },
    state    = { blend = BlendMode.Additive, cull = CullFace.Front, depthWrite = false },
    defaults = {
        color    = Vec3f(1.0, 0.85, 0.6),
        activity = 0.7,
        halo     = 4.0,
        seed     = 0.0,
        beams    = 0.0,
        spin     = 0.0,
        tilt     = 0.0,
        flares   = 0.0,
        wind     = 0.0,
        disc        = 0.0,
        prominences = 0.65,
    },
    ---@param _entity Entity|nil
    ---@param user DrawUserBuffer
    perDraw  = function(_entity, user)
        user[0].x = Engine:getTime()
    end,
}
