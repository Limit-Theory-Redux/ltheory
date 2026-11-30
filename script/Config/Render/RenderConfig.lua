-- Render Settings Moved from 'Render/RenderPipeline' --
Config.render.general = {
    superSampleRate     = 1,   -- 1.0-2.0
    downSampleRate      = 4,
    thrusterLights      = false,
    pulseLights         = false,
    deferredLighting    = true,
    volumetricFog       = true,  -- the raymarched space fog (light/volfog.glsl)
    ambientOcclusion    = true,  -- screen-space ambient occlusion of the ambient light (light/ssao.glsl)
    godRays             = true,  -- screen-space light shafts from the star (light/godray_*.glsl)
    fullscreen          = false,
    fullscreenExclusive = false,
    presentMode         = PresentMode.Vsync,
    frustumCulling      = true,

    -- Settings screen values the game applies through `Shared.UserSettings`
    vsync               = false, -- the game's presentation: VSync off
    brightness          = 0.5,   -- 0-1, 0.5 = the tonemap's own exposure
    textureQuality      = 3,     -- index into UserSettings.textureQualities (3 = High, 1024 px)
}

Config.render.window = {
    defaultResX = 1920,
    defaultResY = 1080,
}

--[[
Both showBuffers and cullFace potentially Depricated
]]                               --
Config.render.debug = {
    showBuffers = false,         -- Used Once in Rendering Pipeline, "Show Deferred Buffers"
}
Config.render.renderState = {
    cullFace = false,            -- Used Once in Rendering Pipeline, "Backface Culling"
}

-- Settings Removed --
--[[
- render.lodScale       -- Unused
- render.wireframe      -- Currently in Config.debug.physics
- render.logZNear       -- Unused
- render.logZFar        -- Unused
]]
