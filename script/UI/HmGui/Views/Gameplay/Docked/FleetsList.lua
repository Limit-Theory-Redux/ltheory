-- The Fleets screen's list column: four tiles (the ships as their hull size icons in their standing
-- orders' colour, what they earned split by ship, what they are doing now by work and on your direct
-- orders, the lowest hull), a row per ship (its icon, name, kind and orders; what it is doing as a
-- glyph in its work's colour, cyan on a direct order; hull and hold as bars; its groups; what it earned
-- with a sparkline of its last jobs), and at the foot the fleet groups as the HUD's group strip shows
-- them, a cell a digit with a dot a ship. A click on a row selects its ship; one on a group's cell lists
-- only that group's ships.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

local C = Style.Color
local F = Style.Font

local FleetsList = {}

local PAD = 20
local GAP = 12
local ROW_H = 68
local TILE_H = 82
local ICON_W = 28
local NAME_W = 170
local BAR_W = 110
local GROUPS_W = 100
local EARNED_W = 130
local STRIP_H = 86

---@class FleetsState
---@field selected integer|nil The selected ship's entity id
---@field filter integer|nil The fleet group the list shows, nil for all
---@field popup { ship: Entity, name: string, order: string }|nil An order waiting on the player's yes

---Begins a tile `width` wide with its key in small capitals. End it with `Gui:endContainer()`.
---@param key string
---@param width number
local function beginTile(key, width)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, TILE_H)
    Gui:setPadding(12, 12)
    Gui:setSpacing(6)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line3)
    Style.text(key:upper(), 10, C.Ink3, F.Semibold)
end

---The Ships tile: how many, and each as its hull size icon in its standing orders' colour.
---@param rows PlayerFleetRow[]
---@param w number
local function shipsTile(rows, w)
    beginTile("Ships", w)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(tostring(#rows), 22, C.Ink, F.Number)
    for i = 1, math.min(#rows, 8) do
        FleetsLook.hullIcon(rows[i].sizeTier, 18, FleetsLook.order(rows[i].orders).color)
    end
    Gui:endContainer()
    Style.text("by their standing orders' colour", 10, C.Ink3, F.Regular)
    Gui:endContainer()
end

---The Earned tile: what the fleet earned, and a bar split by ship in their orders' colours.
---@param rows PlayerFleetRow[]
---@param w number
local function earnedTile(rows, w)
    local earned = 0
    for _, row in ipairs(rows) do earned = earned + row.earned end
    beginTile("Earned", w)
    Style.money(math.floor(earned + 0.5), 22, earned > 0 and C.UpInk or C.Ink2)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(w - 24, 4)
    Gui:setSpacing(2)
    Gui:setBackgroundColor(C.Raise)
    for _, row in ipairs(rows) do
        if row.earned > 0 then
            Style.rect(math.max(2, (w - 24) * row.earned / earned - 2), 4, FleetsLook.order(row.orders).color)
        end
    end
    Gui:endContainer()
    Gui:endContainer()
end

---The Doing now tile: how many ships do each work, and how many are on the player's direct orders.
---@param rows PlayerFleetRow[]
---@param w number
local function doingTile(rows, w)
    local doing, order = {}, {}
    for _, row in ipairs(rows) do
        local work = FleetsLook.doing(row).work
        if not doing[work] then order[#order + 1] = work end
        doing[work] = (doing[work] or 0) + 1
    end
    beginTile("Doing now", w)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for _, work in ipairs(order) do
        local direct = work == "direct"
        local color = direct and C.Cyan or FleetsLook.order(work).color
        Gui:beginHorizontalContainer()
        Gui:setSpacing(4)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.icon(direct and FleetsLook.GLYPH.hold or FleetsLook.order(work).icon, 14, color)
        Style.text(tostring(doing[work]), 18, color, F.Number)
        Gui:endContainer()
    end
    Gui:endContainer()
    Style.text("work, and your direct orders", 10, C.Ink3, F.Regular)
    Gui:endContainer()
end

---The Lowest hull tile: the most worn hull's health and whose it is.
---@param rows PlayerFleetRow[]
---@param w number
local function lowestTile(rows, w)
    local lowest, lowestRow = math.huge, nil
    for _, row in ipairs(rows) do
        local share = row.maxHealth and row.maxHealth > 0 and row.health / row.maxHealth
        if share and share < lowest then lowest, lowestRow = share, row end
    end
    beginTile("Lowest hull", w)
    if lowestRow then
        local color = FleetsLook.hullColor(lowest)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(3)
        Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
        Style.text(tostring(math.floor(lowest * 100 + 0.5)), 22, color, F.Number)
        Style.text("%", 12, color, F.Number)
        Gui:endContainer()
        Style.text(lowestRow.name, 10, C.Ink3, F.Regular)
    else
        Style.text("\u{2014}", 22, C.Ink3, F.Number)
    end
    Gui:endContainer()
end

---The tiles: the ships, what they earned, what they are doing, the lowest hull.
---@param rows PlayerFleetRow[]
---@param width number
local function tiles(rows, width)
    local w = (width - 2 * PAD - 3 * GAP) / 4
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(GAP)
    shipsTile(rows, w)
    earnedTile(rows, w)
    doingTile(rows, w)
    lowestTile(rows, w)
    Gui:endContainer()
end

---A row's two lines: `line` over a dim `sub`, `width` wide.
---@param line string
---@param sub string
---@param width number
---@param color Color|nil
local function lines(line, sub, width, color)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(3)
    Gui:setClipping(true)
    Style.text(line, 14, color or C.Ink, F.Medium)
    if sub ~= "" then Style.text(sub, 11, C.Ink3, F.Regular) end
    Gui:endContainer()
end

---A bar column: the bar over its numbers.
---@param share number
---@param color Color
---@param text string
local function barCell(share, color, text)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(BAR_W)
    Gui:setSpacing(5)
    FleetsLook.bar(share, BAR_W - 14, 4, color)
    Style.text(text, 10, C.Ink2, F.Number)
    Gui:endContainer()
end

---The ship's name with its kind and orders under it.
---@param row PlayerFleetRow
local function nameCell(row)
    local order = FleetsLook.order(row.orders)
    local kind = ShipKinds[row.kind]
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(NAME_W)
    Gui:setSpacing(3)
    Gui:setClipping(true)
    Style.text(row.name, 15, C.Ink, F.Medium)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.icon(order.icon, 10, order.color)
    Style.text(string.format("%s \u{00b7} %s", kind and kind.name or row.kind, order.label), 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
end

---What it earned, with a sparkline of its last jobs.
---@param row PlayerFleetRow
local function earnedCell(row)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(EARNED_W)
    Gui:setSpacing(5)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.money(math.floor(row.earned + 0.5), 15, row.earned > 0 and C.Ink or C.Ink3)
    if #row.payouts >= 2 then
        Style.sparkline(row.payouts, 70, 16)
    else
        Style.rect(70, 1, C.Line2)
    end
    Gui:endContainer()
end

---A ship's row; a click selects it.
---@param row PlayerFleetRow
---@param state FleetsState
---@param doingW number The doing column's width
local function shipRow(row, state, doingW)
    local selected = state.selected == row.ship.id
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(GAP)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    if hover and Style.pressed() then state.selected = row.ship.id end
    Gui:setBackgroundColor(selected and C.HoloDim or (hover and Color(1, 1, 1, 0.03) or C.Clear))
    Gui:setBorderColor(selected and C.Holo or C.Clear)
    Gui:setBorderWidth(selected and 1 or 0)
    FleetsLook.hullIcon(row.sizeTier, ICON_W, C.Ink)
    nameCell(row)
    local doing = FleetsLook.doing(row)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(doingW)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    FleetsLook.badge(doing.icon, doing.color, 30)
    lines(doing.line, doing.sub, doingW - 40, row.command and C.Cyan or nil)
    Gui:endContainer()
    local hull = row.maxHealth and row.maxHealth > 0 and row.health / row.maxHealth or 0
    barCell(hull, FleetsLook.hullColor(hull), string.format("%d%%", math.floor(hull * 100 + 0.5)))
    local capped = row.cargoCapacity and row.cargoCapacity > 0
    barCell(capped and row.cargoMass / row.cargoCapacity or 0, C.Holo,
        row.cargoCapacity and string.format("%s / %s", Style.thousands(math.floor(row.cargoMass + 0.5)),
            Style.thousands(math.floor(row.cargoCapacity + 0.5))) or "no limit")
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(GROUPS_W)
    Gui:setSpacing(4)
    for _, g in ipairs(PlayerFleet:groupsOf(row.ship)) do FleetsLook.groupDigit(g, false, 20) end
    Gui:endContainer()
    earnedCell(row)
    Gui:endContainer()
    Style.rule()
end

---What a group's ships do, for its cell: one direct order for all, mixed orders, or standing orders.
---@param ships PlayerFleetRow[]
---@return string
local function groupDoing(ships)
    if #ships == 0 then return "empty" end
    local commanded, same = 0, true
    for _, row in ipairs(ships) do
        if row.command then commanded = commanded + 1 end
        if row.command ~= ships[1].command then same = false end
    end
    if commanded == 0 then return "standing orders" end
    if commanded == #ships and same then return (PlayerFleet:doing(ships[1].ship) or ships[1].command):lower() end
    return "mixed orders"
end

---A fleet group's cell: its digit, a dot a ship in it and what they do; a click lists only that group.
---@param g integer
---@param ships PlayerFleetRow[]
---@param state FleetsState
---@param cellW number
local function groupCell(g, ships, state, cellW)
    local on, any = state.filter == g, #ships > 0
    Gui:beginVerticalContainer()
    Gui:setFixedSize(cellW, STRIP_H - 20)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Gui:setPadding(0, 6)
    Gui:setSpacing(4)
    local hover = any and Style.hover()
    if hover and Style.pressed() then state.filter = not on and g or nil end
    Gui:setBackgroundColor(on and C.HoloDim or (hover and Color(1, 1, 1, 0.03) or C.PanelHi))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(on and C.Holo or C.Line3)
    FleetsLook.groupDigit(g, any, 22)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(10)
    Gui:setSpacing(3)
    for _, row in ipairs(ships) do FleetsLook.hullIcon(row.sizeTier, 10, FleetsLook.order(row.orders).color) end
    Gui:endContainer()
    Style.text(groupDoing(ships), 10, any and C.Ink2 or C.Ink3, F.Regular)
    Gui:endContainer()
end

---The fleet groups at the foot: a cell a digit with a dot a ship in it; a click lists only that group.
---@param rows PlayerFleetRow[]
---@param state FleetsState
---@param width number
local function groupStrip(rows, state, width)
    local members = {}
    for g = 0, PlayerFleet.GROUPS - 1 do members[g] = {} end
    for _, row in ipairs(rows) do
        for _, g in ipairs(PlayerFleet:groupsOf(row.ship)) do table.insert(members[g], row) end
    end
    Style.rule(C.Line)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(STRIP_H)
    Gui:setPadding(PAD, 10)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell("GROUPS", 52, 10, C.Ink3, F.Semibold)
    local cellW = (width - 2 * PAD - 52 - 10 * 8) / 10
    for j = 1, PlayerFleet.GROUPS do
        local g = j % PlayerFleet.GROUPS
        groupCell(g, members[g], state, cellW)
    end
    Gui:endContainer()
end

---The rows the list shows: all, or the filtered group's.
---@param rows PlayerFleetRow[]
---@param filter integer|nil
---@return PlayerFleetRow[]
local function shown(rows, filter)
    if not filter then return rows end
    local list = {}
    for _, row in ipairs(rows) do
        for _, g in ipairs(PlayerFleet:groupsOf(row.ship)) do
            if g == filter then list[#list + 1] = row end
        end
    end
    return list
end

---Draws the list column, `width` wide.
---@param rows PlayerFleetRow[]
---@param state FleetsState
---@param width number
function FleetsList.draw(rows, state, width)
    Style.beginPanel(width, nil)
    Style.panelHead("Your ships", string.format("%d %s", #rows, #rows == 1 and "ship" or "ships"),
        state.filter and function()
            if Style.button(string.format("GROUP %d \u{00d7}", state.filter), 110, 26, Style.Button.Selected, 11) then
                state.filter = nil
            end
        end or nil)
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 18)
        Style.placeholder("You have no ships beside the one you fly. A shipyard sells haulers, miners and fighters "
            .. "(Shipyard); their captains work for you, and what they earn comes to your account.", width - 2 * PAD)
        Gui:endContainer()
        Style.fill()
        Style.endPanel()
        return
    end
    tiles(rows, width)
    local doingW = width - 2 * PAD - ICON_W - NAME_W - 2 * BAR_W - GROUPS_W - EARNED_W - 6 * GAP
    Style.columnHeads({
        { "", ICON_W + GAP }, { "Ship", NAME_W + GAP }, { "Doing", doingW + GAP }, { "Hull", BAR_W + GAP },
        { "Hold", BAR_W + GAP }, { "Groups", GROUPS_W + GAP }, { "Earned", EARNED_W, AlignHorizontal.Right },
    }, PAD)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setClipping(true)
    for _, row in ipairs(shown(rows, state.filter)) do shipRow(row, state, doingW) end
    Gui:endContainer()
    groupStrip(rows, state, width)
    Style.endPanel()
end

return FleetsList
