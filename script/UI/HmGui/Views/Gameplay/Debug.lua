---@type UIView
local Debug = UICore.View {
    name = "Debug",
    noDarken = true -- the page darkens the game itself
}

-- The pause menu's Debug screen (`LimitTheoryRedux:openDebug`), while the developer tools are on
-- (Settings > Interface, `DevTools`): a tab at a time, its rows in `DebugRows`. An action that moves the
-- player closes the pause menu, so the game runs on from there. The lower edge says what was done last.
-- Escape (or Back) returns to the pause menu.

local DevTools = require("Shared.Tools.DevTools")
local DevSpawner = require("Shared.Tools.DevSpawner")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local DebugRows = require("UI.HmGui.Views.Gameplay.DebugRows")

local C, F = Style.Color, Style.Font

---@class DebugTab
---@field name string
---@field rows MenuRow[]
---@field list MenuRows

---@param name string
---@param rows MenuRow[]
---@return DebugTab
local function tab(name, rows)
    return { name = name, rows = rows, list = MenuRows("Debug" .. name) }
end

---@type DebugTab[]
local tabs = {
    tab("Travel", DebugRows.travel),
    tab("Ships", DebugRows.ships),
    tab("Things", DebugRows.things),
    tab("Build and economy", DebugRows.build),
    tab("Events", DebugRows.events),
    tab("Me and my target", DebugRows.me),
    tab("World", DebugRows.world),
    tab("Display", DebugRows.display),
    tab("Files", DebugRows.files),
}
local shown = 1

---@return integer
function Debug:getTabCount() return #tabs end

---@param index integer
---@return string
function Debug:getTabName(index) return tabs[index].name end

---Shows a tab, from its first row.
---@param index integer
function Debug:setTab(index)
    tabs[shown].list:close()
    shown = index
    DebugRows.refresh()
end

function Debug:onInput() end

function Debug:onUpdate(dt) end

function Debug:onViewOpen(isPageOpen)
    DebugRows.refresh()
    DebugRows.said = nil
    PageKit.opened()
end

function Debug:onViewClose(isPageClose)
    for _, t in ipairs(tabs) do t.list:close() end
end

---What Escape does: back to the pause menu; an open list closes itself.
function Debug:escape()
    if PageKit.hasList() then return end
    LimitTheoryRedux:closeDebug()
end

---The live system's name and galaxy id.
---@return string
local function systemText()
    local g = DevTools.game
    local id = g and g.galaxySystem
    local system = id and g.galaxy and g.galaxy.systems[id]
    if not system then return "System: -" end
    return string.format("System: %s (%d)", tostring(system.name or "?"), id)
end

---The tabs' names, the one shown underlined.
---@param keys PageKeys
local function header(keys)
    if keys.nextTab then Debug:setTab(shown % #tabs + 1) end
    if keys.previousTab then Debug:setTab((shown - 2) % #tabs + 1) end
    PageKit.keyCap("Q")
    for i, t in ipairs(tabs) do
        Gui:beginStackContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(8, 0)
        local on, hover = shown == i, Style.hover()
        Style.text(t.name, 16, on and C.Cyan or hover and C.Ink or C.Ink2, F.Medium)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        if on then
            Style.rect(nil, 2, C.Cyan)
            Gui:setVerticalAlignment(AlignVertical.Bottom)
        end
        Gui:endContainer()
        if hover and Style.pressed() then
            MenuStyle.playClick()
            Debug:setTab(i)
        end
    end
    PageKit.keyCap("E")
end

---What was done last, the gate chain under way, and the picked button, which Enter presses.
---@param keys PageKeys
local function footer(keys)
    local text = DebugRows.said or DevSpawner:status()
    if DevSpawner:isBusy() then Style.rect(6, 6, C.Warn) end
    Style.text(text or "What you do here shows up on this line", 14, text and C.Ink or C.Ink3, F.Regular)
    Style.fill()
    Style.text(DevTools:chainStatus(), 14, C.Ink3, F.Regular)
    local row = tabs[shown].list.picked
    if not row or row.kind ~= "button" then return end
    local on = not row.enabled or row.enabled()
    if PageKit.action(row.title, on and Style.Button.Primary or Style.Button.Off, "Enter") or on and keys.enter then
        row.run()
    end
end

Debug:addContent(PageKit.page {
    title = "DEBUG",
    subtitle = systemText,
    back = function() LimitTheoryRedux:closeDebug() end,
    -- Escape is the game's own (`LimitTheoryRedux:onInput`), which asks this screen.
    escape = function() return false end,
    header = header,
    body = function(_, _, keys) tabs[shown].list:draw(tabs[shown].rows, keys) end,
    side = function(width) tabs[shown].list:help(width) end,
    footer = footer,
    hints = { { "Esc", "back" }, { { "Q", "E" }, "tabs" }, { { "↑", "↓" }, "pick" }, { { "←", "→" }, "change" },
        { "Enter", "do it" } },
})

return Debug
