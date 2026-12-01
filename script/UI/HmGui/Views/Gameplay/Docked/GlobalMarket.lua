-- The Global market screen of the docked station screens: every item traded in the system, with
-- where it sells best (the highest bid) and where it buys cheapest (the lowest ask), the spread
-- between them and how many markets trade it; the row picked (the first at first) shows each market's bid, demand, ask and
-- supply for that item beside the table. Data: `PlayerIntel:market`, read again every
-- `REFRESH_FRAMES` draws (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")

local C = Style.Color
local F = Style.Font

local GlobalMarket = {}

local REFRESH_FRAMES = 30
local ROW_H = 36
local COLUMNS = { { "Item", nil }, { "Sells best at", 300 }, { "Buys cheapest at", 300 },
    { "Spread", 110, AlignHorizontal.Right }, { "Markets", 90, AlignHorizontal.Right } }
local DETAIL_COLUMNS = { { "Market", nil }, { "Bid", 80, AlignHorizontal.Right }, { "Demand", 80, AlignHorizontal.Right },
    { "Ask", 80, AlignHorizontal.Right }, { "Supply", 80, AlignHorizontal.Right } }

local cache = { rows = {}, left = 0 }
local chosenItem = nil

---"420 at Foundry 1", or a dash.
---@param price number|nil
---@param where string|nil
---@return string
local function at(price, where)
    if not price then return "-" end
    return string.format("%s at %s", Style.thousands(price), where)
end

---@param row PlayerMarketRow
local function drawRow(row)
    local selected = row.itemId == chosenItem
    Gui:beginStackContainer()
    Gui:setFixedHeight(ROW_H)
    local hover = Style.hover()
    Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(row.name, nil, 13, selected and C.Cyan or C.Ink, F.Medium)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.cell(at(row.bestBid and row.bestBid.bid, row.bestBid and row.bestBid.stationName), 300, 13, C.UpInk, F.Regular)
    Style.cell(at(row.bestAsk and row.bestAsk.ask, row.bestAsk and row.bestAsk.stationName), 300, 13, C.Ink2, F.Regular)
    local spread = row.spread
    Style.cell(spread and Style.signed(spread) or "-", 110, 13, spread and (spread > 0 and C.UpInk or C.DownInk) or C.Ink3,
        F.Number, AlignHorizontal.Right)
    Style.cell(tostring(#row.prices), 90, 13, C.Ink2, F.Number, AlignHorizontal.Right)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
    if hover and Style.pressed() then chosenItem = row.itemId end
end

---@param row PlayerMarketRow|nil
local function drawDetail(row)
    Style.beginPanel(520, nil)
    Style.panelHead(row and row.name or "Prices", row and "at each market" or nil)
    if not row then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("Pick an item to see each market's prices for it.", 14, C.Ink2, F.Regular, 460)
        Gui:endContainer()
    else
        Style.columnHeads(DETAIL_COLUMNS)
        for _, p in ipairs(row.prices) do
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(ROW_H)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(p.stationName, nil, 13, C.Ink, F.Regular)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Style.cell(p.bid and tostring(p.bid) or "-", 80, 13, p.bid and C.UpInk or C.Ink3, F.Number, AlignHorizontal.Right)
            Style.cell(tostring(p.demand), 80, 13, C.Ink2, F.Number, AlignHorizontal.Right)
            Style.cell(p.ask and tostring(p.ask) or "-", 80, 13, p.ask and C.Ink or C.Ink3, F.Number, AlignHorizontal.Right)
            Style.cell(tostring(p.supply), 80, 13, C.Ink2, F.Number, AlignHorizontal.Right)
            Gui:endContainer()
            Style.rule()
        end
    end
    Style.fill()
    Style.endPanel()
end

---Draws the Global market screen into the content area.
---@param ctx DockedContext
function GlobalMarket.draw(ctx)
    cache.left = cache.left - 1
    if cache.left <= 0 then cache.rows, cache.left = PlayerIntel:market(), REFRESH_FRAMES end
    local rows, chosen = cache.rows, nil
    for _, row in ipairs(rows) do
        if row.itemId == chosenItem then chosen = row end
    end
    -- The first item until one is picked.
    if not chosen and rows[1] then chosen, chosenItem = rows[1], rows[1].itemId end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("GLOBAL MARKET", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.beginPanel(nil, nil)
    Style.panelHead("Every market in the system", string.format("%d items", #rows))
    Style.columnHeads(COLUMNS)
    for _, row in ipairs(rows) do drawRow(row) end
    Style.fill()
    Style.endPanel()
    drawDetail(chosen)
    Gui:endContainer()
    Gui:endContainer()
end

return GlobalMarket
