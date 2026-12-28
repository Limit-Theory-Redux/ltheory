-- Checks agreements and what leaders say to them (`Shared/Diplomacy/Accords`, `Weigh`, `CivAccordProcess`), without a
-- scene: the same facts give the same answer; every way out an "almost" offers would be signed; a leader answers the
-- player as another realm in the same place; trade rights run their time, go on, or end after notice with both words
-- kept; a truce stops the fighting and the war goes on or ends after it; a war on a partner is a broken word that
-- everyone counts, which fades; what runs keeps its hours when the game begins; what the player agreed on alone goes
-- with them into their faction, and is over when they are someone else; and leaders make deals with each other and
-- offer one to the player when their own reasons say so, not again after a no, and never when told not to ask. What a
-- leader says is one of their reasons, with every name filled in.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/diplomacy.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Diplomacy/AccordsTest
local Application = require("States.Application")
local History = require("Shared.History")
local Accords = require("Shared.Diplomacy.Accords")
local PlayerParty = require("Shared.Diplomacy.PlayerParty")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Voice = require("Shared.Diplomacy.Voice")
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
        for _, other in ipairs(f.alive and Standing.neighbours(model, f.id) or {}) do
            out[#out + 1] = { f.id, other }
        end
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

---What leaders say to a caller and to a deal.
function AccordsTest:speaks(model)
    local function whole(line) return #line > 0 and not line:find("[{}]") end
    for _, pair in ipairs(pairsOf(model)) do
        self:check(whole(Voice.greeting(model, pair[2], pair[1])), "a leader greets the caller")
        for _, kind in ipairs(Accords.ORDER) do
            local answer = Weigh.answer(model, Weigh.plain(pair[1], pair[2], kind), pair[2])
            self:check(whole(Voice.answer(model, pair[2], answer)), "a leader answers in words")
        end
    end
    local pair = pairsOf(model)[1]
    local gift = { from = pair[1], to = pair[2], terms = {}, give = { credits = 1000 }, take = {} }
    local answer = Weigh.answer(model, gift, pair[2])
    self:check(answer.answer ~= "yes" or Voice.answer(model, pair[2], answer):find("gift"), "a gift is called one")
end

---A leader's answer to the player, whose faction is put in another's place: one the leader does not fear, as no
---realm fears the player's (`Standing.fear`).
function AccordsTest:alike(model)
    local pair
    for _, p in ipairs(pairsOf(model)) do
        if not pair and Standing.tie(model, p[1], p[2]) == "peace" and Standing.fear(model, p[2]) ~= p[1] then
            pair = p
        end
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

---The player alone, their faction, and another person after them.
function AccordsTest:moving(model)
    local a
    for _, f in ipairs(model.factions) do
        if not a and f.alive and Standing.tie(model, f.id, Standing.ALONE) == "peace" then a = f.id end
    end
    local alone = { given = "Mira", family = "Voss", fleet = 1, treasury = 90000, stations = {} }
    PlayerParty.update(model, alone)
    Accords.sign(model, Weigh.plain(Standing.ALONE, a, "trade"))
    PlayerParty.update(model, alone)
    self:check(Accords.find(model, a, Standing.ALONE, "trade") ~= nil, "the player alone has trade rights")
    PlayerParty.update(model, { given = "Tamsin", family = "Orrel", fleet = 1, treasury = 10, stations = {} })
    self:check(not Accords.find(model, a, Standing.ALONE, "trade"), "whoever comes after them has not")
    local kept = Accords.sign(model, Weigh.plain(Standing.ALONE, a, "trade"))[1]
    Accords.remember(model, a, Standing.ALONE, "gaveGoods", 0.3, { good = 1 })
    PlayerParty.update(model, { given = "Tamsin", family = "Orrel", name = "Orrel Lines", fleet = 2, treasury = 10,
        stations = {}, home = 1 })
    local you = Standing.playerId(model)
    self:check(you ~= Standing.ALONE and Accords.find(model, a, you, "trade") == kept,
        "a faction they found has what they agreed on")
    Accords.breakWord(model, kept, a)
    local over = model.accords.told[#model.accords.told]
    self:check(over and over.how == "broken" and over.realm == a and over.by == a, "the player hears who broke it")
end

---Leaders ask each other and the player.
function AccordsTest:asking(model)
    local process, before = model:process("accord"), #Accords.of(model).list
    local hour = Accords.span(model)
    for _ = 1, 240 do
        model.year = model.year + hour / 6
        process:step(model, hour / 6)
    end
    self:check(#model.accords.list > before, "leaders make deals with each other (%d)", #model.accords.list)
    self:check(#model.accords.list <= 40, "but not all of them (%d)", #model.accords.list)
    -- One who fights the player, has lost its fleet and is tired of it.
    local you, foe = Standing.playerId(model), nil
    for _, f in ipairs(model.factions) do
        if not foe and f.alive and not f.player and Standing.tie(model, f.id, you) == "peace" then foe = f.id end
    end
    model.accords.offers = {}
    model.player.hostile = { [foe] = true }
    model.factions[you].fleet = 1000
    Accords.remember(model, foe, you, "goodDeeds", 0.6)
    process:offerPlayer(model)
    local offer = Accords.offered(model, foe)
    if not self:check(offer and offer.deal.terms[1].kind == "truce", "a weak enemy asks the player for a truce") then
        return
    end
    self:check(Weigh.signs(model, offer.deal, foe), "which it would sign")
    Accords.closeOffer(model, offer, "refused")
    process:offerPlayer(model)
    self:check(not Accords.offered(model, foe), "and not again after a no")
    model.accords.asked, model.accords.mute[foe] = {}, true
    process:offerPlayer(model)
    self:check(not Accords.offered(model, foe), "nor when told not to ask")
    model.accords.mute[foe] = nil
    process:offerPlayer(model)
    self:check(Accords.offered(model, foe) ~= nil, "else it does")
    model.year = model.year + hour
    process:expire(model)
    self:check(not Accords.offered(model, foe) and not Accords.mayAsk(model, foe, you, "truce"), "an offer lapses")
end

function AccordsTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, 21, 400, { systems = 60, legends = false })
    model.accords, model.truces = nil, nil
    self:answers(model)
    self:speaks(model)
    self:alike(model)
    self:trade(model)
    self:truce(model)
    self:playing(model)
    self:moving(model)
    self:asking(model)
    model:run(20, 1)
    Log.Info("AccordsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AccordsTest
