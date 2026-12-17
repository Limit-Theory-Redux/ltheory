-- The charts of the Global market screen, drawn from what the screen read: an item's price at each
-- market over time as lines with the markets' names at their ends, the best trade's route along the
-- markets, and the price map, each market's price of each item of a group against the system's
-- average as a coloured cell. Raw HmGui, as the docked screens' `Style`.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C = Style.Color
local F = Style.Font

local Charts = {}

local DAY = 24 * 3600

------------------------------------------------------------------------------
-- Price lines

-- The line chart's margins: the price scale on the left, the markets' names on the right, the time
-- scale under it; the room a name needs between line ends.
local AXIS_W, NAMES_W, TIME_H, NAME_H = 58, 132, 20, 14

---@class GlobalMarketLine
---@field values (number|nil)[] Prices in even buckets of time, the oldest first; nil: no sample (so
---its length is no count of the buckets)
---@field color Color
---@field name string
---@field thick boolean Drawn heavier (the station the player is at)

---How long ago a point of a chart spanning `span` seconds is: "now", "30s ago", "40m ago", "6h ago",
---"3d ago".
---@param seconds number
---@param span number
---@return string
local function ago(seconds, span)
    if seconds <= 0 then return "now" end
    if span <= 120 then return string.format("%ds ago", math.floor(seconds + 0.5)) end
    if span <= 2 * 3600 then return string.format("%dm ago", math.max(1, math.floor(seconds / 60 + 0.5))) end
    if span <= 2 * DAY then return string.format("%dh ago", math.floor(seconds / 3600 + 0.5)) end
    return string.format("%dd ago", math.floor(seconds / DAY + 0.5))
end

---The lowest and highest price of the lines, padded a little; nil when they have none.
---@param lines GlobalMarketLine[]
---@return number|nil low, number|nil high
local function priceRange(lines)
    local low, high = math.huge, -math.huge
    for _, line in ipairs(lines) do
        for _, v in pairs(line.values) do low, high = math.min(low, v), math.max(high, v) end
    end
    if low > high then return nil, nil end
    local pad = (high - low) * 0.08
    if pad == 0 then pad = math.max(1, high * 0.02) end
    return low - pad, high + pad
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

---A line's last point: its bucket and price, or nil without one.
---@param line GlobalMarketLine
---@param n integer
---@return integer|nil, number|nil
local function lastPoint(line, n)
    for i = n, 1, -1 do
        if line.values[i] then return i, line.values[i] end
    end
    return nil, nil
end

---Draws the lines' strokes and end dots in the plot, `width` x `height` pixels.
---@param lines GlobalMarketLine[]
---@param n integer the buckets
---@param y fun(price: number): number the price's height, a fraction from the top
---@param width number
---@param height number
local function drawStrokes(lines, n, y, width, height)
    local function x(i) return n > 1 and (i - 1) / (n - 1) or 1 end
    for _, line in ipairs(lines) do
        local thickness = line.thick and 2.4 or 1.6
        for i = 2, n do
            local a, b = line.values[i - 1], line.values[i]
            if a and b then
                Gui:strokeBetween(line.color, x(i - 1), y(a), x(i), y(b), 0, thickness)
                Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
            end
        end
        local i, v = lastPoint(line, n)
        if i then placed(function() Gui:circle(line.color, false) end, 8, 8, x(i) * width - 4, y(v) * height - 4) end
    end
end

---Draws the markets' names at their lines' ends, moved apart where they would overlap.
---@param lines GlobalMarketLine[]
---@param n integer
---@param y fun(price: number): number
---@param height number
local function drawNames(lines, n, y, height)
    local ends = {}
    for _, line in ipairs(lines) do
        local _, v = lastPoint(line, n)
        if v then ends[#ends + 1] = { line = line, y = y(v) * height - NAME_H / 2 } end
    end
    table.sort(ends, function(a, b) return a.y < b.y end)
    for i = 2, #ends do ends[i].y = math.max(ends[i].y, ends[i - 1].y + NAME_H) end
    local over = #ends > 0 and ends[#ends].y + NAME_H - height or 0
    for _, e in ipairs(ends) do
        local top = e.y - math.max(0, over)
        placed(function()
            Gui:beginStackContainer()
            Style.text(e.line.name, 11, e.line.color, F.Medium)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end, NAMES_W - 8, NAME_H, 8, top)
    end
end

---Adds a chart of prices over the last `span` seconds in `n` buckets, `width` x `height` pixels: a
---price scale, a line a market with its name at its end, and a time scale. With no prices yet it
---says so.
---@param lines GlobalMarketLine[]
---@param n integer the buckets each line's values are in
---@param span number
---@param width number
---@param height number
function Charts.lines(lines, n, span, width, height)
    local plotW, plotH = width - AXIS_W - NAMES_W, height - TIME_H
    local low, high = priceRange(lines)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, height)
    if not low or n == 0 then
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Style.placeholder("No prices yet: the chart fills as the markets trade.")
        Gui:endContainer()
        return
    end
    local function y(price) return (high - price) / (high - low) end

    -- The price scale, with a grid line at each price.
    local ticks = { high - (high - low) * 0.1, (high + low) / 2, low + (high - low) * 0.1 }
    Gui:beginStackContainer()
    Gui:setFixedSize(AXIS_W, plotH)
    for _, price in ipairs(ticks) do
        placed(function()
            Gui:beginStackContainer()
            Style.text(Style.thousands(price), 11, C.Ink3, F.Number)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end, AXIS_W - 8, 14, 0, y(price) * plotH - 7)
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(plotW, plotH)
    for _, price in ipairs(ticks) do
        placed(function() Gui:rect() Gui:setBackgroundColor(C.Line3) end, plotW, 1, 0, y(price) * plotH)
    end
    drawStrokes(lines, n, y, plotW, plotH)
    Gui:endContainer()
    -- The time scale: the range's start, quarters and now.
    Gui:beginStackContainer()
    Gui:setFixedSize(plotW, TIME_H)
    for q = 0, 4 do
        local h = q == 0 and AlignHorizontal.Left or (q == 4 and AlignHorizontal.Right or AlignHorizontal.Center)
        placed(function()
            Gui:beginStackContainer()
            Style.text(ago(span * (1 - q / 4), span), 11, C.Ink3, F.Number)
            Gui:setAlignment(h, AlignVertical.Bottom)
            Gui:endContainer()
        end, 80, TIME_H, math.min(plotW - 80, math.max(0, plotW * q / 4 - 40)), 0)
    end
    Gui:endContainer()
    Gui:endContainer()

    Gui:beginStackContainer()
    Gui:setFixedSize(NAMES_W, plotH)
    drawNames(lines, n, y, plotH)
    Gui:endContainer()
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The best trade's route

-- What the best trade does at a stop.
---@enum GlobalMarketRole
Charts.Role = { None = 0, Buy = 1, Sell = 2 }

-- A role's ring and label colours, and its label.
local ROLE_LOOK = {
    [Charts.Role.Buy] = { ring = C.Up, ink = C.UpInk, label = "BUY" },
    [Charts.Role.Sell] = { ring = C.Down, ink = C.DownInk, label = "SELL" },
}

---@class GlobalMarketStop
---@field name string
---@field here boolean The station the player is at
---@field role GlobalMarketRole

-- The route's height, where its line runs, and the widest a stop's name may be.
local ROUTE_H, ROUTE_Y, NAME_W = 92, 34, 120

---Draws the arc from the buying stop to the selling one, over the route's line.
---@param stops GlobalMarketStop[]
---@param x fun(i: integer): number a stop's place along the line, in pixels
---@param width number
local function drawArc(stops, x, width)
    local buy, sell
    for i, stop in ipairs(stops) do
        if stop.role == Charts.Role.Buy then buy = i elseif stop.role == Charts.Role.Sell then sell = i end
    end
    if not (buy and sell) or buy == sell then return end
    local arcY = (ROUTE_Y - 11) / ROUTE_H
    Gui:strokeBetween(C.Cyan, x(buy) / width, arcY, x(sell) / width, arcY, buy < sell and 110 or -110, 2)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
end

---Draws a stop at `cx` along the route: its node (ringed when the trade buys or sells there), its name
---at `labelY` in a slot `slotW` wide, and what the trade does there under it.
---@param stop GlobalMarketStop
---@param cx number
---@param labelY number
---@param slotW number
local function drawStop(stop, cx, labelY, slotW)
    local look = ROLE_LOOK[stop.role]
    if look then placed(function() Gui:annulus(look.ring, 2.5, false) end, 20, 20, cx - 10, ROUTE_Y - 10) end
    placed(function() Gui:circle(stop.here and C.Holo or C.Line2, false) end, 10, 10, cx - 5, ROUTE_Y - 5)
    placed(function()
        Gui:beginStackContainer()
        Style.text(stop.name, 11, stop.here and C.Cyan or C.Ink2, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
        Gui:endContainer()
    end, slotW, 14, cx - slotW / 2, labelY)
    if not look then return end
    placed(function()
        Gui:beginStackContainer()
        Style.text(look.label, 10, look.ink, F.Semibold)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
        Gui:endContainer()
    end, 40, 12, cx - 20, labelY + 13)
end

---Adds the stops on a line, `width` pixels wide: the buying stop ringed green, the selling one red,
---an arc from one to the other, and each stop's name under it (in two rows when they are many).
---@param stops GlobalMarketStop[] the stations, in order
---@param width number
function Charts.route(stops, width)
    local n = #stops
    local pad = math.min(NAME_W / 2, width / (2 * math.max(1, n)))
    local function x(i) return n > 1 and pad + (i - 1) * (width - 2 * pad) / (n - 1) or width / 2 end
    local slotW = math.min(NAME_W, n > 1 and (width - 2 * pad) / (n - 1) * (n > 5 and 2 or 1) or NAME_W)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, ROUTE_H)
    Gui:strokeBetween(C.Line2, x(1) / width, ROUTE_Y / ROUTE_H, x(n) / width, ROUTE_Y / ROUTE_H, 0, 1.5)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    drawArc(stops, x, width)
    for i, stop in ipairs(stops) do
        -- Many names take two rows, every other one lower.
        local row = (n > 5 and i % 2 == 0) and 1 or 0
        drawStop(stop, x(i), ROUTE_Y + 14 + row * 24, slotW)
    end
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The price map

---@class GlobalMarketMapRow
---@field itemId integer
---@field name string
---@field prices (number|nil)[] Its mid price at each column's station; nil: not traded there
---@field average number|nil The average over the stations that trade it

---@class GlobalMarketMapColumn
---@field name string
---@field here boolean

-- The price map's name and average columns, the narrowest a station's column may be, and its row height.
Charts.NAME_COL, Charts.AVERAGE_COL, Charts.MIN_COLUMN = 190, 76, 66
local NAME_COL, AVG_COL, CELL_H = Charts.NAME_COL, Charts.AVERAGE_COL, 28

-- The ramp from cheaper to pricier: blue, a dark grey at the average, orange; full at 22% off it.
local CHEAP, EVEN, PRICEY = { 57, 135, 229 }, { 43, 50, 59 }, { 217, 89, 38 }
local FULL_AT = 0.22

---The colour of a price `deviation` (a fraction) from the average.
---@param deviation number
---@return Color
local function heat(deviation)
    local t = math.max(-1, math.min(1, deviation / FULL_AT))
    local pole, a = t < 0 and CHEAP or PRICEY, math.abs(t) ^ 0.85
    local function mix(k) return (EVEN[k] + (pole[k] - EVEN[k]) * a) / 255 end
    return Color(mix(1), mix(2), mix(3), 1)
end

---A cell of the price map; returns true when it was clicked.
---@param price number|nil
---@param average number|nil
---@param width number
---@return boolean
local function drawCell(price, average, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width - 3, CELL_H - 3)
    if not price or not average then
        Style.text("–", 12, C.Ink3, F.Number)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        return false
    end
    local hover = Style.hover()
    Gui:setBackgroundColor(heat((price - average) / average))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(hover and C.Ink or C.Clear)
    Style.text(Style.thousands(price), 12, C.Ink, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.pressed()
end

---The price map's head: the column names, the station the player is at marked "docked".
---@param columns GlobalMarketMapColumn[]
---@param columnW number
local function drawMapHead(columns, columnW)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(36)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell("COMMODITY", NAME_COL, 11, C.Ink3, F.Medium)
    for _, column in ipairs(columns) do
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(columnW)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
        Style.text(column.name:upper(), 11, column.here and C.Cyan or C.Ink3, F.Medium)
        if column.here then Style.text("docked", 10, C.Ink3, F.Regular) end
        Gui:endContainer()
    end
    Style.cell("AVG", AVG_COL, 11, C.Ink3, F.Medium, AlignHorizontal.Right)
    Gui:endContainer()
end

---The ramp's legend: cheaper to pricier, and what a click does.
local function drawMapLegend()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(26)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Cheaper", 12, C.Ink3, F.Regular)
    Gui:beginHorizontalContainer()
    for k = -6, 6 do Style.rect(14, 8, heat(k / 6 * FULL_AT)) end
    Gui:endContainer()
    Style.text("Pricier", 12, C.Ink3, F.Regular)
    Style.fill()
    Style.text("Click a cell to chart it", 12, C.Ink3, F.Regular)
    Gui:endContainer()
end

---Adds the price map, `width` pixels wide: a row an item, a column a station, each cell the
---station's price coloured by how far it is from the item's average. Returns the item whose cell
---was clicked, if any.
---@param rows GlobalMarketMapRow[]
---@param columns GlobalMarketMapColumn[]
---@param chosenItem integer|nil
---@param width number
---@return integer|nil
function Charts.priceMap(rows, columns, chosenItem, width)
    local clicked = nil
    local columnW = math.floor((width - NAME_COL - AVG_COL) / math.max(1, #columns))
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(0)
    drawMapHead(columns, columnW)
    for _, row in ipairs(rows) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(CELL_H)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.cell(row.name, NAME_COL, 13, row.itemId == chosenItem and C.Cyan or C.Ink2, F.Regular)
        for i = 1, #columns do
            Gui:beginStackContainer()
            Gui:setFixedWidth(columnW)
            if drawCell(row.prices[i], row.average, columnW) then clicked = row.itemId end
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
        end
        local average = row.average and Style.thousands(row.average) or "–"
        Style.cell(average, AVG_COL, 12, C.Ink3, F.Number, AlignHorizontal.Right)
        Gui:endContainer()
    end
    if #rows == 0 then Style.placeholder("No market trades this group.") end
    drawMapLegend()
    Gui:endContainer()
    return clicked
end

return Charts
