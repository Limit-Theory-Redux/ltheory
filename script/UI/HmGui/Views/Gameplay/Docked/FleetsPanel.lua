-- The Fleets screen's panel for the selected ship: its hull size icon, its name, which the player can
-- type over (`ShipName`), kind, hull and flight profile, and its crew as figures; what it is doing
-- (Resume while on a direct order); its standing orders as five glyph buttons, those it lacks the
-- equipment for marked, which ask before they are given (`FleetsState.popup`); its fleet groups as ten
-- digits; what its last jobs earned as bars; and its hull, hold and project as tiles.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local RepairButton = require("UI.HmGui.Views.Gameplay.Docked.RepairButton")
local ShipName = require("UI.HmGui.Views.Gameplay.Docked.ShipName")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local ShipTierDefs = require("Shared.Definitions.ShipTierDefs")
local Items = require("Shared.Registries.Items")
local Constructs = require("Modules.Constructs.Components")
local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")

local C = Style.Color
local F = Style.Font

local FleetsPanel = {}

local PAD = 20
local ORDER_H = 62
local CHART_H = 70
local TILE_H = 92

local shipName = ShipName.new({ size = 18, width = 290, height = 30 })

---A section's head: its name in small capitals, something on its right, and a rule after it.
---@param title string
---@param right fun()|nil
local function section(title, right)
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setFixedHeight(32)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(title:upper(), 10, C.Ink3, F.Semibold)
    Style.fill()
    if right then right() end
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 6)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Style.rule(C.Line3)
    Gui:endContainer()
end

---A hint line, wrapped to the panel.
---@param text string
---@param width number
local function hint(text, width)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 6)
    Style.wrapped(text, 11, C.Ink3, F.Regular, width - 2 * PAD)
    Gui:endContainer()
end

---The head: hull icon, name, kind, hull and profile, and the crew.
---@param ctx DockedContext
---@param row PlayerFleetRow
local function head(ctx, row)
    local kind = ShipKinds[row.kind]
    local profile = Constructs.FlightProfile.ProfileOf(row.ship)
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    FleetsLook.hullIcon(row.sizeTier, 40, C.Ink)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    shipName:draw(ctx, row.ship, row.name)
    Style.text(string.format("%s, %s \u{00b7} %s profile", kind and kind.name or row.kind,
        ShipTierDefs.label(row.sizeTier), profile and profile.name or "?"), 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.fill()
    for _, role in ipairs(kind and kind.crew or {}) do
        Gui:beginVerticalContainer()
        Gui:setSpacing(3)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
        Style.icon("\u{f007}", 13, C.Ink2)
        Style.text(role:upper(), 8, C.Ink3, F.Medium)
        Gui:endContainer()
    end
    Gui:endContainer()
    Style.rule(C.Line)
end

---What it is doing, Resume while it is on a direct order, its repair while it is docked and damaged, and Fly
---this ship while it is docked where the player is.
---@param ctx DockedContext
---@param row PlayerFleetRow
---@param state FleetsState
---@param width number
local function now(ctx, row, state, width)
    local doing = FleetsLook.doing(row)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(8)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:beginHorizontalContainer()
    Gui:setPadding(14, 12)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(row.command and C.Holo or C.Line3)
    FleetsLook.badge(doing.icon, doing.color, 40)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Style.text(doing.line, 15, C.Ink, F.Medium)
    Style.text(doing.sub, 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.fill()
    if row.command and Style.button("RESUME", 100, 30, Style.Button.Selected, 11) then
        PlayerFleet:command({ row.ship }, "resume")
    end
    Gui:endContainer()
    if RepairButton.has(row.ship) then RepairButton.draw(ctx, row.ship, width - 2 * PAD, 30, 11) end
    if not PlayerShipSwap:blocker(row.ship)
        and Style.button("FLY THIS SHIP", width - 2 * PAD, 30, Style.Button.Selected, 11) then
        local left = PlayerManager:getShip()
        local flies, gaveUp = PlayerShipSwap:fly(row.ship)
        if flies then
            state.selected = left.id
            ctx.refresh()
            local text = string.format("You fly %s now.", row.name)
            if gaveUp then text = text .. string.format(" It gave up its %s.", gaveUp) end
            ctx.notify(text)
        end
    end
    Gui:endContainer()
end

---An order's button: its glyph over its label, lit when it is the ship's orders, marked when the ship
---lacks what it needs. True when clicked.
---@param order FleetsOrder
---@param current boolean
---@param can boolean
---@param width number
---@return boolean
local function orderButton(order, current, can, width)
    local c = order.color
    Gui:beginStackContainer()
    Gui:setFixedSize(width, ORDER_H)
    local hover = Style.hover()
    Gui:setBackgroundColor(current and Color(c.r, c.g, c.b, 0.16) or (hover and C.Raise or C.Clear))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(current and c or C.Line2)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Gui:setSpacing(6)
    Style.icon(order.icon, 15, can and c or C.Ink3)
    Style.text(order.label:upper(), 10, can and (current and c or C.Ink2) or C.Ink3, F.Semibold)
    Gui:endContainer()
    if not can then
        Style.icon(FleetsLook.GLYPH.warn, 9, C.Warn)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
        Gui:setMargin(6, 6)
    end
    Gui:endContainer()
    return hover and Style.clicked()
end

---The standing orders: five buttons and what the current one means. An order the ship lacks the
---equipment for asks first (`state.popup`).
---@param ctx DockedContext
---@param row PlayerFleetRow
---@param state FleetsState
---@param width number
local function orders(ctx, row, state, width)
    section("Standing orders")
    local w = (width - 2 * PAD - 4 * 8) / 5
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(8)
    local lacking = {}
    for _, order in ipairs(FleetsLook.ORDERS) do
        local can = FleetsLook.can(row, order)
        if not can and order.id ~= row.orders then lacking[#lacking + 1] = order.label end
        if orderButton(order, order.id == row.orders, can, w) and order.id ~= row.orders then
            if not can then
                state.popup = { ship = row.ship, name = row.name, order = order.id }
            elseif PlayerFleet:setOrders(row.ship, order.id) then
                ctx.notify(string.format("%s: on %s orders.", row.name, order.label))
            end
        end
    end
    Gui:endContainer()
    local order = FleetsLook.order(row.orders)
    local text = row.command and "Your direct order comes first. " or ""
    text = text .. string.format("%s: %s.", order.label, order.about)
    if #lacking > 0 then text = text .. string.format(" %s: needs equipment it lacks.", table.concat(lacking, ", ")) end
    hint(text, width)
end

---Its fleet groups: ten digits, lit for the groups it is in; a click puts it in or takes it out.
---@param ctx DockedContext
---@param row PlayerFleetRow
---@param width number
local function groups(ctx, row, width)
    section("Fleet groups")
    local inGroup = {}
    for _, g in ipairs(PlayerFleet:groupsOf(row.ship)) do inGroup[g] = true end
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(6)
    for j = 1, PlayerFleet.GROUPS do
        local g = j % PlayerFleet.GROUPS
        local on = inGroup[g] == true
        Gui:beginStackContainer()
        local hover = Style.hover()
        FleetsLook.groupDigit(g, on or hover, 34)
        Gui:endContainer()
        if hover and Style.clicked() and PlayerFleet:setInGroup(row.ship, g, not on) then
            ctx.notify(string.format("%s: %s group %d.", row.name, on and "out of" or "in", g))
        end
    end
    Gui:endContainer()
    hint("A digit picks the group in flight or on the map's Command tab; Ctrl+digit makes it the ships picked.",
        width)
end

---What its last jobs earned, as a bar a job in its work's colour, the latest on the right.
---@param row PlayerFleetRow
---@param width number
local function earnings(row, width)
    section("Earned", function() Style.money(math.floor(row.earned + 0.5), 13, row.earned > 0 and C.Ink or C.Ink3) end)
    local n = 8
    local most = 1
    for _, v in ipairs(row.payouts) do most = math.max(most, v) end
    local color = FleetsLook.doing(row).color
    local barW = (width - 2 * PAD - (n - 1) * 6) / n
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setFixedHeight(CHART_H)
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    for i = 1, n do
        local v = row.payouts[#row.payouts - n + i]
        if v and v > 0 then
            Style.rect(barW, math.max(4, CHART_H * v / most), color)
        else
            Style.rect(barW, 2, v and C.Line2 or C.Line3)
        end
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 4)
    Style.text(row.payouts[1] and string.format("%d jobs ago", n) or "no jobs yet", 9, C.Ink3, F.Regular)
    Style.fill()
    Style.text("last job", 9, C.Ink3, F.Regular)
    Gui:endContainer()
end

---Begins a fact tile `width` wide. End it with `Gui:endContainer()`.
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

---A value over its most: "value / most", the value big in `color`.
---@param value number
---@param most number
---@param color Color
local function outOf(value, most, color)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(Style.thousands(math.floor(value + 0.5)), 18, color, F.Number)
    Style.text("/ " .. Style.thousands(math.floor(most + 0.5)), 11, C.Ink3, F.Number)
    Gui:endContainer()
end

---The Hull tile: its health over its most, and a bar in the health's colour.
---@param row PlayerFleetRow
---@param w number
local function hullTile(row, w)
    beginTile("Hull", w)
    local share = row.maxHealth and row.maxHealth > 0 and row.health / row.maxHealth or 0
    outOf(row.health or 0, row.maxHealth or 0, FleetsLook.hullColor(share))
    FleetsLook.bar(share, w - 24, 4, FleetsLook.hullColor(share))
    Gui:endContainer()
end

---The Hold tile: its mass over its capacity, a bar, and what it holds most of.
---@param row PlayerFleetRow
---@param w number
local function holdTile(row, w)
    beginTile("Hold", w)
    if row.cargoCapacity then
        outOf(row.cargoMass, row.cargoCapacity, C.Ink)
    else
        Style.text("no limit", 18, C.Ink3, F.Number)
    end
    FleetsLook.bar(row.cargoCapacity and row.cargoCapacity > 0 and row.cargoMass / row.cargoCapacity or 0, w - 24, 4, C.Holo)
    local what = row.cargoWhat and Items:getDefinition(row.cargoWhat)
    Style.text(what and what.name or "empty", 10, C.Ink3, F.Regular)
    Gui:endContainer()
end

---The Project tile: the open project it is assigned to, or none.
---@param row PlayerFleetRow
---@param w number
local function projectTile(row, w)
    beginTile("Project", w)
    local project = row.projectId and Registry:getEntityById(row.projectId)
    local name = project and project:get(NameComponent)
    Style.text(name and name:getName() or "\u{2014}", 14, project and C.Ink or C.Ink3, F.Medium)
    Style.text(project and "works its contracts" or "none assigned", 10, C.Ink3, F.Regular)
    Gui:endContainer()
end

---Its hull, hold and project, as tiles.
---@param row PlayerFleetRow
---@param width number
local function facts(row, width)
    section("Ship")
    local w = (width - 2 * PAD - 2 * 10) / 3
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(10)
    hullTile(row, w)
    holdTile(row, w)
    projectTile(row, w)
    Gui:endContainer()
end

---Draws the panel for `row`, `width` wide; nil draws the hint to pick a ship.
---@param ctx DockedContext
---@param row PlayerFleetRow|nil
---@param state FleetsState
---@param width number
function FleetsPanel.draw(ctx, row, state, width)
    Style.beginPanel(width, nil)
    if not row then
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 18)
        Style.placeholder("Pick a ship in the list to see its orders, groups and earnings.", width - 2 * PAD)
        Gui:endContainer()
        Style.fill()
        Style.endPanel()
        return
    end
    head(ctx, row)
    now(ctx, row, state, width)
    orders(ctx, row, state, width)
    groups(ctx, row, width)
    earnings(row, width)
    facts(row, width)
    Style.fill()
    Style.endPanel()
end

return FleetsPanel
