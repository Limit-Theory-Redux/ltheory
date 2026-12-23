-- Render Settings Moved from 'Render/RenderPipeline' --
Config.render.general = {
    renderScale         = 1.0, -- 0.5-1.0 fraction of physical display resolution
    superSampleRate     = 1,   -- 1.0-2.0
    downSampleRate      = 4,
    deferredLighting    = true,
    fullscreen          = false,
    fullscreenExclusive = false,
    presentMode         = PresentMode.Vsync,
    frustumCulling      = true,

    -- Settings screen values the game applies through `Shared.UserSettings`
    vsync               = false, -- the game's presentation: VSync off
    textureQuality      = 3,     -- index into UserSettings.textureQualities (3 = High, 1024 px)
}

Config.render.window = {
    defaultResX = 1920,
    defaultResY = 1080,
}

-- The lights a ship carries (EnginePlumeSystem): sizes in the ship's
-- radius, strengths per ship radius (a point light falls off as 1/distance,
-- so a light scaled with its ship looks the same on every hull).
Config.render.shipLights = {
    engine   = { radius = 3.0, intensity = 0.21 },  -- behind the stern, with the throttle
    lamp     = { radius = 0.6, intensity = 0.014 }, -- round each glowing part (canopy, nav lights)
    headlamp = {
        enabled = true,
        radius = 60.0, intensity = 2.8,
        cone = 0.906,                               -- cosine of the half angle (25 degrees)
    },
}

-- Dithered fade-in for newly appearing opaque scene bodies (`fade.glsl`).
Config.render.fade = {
    enabled = true,
    seconds = 0.25,
}

-- Screen-space dot substitution for distant rigid-body meshes (`SceneList`).
Config.render.farDots = {
    enabled    = true,
    belowPx    = 1.5,
    abovePx    = 2.25,
    cullPx     = 0.15,
    minPx      = 1.0,
    footprint  = 0.5,
    brightness = 0.7,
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
