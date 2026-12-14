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
    effectQuality       = 3,     -- index into UserSettings.effectQualities (3 = High)
    volumeQuality       = 3,     -- index into UserSettings.volumeQualities (3 = High)
    asteroidDetail      = 3,     -- index into UserSettings.asteroidDetails (3 = Medium)
}

Config.render.window = {
    defaultResX = 1920,
    defaultResY = 1080,
}

--[[
Both showBuffers and cullFace potentially Deprecated
]]                               --
Config.render.debug = {
    showBuffers = false,         -- Used Once in Rendering Pipeline, "Show Deferred Buffers"
}
-- Far bodies as dots (`SceneList:setDots`): a ship, station or rock whose bounding sphere covers only
-- a few pixels isn't drawn as its meshes (sub-pixel triangles, and a scene item per mesh) but as a dot
-- of its size, lit by the star. Radii in pixels at the window's resolution.
Config.render.farDots = {
    enabled = true,
    belowPx = 1.5,     -- a body whose radius covers fewer pixels becomes a dot...
    abovePx = 2.25,    -- ...and stays one until it covers this many
    cullPx  = 0.15,    -- a dot smaller than this isn't drawn
    minPx   = 1.0,     -- the smallest square drawn; a smaller dot is fainter instead
    footprint = 0.5,   -- the dot's width over the bounding sphere's: a hull covers less than its sphere
    brightness = 0.7,  -- of the star's light: a hull's average lit share, seen from afar
}
-- Bodies fade rather than pop (`SceneList:setFade`): a ship, station or rock fades in as it appears
-- (built, woken), and its mesh and its far dot cross-fade, over `seconds`.
Config.render.fade = {
    enabled = true,
    seconds = 0.4,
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
