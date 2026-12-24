-- The Global market screen of the docked station screens: one item across the system's markets. On
-- top, the commodity picker, the time range and the system's average price. Under it, the stations
-- that trade the item (the nearest first) with their distance, bid and ask (the best bid and the
-- cheapest ask marked), the change over a day, the balance of demand and supply and a button to plot a
-- course there (the autopilot flies it on undocking); beside them each station's mid price over the
-- range, and the best trade: where to buy, where to sell, the margin and what a run with the hold's
-- free room earns, with a course to either station. At the bottom the price map: each item of a group
-- at each station against the item's average; a click on a cell picks that item.
-- Data: `PlayerIntel:market` and `:stations`, and `PriceHistorySystem` for prices over time, through
-- the docked screens' cache (`DockedCache`; doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")
local Charts = require("UI.HmGui.Views.Gameplay.Docked.GlobalMarketCharts")
local Items = require("Shared.Registries.Items")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
local Reputation = require("Modules.Factions.Managers.Reputation")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")

local C = Style.Color
local F = Style.Font

local GlobalMarket = {}

local DAY = 24 * 3600
-- The time ranges the chart offers.
local RANGES = { { DAY, "24h" }, { 3 * DAY, "3d" }, { 7 * DAY, "7d" }, { 30 * DAY, "30d" } }
-- How many points the chart draws a line with, and a station row's day of prices.
local CHART_BUCKETS, DAY_BUCKETS = 72, 24

-- The layout: the gap between panels, the top bar's and the middle row's heights, the stations
-- panel's share of the width, the chart panel's height, a station row's height and how many fit.
local GAP, TOP_H, MID_H, STATIONS_SHARE, CHART_PANEL_H = 16, 60, 474, 0.52, 226
local ROW_H, STATION_ROWS = 40, 9
local PANEL_HEAD_H, PAD = 45, 20

-- What the player picked, kept while the game runs.
local chosen = { itemId = nil, range = DAY, group = nil }

---@class GlobalMarketStation
---@field station Entity
---@field name string
---@field owner string
---@field distance number
---@field here boolean The station the player is docked at
---@field refuses string|nil Why it turns the player away, nil when they may dock there
---@field bid number|nil
---@field ask number|nil
---@field demand integer
---@field supply integer
---@field mid number|nil Halfway between the bid and the ask, or the one there is
---@field change number|nil The mid's change over the last day, a fraction (a listed station's)
---@field day number[]|nil The mid over the last day (or since the history began), the oldest first (a
---listed station's)
---@field color Color Its line's colour

---@class GlobalMarketItem
---@field row PlayerMarketRow
---@field stations GlobalMarketStation[] The nearest first
---@field average number|nil The stations' mid prices' average

---@param price PlayerMarketPrice
---@return number|nil
local function midOf(price)
    if price.bid and price.ask then return (price.bid + price.ask) / 2 end
    return price.bid or price.ask
end

---The stations the player knows, by station id.
---@return table<integer, PlayerIntelStation>
local function knownStations()
    local byId = {}
    for _, s in ipairs(Cache.get("intel.stations", PlayerIntel.stations, PlayerIntel)) do byId[s.station.id] = s end
    return byId
end

---One item across the markets: each station's prices, the average, and for the stations listed
---(`STATION_ROWS`) their day of prices.
---@param row PlayerMarketRow
---@param here Entity|nil
---@return GlobalMarketItem
local function readItem(row, here)
    local known = knownStations()
    local stations, sum, count = {}, 0, 0
    for _, price in ipairs(row.prices) do
        local info = known[price.station.id]
        local mid = midOf(price)
        stations[#stations + 1] = {
            station = price.station, name = info and info.name or price.stationName,
            owner = info and info.owner or "", distance = info and info.distance or math.huge,
            here = here ~= nil and price.station == here, bid = price.bid, ask = price.ask,
            demand = price.demand, supply = price.supply, mid = mid,
            refuses = Reputation:refusal(price.station),
        }
        if mid then sum, count = sum + mid, count + 1 end
    end
    table.sort(stations, function(a, b)
        if a.here ~= b.here then return a.here end
        return a.distance < b.distance
    end)
    local daySpan = PriceHistory:span(DAY)
    for i, s in ipairs(stations) do
        s.color = Style.Series[(i - 1) % #Style.Series + 1]
        if i <= STATION_ROWS then
            local since = PriceHistory:priceSince(s.station.id, row.itemId, DAY)
            local day, read = {}, PriceHistory:read(s.station.id, row.itemId, daySpan, DAY_BUCKETS)
            for b = 1, DAY_BUCKETS do
                if read[b] then day[#day + 1] = read[b] end
            end
            s.day, s.change = day, (s.mid and since) and (s.mid - since) / since or nil
        end
    end
    return { row = row, stations = stations, average = count > 0 and sum / count or nil }
end

---The item groups in their definitions' order, without the virtual one (credits).
---@return string[]
local function groupNames()
    local names, seen = {}, {}
    for id = 1, Items:getItemCount() do
        local definition = Items:getDefinition(id)
        local group = definition and definition.group
        if group and group ~= "Virtual" and not seen[group] then
            seen[group] = true
            names[#names + 1] = group
        end
    end
    return names
end

---@param itemId integer
---@return string
local function groupOf(itemId)
    local definition = Items:getDefinition(itemId)
    return definition and definition.group or ""
end

---Picks the item the screen shows, and its group on the price map.
---@param itemId integer
function GlobalMarket.choose(itemId)
    chosen.itemId, chosen.group = itemId, groupOf(itemId)
end

---Plots the course to a station, which the autopilot flies once the ship undocks. There is one course
---at a time: it takes the place of another, and a second call for the same station clears it. No course
---is plotted to a station that turns the player away, since they couldn't dock there: the message says
---why, and a course already plotted stays.
---@param ctx DockedContext
---@param s GlobalMarketStation
function GlobalMarket.toggleCourse(ctx, s)
    if PlayerDockingSystem:getCourse() == s.station then
        PlayerDockingSystem:setCourse(nil)
        return ctx.notify("Course cleared: you fly the ship once you undock.")
    end
    local why = Reputation:refusal(s.station)
    if why then return ctx.notify(string.format("No course plotted. %s turns you away: %s.", s.name, why)) end
    PlayerDockingSystem:setCourse(s.station)
    ctx.notify(string.format("Course plotted to %s: the autopilot flies there once you undock.", s.name))
end

-- A course's button at a station that turns the player away: dim, but a click still tells why.
local REFUSED_LOOK = { text = C.Ink3, ground = C.Clear, hover = C.Raise, border = C.Line }

---How a course's button to a station shows: its look, and the state that picks its label or icon.
---@param s GlobalMarketStation
---@return DockedButtonLook look, "plotted"|"refused"|"open" state
local function courseState(s)
    if PlayerDockingSystem:getCourse() == s.station then return Style.Button.Selected, "plotted" end
    if s.refuses then return REFUSED_LOOK, "refused" end
    return Style.Button.Plain, "open"
end

------------------------------------------------------------------------------
-- The top bar

---The commodity picker, the range and the system's average price.
---@param rows PlayerMarketRow[]
---@param item GlobalMarketItem
local function drawTop(rows, item)
    Style.beginPanel(nil, TOP_H)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(22, 0)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("COMMODITY", 11, C.Ink3, F.Medium)
    local choices = {}
    for _, row in ipairs(rows) do choices[#choices + 1] = { row.itemId, row.name } end
    local picked = Look.picker("global.item", item.row.name, choices, 260)
    if picked then GlobalMarket.choose(picked) end
    local options = {}
    for _, range in ipairs(RANGES) do options[#options + 1] = { range[1], range[2] } end
    local range = Style.segmented(options, chosen.range, 48, 30)
    if range then chosen.range = range end
    Style.fill()
    Gui:beginVerticalContainer()
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.text("SYSTEM AVERAGE", 10, C.Ink3, F.Medium)
    if item.average then Style.money(item.average, 20, C.Ink) else Style.text("–", 20, C.Ink3, F.Number) end
    Gui:endContainer()
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The stations

local DISTANCE_W, TREND_W, COURSE_W = 92, 148, 56
local STATION_COLUMNS = { { "Station", nil }, { "Distance", DISTANCE_W, AlignHorizontal.Right },
    { "Bid", 76, AlignHorizontal.Right }, { "Ask", 76, AlignHorizontal.Right }, { "", 24 }, { "24h", TREND_W },
    { "Market", 92 }, { "Course", COURSE_W, AlignHorizontal.Right } }

---A price cell of a station's row: green when it is the best in the system.
---@param price number|nil
---@param best boolean
local function priceCell(price, best)
    Style.cell(price and Style.thousands(price) or "–", 76, 13, best and C.UpInk or (price and C.Ink or C.Ink3),
        F.Number, AlignHorizontal.Right)
end

---A station's row's first cell: its line's colour, its name and its owner.
---@param s GlobalMarketStation
local function drawStationName(s)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(9)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:circle(s.color, false)
    Gui:setFixedSize(9, 9)
    Gui:beginVerticalContainer()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Style.text(s.name, 13, s.here and C.Cyan or C.Ink, F.Medium)
    if s.here then Style.text("· docked", 11, C.Ink3, F.Regular) end
    Gui:endContainer()
    if s.owner ~= "" then Style.text(s.owner, 11, C.Ink3, F.Regular) end
    Gui:endContainer()
    Gui:endContainer()
end

---A station's row's cells after its prices: its day of prices with the change, and its demand against
---supply.
---@param s GlobalMarketStation
local function drawStationTrend(s)
    Style.gap(24, 0)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(TREND_W)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.sparkline(s.day, 70, 22)
    Style.changeChip(s.change)
    Gui:endContainer()
    local total = s.demand + s.supply
    Style.balanceBar(total > 0 and s.demand / total or nil, 92)
end

local COURSE_ICONS = { open = Style.Icon.Course, plotted = Style.Icon.Check, refused = Style.Icon.Ban }

---A station's row's last cell: the button that plots the course there, lit with a check while it is
---the one plotted and dim with a ban sign where the player is turned away; nothing for the station the
---player is at.
---@param ctx DockedContext
---@param s GlobalMarketStation
local function drawStationCourse(ctx, s)
    if s.here then return Style.gap(COURSE_W, 0) end
    local look, state = courseState(s)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(COURSE_W)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.fill()
    if Style.iconButton(COURSE_ICONS[state], 26, look) then GlobalMarket.toggleCourse(ctx, s) end
    Gui:endContainer()
end

---A station's row. Returns true when the row of the station the player is at was clicked.
---@param ctx DockedContext
---@param s GlobalMarketStation
---@param item GlobalMarketItem
---@return boolean
local function drawStation(ctx, s, item)
    local best = item.row
    Gui:beginStackContainer()
    Gui:setFixedHeight(ROW_H)
    local hover = s.here and Style.hover()
    Gui:setBackgroundColor(s.here and (hover and Style.Button.Selected.hover or C.HoloDim) or C.Clear)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    drawStationName(s)
    Style.cell(s.here and "here" or Style.distance(s.distance), DISTANCE_W, 13, C.Ink2, F.Number,
        AlignHorizontal.Right)
    priceCell(s.bid, best.bestBid ~= nil and s.bid == best.bestBid.bid)
    priceCell(s.ask, best.bestAsk ~= nil and s.ask == best.bestAsk.ask)
    drawStationTrend(s)
    drawStationCourse(ctx, s)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
    return hover and Style.pressed()
end

---Opens the item on the Commodities screen of the station the player is at.
---@param itemId integer
local function openOnCommodities(itemId)
    local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
    local Commodities = require("UI.HmGui.Views.Gameplay.Docked.Commodities")
    Commodities.choose(itemId)
    DockedScreen.show("Commodities")
end

---The stations panel: a row a station that trades the item, the nearest first, as many as fit.
---@param ctx DockedContext
---@param item GlobalMarketItem
---@param width number
local function drawStations(ctx, item, width)
    Style.beginPanel(width, nil)
    Style.panelHead("Stations", string.format("%s · %s", item.row.name, groupOf(item.row.itemId)))
    Style.columnHeads(STATION_COLUMNS)
    for i, s in ipairs(item.stations) do
        if i > STATION_ROWS then
            Gui:beginStackContainer()
            Gui:setPadding(16, 10)
            Style.placeholder(string.format("%d more stations trade it, farther away.", #item.stations - STATION_ROWS))
            Gui:endContainer()
            break
        end
        if drawStation(ctx, s, item) then openOnCommodities(item.row.itemId) end
    end
    Style.fill()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- Prices over time and the best trade

---The chart's lines: each listed station's mid price over `range`, and the span they cover.
---@param item GlobalMarketItem
---@param range number
---@return table[] lines, number span
local function readChart(item, range)
    local lines, span = {}, PriceHistory:span(range)
    for i = 1, math.min(#item.stations, STATION_ROWS) do
        local s = item.stations[i]
        local values = PriceHistory:read(s.station.id, item.row.itemId, span, CHART_BUCKETS)
        lines[i] = { values = values, color = s.color, name = s.name, thick = s.here }
    end
    return lines, span
end

---The chart panel: each listed station's mid price over the range.
---@param item GlobalMarketItem
---@param width number
---@param here Entity|nil
local function drawChart(item, width, here)
    local key = string.format("global.chart:%d:%d:%s", item.row.itemId, chosen.range, tostring(here and here.id))
    local lines, span = Cache.get(key, readChart, item, chosen.range)
    Style.beginPanel(nil, CHART_PANEL_H)
    Style.panelHead("Price by station", "mid price")
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 12)
    Charts.lines(lines, CHART_BUCKETS, span, width - 2 - 2 * PAD, CHART_PANEL_H - PANEL_HEAD_H - 2 - 24)
    Gui:endContainer()
    Style.endPanel()
end

---A figure of the best trade: a small label, the number and a note under it.
---@param label string
---@param add function adds the number
---@param note string
local function figure(label, add, note)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text(label:upper(), 10, C.Ink3, F.Medium)
    add()
    Style.text(note, 11, C.Ink3, F.Regular)
    Gui:endContainer()
end

-- What the best trade's buttons say, by the stop: at the station the player is at, with its look, and
-- elsewhere by the state of the course there (`courseState`).
local STOP_BUTTONS = {
    buy = { here = "Buy here", look = Style.Button.Primary, open = "Plot buy course",
        plotted = "Buy course plotted", refused = "Buy course refused" },
    sell = { here = "Sell here", look = Style.Button.Sell, open = "Plot sell course",
        plotted = "Sell course plotted", refused = "Sell course refused" },
}

---The button of one stop of the best trade: it opens Commodities at the station the player is at, and
---plots (or clears) the course to any other.
---@param ctx DockedContext
---@param itemId integer
---@param s GlobalMarketStation
---@param labels table one of `STOP_BUTTONS`
local function drawStopButton(ctx, itemId, s, labels)
    if s.here then
        if Style.button(labels.here, 130, 26, labels.look, 12) then openOnCommodities(itemId) end
        return
    end
    local look, state = courseState(s)
    if Style.button(labels[state], 130, 26, look, 12) then GlobalMarket.toggleCourse(ctx, s) end
end

---The best trade's two buttons, one over the other: the buying station's first, or the selling
---station's when the ship already carries the item.
---@param ctx DockedContext
---@param itemId integer
---@param buy GlobalMarketStation
---@param sell GlobalMarketStation
local function drawStopButtons(ctx, itemId, buy, sell)
    local carried = PlayerManager:cargo()[itemId] ~= nil
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    if carried then drawStopButton(ctx, itemId, sell, STOP_BUTTONS.sell) end
    drawStopButton(ctx, itemId, buy, STOP_BUTTONS.buy)
    if not carried then drawStopButton(ctx, itemId, sell, STOP_BUTTONS.sell) end
    Gui:endContainer()
end

---Where to buy and where to sell the item, what the margin is and what a run with the hold's free
---room earns, with the buttons to go to either station.
---@param ctx DockedContext
---@param item GlobalMarketItem
---@param buy GlobalMarketStation
---@param sell GlobalMarketStation
local function drawTradeFigures(ctx, item, buy, sell)
    local margin = sell.bid - buy.ask
    local units = PlayerTrade:roomFor(item.row.itemId)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(26)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    figure("Buy at", function() Style.text(Style.thousands(buy.ask), 18, C.Ink, F.Number) end, buy.name)
    figure("Sell at", function() Style.text(Style.thousands(sell.bid), 18, C.Ink, F.Number) end, sell.name)
    figure("Margin / unit", function() Style.text(Style.thousands(margin), 18, C.UpInk, F.Number) end,
        string.format("%.1f%%", margin / buy.ask * 100))
    figure("Per hold run", function()
        if units > 0 then Style.money(margin * units, 18, C.Ink) else Style.text("–", 18, C.Ink3, F.Number) end
    end, units > 0 and string.format("%s units, before tax", Style.thousands(units)) or "no room in the hold")
    Style.fill()
    drawStopButtons(ctx, item.row.itemId, buy, sell)
    Gui:endContainer()
end

---The best trade: the station with the cheapest ask and the one with the best bid, or nil when
---selling at the one doesn't beat buying at the other.
---@param item GlobalMarketItem
---@return GlobalMarketStation|nil buy, GlobalMarketStation|nil sell
local function bestTrade(item)
    local buy, sell
    for _, s in ipairs(item.stations) do
        if s.ask and (not buy or s.ask < buy.ask) then buy = s end
        if s.bid and (not sell or s.bid > sell.bid) then sell = s end
    end
    if buy and sell and buy ~= sell and sell.bid > buy.ask then return buy, sell end
    return nil, nil
end

---The best trade of a market row's item, seen from the station `here`.
---@param row PlayerMarketRow
---@param here Entity|nil
---@return GlobalMarketStation|nil buy, GlobalMarketStation|nil sell
function GlobalMarket.tradeOf(row, here)
    return bestTrade(readItem(row, here))
end

---The best trade panel: its figures and its route along the stations.
---@param ctx DockedContext
---@param item GlobalMarketItem
---@param width number
local function drawTrade(ctx, item, width)
    local buy, sell = bestTrade(item)
    Style.beginPanel(nil, nil)
    Style.panelHead("Best trade", item.row.name .. " · with your free hold space")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 10)
    Gui:setSpacing(6)
    if buy and sell then
        drawTradeFigures(ctx, item, buy, sell)
    else
        Style.placeholder(string.format("No profitable route for %s right now: the best bid is below the lowest ask.",
            item.row.name), width - 2 - 2 * PAD)
    end
    local stops = {}
    for _, s in ipairs(item.stations) do
        local role = Charts.Role.None
        if s == buy then role = Charts.Role.Buy elseif s == sell then role = Charts.Role.Sell end
        stops[#stops + 1] = { name = s.name, here = s.here, role = role }
    end
    Charts.route(stops, width - 2 - 2 * PAD)
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------
-- The price map

---The price map's table for a group: its items any market trades, the stations as columns (the
---nearest first, as many as fit `width`), each cell the station's mid price.
---@param rows PlayerMarketRow[]
---@param group string
---@param width number
---@param here Entity|nil
---@return GlobalMarketMapRow[], GlobalMarketMapColumn[]
local function readMap(rows, group, width, here)
    local stations = Cache.get("intel.stations", PlayerIntel.stations, PlayerIntel)
    local fit = math.max(1, math.floor((width - Charts.NAME_COL - Charts.AVERAGE_COL) / Charts.MIN_COLUMN))
    local columns, index = {}, {}
    for i = 1, math.min(fit, #stations) do
        columns[i] = { name = stations[i].name, here = stations[i].station == here }
        index[stations[i].station.id] = i
    end
    local mapRows = {}
    for _, row in ipairs(rows) do
        if groupOf(row.itemId) == group then
            local prices, sum, count = {}, 0, 0
            for _, price in ipairs(row.prices) do
                local mid = midOf(price)
                if mid then
                    sum, count = sum + mid, count + 1
                    local i = index[price.station.id]
                    if i then prices[i] = mid end
                end
            end
            mapRows[#mapRows + 1] = { itemId = row.itemId, name = row.name, prices = prices,
                average = count > 0 and sum / count or nil }
        end
    end
    return mapRows, columns
end

---The price map panel: the group tabs and the map. Returns the item clicked, if any.
---@param rows PlayerMarketRow[]
---@param width number
---@param here Entity|nil
---@return integer|nil
local function drawPriceMap(rows, width, here)
    local traded = {}
    for _, row in ipairs(rows) do traded[groupOf(row.itemId)] = true end
    local options = {}
    for _, group in ipairs(groupNames()) do
        if traded[group] then options[#options + 1] = { group, group } end
    end
    Style.beginPanel(nil, nil)
    Style.panelHead("Price map", "each station against the system's average", function()
        local picked = Style.segmented(options, chosen.group, nil, 26)
        if picked then chosen.group = picked end
    end)
    local inner = width - 2 - 2 * PAD
    local mapRows, columns = Cache.get("global.map:" .. chosen.group .. ":" .. tostring(here and here.id),
        readMap, rows, chosen.group, inner, here)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 8)
    local clicked = Charts.priceMap(mapRows, columns, chosen.itemId, inner)
    Gui:endContainer()
    Style.endPanel()
    return clicked
end

------------------------------------------------------------------------------

---Draws the Global market screen into the content area.
---@param ctx DockedContext
function GlobalMarket.draw(ctx)
    local rows = Cache.get("intel.market", PlayerIntel.market, PlayerIntel)
    local row = nil
    for _, r in ipairs(rows) do if r.itemId == chosen.itemId then row = r end end
    if not row and rows[1] then
        row = rows[1]
        GlobalMarket.choose(row.itemId)
    end
    if not row then
        Style.beginPanel(nil, nil)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Style.placeholder("No market in the system trades anything yet.")
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Style.endPanel()
        return
    end
    chosen.group = chosen.group or groupOf(row.itemId)
    local here = ctx.station
    local item = Cache.get("global.item:" .. row.itemId .. ":" .. tostring(here and here.id), readItem, row, here)
    local width = ctx.width - 4
    local stationsW = math.floor((width - GAP) * STATIONS_SHARE)
    local rightW = width - GAP - stationsW

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawTop(rows, item)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(MID_H)
    Gui:setSpacing(GAP)
    drawStations(ctx, item, stationsW)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawChart(item, rightW, here)
    drawTrade(ctx, item, rightW)
    Gui:endContainer()
    Gui:endContainer()
    local clicked = drawPriceMap(rows, width, here)
    if clicked then GlobalMarket.choose(clicked) end
    Gui:endContainer()
end

return GlobalMarket
