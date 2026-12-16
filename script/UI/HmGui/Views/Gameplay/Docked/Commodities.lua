-- The commodity exchange of the docked station screens: the station's market by item group, one
-- item's prices, recent trades and order book, orders at a limit price, and the player's orders.
--
-- Laid out like the docked layouts' Commodities page: the groups the station trades on the left, the
-- group's items in a table with the player's orders under it, the chosen item's chart and order book
-- on the right with the order form beside the book. The market's data comes from `PlayerTrade`
-- (rows, detail, estimate), orders go through `PlayerTrade:place`/`cancel`; the screen keeps only what
-- the player chose.

local Items = require("Shared.Registries.Items")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local EntityName = require("Shared.Helpers.EntityName")

local C = Style.Color
local F = Style.Font

local Commodities = {}

-- What the player chose, kept while the game runs. `limit` nil: start from the best price.
local chosen = { group = nil, itemId = nil, side = "buy", quantity = 10, limit = nil, ttl = PlayerTrade.orderTtl }
-- What each of the player's orders had traded when last seen, by order id, to tell of new fills.
---@type table<integer, integer>
local seenFilled = {}
-- The orders already told of as expired, by order id.
---@type table<integer, boolean>
local toldExpired = {}
-- How many of the player's orders the orders panel lists, the newest first.
local ORDER_ROWS = 5

-- The columns' widths: the groups, the items table and the order form (the book takes the rest), and
-- the gap between panels.
local GROUPS_W, ITEMS_W, FORM_W, GAP = 212, 640, 420, 16

-- How many of the market's latest trades the table's lines and the chart show.
local LINE_TRADES = 30
local CHART_TRADES = 120
local VOLUME_BUCKETS = 40
-- The chart's height, its padding, its volume bars' height and the gap above them; the price line
-- takes the rest.
local CHART_H, CHART_PAD, VOLUME_H, VOLUME_GAP = 250, 10, 44, 6
local CHART_LINE_H = CHART_H - 2 * CHART_PAD - VOLUME_H - VOLUME_GAP

---The item groups in their definitions' order, without the virtual one (credits).
---@type string[]
local groupNames = nil

---@return string[]
local function groups()
    if groupNames then return groupNames end
    groupNames = {}
    local seen = {}
    for id = 1, Items:getItemCount() do
        local definition = Items:getDefinition(id)
        local group = definition and definition.group
        if group and group ~= "Virtual" and not seen[group] then
            seen[group] = true
            groupNames[#groupNames + 1] = group
        end
    end
    return groupNames
end

---The latest `count` trades' prices, the oldest first.
---@param history MarketTrade[]
---@param count integer
---@return number[]
local function latestPrices(history, count)
    local prices = {}
    for i = math.max(1, #history - count + 1), #history do prices[#prices + 1] = history[i].price end
    return prices
end

---The change over the latest trades, as a fraction; nil with fewer than two.
---@param history MarketTrade[]
---@param count integer
---@return number|nil
local function change(history, count)
    local n = #history
    if n < 2 then return nil end
    local first = history[math.max(1, n - count + 1)].price
    return first > 0 and (history[n].price - first) / first or nil
end

---Demand's share of demand and supply together; nil without either.
---@param row PlayerTradeRow
---@return number|nil
local function balance(row)
    local total = row.demand + row.totalSupply
    return total > 0 and row.demand / total or nil
end

---The market conditions as icons with their colours and names, in the docked layouts' order.
---@param conditions MarketConditions|nil
---@return { icon: string, color: Color, name: string }[]
local function conditionMarks(conditions)
    local marks = {}
    if not conditions then return marks end
    if conditions.lowSupply then marks[#marks + 1] = { icon = Style.Icon.Cube, color = C.Warn, name = "Low supply" } end
    if conditions.highDemand then marks[#marks + 1] = { icon = Style.Icon.AnglesUp, color = C.Warn, name = "High demand" } end
    if conditions.volatile then marks[#marks + 1] = { icon = Style.Icon.Bolt, color = C.Warn, name = "Volatile" } end
    if conditions.highSupply then marks[#marks + 1] = { icon = Style.Icon.Cubes, color = C.Holo, name = "High supply" } end
    if conditions.lowDemand then marks[#marks + 1] = { icon = Style.Icon.AnglesDown, color = C.Holo, name = "Low demand" } end
    return marks
end

---Keeps the chosen group and item on ones the market has: the first group with items, and its
---first item, when the chosen ones are gone.
---@param rows PlayerTradeRow[]
---@return table<string, PlayerTradeRow[]> byGroup
local function settleChoice(rows)
    local byGroup = {}
    for _, row in ipairs(rows) do
        byGroup[row.group] = byGroup[row.group] or {}
        table.insert(byGroup[row.group], row)
    end
    if not byGroup[chosen.group] then
        chosen.group = nil
        for _, group in ipairs(groups()) do
            if byGroup[group] then chosen.group = group break end
        end
    end
    local list = byGroup[chosen.group] or {}
    local found = false
    for _, row in ipairs(list) do found = found or row.itemId == chosen.itemId end
    if not found then chosen.itemId = list[1] and list[1].itemId or nil end
    return byGroup
end

------------------------------------------------------------------------------
-- Groups

---@param byGroup table<string, PlayerTradeRow[]>
local function drawGroups(byGroup)
    Style.beginPanel(GROUPS_W, nil)
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 14)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.text("COMMODITY", 15, C.Ink, F.Semibold)
    Style.text("EXCHANGE", 15, C.Ink, F.Semibold)
    Gui:endContainer()
    Style.rule(C.Line)
    Gui:beginVerticalContainer()
    Gui:setPadding(12, 12)
    Gui:setSpacing(2)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    for _, group in ipairs(groups()) do
        local list = byGroup[group]
        if list then
            local selected = group == chosen.group
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(32)
            Gui:setPadding(10, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local hover = Style.hover()
            Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.Raise or C.Clear))
            -- A dot for an item the market is short of, wants more of, or whose price swings.
            local alert = false
            for _, row in ipairs(list) do
                local c = row.conditions
                alert = alert or (c ~= nil and (c.lowSupply or c.highDemand or c.volatile))
            end
            Style.text(group, 13, selected and C.Cyan or C.Ink2, selected and F.Medium or F.Regular)
            if alert then
                Style.gap(6, 0)
                Style.text("•", 13, C.Warn, F.Semibold)
            end
            Style.fill()
            Style.text(tostring(#list), 11, C.Ink3, F.Number)
            Gui:endContainer()
            if hover and Style.pressed() then chosen.group, chosen.itemId, chosen.limit = group, nil, nil end
        end
    end
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The group's items

local TABLE_COLUMNS = {
    { "Commodity", 200 },
    { "Trades", 96 },
    { "Bid / Ask", 76, AlignHorizontal.Right },
    { "", 16 },
    { "Change", 86 },
    { "Market", nil },
}

---@param row PlayerTradeRow
local function drawItemRow(row)
    local selected = row.itemId == chosen.itemId
    Gui:beginStackContainer()
    Gui:setFixedHeight(52)
    local hover = Style.hover()
    Gui:setBackgroundColor(selected and C.HoloDim or (hover and C.PanelHi or C.Clear))
    if selected then
        Style.rect(3, nil, C.Holo)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)

    -- Name, with what the ship holds and a delivery contract under it.
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(200)
    Gui:setSpacing(3)
    Style.text(row.name, 14, C.Ink, F.Medium)
    if row.held > 0 or row.fee > 0 then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        if row.held > 0 then Style.text(string.format("%s in hold", Style.thousands(row.held)), 11, C.Cyan, F.Regular) end
        if row.fee > 0 then
            Style.icon(Style.Icon.Truck, 9, C.Warn)
            Style.text(string.format("+%s contract", Style.thousands(row.fee)), 11, C.Warn, F.Regular)
        end
        Gui:endContainer()
    end
    Gui:endContainer()

    Style.sparkline(latestPrices(row.history, LINE_TRADES), 80, 26)
    Style.gap(16, 0)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(76)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.text(row.bid and Style.thousands(row.bid) or "–", 13, C.UpInk, F.Number)
    Style.text(row.ask and Style.thousands(row.ask) or "–", 13, C.DownInk, F.Number)
    Gui:endContainer()
    Style.gap(16, 0)

    Gui:beginStackContainer()
    Gui:setFixedWidth(86)
    Style.changeChip(change(row.history, LINE_TRADES))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.balanceBar(balance(row), 64)
    for _, mark in ipairs(conditionMarks(row.conditions)) do Style.icon(mark.icon, 12, mark.color) end
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
    if hover and Style.pressed() and chosen.itemId ~= row.itemId then chosen.itemId, chosen.limit = row.itemId, nil end
end

---@param list PlayerTradeRow[]
---@param stationName string
local function drawItems(list, stationName)
    Style.beginPanel(nil, nil)
    Style.panelHead(chosen.group or "Commodities", stationName)
    Style.columnHeads(TABLE_COLUMNS)
    if #list == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(60)
        Style.text("This station trades nothing here.", 13, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
    for _, row in ipairs(list) do drawItemRow(row) end
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The player's orders

-- Each order state's chip: its text and colour.
local ORDER_STATUS = {
    open = { "PLACED", C.Ink2 },
    partial = { "PARTLY FILLED", C.Warn },
    filled = { "FILLED", C.UpInk },
    cancelled = { "CANCELLED", C.Ink3 },
    expired = { "EXPIRED", C.Ink3 },
    invalid = { "ENDED", C.Ink3 },
}

local ORDER_COLUMNS = {
    { "Type", 56 },
    { "Commodity", nil },
    { "Filled", 150 },
    { "Limit", 64, AlignHorizontal.Right },
    { "", 18 },
    { "Status", 122 },
    { "", 26 },
}

---@param record PlayerOrder
local function isOpen(record)
    return record.status == "open" or record.status == "partial"
end

---@param ctx DockedContext
---@param orders PlayerOrder[]
local function drawMyOrders(ctx, orders)
    local open, ended = 0, 0
    for _, record in ipairs(orders) do
        if isOpen(record) then open = open + 1 else ended = ended + 1 end
    end
    Style.beginPanel(nil, 248)
    Style.panelHead("My orders", string.format("%d open", open), function()
        if ended > 0 and Style.button("Clear ended", nil, 26, Style.Button.Plain, 12) then PlayerTrade:clearEnded() end
    end)
    Style.columnHeads(ORDER_COLUMNS, 20)
    if #orders == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(60)
        Style.placeholder("No orders yet.")
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
    for i = #orders, math.max(1, #orders - ORDER_ROWS + 1), -1 do
        local record = orders[i]
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(32)
        Gui:setPadding(20, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.cell(record.side:upper(), 56, 12, record.side == "buy" and C.UpInk or C.DownInk, F.Semibold)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(record.name, 13, C.Ink, F.Regular)
        if record.station.id ~= ctx.station.id then
            Style.text(string.format("at %s", EntityName.of(record.station, "another station")), 11, C.Ink3, F.Regular)
        end
        if isOpen(record) and record.expiresAt then
            -- Economy seconds left before what is left of it comes back.
            local left = math.max(0, record.expiresAt - MarketplaceSystem.time)
            local text = left >= 3600 and string.format("ends in %d h", math.ceil(left / 3600)) or string.format("ends in %d min", math.ceil(left / 60))
            Style.text(text, 11, C.Ink3, F.Regular)
        end
        Gui:endContainer()
        -- What has traded, as a bar and a count.
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(150)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:beginStackContainer()
        Gui:setFixedSize(64, 5)
        Style.rect(nil, nil, C.Line3)
        Style.rect(math.max(0, 64 * record.filled / math.max(1, record.quantity)), nil, C.Holo)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
        Gui:endContainer()
        Style.text(string.format("%s/%s", Style.thousands(record.filled), Style.thousands(record.quantity)), 12, C.Ink, F.Number)
        Gui:endContainer()
        Style.cell(Style.thousands(record.limit), 64, 12, C.Ink, F.Number, AlignHorizontal.Right)
        Style.gap(18, 0)
        local status = ORDER_STATUS[record.status] or ORDER_STATUS.invalid
        Gui:beginStackContainer()
        Gui:setFixedWidth(122)
        Style.chip(status[1], status[2], nil, nil, 11)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        Gui:beginStackContainer()
        Gui:setFixedWidth(26)
        if isOpen(record) then
            if Style.button("×", 24, 22, Style.Button.Plain, 13) and PlayerTrade:cancel(record) then
                seenFilled[record.id] = record.filled
                ctx.notify(string.format("Order cancelled: %s of %s %s %s", Style.thousands(record.filled),
                    Style.thousands(record.quantity), record.name, record.side == "buy" and "bought" or "sold"))
                ctx.refresh()
            end
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        end
        Gui:endContainer()
        Gui:endContainer()
        Style.rule()
    end
    Style.fill()
    Style.endPanel()
end

---Tells of what the player's orders traded since they were last seen, and of orders that expired.
---@param ctx DockedContext
---@param orders PlayerOrder[]
local function reportFills(ctx, orders)
    for _, record in ipairs(orders) do
        local seen = seenFilled[record.id]
        if seen == nil then
            seenFilled[record.id] = record.filled
        elseif record.filled > seen then
            seenFilled[record.id] = record.filled
            ctx.notify(string.format("Order filled: %s %s %s at %s", record.side == "buy" and "bought" or "sold",
                Style.thousands(record.filled - seen), record.name, Style.thousands(record.limit)))
        end
        if record.status == "expired" and not toldExpired[record.id] then
            toldExpired[record.id] = true
            ctx.notify(string.format("Order expired: %s of %s %s %s", Style.thousands(record.filled),
                Style.thousands(record.quantity), record.name, record.side == "buy" and "bought" or "sold"))
        end
    end
end

------------------------------------------------------------------------------
-- The chosen item

---A price chart of the latest trades: their prices as a line over the time they span, a dotted line
---at the last price, a dashed one at the start price, and the traded quantities as bars under it.
---@param history MarketTrade[]
---@param startPrice number
local function drawChart(history, startPrice)
    local first = math.max(1, #history - CHART_TRADES + 1)
    local n = #history - first + 1
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(CHART_H)
    Gui:setPadding(20, CHART_PAD)
    Gui:setSpacing(10)
    if n < 2 then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Style.placeholder(n == 1 and "One trade so far: no chart yet." or "No trades here yet.")
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Gui:endContainer()
        return
    end
    local t0, t1 = history[first].time, history[#history].time
    local span = math.max(t1 - t0, 1e-6)
    local low, high = startPrice, startPrice
    for i = first, #history do low, high = math.min(low, history[i].price), math.max(high, history[i].price) end
    local pad = math.max((high - low) * 0.12, 1)
    low, high = low - pad, high + pad
    local function x(t) return (t - t0) / span end
    local function y(p) return 0.04 + 0.92 * (high - p) / (high - low) end
    local last = history[#history].price
    local color = last >= history[first].price and C.Up or C.Down

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(VOLUME_GAP)
    -- The price line.
    Gui:beginStackContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setFixedHeight(CHART_LINE_H)
    for _, frac in ipairs({ 0.25, 0.5, 0.75 }) do
        Gui:line(C.Line3, 0, frac, 1, frac, false)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
    Gui:strokeBetween(C.Ink3, 0, y(startPrice), 1, y(startPrice), 0, 1)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setStrokeDash(6, 6, 0)
    Gui:strokeBetween(C.Ink2, 0, y(last), 1, y(last), 0, 1)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setStrokeDash(2, 4, 0)
    for i = first + 1, #history do
        Gui:strokeBetween(color, x(history[i - 1].time), y(history[i - 1].price), x(history[i].time), y(history[i].price), 0,
            1.8)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
    Gui:endContainer()
    -- The traded quantities, summed into equal stretches of time.
    local buckets, top = {}, 0
    for b = 1, VOLUME_BUCKETS do buckets[b] = 0 end
    for i = first, #history do
        local b = math.min(VOLUME_BUCKETS, 1 + math.floor(x(history[i].time) * VOLUME_BUCKETS))
        buckets[b] = buckets[b] + history[i].quantity
        top = math.max(top, buckets[b])
    end
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setFixedHeight(VOLUME_H)
    Gui:setSpacing(3)
    for b = 1, VOLUME_BUCKETS do
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        if buckets[b] > 0 then
            Style.rect(nil, math.max(2, VOLUME_H * buckets[b] / top), Color(C.Ink3.r, C.Ink3.g, C.Ink3.b, 0.45))
            Gui:setVerticalAlignment(AlignVertical.Bottom)
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()

    -- The price scale beside the line: the highest and lowest price, the start price, and the last
    -- price tagged at its height (moved clear of the start price's label when they meet).
    Gui:beginStackContainer()
    Gui:setFixedSize(64, CHART_LINE_H)
    Gui:setVerticalAlignment(AlignVertical.Top)
    local function at(top, add)
        add()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMarginTop(math.max(0, math.min(CHART_LINE_H - 18, top)))
    end
    local lastTop = y(last) * CHART_LINE_H - 10
    local startTop = y(startPrice) * CHART_LINE_H - 7
    if math.abs(startTop - lastTop) < 20 then startTop = lastTop + (startTop >= lastTop and 22 or -20) end
    at(0, function() Style.text(Style.thousands(high - pad), 11, C.Ink3, F.Number) end)
    at(CHART_LINE_H - 14, function() Style.text(Style.thousands(low + pad), 11, C.Ink3, F.Number) end)
    at(startTop, function() Style.text(string.format("start %s", Style.thousands(startPrice)), 11, C.Ink3, F.Number) end)
    at(lastTop, function()
        Gui:beginStackContainer()
        Gui:setPadding(5, 2)
        Gui:setBackgroundColor(color)
        Style.text(Style.thousands(last), 12, C.Void, F.Number)
        Gui:endContainer()
    end)
    Gui:endContainer()
    Gui:endContainer()
end

---@param row PlayerTradeRow
---@param detail PlayerTradeDetail
local function drawDetail(row, detail)
    Style.beginPanel(nil, 452)
    -- Name and price.
    Gui:beginHorizontalContainer()
    Gui:setPadding(22, 14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Top)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Style.text(row.name, 28, C.Ink, F.Regular)
    Style.text(string.format("%s  ·  mass %s a unit", detail.group, Style.thousands(detail.mass)), 12, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.fill()
    Gui:beginVerticalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    local last = row.history[#row.history]
    Style.money(last and last.price or (row.ask or row.bid or detail.startPrice), 28, C.Ink)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(string.format("Bid %s", row.bid and Style.thousands(row.bid) or "–"), 13, C.Ink2, F.Number)
    Style.text(string.format("Ask %s", row.ask and Style.thousands(row.ask) or "–"), 13, C.Ink2, F.Number)
    Style.changeChip(change(row.history, CHART_TRADES))
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
    -- Conditions, and the start price for reference.
    Gui:beginHorizontalContainer()
    Gui:setPadding(22, 2)
    Gui:setSpacing(8)
    Gui:setFixedHeight(30)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local marks = conditionMarks(row.conditions)
    for _, mark in ipairs(marks) do Style.chip(mark.name, mark.color, C.WarnDim, mark.icon) end
    if #marks == 0 then Style.text("Steady market", 12, C.Ink3, F.Regular) end
    Style.fill()
    -- What the player paid for what the ship carries, against the bid now.
    local paid = PlayerTrade:averagePaid(row.itemId)
    if paid then
        Style.text(string.format("You paid %s avg", Style.thousands(paid)), 12, C.Ink2, F.Regular)
        if row.bid then
            local ratio = (row.bid - paid) / paid
            Style.text(string.format("bid %s%s", ratio >= 0 and "+" or "-", Style.percent(ratio)), 12, ratio >= 0 and C.UpInk or C.DownInk, F.Number)
        end
        Style.gap(10, 0)
    end
    Style.text(string.format("Start price %s", Style.thousands(detail.startPrice)), 12, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.rule()
    -- Chart.
    local shown = math.min(#row.history, CHART_TRADES)
    Gui:beginHorizontalContainer()
    Gui:setPadding(22, 8)
    Gui:setSpacing(16)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Last trades", 12, C.Ink2, F.Medium)
    Style.text(string.format("%d shown", shown), 11, C.Ink3, F.Regular)
    Style.fill()
    Style.rect(14, 2, C.Ink2)
    Style.text("last price", 11, C.Ink3, F.Regular)
    Style.rect(14, 2, C.Ink3)
    Style.text("start price", 11, C.Ink3, F.Regular)
    Gui:endContainer()
    drawChart(row.history, detail.startPrice)
    Style.fill()
    Style.endPanel()
end

-- The width of the book's depth bars at the deepest point shown.
local DEPTH_W = 170

---Adds the book's rows of one side, each with a bar as long as the quantity from the best price to
---it. Clicking a row sets the order form to meet it: buy at an offer's price, sell at a request's.
---@param list PlayerTradeOrder[] in the order shown
---@param depths number[] the quantity from the best price to each row
---@param deepest number
---@param color Color the price's colour
---@param shade Color the depth bar's
---@param side "buy"|"sell" what meeting a row of this side is
---@param traderW number the trader column's width
local function drawBookRows(list, depths, deepest, color, shade, side, traderW)
    for i, order in ipairs(list) do
        Gui:beginStackContainer()
        Gui:setFixedHeight(24)
        local hover = Style.hover()
        Gui:setBackgroundColor(hover and C.PanelHi or C.Clear)
        Style.rect(DEPTH_W * depths[i] / math.max(deepest, 1), 22, shade)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setPadding(20, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:beginStackContainer()
        Gui:setFixedWidth(traderW)
        Gui:setVerticalAlignment(AlignVertical.Stretch)
        Gui:setClipping(true)
        local who = order.owner
        if order.own then who = "You" elseif order.station then who = order.owner .. " (station)" end
        Style.text(who, 13, order.own and C.Cyan or C.Ink, order.own and F.Medium or F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        Style.fill()
        Style.cell(Style.thousands(order.quantity), 80, 13, C.Ink, F.Number, AlignHorizontal.Right)
        Style.cell(Style.thousands(order.price), 70, 13, color, F.Number, AlignHorizontal.Right)
        Gui:endContainer()
        Gui:endContainer()
        if hover and Style.pressed() and not order.own then chosen.side, chosen.limit = side, order.price end
    end
end

local BOOK_ROWS = 6

---@param detail PlayerTradeDetail
---@param width number the panel's width
local function drawBook(detail, width)
    Style.beginPanel(nil, nil)
    -- The trader column takes what the panel has beside the amount and price (and its border and
    -- padding), less a few pixels' slack, so a long name is cut off instead of widening the panel
    -- past the window.
    local traderW = math.max(60, width - 2 - 2 * 20 - 80 - 70 - 8)
    Style.panelHead("Order book", detail.name)
    Style.columnHeads({ { "Trader", nil }, { "Amount", 80, AlignHorizontal.Right }, { "Price", 70, AlignHorizontal.Right } }, 20)
    -- Depth from the best price outwards; offers are shown the dearest first, so the best is next to
    -- the spread.
    local offers, offerDepths, requests, requestDepths = {}, {}, {}, {}
    local depth = 0
    for i = 1, math.min(BOOK_ROWS, #detail.asks) do
        depth = depth + detail.asks[i].quantity
        table.insert(offers, 1, detail.asks[i])
        table.insert(offerDepths, 1, depth)
    end
    local deepest = depth
    depth = 0
    for i = 1, math.min(BOOK_ROWS, #detail.bids) do
        depth = depth + detail.bids[i].quantity
        requests[i], requestDepths[i] = detail.bids[i], depth
    end
    deepest = math.max(deepest, depth)

    local function label(text)
        Gui:beginStackContainer()
        Gui:setFixedHeight(26)
        Gui:setPadding(20, 0)
        Style.text(text, 11, C.Ink3, F.Medium)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    label("OFFERS")
    if #offers == 0 then label("Nobody sells it here.") end
    drawBookRows(offers, offerDepths, deepest, C.DownInk, C.DownDim, "buy", traderW)
    -- The spread between the best bid and ask.
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Spread", 12, C.Ink3, F.Regular)
    Style.fill()
    local bestAsk, bestBid = detail.asks[1], detail.bids[1]
    if bestAsk and bestBid then
        local spread = bestAsk.price - bestBid.price
        Style.text(string.format("%s  ·  %s", Style.thousands(spread), Style.percent(spread / bestAsk.price)), 12, C.Ink2,
            F.Number)
    else
        Style.text("–", 12, C.Ink3, F.Number)
    end
    Gui:endContainer()
    label("REQUESTS")
    if #requests == 0 then label("Nobody buys it here.") end
    drawBookRows(requests, requestDepths, deepest, C.UpInk, C.UpDim, "sell", traderW)
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- Buying and selling

---A label and its value on a line of the order form.
---@param name string
---@param value string|function the value's text, or a function that adds it
---@param color Color|nil
local function formLine(name, value, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(25)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(name, 13, C.Ink2, F.Regular)
    Style.fill()
    if type(value) == "function" then value() else Style.text(value, 13, color or C.Ink, F.Number) end
    Gui:endContainer()
end

local CAP_TEXT = {
    credits = "You can't pay for more at this limit.",
    room = "Your hold has no room for more.",
    held = "You don't carry more of it.",
}

---A row of the order form: a label on the left, `add` adds the controls on the right.
---@param name string
---@param add function
local function formControls(name, add)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(34)
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(name, 13, C.Ink2, F.Regular)
    Style.fill()
    add()
    Gui:endContainer()
end

---A number in a field-like box.
---@param value number
---@param width number
local function valueBox(value, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 30)
    Gui:setBackgroundColor(C.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line)
    Style.text(Style.thousands(value), 15, C.Ink, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---@param ctx DockedContext
---@param row PlayerTradeRow
local function drawOrderForm(ctx, row)
    Style.beginPanel(FORM_W, nil)
    Style.panelHead("Create order", nil)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(20, 16)
    Gui:setSpacing(7)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

    Gui:beginHorizontalContainer()
    Gui:setSpacing(0)
    -- Each tab is half the form's inside (less its border and padding), less the tab's own border.
    local tabW = (FORM_W - 2 - 2 * 20) / 2 - 2
    for _, side in ipairs({ "buy", "sell" }) do
        if Style.button(side:upper(), tabW, 36, chosen.side == side and Style.Button.Selected or Style.Button.Plain, 14)
            and chosen.side ~= side then
            chosen.side, chosen.limit = side, nil
        end
    end
    Gui:endContainer()

    local buying = chosen.side == "buy"
    local limit = chosen.limit or PlayerTrade:startingLimit(ctx.station, row.itemId, chosen.side)
    if buying then
        formLine("Room in your hold", string.format("%s units", Style.thousands(PlayerTrade:roomFor(row.itemId))))
    else
        formLine("In your hold", string.format("%s units", Style.thousands(row.held)))
        if row.fee > 0 then formLine("Delivery contract", string.format("+%s a unit", Style.thousands(row.fee)), C.Warn) end
    end

    formControls("Quantity", function()
        local function step(title, delta)
            if Style.button(title, 36, 30, Style.Button.Plain, 12) then chosen.quantity = math.max(1, chosen.quantity + delta) end
        end
        step("−10", -10)
        step("−1", -1)
        valueBox(chosen.quantity, 62)
        step("+1", 1)
        step("+10", 10)
        if Style.button("Max", 44, 30, Style.Button.Plain, 12) then
            chosen.quantity = math.max(1, PlayerTrade:estimate(ctx.station, row.itemId, chosen.side, math.huge, limit).quantity)
        end
    end)
    formControls("Limit price", function()
        -- Steps of about 1% of the price, at least a credit.
        local stepSize = math.max(1, math.floor(limit * 0.01 + 0.5))
        if Style.button("−", 28, 30, Style.Button.Plain, 14) then chosen.limit = math.max(1, limit - stepSize) end
        valueBox(limit, 62)
        if Style.button("+", 28, 30, Style.Button.Plain, 14) then chosen.limit = limit + stepSize end
        Style.gap(4, 0)
        local mid = row.bid and row.ask and math.floor((row.bid + row.ask) / 2) or nil
        for _, preset in ipairs({ { "Bid", row.bid }, { "Mid", mid }, { "Ask", row.ask } }) do
            local price = preset[2]
            local look = Style.Button.Off
            if price then look = price == limit and Style.Button.Selected or Style.Button.Plain end
            if Style.button(preset[1], 38, 30, look, 12) and price then chosen.limit = price end
        end
    end)
    formControls("Cancel after", function()
        -- How long what doesn't fill at once waits in the book (BFett's tester: orders that time out).
        local options = {}
        for _, option in ipairs(PlayerTrade.orderTtls) do options[#options + 1] = { option[1], option[2] } end
        local picked = Style.segmented(options, chosen.ttl, nil, 30)
        if picked ~= nil then chosen.ttl = picked end
    end)
    Style.rule()

    -- What it comes to.
    local e = PlayerTrade:estimate(ctx.station, row.itemId, chosen.side, chosen.quantity, limit)
    local fills
    if e.quantity == 0 then
        fills = "nothing"
    elseif e.rest == 0 then
        fills = string.format("all %s at avg %s", Style.thousands(e.now), Style.thousands(e.nowValue / e.now))
    else
        fills = string.format("%s now  ·  %s rest in book", Style.thousands(e.now), Style.thousands(e.rest))
    end
    formLine("Fills now", fills, e.quantity < chosen.quantity and C.Warn or C.Ink)
    formLine("Est. total", function() Style.money(e.value, 13, C.Ink) end)
    formLine(string.format("Market tax %s%%", tostring(e.taxPercent)), function() Style.money(e.tax, 13, C.Ink2) end)
    if (e.standingPercent or 0) ~= 0 then
        local up = e.standingPercent > 0
        formLine(string.format("Standing %s %s%.1f %% (%s)", up and "markup" or "discount", up and "+" or "-",
            math.abs(e.standingPercent), e.standing or ""), function()
            Style.money(e.standingTax, 13, up and C.Warn or C.Ink2)
        end)
    end
    if e.fee > 0 then formLine("Contract fees", function() Style.money(e.fee, 13, C.Warn) end) end
    formLine("Account after", function()
        local after = PlayerManager:credits() + e.total
        Style.money(after, 13, after < PlayerManager:credits() and C.DownInk or C.UpInk)
    end)
    local note, warn
    if e.quantity < chosen.quantity then
        note, warn = CAP_TEXT[e.cap] or "Less than you asked for can trade.", true
    elseif e.rest > 0 then
        note = "Part of this order waits in the book until a trader meets your limit."
    else
        note = "This order fills right away."
    end
    Gui:beginStackContainer()
    Gui:setFixedHeight(20)
    Style.text(note, 12, warn and C.Warn or C.Ink3, F.Regular)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Style.fill()

    local q = e.quantity
    local title = string.format("%s %s", buying and "BUY" or "SELL", q > 0 and Style.thousands(q) or "")
    if Style.button(title, nil, 40, q > 0 and Style.Button.Primary or Style.Button.Off, 15) and q > 0 then
        local before = PlayerManager:credits()
        local record = PlayerTrade:place(ctx.station, row.itemId, chosen.side, q, limit, chosen.ttl)
        if record then
            seenFilled[record.id] = record.filled
            local verb = buying and "Bought" or "Sold"
            if record.filled == record.quantity then
                ctx.notify(string.format("%s %s %s for %s", verb, Style.thousands(record.filled), row.name,
                    Style.thousands(math.abs(PlayerManager:credits() - before))))
            elseif record.filled > 0 then
                ctx.notify(string.format("%s %s %s now; %s wait in the book at %s", verb, Style.thousands(record.filled),
                    row.name, Style.thousands(record.quantity - record.filled), Style.thousands(record.limit)))
            else
                ctx.notify(string.format("Order placed: %s %s wait in the book at %s", Style.thousands(record.quantity),
                    row.name, Style.thousands(record.limit)))
            end
            ctx.refresh()
        else
            ctx.notify("The order couldn't be placed: the market moved.")
        end
    end
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------

---@class DockedContext
---@field station Entity The station the player is docked at
---@field stationName string
---@field rows PlayerTradeRow[] Its market, refreshed a few times a second
---@field notify fun(text: string) Shows a short message
---@field refresh fun() Reads the market again now (after a trade)
---@field width number The content area's width in design pixels, at the scale the layout asks for

---Starts a new visit (a new docking): the order form starts again from the market's best price.
function Commodities.resetVisit()
    chosen.limit = nil
end

---Opens an item on the exchange: its group, with the item chosen in it.
---@param itemId integer
function Commodities.choose(itemId)
    local definition = Items:getDefinition(itemId)
    if not definition then return end
    chosen.group, chosen.itemId = definition.group, itemId
end

---Draws the exchange into the content area.
---@param ctx DockedContext
function Commodities.draw(ctx)
    local byGroup = settleChoice(ctx.rows)
    local list = byGroup[chosen.group] or {}
    local orders = PlayerTrade:orders()
    reportFills(ctx, orders)
    local row
    for _, r in ipairs(list) do if r.itemId == chosen.itemId then row = r end end

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawGroups(byGroup)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(ITEMS_W)
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawItems(list, ctx.stationName)
    drawMyOrders(ctx, orders)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if row then
        local detail = Cache.get("detail:" .. ctx.station.id .. ":" .. row.itemId, PlayerTrade.detail, PlayerTrade,
            ctx.station, row.itemId)
        drawDetail(row, detail)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setSpacing(GAP)
        drawBook(detail, ctx.width - GROUPS_W - ITEMS_W - FORM_W - 3 * GAP)
        drawOrderForm(ctx, row)
        Gui:endContainer()
    else
        Style.beginPanel(nil, nil)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Style.text("Choose a commodity.", 14, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Style.endPanel()
    end
    Gui:endContainer()
    Gui:endContainer()
end

return Commodities
