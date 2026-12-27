-- Checks agreements and what leaders say to them (`Shared/Diplomacy/Accords`, `Weigh`, `CivAccordProcess`), without a
-- scene: the same facts give the same answer; every way out an "almost" offers would be signed; a leader answers the
-- player as another realm in the same place; trade rights run their time, go on, or end after notice with both words
-- kept; a truce stops the fighting and the war goes on or ends after it; a war on a partner is a broken word that
-- everyone counts, which fades; and what runs keeps its hours when the game begins.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/diplomacy.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Diplomacy/AccordsTest
local Application = require("States.Application")
local History = require("Shared.History")
local Accords = require("Shared.Diplomacy.Accords")
local PlayerParty = require("Shared.Diplomacy.PlayerParty")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Weigh = require("Shared.Diplomacy.Weigh")

---@class AccordsTest: Application
local AccordsTest = Subclass("AccordsTest", Application)

function AccordsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("AccordsTest: FAILED: " .. what, ...)
    end
    return ok
end

local function told(model, answer, you)
    local parts = { answer.answer, string.format("%.6f", answer.score) }
    for _, reason in ipairs(answer.reasons) do parts[#parts + 1] = Told.reason(model, reason, you) end
    for _, way in ipairs(answer.missing) do parts[#parts + 1] = way.text end
    return table.concat(parts, "|")
end

---Every living pair of neighbours, in order.
local function pairsOf(model)
    local out = {}
    for _, f in ipairs(model.factions) do
        for _, other in ipairs(f.alive and Standing.neighbours(model, f.id) or {}) do out[#out + 1] = { f.id, other } end
    end
    return out
end

function AccordsTest:answers(model)
    local counts = { yes = 0, almost = 0, no = 0 }
    for _, pair in ipairs(pairsOf(model)) do
        for _, kind in ipairs(Accords.ORDER) do
            if kind == "trade" or kind == "truce" then
                local deal = Weigh.plain(pair[1], pair[2], kind)
                local answer = Weigh.answer(model, deal, pair[2])
                counts[answer.answer] = counts[answer.answer] + 1
                self:check(told(model, answer, pair[1]) == told(model, Weigh.answer(model, deal, pair[2]), pair[1]),
                    "%s of %d to %d reads alike twice", kind, pair[1], pair[2])
                for _, way in ipairs(answer.missing) do
                    local changed = Weigh.copy(deal)
                    for k, v in pairs(way.give or {}) do changed.give[k] = v end
                    self:check(Weigh.signs(model, changed, pair[2]), "\"%s\" makes the deal", way.text)
                end
                self:check(answer.answer ~= "no" or answer.main ~= nil, "a no has a reason")
            end
        end
    end
    self:check(counts.yes + counts.almost > 0 and counts.no > 0, "leaders differ (%d yes, %d almost, %d no)",
        counts.yes, counts.almost, counts.no)
end

---A leader's answer to the player, whose faction is put in another's place.
function AccordsTest:alike(model)
    local pair
    for _, p in ipairs(pairsOf(model)) do
        if not pair and Standing.tie(model, p[1], p[2]) == "peace" then pair = p end
    end
    local deal = Weigh.plain(pair[1], pair[2], "trade")
    local _, before = Weigh.signs(model, deal, pair[2])
    local faction, player = model.factions[pair[1]], model.player
    faction.player, model.player = true, { standing = {}, faction = pair[1] }
    local _, after = Weigh.signs(model, deal, pair[2])
    faction.player, model.player = nil, player
    self:check(math.abs(before - after) < 1e-9, "a leader answers the player as a realm (%.3f, %.3f)", before, after)
end

function AccordsTest:trade(model)
    local a, b
    for _, p in ipairs(pairsOf(model)) do
        if not a and Standing.tie(model, p[1], p[2]) == "peace" then a, b = p[1], p[2] end
    end
    local process, span = model:process("accord"), Accords.span(model)
    local accord = Accords.sign(model, Weigh.plain(a, b, "trade"))[1]
    self:check(Accords.find(model, b, a, "trade") == accord and #Accords.list(model, a, b) == 1, "it is in force")
    self:check(math.abs(Accords.left(model, accord) - Accords.RUNS) < 1e-6, "it runs its time")
    self:check(Accords.giveNotice(model, accord, a) and Accords.left(model, accord) <= Accords.NOTICE, "notice ends it")
    self:check(not Accords.giveNotice(model, accord, b), "notice is given once")
    local kept = Accords.word(model, a).kept
    model.year = model.year + 1.01 * span
    process:expire(model)
    self:check(not Accords.find(model, a, b, "trade") and Accords.word(model, a).kept == kept + 1, "both kept their word")
    -- Broken.
    local _, before = Weigh.signs(model, Weigh.plain(a, b, "trade"), b)
    accord = Accords.sign(model, Weigh.plain(a, b, "trade"))[1]
    Accords.breakWord(model, accord, a)
    local third
    for _, id in ipairs(Standing.neighbours(model, a)) do if id ~= b then third = third or id end end
    self:check(Accords.word(model, a).broke == 1, "a broken word is counted")
    local _, after = Weigh.signs(model, Weigh.plain(a, b, "trade"), b)
    self:check(after < before - 0.3, "the one it was given to trusts them less (%.2f, %.2f)", before, after)
    if third then
        local heard = false
        for _, reason in ipairs(Standing.reasons(model, third, a)) do heard = heard or reason.key == "brokeWord" end
        self:check(heard, "so does everyone")
    end
    model.year = model.year + Standing.FADES * span
    local still = false
    for _, reason in ipairs(Standing.reasons(model, b, a)) do
        still = still or reason.key == "brokeWord" or reason.key == "brokeOurs"
    end
    self:check(not still, "it fades")
    -- Asked again only after a while.
    Accords.refused(model, a, b, "trade")
    self:check(not Accords.mayAsk(model, a, b, "trade"), "nobody asks twice in a short time")
    model.year = model.year + (Standing.FADES + 0.1) * span
    self:check(Accords.mayAsk(model, a, b, "trade"), "but later")
end

function AccordsTest:truce(model)
    local process, diplomacy = model:process("accord"), model:process("diplomacy")
    local a, b
    for _, p in ipairs(pairsOf(model)) do
        if not a and Standing.tie(model, p[1], p[2]) == "peace" then a, b = p[1], p[2] end
    end
    local fa, fb = model.factions[a], model.factions[b]
    self:check(Weigh.answer(model, Weigh.plain(a, b, "truce"), b).never, "no truce without a fight")
    local trade = Accords.sign(model, Weigh.plain(a, b, "trade"))[1]
    diplomacy:declare(model, fa, fb, { [a] = 1, [b] = 1 }, 1, nil, { fa.ruler })
    self:check(trade and not Accords.find(model, a, b, "trade") and Accords.word(model, a).broke > 0,
        "a war on a partner breaks the word")
    self:check(Weigh.answer(model, Weigh.plain(a, b, "trade"), b).answer == "no", "no trade in a war")
    self:check(model:atWar(a, b), "they fight")
    Accords.sign(model, Weigh.plain(a, b, "truce"))
    self:check(not model:atWar(a, b) and Standing.tie(model, a, b) == "truce", "a truce stops it")
    local relation = model:relation(a, b)
    relation.weariness = 0
    model.year = model.year + (Accords.TRUCE + 0.1) * Accords.span(model)
    process:expire(model)
    self:check(model:atWar(a, b), "after it a fresh war goes on")
    Accords.sign(model, Weigh.plain(a, b, "truce"))
    relation.weariness = 1.5
    relation.start = { [a] = { systems = 20, fleet = 1e6 }, [b] = { systems = 20, fleet = 1e6 } }
    model.year = model.year + (Accords.TRUCE + 0.1) * Accords.span(model)
    process:expire(model)
    self:check(not model:atWar(a, b) and not relation.war, "one both are tired of ends")
end

function AccordsTest:playing(model)
    local a, b
    for _, p in ipairs(pairsOf(model)) do
        if not a and Standing.tie(model, p[1], p[2]) == "peace" then a, b = p[1], p[2] end
    end
    local accord = Accords.sign(model, Weigh.plain(a, b, "trade"))[1]
    local left = Accords.left(model, accord)
    Accords.play(model)
    self:check(math.abs(Accords.left(model, accord) - left) < 1e-6, "what runs keeps its hours when the game begins")
    self:check((accord.till - model.year) * 8766 <= Accords.RUNS + 1e-6, "an hour is an hour of play")
    Accords.play(model)
    self:check(math.abs(Accords.left(model, accord) - left) < 1e-6, "once")
    -- The player alone.
    local alone = PlayerParty.update(model, { given = "Mira", family = "Voss", fleet = 1, treasury = 90000,
        stations = {}, hostile = { [a] = true } })
    self:check(alone.id == Standing.ALONE and Standing.tie(model, a, Standing.ALONE) == "war", "the player has an enemy")
    local deal = Weigh.plain(Standing.ALONE, a, "truce")
    local answer = Weigh.answer(model, deal, a)
    self:check(answer.answer ~= "yes" and #answer.missing > 0, "who wants something for a truce (%s)", answer.answer)
    if answer.missing[1] then
        for k, v in pairs(answer.missing[1].give) do deal.give[k] = v end
        self:check(Weigh.answer(model, deal, a).answer == "yes", "and signs for it")
        local signed = Accords.sign(model, deal)[1]
        self:check(Standing.tie(model, a, Standing.ALONE) == "truce", "the player has a truce")
        signed.renew[Standing.ALONE] = true
        model.year = model.year + 2.1 * Accords.span(model)
        model:process("accord"):expire(model)
        self:check(not Accords.find(model, a, Standing.ALONE, "truce"), "which ends")
    end
end

function AccordsTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, 21, 400, { systems = 60, legends = false })
    model.accords, model.truces = nil, nil
    self:answers(model)
    self:alike(model)
    self:trade(model)
    self:truce(model)
    self:playing(model)
    model:run(20, 1)
    Log.Info("AccordsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AccordsTest
