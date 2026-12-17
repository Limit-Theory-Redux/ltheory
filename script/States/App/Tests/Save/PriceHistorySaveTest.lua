-- Saves a price history (`PriceHistorySystem`, the `economy.priceHistory` section) and loads it
-- back. Three markets' prices fill both tiers, the fine one past a whole ring, with an item priced
-- only lately, one with gaps, one that stopped trading a ring ago and a market that is gone. Checks:
-- - the item that stopped trading is dropped once a ring has passed, and so is the market that is gone;
-- - after the round trip every market's items read the same, sample for sample and through `read`,
--   and the section saves to the same bytes;
-- - the section saves a price in a few bytes (a whole number of half credits, not a float);
-- - an item the game no longer has is left out and reported, and a damaged section loads what it can.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveFile = require("SaveFile")
local SaveGame = require("Core.Save.SaveGame")
local CoreComponents = require("Modules.Core.Components")
local PriceHistory = require("Modules.Economy.Systems.PriceHistorySystem")
local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
local Items = require("Shared.Registries.Items")

---@class PriceHistorySaveTest: Application
local PriceHistorySaveTest = Subclass("PriceHistorySaveTest", Application)

local SECTION = "economy.priceHistory"
-- Samples taken into each tier: the fine one past its ring of 720.
local FINE_SAMPLES, COARSE_SAMPLES = 800, 40
-- The sample after which the third item has no price, and the one after which market C is gone.
local STOPS_AT, GONE_AT = 60, 790
-- The sample the second item is first priced at.
local STARTS_AT = 700
-- The markets: their seeds tell them apart after the load.
local SEEDS = { A = 1001, B = 1002, C = 1003 }
-- The economy time of the last sample of either tier.
local NOW = 200000

function PriceHistorySaveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PriceHistorySaveTest: FAILED: " .. what, ...)
    end
    return ok
end

---Each market's prices at sample `k`: market id -> item id -> price.
function PriceHistorySaveTest:pricesAt(k, tierIndex)
    local items, markets = self.items, self.markets
    local a = { [items[1]] = 100 + (k % 7) * 0.5 }
    if k >= STARTS_AT or tierIndex > 1 then a[items[2]] = 50 + k % 3 end
    if k <= STOPS_AT then a[items[3]] = 20 end
    -- Market B trades nothing at every third sample, but stays a market.
    local prices = { [markets.A.id] = a, [markets.B.id] = k % 3 ~= 0 and { [items[1]] = 200 + k % 5 } or {} }
    if k <= GONE_AT or tierIndex > 1 then prices[markets.C.id] = { [items[1]] = 7.5 } end
    return prices
end

---Fills the history; checks the third item and market C are dropped when they should be.
function PriceHistorySaveTest:fill()
    PriceHistory:clear()
    local fine, coarse = PriceHistory.tiers[1], PriceHistory.tiers[2]
    local A, C, third = self.markets.A.id, self.markets.C.id, self.items[3]
    local keptAfterRing
    for k = 1, FINE_SAMPLES do
        PriceHistory:record(fine, NOW - (FINE_SAMPLES - k) * fine.step, self:pricesAt(k, 1))
        if k == STOPS_AT + fine.keep - 1 then keptAfterRing = fine.series[A][third] ~= nil end
    end
    for k = 1, COARSE_SAMPLES do
        PriceHistory:record(coarse, NOW - (COARSE_SAMPLES - k) * coarse.step, self:pricesAt(k, 2))
    end
    fine.nextAt, coarse.nextAt = NOW + fine.step, NOW + coarse.step
    Marketplace.time, PriceHistory.lastNow = NOW, NOW
    self:check(keptAfterRing and fine.series[A][third] == nil,
        "an item without a price is kept while the ring still holds one of its prices, then dropped")
    self:check(fine.series[C] == nil and coarse.series[C] ~= nil, "a market that is gone is dropped")
end

---What the history holds of each market's items, by the market's seed: every kept sample of each
---tier, and `read` over a day and over 30 days.
local function snapshot()
    local out = {}
    for entity, seed in Registry:view(CoreComponents.Seed) do
        local parts = {}
        for t, tier in ipairs(PriceHistory.tiers) do
            local items = tier.series[entity.id] or {}
            local ids = {}
            for itemId in pairs(items) do ids[#ids + 1] = itemId end
            table.sort(ids)
            for _, itemId in ipairs(ids) do
                local values, samples = items[itemId], {}
                for k = math.max(1, tier.count - tier.keep + 1), tier.count do
                    local slot = (k - 1) % tier.keep + 1
                    samples[#samples + 1] = string.format("%g@%g", values[slot] or 0, tier.times[slot])
                end
                parts[#parts + 1] = string.format("t%d i%d last %d: %s", t, itemId, values.last,
                    table.concat(samples, " "))
                for _, span in ipairs({ 24 * 3600, 30 * 24 * 3600 }) do
                    local read = PriceHistory:read(entity.id, itemId, span, 48)
                    local cells = {}
                    for b = 1, 48 do cells[b] = read[b] and string.format("%.3f", read[b]) or "-" end
                    parts[#parts + 1] = table.concat(cells, ",")
                end
            end
        end
        out[seed:getSeed()] = table.concat(parts, "\n")
    end
    return out
end

---An empty world, begun (`SaveGame.begin`): only what is made after is saved. It generates nothing.
local function beginWorld()
    Registry:clear()
    PriceHistory:clear()
    SaveGame.begin()
    SaveGame.markGenerated()
end

local function sectionBytes()
    for _, s in ipairs(SaveGame.collect()) do
        if s.id == SECTION then return SaveFile.encode(s.data), s.data end
    end
    return nil
end

function PriceHistorySaveTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    local dir = Config.paths.files .. "saves/test/"
    local path = dir .. "pricehistory" .. SaveGame.EXTENSION
    self.items = { 1, 2, 3 }
    for _, id in ipairs(self.items) do
        self:check(Items:getDefinition(id) ~= nil, "the game has item %d", id)
    end
    beginWorld()
    self.markets = {}
    for name, seed in pairs(SEEDS) do
        local market = Entity.Create("Market " .. name)
        -- The seed tells it apart; the hull is what makes it saved (a seed alone doesn't).
        market:add(CoreComponents.Seed(seed))
        market:add(CoreComponents.Health(100))
        self.markets[name] = market
    end
    self:fill()

    local before = snapshot()
    local bytes, data = sectionBytes()
    if not self:check(bytes ~= nil, "the price history is saved") then return self:finish() end
    local prices, priceBytes = 0, 0
    for _, tier in ipairs(data.tiers) do
        for _, market in ipairs(tier.markets) do
            for _, item in ipairs(market.items) do
                prices, priceBytes = prices + #item.prices, priceBytes + #SaveFile.encode(item.prices)
            end
        end
    end
    Log.Info("PriceHistorySaveTest: the section is %d bytes, %d prices in %d of them", #bytes, prices, priceBytes)
    self:check(prices > 0 and priceBytes < 4 * prices, "a price takes under 4 bytes (%d prices, %d bytes)", prices,
        priceBytes)
    SaveGame.save(path, { info = { name = "price history" } })

    -- The round trip, with an item the game doesn't have added to the save.
    local save, err = SaveGame.read(path)
    if not self:check(save ~= nil, "the save reads: %s", tostring(err)) then return self:finish() end
    local saved = save.sections[SECTION]
    local first = saved and saved.data.tiers[1].markets[1]
    if first then first.items[#first.items + 1] = { item = "Nowhere.Unobtainium", from = 1, prices = { 9 } } end
    beginWorld()
    local ctx = SaveGame.restore(save)
    local lines = table.concat(ctx:reportLines(), "; ")
    self:check(lines:find("Unobtainium", 1, true) ~= nil and not lines:find("did not load", 1, true),
        "the item the game doesn't have is reported, and the section loads (%s)", lines)
    local after = snapshot()
    local same, count = true, 0
    for seed, text in pairs(before) do
        count = count + 1
        if after[seed] ~= text then
            same = false
            Log.Warn("PriceHistorySaveTest: market %d reads differently after the load", seed)
        end
    end
    self:check(same and count == 3, "every market's items read the same after the load (%d markets)", count)
    self:check(sectionBytes() == bytes, "the section saves to the same bytes after the load")

    self:checkDamage(path)
    self:finish()
end

---A damaged section: a tier with a sample time missing, a tier that isn't a table, and a price that
---isn't a number. The load keeps what it can and doesn't fail.
function PriceHistorySaveTest:checkDamage(path)
    local save = SaveGame.read(path)
    local tiers = save and save.sections[SECTION] and save.sections[SECTION].data.tiers
    if not self:check(tiers ~= nil, "the save reads again") then return end
    tiers[1].times[#tiers[1].times] = nil
    local market = tiers[2].markets[1]
    if market and market.items[1] then market.items[1].prices[1] = "high" end
    tiers[3] = "not a tier"
    beginWorld()
    local ctx = SaveGame.restore(save)
    local lines = table.concat(ctx:reportLines(), "; ")
    local fine, coarse = PriceHistory.tiers[1], PriceHistory.tiers[2]
    self:check(not lines:find("did not load", 1, true), "a damaged section loads (%s)", lines)
    self:check(fine.count == 0 and next(fine.series) == nil, "a tier whose times don't match its count starts over")
    self:check(coarse.count == COARSE_SAMPLES and next(coarse.series) ~= nil,
        "the other tier loads, a price that isn't a number read as none")
end

function PriceHistorySaveTest:finish()
    Log.Info("PriceHistorySaveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PriceHistorySaveTest
