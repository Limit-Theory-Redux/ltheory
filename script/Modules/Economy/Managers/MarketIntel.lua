local Items = require("Shared.Registries.Items")

--- What the player knows of other markets.
---
--- Only the system you are in is simulated, so the books of other systems
--- cannot be read live. What can be read is what was last seen of them: every
--- time you are at a station, its book is written down here, with the time.
--- The station screen shows those notes for systems within
--- `Config.game.market.remoteJumps` jumps, with their age, which is where
--- the price differences worth flying for show up.
---
--- The range is a number in the config so a future ship module can raise it:
--- `MarketIntel:setRange(jumps)`.
---@class (exact) MarketIntelQuote
---@field bid? number
---@field ask? number
---@field last? number

---@class (exact) MarketIntelStation
---@field systemId integer
---@field label string
---@field at number
---@field quotes table<integer, MarketIntelQuote>

---@class (exact) MarketIntelNearbyRow
---@field key string
---@field label string
---@field systemId integer
---@field systemName string
---@field jumps integer
---@field at number
---@field age number
---@field quoteCount integer
---@field quotes table<integer, MarketIntelQuote>

---@class (exact) MarketIntelItemRow
---@field label string
---@field systemName string
---@field jumps integer
---@field age number
---@field bid? number
---@field ask? number
---@field last? number

---@class (exact) MarketIntelSpreadRow
---@field item ItemDefinition
---@field buyAt { label: string, systemName: string, [string]: unknown }
---@field buyPrice number
---@field sellAt { label: string, systemName: string, [string]: unknown }
---@field sellPrice number
---@field margin number
---@field roi number
---@field units integer
---@field tripProfit number
---@field jumps integer
---@field age number

---@class (exact) MarketIntel
---@field stations table<string, MarketIntelStation>
---@field range integer|nil
---@field version integer
---@field describeAge fun(seconds: number): string
local MarketIntel = {
    ---@type table<string, MarketIntelStation> station key -> { systemId, label, at, quotes }
    stations = {},
    ---@type integer|nil
    range = nil,
    ---@type integer
    version = 0,
}

--- Mark the recorded intel as changed so cached views rebuild.
function MarketIntel:markDirty()
    self.version = self.version + 1
end

--- A new game: nothing known.
function MarketIntel:reset()
    self.stations = {}
    self.range = nil
    self:markDirty()
end

--- How many jumps out the books can still be read.
---@return integer
function MarketIntel:getRange()
    return self.range or Config.game.market.remoteJumps
end

--- Raise (or lower) the reach, for a module that improves it.
---@param jumps integer|nil nil to go back to the configured range
function MarketIntel:setRange(jumps)
    self.range = jumps
    self:markDirty()
end

--- Write down what a station's book says right now.
---@param key string the station key
---@param systemId integer
---@param label string
---@param book OrderBookComponent
---@param now number the game clock
function MarketIntel:record(key, systemId, label, book, now)
    ---@type table<integer, MarketIntelQuote>
    local quotes = {}
    for _, itemId in ipairs(book:items()) do
        local last = book:last(itemId)
        local bid, ask = book:bid(itemId), book:ask(itemId)
        if bid or ask or last then
            quotes[itemId] = { bid = bid, ask = ask, last = last }
        end
    end
    self.stations[key] = {
        systemId = systemId,
        label = label,
        at = now,
        quotes = quotes,
    }
    self:markDirty()
end

--- The systems within `range` jumps of `fromId`, by breadth first search over
--- the galaxy's links: id -> jumps away (0 for the system itself).
---@param galaxy Galaxy the galaxy (GalaxyGenerator)
---@param fromId integer
---@param range integer
---@return table<integer, integer>
local function withinJumps(galaxy, fromId, range)
    local distance = { [fromId] = 0 }
    local frontier = { fromId }
    for jumps = 1, range do
        ---@type integer[]
        local next = {}
        for _, id in ipairs(frontier) do
            local system = galaxy.systems[id]
            -- A system's `links` are link ids into `galaxy.links`
            for _, linkId in ipairs(system and system.links or {}) do
                local link = galaxy.links[linkId]
                local other = link and (link.a == id and link.b or link.a)
                if other and distance[other] == nil then
                    distance[other] = jumps
                    next[#next + 1] = other
                end
            end
        end
        frontier = next
        if #frontier == 0 then break end
    end
    return distance
end

---@param a MarketIntelNearbyRow
---@param b MarketIntelNearbyRow
---@return boolean
local function compareNearbyRows(a, b)
    if a.jumps ~= b.jumps then return a.jumps < b.jumps end
    return a.key < b.key
end

---@param a MarketIntelSpreadRow
---@param b MarketIntelSpreadRow
---@return boolean
local function compareSpreadTrip(a, b)
    if a.tripProfit ~= b.tripProfit then return a.tripProfit > b.tripProfit end
    return a.roi > b.roi
end

---@param a MarketIntelSpreadRow
---@param b MarketIntelSpreadRow
---@return boolean
local function compareSpreadRoi(a, b)
    if a.roi ~= b.roi then return a.roi > b.roi end
    return a.tripProfit > b.tripProfit
end

---@param a MarketIntelSpreadRow
---@param b MarketIntelSpreadRow
---@return boolean
local function compareSpreadMargin(a, b)
    return a.margin > b.margin
end

local SPREAD_COMPARATORS = {
    trip = compareSpreadTrip,
    roi = compareSpreadRoi,
    margin = compareSpreadMargin,
}

---@param ask number
---@param bid number
---@param def ItemDefinition
---@param maxBudget number|nil
---@param cargoCap number|nil
---@return number margin
---@return number roi
---@return integer units
---@return number tripProfit
local function computeSpreadMetrics(ask, bid, def, maxBudget, cargoCap)
    local margin = bid - ask
    local roi = margin / ask
    local units = 1
    if maxBudget and maxBudget > 0 then
        units = math.max(1, math.floor(maxBudget / ask))
    end
    local mass = def.mass or 1
    if cargoCap and cargoCap > 0 and mass > 0 then
        local maxByHold = math.max(1, math.floor(cargoCap / mass))
        if maxByHold < units then units = maxByHold end
    end
    return margin, roi, units, units * margin
end

---@param rec MarketIntelNearbyRow|{ at?: number, age?: number }
---@param now number
---@return number
local function stationAge(rec, now)
    if rec.at ~= nil then return math.max(0, now - rec.at) end
    return rec.age or 0
end

--- What is known of the markets within reach of a system, nearest first:
--- one row per station, with how long ago it was seen.
---@param galaxy Galaxy|nil
---@param fromId integer the system the player is in
---@param now number the game clock
---@return MarketIntelNearbyRow[] rows
function MarketIntel:nearby(galaxy, fromId, now)
    ---@type MarketIntelNearbyRow[]
    local rows = {}
    local distance = galaxy and withinJumps(galaxy, fromId, self:getRange()) or { [fromId] = 0 }
    for key, record in pairs(self.stations) do
        local jumps = distance[record.systemId]
        if jumps then
            local system = galaxy and galaxy.systems[record.systemId]
            local quoteCount = 0
            for _ in pairs(record.quotes) do quoteCount = quoteCount + 1 end
            rows[#rows + 1] = {
                key = key,
                label = record.label,
                systemId = record.systemId,
                systemName = system and system.name or ("System " .. record.systemId),
                jumps = jumps,
                at = record.at,
                age = math.max(0, now - record.at),
                quoteCount = quoteCount,
                quotes = record.quotes,
            }
        end
    end
    table.sort(rows, compareNearbyRows)
    return rows
end

--- Where one item is dearest and cheapest within reach, out of what is
--- known: the trading opportunity, as far as the player can see it.
---@param galaxy Galaxy|nil
---@param fromId integer
---@param itemId integer
---@param now number
---@return MarketIntelItemRow[] rows
function MarketIntel:forItem(galaxy, fromId, itemId, now)
    ---@type MarketIntelItemRow[]
    local rows = {}
    for _, record in ipairs(self:nearby(galaxy, fromId, now)) do
        local quote = record.quotes[itemId]
        if quote then
            rows[#rows + 1] = {
                label = record.label,
                systemName = record.systemName,
                jumps = record.jumps,
                age = record.age,
                bid = quote.bid,
                ask = quote.ask,
                last = quote.last,
            }
        end
    end
    table.sort(rows, function(a, b) return (a.bid or 0) > (b.bid or 0) end)
    return rows
end

--- The best spread known within reach: buy here, sell there. What a trader
--- wants to see on arriving in a system.
---@param galaxy Galaxy|nil
---@param fromId integer
---@param now number
---@param limit integer|nil how many to return (default 6)
---@param opts { nearby?: MarketIntelNearbyRow[], maxBudget?: number, cargoCapacity?: number, affordableOnly?: boolean, sortBy?: "trip"|"roi"|"margin", uniqueItems?: boolean }|nil
---@return MarketIntelSpreadRow[] rows
function MarketIntel:bestSpreads(galaxy, fromId, now, limit, opts)
    opts = opts or {}
    local nearby = opts.nearby or self:nearby(galaxy, fromId, now)
    local maxBudget = opts.maxBudget
    local cargoCap = opts.cargoCapacity
    local affordableOnly = opts.affordableOnly == true
    local sortBy = opts.sortBy or "margin"
    local uniqueItems = opts.uniqueItems ~= false

    ---@type MarketIntelSpreadRow[]
    local best = {}

    if uniqueItems then
        -- Single O(S * I) pass: for each item, keep the two lowest valid ask
        -- stations and the two highest valid bid stations. Since margin, roi,
        -- and tripProfit are all monotonically decreasing in ask and increasing
        -- in bid, the optimal distinct-station pair must come from these two.
        ---@type table<integer, { minAsk1?: MarketIntelNearbyRow, minAsk1Price?: number, minAsk1Idx?: integer, minAsk2?: MarketIntelNearbyRow, minAsk2Price?: number, minAsk2Idx?: integer, maxBid1?: MarketIntelNearbyRow, maxBid1Price?: number, maxBid2?: MarketIntelNearbyRow, maxBid2Price?: number }>
        local byItem = {}
        for idx, st in ipairs(nearby) do
            for itemId, quote in pairs(st.quotes) do
                local ask = quote.ask
                local validAsk = ask and ask > 0
                    and not (affordableOnly and maxBudget and ask > maxBudget)
                local bid = quote.bid
                local validBid = bid and bid > 0
                if validAsk or validBid then
                    local ext = byItem[itemId]
                    if not ext then
                        ext = {}
                        byItem[itemId] = ext
                    end
                    if validAsk then
                        if not ext.minAsk1 or ask < ext.minAsk1Price then
                            ext.minAsk2, ext.minAsk2Price, ext.minAsk2Idx =
                                ext.minAsk1, ext.minAsk1Price, ext.minAsk1Idx
                            ext.minAsk1, ext.minAsk1Price, ext.minAsk1Idx = st, ask, idx
                        elseif not ext.minAsk2 or ask < ext.minAsk2Price then
                            ext.minAsk2, ext.minAsk2Price, ext.minAsk2Idx = st, ask, idx
                        end
                    end
                    if validBid then
                        if not ext.maxBid1 or bid > ext.maxBid1Price then
                            ext.maxBid2, ext.maxBid2Price = ext.maxBid1, ext.maxBid1Price
                            ext.maxBid1, ext.maxBid1Price = st, bid
                        elseif not ext.maxBid2 or bid > ext.maxBid2Price then
                            ext.maxBid2, ext.maxBid2Price = st, bid
                        end
                    end
                end
            end
        end

        for itemId, ext in pairs(byItem) do
            local a1, b1 = ext.minAsk1, ext.maxBid1
            if a1 and b1 then
                local def = Items:getDefinition(itemId)
                if def then
                    ---@type MarketIntelNearbyRow|nil
                    local winFrom
                    ---@type number|nil
                    local winAsk
                    ---@type MarketIntelNearbyRow|nil
                    local winTo
                    ---@type number|nil
                    local winBid
                    ---@type number|nil
                    local winMargin
                    ---@type number|nil
                    local winRoi
                    ---@type integer|nil
                    local winUnits
                    ---@type number|nil
                    local winTrip
                    ---@type number|nil
                    local winScore

                    if a1.key ~= b1.key then
                        local ask, bid = ext.minAsk1Price, ext.maxBid1Price
                        if ask and bid and bid > ask then
                            winFrom, winAsk, winTo, winBid = a1, ask, b1, bid
                            winMargin, winRoi, winUnits, winTrip =
                                computeSpreadMetrics(ask, bid, def, maxBudget, cargoCap)
                        end
                    else
                        -- Same station holds both lowest ask and highest bid:
                        -- check the two distinct-station alternatives in `from`
                        -- order so tie-breaking matches the brute-force scan.
                        local a2 = ext.minAsk2
                        local b2 = ext.maxBid2
                        ---@type MarketIntelNearbyRow|nil
                        local f1
                        ---@type number|nil
                        local pAsk1
                        ---@type MarketIntelNearbyRow|nil
                        local t1
                        ---@type number|nil
                        local pBid1
                        ---@type MarketIntelNearbyRow|nil
                        local f2
                        ---@type number|nil
                        local pAsk2
                        ---@type MarketIntelNearbyRow|nil
                        local t2
                        ---@type number|nil
                        local pBid2
                        if a2 and ext.minAsk2Idx and ext.minAsk1Idx and ext.minAsk2Idx < ext.minAsk1Idx then
                            f1, pAsk1, t1, pBid1 = a2, ext.minAsk2Price, b1, ext.maxBid1Price
                            f2, pAsk2, t2, pBid2 = a1, ext.minAsk1Price, b2, ext.maxBid2Price
                        else
                            f1, pAsk1, t1, pBid1 = a1, ext.minAsk1Price, b2, ext.maxBid2Price
                            f2, pAsk2, t2, pBid2 = a2, ext.minAsk2Price, b1, ext.maxBid1Price
                        end

                        if f1 and t1 and t1.key ~= f1.key and pAsk1 and pBid1 and pBid1 > pAsk1 then
                            local m, r, u, tp = computeSpreadMetrics(pAsk1, pBid1, def, maxBudget, cargoCap)
                            winFrom, winAsk, winTo, winBid = f1, pAsk1, t1, pBid1
                            winMargin, winRoi, winUnits, winTrip = m, r, u, tp
                            winScore = sortBy == "trip" and tp or (sortBy == "roi" and r or m)
                        end
                        if f2 and t2 and t2.key ~= f2.key and pAsk2 and pBid2 and pBid2 > pAsk2 then
                            local m, r, u, tp = computeSpreadMetrics(pAsk2, pBid2, def, maxBudget, cargoCap)
                            local score = sortBy == "trip" and tp or (sortBy == "roi" and r or m)
                            if not winScore or score > winScore then
                                winFrom, winAsk, winTo, winBid = f2, pAsk2, t2, pBid2
                                winMargin, winRoi, winUnits, winTrip = m, r, u, tp
                            end
                        end
                    end

                    if winFrom and winTo and winAsk and winBid and winMargin and winRoi and winUnits and winTrip then
                        best[#best + 1] = {
                            item = def,
                            buyAt = winFrom, buyPrice = winAsk,
                            sellAt = winTo, sellPrice = winBid,
                            margin = winMargin,
                            roi = winRoi,
                            units = winUnits,
                            tripProfit = winTrip,
                            jumps = math.max(winFrom.jumps, winTo.jumps),
                            age = math.max(stationAge(winFrom, now), stationAge(winTo, now)),
                        }
                    end
                end
            end
        end
    else
        for _, from in ipairs(nearby) do
            for itemId, quote in pairs(from.quotes) do
                if quote.ask and quote.ask > 0 then
                    if affordableOnly and maxBudget and quote.ask > maxBudget then
                        goto next_item
                    end
                    for _, to in ipairs(nearby) do
                        local other = to.quotes[itemId]
                        if to.key ~= from.key and other and other.bid and other.bid > quote.ask then
                            local def = Items:getDefinition(itemId)
                            if def then
                                local margin, roi, units, tripProfit =
                                    computeSpreadMetrics(quote.ask, other.bid, def, maxBudget, cargoCap)
                                best[#best + 1] = {
                                    item = def,
                                    buyAt = from, buyPrice = quote.ask,
                                    sellAt = to, sellPrice = other.bid,
                                    margin = margin,
                                    roi = roi,
                                    units = units,
                                    tripProfit = tripProfit,
                                    jumps = math.max(from.jumps, to.jumps),
                                    age = math.max(stationAge(from, now), stationAge(to, now)),
                                }
                            end
                        end
                    end
                end
                ::next_item::
            end
        end
    end

    table.sort(best, SPREAD_COMPARATORS[sortBy] or compareSpreadMargin)
    while #best > (limit or 6) do table.remove(best) end
    return best
end

--- "4 minutes ago" for the age of a note.
---@param seconds number
---@return string
function MarketIntel.describeAge(seconds)
    if seconds < 90 then return string.format("%ds ago", math.floor(seconds)) end
    if seconds < 5400 then return string.format("%dm ago", math.floor(seconds / 60)) end
    return string.format("%dh ago", math.floor(seconds / 3600))
end

return MarketIntel
