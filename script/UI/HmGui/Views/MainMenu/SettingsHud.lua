-- Settings > HUD: the HUD preset (which elements show, where and when:
-- hud.toml) and the popup time, then one of three pages. Modes and elements:
-- a dropdown of the HUD's modes (pick one to see it), buttons to edit it or
-- add a mode (HudModeDialog), whether it's on the quick switcher, a table of
-- its elements, each with its news (what pops it up) and when it shows in the
-- mode picked, and Edit HUD, which opens the HUD layout editor on that mode
-- (HudLayoutEditor: where the elements sit and how big they are). Switching:
-- whether rules switch the modes by themselves, the rules and the conditions
-- they share (edited in HudRuleDialog), the mode for when no rule holds, and
-- how long a mode picked by hand holds. Elements: every element the HUD can
-- draw, the mods' with their switches (SettingsHudElements). Every page has
-- Import and Export, which share the HUD as a file or text (HudImportDialog,
-- HudExportDialog).
-- Positions are design pixels inside the Settings panel.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudModeDialog = require("UI.HmGui.Views.MainMenu.HudModeDialog")
local HudRuleDialog = require("UI.HmGui.Views.MainMenu.HudRuleDialog")
local HudLayoutEditor = require("UI.HmGui.Views.MainMenu.HudLayoutEditor")
local HudExportDialog = require("UI.HmGui.Views.MainMenu.HudExportDialog")
local HudImportDialog = require("UI.HmGui.Views.MainMenu.HudImportDialog")
local SettingsHudElements = require("UI.HmGui.Views.MainMenu.SettingsHudElements")
local C = MenuStyle.color

local SettingsHud = {}

--- The tab's pages, as its page switch names them.
SettingsHud.PAGES = { "Modes and elements", "Switching", "Elements" }

local page = 1
local modeShown = nil -- the mode the elements' table shows; nil: the mode in use

local COLUMNS = { element = 101, news = 470, shows = 760, showsW = 420, right = 1254 }
local ROWS = { top = 454, pitch = 40, h = 34 } -- the elements' rows

--- Back to the first page, showing the mode in use (as when Settings opens).
function SettingsHud.reset()
    page, modeShown = 1, nil
    SettingsHudElements.reset()
end

--- Shows page `index` of `SettingsHud.PAGES`.
---@param index integer
function SettingsHud.setPage(index)
    page = index
end

--- The mode the table shows: the one picked, while the profile has it, or the mode in use.
local function hudMode()
    if modeShown and HudProfile.mode(modeShown) then return modeShown end
    return HudProfile.modeInUse()
end

--- Shows mode `id` in the elements' table, as picking it in the dropdown does.
---@param id string
function SettingsHud.showMode(id)
    modeShown = id
end

--- The mode the elements' table shows.
---@return string
function SettingsHud.shownMode()
    return hudMode()
end

---A setting's row: its name, what it is (dim, under it), and its control.
local function hudRow(y, name, about, control)
    return {
        UIComponent.MenuLabel { x = COLUMNS.element, y = y, h = 40, text = name },
        UIComponent.MenuLabel {
            x = COLUMNS.element, y = y + 40, h = 30, size = 20, font = "regular", color = C.dim, text = about
        },
        control,
    }
end

---A line across the table, under its headers.
local function ruleLine(y)
    return UIComponent.MenuRaw {
        x = COLUMNS.element, y = y, w = COLUMNS.right - COLUMNS.element, h = 4,
        fn = function(ctx)
            Gui:rect()
            Gui:setFixedSize(COLUMNS.right - COLUMNS.element, MenuStyle.line(1, ctx.s))
            Gui:setBackgroundColor(C.rule)
        end
    }
end

---A header, in capitals.
local function header(x, y, text)
    return UIComponent.MenuLabel { x = x, y = y, size = 30, text = text, color = C.text }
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

---A widget made from `args` whose y is `y()`, read every frame.
local function movable(make, args, y)
    local w = make(args)
    return Common.widget(function(self, ctx)
        args.y = y()
        w:render(ctx)
    end)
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
local SHOW_TIP = "Always: always shows.\nPopup: shows with its news, and the popup time after.\nHidden: never shows."

local function newsText(def)
    local words = {}
    for i, name in ipairs(def.news) do words[i] = NEWS_WORDS[name] or name end
    return #words > 0 and table.concat(words, ", ") or "none"
end

-- When element `def` can show, as its declaration's `show` field offers it: the choices, and their names.
local function showChoices(def)
    local choices, names = HudElement.field(def, "show").choices, {}
    for i, choice in ipairs(choices) do names[i] = choice.name end
    return choices, names
end

local function showIndex(id, choices)
    local show = HudProfile.show(id, hudMode())
    for i, choice in ipairs(choices) do
        if choice.value == show then return i end
    end
    return 1
end

---Element `id`'s row, the `i`th: its name, its news (dim) and when it shows.
local function elementRow(i, id)
    local def = HudElement.declaration(id)
    local choices, names = showChoices(def)
    local y = ROWS.top + (i - 1) * ROWS.pitch
    return {
        UIComponent.MenuLabel {
            x = COLUMNS.element, y = y, w = COLUMNS.news - COLUMNS.element - 20, h = ROWS.h, size = 23, text = def.name
        },
        UIComponent.MenuLabel {
            x = COLUMNS.news, y = y, w = COLUMNS.shows - COLUMNS.news - 20, h = ROWS.h, size = 19, font = "regular",
            color = C.dim, text = newsText(def)
        },
        UIComponent.MenuSegmented {
            x = COLUMNS.shows, y = y, w = COLUMNS.showsW, h = ROWS.h, size = 19,
            choices = names,
            toolTip = def.about .. "\n\n" .. SHOW_TIP,
            getIndex = function() return showIndex(id, choices) end,
            setIndex = function(index) HudProfile.setShow(id, choices[index].value, hudMode()) end,
        },
    }
end

---Import and Export, beside Reset at the bottom of every page.
local function shareButtons()
    return {
        UIComponent.MenuButton {
            x = 360, y = 950, w = 190, h = 42, size = 23, title = "Import",
            toolTip = "Takes a HUD someone shared, or one you exported: all of it, or some of its modes and rules.",
            callback = HudImportDialog.open,
        },
        UIComponent.MenuButton {
            x = 566, y = 950, w = 190, h = 42, size = 23, title = "Export",
            toolTip = "Shares this HUD, or some of its modes, as a file or as text:\n"
                .. "where each element sits, its size, and when it shows.",
            callback = HudExportDialog.open,
        },
    }
end

---What every page shows at the top: the preset, the popup time and the page switch.
local function topRows()
    return {
        hudRow(50, "HUD preset", presetAbout,
            UIComponent.MenuDropdown {
                x = COLUMNS.shows, y = 50, w = COLUMNS.showsW,
                toolTip = "Which HUD elements show, where and when, and the rules that switch its modes.\n"
                    .. "Kept in hud.toml next to user.ini. Picking a preset starts over from it.",
                selections = presetNames,
                getIndex = presetIndex,
                setIndex = function(i)
                    local id = HudProfile.PRESET_IDS[i]
                    if id == GameState.ui.hudPreset then HudProfile.reset() else GameState.ui.hudPreset = id end
                end,
            }),
        hudRow(136, "Popup time", "How long a popup stays after its news.", UIComponent.MenuSlider {
            x = COLUMNS.shows, y = 106, label = "",
            toolTip = "How long a HUD element that pops up stays after its news.",
            min = 1, max = 15, increment = 1,
            format = function(v) return string.format("%d s", math.floor(v + 0.5)) end,
            get = function() return GameState.ui.hudPopupTime end,
            set = function(v) GameState.ui.hudPopupTime = v end
        }),
        UIComponent.MenuSegmented {
            x = COLUMNS.element, y = 238, w = 840, h = 44, size = 21,
            choices = SettingsHud.PAGES,
            toolTip = "Modes and elements: what each HUD mode shows.\n"
                .. "Switching: the rules that pick the mode by themselves.\n"
                .. "Elements: every element the HUD can draw, and the mods' elements.",
            getIndex = function() return page end,
            setIndex = function(index) page = index end,
        },
    }
end

---Edit HUD, at the bottom right: opens the HUD layout editor on the mode shown.
local function editHudButton()
    return UIComponent.MenuButton {
        x = COLUMNS.right - 240, y = 950, w = 240, h = 42, size = 23, style = "blue", title = "Edit HUD",
        toolTip = "Opens the HUD editor on this mode: move its elements and size them on the screen,\n"
            .. "add mods' elements and set their options.",
        callback = function() HudLayoutEditor.open(hudMode()) end,
    }
end

-- PAGE 1: MODES AND ELEMENTS

local MODE_ROW = { y = 330, dropdownW = 440, edit = 555, editW = 104, add = 671, addW = 190, switcher = 893 }

local function modesPage(resetButton)
    local rows = topRows()
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.element, y = 286, h = 30, size = 20, font = "regular", color = C.dim,
        text = "Pick a mode to set what it shows. Add your own: rules on the Switching page can pick it."
    }
    rows[#rows + 1] = UIComponent.MenuButton {
        x = MODE_ROW.edit, y = MODE_ROW.y, w = MODE_ROW.editW, h = 40, size = 21, title = "Edit",
        toolTip = "Rename this mode, change its icon, or delete it.",
        callback = function() HudModeDialog.editMode(hudMode()) end,
    }
    rows[#rows + 1] = UIComponent.MenuButton {
        x = MODE_ROW.add, y = MODE_ROW.y, w = MODE_ROW.addW, h = 40, size = 21, title = "+ New mode",
        enabled = HudProfile.canAddMode,
        toolTip = function()
            return HudProfile.canAddMode() and "Adds a mode of your own, starting as a copy of this one."
                or "A HUD has at most " .. HudProfile.MAX_MODES .. " modes: delete one first."
        end,
        callback = function() HudModeDialog.newMode(hudMode(), SettingsHud.showMode) end,
    }
    rows[#rows + 1] = UIComponent.MenuCheckbox {
        x = MODE_ROW.switcher, y = MODE_ROW.y,
        toolTip = function()
            return HudProfile.canBeOnSwitcher(hudMode()) and "On the quick switcher: hold X in flight for a "
                .. "wheel of its modes, or tap X for the mode before."
                or "The quick switcher holds " .. HudProfile.MAX_SWITCHER .. " modes: take one off it first."
        end,
        enabled = function() return HudProfile.canBeOnSwitcher(hudMode()) end,
        get = function()
            local mode = HudProfile.mode(hudMode())
            return mode ~= nil and mode.switcher
        end,
        set = function(on) HudProfile.setOnSwitcher(hudMode(), on) end,
    }
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = MODE_ROW.switcher + 52, y = MODE_ROW.y, h = 40, size = 23, text = "On the quick switcher"
    }
    rows[#rows + 1] = header(COLUMNS.element, 392, "ELEMENT")
    rows[#rows + 1] = header(COLUMNS.news, 392, "NEWS")
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.shows, y = 392, w = COLUMNS.showsW, size = 30, align = "center", color = C.text,
        text = function()
            local mode = HudProfile.mode(hudMode())
            return "IN " .. string.upper(mode and mode.name or "")
        end,
    }
    rows[#rows + 1] = ruleLine(440)
    for i, id in ipairs(HudProfile.ELEMENTS) do rows[#rows + 1] = elementRow(i, id) end
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.element, y = ROWS.top + #HudProfile.ELEMENTS * ROWS.pitch + 2, size = 19, font = "regular",
        color = C.dim, text = "The sensor's elements show only in the Sensor Testbed."
    }
    rows[#rows + 1] = resetButton
    rows[#rows + 1] = shareButtons()
    rows[#rows + 1] = editHudButton()
    rows[#rows + 1] = UIComponent.MenuModeDropdown { -- last: its list opens over the table
        x = COLUMNS.element, y = MODE_ROW.y, w = MODE_ROW.dropdownW,
        modes = HudProfile.modeIds,
        mode = HudProfile.mode,
        inUse = HudProfile.modeInUse,
        picked = hudMode,
        pick = SettingsHud.showMode,
        toolTip = "Pick a mode to set what it shows below. IN USE marks the mode the HUD is in.\n"
            .. "A bright ring in the list: the mode is on the quick switcher.",
    }
    return rows
end

-- PAGE 2: SWITCHING

local LIST_TOP, LIST_BOTTOM = 454, 790 -- the rules' and conditions' lists, with their buttons
local RULES_W, CONDITIONS_X, CONDITIONS_W = 583, 734, 520
local ADD_H = 40

---The pitch of the rules' rows: the rules and "Otherwise", with the add
---button under them, fill the space they have (52 at most).
local function rulePitch()
    local n = #HudProfile.rules()
    return math.max(36, math.min(52, (LIST_BOTTOM - LIST_TOP - ADD_H - 12) / (n + 1)))
end

local function conditionPitch()
    local n = math.max(1, #HudProfile.conditions())
    return math.max(36, math.min(68, (LIST_BOTTOM - LIST_TOP - ADD_H - 12) / n))
end

local function otherwiseY()
    return LIST_TOP + #HudProfile.rules() * rulePitch()
end

---The rules with rule `i` moved `by` places.
local function moveRule(i, by)
    local rules = {}
    for k, r in ipairs(HudProfile.rules()) do rules[k] = r end
    local j = i + by
    if j < 1 or j > #rules then return end
    rules[i], rules[j] = rules[j], rules[i]
    HudProfile.setRules(rules)
end

local function removeRule(i)
    local rules = {}
    for k, r in ipairs(HudProfile.rules()) do
        if k ~= i then rules[#rules + 1] = r end
    end
    HudProfile.setRules(rules)
end

local function modeNames()
    local list = {}
    for i, id in ipairs(HudProfile.modeIds()) do list[i] = HudProfile.mode(id).name end
    return list
end

local function indexOf(id)
    for i, other in ipairs(HudProfile.modeIds()) do
        if other == id then return i end
    end
    return 1
end

local HOLDS = { "situation", "auto" } -- as `HudProfile.pickHolds`

local function switchingPage(resetButton)
    local rows = topRows()
    local function off() return not HudProfile.auto() end
    rows[#rows + 1] = UIComponent.MenuLabel { x = COLUMNS.element, y = 308, h = 40, text = "Switch modes by itself" }
    rows[#rows + 1] = UIComponent.MenuCheckbox {
        x = COLUMNS.shows, y = 308,
        toolTip = "On: the rules below pick the HUD mode as the situation changes.\n"
            .. "Off: the mode stays as you pick it on the quick switcher.",
        get = HudProfile.auto,
        set = HudProfile.setAuto,
    }
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.shows + 50, y = 308, h = 40, size = 23, text = function() return off() and "Off" or "On" end
    }
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.element, y = 348, h = 30, size = 20, font = "regular", color = C.dim,
        text = "The first rule that holds picks the mode. You can always pick one on the quick switcher."
    }
    rows[#rows + 1] = header(COLUMNS.element, 392, "RULES")
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.element + 116, y = 392, h = 45, size = 19, font = "regular", color = C.dim,
        text = "top to bottom: the first that holds wins"
    }
    rows[#rows + 1] = header(CONDITIONS_X, 392, "CONDITIONS")
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = CONDITIONS_X + 196, y = 392, h = 45, size = 19, font = "regular", color = C.dim,
        text = "checks the rules share"
    }
    rows[#rows + 1] = ruleLine(440)
    rows[#rows + 1] = UIComponent.MenuRuleList {
        x = COLUMNS.element, y = LIST_TOP, w = RULES_W,
        h = function() return math.min(44, rulePitch() - 6) end,
        pitch = rulePitch,
        rules = HudProfile.rules,
        conditions = HudProfile.conditions,
        mode = HudProfile.mode,
        dim = off,
        edit = HudRuleDialog.editRule,
        move = moveRule,
        remove = removeRule,
        editTip = "Edit this rule.",
        upTip = "Move it up: rules higher up win.",
        downTip = "Move it down.",
        removeTip = "Take this rule out.",
    }
    rows[#rows + 1] = movable(UIComponent.MenuLabel, {
        x = COLUMNS.element + 34, y = 0, h = 40, size = 23,
        text = function() return off() and "Start in" or "Otherwise" end,
        color = C.label,
    }, function() return otherwiseY() + (math.min(44, rulePitch() - 6) - 40) / 2 end)
    rows[#rows + 1] = movable(UIComponent.MenuDropdown, {
        x = 383, y = 0, w = 250, maxRows = 8,
        toolTip = function()
            return off() and "The mode the HUD is in, and starts the game in."
                or "The mode the rules pick when none of them holds."
        end,
        selections = modeNames,
        getIndex = function() return indexOf(off() and HudProfile.modeInUse() or HudProfile.otherwise()) end,
        setIndex = function(i)
            local id = HudProfile.modeIds()[i]
            if off() then HudProfile.setMode(id, true) else HudProfile.setOtherwise(id) end
        end,
    }, function() return otherwiseY() + (math.min(44, rulePitch() - 6) - 40) / 2 end)
    rows[#rows + 1] = movable(UIComponent.MenuButton, {
        x = COLUMNS.element, y = 0, w = 187, h = ADD_H, size = 21, title = "+ Add rule",
        enabled = function() return #HudProfile.rules() < HudProfile.MAX_RULES end,
        toolTip = function()
            if #HudProfile.rules() < HudProfile.MAX_RULES then return "Adds a rule at the bottom of the list." end
            return "There's room for " .. HudProfile.MAX_RULES .. " rules: take one out first."
        end,
        callback = function() HudRuleDialog.editRule(nil) end,
    }, function() return otherwiseY() + rulePitch() + 4 end)
    rows[#rows + 1] = UIComponent.MenuConditionList {
        x = CONDITIONS_X, y = LIST_TOP, w = CONDITIONS_W,
        h = function() return math.min(60, conditionPitch() - 8) end,
        pitch = conditionPitch,
        conditions = HudProfile.conditions,
        edit = HudRuleDialog.editCondition,
        editTip = "Edit this condition.",
    }
    rows[#rows + 1] = movable(UIComponent.MenuButton, {
        x = CONDITIONS_X, y = 0, w = 228, h = ADD_H, size = 21, title = "+ Add condition",
        enabled = function() return #HudProfile.conditions() < HudProfile.MAX_CONDITIONS end,
        toolTip = function()
            if #HudProfile.conditions() < HudProfile.MAX_CONDITIONS then
                return "Adds a condition the rules can use by its name."
            end
            return "There's room for " .. HudProfile.MAX_CONDITIONS .. " conditions: take one out first."
        end,
        callback = function() HudRuleDialog.editCondition(nil) end,
    }, function() return LIST_TOP + #HudProfile.conditions() * conditionPitch() + 4 end)
    rows[#rows + 1] = header(COLUMNS.element, 800, "QUICK SWITCHER")
    rows[#rows + 1] = ruleLine(846)
    rows[#rows + 1] = UIComponent.MenuLabel { x = COLUMNS.element, y = 858, h = 40, text = "Your pick holds" }
    rows[#rows + 1] = UIComponent.MenuDropdown {
        x = COLUMNS.shows, y = 858, w = COLUMNS.showsW,
        toolTip = "While the rules are on, how long a mode you pick on the quick switcher stays:\n"
            .. "until the rules would pick another mode, or until you pick Auto.",
        selections = { "Until the situation changes", "Until you pick Auto" },
        getIndex = function() return HudProfile.pickHolds() == "auto" and 2 or 1 end,
        setIndex = function(i) HudProfile.setPickHolds(HOLDS[i]) end,
    }
    rows[#rows + 1] = UIComponent.MenuLabel {
        x = COLUMNS.element, y = 900, h = 30, size = 19, font = "regular", color = C.dim,
        text = "Hold X in flight: Auto is the wheel's first slot and gives the mode back to the rules."
    }
    rows[#rows + 1] = resetButton
    rows[#rows + 1] = shareButtons()
    return rows
end

-- PAGE 3: ELEMENTS

local function elementsPage(resetButton)
    local rows = topRows()
    rows[#rows + 1] = SettingsHudElements.rows(header, ruleLine)
    rows[#rows + 1] = resetButton
    rows[#rows + 1] = shareButtons()
    rows[#rows + 1] = editHudButton()
    return rows
end

---The tab's widgets, as Settings shows a tab: one widget that shows the page
---picked. `resetButton` puts the tab back to its defaults.
---@param resetButton table a widget
---@return table[]
function SettingsHud.tab(resetButton)
    local pages = {
        flatten(modesPage(resetButton)), flatten(switchingPage(resetButton)), flatten(elementsPage(resetButton)),
    }
    return {
        Common.widget(function(self, ctx)
            Common.renderChildren(pages[page] or pages[1], ctx)
        end)
    }
end

return SettingsHud
