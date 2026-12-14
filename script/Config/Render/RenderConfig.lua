-- Render Settings Moved from 'Render/RenderPipeline' --
Config.render.general = {
    superSampleRate     = 1,   -- 1.0-2.0
    downSampleRate      = 4,
    thrusterLights      = false,
    pulseLights         = false,
    deferredLighting    = true,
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

-- Dithered fade-in for newly appearing opaque scene bodies (`fade.glsl`).
Config.render.fade = {
    enabled = true,
    seconds = 0.25,
}

--[[
Both showBuffers and cullFace potentially Depricated
]]                               --
Config.render.debug = {
    showBuffers = false,         -- Used Once in Rendering Pipeline, "Show Deferred Buffers"
    -- Draw the material types that name a `timedPass` (the planet rings, the
    -- atmospheres) in scene passes of their own, right after their bucket's
    -- pass, so the GPU timings (stats server) show what each costs. Changes
    -- the order of blended draws, so it is for profiling only. Env
    -- MERIDIAN_TIMED_PASSES=1 turns it on (0 off) whatever this says.
    timedPasses = false,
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
