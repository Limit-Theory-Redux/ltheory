local Cache = require("Render.Cache")
local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local PlayerWallet, PlayerCargo = S.PlayerWallet, S.PlayerCargo
local BountyBoard = S.BountyBoard
local MarketEvents, MarketIntel = S.MarketEvents, S.MarketIntel
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local truncate = StationFrame.truncate
local RIGHT = AlignHorizontal.Right
local game = S.game

local MarketNews = require("Modules.Economy.Managers.MarketNews")
local RichText = require("UI.HmGui.Components.Hud.RichText")
local ScrollBar = require("UI.HmGui.Components.ScrollBar")

local StationTabs = {}
-- The news feed's scroll: items skipped from the newest
local feedSkip = 0
local feedShown = 1 -- how many news items fitted last frame (the scroll bar's thumb)
local spreadMode = "affordable" -- "affordable" | "roi" | "all"
local SPREAD_MODES = {
    { id = "affordable", label = "AFFORDABLE" },
    { id = "roi", label = "BEST ROI %" },
    { id = "all", label = "ALL ROUTES" },
}

local nearbyCache = {
    version = nil,
    galaxy = nil,
    systemId = nil,
    range = nil,
    rows = nil,
}

local spreadsCache = {
    version = nil,
    galaxy = nil,
    systemId = nil,
    range = nil,
    spreadMode = nil,
    wallet = nil,
    cargoCap = nil,
    rows = nil,
}

---@class MarketIntelNearbyRecord
---@field key? string
---@field label? string
---@field systemId? integer
---@field systemName? string
---@field jumps? integer
---@field at? number
---@field age? number
---@field quotes? table<integer, { bid?: number, ask?: number, last?: number, [string]: unknown }>
---@field quoteCount? integer
---@field [string] unknown

---@param galaxy Galaxy|nil
---@param systemId integer
---@param now number
---@param range integer
---@return MarketIntelNearbyRecord[]
local function getCachedNearby(galaxy, systemId, now, range)
    local version = MarketIntel.version
    if nearbyCache.rows
        and nearbyCache.version == version
        and nearbyCache.galaxy == galaxy
        and nearbyCache.systemId == systemId
        and nearbyCache.range == range
    then
        return nearbyCache.rows
    end
    local rows = MarketIntel:nearby(galaxy, systemId, now)
    for i = 1, #rows do
        local rec = rows[i]
        if rec.quoteCount == nil then
            local n = 0
            for _ in pairs(rec.quotes) do n = n + 1 end
            rec.quoteCount = n
        end
    end
    nearbyCache.version = version
    nearbyCache.galaxy = galaxy
    nearbyCache.systemId = systemId
    nearbyCache.range = range
    nearbyCache.rows = rows
    return rows
end

---@param galaxy Galaxy|nil
---@param systemId integer
---@param now number
---@param range integer
---@param nearbyRows MarketIntelNearbyRecord[]
---@param mode string
---@param wallet number
---@param cargoCap number|nil
---@return MarketIntelSpreadRow[]
local function getCachedSpreads(galaxy, systemId, now, range, nearbyRows, mode, wallet, cargoCap)
    local version = MarketIntel.version
    if spreadsCache.rows
        and spreadsCache.version == version
        and spreadsCache.galaxy == galaxy
        and spreadsCache.systemId == systemId
        and spreadsCache.range == range
        and spreadsCache.spreadMode == mode
        and spreadsCache.wallet == wallet
        and spreadsCache.cargoCap == cargoCap
    then
        return spreadsCache.rows
    end
    local rows = MarketIntel:bestSpreads(galaxy, systemId, now, 20, {
        nearby = nearbyRows,
        maxBudget = wallet,
        cargoCapacity = cargoCap,
        affordableOnly = mode ~= "all",
        sortBy = mode == "affordable" and "trip" or (mode == "roi" and "roi" or "margin"),
        uniqueItems = true,
    })
    spreadsCache.version = version
    spreadsCache.galaxy = galaxy
    spreadsCache.systemId = systemId
    spreadsCache.range = range
    spreadsCache.spreadMode = mode
    spreadsCache.wallet = wallet
    spreadsCache.cargoCap = cargoCap
    spreadsCache.rows = rows
    return rows
end

---@param rec MarketIntelNearbyRecord
---@param now number
---@return number
local function recordAge(rec, now)
    if rec.at ~= nil then return math.max(0, now - rec.at) end
    return rec.age or 0
end

---@param rec MarketIntelNearbyRecord
---@return string
local function sortKeyStation(rec) return (rec.label or ""):lower() end

---@param rec MarketIntelNearbyRecord
---@return integer
local function sortKeyDist(rec) return rec.jumps or 0 end

---@param rec MarketIntelNearbyRecord
---@return integer
local function sortKeyGoods(rec) return rec.quoteCount or 0 end
------------------------------------------------------------------------------
-- Nearby markets: known stations within reach and what has been moving
-- their markets (MarketNews) on the left; the best trade spreads and the
-- price events still running on the right.

--- How long ago, briefly ("now", "4m", "2h").
---@param seconds number
---@return string
local function ago(seconds)
    if seconds < 60 then return "now" end
    if seconds < 3600 then return string.format("%dm", math.floor(seconds / 60)) end
    return string.format("%dh", math.floor(seconds / 3600))
end

--- The news feed: newest first, each item's names picked out, as many as
--- fit, the wheel scrolling back through the rest.
---@param width number design width
---@param height number design height
---@param feed {item: MarketNewsItem, jumps: integer|nil}[]
---@param now number
local function newsFeed(width, height, feed, now)
    local padX, timeW, gapW = 20, 44, 12
    local textW = px(width - 2 * padX - timeW - gapW)
    local font = Cache.Font(F.BODY, math.max(StationFrame.MIN_EFFECTIVE_PX, px(StationFrame.type.body)))
    local lineH = px(19)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(width), px(height))
    local scrolled = Gui:isMouseOver(FocusType.Scroll)
    local frame = { pos = Gui:containerPos(), size = Gui:containerSize(), scale = Gui:containerScale() }
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(padX), px(12))
    Gui:setSpacing(px(10))
    if #feed == 0 then
        txt("Quiet. Price events, relief appeals, ships lost and systems changing hands nearby show here.",
            F.BODY, 13, C.DIM)
        Gui:endContainer()
        Gui:endContainer()
        return
    end
    if scrolled then
        local wheel = Input:mouse():value(MouseControl.ScrollY)
        if math.abs(wheel) > 0.01 then feedSkip = feedSkip + (wheel > 0 and -1 or 1) end
    end
    -- The scroll bar: one step per item, the thumb as long as the share last shown
    if #feed > 1 then
        local hit = px(16) * frame.scale
        local f = ScrollBar.drag("nearby:feed", frame.pos.x + frame.size.x - hit, frame.pos.y, hit, frame.size.y,
            feedSkip / (#feed - 1), feedShown / #feed)
        if f then feedSkip = math.floor(f * (#feed - 1) + 0.5) end
    end
    feedSkip = math.max(0, math.min(#feed - 1, feedSkip))
    local shownNow = 0
    local room = px(height - 24)
    local used = 0
    for i = feedSkip + 1, #feed do
        local f = feed[i]
        local lines = RichText.layout(f.item, f.item.text, font, textW)
        local h = #lines * lineH
        if used > 0 and used + h > room then break end
        used = used + h + px(10)
        shownNow = shownNow + 1
        local c = f.item.color
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setSpacing(px(gapW))
        Gui:beginStackContainer()
        Gui:setFixedSize(px(timeW), lineH)
        txt(ago(now - f.item.at), F.BODY_SEMI, 12, C.DIM)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        Gui:beginVerticalContainer()
        Gui:setSpacing(0)
        for _, line in ipairs(lines) do
            Gui:beginStackContainer()
            Gui:setFixedHeight(lineH)
            RichText.renderLine(line, font, E.rgb(c, 1))
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end
        Gui:endContainer()
        Gui:endContainer()
    end
    Gui:endContainer()
    feedShown = math.max(1, shownNow)
    if feedShown < #feed then
        ScrollBar.draw(px(4), px(height), feedSkip / math.max(1, #feed - 1), feedShown / #feed,
            ScrollBar.dragging("nearby:feed"), ScrollBar.hovered("nearby:feed"))
    end
    Gui:endContainer()
end

---@param _station Entity
---@param W number
---@param H number
function StationTabs.nearby(_station, W, H)
    local g = game()
    local galaxy = g.galaxy
    local systemId = g.currentSystemId or 1
    local now = g.simTime or 0
    local range = MarketIntel:getRange()
    local wallet = PlayerWallet:get() or 0
    local _, cargoCap = PlayerCargo:getLoad()

    -- The markets on record, searched and in the columns' order
    local nearbyRows = getCachedNearby(galaxy, systemId, now, range)
    local query = StationFrame.query("markets")
    ---@type MarketIntelNearbyRecord[]
    local known = {}
    for i = 1, #nearbyRows do
        local rec = nearbyRows[i]
        if StationFrame.matches(query, rec.label, rec.systemName) then known[#known + 1] = rec end
    end
    local marketSort = StationFrame.sorter("markets", "dist", true)
    StationFrame.sortRows(known, marketSort, {
        station = sortKeyStation,
        dist = sortKeyDist,
        goods = sortKeyGoods,
        ---@param rec MarketIntelNearbyRecord
        ---@return number
        updated = function(rec) return recordAge(rec, now) end,
    }, sortKeyStation)
    local spreads = getCachedSpreads(galaxy, systemId, now, range, nearbyRows, spreadMode, wallet, cargoCap)
    ---@type { e: MarketEvent, j: integer }[]
    local news = {}
    if galaxy then
        for _, e in ipairs(MarketEvents.events --[[@as MarketEvent[] ]]) do
            local j = BountyBoard.jumpsBetween(galaxy, systemId, e.systemId)
            if j and j <= Config.game.marketEvents.newsRange then
                news[#news + 1] = { e = e, j = j }
            end
        end
    end
    table.sort(news, function(a, b) return a.j < b.j end)

    local feed = galaxy and MarketNews:near(galaxy, systemId, Config.game.marketEvents.newsRange) or {}

    local gap = 24
    local leftW = math.floor(W * 0.48)
    local rightW = W - leftW - gap
    local marketsH = math.floor((H - 16) * 0.5)
    local feedH = H - marketsH - 16

    -- Left column: known markets over the news feed
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    Gui:setSpacing(px(16))
    StationFrame.panel(leftW, marketsH)
    StationFrame.titleBar("KNOWN MARKETS",
        string.format("%d within %d jump%s", #known, range, range == 1 and "" or "s"),
        function() StationFrame.search("markets", 170, "Search markets") end)
    local distW, goodsW, updW = 76, 68, 116
    local stW = leftW - 40 - 48 - distW - goodsW - updW
    StationFrame.columns({
        { stW, "STATION", nil, "station" },
        { distW, "DIST", RIGHT, "dist" },
        { goodsW, "GOODS", RIGHT, "goods" },
        { updW, "UPDATED", RIGHT, "updated" },
    }, nil, marketSort)
    local rowH = StationFrame.CARD
    local visible = math.max(2, math.floor((marketsH - 132) / (rowH + 1)))
    local first, last = StationFrame.list("nearbyMarkets", #known, visible, rowH + 1)
    if #known == 0 and query ~= "" then
        StationFrame.empty(leftW, string.format("No markets match '%s'", query),
            "Try part of a station's or a system's name, or clear the search.", "info")
    elseif #known == 0 then
        StationFrame.empty(leftW, "No markets recorded yet",
            "Each station you dock at logs its prices here, so you can compare them from afar.", "station")
    else
        for i = first, last do
            local rec = known[i]
            local counted = rec.quoteCount or 0
            local live = rec.jumps == 0
            StationFrame.row(rowH)
            StationFrame.twoLine(stW, truncate(rec.label, stW, F.BODY_SEMI, 14), truncate(rec.systemName, stW, F.BODY, 12),
                live and C.TEXT or C.SUB, F.BODY_SEMI)
            cell(distW, live and "Here" or (rec.jumps .. "j"), F.MONO, 13, live and C.VALUE or C.SUB, RIGHT)
            cell(goodsW, tostring(counted), F.MONO, 13, C.SUB, RIGHT)
            cell(updW, live and "Live" or MarketIntel.describeAge(recordAge(rec, now)), F.MONO, 13,
                live and C.VALUE or C.DIM, RIGHT)
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#known, last, 20)
    StationFrame.endPanel()

    StationFrame.panel(leftW, feedH)
    StationFrame.titleBar("Market news", #feed > 0 and string.format("within %s  ·  scroll for older",
        StationFrame.plural(Config.game.marketEvents.newsRange, "jump")) or "quiet")
    newsFeed(leftW, feedH - 62, feed, now)
    StationFrame.endPanel()
    Gui:endContainer()

    -- Right column: Best spreads (top) + Market news (bottom)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    Gui:setSpacing(px(16))

    local spreadH = math.floor((H - 16) * 0.5)
    local newsH = H - spreadH - 16

    -- Top: Best spreads
    StationFrame.panel(rightW, spreadH)
    StationFrame.titleBar("BEST SPREADS",
        #spreads > 0 and string.format("%d item%s · %s budget", #spreads, #spreads == 1 and "" or "s", StationFrame.credits(wallet))
            or "none")
    Gui:beginHorizontalContainer()
    Gui:setPadding(px(20), px(6))
    local pickedMode = StationFrame.filters(SPREAD_MODES, spreadMode)
    if pickedMode then spreadMode = pickedMode end
    Gui:endContainer()
    local marginW = 136
    local spAvail = rightW - 40 - 48 - marginW
    local itemW = math.floor(spAvail * 0.30)
    local legW = math.floor((spAvail - itemW) / 2)
    local rightColLabel = spreadMode == "affordable" and "TRIP PROFIT"
        or (spreadMode == "roi" and "ROI / UNIT" or "MARGIN")
    StationFrame.columns({
        { itemW, "ITEM" },
        { legW, "BUY" },
        { legW, "SELL" },
        { marginW, rightColLabel, RIGHT },
    })
    local spRowH = StationFrame.CARD
    local spVis = math.max(2, math.floor((spreadH - 172) / (spRowH + 1)))
    local spFirst, spLast = StationFrame.list("nearbySpreads", #spreads, spVis, spRowH + 1)
    if #spreads == 0 then
        StationFrame.empty(rightW, spreadMode ~= "all" and "No spreads you can afford yet" or "No spreads yet",
            spreadMode ~= "all" and "Switch to all routes, or dock at more stations to log their prices."
                or "Dock at more stations: the spreads between their prices show here.", "trader")
    else
        for i = spFirst, spLast do
            local sp = spreads[i]
            local roiPct = math.floor((sp.roi or 0) * 100 + 0.5)
            StationFrame.row(spRowH)
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(itemW))
            ItemTooltip.link(sp.item, { font = F.BODY_SEMI, size = px(14), maxChars = 22 })
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
            StationFrame.twoLine(legW, StationFrame.credits(sp.buyPrice),
                truncate(sp.buyAt.label .. " · " .. sp.buyAt.systemName, legW, F.BODY, 12), C.ACCENT, F.MONO)
            StationFrame.twoLine(legW, StationFrame.credits(sp.sellPrice),
                truncate(sp.sellAt.label .. " · " .. sp.sellAt.systemName, legW, F.BODY, 12), C.GAIN, F.MONO)
            if spreadMode == "affordable" then
                StationFrame.twoLine(marginW, StationFrame.creditsSigned(sp.tripProfit),
                    string.format("×%d  (+%d%%)", sp.units, roiPct), C.VALUE, F.MONO_MED, RIGHT)
            elseif spreadMode == "roi" then
                StationFrame.twoLine(marginW, string.format("+%d%%", roiPct),
                    StationFrame.creditsSigned(sp.margin) .. "/u", C.GAIN, F.MONO_MED, RIGHT)
            else
                StationFrame.twoLine(marginW, StationFrame.creditsSigned(sp.margin),
                    string.format("+%d%% ROI", roiPct), C.TEXT, F.MONO_MED, RIGHT)
            end
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#spreads, spLast, 20)
    StationFrame.endPanel()

    -- Bottom: Market news
    StationFrame.panel(rightW, newsH)
    StationFrame.titleBar("Price events",
        #news > 0 and string.format("%d running", #news) or "none running")
    local nDistW, nMultW, nLeftW = 64, 72, 72
    local evW = rightW - 40 - 48 - nDistW - nMultW - nLeftW
    StationFrame.columns({
        { evW, "EVENT" },
        { nDistW, "DIST", RIGHT },
        { nMultW, "PRICE", RIGHT },
        { nLeftW, "LEFT", RIGHT },
    })
    local nRowH = StationFrame.CARD
    local nVis = math.max(1, math.floor((newsH - 132) / (nRowH + 1)))
    local nFirst, nLast = StationFrame.list("nearbyNews", #news, nVis, nRowH + 1)
    if #news == 0 then
        StationFrame.empty(rightW, "All quiet",
            "Nothing is moving prices nearby just now. Shortages, blockades and battles show here as they happen.",
            "info")
    else
        for i = nFirst, nLast do
            local n = news[i]
            local e = n.e
            local leftMin = math.max(1, math.ceil(math.max(0, e.endsAt - now) / 60))
            StationFrame.row(nRowH)
            StationFrame.twoLine(evW, truncate(e.title, evW, F.BODY_SEMI, 14), truncate(e.text, evW, F.BODY, 12),
                e.factor > 1 and C.WARN or C.GAIN, F.BODY_SEMI)
            cell(nDistW, n.j == 0 and "Here" or (n.j .. "j"), F.MONO, 13, n.j == 0 and C.VALUE or C.SUB, RIGHT)
            cell(nMultW, string.format("×%.1f", e.factor), F.MONO_MED, 13,
                e.factor > 1 and C.WARN or C.GAIN, RIGHT)
            cell(nLeftW, leftMin .. "m", F.MONO, 13, C.DIM, RIGHT)
            StationFrame.endRow()
        end
    end
    StationFrame.endList()
    StationFrame.more(#news, nLast, 20)
    StationFrame.endPanel()

    Gui:endContainer()
end


return StationTabs.nearby
