---@type UIView
local SettingsView = UICore.View {
    name = "Settings",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local InitFiles = require("Legacy.Systems.Files.InitFiles")
local UserSettings = require("Shared.UserSettings")
local ControlsHelp = require("Input.ControlsHelp")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudModeDialog = require("UI.HmGui.Views.MainMenu.HudModeDialog")
local HudRuleDialog = require("UI.HmGui.Views.MainMenu.HudRuleDialog")
local HudLayoutEditor = require("UI.HmGui.Views.MainMenu.HudLayoutEditor")
local HudExportDialog = require("UI.HmGui.Views.MainMenu.HudExportDialog")
local HudImportDialog = require("UI.HmGui.Views.MainMenu.HudImportDialog")
local SettingsHud = require("UI.HmGui.Views.MainMenu.SettingsHud")
local SettingsHudElements = require("UI.HmGui.Views.MainMenu.SettingsHudElements")
local SettingsRows = require("UI.HmGui.Views.MainMenu.SettingsRows")

-- The Settings screen: a category at a time, its settings as rows (`SettingsRows`) with what the picked
-- one is for beside them. The HUD's category is its own (`SettingsHud`: its modes, its elements and the
-- rules that switch its modes), and Controls lists the bindings. The search shows the rows of every
-- category that match.

local C, F = Style.Color, Style.Font

---@class SettingsCategory
---@field name string
---@field rows MenuRow[]|nil
---@field list MenuRows|nil
---@field reset string|nil the `UserSettings.reset` group

---@param name string
---@param rows MenuRow[]
---@param reset string
---@return SettingsCategory
local function rowsCategory(name, rows, reset)
    return { name = name, rows = rows, list = MenuRows("settings-" .. reset), reset = reset }
end

---@type SettingsCategory[]
local categories = {
    rowsCategory("Interface", SettingsRows.interface, "interface"),
    { name = "HUD", reset = "hud" },
    rowsCategory("Graphics", SettingsRows.graphics, "graphics"),
    rowsCategory("Audio", SettingsRows.audio, "audio"),
    { name = "Controls", rows = {}, list = MenuRows("settings-controls") },
}
local HUD, CONTROLS = categories[2], categories[5]
local picked = 1

-- Settings apply as they change. `savedSettings` (and `savedHud`, the HUD's profile) is how they were when
-- the screen opened or Save was last pressed: Back offers to save the changes or to undo them.
local savedSettings, savedHud
local confirmBack = false

local function takeSaved()
    savedSettings, savedHud = UserSettings.snapshot(), HudProfile.snapshot()
    SettingsRows.setSaved(savedSettings)
end

---@return integer count of the settings that are not saved; the HUD's profile is one
local function unsaved()
    if not savedSettings then return 0 end
    return UserSettings.changeCount(savedSettings) + (HudProfile.differsFrom(savedHud) and 1 or 0)
end

------------------------------------------------------------------------------
-- The controls

-- The bindings' groups, made when the screen opens: in a game the scenario's own keys end the list.
-- Read-only: rebinding needs bindings that can be changed and saved, which they can't yet.
---@type ControlsHelpGroup[]
local keyGroups = {}
local keyGroup = 0 -- the group shown; 0: all of them
local KEY_COLUMNS = { { "Action" }, { "Keyboard and mouse", 420 }, { "Gamepad", 300 } }
local keyNames = {} -- what the group's choice offers
local searchText = "" -- the words searched for, over every category

---A group shows while it is the one picked or all are; a search looks through every group.
---@param index integer
local function groupShown(index)
    return function() return keyGroup == 0 or keyGroup == index or searchText ~= "" end
end

---@param binding ControlsHelpRow
---@param index integer its group's
---@return MenuRow
local function keyRow(binding, index)
    local keys, gamepad = binding.keys or "", binding.gamepad or ""
    return {
        kind = "custom", label = binding.action, visible = groupShown(index),
        help = string.format("Keyboard and mouse: %s. Gamepad: %s.", keys ~= "" and keys or "none",
            gamepad ~= "" and gamepad or "none"),
        draw = function()
            Style.cell(keys, KEY_COLUMNS[2][2], 14, C.Ink, F.Regular)
            Style.cell(gamepad, KEY_COLUMNS[3][2], 14, C.Ink, F.Regular)
        end,
    }
end

---Fills the Controls category's rows: which group shows, then each group's bindings under its name.
---@param groups ControlsHelpGroup[]
local function fillKeys(groups)
    keyGroups, keyGroup = groups, 0
    local rows = CONTROLS.rows
    for i = #rows, 1, -1 do rows[i] = nil end
    keyNames = { "Everything" }
    rows[1] = {
        kind = "choice", label = "Show", help = "Every group of keys, or one of them alone.",
        options = function() return keyNames end,
        get = function() return keyGroup + 1 end,
        set = function(index) keyGroup = index - 1 end,
    }
    for i, group in ipairs(groups) do
        local name = MenuStyle.sentenceCase(group.title)
        keyNames[i + 1] = name
        rows[#rows + 1] = { kind = "section", label = name, visible = groupShown(i) }
        for _, binding in ipairs(group.rows) do rows[#rows + 1] = keyRow(binding, i) end
    end
end

------------------------------------------------------------------------------
-- The search

local searchList = MenuRows("settings-search")
local found, foundFor = {}, ""

local searchField = UIComponent.MenuTextField {
    x = 0, y = 0, w = 300, h = 40, size = 15,
    get = function() return searchText end,
    set = function(text) searchText = text end,
}

---The rows of every category whose name or text has the words searched for, under their category's name.
---@return MenuRow[]
local function searched()
    if foundFor == searchText then return found end
    found, foundFor = {}, searchText
    local text = searchText:lower()
    for _, category in ipairs(categories) do
        local heading = false
        for _, row in ipairs(category.rows or {}) do
            local help = type(row.help) == "function" and row.help() or row.help or ""
            if row.kind ~= "section" and ((row.label .. " " .. help):lower():find(text, 1, true)) then
                if not heading then
                    heading = true
                    found[#found + 1] = { kind = "section", label = category.name }
                end
                found[#found + 1] = row
            end
        end
    end
    return found
end

local function searching() return searchText ~= "" end

------------------------------------------------------------------------------
-- The view

function SettingsView:onInput() end
function SettingsView:onUpdate(dt) end

local function closeHudDialogs()
    HudRuleDialog.close()
    HudModeDialog.close()
    HudExportDialog.close()
    HudImportDialog.close()
    HudLayoutEditor.close()
end

function SettingsView:onViewOpen(isPageOpen)
    takeSaved()
    fillKeys(ControlsHelp.groups(LimitTheoryRedux.scenario))
    confirmBack, searchText = false, ""
    SettingsHud.reset()
    closeHudDialogs()
    PageKit.opened()
end

--- Leaving the screen saves the settings to user.ini (and the HUD's profile to hud.toml), so they are kept
--- however the game is closed afterwards.
function SettingsView:onViewClose(isPageClose)
    confirmBack = false
    HudLayoutEditor.close()
    for _, category in ipairs(categories) do
        if category.list then category.list:close() end
    end
    InitFiles:writeUserInits()
    HudProfile.save()
end

--- Shows one of the categories (1 = Interface … `getCategoryCount()`).
---@param index integer
function SettingsView:setCategory(index)
    picked, searchText = index, ""
end

--- Shows the settings that have `text` in their name or their help, of every category; "" ends the search.
---@param text string
function SettingsView:search(text)
    searchText = text
end

---@return integer count of the settings that are not saved
function SettingsView:getUnsaved()
    return unsaved()
end

---@return integer count the number of categories
function SettingsView:getCategoryCount()
    return #categories
end

---@param index integer
---@return string name
function SettingsView:getCategoryName(index)
    return categories[index].name
end

---@return ControlsHelpGroup[] groups the bindings' groups, in the order Controls lists them
function SettingsView:getKeyGroups()
    return keyGroups
end

--- Shows page `index` of the HUD's category (see `SettingsHud.PAGES`).
---@param index integer
function SettingsView:setHudPage(index)
    SettingsHud.setPage(index)
end

-- Where Back leads: the main menu, unless the screen was opened from somewhere else
-- (`SettingsView:openFrom`, the pause menu).
local leaveTo

local function leave()
    if leaveTo then leaveTo() else UIRouter:getCurrentPage():setView("Main") end
end

local function save()
    HudLayoutEditor.close()
    InitFiles:writeUserInits()
    HudProfile.save()
    takeSaved()
end

--- Back from the screen (the Back button, and Escape): leaves it, or first asks about unsaved changes. With
--- the question open, closes it. While the HUD layout editor is open it does nothing: the editor takes that
--- Escape as it draws, later in the frame.
function SettingsView:back()
    if HudLayoutEditor.isOpen() then return end
    if confirmBack then
        confirmBack = false
    elseif unsaved() > 0 then
        confirmBack = true
    else
        leave()
    end
end

---Whether a question, a dialog or the HUD's editor is in front of the page.
---@return boolean
local function covered()
    return confirmBack or HudLayoutEditor.isOpen() or HudRuleDialog.isOpen() or HudModeDialog.isOpen()
        or HudExportDialog.isOpen() or HudImportDialog.isOpen() or SettingsHudElements.isAsking()
end

--- What Escape does: closes the question or the dialog in front of the page, or goes back. An open list, a
--- text field and the HUD layout editor take their own Escape as they draw, later in the frame.
function SettingsView:escape()
    local setup = require("UI.HmGui.Views.MainMenu.ScreenSetup")
    if setup:isOpen() then
        setup:skip()
        return
    end
    if HudLayoutEditor.isOpen() or PageKit.hasList() or Gui:hasActiveInput() then return end
    if not confirmBack and covered() then
        closeHudDialogs()
        SettingsHudElements.answer(false)
    else
        self:back()
    end
end

--- Opens the screen on `page` with Back leading to `toWhere()` rather than the main menu: the pause menu
--- opens it this way (LimitTheoryRedux).
---@param page UIPage the page the screen shows on (it holds this view too)
---@param toWhere fun() called when the player leaves the screen
function SettingsView:openFrom(page, toWhere)
    leaveTo = toWhere
    page:setView(self.name)
end

--- Back on the main menu, Back leads to its Main screen again.
function SettingsView:clearOpenedFrom()
    leaveTo = nil
end

---The categories' names, the one shown underlined, and the search.
---@param keys PageKeys
local function header(keys)
    if keys.nextTab then SettingsView:setCategory(picked % #categories + 1) end
    if keys.previousTab then SettingsView:setCategory((picked - 2) % #categories + 1) end
    PageKit.keyCap("Q")
    for i, category in ipairs(categories) do
        Gui:beginStackContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(8, 0)
        local on, hover = picked == i and not searching(), Style.hover()
        Style.text(category.name, 16, on and C.Cyan or hover and C.Ink or C.Ink2, F.Medium)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        if on then
            Style.rect(nil, 2, C.Cyan)
            Gui:setVerticalAlignment(AlignVertical.Bottom)
        end
        Gui:endContainer()
        if hover and Style.pressed() then
            MenuStyle.playClick()
            SettingsView:setCategory(i)
        end
    end
    PageKit.keyCap("E")
    Gui:beginStackContainer()
    Gui:setFixedSize(300, 40)
    searchField:render({ s = 1, ox = 0, oy = 0 })
    if not searching() then
        Style.text("Search the settings", 14, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(14, 0, 0, 0)
    end
    Gui:endContainer()
end

local hudTab = SettingsHud.tab()

---The HUD's category, scaled to the panel.
---@param width number
---@param height number
local function hudBody(width, height)
    local area = SettingsHud.AREA
    local scale = math.min(width / area.w, height / area.h)
    Gui:beginStackContainer()
    Gui:setScale(scale)
    Gui:setPosition(0, 0)
    Gui:setFixedSize(width / scale, height / scale)
    hudTab:render({
        s = PageKit.context().s * scale, ox = (width / scale - area.w) / 2 - area.x, oy = -area.y,
    })
    Gui:endContainer()
end

---The rows shown now, and what draws them; nil for a category without rows.
---@return MenuRows|nil list, MenuRow[]|nil rows
local function shownRows()
    if searching() then return searchList, searched() end
    local category = categories[picked]
    return category.list, category.rows
end

---@param width number
---@param height number
---@param keys PageKeys
local function body(width, height, keys)
    local list, rows = shownRows()
    if list and #rows == 0 then
        PageKit.about(width, "Nothing found", "No setting has “" .. searchText .. "” in its name or its text.")
    elseif list then
        if rows == CONTROLS.rows then Style.columnHeads(KEY_COLUMNS, 20) end
        list:draw(rows, keys)
    else
        hudBody(width, height)
    end
end

---@param width number
local function side(width)
    local list = shownRows()
    if list then list:help(width) end
end

---@return number
local function sideWidth()
    return shownRows() and 560 or 0
end

---@param keys PageKeys
local function footer(keys)
    local category = categories[picked]
    if not searching() then
        if category.reset then
            if PageKit.action("Reset " .. (category == HUD and "HUD" or category.name:lower())) then
                UserSettings.reset(category.reset)
                if category == HUD then HudProfile.reset() end
            end
        else
            Style.text("Changing the bindings isn't possible yet.", 14, C.Ink3, F.Regular)
        end
    end
    Style.fill()
    local count = unsaved()
    if count > 0 then
        Style.rect(6, 6, C.Warn)
        Style.text(count .. " not saved", 14, C.Ink2, F.Regular)
    else
        Style.text("Changes apply as you make them", 14, C.Ink3, F.Regular)
    end
    local look = count > 0 and Style.Button.Primary or Style.Button.Off
    if PageKit.action("Save", look, "Enter") or count > 0 and keys.enter then save() end
end

SettingsView:addContent(PageKit.page {
    title = "SETTINGS",
    subtitle = function() return leaveTo and "the game stays paused" or nil end,
    back = function() SettingsView:back() end,
    -- In a game Escape is the game's own (`LimitTheoryRedux:onInput`), which asks this screen.
    escape = function() return leaveTo == nil end,
    blocked = covered,
    cancel = function() SettingsView:escape() end,
    confirm = function()
        if not confirmBack then return end
        save()
        leave()
    end,
    header = header, body = body, side = side, sideWidth = sideWidth, footer = footer,
    hints = { { "Esc", "back" }, { { "↑", "↓" }, "pick" }, { { "←", "→" }, "change" }, { "Enter", "save" } },
})

------------------------------------------------------------------------------
-- The question before leaving with unsaved changes

local ASK = { x = 700, y = 400, w = 600, h = 300 }

SettingsView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuOverlay {
            visible = function() return confirmBack end,
            contents = {
                UIComponent.MenuPanel {
                    x = ASK.x, y = ASK.y, w = ASK.w, h = ASK.h, band = 90,
                    contents = {
                        UIComponent.MenuClose { x = ASK.w - 48, y = 6, callback = function() confirmBack = false end },
                        UIComponent.MenuLabel { x = 0, y = 22, w = ASK.w, h = 48, size = 34, align = "center",
                            text = "UNSAVED CHANGES", color = MenuStyle.color.text },
                        UIComponent.MenuLabel { x = 0, y = 118, w = ASK.w, h = 34, size = 25, align = "center",
                            text = "Some settings changed since you last saved." },
                        UIComponent.MenuLabel {
                            x = 0, y = 152, w = ASK.w, h = 30, size = 20,
                            font = "regular", align = "center", color = MenuStyle.color.dim,
                            text = "Save them, or undo them and go back."
                        },
                        UIComponent.MenuButton {
                            x = 70, y = 214, w = 210, h = 46, size = 24, title = "Save", style = "go",
                            callback = function()
                                save()
                                leave()
                            end
                        },
                        UIComponent.MenuButton {
                            x = 320, y = 214, w = 210, h = 46, size = 24, title = "Undo changes",
                            toolTip = "Puts every setting back to how it was\nwhen you opened Settings or last saved.",
                            callback = function()
                                UserSettings.restore(savedSettings)
                                HudProfile.restore(savedHud)
                                leave()
                            end
                        },
                    }
                },
            }
        },
        HudRuleDialog.widget,
        HudModeDialog.widget,
        HudExportDialog.widget,
        HudImportDialog.widget,
        SettingsHudElements.widget,
    }
})
-- The HUD's editor: over the whole window while it's open.
SettingsView:addContent(HudLayoutEditor.widget)

return SettingsView
