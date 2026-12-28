local MusicPlayer = require("Shared.Audio.MusicPlayer")
local SoundVolumes = require("Shared.Audio.SoundVolumes")
local UserSettings = require("Shared.UserSettings")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local ShipActions = require("Input.ActionBindings.ShipActions")
local Looks = require("Shared.Rendering.Looks")
local PicturePreview = require("Render.PicturePreview")

---The settings as the Settings screen's rows (`MenuRows`), by category. Only settings the game acts on
---are here. They apply as they change.
local SettingsRows = {}

-- The settings as they were last saved (`UserSettings.snapshot`): a row says when its own differs.
local saved = {}

---@param snapshot table<string, any>
function SettingsRows.setSaved(snapshot)
    saved = snapshot
end

---@param category string of GameState
---@param key string
---@return fun(): boolean
local function changed(category, key)
    local name = category .. "." .. key
    return function() return saved[name] ~= GameState[category][key] end
end

---A setting kept in `GameState[category][key]`: what it is by default and whether it is saved, and, where
---`row` has none of its own, how it is read and changed (`apply` then puts it into effect).
---@param category string
---@param key string
---@param row MenuRow
---@param apply fun()|nil
---@return MenuRow
local function setting(category, key, row, apply)
    row.changed = row.changed or changed(category, key)
    if row.default == nil then row.default = UserSettings.defaultOf(category, key) end
    row.get = row.get or function() return GameState[category][key] end
    row.set = row.set or function(value)
        GameState[category][key] = value
        if apply then apply() end
    end
    return row
end

---@param category string
---@param key string
---@param label string
---@param help string
---@param apply fun()|nil
---@return MenuRow
local function toggle(category, key, label, help, apply)
    return setting(category, key, { kind = "toggle", label = label, help = help }, apply)
end

---@param v number
---@return string
local function percent(v)
    return string.format("%d%%", math.floor(v * 100 + 0.5))
end

---@param category string
---@param key string
---@param label string
---@param range { [1]: number, [2]: number, [3]: number, format: nil|fun(v: number): string } min, max, step
---@param help string
---@param apply fun()|nil
---@return MenuRow
local function slider(category, key, label, range, help, apply)
    return setting(category, key, {
        kind = "slider", label = label, help = help, min = range[1], max = range[2], step = range[3],
        format = range.format or percent,
    }, apply)
end

---A choice kept as its place in `options`.
---@param category string
---@param key string
---@param label string
---@param options string[]|fun(): string[]
---@param help string
---@param apply fun()|nil
---@return MenuRow
local function choice(category, key, label, options, help, apply)
    return setting(category, key, { kind = "choice", label = label, help = help, options = options }, apply)
end

---@param label string
---@return MenuRow
local function section(label)
    return { kind = "section", label = label }
end

---A row whose effect a small picture of a test scene shows under its help.
---@param row table
---@return table
local function pictured(row)
    row.picture = function(width) PicturePreview.show(width, PicturePreview.scene) end
    return row
end

---The names of a list of tables with a `name`.
---@param list { name: string }[]
---@return string[]
local function names(list)
    local result = {}
    for index, entry in ipairs(list) do result[index] = entry.name end
    return result
end

---A choice of a value from `values`, which is what is kept.
---@param category string
---@param key string
---@param values any[]
---@param row MenuRow
---@param apply fun()|nil
---@return MenuRow
local function choiceOf(category, key, values, row, apply)
    local function indexOf(value)
        for index, other in ipairs(values) do
            if other == value then return index end
        end
        return 1
    end
    row.kind = "choice"
    row.default = indexOf(UserSettings.defaultOf(category, key))
    row.get = function() return indexOf(GameState[category][key]) end
    row.set = function(index)
        GameState[category][key] = values[index]
        if apply then apply() end
    end
    return setting(category, key, row, apply)
end

-- For rows of the same settings that stand elsewhere (`SettingsHud`).
SettingsRows.changed, SettingsRows.setting = changed, setting

------------------------------------------------------------------------------
-- Interface

local HALF = { 0.05, 1, 0.05 }

-- The mouse sensitivity's slider goes in equal factors, `MOUSE_STEPS` to ten times as much, from a tenth of
-- the default to twice it: as fine for a mouse with a high DPI, which needs a low setting, as for any other.
local MOUSE_STEPS, MOUSE_DEFAULT = 20, 0.5
local MOUSE_LOWEST, MOUSE_HIGHEST = -20, 6

---@return MenuRow
local function mouseSensitivity()
    local function settingAt(step)
        return step >= MOUSE_HIGHEST and 1 or math.max(MOUSE_DEFAULT * 10 ^ (step / MOUSE_STEPS), 0.05)
    end
    local function stepOf(value)
        return MOUSE_STEPS * math.log10(math.max(value, 0.05) / MOUSE_DEFAULT)
    end
    return setting("input", "mouseSensitivity", {
        kind = "slider", label = "Mouse sensitivity",
        help = "How far a mouse movement steers and aims, in flight and with the free and map cameras. Lower it for "
            .. "a mouse with a high DPI: 3200 DPI at about 12.5% steers as 800 DPI does at 50%.",
        min = MOUSE_LOWEST, max = MOUSE_HIGHEST, step = 1,
        format = function(step)
            local value = settingAt(step)
            return value < 0.2 and string.format("%.1f%%", value * 100) or percent(value)
        end,
        default = stepOf(UserSettings.defaultOf("input", "mouseSensitivity")),
        get = function() return stepOf(GameState.input.mouseSensitivity) end,
        set = function(step) GameState.input.mouseSensitivity = settingAt(step) end,
    })
end

SettingsRows.interface = {
    section("Flight"),
    toggle("input", "invertPitch", "Invert vertical look",
        "Inverts up and down for steering the ship and for the free camera."),
    choiceOf("input", "holdSpeed", { true, false }, {
        label = "Throttle",
        help = function()
            return "Hold speed: " .. ControlsHelp.keysOf(ShipActions.ThrustZ) .. " set a speed, which the ship "
                .. "keeps with no key held. Hold to thrust: the ship thrusts while the key is held, and slows once "
                .. "let go. " .. ControlsHelp.keysOf(ShipActions.ThrottleMode) .. " switches it in flight."
        end,
        options = { "Hold speed", "Hold to thrust" },
    }),
    mouseSensitivity(),
    slider("input", "steeringSensitivity", "Steering sensitivity", HALF,
        "How fast the ship turns, in every flight view: at 50% the cursor at the screen's edge turns a fighter "
            .. "45° a second; 100% doubles every turn."),
    slider("input", "steeringCurve", "Steering curve", { 0, 1, 0.05 },
        "How gentle the steering is near the centre, for fine aiming. 0% turns in proportion to the cursor's "
            .. "distance; higher keeps small movements slow and still turns fully at the edge."),
    slider("input", "rollSensitivity", "Roll sensitivity", HALF,
        "How fast Q and E (or the triggers) roll the ship: at 50% a full roll takes 5 seconds; 100% doubles the "
            .. "roll rate."),
    slider("input", "aimAssist", "Aim assist",
        { 0, 1, 0.05, format = function(v) return v <= 0 and "Off" or percent(v) end },
        "How far your guns' aim is pulled to where a shot meets the target (its lead) while the target is near "
            .. "your cursor: off is your aim alone; 100% aims at the lead itself."),
    slider("input", "aimAssistCone", "Aim assist cone",
        {
            Config.game.playerAim.coneMinDeg, Config.game.playerAim.coneMaxDeg, 0.5,
            format = function(v) return string.format("%.1f°", v) end,
        },
        "How near your cursor a target's lead has to be for the assist to take it, as an angle round the "
            .. "cursor. The reticle shows it as a faint ring."),
    section("On screen"),
    toggle("ui", "drawHud", "Draw HUD", "Shows the HUD when a game starts. V hides and shows it during a game."),
    slider("ui", "hudScale", "UI scale", { 0.5, 1.5, 0.05 },
        "The size of the in-game HUD. At 100% it fits the window's height. The menus fit themselves to the "
            .. "window."),
    toggle("ui", "showIndicatorNames", "Show HUD indicator names",
        "Shows names at the marks of planets, stations and ships in your view."),
    -- (kept as a word)
    setting("ui", "hudMissions", {
        kind = "toggle", label = "Mission tracker",
        help = "The tracked mission's step, and its marker, in flight. Off: no tracker and no marker (the map "
            .. "still shows missions).",
        default = UserSettings.defaultOf("ui", "hudMissions") ~= "off",
        get = function() return GameState.ui.hudMissions ~= "off" end,
        set = function(on) GameState.ui.hudMissions = on and "on" or "off" end,
    }),
    setting("ui", "tutorials", {
        kind = "toggle", label = "Tutorials",
        help = "The first missions of a new game, and short ones on what you meet first: a dock, a wreck, a "
            .. "contract.",
        get = function() return GameState.ui.tutorials ~= false end,
    }, function() require("Modules.Missions.Sources.GuideMissions").refresh() end),
    choiceOf("ui", "hudRadio", { "all", "important", "off" }, {
        label = "Radio calls",
        help = "What ships and stations near you say, in flight: every call, only those from fights and calls for "
            .. "help, or none.",
        options = { "All", "Important only", "Off" },
    }),
    choice("ui", "hudStyle", "HUD style", Enums.HudStyleNames,
        "Switches between HUD display styles. Not used by the current HUD yet."),
    choice("ui", "cursorStyle", "Cursor style", Enums.CursorStyleNames,
        "Switches between game pointers. Not fully made yet."),
    section("Game"),
    toggle("ui", "intro", "Intro",
        "The intro when the game starts, before its splash. Any key or click skips it."),
    toggle("ui", "stationView", "Station view",
        "Docking shows the station from outside, with a menu beside it. Off: docking opens the station's screens "
            .. "straight away."),
    toggle("ui", "lowFpsSlowdown", "Slow down at low FPS",
        "Below 15 frames a second the world runs a little slower, down to half speed, so ships stay smooth to "
            .. "steer. It is back at full speed as soon as the frame rate allows."),
    toggle("ui", "perfPanel", "Performance panel",
        "Frame times, the GPU's heaviest passes, memory and hitches, in the bottom-right corner. Starting the "
            .. "game with --perf-panel shows it for that run."),
    toggle("ui", "devTools", "Developer tools",
        "Adds developer tools: teleporting and gate jumps in the map's right-click menu, and a Debug screen in "
            .. "the pause menu."),
}

------------------------------------------------------------------------------
-- Graphics

-- The render resolution's choices as `GameState.render.superSampleRate`: the scene's size over the
-- screen's on each axis.
local RATES = { 0.5, 0.59, 0.67, 0.77, 0.85, 1, 2, 4 }
local RATE_NAMES = { "50%", "59%", "67%", "77%", "85%", "100%", "2x", "4x" }
local FULL_RATE = 6

-- The choices' names, each with the size it draws at in the window as it is now.
local rateNames, namedFor = {}, nil
local function getRateNames()
    local win = Window:size()
    local key = win.x .. "x" .. win.y
    if namedFor == key then return rateNames end
    namedFor = key
    for i, rate in ipairs(RATES) do
        rateNames[i] = string.format("%s (%d x %d)", RATE_NAMES[i], math.floor(win.x * rate + 0.5),
            math.floor(win.y * rate + 0.5))
    end
    return rateNames
end

---@param rate number
---@return integer
local function rateIndex(rate)
    for i, other in ipairs(RATES) do
        if math.abs(other - rate) < 0.005 then return i end
    end
    return FULL_RATE
end

---@return integer|nil
local function resolutionIndex()
    for index, size in ipairs(UserSettings.resolutions()) do
        if size[1] == GameState.render.resX and size[2] == GameState.render.resY then return index end
    end
    return nil
end

local fullscreenChanged = changed("render", "fullscreen")
local exclusiveChanged = changed("render", "fullscreenExclusive")

---@return integer
local function defaultDisplayMode()
    local fullscreen = UserSettings.defaultOf("render", "fullscreen")
    local exclusive = UserSettings.defaultOf("render", "fullscreenExclusive")
    for index, mode in ipairs(UserSettings.displayModes) do
        if mode.fullscreen == fullscreen and (not fullscreen or mode.exclusive == exclusive) then return index end
    end
    return 1
end

---@return string[]
local function lookNames()
    local list = {}
    for index, name in ipairs(Config.render.looks.order) do list[index] = Looks.name(name) end
    return list
end

SettingsRows.graphics = {
    section("Display"),
    {
        kind = "choice", label = "Display mode",
        help = "Windowed, borderless fullscreen (keeps the desktop's refresh rate), or exclusive fullscreen.",
        options = names(UserSettings.displayModes),
        default = defaultDisplayMode(),
        changed = function() return fullscreenChanged() or exclusiveChanged() end,
        get = UserSettings.getDisplayMode, set = UserSettings.setDisplayMode,
    },
    {
        kind = "choice", label = "Resolution",
        help = "The window's size in windowed mode. Fullscreen always uses the screen's.",
        enabled = function() return not GameState.render.fullscreen end,
        options = function()
            local list = {}
            for index, size in ipairs(UserSettings.resolutions()) do list[index] = UserSettings.resolutionName(size) end
            return list
        end,
        get = resolutionIndex,
        set = function(index)
            local size = UserSettings.resolutions()[index]
            if size then UserSettings.setResolution(size[1], size[2]) end
        end,
    },
    setting("render", "superSampleRate", {
        kind = "choice", label = "Render resolution",
        help = "The resolution the scene is drawn at, on each side, against the screen's. Below 100% runs faster "
            .. "and is scaled up; text and menus stay sharp. 2x and 4x smooth edges and cost frame rate. 4x fits "
            .. "screens up to 2048 pixels wide.",
        options = getRateNames, default = rateIndex(UserSettings.defaultOf("render", "superSampleRate")),
        get = function() return rateIndex(GameState.render.superSampleRate) end,
        set = function(index) GameState.render.superSampleRate = RATES[index] end,
    }),
    toggle("render", "vsync", "Vertical sync",
        "Waits for the screen's refresh before showing a frame: no tearing, but the frame rate is capped to the "
            .. "refresh rate.", UserSettings.applyVsync),
    section("Picture"),
    pictured(choiceOf("render", "look", Config.render.looks.order, {
        label = "Look", options = lookNames,
        help = function()
            return "How the picture is graded: Realistic (the scene's own colour), Limit Theory Redux (the game's "
                .. "own look), Limit Theory (the original's painterly look) or Deep Space (darker and grimmer). "
                .. "The Look key (" .. ControlsHelp.keysOf(GeneralActions.CycleLook)
                .. ") switches it in flight and in photo mode."
        end,
    }, UserSettings.applyLook)),
    pictured(slider("render", "brightness", "Brightness", { 0, 1, 0.05 },
        "Brightens or darkens the picture (the exposure). Aim for a dark ship, at the picture's lower right, that "
            .. "is only just visible against black.", UserSettings.applyBrightness)),
    {
        kind = "button", label = "Screen setup", title = "Set up your screen",
        help = "Fits the dark and the bright end of the picture to your screen, each on a picture of its own.",
        run = function()
            local UIRouter = require("UI.HmGui.UICore.UIRouter")
            local page = UIRouter:getCurrentPage()
            require("UI.HmGui.Views.MainMenu.ScreenSetup"):openFrom(page, function() page:setView("Settings") end)
        end,
    },
    slider("render", "fov", "Field of view",
        { 60, 120, 1, format = function(v) return string.format("%d°", math.floor(v + 0.5)) end },
        "How much of the scene you see from side to side, in degrees. Lower shows things larger, as they are to "
            .. "the eye.", UserSettings.applyFov),
    slider("render", "panini", "Wide-angle correction", { 0, 1, 0.05 },
        "Draws the sides of a wide view in instead of stretching them (the Panini projection): straight "
            .. "up-and-down lines stay straight. 0% is the plain perspective.", UserSettings.applyFov),
    pictured(slider("render", "spaceHaze", "Space haze", { 0, 2, 0.05 },
        "How thick the haze between you and distant things is: how far planets, stations and ships sink into the "
            .. "nebula's colour. In the picture: the far ship.")),
    slider("render", "hazeGlow", "Light in the haze", { 0, 2, 0.05 },
        "How brightly explosions, fires and engines light up the haze around them. 0% turns it off."),
    pictured(slider("render", "nebulaBrightness", "Nebula brightness", { 0.2, 2, 0.05 },
        "How bright the nebulae far behind a star system are, and the light they cast on everything. Changes at "
            .. "once; the stars keep their brightness. The picture's sky is one system's: the colour differs.")),
    slider("render", "nebulaContrast", "Nebula contrast", { 0, 2, 0.05 },
        "How far apart the bright gas and the dark lanes of the sky are: higher is blacker between the clouds, 0% an "
            .. "even veil of light."),
    slider("render", "autoExposure", "Automatic exposure", { 0, 2, 0.05 },
        "How far the picture brightens in the dark and darkens in bright light by itself, as the eye does. At 0% it "
            .. "stays as it is."),
    setting("render", "localExposure", {
        kind = "toggle", label = "Local exposure",
        help = "Exposes bright and dark parts of the view apart, as the eye adapts: dark ground under a bright "
            .. "sky stays readable at dusk.",
        get = function() return GameState.render.localExposure ~= false end,
    }, UserSettings.applyPostFx),
    pictured(toggle("render", "bloom", "Bloom", "The glow around bright light sources.", UserSettings.applyPostFx)),
    toggle("render", "filmGrain", "Film grain",
        "The fine film grain the Limit Theory and Deep Space looks lay over the picture. Photo mode's own grain "
            .. "still works with it off.", UserSettings.applyPostFx),
    setting("render", "smoothing", {
        kind = "toggle", label = "Smoothing",
        help = "Smooths jagged edges (FXAA). Cheap; a render resolution above 100% smooths them better. Below the "
            .. "picture, a piece of it enlarged.",
        picture = function(width)
            PicturePreview.show(width, PicturePreview.scene)
            Gui:image(PicturePreview.enlarged(0.45, 0.55, 4))
            Gui:setFixedSize(width, math.floor(width * 9 / 32))
        end,
    }, UserSettings.applyPostFx),
    section("Quality"),
    choice("render", "textureQuality", "Texture quality", names(UserSettings.textureQualities),
        "Size of the planet and moon surface textures. Shows from the next new game.",
        UserSettings.applyTextureQuality),
    choice("render", "effectQuality", "Effect quality", names(UserSettings.effectQualities),
        "How finely explosions are drawn. Lower is much cheaper when an explosion fills the screen."),
    choice("render", "volumeQuality", "Volumetric quality", names(UserSettings.volumeQualities),
        "How finely the haze, the nebulae, the ion storms and the travel drive's gas are drawn. Ultra draws the "
            .. "nebulae's and storms' detail every frame (sharper while turning), at several times High's cost."),
    choice("render", "asteroidDetail", "Asteroid detail", names(UserSettings.asteroidDetails),
        "Small rocks, gravel and dust round you inside an asteroid field. Lower draws fewer of them, more simply."),
    choice("render", "sky", "Sky", names(UserSettings.skies),
        "The nebulae and stars far behind a star system: lit gas and dust, or the older, plainer look. Shows from "
            .. "the next star system."),
    -- (SpeedFeelSystem reads these every frame)
    section("Speed effects"),
    toggle("render", "speedFov", "Field of view",
        "The view widens as you speed up, with a short push when boost starts and when the travel drive engages."),
    toggle("render", "speedShake", "Camera shake",
        "A rumble while boosting, charging the travel drive and in travel mode, and a jolt when boost starts and "
            .. "when the travel drive engages or drops."),
    toggle("render", "speedBlur", "Motion blur",
        "Blur streaking out from your ship when boosting and in travel mode."),
    toggle("render", "speedAberration", "Chromatic aberration",
        "A red and blue colour split towards the edges when boosting and in travel mode."),
    toggle("render", "speedVignette", "Vignette",
        "Darker, round screen edges when boosting and in travel mode."),
    toggle("render", "speedTravelDrive", "Travel drive",
        "Space bending round your ship while the travel drive spools up and flies."),
    toggle("render", "speedDust", "Space dust",
        "Specks of dust streaking past, so you can see how fast you fly. In travel mode the drive pushes them "
            .. "aside."),
    slider("render", "speedIntensity", "Strength", { 0, 2, 0.05 },
        "Scales all the speed effects above together."),
}

------------------------------------------------------------------------------
-- Audio

local VOLUME = { 0, 1, 0.01 }
local function applyVolume()
    MusicPlayer:setGlobalVolume()
    SoundVolumes.apply()
end

SettingsRows.audio = {
    section("Volume"),
    toggle("audio", "soundEnabled", "Sound", "Turns all game audio off and on.", applyVolume),
    slider("audio", "masterVolume", "Master volume", VOLUME, "Scales the music and the sound effects.", applyVolume),
    slider("audio", "musicVolume", "Music volume", VOLUME, "How loud the music is.", applyVolume),
    slider("audio", "effectsVolume", "Effects volume", VOLUME, "How loud engines, guns and explosions are.",
        applyVolume),
    slider("audio", "interfaceVolume", "Interface volume", VOLUME, "How loud clicks, the radio and signals are.",
        applyVolume),
}

return SettingsRows
