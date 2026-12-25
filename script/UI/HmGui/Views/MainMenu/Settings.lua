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
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local Looks = require("Shared.Rendering.Looks")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudModeDialog = require("UI.HmGui.Views.MainMenu.HudModeDialog")
local HudRuleDialog = require("UI.HmGui.Views.MainMenu.HudRuleDialog")
local HudLayoutEditor = require("UI.HmGui.Views.MainMenu.HudLayoutEditor")
local HudExportDialog = require("UI.HmGui.Views.MainMenu.HudExportDialog")
local HudImportDialog = require("UI.HmGui.Views.MainMenu.HudImportDialog")
local SettingsHud = require("UI.HmGui.Views.MainMenu.SettingsHud")
local SettingsHudElements = require("UI.HmGui.Views.MainMenu.SettingsHudElements")

-- The tabs follow the start menu mockups: Interface, Graphics, Audio, Keybinding,
-- in the menu style (UI/HmGui/Styles/MenuStyle.lua), with HUD (SettingsHud:
-- the HUD's modes, its elements and the rules that switch its modes) after
-- Interface. Only settings the game acts on are shown. Positions are design
-- pixels inside the panel.

-- The render resolution's choices as `GameState.render.superSampleRate` values
-- (the renderer reads it every frame, user.ini keeps it): the scene's size over the
-- screen's on each axis.
local superSampleRates = { 0.5, 0.59, 0.67, 0.77, 0.85, 1, 2, 4 }
local superSampleLabels = { "50%", "59%", "67%", "77%", "85%", "100%", "2x", "4x" }

-- The choices' names, each with the size it draws at in the window as it is now.
local superSampleNames, namedFor = {}, nil
local function getSuperSampleNames()
    local win = Window:size()
    local key = win.x .. "x" .. win.y
    if namedFor == key then return superSampleNames end
    namedFor = key
    for i, rate in ipairs(superSampleRates) do
        superSampleNames[i] = string.format("%s (%d x %d)", superSampleLabels[i],
            math.floor(win.x * rate + 0.5), math.floor(win.y * rate + 0.5))
    end
    return superSampleNames
end

local function getSuperSampleStep()
    local rate = GameState.render.superSampleRate
    for step, stepRate in ipairs(superSampleRates) do
        if math.abs(stepRate - rate) < 0.005 then return step end
    end
    return 6 -- 100%
end

-- Settings apply as they change. `savedSettings` (and `savedHud`, the HUD
-- profile) is how they were when the screen opened or Save was last pressed:
-- Back offers to save the changes or to undo them when they differ.
local savedSettings, savedHud
local confirmBack = false

-- The Keybinding tab's groups, made when the screen opens: in game the
-- scenario's own keys end the list. `keyTable` is their layout, made on the
-- tab's first draw after that.
---@type ControlsHelpGroup[]
local keyGroups = {}
local keyTable

function SettingsView:onInput() end
function SettingsView:onUpdate(dt) end

function SettingsView:onViewOpen(isPageOpen)
    savedSettings, savedHud = UserSettings.snapshot(), HudProfile.snapshot()
    keyGroups, keyTable = ControlsHelp.groups(LimitTheoryRedux.scenario), nil
    confirmBack = false
    SettingsHud.reset()
    HudRuleDialog.close()
    HudModeDialog.close()
    HudExportDialog.close()
    HudImportDialog.close()
    HudLayoutEditor.close()
end

--- Leaving the Settings screen saves the settings to user.ini (and the HUD
--- profile to hud.toml), so they are kept however the game is closed
--- afterwards (not only through the Exit button).
function SettingsView:onViewClose(isPageClose)
    confirmBack = false
    HudLayoutEditor.close()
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

---@return ControlsHelpGroup[] groups the Keybinding tab's groups, in the order it lists them
function SettingsView:getKeyGroups()
    return keyGroups
end

--- Show page `index` of the HUD tab (see `SettingsHud.PAGES`).
---@param index integer
function SettingsView:setHudPage(index)
    SettingsHud.setPage(index)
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

-- The Radio Calls choices (GameState.ui.hudRadio), in the dropdown's order, and each one's place there.
local RADIO_CHOICES = { "all", "important", "off" }
local RADIO_INDEX = { all = 1, important = 2, off = 3 }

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
        "Shows names at the marks of planets, stations and ships in your view.",
        function() return GameState.ui.showIndicatorNames end,
        function(v) GameState.ui.showIndicatorNames = v end),
    checkRow(378, 278, "Developer Tools",
        "Adds developer tools: teleporting and gate jumps in the map's right-click menu,\n"
            .. "and a Debug menu in the pause menu (Escape).",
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
    dropdownRow(886, 724, 260, "Radio Calls", {
        toolTip = "What ships and stations near you say, in flight: every call, only those from fights\n"
            .. "and calls for help, or none.",
        selections = { "All", "Important only", "Off" },
        getIndex = function() return RADIO_INDEX[GameState.ui.hudRadio] or 1 end,
        setIndex = function(i) GameState.ui.hudRadio = RADIO_CHOICES[i] end
    }),
    UIComponent.MenuSlider {
        x = 160, y = 470, label = "Aim Assist",
        toolTip = "How far your guns' aim is pulled to where a shot meets the target (its lead) while\n"
            .. "the target is near your cursor: 0% is your aim alone; 100% aims at the lead itself.",
        min = 0, max = 1, increment = 0.05, format = function(v) return v <= 0 and "Off" or percent(v) end,
        get = function() return GameState.input.aimAssist end,
        set = function(v) GameState.input.aimAssist = v end
    },
    UIComponent.MenuSlider {
        x = 160, y = 570, label = "Aim Assist Cone",
        toolTip = "How near your cursor a target's lead has to be for the assist to take it,\n"
            .. "as an angle round the cursor. The reticle shows it as a faint ring.",
        min = Config.game.playerAim.coneMinDeg, max = Config.game.playerAim.coneMaxDeg, increment = 0.5,
        format = function(v) return string.format("%.1f°", v) end,
        get = function() return GameState.input.aimAssistCone end,
        set = function(v) GameState.input.aimAssistCone = v end
    },
    checkRow(378, 680, "Performance Panel",
        "Frame times, the GPU's heaviest passes, memory and hitches, in the bottom-right corner.\n"
            .. "Starting the game with --perf-panel shows it for that run.",
        function() return GameState.ui.perfPanel end,
        function(v) GameState.ui.perfPanel = v end),
    checkRow(378, 742, "Slow Down at Low FPS",
        "Below 15 frames a second the world runs a little slower, down to half speed, so ships\n"
            .. "stay smooth to steer. It is back at full speed as soon as the frame rate allows.",
        function() return GameState.ui.lowFpsSlowdown end,
        function(v) GameState.ui.lowFpsSlowdown = v end),
    resetButton("interface"),
}

local hudTab = SettingsHud.tab(resetButton("hud", HudProfile.reset))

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
        toolTip = "How much of the scene you see from side to side, in degrees.\n"
            .. "Lower shows things larger, as they are to the eye; 90° is the default.",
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
    dropdownRow(272, 638, 320, "Look", {
        toolTip = "How the picture is graded: Realistic (the scene's own colour),\n"
            .. "Limit Theory Redux (the game's own look), Limit Theory (the original's painterly look)\n"
            .. "or Deep Space (darker and grimmer).\n"
            .. "The Look key (" .. ControlsHelp.keysOf(GeneralActions.CycleLook)
            .. ") switches it in flight and in photo mode.",
        selections = function()
            local list = {}
            for index, name in ipairs(Config.render.looks.order) do list[index] = Looks.name(name) end
            return list
        end,
        getIndex = function() return Looks.index(GameState.render.look) end,
        setIndex = function(index)
            GameState.render.look = Config.render.looks.order[index]
            UserSettings.applyLook()
        end
    }),
    checkRow(272, 708, "Vertical Sync",
        "Waits for the screen's refresh before showing a frame:\n"
            .. "no tearing, but the frame rate is capped to the refresh rate.",
        function() return GameState.render.vsync end,
        function(v)
            GameState.render.vsync = v
            UserSettings.applyVsync()
        end),
    checkRow(272, 770, "Smoothing",
        "Smooths jagged edges (FXAA). Cheap; supersampling smooths them better.",
        function() return GameState.render.smoothing end,
        function(v)
            GameState.render.smoothing = v
            UserSettings.applyPostFx()
        end),
    checkRow(272, 832, "Bloom",
        "The glow around bright light sources.",
        function() return GameState.render.bloom end,
        function(v)
            GameState.render.bloom = v
            UserSettings.applyPostFx()
        end),
    checkRow(272, 894, "Film Grain",
        "The fine film grain the Limit Theory and Deep Space looks lay over the picture.\n"
            .. "Photo mode's own grain still works with it off.",
        function() return GameState.render.filmGrain end,
        function(v)
            GameState.render.filmGrain = v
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
    dropdownRow(972, 156, 260, "Render Resolution", {
        toolTip =
        "The resolution the scene is drawn at, on each side, against the screen's.\n"
            .. "Below 100% runs faster and is scaled up; text and menus stay sharp.\n"
            .. "2x and 4x smooth edges and cost frame rate. 4x fits screens up to 2048 pixels wide.",
        selections = getSuperSampleNames,
        size = 22, -- so its longest name fits the field
        getIndex = getSuperSampleStep,
        setIndex = function(step) GameState.render.superSampleRate = superSampleRates[step] end
    }),
    -- Speed effects (SpeedFeelSystem reads these every frame)
    UIComponent.MenuLabel { x = 972, y = 458, h = 40, align = "right", size = 25, text = "SPEED EFFECTS" },
    speedRow(512, "Field of View", "speedFov",
        "The view widens as you speed up, with a short push when boost\nstarts and when the travel drive engages."),
    speedRow(566, "Camera Shake", "speedShake",
        "A rumble while boosting, charging the travel drive and in travel mode,\n"
            .. "and a jolt when boost starts and when the travel drive engages or drops."),
    speedRow(620, "Motion Blur", "speedBlur",
        "Blur streaking out from your ship when boosting and in travel mode."),
    speedRow(674, "Chromatic Aberration", "speedAberration",
        "A red and blue colour split towards the edges when boosting and in travel mode."),
    speedRow(728, "Speed Vignette", "speedVignette",
        "Darker, round screen edges when boosting and in travel mode."),
    speedRow(782, "Travel Drive Effect", "speedTravelDrive",
        "Space bending round your ship while the travel drive spools up and flies."),
    speedRow(836, "Space Dust", "speedDust",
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
    checkRow(972, 388, "Local Exposure",
        "Exposes bright and dark parts of the view apart, as the eye adapts:\n"
            .. "dark ground under a bright sky stays readable at dusk.",
        function() return GameState.render.localExposure ~= false end,
        function(v)
            GameState.render.localExposure = v
            UserSettings.applyPostFx()
        end),
    UIComponent.MenuSlider {
        x = 700, y = 890, label = "Speed Effects Strength",
        toolTip = "Scales all the speed effects above together.\n100% is the default.",
        min = 0, max = 2, increment = 0.05, format = percent,
        get = function() return GameState.render.speedIntensity end,
        set = function(v) GameState.render.speedIntensity = v end
    },
    UIComponent.MenuSlider {
        x = 160, y = 542, label = "Wide-Angle Correction",
        toolTip = "Draws the sides of a wide view in instead of stretching them (the Panini projection):\n"
            .. "straight up-and-down lines stay straight. 0% is the plain perspective; 50% is the default.",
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

-- KEYBINDING: the bindings as a table (Input/ControlsHelp.lua; `keyGroups`).
-- Read-only for now: rebinding needs bindings that can be changed and saved,
-- which they can't yet.

-- Columns: x inside the table and width, design pixels. The table scrolls; the
-- scrollbar sits in the space right of the last column.
local KEY_COLUMNS = { { x = 0, w = 318 }, { x = 320, w = 396 }, { x = 718, w = 372 } }
local KEY_TABLE_W, KEY_TABLE_H = 1110, 760
local KEY_ROW_H, KEY_GROUP_H = 24, 32 -- a row is KEY_ROW_H for each line of its action
local KEY_TEXT_ROOM = 12 -- a cell's text margin and the room right of its text
local KEY_ROWS_W = KEY_COLUMNS[3].x + KEY_COLUMNS[3].w

---`text` broken between words into lines no wider than `width` design pixels in
---`font`, joined with "\n". Measured at the design size with 10% to spare: HmGui
---draws the font at the UI scale rounded to whole pixels, where its widths differ
---a little.
---@return string text
---@return integer lines
local function wrapLines(text, font, width)
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if line ~= "" and font:getSize2(try).x > 0.9 * width then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    lines[#lines + 1] = line
    return table.concat(lines, "\n"), #lines
end

---The table laid out from `keyGroups`, top to bottom: each group's title, then
---its rows. An action too long for its column takes more lines, and its row more
---height, rather than ending in "…".
local function layoutKeyTable()
    local font = MenuStyle.fontOf("regular", 18)
    local items, y = {}, 0
    for _, group in ipairs(keyGroups) do
        items[#items + 1] = { y = y, h = KEY_GROUP_H, title = group.title }
        y = y + KEY_GROUP_H
        for _, row in ipairs(group.rows) do
            local action, lines = wrapLines(row.action, font, KEY_COLUMNS[1].w - KEY_TEXT_ROOM)
            items[#items + 1] = { y = y, h = lines * KEY_ROW_H, cells = { action, row.keys, row.gamepad } }
            y = y + lines * KEY_ROW_H
        end
    end
    return { items = items, height = y }
end

---A group's title, across the table.
local function keyGroupTitle(ctx, item)
    MenuStyle.beginAt(ctx, 0, item.y, KEY_ROWS_W, item.h)
    Gui:text(item.title, MenuStyle.fontOf("medium", 20), MenuStyle.color.heading)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setMarginEx(2, 0, 0, 3)
    Gui:endContainer()
end

---A binding's row: its action over a rule, then its keys in filled cells.
local function keyRow(ctx, item, font)
    local C = MenuStyle.color
    for column, cell in ipairs(item.cells) do
        MenuStyle.beginAt(ctx, KEY_COLUMNS[column].x, item.y, KEY_COLUMNS[column].w, item.h - 1)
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
        Gui:setTextAlign(AlignHorizontal.Left)
        Gui:setMarginEx(column == 1 and 2 or 8, 0, 0, 0)
        Gui:setMaxWidth(KEY_COLUMNS[column].w - KEY_TEXT_ROOM) -- a longer line ends with "…"
        Gui:endContainer()
    end
end

---All rows, placed in a container as tall as the table.
local function keybindingRows(ctx)
    keyTable = keyTable or layoutKeyTable()
    local font = MenuStyle.fontOf("regular", 18)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedSize(KEY_ROWS_W, keyTable.height)
    for _, item in ipairs(keyTable.items) do
        if item.title then keyGroupTitle(ctx, item) else keyRow(ctx, item, font) end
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
    HudLayoutEditor.close()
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
--- first asks about unsaved changes. With the question open, closes it. While
--- the HUD layout editor is open it does nothing: the editor takes that
--- Escape as it draws, later in the frame.
function SettingsView:back()
    if HudLayoutEditor.isOpen() then return end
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
        HudRuleDialog.widget,
        HudModeDialog.widget,
        HudExportDialog.widget,
        HudImportDialog.widget,
        SettingsHudElements.widget,
    }
})
-- Settings > HUD > Edit HUD: over the whole window while it's open
SettingsView:addContent(HudLayoutEditor.widget)

return SettingsView
