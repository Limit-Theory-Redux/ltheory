local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Items, PlayerWallet, PlayerCargo = S.Items, S.PlayerWallet, S.PlayerCargo
local MarketSystem = S.MarketSystem
local PlayerFactories = S.PlayerFactories
local MarketEvents, PriceHistory, StolenGoods = S.MarketEvents, S.PriceHistory, S.StolenGoods
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped, truncate = StationFrame.grouped, StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local ScrollBar = require("UI.HmGui.Components.ScrollBar")
local game, stationKey, notify = S.game, S.stationKey, S.notify
local numberField = S.numberField
local buyNow, sellNow, placeOrder = S.buyNow, S.sellNow, S.placeOrder
local marketFill, ownerName = S.marketFill, S.ownerName
local ItemTiers = require("Shared.Definitions.ItemTiers")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local Factions = require("Modules.NPC.Factions")
local ShoppingList = require("Modules.Economy.Managers.ShoppingList")

local StationTabs = {}
------------------------------------------------------------------------------
-- MARKET

local ACTION_SIDES = { "buy", "sell" }
local TRADE_SIDES = { "sell", "buy" }

---@type ShoppingListSummary
local EMPTY_SHOP_REQ = {
    items = {},
    list = {},
    relevantRecipes = {},
    totalMissingTypes = 0,
}

---@class (exact) MarketQuoteView
---@field bid number|nil
---@field ask number|nil
---@field last number|nil

---@type MarketQuoteView
local EMPTY_QUOTE = {}

--- The broad kinds of goods, in the order the list shows them; each can be
--- switched off. Inside each, the goods are in sections (`sectionOf`).
local MARKET_KINDS = {
    { id = "ore", label = "Resources" },
    { id = "refined", label = "Refined" },
    { id = "equipment", label = "Equipment" },
    { id = "goods", label = "Goods" },
}
---@type table<string, integer>
local KIND_ORDER = {}
for i, k in ipairs(MARKET_KINDS) do KIND_ORDER[k.id] = i end

--- Where an item sits in the market's list: its broad kind and its section.
---@param item ItemDefinition
---@return string kind one of MARKET_KINDS' ids
---@return string section
local function sectionOf(item)
    local fit = ItemTiers.fittingOf(item)
    if fit then
        if fit.slot == "weapon" then
            return "equipment", (fit.tool and fit.tool.kind) and "Tools" or "Weapons"
        end
        return "equipment", "Modules"
    end
    local g = tostring(item.group or "Other")
    if g == "Ore" or g == "Raw Materials" or g == "Gases" then return "ore", g end
    if g == "Refined Materials" then return "refined", g end
    -- Fold non-fittable legacy equipment parts into Components instead of a random bucket.
    if g == "Module" or g == "Weapon" then return "goods", "Components" end
    return "goods", g
end

--- Short class tag for the market's Class column (Small / Mid / Large / Capital).
---@param item ItemDefinition
---@return string label, boolean isFit
local function fitClassLabel(item)
    local fit = ItemTiers.fittingOf(item)
    if not fit then return "", false end
    local raw = fit.slot == "weapon" and (fit.sizeClass or "S") or (fit.moduleClass or "S")
    return ItemTiers.classLabel(raw), true
end

local MIN_CHART_PLOT_H = 44
local CHART_FOOT_H = 22
local CHART_FOOT_GAP = 6
local MIN_CHART_H = MIN_CHART_PLOT_H + CHART_FOOT_H + CHART_FOOT_GAP

--- The price history of a good here: an area chart, a column a sample, with
--- the price scale on the left and the time along the foot; hovering a
--- column reads it out.
---@param W number
---@param H number
---@param samples (number|false)[]|nil oldest first; false where there was no price
---@param _at number|nil the time of the last sample
---@param color Color
---@return number|nil price the hovered sample's
---@return number|nil age seconds since it was taken
local function priceChart(W, H, samples, _at, color)
    local cfgH = Config.game.priceHistory
    local safeW = math.max(0, W)
    local safeH = math.max(0, H)
    local axisW, footH = 76, CHART_FOOT_H
    local chartW = math.max(0, safeW - axisW - 8)
    local chartH = safeH - footH - CHART_FOOT_GAP
    local list = samples or {}
    local n = #list
    local lo, hi = math.huge, -math.huge
    ---@type number|nil
    local latest = nil
    for i = 1, n do
        local v = list[i]
        if v then
            lo, hi = math.min(lo, v), math.max(hi, v)
            latest = v
        end
    end
    if lo > hi then
        if safeH >= 20 and safeW > 0 then
            Gui:beginStackContainer()
            Gui:setFixedSize(px(safeW), px(safeH))
            txt("No prices recorded yet: they are taken every minute.", F.BODY, safeH < 36 and 12 or 14, C.DIM)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
        else
            txt("No prices recorded yet.", F.BODY, 12, C.DIM)
        end
        return nil
    end
    if chartH < MIN_CHART_PLOT_H or chartW < 40 then
        txt(string.format("Low %s  ·  High %s  ·  Latest %s",
            StationFrame.credits(math.floor(lo + 0.5)),
            StationFrame.credits(math.floor(hi + 0.5)),
            StationFrame.credits(math.floor((latest or hi) + 0.5))),
            F.MONO, 12, C.SUB)
        return nil
    end
    -- Some room above and below, and never a flat line on the floor
    local span = math.max(hi - lo, hi * 0.1, 1)
    local bottom = math.max(0, lo - span * 0.25)
    local top = hi + span * 0.15
    local slots = cfgH.samples
    local colW = math.max(2, math.floor(chartW / slots))
    ---@type integer|nil
    local hovered = nil

    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(8))
    -- The scale
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(axisW), px(chartH))
    for i = 0, 3 do
        local v = top - (top - bottom) * i / 3
        Gui:beginStackContainer()
        Gui:setFixedSize(px(axisW), px(math.floor(chartH / 4)))
        txt(grouped(math.floor(v + 0.5)), F.MONO, 12, C.DIM)
        Gui:setAlignment(AlignHorizontal.Right, i == 3 and AlignVertical.Bottom or AlignVertical.Top)
        Gui:endContainer()
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setSpacing(px(CHART_FOOT_GAP))
    -- The columns, the newest at the right
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(chartW), px(chartH))
    Gui:setBackgroundColor(C.TILE)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.RULE)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(math.max(0, chartW - colW * n - 2)), px(1))
    Gui:endContainer()
    for i = 1, n do
        local v = list[i]
        Gui:beginVerticalContainer()
        Gui:setFixedSize(px(colW), px(chartH - 2))
        Gui:setChildrenAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
        local over = Gui:isMouseOver(FocusType.Mouse)
        if over then
            hovered = i
            Gui:setBackgroundColor(C.SELECT)
        end
        if v then
            local h = math.max(2, math.floor((chartH - 2) * (v - bottom) / (top - bottom)))
            local last = i == n
            -- The line: a bright cap; under it, the area
            Gui:beginStackContainer()
            Gui:setFixedSize(px(colW), px(2))
            Gui:setBackgroundColor((last or over) and C.TEXT or color)
            Gui:endContainer()
            Gui:beginStackContainer()
            Gui:setFixedSize(px(colW), px(math.max(0, h - 2)))
            Gui:setBackgroundColor(E.alpha(color, (last or over) and 0.45 or 0.22))
            Gui:endContainer()
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    -- The time along the foot
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(chartW), px(footH))
    local minutes = math.floor(slots * cfgH.interval / 60)
    for i, label in ipairs({ string.format("-%d min", minutes), string.format("-%d min", math.floor(minutes / 2)), "now" }) do
        Gui:beginStackContainer()
        Gui:setFixedSize(px(math.floor(chartW / 3)), px(footH))
        txt(label, F.MONO, 12, C.DIM)
        Gui:setAlignment(i == 1 and AlignHorizontal.Left or (i == 2 and AlignHorizontal.Center or AlignHorizontal.Right),
            AlignVertical.Center)
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
    local price = hovered and list[hovered]
    if price then
        return price, (n - hovered) * cfgH.interval
    end
    return nil
end

--- The history view: the chart and what moves the price here.
---@param _station Entity|nil
---@param item ItemDefinition|nil
---@param W number
---@param H number
local function historyPanel(_station, item, W, H)
    local g = game()
    local key = stationKey()
    StationFrame.panel(W, H)
    ---@type number[]|nil, number|nil
    local samples, at = nil, nil
    if item and key then samples, at = PriceHistory:get(key, item.id) end
    ---@type number, number, number|nil, number|nil
    local lo, hi, first, latest = math.huge, -math.huge, nil, nil
    if samples then
        for i = 1, #samples do
            local v = samples[i]
            if type(v) == "number" then
                lo, hi = math.min(lo, v), math.max(hi, v)
                first = first or v
                latest = v
            end
        end
    end
    local change = first and latest and first > 0 and (latest - first) / first or nil
    StationFrame.titleBar("PRICE HISTORY", item and item.displayName or nil, function()
        if latest then
            txt(string.format("LOW %s", StationFrame.credits(math.floor(lo + 0.5))), F.MONO, 13, C.SUB)
            txt(string.format("HIGH %s", StationFrame.credits(math.floor(hi + 0.5))), F.MONO, 13, C.SUB)
            txt(string.format("%+.1f%%", (change or 0) * 100), F.MONO, 13,
                (change or 0) > 0.005 and C.GAIN or ((change or 0) < -0.005 and C.WARN or C.SUB))
        end
    end)
    local events = item and MarketEvents:affecting(g.currentSystemId, item.id) or {}
    local padY = H < 140 and 6 or 12
    local gap = H < 140 and 4 or 10
    local innerH = math.max(0, H - 62 - padY * 2)
    local captionH = 16 + gap
    local eventHeadH = 16 + gap
    local eventCardH = 34 + gap
    local compactLineH = 16 + gap

    ---@type boolean
    local showFullChart
    local eventMode = "none"
    local shownEvents = 0
    ---@type number
    local chartAreaH

    if #events == 0 then
        showFullChart = (innerH - captionH) >= MIN_CHART_H
        chartAreaH = showFullChart and math.max(MIN_CHART_H, innerH - captionH) or innerH
    else
        local availForEventsWithChart = innerH - MIN_CHART_H - captionH
        if availForEventsWithChart >= eventHeadH + eventCardH then
            showFullChart = true
            if eventHeadH + #events * eventCardH <= availForEventsWithChart then
                eventMode = "cards"
                shownEvents = #events
                chartAreaH = math.max(MIN_CHART_H, innerH - captionH - (eventHeadH + shownEvents * eventCardH))
            elseif availForEventsWithChart >= eventHeadH + eventCardH + compactLineH then
                eventMode = "cards"
                shownEvents = math.floor((availForEventsWithChart - eventHeadH - compactLineH) / eventCardH)
                local eventsH = eventHeadH + shownEvents * eventCardH + compactLineH
                chartAreaH = math.max(MIN_CHART_H, innerH - captionH - eventsH)
            else
                eventMode = "compact"
                chartAreaH = math.max(MIN_CHART_H, innerH - captionH - compactLineH)
            end
        elseif (innerH - captionH - compactLineH) >= MIN_CHART_H then
            showFullChart = true
            eventMode = "compact"
            chartAreaH = math.max(MIN_CHART_H, innerH - captionH - compactLineH)
        else
            showFullChart = false
            chartAreaH = math.min(compactLineH, innerH)
            local remEvents = math.max(0, innerH - compactLineH)
            if remEvents >= eventHeadH + eventCardH then
                if eventHeadH + #events * eventCardH <= remEvents then
                    eventMode = "cards"
                    shownEvents = #events
                elseif remEvents >= eventHeadH + eventCardH + compactLineH then
                    eventMode = "cards"
                    shownEvents = math.floor((remEvents - eventHeadH - compactLineH) / eventCardH)
                else
                    eventMode = "compact"
                end
            else
                eventMode = "compact"
            end
        end
    end

    Gui:beginVerticalContainer()
    Gui:setPadding(px(16), px(padY))
    Gui:setSpacing(px(gap))
    local value, ago = priceChart(math.max(0, W - 32), chartAreaH, samples, at, C.ACCENT)
    if showFullChart then
        txt(value and string.format("%s  ·  %s", PlayerWallet.format(math.floor(value + 0.5)),
                ago == 0 and "the latest" or string.format("%d min ago", math.floor(ago / 60)))
            or "Point at the chart to read a price. Mid price between the best bid and ask, a sample a minute.",
            F.BODY, 12, value and C.TEXT or C.DIM)
    end
    if eventMode == "cards" and shownEvents > 0 then
        local now = g.simTime or 0
        txt("MARKET EVENTS", F.BODY_SEMI, 12, C.DIM)
        for i = 1, shownEvents do
            local e = events[i]
            local w = MarketEvents.weight(e, now)
            local f = 1 + (e.factor - 1) * w
            Gui:beginStackContainer()
            Gui:setFixedSize(px(math.max(0, W - 32)), px(34))
            local tone = e.factor > 1 and C.WARN or C.VALUE
            Gui:setBackgroundColor(E.alpha(tone, 0.08))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(tone)
            Gui:setPadding(px(10), 0)
            txt(string.format("%s  ·  %s", e.title, e.text), F.BODY_SEMI, 13, tone)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            local left = math.max(0, e.endsAt - now)
            txt(string.format("×%.2f now  ·  %d:%02d left", f, math.floor(left / 60), math.floor(left % 60)),
                F.MONO, 12, C.SUB)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end
        if shownEvents < #events then
            local extra = #events - shownEvents
            txt(string.format("+%d more market event%s", extra, extra == 1 and "" or "s"), F.BODY, 12, C.DIM)
        end
    elseif eventMode == "compact" and #events > 0 then
        local now = g.simTime or 0
        local e = events[1]
        local w = MarketEvents.weight(e, now)
        local f = 1 + (e.factor - 1) * w
        local left = math.max(0, e.endsAt - now)
        local tone = e.factor > 1 and C.WARN or C.VALUE
        local suffix = #events > 1 and string.format("  ·  +%d more", #events - 1) or ""
        txt(string.format("Event: %s (×%.2f · %d:%02d left)%s",
            e.title, f, math.floor(left / 60), math.floor(left % 60), suffix), F.BODY_SEMI, 12, tone)
    end
    Gui:endContainer()
    StationFrame.endPanel()
end

---@class (exact) MarketRow
---@field item ItemDefinition
---@field bid number|nil
---@field ask number|nil
---@field last number|nil
---@field kind string
---@field section string
---@field classLabel string
---@field isFit boolean
---@field searchHay string
---@field shopNeed? ShoppingListNeed|nil
---@field header? nil
---@field count? nil

---@class (exact) MarketHeaderLine
---@field header string
---@field count integer
---@field section? nil

---@class (exact) MarketTabCache
---@field station Entity|nil
---@field book OrderBookComponent|nil
---@field bookVersion integer
---@field baseRev integer
---@field rows MarketRow[]
---@field seen table<integer, boolean>
---@field byItemId table<integer, MarketRow>
---@field shopEmpty boolean
---@field shopKey string|nil
---@field shopListVersion integer
---@field shopStore StockComponent|nil
---@field shopStoreVersion integer
---@field shopHold StockComponent|nil
---@field shopHoldVersion integer
---@field shopRev integer
---@field shopReq ShoppingListSummary
---@field shownBaseRev integer
---@field shownShopRev integer
---@field shownQuery string
---@field shownKindsMask integer
---@field shownShoppingOnly boolean
---@field shownRev integer
---@field shown MarketRow[]
---@field showClass boolean
---@field linesShownRev integer
---@field collapsedSnap table<string, boolean>
---@field lines (MarketRow|MarketHeaderLine)[]
---@field playerOrdersStation Entity|nil
---@field playerOrdersBook OrderBookComponent|nil
---@field playerOrdersVersion integer
---@field playerOrders MarketOrder[]

---@type MarketTabCache
local marketCache = {
    station = nil,
    book = nil,
    bookVersion = -1,
    baseRev = 0,
    rows = {},
    seen = {},
    byItemId = {},
    shopEmpty = true,
    shopKey = nil,
    shopListVersion = -1,
    shopStore = nil,
    shopStoreVersion = -1,
    shopHold = nil,
    shopHoldVersion = -1,
    shopRev = 0,
    shopReq = EMPTY_SHOP_REQ,
    shownBaseRev = -1,
    shownShopRev = -1,
    shownQuery = "",
    shownKindsMask = -1,
    shownShoppingOnly = false,
    shownRev = 0,
    shown = {},
    showClass = false,
    linesShownRev = -1,
    collapsedSnap = {},
    lines = {},
    playerOrdersStation = nil,
    playerOrdersBook = nil,
    playerOrdersVersion = -1,
    playerOrders = {},
}

---@param a MarketRow
---@param b MarketRow
---@return boolean
local function compareMarketRows(a, b)
    if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
    if a.section ~= b.section then return a.section < b.section end
    return (a.item.displayName or "") < (b.item.displayName or "")
end

---@param kinds table<string, boolean>
---@return integer
local function computeKindsMask(kinds)
    return (kinds.ore and 1 or 0)
        + (kinds.refined and 2 or 0)
        + (kinds.equipment and 4 or 0)
        + (kinds.goods and 8 or 0)
end

---@param collapsed table<string, boolean>
---@param snap table<string, boolean>
---@return boolean
local function collapsedDiffers(collapsed, snap)
    for k, v in pairs(collapsed) do
        if (v == true) ~= (snap[k] == true) then return true end
    end
    for k, v in pairs(snap) do
        if (collapsed[k] == true) ~= (v == true) then return true end
    end
    return false
end

---@param collapsed table<string, boolean>
---@param snap table<string, boolean>
local function syncCollapsedSnap(collapsed, snap)
    for k in pairs(snap) do
        if not collapsed[k] then snap[k] = nil end
    end
    for k, v in pairs(collapsed) do
        if v then snap[k] = true end
    end
end

---@param cache MarketTabCache
---@param station Entity
---@param book OrderBookComponent
local function refreshBaseListing(cache, station, book)
    local bookVer = book.version or 0
    if cache.station == station and cache.book == book and cache.bookVersion == bookVer then
        return
    end
    ---@type MarketRow[]
    local rows = {}
    ---@type table<integer, boolean>
    local seen = {}
    ---@type table<integer, MarketRow>
    local byItemId = {}
    for _, itemId in ipairs(book:items()) do
        local def = Items:getDefinition(itemId)
        if def then
            local kind, section = sectionOf(def)
            local classLabel, isFit = fitClassLabel(def)
            local last = book:last(itemId)
            local searchHay = (tostring(def.displayName or "")
                .. " " .. tostring(section or "")
                .. " " .. tostring(classLabel or "")):lower()
            ---@type MarketRow
            local row = {
                item = def,
                bid = book:bid(itemId),
                ask = book:ask(itemId),
                last = last,
                kind = kind,
                section = section,
                classLabel = classLabel,
                isFit = isFit,
                searchHay = searchHay,
            }
            seen[itemId] = true
            byItemId[itemId] = row
            rows[#rows + 1] = row
        end
    end
    cache.station = station
    cache.book = book
    cache.bookVersion = bookVer
    cache.rows = rows
    cache.seen = seen
    cache.byItemId = byItemId
    cache.baseRev = cache.baseRev + 1
end

---@param cache MarketTabCache
---@param key string|nil
---@param store StockComponent|nil
---@param hold StockComponent|nil
---@return ShoppingListSummary shopReq, boolean hasShopList
local function refreshShopReq(cache, key, store, hold)
    if ShoppingList:isEmpty() then
        if not cache.shopEmpty then
            cache.shopEmpty = true
            cache.shopReq = EMPTY_SHOP_REQ
            cache.shopRev = cache.shopRev + 1
        end
        return cache.shopReq, false
    end
    local listVer = ShoppingList.version or 0
    local storeVer = store and store.version or 0
    local holdVer = hold and hold.version or 0
    if cache.shopEmpty
        or cache.shopKey ~= key
        or cache.shopListVersion ~= listVer
        or cache.shopStore ~= store
        or cache.shopStoreVersion ~= storeVer
        or cache.shopHold ~= hold
        or cache.shopHoldVersion ~= holdVer then
        cache.shopEmpty = false
        cache.shopKey = key
        cache.shopListVersion = listVer
        cache.shopStore = store
        cache.shopStoreVersion = storeVer
        cache.shopHold = hold
        cache.shopHoldVersion = holdVer
        cache.shopReq = ShoppingList:requirements(key)
        cache.shopRev = cache.shopRev + 1
    end
    return cache.shopReq, true
end

---@param cache MarketTabCache
---@param query string
---@param kinds table<string, boolean>
---@param shoppingOnly boolean
local function refreshShown(cache, query, kinds, shoppingOnly)
    local kindsMask = computeKindsMask(kinds)
    if cache.shownBaseRev == cache.baseRev
        and cache.shownShopRev == cache.shopRev
        and cache.shownQuery == query
        and cache.shownKindsMask == kindsMask
        and cache.shownShoppingOnly == shoppingOnly then
        return
    end
    local shopItems = cache.shopReq.items
    local rows = cache.rows
    ---@type MarketRow[]
    local shown = {}
    local showClass = false
    for i = 1, #rows do
        local row = rows[i]
        row.shopNeed = shopItems[row.item.id]
        local matchesSearch = query == "" or row.searchHay:find(query, 1, true) ~= nil
        local matchesShop = (not shoppingOnly) or (row.shopNeed ~= nil)
        if not kinds[row.kind] and matchesSearch and matchesShop then
            shown[#shown + 1] = row
            if row.isFit then showClass = true end
        end
    end
    -- Kind, then section, then name
    table.sort(shown, compareMarketRows)
    cache.shown = shown
    cache.showClass = showClass
    cache.shownBaseRev = cache.baseRev
    cache.shownShopRev = cache.shopRev
    cache.shownQuery = query
    cache.shownKindsMask = kindsMask
    cache.shownShoppingOnly = shoppingOnly
    cache.shownRev = cache.shownRev + 1
end

---@param cache MarketTabCache
---@param query string
---@param shoppingOnly boolean
---@param collapsed table<string, boolean>
local function refreshLines(cache, query, shoppingOnly, collapsed)
    if cache.linesShownRev == cache.shownRev and not collapsedDiffers(collapsed, cache.collapsedSnap) then
        return
    end
    local shown = cache.shown
    -- The list's lines: a header for each section (click to fold it), then its goods
    ---@type (MarketRow|MarketHeaderLine)[]
    local lines = {}
    ---@type table<string, integer>
    local counts = {}
    for i = 1, #shown do
        local sec = shown[i].section or ""
        counts[sec] = (counts[sec] or 0) + 1
    end
    local autoExpand = query ~= "" or shoppingOnly
    ---@type string|nil
    local lastSection = nil
    for i = 1, #shown do
        local row = shown[i]
        if row.section ~= lastSection then
            lastSection = row.section
            lines[#lines + 1] = { header = row.section, count = counts[row.section] }
        end
        -- Auto-expand sections while actively searching or filtering by build list
        if autoExpand or not collapsed[row.section] then lines[#lines + 1] = row end
    end
    syncCollapsedSnap(collapsed, cache.collapsedSnap)
    cache.lines = lines
    cache.linesShownRev = cache.shownRev
end

---@param cache MarketTabCache
---@param station Entity
---@param book OrderBookComponent
---@return MarketOrder[]
local function refreshPlayerOrders(cache, station, book)
    local bookVer = book.version or 0
    if cache.playerOrdersStation ~= station
        or cache.playerOrdersBook ~= book
        or cache.playerOrdersVersion ~= bookVer then
        cache.playerOrders = MarketSystem:playerOrders(station)
        cache.playerOrdersStation = station
        cache.playerOrdersBook = book
        cache.playerOrdersVersion = bookVer
    end
    return cache.playerOrders
end

---@param station Entity
---@param W number
---@param H number
function StationTabs.market(station, W, H)
    local st = state.market
    local key = stationKey()
    local store = key and PlayerFactories:hangar(key) or nil
    local hold = PlayerCargo:get()
    local book = MarketSystem:book(station)

    local shopReq, hasShopList = refreshShopReq(marketCache, key, store, hold)
    if not hasShopList then st.shoppingOnly = false end

    -- Everything traded here (what the market here doesn't trade isn't listed)
    refreshBaseListing(marketCache, station, book)
    local rows = marketCache.rows
    local seen = marketCache.seen

    st.kinds = st.kinds or {}         -- kind id -> true when switched off
    st.collapsed = st.collapsed or {} -- section -> true when folded
    local query = StationFrame.query("market")
    local shoppingOnly = st.shoppingOnly == true

    refreshShown(marketCache, query, st.kinds, shoppingOnly)
    refreshLines(marketCache, query, shoppingOnly, st.collapsed)
    local lines = marketCache.lines
    if not st.itemId or not seen[st.itemId] then st.itemId = rows[1] and rows[1].item.id or nil end

    local tradeW = math.min(560, math.floor(W * 0.34))
    local listW = W - tradeW - 64

    -- The goods
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(listW), px(H))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setPaddingEx(0, 0, 0, px(10))
    -- The kinds of goods: All, or any of them. With all shown, picking one
    -- shows it alone; switching the last one off shows all again.
    local allOn = true
    for _, k in ipairs(MARKET_KINDS) do
        if st.kinds[k.id] then allOn = false end
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(6))
    if button("All", { kind = allOn and "on" or nil, height = 28, size = 12, pad = 10 }) then
        st.kinds = {}
    end
    for _, k in ipairs(MARKET_KINDS) do
        local on = not st.kinds[k.id]
        if button(k.label, { kind = (on and not allOn) and "on" or nil, height = 28, size = 12, pad = 10 }) then
            if allOn then
                for _, other in ipairs(MARKET_KINDS) do st.kinds[other.id] = other.id ~= k.id or nil end
            else
                st.kinds[k.id] = on or nil
                local any = false
                for _, other in ipairs(MARKET_KINDS) do
                    if not st.kinds[other.id] then any = true end
                end
                if not any then st.kinds = {} end
            end
        end
    end
    if hasShopList then
        local slLabel = (st.shoppingOnly and "☑ " or "☐ ") .. string.format("BUILD LIST (%d)", shopReq.totalMissingTypes)
        if button(slLabel, { kind = st.shoppingOnly and "on" or nil, height = 28, size = 12, pad = 10 }) then
            st.shoppingOnly = not st.shoppingOnly
        end
    end
    Gui:endContainer()
    StationFrame.gap(16, 1)
    -- Text search box for filtering commodities, its hint inside it while empty
    StationFrame.search("market", 180, "Search goods")
    Gui:endContainer()
    local showClass = marketCache.showClass
    local CLASS_W = showClass and 72 or 0
    local COL = 96
    -- The name column is headed by the section at the top of the list (as it
    -- scrolled last frame): Ores, Modules, Weapons...
    ---@type UIStationColumnDef[]
    local cols = { { 0, st.topSection or "Commodity" } }
    if showClass then
        cols[#cols + 1] = { CLASS_W, "Class", RIGHT }
    end
    cols[#cols + 1] = { COL, "Buy at", RIGHT }
    cols[#cols + 1] = { COL, "Sell at", RIGHT }
    cols[#cols + 1] = { COL, "You have", RIGHT }
    cols[#cols + 1] = { COL, "Volume", RIGHT }
    local nameW = listW - 28 - CLASS_W - 4 * COL - (#cols - 1) * 16
    cols[1][1] = nameW
    StationFrame.columns(cols)
    local ROW_H, HEAD_H = 44, 32
    local listH = H - 40 - 30 - 30
    local first = StationFrame.list("market", #lines, math.max(1, math.floor(listH / ROW_H)), ROW_H)
    local top = lines[first]
    local topSection = top and (top.header or top.section) or nil
    st.topSection = topSection and (topSection:sub(1, 1):upper() .. topSection:sub(2)) or nil
    if #lines == 0 then
        if st.shoppingOnly then
            StationFrame.empty(listW, "No Build List items sold here",
                "Try another station or uncheck BUILD LIST.", "cargo")
        elseif query ~= "" then
            StationFrame.empty(listW, string.format("Nothing matches '%s'", query),
                "Try part of the name, or clear the search.", "info")
        elseif next(st.kinds) then
            StationFrame.empty(listW, "Nothing of these kinds", "Switch a kind of goods back on above.", "cargo")
        else
            StationFrame.empty(listW, "Nothing traded here", "This market has no goods on its books just now.", "cargo")
        end
    end
    -- As many lines as fit: headers are shorter than goods
    local used, last = 0, first - 1
    for i = first, #lines do
        local line = lines[i]
        local h = line.header and HEAD_H or ROW_H
        if used + h > listH then break end
        used, last = used + h, i
        local header = line.header
        if header then
            local collapsed = st.collapsed --[[@as table<string, boolean>]]
            local folded = collapsed[header]
            local keyed, enter = StationFrame.navSlot()
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setFixedHeight(px(HEAD_H))
            Gui:setPaddingEx(px(14), px(10), px(14), 0)
            local mouseOver = Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
            local hover = mouseOver or keyed
            if keyed then
                Gui:setBorderWidth(1)
                Gui:setBorderColor(C.ACCENT)
            end
            txt(string.format("%s  %s", folded and "+" or "-", header:upper()), F.BODY_SEMI, StationFrame.type.label,
                hover and C.TEXT or C.DIM)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            txt(tostring(line.count), F.MONO, StationFrame.type.mono, C.DIM)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
            rule(C.ROW_RULE)
            if enter or (mouseOver and Input:mouse():isPressed(MouseControl.Left)) then
                collapsed[header] = not folded or nil
            end
        else
            local row = line
            local need = row.shopNeed
            local subNote = nil
            if need then
                subNote = need.missing > 0
                    and string.format("★ BUILD LIST: NEED %s MORE (%s/%s)",
                        grouped(need.missing), grouped(need.have), grouped(need.needed))
                    or string.format("✓ BUILD LIST READY (%s/%s)", grouped(need.have), grouped(need.needed))
            end
            local _, click = StationFrame.row(ROW_H, st.itemId == row.item.id)
            StationFrame.itemTwoLine(nameW, row.item, subNote, showClass and 34 or 42)
            local have = (store and store:count(row.item.id) or 0) + hold:count(row.item.id)
            if showClass then
                cell(CLASS_W, row.isFit and (row.classLabel or "") or "", F.MONO, 12, C.VALUE, RIGHT)
            end
            cell(COL, row.ask and StationFrame.credits(row.ask) or "—", F.MONO, 13, C.TEXT, RIGHT)
            cell(COL, row.bid and StationFrame.credits(row.bid) or "—", F.MONO, 13, C.SUB, RIGHT)
            cell(COL, have > 0 and grouped(have) or "—", F.MONO, 13,
                need and (need.missing > 0 and C.WARN or C.GAIN) or (have > 0 and C.VALUE or C.DIM), RIGHT)
            local rowVol = row.item.volume ~= nil and row.item.volume or (row.item.mass or 0)
            cell(COL, StationFrame.volume(rowVol), F.MONO, 13, C.DIM, RIGHT)
            StationFrame.endRow()
            if click and st.itemId ~= row.item.id then st.itemId, st.price = row.item.id, nil end
        end
    end
    StationFrame.endList()
    StationFrame.more(#lines, last, 14)
    Gui:endContainer()

    -- A hairline between the list and the trade panel
    Gui:beginStackContainer()
    Gui:setFixedSize(1, px(H))
    Gui:setBackgroundColor(C.RULE)
    Gui:endContainer()

    local item = st.itemId and Items:getDefinition(st.itemId)
    local quote = item and marketCache.byItemId[item.id] or EMPTY_QUOTE
    local inH = item and store and store:count(item.id) or 0
    local inC = item and hold:count(item.id) or 0

    -- Trade
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(tradeW), px(H))
    Gui:setSpacing(px(12))
    if not item then
        StationFrame.label("Selected")
        txt("Pick something to trade.", F.BODY, 14, C.DIM)
        Gui:endContainer()
        return
    end
    local buying = st.side == "buy"
    local style = ItemTiers.styleOf(item)

    -- What: the name, the kind, what you hold; buy or sell on the right
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(px(6))
    StationFrame.label("Selected", C.ACCENT)
    ItemTooltip.link(item, { font = F.BODY_SEMI, size = px(26), maxChars = 26 })
    local itemVol = item.volume ~= nil and item.volume or (item.mass or 0)
    txt(string.format("%s  ·  %s per unit  ·  storage %s  ·  cargo %s", item.group or style.label,
        StationFrame.volume(itemVol), grouped(inH), grouped(inC)), F.BODY, 12, C.DIM)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setSpacing(px(6))
    for _, side in ipairs(ACTION_SIDES) do
        if button(side == "buy" and "Buy" or "Sell", { kind = st.side == side and "on" or nil, width = 72, height = 32,
                size = 13 }) and st.side ~= side then
            st.side, st.price = side, nil
        end
    end
    Gui:endContainer()
    Gui:endContainer()

    -- The prices: three cells on a hairline grid
    local cellW = math.floor((tradeW - 2) / 3)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(0)
    StationFrame.tile(cellW, "Buy at", quote.ask and StationFrame.credits(quote.ask) or "—", C.TEXT)
    StationFrame.tile(cellW, "Sell at", quote.bid and StationFrame.credits(quote.bid) or "—", C.TEXT)
    StationFrame.tile(cellW, "Last", quote.last and StationFrame.credits(quote.last) or "—", C.DIM)
    Gui:endContainer()

    -- The view: the order book, the price history, the item, your orders
    local mine = refreshPlayerOrders(marketCache, station, book)
    st.view = st.view or "book"
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local view = StationFrame.filters({ { id = "book", label = "Order book" }, { id = "history", label = "History" },
        { id = "details", label = "Details" }, { id = "mine", label = string.format("Your orders  %d", #mine) } }, st.view)
    if view then st.view = view end
    Gui:endContainer()
    -- On its own line: beside the tabs it ran into them on a narrow panel
    local news = MarketEvents:affecting(game().currentSystemId)
    if #news > 0 then
        txt(string.format("%d market event%s in this system", #news, #news == 1 and "" or "s"),
            F.BODY_SEMI, 12, C.ACCENT)
    end

    -- The view takes what the rest leaves: the header, prices and tabs
    -- above (~190), the steppers, totals and both buttons below (~470)
    local viewH = math.max(110, math.min(260, H - 680 - (#news > 0 and 28 or 0)
        - ((not buying and inC > 0) and 42 or 0)))
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(tradeW), px(viewH))
    Gui:setSpacing(px(6))
    if st.view == "history" then
        historyPanel(station, item, tradeW, viewH)
    elseif st.view == "details" then
        local about = ItemTiers.describe(item) or { stats = {} }
        if about.description and about.description ~= "" then
            StationFrame.para(tradeW, about.description, 13, C.SUB)
        end
        if about.badge then txt(string.format("%s  ·  %s", about.badge, about.origin or ""), F.BODY, 12, C.DIM) end
        local stats = about.stats or {}
        if #stats == 0 then txt("A trade good: no attributes of its own.", F.BODY, 13, C.DIM) end
        local colW = math.floor((tradeW - 24) / 2)
        for r = 0, math.min(5, math.ceil(#stats / 2) - 1) do
            Gui:beginHorizontalContainer()
            Gui:setSpacing(px(24))
            for k = 1, 2 do
                local stat = stats[r * 2 + k]
                Gui:beginStackContainer()
                Gui:setFixedSize(px(colW), px(22))
                if stat then
                    local labelW = math.floor(colW * 0.56)
                    local valW = colW - labelW - 8
                    txt(truncate(stat.label, labelW, F.BODY, 13), F.BODY, 13, C.SUB)
                    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                    local tone = stat.tone == "good" and C.GAIN or (stat.tone == "warn" and C.WARN or C.TEXT)
                    txt(truncate(tostring(stat.value), valW, F.MONO, 13), F.MONO, 13, tone)
                    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                end
                Gui:endContainer()
            end
            Gui:endContainer()
        end
        if about.ability then txt(about.ability, F.BODY_SEMI, 13, C.VALUE) end
    elseif st.view == "mine" then
        if #mine == 0 then
            txt("None standing. Place one below.", F.BODY, 13, C.DIM)
        else
            local mineRowH = 32
            local maxFit = math.max(1, math.floor((viewH - 24) / mineRowH))
            local fit = #mine > maxFit and math.max(1, math.floor((viewH - 54) / mineRowH)) or maxFit
            local barPad = #mine > fit and 20 or 0
            local sideW, unitsW, priceW, actW = 44, 66, 76, 80
            local itemW = math.max(80, tradeW - barPad - sideW - unitsW - priceW - actW - 4 * 10)
            Gui:beginHorizontalContainer()
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(px(10))
            cell(sideW, "SIDE", F.BODY_SEMI, StationFrame.type.label, C.DIM)
            cell(itemW, "ITEM", F.BODY_SEMI, StationFrame.type.label, C.DIM)
            cell(unitsW, "UNITS", F.BODY_SEMI, StationFrame.type.label, C.DIM, RIGHT)
            cell(priceW, "cr", F.BODY_SEMI, StationFrame.type.label, C.DIM, RIGHT)
            cell(actW, "", F.BODY_SEMI, StationFrame.type.label, C.DIM, RIGHT)
            Gui:endContainer()
            local mFirst, mLast = StationFrame.list("market_mine", #mine, fit, mineRowH, key)
            ---@type MarketOrder|nil
            local cancelOrder = nil
            for i = mFirst, mLast do
                local order = mine[i]
                local def = Items:getDefinition(order.itemId)
                Gui:beginHorizontalContainer()
                Gui:setFixedHeight(px(mineRowH))
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setSpacing(px(10))
                cell(sideW, order.side == "buy" and "Buy" or "Sell", F.BODY_SEMI, 13, order.side == "buy" and C.ACCENT or C.SUB)
                cell(itemW, truncate(def and def.displayName or "?", itemW, F.BODY, 13), F.BODY, 13, C.TEXT)
                cell(unitsW, grouped(order.units), F.MONO, 13, C.SUB, RIGHT)
                cell(priceW, PlayerWallet.formatNumber(order.price), F.MONO, 13, C.TEXT, RIGHT)
                if button("Cancel", { width = actW, height = 28, size = 12, pad = 8 }) and key then
                    cancelOrder = order
                end
                Gui:endContainer()
            end
            StationFrame.endList()
            StationFrame.more(#mine, mLast, 0)
            if cancelOrder and key then
                MarketSystem:cancel(station, key, cancelOrder)
                notify("Order canceled; the broker keeps the fee.")
            end
        end
    else
        -- Sellers and buyers side by side; clicking one trades against it at its price
        local colW = math.floor((tradeW - 24) / 2)
        local unitsW, priceW = 58, 66
        local fit = math.max(1, math.floor((viewH - 24) / 26))
        local bookResetKey = tostring(key or "") .. ":" .. tostring(item.id)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(24))
        for _, side in ipairs(TRADE_SIDES) do
            -- OrderBookComponent:insert already keeps asks ascending and bids descending.
            local orders = book:orders(side, item.id)
            local hasBar = #orders > fit
            local rowW = colW - (hasBar and 16 or 0)
            local ownerW = math.max(52, rowW - unitsW - priceW - 12)
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(colW))
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(px(rowW), px(22))
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(px(6))
            cell(ownerW, side == "sell" and "SELLERS" or "BUYERS", F.BODY_SEMI, StationFrame.type.label, C.DIM)
            cell(unitsW, "UNITS", F.BODY_SEMI, StationFrame.type.label, C.DIM, RIGHT)
            cell(priceW, "cr", F.BODY_SEMI, StationFrame.type.label, C.DIM, RIGHT)
            Gui:endContainer()
            if #orders == 0 then
                txt("None.", F.BODY, 13, C.DIM)
            else
                local bFirst, bLast = StationFrame.list("market_book_" .. side, #orders, fit, 26, bookResetKey)
                for i = bFirst, bLast do
                    local o = orders[i]
                    Gui:beginHorizontalContainer()
                    Gui:setFixedSize(px(rowW), px(26))
                    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                    Gui:setSpacing(px(6))
                    local hover = Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
                    if hover then Gui:setBackgroundColor(C.HOVER) end
                    cell(ownerW, truncate(ownerName(o), ownerW, F.BODY, 13), F.BODY, 13, o.owner == "player" and C.ACCENT or C.SUB)
                    cell(unitsW, grouped(o.units), F.MONO, 13, C.SUB, RIGHT)
                    cell(priceW, PlayerWallet.formatNumber(o.price), F.MONO, 13, C.TEXT, RIGHT)
                    Gui:endContainer()
                    if hover and Input:mouse():isPressed(MouseControl.Left) then
                        st.side = side == "sell" and "buy" or "sell"
                        st.price = o.price
                    end
                end
                StationFrame.endList()
            end
            Gui:endContainer()
        end
        Gui:endContainer()
    end
    Gui:endContainer()

    -- How many, at what (selling draws from both station storage and ship hold)
    local avail = inH + inC
    st.qty = math.max(1, math.min(st.qty or 1, buying and 1000000000 or math.max(1, avail)))
    local best = buying and (quote.ask or quote.bid or quote.last) or (quote.bid or quote.ask or quote.last)
    st.price = math.max(1, st.price or math.floor(best or item.startEquilibriumPrice or 10))
    -- Two steppers, one over the other, the same shape: four steps round
    -- the value, then a shortcut of the stepper's width on the right
    ---@param name string
    local function labelled(name)
        Gui:beginStackContainer()
        Gui:setFixedSize(px(110), px(StationFrame.STEP_H))
        StationFrame.label(name)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    ---@param label string
    ---@return boolean
    local function shortcut(label)
        return button(label, { width = 72, height = StationFrame.STEP_H, size = 12, pad = 0 })
    end
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(10))
    labelled("Quantity")
    local qtyField = numberField("marketQty", st.qty, function(n) st.qty = n end)
    st.qty = math.max(1, StationFrame.stepper(st.qty, { { "-10", -10 }, { "-1", -1 }, { "+1", 1 }, { "+10", 10 } },
        qtyField))
    if shortcut("Max") then
        if buying then
            local unitPrice = quote.ask or st.price
            st.qty = math.max(1, math.floor(PlayerWallet:get() / math.max(1, unitPrice)))
        else
            st.qty = math.max(1, avail)
        end
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(10))
    labelled("Order price")
    local priceField = numberField("marketPrice", st.price, function(n) st.price = n end)
    local stepPrice = math.max(1, math.floor(st.price * 0.1))
    st.price = math.max(1, StationFrame.stepper(st.price,
        { { "-10%", -stepPrice }, { "-1", -1 }, { "+1", 1 }, { "+10%", stepPrice } },
        priceField))
    if shortcut("Best") and best then st.price = math.max(1, math.floor(best)) end
    Gui:endContainer()
    st.qty = math.min(st.qty, buying and 1000000000 or math.max(1, avail))

    -- What it comes to
    local fillCredits, fillUnits = marketFill(station, st.side, item.id, st.qty)
    local orderValue = st.price * st.qty
    local rates = MarketSystem.playerRates(key or "")
    local fee = math.ceil(orderValue * rates.fee)
    local tax = buying and 0 or math.ceil(orderValue * rates.tax)
    local total = buying and (orderValue + fee) or (orderValue - fee - tax)
    rule()
    ---@param name string
    ---@param value string
    ---@param color? Color
    ---@param size? number
    local function line(name, value, color, size)
        Gui:beginStackContainer()
        Gui:setFixedSize(px(tradeW), px(20))
        txt(name, F.BODY, size or 13, C.SUB)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        StationFrame.figureTxt(value, F.MONO, size or 13, color or C.TEXT)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    line("Market now", fillUnits > 0 and string.format("%s for %s", grouped(fillUnits), StationFrame.creditsExact(fillCredits)) or "no one",
        fillUnits > 0 and C.TEXT or C.DIM)
    line(string.format("Order %s  ·  fee %.1f%%%s", StationFrame.creditsExact(orderValue), rates.fee * 100,
        buying and "" or string.format("  ·  tax %.1f%%", rates.tax * 100)), StationFrame.creditsExact(fee + tax), C.DIM)
    if rates.embargo then
        line("EMBARGO", (Factions.name(rates.faction or "")) .. " won't trade with you", C.WARN)
    elseif rates.tariff > 1.005 then
        line(string.format("%s tariff", Factions.name(rates.faction or "")),
            string.format("+%d%%", math.floor((rates.tariff - 1) * 100 + 0.5)), C.WARN)
    end
    line(buying and "Order total" or "Order nets", StationFrame.creditsExact(total), C.TEXT, 16)

    -- Do it
    local canNow = buying and (quote.ask ~= nil) or (avail > 0)
    if button(buying and string.format("BUY %s NOW", grouped(st.qty)) or string.format("SELL %s NOW", grouped(st.qty)),
            { kind = "primary", width = tradeW, height = 46, size = 14, enabled = canNow,
              -- selling a hull or a module is held, not clicked
              hold = not buying and StationFrame.iconKind(item) ~= "cargo" and StationFrame.iconKind(item) ~= "resource" }) then
        if buying then buyNow(station, item.id, st.qty) else sellNow(station, item.id, math.min(st.qty, avail)) end
    end
    local canOrder = buying and PlayerWallet:has(orderValue + fee) or (not buying and avail >= st.qty and PlayerWallet:has(fee))
    if button(string.format("Place %s order at %s", buying and "buy" or "sell", StationFrame.creditsExact(st.price)),
            { width = tradeW, height = 38, size = 13, enabled = canOrder }) then
        placeOrder(station, st.side, item.id, st.qty, st.price)
    end
    -- Stolen or contraband: what a lawful market here makes of it
    local simNow = game().simTime or 0
    local hotStore = StolenGoods.hot(store, item.id, simNow)
    local hotHold = StolenGoods.hot(hold, item.id, simNow)
    local hot = hotStore + hotHold
    if StolenGoods.isContraband(item.id) or hot > 0 then
        ---@type string
        local text
        if StolenGoods.isContraband(item.id) then
            text = "Contraband. No lawful market buys it, and a security scan confiscates it from your hold."
        else
            local cools = math.max(
                StolenGoods.coolsAt(store, item.id, simNow) or simNow,
                StolenGoods.coolsAt(hold, item.id, simNow) or simNow
            )
            local left = math.max(0, cools - simNow)
            text = string.format("%d hot (stolen): %d in storage, %d in the hold. %s Cools in %d:%02d; a scan "
                .. "confiscates it from your hold.", hot, hotStore, hotHold,
                (game().docked and game().docked.hideout) and "Sell it on the Fence tab." or "No market buys it; a pirate fence will.",
                math.floor(left / 60), math.floor(left % 60))
        end
        StationFrame.para(tradeW, text, 12, C.WARN)
    else
        StationFrame.para(tradeW, buying
            and "Bought goods go to your storage here. Credits for an order are held until it fills, is canceled or lapses."
            or "Sells from station storage and your ship's hold. Goods for an order are held until it fills.",
            11, C.DIM)
    end
    Gui:endContainer()
end

return StationTabs.market
