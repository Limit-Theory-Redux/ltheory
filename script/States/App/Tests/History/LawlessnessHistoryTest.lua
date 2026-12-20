-- Checks order and piracy in the history (`Shared/History/Civ/OrderProcess`, doc/script/law.md and
-- doc/script/history.md#order-and-piracy), without a game:
-- - a held system's order follows the security its owner pays; one no one holds sinks; piracy grows
--   where order is low and falls where it is high, and roams along the links;
-- - lawlessness feeds back: a lawless system's stations make less, its link carries less trade, and it
--   is harder to settle;
-- - a faction pays for security as far as it pays back: more where piracy is high, between 1 and 10 %
--   of its tax in all, nothing when broke;
-- - a haven rises in a lawless system no one holds beside a held one, becomes a pirate realm (a
--   `Freehold`, marauders in the live game, keeping its own space orderly and taking a toll), and falls
--   when the system is taken, leaving a den to find;
-- - a whole history keeps order and piracy in range, has systems fall into lawlessness and be cleared,
--   tells it in words, comes out the same from the same seed, and the process costs little of a year:
--   a long history (3,000 years of 1,000 systems) runs well inside five minutes.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/LawlessnessHistoryTest
local Application = require("States.Application")
local History = require("Shared.History")
local Order = require("Shared.History.Civ.OrderProcess")
local Narrator = require("Shared.History.Narrator")
local NameCulture = require("Shared.History.NameCulture")
local Seeder = require("Shared.History.Seeder")

---@class HistoryLawlessnessTest: Application
local LawlessnessTest = Subclass("HistoryLawlessnessTest", Application)

-- The long history's budget, seconds (the plan's: thousands of years in under five minutes).
local LONG_BUDGET_S = 300
-- The most of a year the order process may take.
local ORDER_SHARE = 0.1

function LawlessnessTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("LawlessnessHistoryTest: FAILED: " .. what, ...)
    end
    return ok
end

---A model of `count` systems in a row, each linked to the next, with one faction holding stations in
---the systems listed in `held` (and controlling them).
local function row(seed, count, held)
    local model = History.standard({ seed = seed })
    for id = 1, count do
        local s = {
            id = id, x = id * 10, y = 0, links = {}, owner = nil, holdings = {}, freeStations = 0, freePop = 0,
            contested = false, stations = 0, pop = 0, credits = 0, habitability = 0.8, capital = false,
            danger = 0, colonies = {},
        }
        model.systems[id] = s
        s.worlds = model:worldsFor(s)
    end
    for id = 1, count - 1 do model:link(model.systems[id], model.systems[id + 1]) end
    local faction = model:found(nil)
    faction.treasury = 1e12
    for _, id in ipairs(held or {}) do
        local s = model.systems[id]
        model:settle(s, faction, 6)
        s.owner = faction.id
    end
    model:changed()
    return model, faction
end

function LawlessnessTest:order()
    local model, faction = row(3, 3, { 1 })
    local process = model:process("order")
    local held, free = model.systems[1], model.systems[3]
    Order.ensure(held)
    Order.ensure(free)
    -- Trade through all three, for pirates to take.
    model.market = { flow = { 10, 10, 10 } }
    -- Paid in full, the held system's order climbs; unpaid it settles at the base; no one's sinks.
    held.security = Order.securityNeed(model, held)
    for _ = 1, 20 do process:step(model, 1) end
    local paid = held.order
    self:check(paid > 0.85, "a held system paid for in full grows orderly (%.2f)", paid)
    self:check(free.order < 0.05, "a system no one holds sinks into disorder (%.2f)", free.order)
    self:check(held.piracy < 0.1, "piracy falls where order is high (%.2f)", held.piracy)
    self:check(free.piracy > 0.3, "piracy grows where no one keeps order (%.2f)", free.piracy)
    held.security = 0
    for _ = 1, 20 do process:step(model, 1) end
    self:check(math.abs(held.order - process.heldBase) < 0.05, "unpaid, a holder keeps only the base order (%.2f)",
        held.order)
    -- Piracy roams: the middle system, between a lawless one and an orderly one, takes some.
    local mid = model.systems[2]
    local before = mid.piracy
    free.piracy, mid.piracy = 1, 0
    process:step(model, 0.1)
    self:check(mid.piracy > 0, "piracy roams along the links (%.3f, was %.3f)", mid.piracy, before)
    -- Wild space with no trade through it stays quiet: its piracy drains away.
    local wild = row(5, 3, {})
    local w = wild:process("order")
    for _, s in ipairs(wild.systems) do Order.ensure(s) s.piracy = 0.5 end
    for _ = 1, 20 do w:step(wild, 1) end
    self:check(wild.systems[2].piracy < 0.2, "piracy drains from wild space with nothing to take (%.2f)",
        wild.systems[2].piracy)
    -- Roaming moves piracy along the links; it makes none.
    local still = row(5, 3, {})
    local r = still:process("order")
    r.piracyGrowth, r.piracyFall = 0, 0
    local sum0, sum1 = 0, 0
    for i, s in ipairs(still.systems) do Order.ensure(s) s.piracy = i == 1 and 0.8 or 0.1 sum0 = sum0 + s.piracy end
    r:step(still, 1)
    for _, s in ipairs(still.systems) do sum1 = sum1 + s.piracy end
    self:check(math.abs(sum1 - sum0) < 1e-9 and still.systems[2].piracy > 0.1,
        "roaming moves piracy and makes none (%.3f -> %.3f)", sum0, sum1)
    -- Stepped in tenths, a year comes out about as one step of a year.
    local a = row(4, 3, { 1 })
    local b = row(4, 3, { 1 })
    for _, m in ipairs({ a, b }) do
        for _, s in ipairs(m.systems) do Order.ensure(s) end
        m.systems[1].security = Order.securityNeed(m, m.systems[1]) * 0.5
    end
    a:process("order"):step(a, 1)
    for _ = 1, 10 do b:process("order"):step(b, 0.1) end
    self:check(math.abs(a.systems[1].order - b.systems[1].order) < 0.02,
        "a year in tenths comes out like a year (%.3f against %.3f)", b.systems[1].order, a.systems[1].order)
end

function LawlessnessTest:feedback()
    -- Output: two equal systems, one lawless, after a step of the economy.
    local model = row(5, 3, { 1, 3 })
    local a, c = model.systems[1], model.systems[3]
    a.order, a.piracy, c.order, c.piracy = 1, 0, 0, 1
    a.credits, c.credits = 0, 0
    model:process("economy"):step(model, 1)
    self:check(c.credits < a.credits * 0.7, "a lawless system's stations make less (%.0f against %.0f)", c.credits,
        a.credits)
    -- Trade: the same gap in price carries less along a link between lawless systems.
    local function carried(lawless)
        local m = row(6, 2, {})
        local market = m:process("market")
        local data = market:ensure(m)
        local G = #market.Goods
        for _, s in ipairs(m.systems) do s.order, s.piracy = lawless and 0 or 1, lawless and 1 or 0 end
        -- Metals cheap at the first, dear at the second.
        data.stock[2], data.price[2], data.price[G + 2] = 1000, 30, 70
        data.stock[G + 2] = 0
        market:trade(m, data, 0.1)
        return data.stock[G + 2]
    end
    local calm, wild = carried(false), carried(true)
    self:check(wild < calm, "a lawless link carries less (%.1f against %.1f)", wild, calm)
    -- Settling: a lawless system is harder.
    local m = row(7, 2, { 1 })
    local investment = m:process("investment")
    local target = m.systems[2]
    target.order, target.piracy = 1, 0
    local easy = investment:hardness(m, m.systems[1], target)
    target.order, target.piracy = 0, 1
    local hard = investment:hardness(m, m.systems[1], target)
    local settle = m.rates.lawlessSettle
    self:check(settle > 0 and math.abs(hard - easy * (1 + settle)) < 1e-6 * easy,
        "a lawless system is harder to settle by the rate (%.2f against %.2f, x%.2f)", hard, easy, 1 + settle)
end

function LawlessnessTest:security()
    local model, faction = row(8, 4, { 1, 3 })
    local quiet, wild = model.systems[1], model.systems[3]
    quiet.piracy, wild.piracy = 0.05, 0.8
    local investment = model:process("investment")
    local held = model:holdingsByFaction()[faction.id]
    local before = faction.treasury
    investment:security(model, faction, held, 1)
    self:check(wild.security > quiet.security, "a faction pays more where piracy is high (%.0f against %.0f)",
        wild.security, quiet.security)
    self:check(wild.security <= Order.securityNeed(model, wild) + 1e-6, "and no more than full order costs")
    self:check(faction.treasury < before, "security comes out of the treasury")
    -- In all between the floor and the cap of its tax.
    local tax = 0
    for _, entry in ipairs(held) do tax = tax + entry[2].stations * model.rates.stationTax end
    local spent = quiet.security + wild.security
    self:check(spent <= tax * investment.securityCap + 1e-6 and spent >= tax * investment.securityFloor * 0.99,
        "security stays between %.0f%% and %.0f%% of tax (%.1f%%)", investment.securityFloor * 100,
        investment.securityCap * 100, spent / tax * 100)
    -- A broke faction pays nothing.
    faction.treasury = 0
    investment:security(model, faction, held, 1)
    self:check(wild.security == 0, "a broke faction pays for no security (%.0f)", wild.security)
    -- A broke faction with no stations of its own left (so no tax) in a system that still holds others'
    -- stations: it gets no security for free.
    wild.stations, wild.security = 3, 0
    for _, entry in ipairs(held) do entry[2].stations = 0 end
    investment:security(model, faction, held, 1)
    self:check(wild.security == 0 and faction.treasury == 0,
        "a broke faction with no stations of its own pays for no security (%s, treasury %s)",
        tostring(wild.security), tostring(faction.treasury))
end

function LawlessnessTest:havens()
    local model, faction = row(9, 3, { 1 })
    local process = model:process("order")
    local den = model.systems[2]
    local function havenEvents(outcome)
        local n = 0
        for _, e in ipairs(model.events) do
            if e.kind == model.Kind.Haven and e.place == den.id and e.outcome == outcome then n = n + 1 end
        end
        return n
    end
    -- Lawless and beside a held system: a haven, in time.
    for _, s in ipairs(model.systems) do Order.ensure(s) end
    den.piracy = 0.9
    for _ = 1, process.havenYears + 2 do
        den.piracy = math.max(den.piracy, 0.9)
        model.year = model.year + 1
        process:step(model, 1)
    end
    self:check(den.haven ~= nil and havenEvents("rose") == 1, "a haven rises after %d lawless years (%s)",
        process.havenYears, tostring(den.haven))
    -- It grows into a pirate realm.
    process:freehold(model, den)
    local realm = model.factions[den.owner]
    self:check(Order.isFreehold(realm), "the haven becomes a pirate realm (%s)", realm and realm.name)
    self:check(realm and NameCulture.KindOfPolity[realm.culture.polity] == "Marauders"
        and Seeder.kindOf(realm) == Enums.FactionType.Marauders, "a pirate realm is marauders in the live game")
    self:check(havenEvents("realm") == 1, "its rise is told")
    -- It keeps its own space orderly, and takes a toll on the trade through it.
    local treasury = realm.treasury
    model.market = model.market or {}
    model.market.flow = { 0, 100, 0 }
    den.security = 0
    for _ = 1, 10 do process:step(model, 1) end
    self:check(den.order > process.heldBase, "a pirate realm keeps order in its own space (%.2f)", den.order)
    self:check(realm.treasury > treasury, "and takes a toll on the trade through it (%.0f to %.0f)", treasury, realm.treasury)
    -- Taken by its neighbour, the haven falls and leaves a den.
    model:release(den, realm.id)
    model:settle(den, faction, 2)
    den.owner = faction.id
    model:changed()
    process:step(model, 1)
    self:check(den.haven == nil and havenEvents("fell") == 1, "a haven taken falls")
    local found = false
    for _, r in ipairs(model.remnantsAt[den.id] or {}) do found = found or r.kind == model.Remnant.Haven end
    self:check(found, "and leaves a den to find")
    -- With no prey beside it, no haven rises.
    local lone = row(10, 3, {})
    local p = lone:process("order")
    for _, s in ipairs(lone.systems) do Order.ensure(s) s.piracy = 0.9 end
    for _ = 1, p.havenYears + 2 do p:step(lone, 1) end
    self:check(lone.systems[2].haven == nil, "no haven rises where there is nothing to raid")
end

function LawlessnessTest:whole()
    local years, systems = 600, 400
    local a = History.runOnGalaxy(nil, 21, years, { systems = systems })
    local b = History.runOnGalaxy(nil, 21, years, { systems = systems })
    local inRange, same, lawlessNow = true, true, 0
    for i, s in ipairs(a.systems) do
        inRange = inRange and s.order >= 0 and s.order <= 1 and s.piracy >= 0 and s.piracy <= 1
        same = same and s.order == b.systems[i].order and s.piracy == b.systems[i].piracy
        if Order.lawlessness(s) > 0.5 then lawlessNow = lawlessNow + 1 end
    end
    self:check(inRange, "order and piracy stay within 0..1")
    self:check(same, "the same seed gives the same order and piracy")
    local counts, told = {}, true
    for _, e in ipairs(a.events) do
        if e.kind == a.Kind.Lawless or e.kind == a.Kind.Cleared or e.kind == a.Kind.Haven then
            counts[e.kind] = (counts[e.kind] or 0) + 1
            local line = Narrator.line(a, e)
            told = told and line ~= e.kind and #line > 10
        end
    end
    local held, orderHeld, orderFree, free = 0, 0, 0, 0
    for _, s in ipairs(a.systems) do
        if s.owner then held, orderHeld = held + 1, orderHeld + s.order
        else free, orderFree = free + 1, orderFree + s.order end
    end
    Log.Info("LawlessnessHistoryTest: %d years of %d systems: %d lawless, %d cleared, %d haven events; %d lawless now; "
        .. "mean order held %.2f (%d), free %.2f (%d)", years, systems, counts.lawless or 0, counts.cleared or 0,
        counts.haven or 0, lawlessNow, orderHeld / math.max(held, 1), held, orderFree / math.max(free, 1), free)
    self:check((counts.lawless or 0) > 0, "systems fall into lawlessness (%d)", counts.lawless or 0)
    self:check((counts.cleared or 0) > 0, "and are cleared again (%d)", counts.cleared or 0)
    self:check(told, "each is told in words")
    self:check(held == 0 or free == 0 or orderHeld / held > orderFree / free,
        "held space is more orderly than space no one holds")
end

function LawlessnessTest:cost()
    local years, systems = 3000, 1000
    local clock = os.clock()
    local model = History.runOnGalaxy(nil, 33, years, { systems = systems, model = { profile = true } })
    local spent = os.clock() - clock
    local total, order = 0, model.timings and model.timings.order or 0
    for _, t in pairs(model.timings or {}) do total = total + t end
    Log.Info("LawlessnessHistoryTest: %d years of %d systems in %.1f s; order %.2f s (%.1f%% of the processes)",
        years, systems, spent, order, total > 0 and order / total * 100 or 0)
    self:check(spent < LONG_BUDGET_S, "%d years of %d systems run in under %d s (%.1f)", years, systems, LONG_BUDGET_S, spent)
    self:check(total > 0 and order / total <= ORDER_SHARE, "the order process takes at most %.0f%% of a year (%.1f%%)",
        ORDER_SHARE * 100, total > 0 and order / total * 100 or 0)
end

function LawlessnessTest:onInit()
    self.passed, self.failed = 0, 0
    for _, part in ipairs({ "order", "feedback", "security", "havens", "whole", "cost" }) do
        local ok, err = pcall(self[part], self)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("LawlessnessHistoryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return LawlessnessTest
