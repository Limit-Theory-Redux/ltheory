local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/economy.md

---@class PriceHistoryTier
---@field step number Economy seconds between its samples
---@field keep integer How many samples it keeps, the oldest dropped first
---@field count integer How many samples it has taken
---@field nextAt number The economy time of its next sample
---@field times number[] The samples' times, by slot (a ring of `keep` slots)
---@field series table<integer, table<integer, PriceHistorySeries>> Market id -> item id -> its prices

---An item's prices at a market in a tier.
---@class PriceHistorySeries
---@field [integer] number The price by slot (0 or nil: none)
---@field last integer The number of the tier's latest sample with a price (`count` then)

---What each market's prices were over time, for charts: every so often a sample of the mid price of
---every item at every market (halfway between its best bid and best ask, or the one there is), on the
---economy clock. Samples are kept in two tiers: a fine one over the last day and a coarse one over
---the last 30 days, each a ring of slots. `read` gives a market's prices for an item over a span,
---in even buckets, from the coarse tier where the fine one doesn't reach back. Markets that are gone
---are dropped, and so is an item a market has had no price for in a whole ring. The economy clock
---running back (another game) starts it over. Runs at PreSim.
---@class PriceHistorySystem
local PriceHistorySystem = Class("PriceHistorySystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- The tiers: seconds between samples and how many are kept.
PriceHistorySystem.tierSpecs = { { step = 120, keep = 720 }, { step = 3600, keep = 720 } }

function PriceHistorySystem:registerVars()
    self.profiler = QuickProfiler("PriceHistorySystem", false, false)
    ---@type number The economy time last seen
    self.lastNow = 0
    self:clear()
end

function PriceHistorySystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Forgets every sample.
function PriceHistorySystem:clear()
    ---@type PriceHistoryTier[]
    self.tiers = {}
    for _, spec in ipairs(PriceHistorySystem.tierSpecs) do
        self.tiers[#self.tiers + 1] = {
            step = spec.step, keep = spec.keep, count = 0, nextAt = 0, times = {}, series = {},
        }
    end
end

function PriceHistorySystem:onPreSim()
    local now = MarketplaceSystem:now()
    if now < self.lastNow then self:clear() end
    self.lastNow = now
    local due = false
    for _, tier in ipairs(self.tiers) do due = due or now >= tier.nextAt end
    if not due then return end
    self.profiler:start()
    local prices, priced = self:readMarkets()
    -- Before the markets post their first orders (while the system spawns) there is nothing to sample.
    if priced then
        for _, tier in ipairs(self.tiers) do
            if now >= tier.nextAt then
                self:record(tier, now, prices)
                tier.nextAt = now + tier.step
            end
        end
    end
    self.profiler:stop()
end

---Every market's mid price of each item it trades now, and whether any market has one.
---@return table<integer, table<integer, number>> prices Market id -> item id -> price
---@return boolean priced
function PriceHistorySystem:readMarkets()
    local prices, priced = {}, false
    for station in Registry:view(Economy.Marketplace) do
        local marketplace = station:get(Economy.Marketplace)
        local bids, asks = {}, {}
        local function scan(orders, best, better)
            for _, order in ipairs(orders) do
                if Registry:hasEntity(order) then
                    local itemId = order:get(Economy.Item):getItem()
                    local price = order:get(Economy.Price):getPrice()
                    if not best[itemId] or better(price, best[itemId]) then best[itemId] = price end
                end
            end
        end
        scan(marketplace:getBids(), bids, function(a, b) return a > b end)
        scan(marketplace:getAsks(), asks, function(a, b) return a < b end)
        local here = {}
        for itemId, bid in pairs(bids) do here[itemId] = asks[itemId] and (bid + asks[itemId]) / 2 or bid end
        for itemId, ask in pairs(asks) do here[itemId] = here[itemId] or ask end
        prices[station.id] = here
        priced = priced or next(here) ~= nil
    end
    return prices, priced
end

---Takes a sample into a tier: the time, and each market's prices in the next slot. An item without
---a price now gets 0 there, or is dropped once it has had none for the whole ring; a market that is
---gone is dropped.
---@param tier PriceHistoryTier
---@param now number
---@param prices table<integer, table<integer, number>>
function PriceHistorySystem:record(tier, now, prices)
    tier.count = tier.count + 1
    local count = tier.count
    local slot = (count - 1) % tier.keep + 1
    tier.times[slot] = now
    for marketId, items in pairs(tier.series) do
        local here = prices[marketId]
        if not here then
            tier.series[marketId] = nil
        else
            -- An item with a price now gets it below.
            for itemId, values in pairs(items) do
                if not here[itemId] then
                    if count - values.last >= tier.keep then items[itemId] = nil else values[slot] = 0 end
                end
            end
        end
    end
    for marketId, here in pairs(prices) do
        local items = tier.series[marketId]
        if not items then
            items = {}
            tier.series[marketId] = items
        end
        for itemId, price in pairs(here) do
            local values = items[itemId]
            if not values then
                values = {}
                items[itemId] = values
            end
            values[slot], values.last = price, count
        end
    end
end

---Calls `visit(time, price)` for each of a tier's samples of a market's item from `from` on, the
---oldest first; samples without a price are left out.
---@param tier PriceHistoryTier
---@param marketId integer
---@param itemId integer
---@param from number
---@param visit fun(time: number, price: number)
local function eachSample(tier, marketId, itemId, from, visit)
    local items = tier.series[marketId]
    local values = items and items[itemId]
    if not values then return end
    for k = math.max(1, tier.count - tier.keep + 1), tier.count do
        local slot = (k - 1) % tier.keep + 1
        local t, price = tier.times[slot], values[slot]
        if t >= from and price and price > 0 then visit(t, price) end
    end
end

---The time of a tier's oldest sample kept, or nil when it has none.
---@param tier PriceHistoryTier
---@return number|nil
local function oldestTime(tier)
    if tier.count == 0 then return nil end
    return tier.times[(math.max(1, tier.count - tier.keep + 1) - 1) % tier.keep + 1]
end

---A market's mid price of an item over the last `span` seconds, in `buckets` even stretches of time
---(the oldest first): each the average of the samples in it, or nil when it has none. The fine tier
---gives what it reaches back to, the coarse tier what is older.
---@param marketId integer
---@param itemId integer
---@param span number
---@param buckets integer
---@return (number|nil)[] prices, number from the economy time the first bucket starts at
function PriceHistorySystem:read(marketId, itemId, span, buckets)
    local now = MarketplaceSystem:now()
    local from = now - span
    local sums, counts = {}, {}
    local function add(t, price)
        local b = math.min(buckets, math.floor((t - from) / span * buckets) + 1)
        sums[b], counts[b] = (sums[b] or 0) + price, (counts[b] or 0) + 1
    end
    local fine, coarse = self.tiers[1], self.tiers[#self.tiers]
    local fineFrom = oldestTime(fine) or math.huge
    if coarse ~= fine then
        eachSample(coarse, marketId, itemId, from, function(t, price) if t < fineFrom then add(t, price) end end)
    end
    eachSample(fine, marketId, itemId, from, add)
    local prices = {}
    for b = 1, buckets do prices[b] = counts[b] and sums[b] / counts[b] or nil end
    return prices, from
end

---How far back a chart of up to `range` seconds reaches: `range`, or less while the history is
---younger: back to its oldest sample, though at least five of the fine tier's steps.
---@param range number
---@return number
function PriceHistorySystem:span(range)
    local oldest = math.huge
    for _, tier in ipairs(self.tiers) do oldest = math.min(oldest, oldestTime(tier) or math.huge) end
    if oldest == math.huge then return range end
    return math.min(range, math.max(MarketplaceSystem:now() - oldest, 5 * self.tiers[1].step))
end

---A market's mid price of an item `span` seconds ago: the earliest sample since, in either tier, or
---nil without one.
---@param marketId integer
---@param itemId integer
---@param span number
---@return number|nil
function PriceHistorySystem:priceSince(marketId, itemId, span)
    local from = MarketplaceSystem:now() - span
    local firstT, first = math.huge, nil
    for _, tier in ipairs(self.tiers) do
        eachSample(tier, marketId, itemId, from, function(t, price)
            if t < firstT then firstT, first = t, price end
        end)
    end
    return first
end

return PriceHistorySystem()
