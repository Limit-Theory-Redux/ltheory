-- Render Settings Moved from 'Render/RenderPipeline' --
Config.render.general = {
    superSampleRate     = 1,   -- the scene's size over the window's on each axis: 2 or 4 is supersampling, below 1
                               -- the finished picture is scaled up (filter/upscale)
    leastRenderRate     = 0.5, -- the smallest share of the window's size the scene is drawn at
    upscaleStretch      = 0.8, -- how much longer than wide the upscaling's filter gets along an edge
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
    menuFps             = 60,    -- the frames a second in the menus and while paused (0: no limit); on a faster
                                 -- screen the next rate up that it shows evenly: 72 at 144 Hz. While the left
                                 -- mouse button is held, at the screen's own rate.
    brightness          = 0.5,   -- 0-1, 0.5 = the tonemap's own exposure
    screenDark          = 0,     -- the screen setup's dark and bright areas, -1..1, 0 = the screen as it is
    screenBright        = 0,
    textureQuality      = 3,     -- index into UserSettings.textureQualities (3 = High, 1024 px)
    effectQuality       = 3,     -- index into UserSettings.effectQualities (3 = High)
    volumeQuality       = 3,     -- index into UserSettings.volumeQualities (3 = High)
    asteroidDetail      = 3,     -- index into UserSettings.asteroidDetails (3 = Medium)
    nebulaBrightness    = 1,     -- of the sky behind a star system, and of its light on everything
    sky                 = 2,     -- index into UserSettings.skies (2 = Detailed)
}

-- How far the screen setup moves the finished picture's values at its sliders' ends (include/screen_fit).
Config.render.screenFit = {
    reach = 0.08,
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
-- Levels of detail of a hull that has them (`RenderComponent:setLods`): it draws its k-th level while its
-- radius covers fewer than px[k] pixels (a big hull's envelope below 30), and changes level only once past a
-- threshold by the hysteresis share. Below the dots' threshold the dot takes over.
Config.render.lods = {
    px = { 30 },
    hysteresis = 0.15,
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
