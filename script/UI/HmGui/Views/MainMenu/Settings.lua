---@class SettingsView: UIView
---@field exit fun()|nil
---@field back fun()|nil
local SettingsView = UICore.View {
    name = "Settings",
    noDarken = true -- the sidebar and the panel carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MusicPlayer = require("Shared.Audio.MusicPlayer")
local ShipVoice = require("Shared.Audio.ShipVoice")
local InitFiles = require("Core.Util.InitFiles")
local UserSettings = require("Shared.UserSettings")
local ControlsHelp = require("Input.ControlsHelp")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

-- The tabs follow the start menu mockups: Interface, Graphics, Audio, Keybindings,
-- in the menu style (UI/HmGui/Styles/MenuStyle.lua), with HUD (when each HUD
-- element shows, after the HUD modes mock) after Interface. Only settings the
-- game acts on are shown. Positions are design pixels inside the panel.

-- Supersampling choices (Off, 2x, 4x) as `GameState.render.superSampleRate`
-- values (the renderer reads it every frame, user.ini keeps it).
local superSampleRates = { 1, 2, 4 }
local superSampleNames = { "Off", "2×", "4×" }

local function getSuperSampleStep()
    local rate = GameState.render.superSampleRate
    for step, stepRate in ipairs(superSampleRates) do
        if stepRate == rate then return step end
    end
    return 1
end

-- Settings apply as they change. `savedSettings` is how they were when the
-- screen opened or Save was last pressed: Back offers to save the changes or to
-- undo them (back to `savedSettings`) when they differ.
---@type SettingsSnapshot|nil
local savedSettings = nil
local confirmBack = false
---@type TimeStamp|nil
local savedAt = nil
local SAVE_CONFIRM_SECONDS = 2

function SettingsView:onInput() end
function SettingsView:onUpdate(_dt) end

function SettingsView:onViewOpen(_isPageOpen)
    savedSettings = UserSettings.snapshot()
    confirmBack = false
    savedAt = nil
end

--- Leaving the Settings screen saves the settings to user.ini, so they are kept
--- however the game is closed afterwards (not only through the Exit button).
function SettingsView:onViewClose(_isPageClose)
    confirmBack = false
    savedAt = nil
    InitFiles:writeUserInits()
end

local settingsCategory = 1
local settingsCategoryNames = { "Interface", "HUD", "Graphics", "Audio", "Keybindings" }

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
---@param label string
---@param toolTip string|nil
---@param get fun(): boolean
---@param set fun(value: boolean)
---@return MenuWidget[]
local function checkRow(labelRight, y, label, toolTip, get, set)
    return {
        UIComponent.MenuLabel { x = labelRight, y = y, h = 40, align = "right", text = label },
        UIComponent.MenuCheckbox { x = labelRight + 30, y = y, toolTip = toolTip, get = get, set = set },
    }
end

---A dropdown with its label right-aligned to the left of it.
---@param labelRight number
---@param y number
---@param width number
---@param label string
---@param dropdownArgs { x?: number, y?: number, w?: number, selections: string[]|(fun(): string[]), getIndex: (fun(): integer|nil), setIndex: (fun(index: integer)), enabled?: (fun(): boolean)|nil, toolTip?: string|(fun(): string)|nil }
---@return MenuWidget[]
local function dropdownRow(labelRight, y, width, label, dropdownArgs)
    return {
        UIComponent.MenuLabel { x = labelRight, y = y, h = 40, align = "right", text = label },
        UIComponent.MenuDropdown {
            x = labelRight + 18,
            y = y,
            w = width,
            selections = dropdownArgs.selections,
            getIndex = dropdownArgs.getIndex,
            setIndex = dropdownArgs.setIndex,
            enabled = dropdownArgs.enabled,
            toolTip = dropdownArgs.toolTip,
        },
    }
end

---One list of widgets from rows (each a widget or a list of widgets).
---@param rows (MenuWidget|MenuWidget[])[]
---@return MenuWidget[]
local function flatten(rows)
    ---@type MenuWidget[]
    local list = {}
    for _, row in ipairs(rows) do
        if row.render then
            list[#list + 1] = row --[[@as MenuWidget]]
        else
            for _, w in ipairs(row --[[@as MenuWidget[] ]]) do list[#list + 1] = w end
        end
    end
    return list
end

local function resetButton(group)
    return UIComponent.MenuButton {
        x = 56, y = 950, w = 272, h = 42, size = 25,
        title = "Reset to default",
        toolTip = "Puts the settings on this tab back to their defaults.",
        callback = function() UserSettings.reset(group) end
    }
end

local function percent(v)
    return string.format("%d%%", math.floor(v * 100 + 0.5))
end

---The names of a list of tables with a `name`.
---@param list { name: string }[]
---@return string[]
local function names(list)
    ---@type string[]
    local result = {}
    for index, entry in ipairs(list) do result[index] = entry.name end
    return result
end

---A speed effect's checkbox (GameState.render[key], read by SpeedFeelSystem).
local function speedRow(y, label, key, toolTip)
    return checkRow(972, y, label, toolTip,
        function() return GameState.render[key] == true end,
        function(v)
            local render = GameState.render
            render[key] = v
        end)
end

-- TABS

local interfaceTab = flatten {
    checkRow(378, 104, "Invert Vertical Look",
        "Inverts up and down for steering the ship and for the free camera.",
        function() return GameState.input.invertPitch end,
        function(v) GameState.input.invertPitch = v end),
    checkRow(378, 162, "Draw HUD",
        "Shows the HUD when a game starts.\nF9 hides and shows it during a game.",
        function() return GameState.ui.drawHud end,
        function(v) GameState.ui.drawHud = v end),
    checkRow(378, 220, "Show HUD Indicator Names",
        "Shows the names next to planets, stations and asteroids.",
        function() return GameState.ui.showIndicatorNames end,
        function(v) GameState.ui.showIndicatorNames = v end),
    checkRow(378, 278, "Send Crash Reports",
        "After a crash, the next launch sends the crash report to the developers.\nIt holds the error, the game's log and your system type, not your name or files.",
        function() return GameState.privacy.sendCrashReports end,
        function(v) GameState.privacy.sendCrashReports = v end),
    UIComponent.MenuSlider {
        x = 790, y = 92, label = "Mouse Sensitivity",
        toolTip = "How far the ship and the free and map cameras turn when you move the mouse.\n50% is the default.",
        min = 0.05, max = 1, increment = 0.05, format = percent,
        get = function() return GameState.input.mouseSensitivity end,
        set = function(v) GameState.input.mouseSensitivity = v end
    },
    UIComponent.MenuSlider {
        x = 790, y = 192, label = "UI Scale",
        toolTip = "The size of the in-game HUD. At 100% it fits the window's height.\nThe menus fit themselves to the window.",
        min = 0.5, max = 1.5, increment = 0.05, format = percent,
        get = function() return GameState.ui.hudScale end,
        set = function(v) GameState.ui.hudScale = v end
    },
    resetButton("interface"),
}

-- HUD: a table of the HUD's elements, each with when it shows. Popup: while
-- it has news, and the popup time after.
local HUD_COLUMNS = { element = 101, shows = 760, showsW = 420, right = 1254 }

---A HUD element's row: its name, what it is (dim, under it), and its control.
local function hudRow(y, name, about, control)
    return {
        UIComponent.MenuLabel { x = HUD_COLUMNS.element, y = y, h = 40, text = name },
        UIComponent.MenuLabel {
            x = HUD_COLUMNS.element, y = y + 40, h = 52, size = 20, font = "regular", color = MenuStyle.color.dim,
            text = about
        },
        control,
    }
end

local hudTab = flatten {
    UIComponent.MenuLabel { x = HUD_COLUMNS.element, y = 80, size = 34, text = "HUD", color = MenuStyle.color.text },
    UIComponent.MenuRaw {
        x = HUD_COLUMNS.element, y = 140, w = HUD_COLUMNS.right - HUD_COLUMNS.element, h = 4,
        ---@param ctx MenuContext
        fn = function(ctx)
            Gui:rect()
            Gui:setFixedSize(HUD_COLUMNS.right - HUD_COLUMNS.element, MenuStyle.line(1, ctx.s))
            Gui:setBackgroundColor(MenuStyle.color.rule)
        end
    },
    hudRow(176, "Popup Time", "How long HUD popups stay visible after an alert.", UIComponent.MenuSlider {
        x = HUD_COLUMNS.shows, y = 146, label = "",
        toolTip = "How long HUD popups stay visible after an alert.",
        min = 1, max = 15, increment = 1,
        format = function(v) return string.format("%d s", math.floor(v + 0.5)) end,
        get = function() return GameState.ui.hudPopupTime end,
        set = function(v) GameState.ui.hudPopupTime = v end
    }),
    hudRow(276, "Fade When Idle", "Dims after a few quiet seconds, then hides; combat, a hit,\na target or a key brings it back.", UIComponent.MenuCheckbox {
        x = HUD_COLUMNS.shows + HUD_COLUMNS.showsW / 2 - 20, y = 276,
        toolTip = "The HUD dims after 4 s with nothing happening and hides after 10 s.",
        get = function() return GameState.ui.hudFade end,
        set = function(v) GameState.ui.hudFade = v end
    }),
    resetButton("hud"),
}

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
            ---@type string[]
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
        x = 160, y = 330, label = "Vertical Field of View",
        toolTip = "How much of the scene you see from top to bottom, in degrees.",
        min = 50, max = 100, increment = 1,
        format = function(v) return string.format("%d°", math.floor(v + 0.5)) end,
        get = function() return GameState.render.fov end,
        set = function(v)
            GameState.render.fov = v
            UserSettings.applyFov()
        end
    },
    checkRow(272, 456, "Vertical Sync",
        "Waits for the screen's refresh before showing a frame:\nno tearing, but the frame rate is capped to the refresh rate.",
        function() return GameState.render.vsync end,
        function(v)
            GameState.render.vsync = v
            UserSettings.applyVsync()
        end),
    checkRow(272, 518, "Smoothing",
        "Smooths jagged edges (FXAA). Cheap; supersampling smooths them better.",
        function() return GameState.render.smoothing end,
        function(v)
            GameState.render.smoothing = v
            UserSettings.applyPostFx()
        end),
    checkRow(272, 580, "Bloom",
        "The glow around bright light sources.",
        function() return GameState.render.bloom end,
        function(v)
            GameState.render.bloom = v
            UserSettings.applyPostFx()
        end),
    checkRow(272, 642, "Film Grain",
        "Subtle film grain used by the Limit Theory and Deep Space looks.",
        function() return GameState.render.filmGrain ~= false end,
        function(v)
            GameState.render.filmGrain = v
            UserSettings.applyPostFx()
        end),
    dropdownRow(272, 704, 260, "Look", {
        toolTip = "Post-processing and color grading preset:\nRealistic, Meridian (Default), Limit Theory, or Deep Space.",
        selections = (function()
            local Looks = require("Shared.Rendering.Looks")
            ---@type string[]
            local list = {}
            for _, id in ipairs(Config.render.looks.order) do
                list[#list + 1] = Looks.name(id)
            end
            return list
        end)(),
        getIndex = function()
            return require("Shared.Rendering.Looks").index(GameState.render.look)
        end,
        setIndex = function(index)
            GameState.render.look = Config.render.looks.order[index] or Config.render.looks.default
            UserSettings.applyPostFx()
        end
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
    dropdownRow(972, 160, 260, "Supersampling", {
        toolTip =
        "Renders the scene at 2× or 4× the screen resolution, for smoother edges.\nCosts frame rate. 4× only fits screens up to 2048 pixels wide; larger screens use 2×.",
        selections = superSampleNames,
        getIndex = getSuperSampleStep,
        setIndex = function(step) GameState.render.superSampleRate = superSampleRates[step] end
    }),
    -- Speed effects (SpeedFeelSystem reads these every frame)
    UIComponent.MenuLabel { x = 972, y = 236, h = 40, align = "right", size = 25, text = "SPEED EFFECTS" },
    speedRow(290, "Field of View", "speedFov",
        "The view widens as you speed up, with a short push when boost\nstarts and when warp speed engages."),
    speedRow(344, "Camera Shake", "speedShake",
        "Camera shake from flight rumble, warp speed kicks, incoming hits,\nnearby explosions, debris impacts, and system jumps."),
    speedRow(398, "Motion Blur", "speedBlur",
        "Blur streaking out from your ship when boosting and at warp speed."),
    speedRow(452, "Chromatic Aberration", "speedAberration",
        "A red and blue color split toward the edges when boosting and at warp speed."),
    speedRow(506, "Speed Vignette", "speedVignette",
        "Darker, round screen edges when boosting and at warp speed."),
    speedRow(560, "Warp Speed Effect", "speedTravelDrive",
        "The warp ring in front of the ship, its streaks,\nand the blink when you drop out of warp speed."),
    speedRow(614, "Space Dust", "speedDust",
        "Specks of dust streaking past, so you can see how fast you fly.\nAt warp speed the drive pushes them aside."),
    UIComponent.MenuSlider {
        x = 700, y = 676, label = "Speed Effects Strength",
        toolTip = "Scales the visual speed effects above together (independent of camera shake).\n100% is the default.",
        min = 0, max = 2, increment = 0.05, format = percent,
        get = function() return GameState.render.speedIntensity end,
        set = function(v) GameState.render.speedIntensity = v end
    },
    UIComponent.MenuSlider {
        x = 700, y = 782, label = "Camera Shake Intensity",
        toolTip = "Scales all camera shake (flight, combat, explosions, debris, and jumps).\n0% disables shake without affecting other speed effects. 100% is the default.",
        min = 0, max = 2, increment = 0.05, format = percent,
        get = function()
            return GameState.render.shakeIntensity ~= nil and GameState.render.shakeIntensity or 1.0
        end,
        set = function(v) GameState.render.shakeIntensity = v end
    },
    resetButton("graphics"),
}

local audioTab = flatten {
    UIComponent.MenuSlider {
        x = 110, y = 112, label = "Master Volume",
        toolTip = "Scales the music, sound effects, and ship AI voice.",
        min = 0, max = 1, increment = 0.01, format = percent,
        get = function() return GameState.audio.masterVolume end,
        set = function(v)
            GameState.audio.masterVolume = v
            MusicPlayer:setGlobalVolume()
            ShipVoice.refreshVolume()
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
    UIComponent.MenuSlider {
        x = 110, y = 412, label = "Ship AI Voice Volume",
        toolTip = "Adjusts the volume of the ship computer voice alerts.",
        min = 0, max = 1, increment = 0.01, format = percent,
        get = function() return GameState.audio.voiceVolume end,
        set = function(v)
            GameState.audio.voiceVolume = v
            ShipVoice.refreshVolume()
        end
    },
    checkRow(272, 546, "Sound Enabled",
        "Turns all game audio off and on.",
        function() return GameState.audio.soundEnabled end,
        function(v)
            GameState.audio.soundEnabled = v
            MusicPlayer:setGlobalVolume()
            ShipVoice.refreshVolume()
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
local KEY_ROW_H = 24
local KEY_GROUP_H = 32

local function keybindingTableHeight()
    local height = 0
    for _, group in ipairs(ControlsHelp.groups()) do
        height = height + KEY_GROUP_H + #group.rows * KEY_ROW_H
    end
    return height
end

---All rows, placed in a container as tall as the table.
---@param ctx MenuContext
local function keybindingRows(ctx)
    local C = MenuStyle.color
    local font = MenuStyle.fontOf("regular", 18)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedSize(KEY_COLUMNS[3].x + KEY_COLUMNS[3].w, keybindingTableHeight())
    local cursor = { y = 0 }
    for _, group in ipairs(ControlsHelp.groups()) do
        MenuStyle.beginAt(ctx, 0, cursor.y, KEY_COLUMNS[3].x + KEY_COLUMNS[3].w, KEY_GROUP_H)
        Gui:text(group.title, MenuStyle.fontOf("medium", 20), C.heading)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
        Gui:setMarginEx(2, 0, 0, 3)
        Gui:endContainer()
        cursor.y = cursor.y + KEY_GROUP_H
        for _, row in ipairs(group.rows) do
            local cells = { row.action, row.keys, row.gamepad }
            for column, cell in ipairs(cells) do
                MenuStyle.beginAt(ctx, KEY_COLUMNS[column].x, cursor.y, KEY_COLUMNS[column].w, KEY_ROW_H - 1)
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
            cursor.y = cursor.y + KEY_ROW_H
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
        { render = function() keybindingRows({ s = keyScale, ox = 0, oy = 0 }) end }
    }
}

local keybindingTab = {
    UIComponent.MenuLabel { x = 101, y = 80, w = 318, size = 34, align = "center", text = "FUNCTION", color = MenuStyle.color.text },
    UIComponent.MenuLabel { x = 421, y = 80, w = 396, size = 34, align = "center", text = "KEYBOARD & MOUSE", color = MenuStyle.color.text },
    UIComponent.MenuLabel { x = 819, y = 80, w = 372, size = 34, align = "center", text = "GAMEPAD", color = MenuStyle.color.text },
    UIComponent.MenuRaw {
        x = 101, y = 150, w = KEY_TABLE_W, h = KEY_TABLE_H,
        ---@param ctx MenuContext
        fn = function(ctx)
            keyScale = ctx.s
            keybindingScroll:render()
        end
    },
}

local tabs = { interfaceTab, hudTab, graphicsTab, audioTab, keybindingTab }

-- SCREEN

--- Where Back goes: the main menu, or (opened from the pause menu in game)
--- whatever `SettingsView.exit` says.
local function switchToMainScreen()
    if SettingsView.exit then
        SettingsView.exit()
        return
    end
    UIRouter:getCurrentPage():setView("Main")
end

local function save()
    InitFiles:writeUserInits()
    savedSettings = UserSettings.snapshot()
    savedAt = TimeStamp.Now()
end

---@return string
local function saveButtonTitle()
    if savedAt then
        if savedAt:getElapsed() >= SAVE_CONFIRM_SECONDS
            or (savedSettings and UserSettings.differsFrom(savedSettings)) then
            savedAt = nil
        else
            return "Saved"
        end
    end
    return "Save"
end

---Back: straight to the main menu, or first ask about unsaved changes.
local function back()
    if savedSettings and UserSettings.differsFrom(savedSettings) then
        confirmBack = true
    else
        switchToMainScreen()
    end
end

--- Back, as Escape asks for it in game (the unsaved-changes question first).
function SettingsView.back()
    if confirmBack then
        confirmBack = false
        return
    end
    back()
end

function SettingsView:onBack()
    SettingsView.back()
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
                UIComponent.MenuLabel { x = 0, y = 22, w = CONFIRM_W, h = 48, size = 34, align = "center", text = "UNSAVED CHANGES", color = MenuStyle.color.text },
                UIComponent.MenuLabel { x = 0, y = 118, w = CONFIRM_W, h = 34, size = 25, align = "center", text = "Some settings changed since you last saved." },
                UIComponent.MenuLabel {
                    x = 0, y = 152, w = CONFIRM_W, h = 30, size = 20, font = "regular", align = "center", color = MenuStyle.color.dim,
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
                        if savedSettings then UserSettings.restore(savedSettings) end
                        switchToMainScreen()
                    end
                },
            }
        },
    }
}

---@type { title: string, callback: fun() }[]
local navItems = {}
for index, name in ipairs(settingsCategoryNames) do
    navItems[index] = { title = name, callback = function() settingsCategory = index end }
end

SettingsView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 140, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "SETTINGS", color = MenuStyle.color.text },
                UIComponent.MenuNav { y = 288, items = navItems, align = "left", itemHeight = 55, size = 28, selected = function() return settingsCategory end },
                UIComponent.MenuButton { x = 30, y = 1006, w = 112, h = 36, title = "Back", callback = back },
                UIComponent.MenuButton {
                    x = 191, y = 1006, w = 112, h = 36, title = saveButtonTitle,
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
