-- The Fleets screen of the docked station screens: the player's ships (not the one they fly), whose
-- captains work for the player. The list (`FleetsList`): tiles for the whole fleet, a row per ship with
-- what it is doing, its hull, hold, groups and earnings, and the fleet groups at the foot. The selected
-- ship's panel (`FleetsPanel`): its crew, what it is doing, its standing orders (any work, trade,
-- mining, security, or escorting the player's ship), its fleet groups (the same groups Ctrl+digit
-- makes), its earnings per job, hull, hold and project. Orders a ship lacks the equipment for ask first,
-- in a popup: Mine needs a mining laser, Security and Escort weapons, read from what it carries; an
-- unarmed ship can't escort. Data: `PlayerFleet` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local FleetsList = require("UI.HmGui.Views.Gameplay.Docked.FleetsList")
local FleetsPanel = require("UI.HmGui.Views.Gameplay.Docked.FleetsPanel")

local C = Style.Color
local F = Style.Font

local Fleets = {}

local SPACING = 18
local PANEL_W = 560
local POPUP_W = 520

---@type FleetsState
local state = { selected = nil, filter = nil, popup = nil }

---The row of the ship selected, the first one while none is (or the selected one is gone).
---@param rows PlayerFleetRow[]
---@return PlayerFleetRow|nil
local function selectedRow(rows)
    for _, row in ipairs(rows) do
        if row.ship.id == state.selected then return row end
    end
    state.selected = rows[1] and rows[1].ship.id or nil
    return rows[1]
end

---Gives the popup's ship its order, and closes the popup.
---@param ctx DockedContext
---@param order FleetsOrder
local function giveOrder(ctx, order)
    local popup = state.popup
    state.popup = nil
    if PlayerFleet:setOrders(popup.ship, order.id) then
        ctx.notify(string.format("%s: on %s orders, without %s.", popup.name, order.label, order.needs))
    end
end

---The popup over the screen for an order the ship lacks the equipment for: what the order needs and
---what the ship does on it, with Cancel and Order anyway (none for Escort: an unarmed ship can't).
---@param ctx DockedContext
local function popup(ctx)
    local order = FleetsLook.order(state.popup.order)
    local refused = order.id == "escort"
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(Color(0.02, 0.03, 0.05, 0.7))
    Style.hover() -- takes the mouse, so nothing under the popup answers it
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setFixedWidth(POPUP_W)
    Gui:setPadding(24, 22)
    Gui:setSpacing(14)
    Gui:setBackgroundColor(C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Warn)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    FleetsLook.badge(order.icon, order.color, 34)
    Style.text(string.format("%s orders for %s?", order.label, state.popup.name), 17, C.Ink, F.Semibold)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Style.chip(string.format("NEEDS %s", order.needs:upper()), C.Warn, C.WarnDim, FleetsLook.GLYPH.warn)
    Style.chip("FITTED: NONE", C.Ink2, C.Raise)
    Gui:endContainer()
    Style.wrapped(refused and string.format("%s carries no weapons: an unarmed ship can't escort you.",
            state.popup.name)
        or string.format("%s carries none: on %s orders its captain can't %s, and waits for work it can do.",
            state.popup.name, order.label, order.verb), 13, C.Ink2, F.Regular, POPUP_W - 48)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Style.fill()
    if Style.button("CANCEL", 140, 34, Style.Button.Plain, 12) then state.popup = nil end
    if not refused and Style.button("ORDER ANYWAY", 170, 34, Style.Button.Selected, 12) then giveOrder(ctx, order) end
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

---Draws the Fleets screen into the content area.
---@param ctx DockedContext
function Fleets.draw(ctx)
    local rows = PlayerFleet:ships()
    local row = selectedRow(rows)
    if state.popup and not (row and row.ship == state.popup.ship) then state.popup = nil end
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("FLEETS", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    FleetsList.draw(rows, state, ctx.width - PANEL_W - SPACING)
    FleetsPanel.draw(ctx, row, state, PANEL_W)
    Gui:endContainer()
    Gui:endContainer()
    if state.popup then popup(ctx) end
    Gui:endContainer()
end

---The screen's state (for the test): the ship selected, the group listed and the order asked about.
---@return FleetsState
function Fleets.state()
    return state
end

return Fleets
