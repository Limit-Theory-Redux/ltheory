-- The Fleets screen of the docked station screens: the player's ships, each with what it does, what
-- it has earned and carries, and its standing orders as a row of toggles (any work, trade, mining,
-- security, or escorting the player's ship; escort only for an armed ship), and its fleet groups as a
-- toggle for each of 1-9 and 0 (the same groups Ctrl+digit makes). Data: `PlayerFleet`
-- (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

local C = Style.Color
local F = Style.Font

local Fleets = {}

local ORDERS = { { "any", "ANY" }, { "trade", "TRADE" }, { "mine", "MINE" }, { "security", "SECURITY" }, { "escort", "ESCORT" } }
local COLUMNS = { { "Ship", 220 }, { "Doing", nil }, { "Orders", 470 }, { "Groups", 330 }, { "Earned", 120, AlignHorizontal.Right }, { "Cargo", 90, AlignHorizontal.Right } }

---@param ctx DockedContext
---@param row PlayerFleetRow
local function shipRow(ctx, row)
    local kind = ShipKinds[row.kind] or {}
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(48)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(220)
    Style.text(row.name, 14, C.Ink, F.Medium)
    Style.text(kind.name or row.kind, 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Gui:beginStackContainer()
    Style.sizeOrStretch(nil, 48)
    Style.text(row.activity, 13, C.Ink2, F.Regular)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedWidth(470)
    local options = {}
    for i, o in ipairs(ORDERS) do
        options[i] = { o[1], o[2], (o[1] == "escort" and not kind.armed) or (o[1] == "mine" and not kind.miningLaser) }
    end
    local chosen = Style.segmented(options, row.orders, 90, 28)
    if chosen and chosen ~= row.orders and PlayerFleet:setOrders(row.ship, chosen) then
        ctx.notify(string.format("%s: orders %s.", row.name, chosen))
    end
    Gui:endContainer()
    -- Its groups: a click puts it in the group or takes it out.
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(330)
    Gui:setSpacing(2)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local inGroup = {}
    for _, g in ipairs(PlayerFleet:groupsOf(row.ship)) do inGroup[g] = true end
    for j = 1, PlayerFleet.GROUPS do
        local g = j % PlayerFleet.GROUPS
        local on = inGroup[g] == true
        if Style.button(tostring(g), 26, 26, on and Style.Button.Selected or Style.Button.Plain, 12)
            and PlayerFleet:setInGroup(row.ship, g, not on) then
            ctx.notify(string.format("%s: %s group %d.", row.name, on and "out of" or "in", g))
        end
    end
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedWidth(120)
    Style.money(row.earned, 14, row.earned > 0 and C.UpInk or C.Ink2)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    Style.cell(tostring(row.cargo), 90, 14, C.Ink, F.Number, AlignHorizontal.Right)
    Gui:endContainer()
    Style.rule()
end

---Draws the Fleets screen into the content area.
---@param ctx DockedContext
function Fleets.draw(ctx)
    local ships = PlayerFleet:ships()
    local earned = 0
    for _, row in ipairs(ships) do earned = earned + row.earned end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("FLEETS", 22, C.Ink, F.Semibold)
    Style.beginPanel(nil, nil)
    Style.panelHead("Your ships", string.format("%d", #ships), function()
        Style.text("EARNED", 11, C.Ink3, F.Medium)
        Style.money(earned, 15, earned > 0 and C.UpInk or C.Ink2)
    end)
    if #ships == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("You have no ships beside the one you fly. A shipyard sells haulers, miners and fighters (Shipyard).",
            14, C.Ink2, F.Regular, 800)
        Gui:endContainer()
    else
        Style.columnHeads(COLUMNS)
        for _, row in ipairs(ships) do shipRow(ctx, row) end
        Gui:beginVerticalContainer()
        Gui:setPadding(16, 12)
        Style.wrapped("ANY takes whatever pays best; TRADE, MINE and SECURITY keep a captain to that work; ESCORT has a fighter follow your ship, unpaid. GROUPS are the fleet's groups: a digit picks one in flight or on the map's Command tab, Ctrl+digit makes it the ships picked. A project for your own ships only is worked by this fleet.",
            12, C.Ink3, F.Regular, 1100)
        Gui:endContainer()
    end
    Style.fill()
    Style.endPanel()
    Gui:endContainer()
end

return Fleets
