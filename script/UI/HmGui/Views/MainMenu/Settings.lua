---@type UIView
local SettingsView = UICore.View {
    name = "Settings",
    noDarken = true -- the sidebar and the panel carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MusicPlayer = require("Shared.Audio.MusicPlayer")
local InitFiles = require("Legacy.Systems.Files.InitFiles")
local UserSettings = require("Shared.UserSettings")
local ControlsHelp = require("Input.ControlsHelp")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")

-- The tabs follow the start menu mockups: Interface, Graphics, Audio, Keybinding,
-- in the menu style (UI/HmGui/Styles/MenuStyle.lua), with HUD (when each HUD
-- element shows, after the HUD modes mock) after Interface. Only settings the
-- game acts on are shown. Positions are design pixels inside the panel.

-- Supersampling choices (Off, 2x, 4x) as `GameState.render.superSampleRate`
-- values (the renderer reads it every frame, user.ini keeps it).
local superSampleRates = { 1, 2, 4 }
local superSampleNames = { "Off", "2x", "4x" }

local function getSuperSampleStep()
    local rate = GameState.render.superSampleRate
    for step, stepRate in ipairs(superSampleRates) do
        if stepRate == rate then return step end
    end
    return 1
end

-- Settings apply as they change. `savedSettings` (and `savedHud`, the HUD
-- profile) is how they were when the screen opened or Save was last pressed:
-- Back offers to save the changes or to undo them when they differ.
local savedSettings, savedHud
local confirmBack = false
local hudModeShown = nil -- the HUD mode the HUD tab's table shows; nil: the mode in use

function SettingsView:onInput() end
function SettingsView:onUpdate(dt) end

function SettingsView:onViewOpen(isPageOpen)
    savedSettings, savedHud = UserSettings.snapshot(), HudProfile.snapshot()
    confirmBack = false
    hudModeShown = nil
end

--- Leaving the Settings screen saves the settings to user.ini (and the HUD
--- profile to hud.toml), so they are kept however the game is closed
--- afterwards (not only through the Exit button).
function SettingsView:onViewClose(isPageClose)
    confirmBack = false
    InitFiles:writeUserInits()
    HudProfile.save()
end

local settingsCategory = 1
local settingsCategoryNames = { "Interface", "HUD", "Graphics", "Audio", "Keybinding" }

--- Show one of the settings tabs (1 = Interface … `getCategoryCount()`), as its
--- nav item does. Used by the menu smoke test (`States/App/Tests/MenuSmokeTest.lua`).
---@param index integer
function SettingsView:setCategory(index)
    settingsCategory = index
end

---@return integer count the number of settings tabs
function SettingsView:getCategoryCount()
    return #settingsCategoryNames
end

---@param index integer
---@return string name the tab's nav title
function SettingsView:getCategoryName(index)
    return settingsCategoryNames[index]
end

-- ROWS

---A checkbox with its label right-aligned to the left of it.
---@param labelRight number the label's right edge
---@param y number
local function checkRow(labelRight, y, label, toolTip, get, set)
    return {
        UIComponent.MenuLabel { x = labelRight, y = y, h = 40, align = "right", text = label },
        UIComponent.MenuCheckbox { x = labelRight + 30, y = y, toolTip = toolTip, get = get, set = set },
    }
end

---A dropdown with its label right-aligned to the left of it.
local function dropdownRow(labelRight, y, width, label, dropdownArgs)
    dropdownArgs.x = labelRight + 18
    dropdownArgs.y = y
    dropdownArgs.w = width
    return {
        UIComponent.MenuLabel { x = labelRight, y = y, h = 40, align = "right", text = label },
        UIComponent.MenuDropdown(dropdownArgs),
    }
end

---One list of widgets from rows (each a widget or a list of widgets).
local function flatten(rows)
    local list = {}
    for _, row in ipairs(rows) do
        if row.render then
            list[#list + 1] = row
        else
            for _, w in ipairs(row) do list[#list + 1] = w end
        end
    end
    return list
end

---@param group string the `UserSettings.reset` group
---@param also fun()|nil resets what the tab holds outside user.ini
local function resetButton(group, also)
    return UIComponent.MenuButton {
        x = 56, y = 950, w = 272, h = 42, size = 25,
        title = "Reset to default",
        toolTip = "Puts the settings on this tab back to their defaults.",
        callback = function()
            UserSettings.reset(group)
            if also then also() end
        end
    }
end

local function percent(v)
    return string.format("%d%%", math.floor(v * 100 + 0.5))
end

---The names of a list of tables with a `name`.
local function names(list)
    local result = {}
    for index, entry in ipairs(list) do result[index] = entry.name end
    return result
end

---A speed effect's checkbox (GameState.render[key], read by SpeedFeelSystem).
local function speedRow(y, label, key, toolTip)
    return checkRow(972, y, label, toolTip,
        function() return GameState.render[key] end,
        function(v) GameState.render[key] = v end)
end

-- TABS

local interfaceTab = flatten {
    checkRow(378, 104, "Invert Vertical Look",
        "Inverts up and down for steering the ship and for the free camera.",
        function() return GameState.input.invertPitch end,
        function(v) GameState.input.invertPitch = v end),
    checkRow(378, 162, "Draw HUD",
        "Shows the HUD when a game starts.\nV hides and shows it during a game.",
        function() return GameState.ui.drawHud end,
        function(v) GameState.ui.drawHud = v end),
    checkRow(378, 220, "Show HUD Indicator Names",
        "Shows the names next to planets, stations and asteroids.",
        function() return GameState.ui.showIndicatorNames end,
        function(v) GameState.ui.showIndicatorNames = v end),
    checkRow(378, 278, "Developer Tools",
        "Adds developer tools: teleporting and gate jumps in the map's right-click menu,\nand a Debug menu in the pause menu (Escape).",
        function() return GameState.ui.devTools end,
        function(v) GameState.ui.devTools = v end),
    checkRow(378, 336, "Mission Tracker",
        "The tracked mission's step, and its marker, in flight.\n"
            .. "Off: no tracker and no marker (the map still shows missions).",
        function() return GameState.ui.hudMissions ~= "off" end,
        function(v) GameState.ui.hudMissions = v and "on" or "off" end),
    checkRow(378, 394, "Tutorials",
        "Short missions on what you meet first: a dock, a wreck, a contract,\n"
            .. "each handed the first time it becomes relevant.",
        function() return GameState.ui.tutorials ~= false end,
        function(v) GameState.ui.tutorials = v end),
    UIComponent.MenuSlider {
        x = 790, y = 92, label = "Mouse Sensitivity",
        toolTip = "How far a mouse movement aims: the first-person view, steering under the travel drive,\n"
            .. "and the free and map cameras. 50% is the default.",
        min = 0.05, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.input.mouseSensitivity end,
        set = function(v) GameState.input.mouseSensitivity = v end
    },
    UIComponent.MenuSlider {
        x = 790, y = 192, label = "Steering Sensitivity",
        toolTip = "How fast the ship turns, in every flight view: at 50% (the default) the cursor\n"
            .. "at the screen's edge turns a fighter 90° a second; 100% doubles every turn.",
        min = 0.05, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.input.steeringSensitivity end,
        set = function(v) GameState.input.steeringSensitivity = v end
    },
    UIComponent.MenuSlider {
        x = 790, y = 292, label = "Steering Curve",
        toolTip = "How gentle the steering is near the centre, for fine aiming.\n"
            .. "0% turns in proportion to the cursor's distance; higher keeps small\n"
            .. "movements slow and still turns fully at the edge.",
        min = 0, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.input.steeringCurve end,
        set = function(v) GameState.input.steeringCurve = v end
    },
    UIComponent.MenuSlider {
        x = 790, y = 392, label = "Roll Sensitivity",
        toolTip = "How fast Q and E (or the triggers) roll the ship: at 50% (the default) a full\n"
            .. "roll takes 5 seconds; 100% doubles the roll rate.",
        min = 0.05, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.input.rollSensitivity end,
        set = function(v) GameState.input.rollSensitivity = v end
    },
    UIComponent.MenuSlider {
        x = 790, y = 492, label = "UI Scale",
        toolTip = "The size of the in-game HUD. At 100% it fits the window's height.\n"
            .. "The menus fit themselves to the window.",
        min = 0.5, max = 1.5, increment = 0.05, format = percent,
        get = function() return GameState.ui.hudScale end,
        set = function(v) GameState.ui.hudScale = v end
    },
    dropdownRow(886, 600, 260, "HUD Style", {
        toolTip = "Switches between HUD display styles.\nNOTE: not used by the current HUD yet.",
        selections = Enums.HudStyleNames,
        getIndex = function() return GameState.ui.hudStyle end,
        setIndex = function(i) GameState.ui.hudStyle = i end
    }),
    dropdownRow(886, 662, 260, "Cursor Style", {
        toolTip = "Switch between game pointers.\nNOTE: This function is not yet fully implemented.",
        selections = Enums.CursorStyleNames,
        getIndex = function() return GameState.ui.cursorStyle end,
        setIndex = function(i) GameState.ui.cursorStyle = i end
    }),
    resetButton("interface"),
}

-- HUD: the HUD preset (which elements show, where and when: hud.toml) and the
-- popup time; the HUD's modes as tabs (pick one, put it on the quick
-- switcher); then a table of the HUD's elements: each with its news (what pops
-- it up) and when it shows in the mode picked.
local HUD_COLUMNS = { element = 101, news = 470, shows = 760, showsW = 420, right = 1254 }
local HUD_ROWS = { top = 454, pitch = 40, h = 34 } -- the elements' rows

--- The mode the table shows: the one picked, while the profile has it, or the mode in use.
local function hudMode()
    if hudModeShown and HudProfile.mode(hudModeShown) then return hudModeShown end
    return HudProfile.modeInUse()
end

---A setting's row: its name, what it is (dim, under it), and its control.
local function hudRow(y, name, about, control)
    return {
        UIComponent.MenuLabel { x = HUD_COLUMNS.element, y = y, h = 40, text = name },
        UIComponent.MenuLabel {
            x = HUD_COLUMNS.element, y = y + 40, h = 30, size = 20, font = "regular", color = MenuStyle.color.dim,
            text = about
        },
        control,
    }
end

-- What each preset shows, under the preset's name
local PRESET_ABOUT = {
    off = "No HUD elements. V still hides and shows the rest of the HUD in a game.",
    limited = "Little on screen; panels pop up with news.",
    full = "Every HUD element, always.",
}

local function presetAbout()
    local profile = HudProfile.current()
    if profile.changed then return HudProfile.presetName(profile.preset) .. ", with your changes." end
    return PRESET_ABOUT[profile.preset] or ""
end

---The index of the picked HUD preset in `HudProfile.PRESET_IDS`.
local function presetIndex()
    for i, id in ipairs(HudProfile.PRESET_IDS) do
        if id == GameState.ui.hudPreset then return i end
    end
    return 1
end

local presetNames = {}
for i, id in ipairs(HudProfile.PRESET_IDS) do presetNames[i] = HudProfile.presetName(id) end

-- The HUD feeds' events, as an element's news column says them
local NEWS_WORDS = {
    hit = "a hit", speed = "speed", drive = "drive", zone = "a new zone", camera = "camera switch",
    contact = "contact", tier = "tier", target = "target", scan = "scan", pulse = "pulse",
}
local SHOW_CHOICES = { "Always", "Popup", "Hidden" } -- as `HudElement.SHOWS`
local SHOW_TIP = "Always: always shows.\nPopup: shows with its news, and the popup time after.\nHidden: never shows."

local function newsText(def)
    local words = {}
    for i, name in ipairs(def.news) do words[i] = NEWS_WORDS[name] or name end
    return #words > 0 and table.concat(words, ", ") or "none"
end

local function showIndex(id)
    local show = HudProfile.show(id, hudMode())
    for i, s in ipairs(HudElement.SHOWS) do
        if s == show then return i end
    end
    return 1
end

---Element `id`'s row, the `i`th: its name, its news (dim) and when it shows.
local function elementRow(i, id)
    local def = HudElement.get(id)
    local y = HUD_ROWS.top + (i - 1) * HUD_ROWS.pitch
    return {
        UIComponent.MenuLabel {
            x = HUD_COLUMNS.element, y = y, w = HUD_COLUMNS.news - HUD_COLUMNS.element - 20, h = HUD_ROWS.h,
            size = 23, text = def.name
        },
        UIComponent.MenuLabel {
            x = HUD_COLUMNS.news, y = y, w = HUD_COLUMNS.shows - HUD_COLUMNS.news - 20, h = HUD_ROWS.h, size = 19,
            font = "regular", color = MenuStyle.color.dim, text = newsText(def)
        },
        UIComponent.MenuSegmented {
            x = HUD_COLUMNS.shows, y = y, w = HUD_COLUMNS.showsW, h = HUD_ROWS.h, size = 19,
            choices = SHOW_CHOICES,
            toolTip = def.about .. "\n\n" .. SHOW_TIP,
            getIndex = function() return showIndex(id) end,
            setIndex = function(index) HudProfile.setShow(id, HudElement.SHOWS[index], hudMode()) end,
        },
    }
end

local hudRows = {
    hudRow(50, "HUD preset", presetAbout,
        UIComponent.MenuDropdown {
            x = HUD_COLUMNS.shows, y = 50, w = HUD_COLUMNS.showsW,
            toolTip = "Which HUD elements show, where and when. Kept in hud.toml next to user.ini.\n"
                .. "Picking a preset starts over from it.",
            selections = presetNames,
            getIndex = presetIndex,
            setIndex = function(i)
                local id = HudProfile.PRESET_IDS[i]
                if id == GameState.ui.hudPreset then HudProfile.reset() else GameState.ui.hudPreset = id end
            end,
        }),
    hudRow(136, "Popup time", "How long a popup stays after its news.", UIComponent.MenuSlider {
        x = HUD_COLUMNS.shows, y = 106, label = "",
        toolTip = "How long a HUD element that pops up stays after its news.",
        min = 1, max = 15, increment = 1,
        format = function(v) return string.format("%d s", math.floor(v + 0.5)) end,
        get = function() return GameState.ui.hudPopupTime end,
        set = function(v) GameState.ui.hudPopupTime = v end
    }),
    hudRow(222, "Modes",
        "Pick one to set what it shows. Its ring puts it on the quick switcher (hold X in flight); "
            .. "a line marks the mode in use.",
        UIComponent.MenuModeTabs {
            x = HUD_COLUMNS.element, y = 312, w = HUD_COLUMNS.right - HUD_COLUMNS.element, h = 54, tabW = 214,
            gap = 20,
            modes = HudProfile.modeIds,
            mode = HudProfile.mode,
            inUse = HudProfile.modeInUse,
            picked = hudMode,
            pick = function(id) hudModeShown = id end,
            setOnSwitcher = HudProfile.setOnSwitcher,
            toolTip = "Pick a mode to set what it shows below.\nThe line marks the mode in use; in flight, hold X "
                .. "for the quick switcher, or tap it for the mode before.",
            switcherTip = "On the quick switcher (hold X in flight). Click to put this mode on it or take it off.",
        }),
    UIComponent.MenuLabel {
        x = HUD_COLUMNS.element, y = 392, size = 30, text = "ELEMENT", color = MenuStyle.color.text
    },
    UIComponent.MenuLabel { x = HUD_COLUMNS.news, y = 392, size = 30, text = "NEWS", color = MenuStyle.color.text },
    UIComponent.MenuLabel {
        x = HUD_COLUMNS.shows, y = 392, w = HUD_COLUMNS.showsW, size = 30, align = "center",
        text = function()
            local mode = HudProfile.mode(hudMode())
            return "IN " .. string.upper(mode and mode.name or "")
        end,
        color = MenuStyle.color.text
    },
    UIComponent.MenuRaw {
        x = HUD_COLUMNS.element, y = 440, w = HUD_COLUMNS.right - HUD_COLUMNS.element, h = 4,
        fn = function(ctx)
            Gui:rect()
            Gui:setFixedSize(HUD_COLUMNS.right - HUD_COLUMNS.element, MenuStyle.line(1, ctx.s))
            Gui:setBackgroundColor(MenuStyle.color.rule)
        end
    },
}
for i, id in ipairs(HudProfile.ELEMENTS) do hudRows[#hudRows + 1] = elementRow(i, id) end
hudRows[#hudRows + 1] = UIComponent.MenuLabel {
    x = HUD_COLUMNS.element, y = HUD_ROWS.top + #HudProfile.ELEMENTS * HUD_ROWS.pitch + 2, size = 19,
    font = "regular", color = MenuStyle.color.dim,
    text = "The sensor's elements show only in the Sensor Testbed."
}
hudRows[#hudRows + 1] = resetButton("hud", HudProfile.reset)

local hudTab = flatten(hudRows)

local graphicsTab = flatten {
    dropdownRow(272, 98, 320, "Display Mode", {
        toolTip = "Windowed, borderless fullscreen (keeps the desktop's refresh rate),\nor exclusive fullscreen.",
        selections = names(UserSettings.displayModes),
        getIndex = UserSettings.getDisplayMode,
        setIndex = UserSettings.setDisplayMode
    }),
    dropdownRow(272, 156, 320, "Resolution", {
        toolTip = "The window size in windowed mode.\nFullscreen always uses the screen's resolution.",
        selections = function()
            local list = {}
            for index, size in ipairs(UserSettings.resolutions()) do
                list[index] = UserSettings.resolutionName(size)
            end
            return list
        end,
        getIndex = function()
            for index, size in ipairs(UserSettings.resolutions()) do
                if size[1] == GameState.render.resX and size[2] == GameState.render.resY then
                    return index
                end
            end
            return nil
        end,
        setIndex = function(index)
            local size = UserSettings.resolutions()[index]
            if size then UserSettings.setResolution(size[1], size[2]) end
        end
    }),
    UIComponent.MenuSlider {
        x = 160, y = 224, label = "Brightness",
        toolTip = "Brightens or darkens the picture (the exposure).\n50% is the default.",
        min = 0, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.render.brightness end,
        set = function(v)
            GameState.render.brightness = v
            UserSettings.applyBrightness()
        end
    },
    UIComponent.MenuSlider {
        x = 160, y = 330, label = "Field of View",
        toolTip = "How much of the scene you see from side to side, in degrees.\nLower shows things larger, as they are to the eye; 90° is the default.",
        min = 60, max = 120, increment = 1,
        format = function(v) return string.format("%d°", math.floor(v + 0.5)) end,
        get = function() return GameState.render.fov end,
        set = function(v)
            GameState.render.fov = v
            UserSettings.applyFov()
        end
    },
    UIComponent.MenuSlider {
        x = 160, y = 436, label = "Space Haze",
        toolTip = "How thick the haze between you and distant things is:\n"
            .. "how far planets, stations and ships sink into the nebula's colour.\n100% is the default.",
        min = 0, max = 2, increment = 0.05, format = percent,
        get = function() return GameState.render.spaceHaze end,
        set = function(v) GameState.render.spaceHaze = v end
    },
    checkRow(272, 668, "Vertical Sync",
        "Waits for the screen's refresh before showing a frame:\n"
            .. "no tearing, but the frame rate is capped to the refresh rate.",
        function() return GameState.render.vsync end,
        function(v)
            GameState.render.vsync = v
            UserSettings.applyVsync()
        end),
    checkRow(272, 730, "Smoothing",
        "Smooths jagged edges (FXAA). Cheap; supersampling smooths them better.",
        function() return GameState.render.smoothing end,
        function(v)
            GameState.render.smoothing = v
            UserSettings.applyPostFx()
        end),
    checkRow(272, 792, "Bloom",
        "The glow around bright light sources.",
        function() return GameState.render.bloom end,
        function(v)
            GameState.render.bloom = v
            UserSettings.applyPostFx()
        end),
    dropdownRow(972, 214, 260, "Effect Quality", {
        toolTip = "How finely explosions are drawn.\nLower is much cheaper when an explosion fills the screen.",
        selections = names(UserSettings.effectQualities),
        getIndex = function() return GameState.render.effectQuality end,
        setIndex = function(index) GameState.render.effectQuality = index end
    }),
    dropdownRow(972, 98, 260, "Texture Quality", {
        toolTip = "Size of the planet and moon surface textures.\nShows from the next new game.",
        selections = names(UserSettings.textureQualities),
        getIndex = function() return GameState.render.textureQuality end,
        setIndex = function(index)
            GameState.render.textureQuality = index
            UserSettings.applyTextureQuality()
        end
    }),
    dropdownRow(972, 156, 260, "Supersampling", {
        toolTip =
        "Renders the scene at 2x or 4x the screen resolution, for smoother edges.\n"
            .. "Costs frame rate. 4x only fits screens up to 2048 pixels wide; larger screens use 2x.",
        selections = superSampleNames,
        getIndex = getSuperSampleStep,
        setIndex = function(step) GameState.render.superSampleRate = superSampleRates[step] end
    }),
    -- Speed effects (SpeedFeelSystem reads these every frame)
    UIComponent.MenuLabel { x = 972, y = 400, h = 40, align = "right", size = 25, text = "SPEED EFFECTS" },
    speedRow(454, "Field of View", "speedFov",
        "The view widens as you speed up, with a short push when boost\nstarts and when the travel drive engages."),
    speedRow(508, "Camera Shake", "speedShake",
        "A rumble while boosting, charging the travel drive and in travel mode,\n"
            .. "and a jolt when boost starts and when the travel drive engages or drops."),
    speedRow(562, "Motion Blur", "speedBlur",
        "Blur streaking out from your ship when boosting and in travel mode."),
    speedRow(616, "Chromatic Aberration", "speedAberration",
        "A red and blue colour split towards the edges when boosting and in travel mode."),
    speedRow(670, "Speed Vignette", "speedVignette",
        "Darker, round screen edges when boosting and in travel mode."),
    speedRow(724, "Travel Drive Effect", "speedTravelDrive",
        "The travel drive's ring in front of the ship, its streaks,\nand the blink when you leave travel mode."),
    speedRow(778, "Space Dust", "speedDust",
        "Specks of dust streaking past, so you can see how fast you fly.\nIn travel mode the drive pushes them aside."),
    dropdownRow(972, 272, 260, "Volumetric Quality", {
        toolTip = "How finely the haze, the nebulae, the ion storms and the travel drive's gas are drawn.\n"
            .. "Ultra draws the nebulae's and storms' detail every frame (sharper while turning),\n"
            .. "at several times High's cost.",
        selections = names(UserSettings.volumeQualities),
        getIndex = function() return GameState.render.volumeQuality end,
        setIndex = function(index) GameState.render.volumeQuality = index end
    }),
    dropdownRow(972, 330, 260, "Asteroid Detail", {
        toolTip = "Small rocks, gravel and dust round you inside an asteroid field.\n"
            .. "Lower draws fewer of them, more simply.",
        selections = names(UserSettings.asteroidDetails),
        getIndex = function() return GameState.render.asteroidDetail end,
        setIndex = function(index) GameState.render.asteroidDetail = index end
    }),
    UIComponent.MenuSlider {
        x = 700, y = 832, label = "Speed Effects Strength",
        toolTip = "Scales all the speed effects above together.\n100% is the default.",
        min = 0, max = 2, increment = 0.05, format = percent,
        get = function() return GameState.render.speedIntensity end,
        set = function(v) GameState.render.speedIntensity = v end
    },
    UIComponent.MenuSlider {
        x = 160, y = 542, label = "Wide-Angle Correction",
        toolTip = "Draws the sides of a wide view in instead of stretching them (the Panini projection):\nstraight up-and-down lines stay straight. 0% is the plain perspective; 50% is the default.",
        min = 0, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.render.panini end,
        set = function(v)
            GameState.render.panini = v
            UserSettings.applyFov()
        end
    },
    resetButton("graphics"),
}

local audioTab = flatten {
    UIComponent.MenuSlider {
        x = 110, y = 112, label = "Master Volume",
        toolTip = "Scales the music and the sound effects.",
        min = 0, max = 1, increment = 0.01, format = percent,
        get = function() return GameState.audio.masterVolume end,
        set = function(v)
            GameState.audio.masterVolume = v
            MusicPlayer:setGlobalVolume()
        end
    },
    UIComponent.MenuSlider {
        x = 110, y = 212, label = "Music Volume",
        toolTip = "Adjusts the music volume.",
        min = 0, max = 1, increment = 0.01, format = percent,
        get = function() return GameState.audio.musicVolume end,
        set = function(v) MusicPlayer:setVolume(v) end
    },
    UIComponent.MenuSlider {
        x = 110, y = 312, label = "SFX Volume",
        toolTip = "Adjusts the volume of the sound effects.",
        min = 0, max = 1, increment = 0.01, format = percent,
        get = function() return GameState.audio.effectsVolume end,
        set = function(v) GameState.audio.effectsVolume = v end
    },
    checkRow(272, 446, "Sound Enabled",
        "Turns all game audio off and on.",
        function() return GameState.audio.soundEnabled end,
        function(v)
            GameState.audio.soundEnabled = v
            MusicPlayer:setGlobalVolume()
        end),
    resetButton("audio"),
}

-- KEYBINDING: the bindings as a table, the same list as the in-game Controls
-- screen (Input/ControlsHelp.lua). Read-only for now: rebinding needs bindings
-- that can be changed and saved, which they can't yet.

-- Columns: x inside the table and width, design pixels. The table scrolls; the
-- scrollbar sits in the space right of the last column.
local KEY_COLUMNS = { { x = 0, w = 318 }, { x = 320, w = 396 }, { x = 718, w = 372 } }
local KEY_TABLE_W, KEY_TABLE_H = 1110, 760
local KEY_ROW_H, KEY_GROUP_H = 24, 32

local function keybindingTableHeight()
    local height = 0
    for _, group in ipairs(ControlsHelp.groups()) do
        height = height + KEY_GROUP_H + #group.rows * KEY_ROW_H
    end
    return height
end

---All rows, placed in a container as tall as the table.
local function keybindingRows(ctx)
    local C = MenuStyle.color
    local font = MenuStyle.fontOf("regular", 18)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedSize(KEY_COLUMNS[3].x + KEY_COLUMNS[3].w, keybindingTableHeight())
    local y = 0
    for _, group in ipairs(ControlsHelp.groups()) do
        MenuStyle.beginAt(ctx, 0, y, KEY_COLUMNS[3].x + KEY_COLUMNS[3].w, KEY_GROUP_H)
        Gui:text(group.title, MenuStyle.fontOf("medium", 20), C.heading)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
        Gui:setMarginEx(2, 0, 0, 3)
        Gui:endContainer()
        y = y + KEY_GROUP_H
        for _, row in ipairs(group.rows) do
            local cells = { row.action, row.keys, row.gamepad }
            for column, cell in ipairs(cells) do
                MenuStyle.beginAt(ctx, KEY_COLUMNS[column].x, y, KEY_COLUMNS[column].w, KEY_ROW_H - 1)
                if column == 1 then
                    Gui:rect()
                    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
                    Gui:setFixedHeight(MenuStyle.line(1, ctx.s))
                    Gui:setBackgroundColor(C.cellRule)
                else
                    Gui:setBackgroundColor(C.cell)
                end
                Gui:text(cell or "", font, column == 1 and C.label or C.text)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setMarginEx(column == 1 and 2 or 8, 0, 0, 0)
                Gui:setMaxWidth(KEY_COLUMNS[column].w - 12) -- a longer text ends with "…"
                Gui:endContainer()
            end
            y = y + KEY_ROW_H
        end
    end
    Gui:endContainer()
end

-- Made once, so it keeps its scroll position.
local keyScale = 1 -- the menu's UI scale, for the table's rule lines
local keybindingScroll = UIComponent.ScrollArea {
    width = KEY_TABLE_W,
    height = KEY_TABLE_H,
    scrollDirection = Enums.UI.ScrollDirection.Vertical,
    scrollbarFading = false,
    scrollbarSize = 8,
    scrollbarBackgroundColor = MenuStyle.color.track,
    scrollbarKnobColor = MenuStyle.color.fill,
    contents = {
        { state = {}, render = function() keybindingRows({ s = keyScale, ox = 0, oy = 0 }) end }
    }
}

local keybindingTab = {
    UIComponent.MenuLabel { x = 101, y = 80, w = 318, size = 34, align = "center",
        text = "FUNCTION", color = MenuStyle.color.text },
    UIComponent.MenuLabel { x = 421, y = 80, w = 396, size = 34, align = "center",
        text = "KEYBOARD & MOUSE", color = MenuStyle.color.text },
    UIComponent.MenuLabel { x = 819, y = 80, w = 372, size = 34, align = "center",
        text = "GAMEPAD", color = MenuStyle.color.text },
    UIComponent.MenuRaw {
        x = 101, y = 150, w = KEY_TABLE_W, h = KEY_TABLE_H,
        fn = function(ctx)
            keyScale = ctx.s
            keybindingScroll:render()
        end
    },
    UIComponent.MenuLabel {
        x = 101, y = 930, size = 22, font = "regular", color = MenuStyle.color.dim,
        text = "Changing the bindings isn't possible yet."
    },
}

local tabs = { interfaceTab, hudTab, graphicsTab, audioTab, keybindingTab }

-- SCREEN

-- Where Back leads: the main menu's Main screen, unless the screen was opened
-- from somewhere else (`SettingsView:openFrom`, the in-game pause menu).
local leaveTo

local function switchToMainScreen()
    if leaveTo then
        leaveTo()
    else
        UIRouter:getCurrentPage():setView("Main")
    end
end

local function save()
    InitFiles:writeUserInits()
    HudProfile.save()
    savedSettings, savedHud = UserSettings.snapshot(), HudProfile.snapshot()
end

---Back: straight to the main menu, or first ask about unsaved changes.
local function back()
    if savedSettings and (UserSettings.differsFrom(savedSettings) or HudProfile.differsFrom(savedHud)) then
        confirmBack = true
    else
        switchToMainScreen()
    end
end

--- Back from the screen (the Back button; in game also Escape): leaves it, or
--- first asks about unsaved changes. With the question open, closes it.
function SettingsView:back()
    if confirmBack then
        confirmBack = false
    else
        back()
    end
end

--- Open the screen on `page` with Back leading to `leave()` rather than the
--- main menu: the in-game pause menu opens it this way (LimitTheoryRedux).
---@param page UIPage the page the screen shows on (it holds this view too)
---@param leave fun() called when the player leaves the screen
function SettingsView:openFrom(page, leave)
    leaveTo = leave
    page:setView(self.name)
end

--- Back on the main menu, Back leads to its Main screen again.
function SettingsView:clearOpenedFrom()
    leaveTo = nil
end

-- The "unsaved changes" modal, centred.
local CONFIRM_X, CONFIRM_Y, CONFIRM_W, CONFIRM_H = 700, 400, 600, 300

local confirmModal = UIComponent.MenuOverlay {
    visible = function() return confirmBack end,
    contents = {
        UIComponent.MenuPanel {
            x = CONFIRM_X, y = CONFIRM_Y, w = CONFIRM_W, h = CONFIRM_H, band = 90,
            contents = {
                UIComponent.MenuClose { x = CONFIRM_W - 48, y = 6, callback = function() confirmBack = false end },
                UIComponent.MenuLabel { x = 0, y = 22, w = CONFIRM_W, h = 48, size = 34, align = "center",
                    text = "UNSAVED CHANGES", color = MenuStyle.color.text },
                UIComponent.MenuLabel { x = 0, y = 118, w = CONFIRM_W, h = 34, size = 25, align = "center",
                    text = "Some settings changed since you last saved." },
                UIComponent.MenuLabel {
                    x = 0, y = 152, w = CONFIRM_W, h = 30, size = 20,
                    font = "regular", align = "center", color = MenuStyle.color.dim,
                    text = "Save them, or undo them and go back."
                },
                UIComponent.MenuButton {
                    x = 70, y = 214, w = 210, h = 46, size = 24, title = "Save", style = "go",
                    callback = function()
                        save()
                        switchToMainScreen()
                    end
                },
                UIComponent.MenuButton {
                    x = 320, y = 214, w = 210, h = 46, size = 24, title = "Undo changes",
                    toolTip = "Puts every setting back to how it was\nwhen you opened Settings or last saved.",
                    callback = function()
                        UserSettings.restore(savedSettings)
                        HudProfile.restore(savedHud)
                        switchToMainScreen()
                    end
                },
            }
        },
    }
}

local navItems = {}
for index, name in ipairs(settingsCategoryNames) do
    navItems[index] = { title = name, callback = function() settingsCategory = index end }
end

SettingsView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 140, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54,
                    align = "center", text = "SETTINGS", color = MenuStyle.color.text },
                UIComponent.MenuNav { y = 288, items = navItems, align = "left", itemHeight = 55, size = 28,
                    selected = function() return settingsCategory end },
                UIComponent.MenuButton { x = 30, y = 1006, w = 112, h = 36, title = "Back", callback = back },
                UIComponent.MenuButton {
                    x = 191, y = 1006, w = 112, h = 36, title = "Save",
                    toolTip = "Saves the settings.",
                    callback = save
                },
            }
        },
        UIComponent.MenuPanel {
            x = 585, y = 52, w = 1355, h = 1018,
            contents = function() return tabs[settingsCategory] or tabs[1] end
        },
        confirmModal,
    }
})

return SettingsView
