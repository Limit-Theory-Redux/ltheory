---@type UIView
local CreditsView = UICore.View {
    name = "Credits",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font

-- The panel's columns (the second takes what the others leave), the band across its top, a name's line and
-- how many names a grid sets side by side.
local COLUMN_W = { 420, false, 500 }
local LEAD_H, NAME_H, GRID_ACROSS = 250, 38, 3
local ABOUT_W = 960
local PAD = 20
local LIST = "menu-credits"

-- Whether the names shown are more than fit: then the keys scroll them.
local scrolls = false

function CreditsView:onInput() end
function CreditsView:onUpdate(dt) end
function CreditsView:onViewOpen(isPageOpen)
    PageKit.opened()
    Style.resetList(LIST)
    scrolls = false
end
function CreditsView:onViewClose(isPageClose) end

---The group across the top: its title over its names, large, and the quiet text about them.
---@param group table
---@param width number
local function lead(group, width)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, LEAD_H)
    Gui:setSpacing(16)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Style.fill()
    PageKit.spaced(group.title:upper(), 15, 0.2, C.Holo, F.Medium)
    for _, person in ipairs(group.names) do PageKit.spaced(person.name, 56, 0.06, C.Ink, F.Medium) end
    if group.about then
        Style.wrapped(group.about, 16, C.Ink2, F.Regular, ABOUT_W)
        Gui:setTextAlign(AlignHorizontal.Center)
    end
    Style.fill()
    Gui:endContainer()
end

---A group's names, one to a line, with the dim line under a name that has one.
---@param group table
---@param width number
local function list(group, width)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 10)
    for _, person in ipairs(group.names) do
        Style.cell(person.name, width - 2 * PAD, 20, C.Ink, F.Medium, AlignHorizontal.Left, NAME_H)
        if person.note then
            Style.wrapped(person.note, 14, C.Ink3, F.Regular, width - 2 * PAD)
            Style.gap(nil, 6)
        end
    end
    if group.foot then
        Style.gap(nil, 16)
        Style.wrapped(group.foot, 13, C.Ink3, F.Regular, width - 2 * PAD)
    end
    Gui:endContainer()
end

---A group's names side by side, in lines that scroll when they are more than the column holds.
---@param group table
---@param width number
---@param keys PageKeys
local function grid(group, width, keys)
    local lines = math.ceil(#group.names / GRID_ACROSS)
    if keys.up then Style.scrollList(LIST, -1) end
    if keys.down then Style.scrollList(LIST, 1) end
    Style.gap(nil, 10)
    local first, last = Style.beginList(LIST, lines, NAME_H)
    local cellW = (width - 2 * PAD) / GRID_ACROSS
    for line = first, last do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(NAME_H)
        Gui:setPadding(PAD, 0)
        for i = (line - 1) * GRID_ACROSS + 1, math.min(#group.names, line * GRID_ACROSS) do
            Style.cell(group.names[i].name, cellW, 20, C.Ink, F.Medium, AlignHorizontal.Left, NAME_H)
        end
        Gui:endContainer()
    end
    scrolls = last - first + 1 < lines
    Style.endList(LIST)
end

---The band across the top, and under it the columns of groups.
---@param width number
---@param height number
---@param keys PageKeys
local function body(width, height, keys)
    for _, group in ipairs(Config.credits) do
        if group.lead then lead(group, width) end
    end
    Style.rule(C.Line)
    local h = height - LEAD_H - 1
    local rest = width - (#COLUMN_W - 1)
    for _, w in ipairs(COLUMN_W) do rest = rest - (w or 0) end
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(h)
    for column, fixed in ipairs(COLUMN_W) do
        local w = fixed or rest
        if column > 1 then Style.rect(1, h, C.Line) end
        Gui:beginVerticalContainer()
        Gui:setFixedSize(w, h)
        Gui:setClipping(true)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        for _, group in ipairs(Config.credits) do
            if group.column == column then
                Style.panelHead(group.title)
                if group.grid then grid(group, w, keys) else list(group, w) end
            end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
end

CreditsView:addContent(PageKit.page {
    title = "CREDITS",
    back = function() UIRouter:getCurrentPage():setView("Main") end,
    body = body,
    hints = function()
        local hints = { { "Esc", "back" } }
        if scrolls then table.insert(hints, 1, { { "↑", "↓" }, "scroll" }) end
        return hints
    end,
})

return CreditsView
