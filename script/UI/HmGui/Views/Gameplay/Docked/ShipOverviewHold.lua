-- The Ship overview's hold column, read only: how full the hold is by mass, a bar split by good in its
-- item group's colour, and a row a good with its share of the hold and what this station bids: green
-- when that is the best bid the player knows, amber with the better bid and where when it isn't. The
-- foot adds up what the hold sells for here and at the best bids known, and opens Commodities and the
-- Cargo hold screen, which do the selling. Data: `PlayerManager:cargo`, the station's market rows and
-- `PlayerIntel:market`, through `DockedCache`.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Items = require("Shared.Registries.Items")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")

local rgb = Style.rgb
local C = Style.Color
local F = Style.Font

local ShipOverviewHold = {}

local PAD = 20
local ROW_H = 50
local GAP = 10
local GLYPH = 28
local UNITS_W = 50
local SHARE_W = 100
local SHARE_BAR = 56
local BID_W = 110

-- Each item group's colour and Font Awesome (solid) glyph, in the order the hold lists them.
local GROUPS = {
    { "Data", rgb("5fe3ff"), "\u{f2db}" },
    { "Raw Materials", rgb("d99a52"), "\u{f3a5}" },
    { "Refined Materials", rgb("9fb4cc"), "\u{f1b3}" },
    { "Intermediates", rgb("b9a8ff"), "\u{f013}" },
    { "Gases", rgb("4fd6b8"), "\u{f0c2}" },
    { "Consumables", rgb("8fd16a"), "\u{f1b2}" },
    { "Equipment", rgb("4aa3ff"), "\u{f0ad}" },
}
local OTHER = { "", C.Ink2, "\u{f1b2}" }
local GROUP_OF = {}
for i, g in ipairs(GROUPS) do GROUP_OF[g[1]] = { rank = i, color = g[2], icon = g[3] } end

---@class ShipOverviewGood
---@field itemId integer
---@field name string
---@field group string
---@field count integer
---@field unitMass number
---@field mass number What the stack weighs
---@field here number|nil This station's best bid
---@field best PlayerMarketPrice|nil The best bid the player knows
---@field color Color
---@field icon string
---@field rank integer Its group's place in the list

---The goods in the hold, by item group and then the heaviest first, with this station's bid and the
---best the player knows; the mass they come to and the hold's capacity.
---@param rows PlayerTradeRow[] the station's market
---@return ShipOverviewGood[] goods, number used, number capacity
local function readGoods(rows)
    local cargo, used, capacity = PlayerManager:cargo()
    local here, best = {}, {}
    for _, row in ipairs(rows) do here[row.itemId] = row.bid end
    for _, row in ipairs(Cache.get("intel.market", PlayerIntel.market, PlayerIntel)) do
        best[row.itemId] = row.bestBid
    end
    local goods = {}
    for itemId, count in pairs(cargo) do
        local definition = Items:getDefinition(itemId)
        local group = definition and definition.group or ""
        local look = GROUP_OF[group] or { rank = #GROUPS + 1, color = OTHER[2], icon = OTHER[3] }
        local unitMass = definition and definition.mass or 0
        goods[#goods + 1] = {
            itemId = itemId, name = PlayerTrade:itemName(itemId), group = group, count = count,
            unitMass = unitMass, mass = unitMass * count, here = here[itemId], best = best[itemId],
            color = look.color, icon = look.icon, rank = look.rank,
        }
    end
    table.sort(goods, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.mass ~= b.mass then return a.mass > b.mass end
        return a.name < b.name
    end)
    return goods, used, capacity
end

---Whether the bid here is the best the player knows for `good`.
---@param good ShipOverviewGood
---@return boolean
local function bestHere(good)
    return good.here ~= nil and (not good.best or not good.best.bid or good.here >= good.best.bid)
end

---What the hold sells for here, and at the best bids known.
---@param goods ShipOverviewGood[]
---@return number here, number best
function ShipOverviewHold.worth(goods)
    local here, best = 0, 0
    for _, g in ipairs(goods) do
        here = here + (g.here or 0) * g.count
        best = best + math.max(g.here or 0, g.best and g.best.bid or 0) * g.count
    end
    return here, best
end

---The fill: the mass held over the capacity, a chip when (nearly) full, and the bar split by good.
---@param goods ShipOverviewGood[]
---@param used number
---@param capacity number
---@param width number
local function fill(goods, used, capacity, width)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(10)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(Style.thousands(math.floor(used + 0.5)), 30, C.Ink, F.Number)
    Style.text(string.format("/ %s by mass", Style.thousands(math.floor(capacity + 0.5))), 13, C.Ink3, F.Number)
    local share = capacity > 0 and used / capacity or 0
    if share >= 0.999 then
        Style.chip("FULL", C.Warn, C.WarnDim)
    elseif share >= 0.9 then
        Style.chip("NEARLY FULL", C.Warn, C.WarnDim)
    end
    Gui:endContainer()
    local barW = width - 2 * PAD
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(barW, 16)
    Gui:setSpacing(2)
    Gui:setBackgroundColor(C.Raise)
    for _, g in ipairs(goods) do
        if capacity > 0 and g.mass > 0 then Style.rect(math.max(2, barW * g.mass / capacity - 2), 16, g.color) end
    end
    Gui:endContainer()
    -- The groups held, each with its colour and mass.
    local byGroup, order = {}, {}
    for _, g in ipairs(goods) do
        if not byGroup[g.group] then
            byGroup[g.group] = { color = g.color, mass = 0 }
            order[#order + 1] = g.group
        end
        byGroup[g.group].mass = byGroup[g.group].mass + g.mass
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(16)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for _, group in ipairs(order) do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.rect(9, 9, byGroup[group].color)
        Style.text(group ~= "" and group or "Other", 12, C.Ink2, F.Regular)
        Style.text(Style.thousands(math.floor(byGroup[group].mass + 0.5)), 12, C.Ink, F.Number)
        Gui:endContainer()
    end
    if used < capacity then
        Style.text(string.format("Free %s", Style.thousands(math.floor(capacity - used + 0.5))), 12, C.Ink3, F.Number)
    end
    Gui:endContainer()
    Gui:endContainer()
    Style.rule(C.Line)
end

---A good's glyph: its group's icon on a tile tinted with the group's colour.
---@param good ShipOverviewGood
local function glyph(good)
    local c = good.color
    Gui:beginStackContainer()
    Gui:setFixedSize(GLYPH, GLYPH)
    Gui:setBackgroundColor(Color(c.r, c.g, c.b, 0.08))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(Color(c.r, c.g, c.b, 0.4))
    Style.icon(good.icon, 12, c)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---The bid column of a good's row: this station's bid and whether it is the best known.
---@param good ShipOverviewGood
local function bid(good)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(BID_W)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setSpacing(2)
    Gui:setClipping(true)
    if not good.here then
        Style.text("not bought here", 12, C.Ink3, F.Regular)
    elseif bestHere(good) then
        Style.text(Style.thousands(good.here), 15, C.UpInk, F.Number)
        Style.text("best you know", 10, C.Ink3, F.Regular)
    else
        Style.text(Style.thousands(good.here), 15, C.Warn, F.Number)
        Style.text(string.format("%s at %s", Style.thousands(good.best.bid), good.best.stationName), 10, C.Ink3,
            F.Regular)
    end
    Gui:endContainer()
end

---A good's row: its glyph, name, group and unit mass, how many, its share of the hold and the bid.
---@param good ShipOverviewGood
---@param capacity number
---@param nameW number The name column's width
local function goodRow(good, capacity, nameW)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(GAP)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    glyph(good)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(nameW)
    Gui:setSpacing(2)
    Gui:setClipping(true)
    Style.text(good.name, 14, C.Ink, F.Medium)
    Style.text(string.format("%s · %s each", good.group, Style.thousands(good.unitMass)), 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.cell(string.format("×%s", Style.thousands(good.count)), UNITS_W, 14, C.Ink, F.Number, AlignHorizontal.Right)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(SHARE_W)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setFixedSize(SHARE_BAR, 5)
    Gui:setBackgroundColor(C.Raise)
    Style.rect(capacity > 0 and math.max(1, SHARE_BAR * math.min(1, good.mass / capacity)) or 0, 5, good.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Style.text(Style.thousands(math.floor(good.mass + 0.5)), 12, C.Ink2, F.Number)
    Gui:endContainer()
    bid(good)
    Gui:endContainer()
    Style.rule()
end

---Opens the docked screen `name`.
---@param name string
local function open(name)
    require("UI.HmGui.Views.Gameplay.Docked.DockedScreen").show(name)
end

---The foot: what the hold sells for here and at the best bids known, and the buttons to the screens
---that sell and move goods.
---@param goods ShipOverviewGood[]
local function foot(goods)
    Style.rule(C.Line)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(12)
    if #goods > 0 then
        local here, best = ShipOverviewHold.worth(goods)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(28)
        for _, part in ipairs({ { "Sells here for", here, C.Ink }, { "At the best bids you know", best, C.UpInk } }) do
            Gui:beginVerticalContainer()
            Gui:setSpacing(4)
            Style.text(part[1], 11, C.Ink3, F.Regular)
            Style.money(math.floor(part[2] + 0.5), 18, part[3])
            Gui:endContainer()
        end
        Gui:endContainer()
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    if Style.button("SELL AT COMMODITIES", 230, 34, Style.Button.Selected, 12) then open("Commodities") end
    if Style.button("CARGO HOLD", 230, 34, Style.Button.Plain, 12) then open("Cargo hold") end
    Gui:endContainer()
    Gui:endContainer()
end

---Draws the hold column, `width` wide.
---@param ctx DockedContext
---@param width number
function ShipOverviewHold.draw(ctx, width)
    local goods, used, capacity = Cache.get("overview.hold:" .. ctx.station.id, readGoods, ctx.rows)
    Style.beginPanel(width, nil)
    Style.panelHead("Cargo hold", string.format("%d %s", #goods, #goods == 1 and "good" or "goods"))
    fill(goods, used, capacity, width)
    if #goods == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 18)
        Style.placeholder("The hold is empty. Goods bought at Commodities and mined ore come here.", width - 2 * PAD)
        Gui:endContainer()
    else
        local nameW = width - 2 * PAD - GLYPH - UNITS_W - SHARE_W - BID_W - 4 * GAP
        -- The rows' columns, with their spacing as empty columns between.
        Style.columnHeads({
            { "", GLYPH + GAP }, { "Item", nameW }, { "", GAP }, { "Units", UNITS_W, AlignHorizontal.Right },
            { "", GAP }, { "Share of hold", SHARE_W }, { "", GAP }, { "Bid here", BID_W, AlignHorizontal.Right },
        }, PAD)
        for _, good in ipairs(goods) do goodRow(good, capacity, nameW) end
    end
    Style.fill()
    foot(goods)
    Style.endPanel()
end

---The goods in the hold as this column lists them (for the test).
---@param rows PlayerTradeRow[] the station's market
---@return ShipOverviewGood[] goods, number used, number capacity
ShipOverviewHold.goods = readGoods

return ShipOverviewHold
