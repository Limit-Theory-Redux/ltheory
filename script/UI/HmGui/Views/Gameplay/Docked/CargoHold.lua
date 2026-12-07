-- The Cargo hold screen of the docked station screens: what the player's ship carries, how full the
-- hold is by mass, and for each item what this station bids for it, the delivery contract's fee here
-- and what the lot would fetch; a button opens the item on the Commodities screen to sell it. Data:
-- `PlayerManager:cargo` and the market's rows (`PlayerTrade:rows`, doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Items = require("Shared.Registries.Items")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")

local C = Style.Color
local F = Style.Font

local CargoHold = {}

local COLUMNS = { { "Item", nil }, { "Units", 100, AlignHorizontal.Right }, { "Mass", 100, AlignHorizontal.Right },
    { "You paid", 120, AlignHorizontal.Right }, { "Bid here", 130, AlignHorizontal.Right }, { "Contract", 110, AlignHorizontal.Right }, { "Worth here", 150, AlignHorizontal.Right },
    { "", 120 } }

---Draws the Cargo hold screen into the content area.
---@param ctx DockedContext
function CargoHold.draw(ctx)
    local cargo, used, capacity = PlayerManager:cargo()
    local market = {}
    for _, row in ipairs(ctx.rows) do market[row.itemId] = row end
    local items = {}
    for itemId, count in pairs(cargo) do
        local definition = Items:getDefinition(itemId)
        items[#items + 1] = { itemId = itemId, count = count, name = PlayerTrade:itemName(itemId),
            mass = (definition and definition.mass or 1) * count, row = market[itemId] }
    end
    table.sort(items, function(a, b) return a.name < b.name end)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("CARGO HOLD", 22, C.Ink, F.Semibold)
    Style.beginPanel(nil, nil)
    Style.panelHead("Your ship's hold", string.format("%d of %d by mass", math.floor(used), math.floor(capacity)), function()
        -- How full the hold is, by mass.
        local share = capacity > 0 and math.min(1, used / capacity) or 0
        Gui:beginHorizontalContainer()
        Gui:setFixedSize(160, 6)
        Gui:setBackgroundColor(C.Raise)
        Style.rect(math.floor(160 * share), 6, share > 0.9 and C.Warn or C.Holo)
        Gui:endContainer()
    end)
    if #items == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("The hold is empty. Buy goods on the Commodities screen.", 14, C.Ink2, F.Regular, 700)
        Gui:endContainer()
    else
        Style.columnHeads(COLUMNS)
        for _, item in ipairs(items) do
            local row = item.row
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(44)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(item.name, nil, 14, C.Ink, F.Medium)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Style.cell(tostring(item.count), 100, 14, C.Ink, F.Number, AlignHorizontal.Right)
            Style.cell(string.format("%.0f", item.mass), 100, 14, C.Ink2, F.Number, AlignHorizontal.Right)
            -- What the player paid a unit on average (PlayerTrade:averagePaid), green when the bid here is higher.
            local paid = PlayerTrade:averagePaid(item.itemId)
            local paidColor = C.Ink3
            if paid and row and row.bid then paidColor = row.bid >= paid and C.UpInk or C.DownInk end
            Style.cell(paid and Style.thousands(paid) or "-", 120, 14, paidColor, F.Number, AlignHorizontal.Right)
            Style.cell(row and row.bid and tostring(row.bid) or "-", 130, 14, row and row.bid and C.Ink or C.Ink3, F.Number, AlignHorizontal.Right)
            Style.cell(row and row.fee > 0 and ("+" .. row.fee) or "", 110, 14, C.UpInk, F.Number, AlignHorizontal.Right)
            Gui:beginStackContainer()
            Gui:setFixedWidth(150)
            if row and row.bid then
                Style.money((row.bid + (row.fee or 0)) * item.count, 14, C.UpInk)
            else
                Style.text("not bid for here", 12, C.Ink3, F.Regular)
            end
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
            Gui:beginStackContainer()
            Gui:setFixedWidth(120)
            if Style.button("SELL...", 96, 28, row and row.bid and Style.Button.Plain or Style.Button.Off, 12) then
                local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
                local Commodities = require("UI.HmGui.Views.Gameplay.Docked.Commodities")
                Commodities.choose(item.itemId)
                DockedScreen.show("Commodities")
            end
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
            Gui:endContainer()
            Style.rule()
        end
    end
    Style.fill()
    Style.endPanel()
    Gui:endContainer()
end

return CargoHold
