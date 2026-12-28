-- Settings > HUD, as rows like the other categories (`MenuRows`). Over all
-- of its pages stand the HUD preset (which elements show, where and when:
-- hud.toml), the popup time and the page switch. Modes and elements: the mode
-- shown (pick one to see it), rows to edit it or add a mode (HudModeDialog),
-- whether it's on the quick switcher, and its elements, each with its news
-- (what pops it up) and when it shows in the mode. Switching: the rules that
-- switch the modes by themselves (SettingsHudSwitching). Elements: every
-- element the HUD can draw, the mods' with their switches
-- (SettingsHudElements). The page's foot shares the HUD as a file or text
-- (HudImportDialog, HudExportDialog) and opens the HUD layout editor on the
-- mode shown (HudLayoutEditor: where the elements sit and how big they are).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudModeDialog = require("UI.HmGui.Views.MainMenu.HudModeDialog")
local HudLayoutEditor = require("UI.HmGui.Views.MainMenu.HudLayoutEditor")
local HudExportDialog = require("UI.HmGui.Views.MainMenu.HudExportDialog")
local HudImportDialog = require("UI.HmGui.Views.MainMenu.HudImportDialog")
local SettingsHudElements = require("UI.HmGui.Views.MainMenu.SettingsHudElements")
local SettingsHudSwitching = require("UI.HmGui.Views.MainMenu.SettingsHudSwitching")
local SettingsRows = require("UI.HmGui.Views.MainMenu.SettingsRows")
local UserSettings = require("Shared.UserSettings")

local C, F = Style.Color, Style.Font
local floor = math.floor

local SettingsHud = {}

--- The tab's pages, as its page switch names them.
SettingsHud.PAGES = { "Modes and elements", "Switching", "Elements" }

local page = 1
local modeShown = nil -- the mode the elements' rows show; nil: the mode in use

--- The tab's rows: the first three stay above the ones that scroll.
---@type MenuRows
SettingsHud.list = MenuRows("settings-hud")
SettingsHud.list.pins = true

--- Back to the first page, showing the mode in use (as when Settings opens).
function SettingsHud.reset()
    page, modeShown = 1, nil
    SettingsHud.list:close()
    SettingsHudElements.reset()
end

--- Shows page `index` of `SettingsHud.PAGES`.
---@param index integer
function SettingsHud.setPage(index)
    if index == page then return end
    page = index
    Style.resetList(SettingsHud.list.id)
end

--- The mode the rows show: the one picked, while the profile has it, or the mode in use.
local function hudMode()
    if modeShown and HudProfile.mode(modeShown) then return modeShown end
    return HudProfile.modeInUse()
end

--- Shows mode `id` in the elements' rows, as picking it in the list does.
---@param id string
function SettingsHud.showMode(id)
    modeShown = id
end

--- The mode the elements' rows show.
---@return string
function SettingsHud.shownMode()
    return hudMode()
end

------------------------------------------------------------------------------
-- Over every page: the preset, the popup time and the page switch

-- What each preset shows
local PRESET_ABOUT = {
    off = "No HUD elements. V still hides and shows the rest of the HUD in a game.",
    limited = "Little on screen; panels pop up with news.",
    full = "Every HUD element, always.",
}

local presetNames = {}
for i, id in ipairs(HudProfile.PRESET_IDS) do presetNames[i] = HudProfile.presetName(id) end

---The index of HUD preset `preset` in `HudProfile.PRESET_IDS`.
local function presetIndex(preset)
    for i, id in ipairs(HudProfile.PRESET_IDS) do
        if id == preset then return i end
    end
    return 1
end

---@type MenuRow
local presetRow = {
    kind = "choice", label = "HUD preset", pinned = true, options = presetNames,
    fromList = true, -- picking one starts over from it
    default = presetIndex(UserSettings.defaultOf("ui", "hudPreset")),
    changed = SettingsRows.changed("ui", "hudPreset"),
    get = function() return presetIndex(GameState.ui.hudPreset) end,
    set = function(i)
        local id = HudProfile.PRESET_IDS[i]
        if id == GameState.ui.hudPreset then HudProfile.reset() else GameState.ui.hudPreset = id end
    end,
    note = function() return HudProfile.current().changed and "with your changes" or nil end,
    help = function()
        local profile = HudProfile.current()
        local text = (PRESET_ABOUT[profile.preset] or "") .. "\n\nWhich HUD elements show, where and when, and the "
            .. "rules that switch its modes. Kept in hud.toml next to user.ini. Picking a preset starts over from it."
        if profile.changed then
            text = text .. "\n\nYours has changes: pick " .. HudProfile.presetName(profile.preset)
                .. " in the list again to drop them."
        end
        return text
    end,
}

local popupRow = SettingsRows.setting("ui", "hudPopupTime", {
    kind = "slider", label = "Popup time", pinned = true, min = 1, max = 15, step = 1,
    help = "How long a HUD element that pops up stays after its news.",
    format = function(v) return string.format("%d s", floor(v + 0.5)) end,
})

---@type MenuRow
local pageRow = {
    kind = "choice", label = "Page", pinned = true, segmented = true, options = SettingsHud.PAGES,
    help = "Modes and elements: what each HUD mode shows.\nSwitching: the rules that pick the mode by "
        .. "themselves.\nElements: every element the HUD can draw, and the mods' elements.",
    get = function() return page end,
    set = SettingsHud.setPage,
}

------------------------------------------------------------------------------
-- Modes and elements

-- The widths of an element's news and of its choices of when it shows. Three joined buttons draw
-- 9 px wider than their widths add up to, which the caption over them takes in.
local NEWS_W, SHOWS_W, SHOWS_EDGE = 320, 300, 9

-- The HUD feeds' events, as an element's news says them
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

local function showIndex(id, choices)
    local show = HudProfile.show(id, hudMode())
    for i, choice in ipairs(choices) do
        if choice.value == show then return i end
    end
    return 1
end

local elementRows = {}

---Element `id`'s row: its name, its news and when it shows.
---@param id string
---@return MenuRow
local function elementRow(id)
    if elementRows[id] then return elementRows[id] end
    local def = HudElement.declaration(id)
    local choices, names = HudElement.field(def, "show").choices, {}
    for i, choice in ipairs(choices) do names[i] = choice.name end
    local news = newsText(def)
    elementRows[id] = {
        kind = "choice", label = def.name, segmented = true, options = names,
        buttonWidth = floor(SHOWS_W / #choices),
        cells = { { text = news, width = NEWS_W } },
        help = def.about .. "\n\n" .. SHOW_TIP .. "\n\nIts news: " .. news .. ".",
        get = function() return showIndex(id, choices) end,
        set = function(index) HudProfile.setShow(id, choices[index].value, hudMode()) end,
    }
    return elementRows[id]
end

local function modeNames()
    local list = {}
    for i, id in ipairs(HudProfile.modeIds()) do list[i] = HudProfile.mode(id).name end
    return list
end

local function modeIndex(id)
    for i, other in ipairs(HudProfile.modeIds()) do
        if other == id then return i end
    end
    return 1
end

---A mode in the field or the list of the mode's row: its icon, its name, "IN USE" while the HUD is in it,
---and in the list a ring: solid for a mode on the quick switcher, dashed for one off it.
local function drawMode(index, ink, width, height, inList)
    local id = HudProfile.modeIds()[index]
    local mode = HudProfile.mode(id)
    if not mode then return end
    local inUse, ring = id == HudProfile.modeInUse(), inList and 34 or 0
    local nameW = width - 38 - ring - (inUse and 52 or 0) - 4
    HudModeIcons.draw(mode.icon, 20, height / 2, 20, ink)
    Gui:beginStackContainer()
    Gui:setPosition(38, 0)
    Gui:setFixedSize(nameW, height)
    Style.text(mode.name, 14, ink, F.Medium)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(nameW)
    Gui:endContainer()
    if inUse then
        Gui:beginStackContainer()
        Gui:setPosition(width - ring - 52, 0)
        Gui:setFixedSize(48, height)
        Style.text("IN USE", 11, C.Cyan, F.Semibold)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    if inList then
        if mode.switcher then
            Gui:annulus(C.Holo, 3, false)
        else
            Gui:annulus(C.Ink3, 1.5, false)
            Gui:setStrokeDash(2.5, 4, 0)
        end
        Gui:setFixedSize(16, 16)
        Gui:setPosition(width - 26, (height - 16) / 2)
    end
end

---@type MenuRow[]
local modeRows = {
    { kind = "section", label = "Mode" },
    { kind = "note", label = "Pick a mode to set what it shows. Add your own: rules on the Switching page can "
        .. "pick it." },
    {
        kind = "choice", label = "Mode", options = modeNames, listWidth = 360, drawOption = drawMode,
        help = "Pick a mode to set what it shows below. IN USE marks the mode the HUD is in. A bright ring in "
            .. "the list: the mode is on the quick switcher.",
        get = function() return modeIndex(hudMode()) end,
        set = function(index) SettingsHud.showMode(HudProfile.modeIds()[index]) end,
    },
    {
        kind = "button", label = "Edit this mode", title = "Edit",
        help = "Rename this mode, change its icon, or delete it.",
        run = function() HudModeDialog.editMode(hudMode()) end,
    },
    {
        kind = "button", label = "Add a mode", title = "+ New mode",
        enabled = function() return HudProfile.canAddMode() end,
        help = function()
            return HudProfile.canAddMode() and "Adds a mode of your own, starting as a copy of this one."
                or "A HUD has at most " .. HudProfile.MAX_MODES .. " modes: delete one first."
        end,
        run = function() HudModeDialog.newMode(hudMode(), SettingsHud.showMode) end,
    },
    {
        kind = "toggle", label = "On the quick switcher",
        enabled = function() return HudProfile.canBeOnSwitcher(hudMode()) end,
        help = function()
            return HudProfile.canBeOnSwitcher(hudMode()) and "On the quick switcher: hold X in flight for a "
                .. "wheel of its modes, or tap X for the mode before."
                or "The quick switcher holds " .. HudProfile.MAX_SWITCHER .. " modes: take one off it first."
        end,
        get = function()
            local mode = HudProfile.mode(hudMode())
            return mode ~= nil and mode.switcher
        end,
        set = function(on) HudProfile.setOnSwitcher(hudMode(), on) end,
    },
    {
        kind = "section", label = "Elements",
        columns = function()
            local mode = HudProfile.mode(hudMode())
            return { { "NEWS", NEWS_W }, { "IN " .. string.upper(mode and mode.name or ""), SHOWS_W + SHOWS_EDGE } }
        end,
    },
}

------------------------------------------------------------------------------
-- The rows and the foot

local rows = {}

---@param list MenuRow[]
local function add(list)
    for _, row in ipairs(list) do rows[#rows + 1] = row end
end

---The rows of the page shown, for `SettingsHud.list` to draw in a column `width` wide: once a frame.
---@param width number
---@return MenuRow[]
function SettingsHud.rows(width)
    for i = #rows, 1, -1 do rows[i] = nil end
    add({ presetRow, popupRow, pageRow })
    SettingsHud.list.rowHeight = page == 3 and SettingsHudElements.ROW_HEIGHT or nil
    if page == 3 then
        add(SettingsHudElements.rows())
    elseif page == 2 then
        add(SettingsHudSwitching.rows(SettingsHud.list, width))
    else
        add(modeRows)
        for _, id in ipairs(HudProfile.ELEMENTS) do rows[#rows + 1] = elementRow(id) end
    end
    return rows
end

--- The HUD's settings the Settings screen's search finds.
SettingsHud.searchRows = { presetRow, popupRow, SettingsHudSwitching.autoRow, SettingsHudSwitching.holdsRow }

---A button of the page's foot, whose text the page's help shows while the mouse is on it.
local function footButton(title, about, look, run)
    local clicked, hovered = PageKit.action(title, look)
    if hovered then SettingsHud.list.foot = { label = title, help = about } end
    if clicked then run() end
end

--- The HUD's buttons at the page's foot: Import, Export and, where elements show, Edit HUD.
function SettingsHud.footer()
    SettingsHud.list.foot = nil
    footButton("Import", "Takes a HUD someone shared, or one you exported: all of it, or some of its modes and "
        .. "rules.", nil, HudImportDialog.open)
    footButton("Export", "Shares this HUD, or some of its modes, as a file or as text: where each element sits, "
        .. "its size, and when it shows.", nil, HudExportDialog.open)
    if page ~= 2 then
        footButton("Edit HUD", "Opens the HUD editor on this mode: move its elements and size them on the screen, "
            .. "add mods' elements and set their options.", Style.Button.Selected,
            function() HudLayoutEditor.open(hudMode()) end)
    end
end

return SettingsHud
