--[[
User settings: applying them, their choices and their defaults.

The values live in GameState (user.ini keeps every plain value there, see
InitFiles). Most are read where they are used (volumes, mouse sensitivity,
invert, HUD switches); the ones here have to be pushed into the engine or into
Config when they change: by the Settings screen, and once at startup after
user.ini is read (`UserSettings.applyAll`).

`UserSettings.reset(group)` puts one Settings tab's values back to their
defaults (the Settings screen's "Reset to Default").
]]

local UserSettings = {}

UserSettings.RENDER_SCALE_MIN = 0.5
UserSettings.RENDER_SCALE_MAX = 1.0

---Planet and moon surface texture sizes for the Texture Quality setting
---(`GameState.render.textureQuality` is an index into this list).
UserSettings.textureQualities = {
    { name = "Low",    resolution = 256,  airSteps = 4,  motion = false },
    { name = "Medium", resolution = 512,  airSteps = 8,  motion = true },
    { name = "High",   resolution = 1024, airSteps = 16, motion = true },
}

---The Display Mode setting's choices, as GameState.render.fullscreen and
---fullscreenExclusive.
UserSettings.displayModes = {
    { name = "Windowed",            fullscreen = false, exclusive = false },
    { name = "Fullscreen Windowed", fullscreen = true,  exclusive = false },
    { name = "Fullscreen",          fullscreen = true,  exclusive = true },
}

---Window sizes offered by the Resolution setting (the current size is added
---when it isn't one of them, see `UserSettings.resolutions`).
local standardResolutions = {
    { 1280, 720 },
    { 1366, 768 },
    { 1600, 900 },
    { 1920, 1080 },
    { 2560, 1440 },
    { 3840, 2160 },
}

-- Defaults for "Reset to Default", taken before anything changes the Config
-- values they come from. The display defaults are the game's presentation
-- (borderless fullscreen, VSync off), not Config's windowed test-app defaults.
local defaults = {
    render = {
        fullscreen          = true,
        fullscreenExclusive = false,
        vsync               = Config.render.general.vsync,
        renderScale         = Config.render.general.renderScale or 1.0,
        superSampleRate     = Config.render.general.superSampleRate,
        fov                 = Config.render.camera.fov,
        bloom               = Config.render.postFx.bloom.enable,
        smoothing           = Config.render.postFx.fxaa.enable,
        look                = Config.render.looks.default,
        filmGrain           = Config.render.postFx.film.enable,
        textureQuality      = Config.render.general.textureQuality,
        speedFov            = Config.render.speedFeel.settings.fov,
        speedShake          = Config.render.speedFeel.settings.shake,
        speedBlur           = Config.render.speedFeel.settings.radialBlur,
        speedAberration     = Config.render.speedFeel.settings.aberration,
        speedVignette       = Config.render.speedFeel.settings.vignette,
        speedTravelDrive    = Config.render.speedFeel.settings.travelDrive,
        speedDust           = Config.render.speedFeel.settings.dust,
        speedIntensity      = Config.render.speedFeel.settings.intensity,
        shakeIntensity      = Config.render.speedFeel.settings.shakeIntensity,
    },
    audio = {
        soundEnabled  = Config.audio.general.soundEnabled,
        masterVolume  = Config.audio.general.masterVolume,
        musicVolume   = Config.audio.general.musicVolume,
        effectsVolume = Config.audio.general.effectsVolume,
        voiceVolume   = Config.audio.general.voiceVolume,
    },
    input = {
        invertPitch      = false,
        mouseSensitivity = 0.5,
    },
    privacy = {
        sendCrashReports = true,
    },
    ui = {
        drawHud            = Config.ui.general.drawHud,
        showIndicatorNames = Config.ui.general.showIndicatorNames,
        hudScale           = Config.ui.general.hudScale,
        cursorStyle        = Config.ui.general.cursorStyle,
        hudStyle           = Config.ui.general.hudStyle,
        hudPopupTime       = Config.ui.general.hudPopupTime,
        hudFade            = Config.ui.general.hudFade,
    },
}

-- DISPLAY

---Switch the window to GameState.render's fullscreen / fullscreenExclusive.
function UserSettings.applyDisplayMode()
    Window:setFullscreen(GameState.render.fullscreen, GameState.render.fullscreenExclusive)
end

---@return integer index into `UserSettings.displayModes` for the current mode
function UserSettings.getDisplayMode()
    for index, mode in ipairs(UserSettings.displayModes) do
        if mode.fullscreen == GameState.render.fullscreen
            and (not mode.fullscreen or mode.exclusive == GameState.render.fullscreenExclusive) then
            return index
        end
    end
    return 1
end

---@param index integer index into `UserSettings.displayModes`
function UserSettings.setDisplayMode(index)
    local mode = UserSettings.displayModes[index]
    if not mode then return end
    GameState.render.fullscreen = mode.fullscreen
    GameState.render.fullscreenExclusive = mode.exclusive
    UserSettings.applyDisplayMode()
end

---The Resolution setting's choices: the standard sizes plus the current window
---size, smallest first.
---@return { [1]: integer, [2]: integer }[] sizes
function UserSettings.resolutions()
    local resX, resY = GameState.render.resX, GameState.render.resY
    ---@type { [1]: integer, [2]: integer }[]
    local sizes = {}
    local hasCurrent = false
    for _, size in ipairs(standardResolutions) do
        sizes[#sizes + 1] = { size[1], size[2] }
        if size[1] == resX and size[2] == resY then hasCurrent = true end
    end
    if not hasCurrent and resX and resY and resX > 0 and resY > 0 then
        sizes[#sizes + 1] = { resX, resY }
        table.sort(sizes, function(a, b) return a[1] * a[2] < b[1] * b[2] end)
    end
    return sizes
end

---@param size { [1]: integer, [2]: integer }
---@return string
function UserSettings.resolutionName(size)
    return string.format("%d×%d", size[1], size[2])
end

---Resize the window to GameState.render.resX x resY, in windowed mode only: a
---fullscreen window has the screen's size, and resX/resY must keep saying so
---(UI code reads them as the window size; Application updates them on resize).
function UserSettings.applyResolution()
    if GameState.render.fullscreen then
        return
    end
    Window:setSize(GameState.render.resX, GameState.render.resY)
    Window:setCenteredPosition()
end

---Pick a window size (the Resolution setting). Does nothing in fullscreen.
---@param width integer
---@param height integer
function UserSettings.setResolution(width, height)
    if GameState.render.fullscreen then
        return
    end
    GameState.render.resX = width
    GameState.render.resY = height
    UserSettings.applyResolution()
end

---VSync on or off as GameState.render.vsync (presentMode follows it, so the two
---never disagree in user.ini).
function UserSettings.applyVsync()
    GameState.render.presentMode = GameState.render.vsync and PresentMode.Vsync or PresentMode.NoVsync
    Window:setPresentMode(GameState.render.presentMode)
end

-- PICTURE

---The camera's vertical field of view, in degrees: the projection and the
---systems that place things on screen read Config.render.camera.fov every frame.
function UserSettings.applyFov()
    Config.render.camera.fov = GameState.render.fov
end

---Bloom, Smoothing (FXAA), Look preset, and Film Grain: applied onto Config.render.postFx.
function UserSettings.applyPostFx()
    local Looks = require("Shared.Rendering.Looks")
    Looks.apply(GameState.render.look)
    Config.render.postFx.bloom.enable = GameState.render.bloom
    Config.render.postFx.fxaa.enable = GameState.render.smoothing
    Config.render.postFx.film.enable = GameState.render.filmGrain ~= false
end

---Planets and moons from the Texture Quality setting: the size of their maps,
---the view samples of their air, and whether their weather moves. Used when
---planets are generated, so it shows from the next new game (or menu background).
function UserSettings.applyTextureQuality()
    local quality = UserSettings.textureQualities[GameState.render.textureQuality]
        or UserSettings.textureQualities[defaults.render.textureQuality]
    Config.game.planetTexRes = quality.resolution
    Config.game.moonTexRes = quality.resolution
    Config.game.planetAirSteps = quality.airSteps
    Config.game.planetMotion = quality.motion
end

-- INPUT

---The multiplier the Mouse Sensitivity setting puts on mouse look and mouse
---flight: 50% (the default) is 1x, 100% is 2x, 5% is 0.1x.
---@return number
function UserSettings.mouseSensitivityFactor()
    return 2 * (GameState.input.mouseSensitivity or 0.5)
end

---Clamps a persisted or UI render scale to the safe `[RENDER_SCALE_MIN, RENDER_SCALE_MAX]`
---range, falling back to the default on invalid values (nil, NaN, Inf, non-number).
---@param value number|nil
---@return number
function UserSettings.clampRenderScale(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
        return defaults.render.renderScale
    end
    return math.max(UserSettings.RENDER_SCALE_MIN, math.min(UserSettings.RENDER_SCALE_MAX, value))
end

-- ALL

---Push every setting into the engine and Config: at startup, after user.ini is read.
function UserSettings.applyAll()
    if GameState.render.renderScale ~= nil then
        GameState.render.renderScale = UserSettings.clampRenderScale(GameState.render.renderScale)
    end
    UserSettings.applyDisplayMode()
    UserSettings.applyVsync()
    UserSettings.applyFov()
    UserSettings.applyPostFx()
    UserSettings.applyTextureQuality()
end

---The game's own display defaults: borderless fullscreen with VSync off
---(exclusive fullscreen switches the display mode, which can lower the frame
---rate). Called by the game before it reads user.ini, so a saved choice wins.
---Test apps keep Config's windowed defaults.
function UserSettings.useGameDisplayDefaults()
    GameState.render.fullscreen = defaults.render.fullscreen
    GameState.render.fullscreenExclusive = defaults.render.fullscreenExclusive
    GameState.render.vsync = defaults.render.vsync
end

-- The values each Settings tab resets, as { GameState category, key }.
local groups = {
    interface = {
        { "input", "invertPitch" }, { "input", "mouseSensitivity" },
        { "ui", "drawHud" }, { "ui", "showIndicatorNames" },
        { "ui", "hudScale" }, { "ui", "cursorStyle" }, { "ui", "hudStyle" },
        { "privacy", "sendCrashReports" },
    },
    hud = {
        { "ui", "hudPopupTime" }, { "ui", "hudFade" },
    },
    graphics = {
        -- not resX/resY: they are the window's current size (see applyResolution)
        { "render", "fullscreen" }, { "render", "fullscreenExclusive" }, { "render", "vsync" },
        { "render", "renderScale" }, { "render", "superSampleRate" }, { "render", "fov" },
        { "render", "bloom" }, { "render", "smoothing" }, { "render", "look" },
        { "render", "filmGrain" }, { "render", "textureQuality" },
        { "render", "speedFov" }, { "render", "speedShake" }, { "render", "speedBlur" },
        { "render", "speedAberration" }, { "render", "speedVignette" },
        { "render", "speedTravelDrive" }, { "render", "speedDust" }, { "render", "speedIntensity" },
        { "render", "shakeIntensity" },
    },
    audio = {
        { "audio", "soundEnabled" }, { "audio", "masterVolume" },
        { "audio", "musicVolume" }, { "audio", "effectsVolume" },
        { "audio", "voiceVolume" },
    },
}

--- A setting's value, as user.ini holds it.
---@alias SettingValue number|boolean|string

--- Every value the Settings screen changes, by "group.name".
---@class (exact) SettingsSnapshot
---@field values table<string, SettingValue> by "group.name"
---@field resX integer the window's size
---@field resY integer

---A copy of every value the Settings screen changes (all tabs, plus the window
---size), to compare with later (`differsFrom`) or to go back to (`restore`).
---@return SettingsSnapshot snapshot
function UserSettings.snapshot()
    ---@type table<string, SettingValue>
    local values = {}
    for _, entries in pairs(groups) do
        for _, entry in ipairs(entries) do
            ---@type table<string, SettingValue>|nil
            local cat = rawget(GameState, entry[1])
            if cat then
                values[entry[1] .. "." .. entry[2]] = cat[entry[2]]
            end
        end
    end
    return { values = values, resX = GameState.render.resX, resY = GameState.render.resY }
end

---Whether a windowed window's size differs from a snapshot's. Only then is the
---window size a setting: in fullscreen it follows the screen.
---@param snapshot SettingsSnapshot
---@return boolean
local function windowSizeDiffers(snapshot)
    return not snapshot.values["render.fullscreen"] and not GameState.render.fullscreen
        and (snapshot.resX ~= GameState.render.resX or snapshot.resY ~= GameState.render.resY)
end

---Whether any value the Settings screen changes differs from a snapshot.
---@param snapshot SettingsSnapshot from `UserSettings.snapshot`
---@return boolean
function UserSettings.differsFrom(snapshot)
    for _, entries in pairs(groups) do
        for _, entry in ipairs(entries) do
            if snapshot.values[entry[1] .. "." .. entry[2]] ~= GameState[entry[1]][entry[2]] then
                return true
            end
        end
    end
    return windowSizeDiffers(snapshot)
end

---Put every value the Settings screen changes back as it was in a snapshot,
---and apply them (the Settings screen's "Undo changes").
---@param snapshot SettingsSnapshot from `UserSettings.snapshot`
function UserSettings.restore(snapshot)
    for _, entries in pairs(groups) do
        for _, entry in ipairs(entries) do
            ---@type table<string, SettingValue>|nil
            local cat = rawget(GameState, entry[1])
            if cat then
                cat[entry[2]] = snapshot.values[entry[1] .. "." .. entry[2]]
            end
        end
    end
    UserSettings.applyAll()
    if windowSizeDiffers(snapshot) then
        UserSettings.setResolution(snapshot.resX, snapshot.resY)
    end
    require("Shared.Audio.MusicPlayer"):setGlobalVolume()
    require("Shared.Audio.ShipVoice").refreshVolume()
end

---Put one Settings tab's values back to their defaults and apply them.
---@param group "interface"|"hud"|"graphics"|"audio"
function UserSettings.reset(group)
    for _, entry in ipairs(groups[group] or {}) do
        local category, key = entry[1], entry[2]
        ---@type table<string, SettingValue>|nil
        local cat = rawget(GameState, category)
        ---@type table<string, SettingValue>|nil
        local defCat = rawget(defaults, category)
        if cat and defCat then
            cat[key] = defCat[key]
        end
    end

    if group == "graphics" then
        UserSettings.applyAll()
    elseif group == "audio" then
        -- required here, so flight and camera code can use this module without the audio code
        require("Shared.Audio.MusicPlayer"):setGlobalVolume()
        require("Shared.Audio.ShipVoice").refreshVolume()
    end
end

return UserSettings
