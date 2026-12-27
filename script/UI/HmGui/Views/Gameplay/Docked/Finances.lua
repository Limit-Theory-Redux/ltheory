-- The Finances screen of the docked station screens: two views under one tab strip. The Overview has
-- four tiles (the player's credits with the change this session, the goods in the hold at the best
-- bids known, what the open orders hold, and the net worth, their sum with the stations' money, with its
-- change over a week);
-- the net worth over the last 30 days; this period's income and expenses by category, each against
-- the period before, and the result; and the recent transactions, the newest first, with the player's
-- stations beside them, once they have one: what each holds and earns, and money moved in and out.
-- Project reports are `FinancesReports`.
-- Data: `PlayerFinancesSystem` (doc/script/player.md), through the docked screens' cache.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Text = require("UI.HmGui.Views.Gameplay.Docked.FinancesText")
local Reports = require("UI.HmGui.Views.Gameplay.Docked.FinancesReports")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerFinancesSystem = require("Modules.Player.Systems.PlayerFinancesSystem")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")

local C = Style.Color
local F = Style.Font

local Finances = {}

local DAY = 24 * 3600
-- The layout: the gap between panels, the tabs', tiles' and middle row's heights, and the net worth
-- panel's share of the width.
local GAP, TABS_H, TILE_H, MID_H, WORTH_SHARE = 16, 30, 96, 372, 0.58
-- The panels' inner padding, and a panel head's height with its rule.
local PAD, HEAD_H = 20, 45
-- The net worth line: how far back it reaches, and in how many points it is drawn.
local WORTH_SPAN, WORTH_POINTS = 30 * DAY, 90
-- The net worth tile's change: over a week.
local CHANGE_SPAN = 7 * DAY
-- How many categories each side of the period lists (the rest as one), and how many transactions show.
local PERIOD_ROWS, MOVE_ROWS = 5, 9

-- The view shown: "overview" or "reports".
local view = "overview"

---A span of time in words: "12 min", "5 h", "3 days".
---@param seconds number
---@return string
local function duration(seconds)
    if seconds < 3600 then return string.format("%d min", math.max(1, math.floor(seconds / 60 + 0.5))) end
    if seconds < 2 * DAY then return string.format("%d h", math.floor(seconds / 3600 + 0.5)) end
    return string.format("%d days", math.floor(seconds / DAY + 0.5))
end

---A change as signed money's colour: green up, red down, dim for none.
---@param change number
---@return Color
local function changeColor(change)
    if change > 0 then return C.UpInk elseif change < 0 then return C.DownInk end
    return C.Ink3
end

---Adds a small widget at a place in the stack container being built, `x` and `y` in its pixels.
---@param add function adds the widget
---@param width number
---@param height number
---@param x number
---@param y number
local function placed(add, width, height, x, y)
    add()
    Gui:setFixedSize(width, height)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMarginEx(math.max(0, x), math.max(0, y), 0, 0)
end

------------------------------------------------------------------------------
-- The tabs and the tiles

local TABS = { { "overview", "OVERVIEW" }, { "reports", "PROJECT REPORTS" } }

---Shows one of the views: "overview" or "reports".
---@param name string
function Finances.show(name)
    view = name
end

---Shows the project reports, on a report (by `PlayerReportsSystem` id).
---@param reportId integer
function Finances.openReport(reportId)
    view = "reports"
    Reports.select(reportId)
end

---The screen's views, as tabs.
local function drawTabs()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(TABS_H)
    Gui:setSpacing(28)
    for _, tab in ipairs(TABS) do
        local active = view == tab[1]
        Gui:beginVerticalContainer()
        Gui:setSpacing(7)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        local hover = Style.hover()
        Style.text(tab[2], 13, active and C.Cyan or (hover and C.Ink or C.Ink2), F.Semibold)
        Style.rect(nil, 2, active and C.Holo or C.Clear)
        Gui:endContainer()
        if hover and not active and Style.clicked("tab") then view = tab[1] end
    end
    Gui:endContainer()
end

---A tile: a small label, an amount and a note under it.
---@param label string
---@param amount number
---@param note string
---@param noteColor Color|nil
local function tile(label, amount, note, noteColor)
    Style.beginPanel(nil, TILE_H)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(6)
    Style.text(label:upper(), 11, C.Ink3, F.Medium)
    Style.money(amount, 26, C.Ink)
    Style.text(note, 12, noteColor or C.Ink3, F.Regular)
    Gui:endContainer()
    Style.endPanel()
end

---The open orders tile's note: how many there are.
---@param count integer
---@return string
local function ordersNote(count)
    if count == 0 then return "no open orders" end
    return string.format("%d %s · reserved credits and goods", count, count == 1 and "order" or "orders")
end

---The net worth's change over a week (or since the book began, while it is younger), and its words.
---@param total number
---@return number change, string note
local function worthChange(total)
    local first = Cache.get("finances.worthLine:" .. CHANGE_SPAN, PlayerFinancesSystem.worthLine,
        PlayerFinancesSystem, CHANGE_SPAN)[1]
    if not first then return 0, "the book has just begun" end
    local change, over = total - first.worth, MarketplaceSystem:now() - first.at
    local span = over >= CHANGE_SPAN - PlayerFinancesSystem.hourlyS and "7 days" or duration(over)
    return change, string.format("%s over %s", Style.signed(change), span)
end

---The four tiles: credits, goods, open orders and net worth.
---@param worth PlayerWorth
local function drawTiles(worth)
    local session = worth.credits - (PlayerFinancesSystem.sessionCredits or worth.credits)
    local change, changeNote = worthChange(worth.total)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(GAP)
    tile("Credits", worth.credits, Style.signed(session) .. " this session", changeColor(session))
    tile("Goods in storage", worth.goods, "hold and warehouses · at the best bids known")
    tile("In open orders", worth.orders, ordersNote(worth.orderCount))
    tile("Net worth", worth.total, changeNote, changeColor(change))
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The net worth over time

-- The chart's margins: the worth scale on the left, the time scale under it.
local AXIS_W, TIME_H = 70, 22

---The points' worth in `n` even buckets of time from `from` to `to`: each the average of the points
---in it, or nil when it has none.
---@param points PlayerWorthPoint[]
---@param from number
---@param to number
---@param n integer
---@return (number|nil)[]
local function bucketed(points, from, to, n)
    local sums, counts = {}, {}
    for _, p in ipairs(points) do
        local b = math.max(1, math.min(n, math.floor((p.at - from) / math.max(1, to - from) * n) + 1))
        sums[b], counts[b] = (sums[b] or 0) + p.worth, (counts[b] or 0) + 1
    end
    local values = {}
    for b = 1, n do values[b] = counts[b] and sums[b] / counts[b] or nil end
    return values
end

---Draws the line, the area under it and the end dot, in the plot being built (`width` x `height`).
---@param values (number|nil)[]
---@param n integer
---@param y fun(worth: number): number the height, a fraction from the top
---@param width number
---@param height number
local function drawWorthLine(values, n, y, width, height)
    local function x(i) return n > 1 and (i - 1) / (n - 1) or 1 end
    local area = Color(C.Holo.r, C.Holo.g, C.Holo.b, 0.14)
    local lastI = nil
    for i = 1, n do
        local a, b = values[i - 1], values[i]
        if a and b then
            Gui:triangle(area, x(i - 1), y(a), x(i), y(b), x(i), 1, false)
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
            Gui:triangle(area, x(i - 1), y(a), x(i), 1, x(i - 1), 1, false)
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
            Gui:strokeBetween(C.Holo, x(i - 1), y(a), x(i), y(b), 0, 2)
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        end
        if b then lastI = i end
    end
    if lastI then
        placed(function() Gui:circle(C.Cyan, false) end, 8, 8, x(lastI) * width - 4, y(values[lastI]) * height - 4)
    end
end

---Adds the net worth chart, `width` x `height` pixels: a worth scale, the line over `from`..`to`, and
---a time scale. With no samples yet it says so.
---@param points PlayerWorthPoint[]
---@param from number
---@param to number
---@param width number
---@param height number
local function worthChart(points, from, to, width, height)
    local values = bucketed(points, from, to, WORTH_POINTS)
    local low, high = math.huge, -math.huge
    for _, v in pairs(values) do low, high = math.min(low, v), math.max(high, v) end
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, height)
    if low > high then
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Style.placeholder("The line starts with the first sample, a minute into the game.")
        Gui:endContainer()
        return
    end
    local pad = high > low and (high - low) * 0.12 or math.max(1, math.abs(high) * 0.05)
    low, high = low - pad, high + pad
    local plotW, plotH = width - AXIS_W, height - TIME_H
    local function y(worth) return (high - worth) / (high - low) end
    local ticks = {}
    for k = 1, 4 do ticks[k] = low + (high - low) * (k - 0.5) / 4 end

    Gui:beginStackContainer()
    Gui:setFixedSize(AXIS_W, plotH)
    for _, worth in ipairs(ticks) do
        placed(function()
            Gui:beginStackContainer()
            Style.text(Style.thousands(worth), 11, C.Ink3, F.Number)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end, AXIS_W - 10, 14, 0, y(worth) * plotH - 7)
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(plotW, plotH)
    for _, worth in ipairs(ticks) do
        placed(function() Gui:rect() Gui:setBackgroundColor(C.Line3) end, plotW, 1, 0, y(worth) * plotH)
    end
    drawWorthLine(values, WORTH_POINTS, y, plotW, plotH)
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(plotW, TIME_H)
    -- A young book spans minutes: a time the tick before already shows isn't repeated.
    local shown
    for q = 0, 4 do
        local h = q == 0 and AlignHorizontal.Left or (q == 4 and AlignHorizontal.Right or AlignHorizontal.Center)
        local label = Style.when(from + (to - from) * q / 4, to - from > 2 * DAY)
        if label ~= shown then
            placed(function()
                Gui:beginStackContainer()
                Style.text(label, 11, C.Ink3, F.Number)
                Gui:setAlignment(h, AlignVertical.Bottom)
                Gui:endContainer()
            end, 100, TIME_H, math.min(plotW - 100, math.max(0, plotW * q / 4 - 50)), 0)
        end
        shown = label
    end
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

---The net worth panel: the line over the last 30 days, or since the book began while it is younger.
---@param width number
local function drawWorth(width)
    local now = MarketplaceSystem:now()
    local points = Cache.get("finances.worthLine:" .. WORTH_SPAN, PlayerFinancesSystem.worthLine,
        PlayerFinancesSystem, WORTH_SPAN)
    local from = points[1] and math.max(now - WORTH_SPAN, points[1].at) or now - WORTH_SPAN
    from = math.min(from, now - 10 * 60)
    Style.beginPanel(width, MID_H)
    Style.panelHead("Net worth", now - from >= WORTH_SPAN - DAY and "last 30 days" or "since the book began")
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 16)
    worthChart(points, from, now, width - 2 - 2 * PAD, MID_H - HEAD_H - 2 - 32)
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- This period

---@class FinancesPeriodRow
---@field name string
---@field now number This period's amount, signed
---@field last number The period before's, signed

---This period's and the one before's categories, split into income and expenses by this period's
---sign (the one before's for a category quiet now), the largest first; past `PERIOD_ROWS` a side
---the rest become one row.
---@return FinancesPeriodRow[] income, FinancesPeriodRow[] expenses, number result
local function readPeriod()
    local now, last = PlayerFinancesSystem:period(0), PlayerFinancesSystem:period(1)
    local income, expenses, result = {}, {}, 0
    local seen = {}
    for _, totals in ipairs({ now, last }) do
        for category in pairs(totals) do
            if not seen[category] then
                seen[category] = true
                local row = { name = Text.nameOf(category), now = now[category] or 0, last = last[category] or 0 }
                local side = (row.now ~= 0 and row.now or row.last) > 0 and income or expenses
                side[#side + 1] = row
                result = result + row.now
            end
        end
    end
    for _, side in ipairs({ income, expenses }) do
        table.sort(side, function(a, b) return math.abs(a.now) > math.abs(b.now) end)
        if #side > PERIOD_ROWS then
            local other = { name = "Other", now = 0, last = 0 }
            for i = #side, PERIOD_ROWS, -1 do
                other.now, other.last = other.now + side[i].now, other.last + side[i].last
                side[i] = nil
            end
            side[#side + 1] = other
        end
    end
    return income, expenses, result
end

-- A period row's name and amount columns.
local PERIOD_NAME_W, PERIOD_AMOUNT_W = 170, 96

---A category's row: its name, a bar of this period's amount with a tick at the period before's, and
---the amount.
---@param row FinancesPeriodRow
---@param scale number The amount a full bar is
---@param barW number
---@param color Color
local function periodRow(row, scale, barW, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(22)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(row.name, PERIOD_NAME_W, 13, C.Ink, F.Regular)
    Gui:beginStackContainer()
    Gui:setFixedSize(barW, 14)
    placed(function() Gui:rect() Gui:setBackgroundColor(C.Line3) end, barW, 6, 0, 4)
    local filled = math.floor(barW * math.min(1, math.abs(row.now) / scale))
    if filled > 0 then placed(function() Gui:rect() Gui:setBackgroundColor(color) end, filled, 6, 0, 4) end
    if row.last ~= 0 then
        local at = math.floor(barW * math.min(1, math.abs(row.last) / scale))
        placed(function() Gui:rect() Gui:setBackgroundColor(C.Ink2) end, 2, 14, math.min(barW - 2, at), 0)
    end
    Gui:endContainer()
    Style.cell(Style.signed(row.now), PERIOD_AMOUNT_W, 13, changeColor(row.now), F.Number, AlignHorizontal.Right)
    Gui:endContainer()
end

---A side of the period: its heading and its rows.
---@param title string
---@param rows FinancesPeriodRow[]
---@param scale number
---@param barW number
---@param color Color
local function periodSide(title, rows, scale, barW, color)
    Style.text(title, 11, C.Ink3, F.Medium)
    if #rows == 0 then Style.placeholder("None this period.", nil, 12) end
    for _, row in ipairs(rows) do periodRow(row, scale, barW, color) end
end

---The period panel: income and expenses by category, and the result.
---@param width number
local function drawPeriod(width)
    local income, expenses, result = Cache.get("finances.period", readPeriod)
    local scale = 1
    for _, side in ipairs({ income, expenses }) do
        for _, row in ipairs(side) do scale = math.max(scale, math.abs(row.now), math.abs(row.last)) end
    end
    local barW = width - 2 - 2 * PAD - PERIOD_NAME_W - PERIOD_AMOUNT_W
    Style.beginPanel(nil, MID_H)
    Style.panelHead("This period", string.format("the last %s · tick: the %s before",
        duration(PlayerFinancesSystem.periodS), duration(PlayerFinancesSystem.periodS)))
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 12)
    Gui:setSpacing(4)
    periodSide("INCOME", income, scale, barW, C.Up)
    Style.gap(0, 6)
    periodSide("EXPENSES", expenses, scale, barW, C.Down)
    Style.fill()
    Style.rule()
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(PERIOD_NAME_W + barW + PERIOD_AMOUNT_W, 30) -- its amount under the rows' amounts
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Result", 14, C.Ink, F.Medium)
    Style.fill()
    Style.text(Style.signed(result), 15, changeColor(result), F.Number)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.rect(2, 12, C.Ink2)
    Style.text("the period before", 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- Recent transactions

local MOVE_COLUMNS = { { "When", 150 }, { "Description", nil }, { "Amount", 160, AlignHorizontal.Right } }

---The transactions panel: the latest moves, the newest first.
local function drawMoves()
    local moves = PlayerFinancesSystem:moves()
    Style.beginPanel(nil, nil)
    Style.panelHead("Recent transactions")
    if #moves == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(PAD, 16)
        Style.placeholder("Nothing booked yet: trades, ships bought, fees and pay show here.")
        Gui:endContainer()
    else
        Style.columnHeads(MOVE_COLUMNS)
        for i = #moves, math.max(1, #moves - MOVE_ROWS + 1), -1 do
            local move = moves[i]
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(32)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(Style.when(move.at), 150, 12, C.Ink3, F.Number)
            Style.cell(Text.describe(move), nil, 13, C.Ink, F.Regular)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Style.cell(Style.signed(move.amount), 160, 13, changeColor(move.amount), F.Number, AlignHorizontal.Right)
            Gui:endContainer()
            Style.rule()
        end
    end
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The player's stations

-- The panel's width, a row's height, and what a button moves.
local STATIONS_W, STATION_H = 620, 58
local STATION_STEPS = { 1000, 10000 }

---Moves money in or out of a station and says so.
---@param ctx DockedContext
---@param row PlayerStationRow
---@param amount number
local function moveMoney(ctx, row, amount)
    local moved = PlayerStations.move(row.station, amount)
    if moved == 0 then
        ctx.notify(amount > 0 and "You have no credits to put in" or string.format("%s has no credits to take", row.name))
    elseif moved > 0 then
        ctx.notify(string.format("Put %s into %s", Style.thousands(moved), row.name))
    else
        ctx.notify(string.format("Took %s out of %s", Style.thousands(-moved), row.name))
    end
end

---A station's row: its name, what it earns or where it is, what it holds, and the buttons that move money.
---@param ctx DockedContext
---@param row PlayerStationRow
local function stationRow(ctx, row)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(STATION_H)
    Gui:setPadding(16, 0)
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Style.cutText(row.name, 14, C.Ink, F.Medium)
    local about = {}
    if row.where then about[1] = "in " .. row.where end
    if row.rate then about[#about + 1] = string.format("earns %s an hour", Style.thousands(math.floor(row.rate))) end
    Style.cutText(table.concat(about, ", "), 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.cell(Style.thousands(math.floor(row.credits)), 90, 14, C.Ink, F.Number, AlignHorizontal.Right)
    if row.station then
        Style.gap(4, 0)
        for i = #STATION_STEPS, 1, -1 do
            if Style.button("−" .. Style.thousands(STATION_STEPS[i]), 64, 28, Style.Button.Plain, 11) then
                moveMoney(ctx, row, -STATION_STEPS[i])
            end
        end
        for _, step in ipairs(STATION_STEPS) do
            if Style.button("+" .. Style.thousands(step), 64, 28, Style.Button.Plain, 11) then moveMoney(ctx, row, step) end
        end
    end
    Gui:endContainer()
    Style.rule()
end

---The stations panel: the player's stations and their money, those of other systems last.
---@param ctx DockedContext
---@param rows PlayerStationRow[]
local function drawStations(ctx, rows)
    Style.beginPanel(STATIONS_W, nil)
    Style.panelHead("Your stations", "out of its account and into it")
    local first, last = Style.beginList("finances-stations", #rows, STATION_H + 1)
    for i = first, last do stationRow(ctx, rows[i]) end
    Style.endList("finances-stations")
    Style.endPanel()
end

------------------------------------------------------------------------------

---Draws the Finances screen into the content area.
---@param ctx DockedContext
function Finances.draw(ctx)
    local width = ctx.width - 4
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawTabs()
    if view == "reports" then
        Reports.draw(ctx, width)
        Gui:endContainer()
        return
    end
    local worth = Cache.get("finances.worth", PlayerFinancesSystem.worth, PlayerFinancesSystem)
    local worthW = math.floor((width - GAP) * WORTH_SHARE)
    drawTiles(worth)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(MID_H)
    Gui:setSpacing(GAP)
    drawWorth(worthW)
    drawPeriod(width - GAP - worthW)
    Gui:endContainer()
    local stations = Cache.get("finances.stations", PlayerStations.rows)
    if #stations > 0 then
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setSpacing(GAP)
        drawStations(ctx, stations)
        drawMoves()
        Gui:endContainer()
    else
        drawMoves()
    end
    Gui:endContainer()
end

return Finances
