-- The law's books (`Shared/Law/LawLedger`, doc/script/law.md), headless: checks that the laws differ
-- by kind of state (kingdoms strict, guilds lax, marauders and lands with no law enforce nothing);
-- that fines and bounties are written by the rules, and a fine left unpaid past its grace becomes a
-- bounty; that a bounty doesn't decay in the first day and then decays by the law's share a day; the
-- wanted and hunted thresholds; paying a fine, and a bounty at the pay-off factor; the hulls a row
-- remembers; that stray hits within the tolerance don't count, one more does (once), and hits on an
-- enemy never do, while a fight that began lawful stays lawful; that an offence is reported after the
-- delay when a witness lives, and not at all when every witness died; and that a ledger is plain data
-- the history can save. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Factions/LawLedgerTest
local Application = require("States.Application")
local LawLedger = require("Shared.Law.LawLedger")

---@class LawLedgerTest: Application
local LawLedgerTest = Subclass("LawLedgerTest", Application)

local DAY = LawLedger.DAY_S

function LawLedgerTest:check(ok, what, ...)
    local text = string.format(what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("LawLedgerTest: ok - %s", text)
    else
        self.failed = self.failed + 1
        Log.Error("LawLedgerTest: FAILED: %s", text)
    end
    return ok
end

local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) * math.max(1, math.abs(b)) end

---Whether a value holds only what a save keeps: nil, booleans, numbers, strings and tables of them.
local function plain(value, depth)
    depth = depth or 0
    local t = type(value)
    if t == "nil" or t == "boolean" or t == "number" or t == "string" then return true end
    if t ~= "table" or depth > 8 then return false end
    for k, v in pairs(value) do
        if (type(k) ~= "string" and type(k) ~= "number") or not plain(v, depth + 1) then return false end
    end
    return true
end

function LawLedgerTest:laws()
    local kingdom, guild = LawLedger.lawFor("Kingdom"), LawLedger.lawFor("TradingGuild")
    local marauders, lawless = LawLedger.lawFor("Marauders"), LawLedger.lawFor(nil)
    self:check(kingdom.crimes.murder.bounty > guild.crimes.murder.bounty,
        "a kingdom's murder bounty is above a guild's (%d > %d)", kingdom.crimes.murder.bounty, guild.crimes.murder.bounty)
    self:check(kingdom.crimes.murder.bounty == 3900, "a kingdom's murder bounty is the rule's 3000 x 1.3 (%d)",
        kingdom.crimes.murder.bounty)
    self:check(kingdom.enforces == "realm" and guild.enforces == "stations",
        "a kingdom enforces its realm, a guild its stations (%s, %s)", kingdom.enforces, guild.enforces)
    self:check(kingdom.toleranceHits < guild.toleranceHits, "a kingdom forgives fewer stray hits (%d < %d)",
        kingdom.toleranceHits, guild.toleranceHits)
    self:check(marauders.enforces == "none" and lawless.enforces == "none", "marauders and no state enforce nothing")
    self:check(LawLedger.lawFor("Kingdom") == kingdom, "a kind's law is drawn once")
    local ledger = LawLedger.new()
    local row = LawLedger.record(ledger, marauders, { owner = "player", realm = 9, crime = "murder", at = 0 })
    self:check(row == nil and next(ledger.rows) == nil, "a law that enforces nothing writes nothing")
end

function LawLedgerTest:fines()
    local law = LawLedger.lawFor("Kingdom")
    local ledger = LawLedger.new()
    local row, standing = LawLedger.record(ledger, law, { owner = "player", realm = 7, crime = "assault", at = 100,
        system = 3, hull = "Solo" })
    self:check(row ~= nil and row.fine == 650 and row.bounty == 0, "an assault is fined by the rule (%s)",
        row and row.fine or "none")
    self:check(near(standing, 0.02), "and costs the rule's standing (%.3f)", standing)
    self:check(LawLedger.status(row, law) == "fined", "the offender is fined (%s)", LawLedger.status(row, law))
    self:check(row.lastSeen.system == 3 and row.lastSeen.at == 100, "the row knows where they were last seen")
    LawLedger.tick(ledger, function() return law end, 100 + law.fineGraceS - 1)
    self:check(row.fine == 650 and row.bounty == 0, "within its grace the fine stays a fine")
    LawLedger.tick(ledger, function() return law end, 100 + law.fineGraceS)
    self:check(row.fine == 0 and row.bounty == 650, "past its grace it becomes a bounty (%d)", row.bounty)

    -- A fine paid.
    local paid = LawLedger.new()
    LawLedger.record(paid, law, { owner = "player", realm = 7, crime = "assault", at = 0 })
    self:check(LawLedger.pay(paid, "player", 7, "fine") == 650 and next(paid.rows) == nil,
        "paying the fine clears the row")
end

function LawLedgerTest:bounties()
    local law = LawLedger.lawFor("Kingdom")
    local ledger = LawLedger.new()
    local lawOf = function() return law end
    local row = LawLedger.record(ledger, law, { owner = "faction:4", realm = 7, crime = "murder", at = 0 })
    self:check(row.bounty == 3900 and LawLedger.status(row, law) == "wanted", "a murder puts a bounty on them: wanted (%d)",
        row.bounty)
    LawLedger.tick(ledger, lawOf, DAY)
    self:check(row.bounty == 3900, "no decay in the first day (%d)", row.bounty)
    LawLedger.tick(ledger, lawOf, 11 * DAY)
    local want = 3900 * (1 - law.decayPerDay) ^ 10
    self:check(near(row.bounty, want, 1e-9), "then the law's share a day (%.1f, want %.1f)", row.bounty, want)
    LawLedger.record(ledger, law, { owner = "faction:4", realm = 7, crime = "murder", at = 11 * DAY })
    LawLedger.tick(ledger, lawOf, 11.5 * DAY)
    self:check(near(row.bounty, want + 3900, 1e-9), "a new offence adds, and stops the decay for a day (%.1f)", row.bounty)
    for i = 1, 5 do LawLedger.record(ledger, law, { owner = "faction:4", realm = 7, crime = "stationDestroyed", at = 12 * DAY + i }) end
    self:check(LawLedger.status(row, law) == "hunted", "past the hunters' threshold they are hunted (%d)", math.floor(row.bounty))
    local owed = row.bounty
    local credits = LawLedger.pay(ledger, "faction:4", 7, "bounty", law.payoffFactor)
    self:check(credits == math.floor(owed * law.payoffFactor + 0.5) and next(ledger.rows) == nil,
        "a pay-off outside the realm costs %.1f x the bounty (%d) and clears it", law.payoffFactor, credits)
    -- A bounty decays to nothing and the row goes.
    local gone = LawLedger.new()
    LawLedger.record(gone, law, { owner = "player", realm = 2, crime = "theft", at = 0 })
    LawLedger.tick(gone, lawOf, 400 * DAY)
    self:check(next(gone.rows) == nil, "a bounty left long enough decays away, and its row with it")
end

function LawLedgerTest:hulls()
    local law = LawLedger.lawFor("Kingdom")
    local ledger = LawLedger.new()
    for i, hull in ipairs({ "A", "B", "A", "C", "D", "E" }) do
        LawLedger.record(ledger, law, { owner = "player", realm = 1, crime = "assault", at = i, hull = hull })
    end
    local hulls = LawLedger.row(ledger, "player", 1).knownHulls
    self:check(#hulls == LawLedger.HULLS and hulls[1] == "E" and hulls[4] == "B",
        "a row remembers the last %d hulls, newest first, each once (%s)", LawLedger.HULLS, table.concat(hulls, ","))
end

function LawLedgerTest:tolerance()
    local law = LawLedger.lawFor("Kingdom") -- 3 hits forgiven in 10 s
    local watch = LawLedger.newWatch()
    local offences = 0
    for i = 1, law.toleranceHits do
        if LawLedger.hit(watch, law, 1, 2, i * 0.5) then offences = offences + 1 end
    end
    self:check(offences == 0, "%d stray hits in %d s don't count", law.toleranceHits, law.toleranceS)
    self:check(LawLedger.hit(watch, law, 1, 2, 2.5), "one more is an assault")
    self:check(not LawLedger.hit(watch, law, 1, 2, 3), "and it is reported once, not per hit")
    offences = 0
    for i = 1, law.toleranceHits do
        if LawLedger.hit(watch, law, 1, 2, 20 + i * 4) then offences = offences + 1 end
    end
    self:check(offences == 0, "hits spread out past the window start counting again")
    -- A fight that began as a crime goes on being watched when the sides turn hostile: its hits count on.
    for i = 1, 2 do LawLedger.hit(watch, law, 7, 8, i) end
    self:check(LawLedger.watching(watch, 7, 8, 12) and not LawLedger.watching(watch, 5, 6, 12),
        "the watch keeps the fights that began as crimes, and nothing of the others")
    offences = 0
    for i = 1, 10 do
        if LawLedger.watching(watch, 7, 8, 12 + i * 0.2) and LawLedger.hit(watch, law, 7, 8, 12 + i * 0.2) then
            offences = offences + 1
        end
    end
    self:check(offences == 1, "a fight that began as a crime stays one when the sides turn hostile (%d)", offences)
    self:check(not LawLedger.watching(watch, 7, 8, 14 + LawLedger.MEMORY_S + 10), "for %d s", LawLedger.MEMORY_S)
    -- Past the memory of every fight above (the last hits came at 32 s).
    LawLedger.due(watch, 40 + LawLedger.MEMORY_S, function() return true end)
    self:check(next(watch.hits) == nil, "and forgets them after")
end

function LawLedgerTest:witnesses()
    local law = LawLedger.lawFor("Kingdom")
    local watch = LawLedger.newWatch()
    local dead = {}
    local alive = function(id) return not dead[id] end
    LawLedger.witnessed(watch, { owner = "player", realm = 7, crime = "murder", at = 0 }, { 11, 12 }, law.reportDelayS)
    LawLedger.witnessed(watch, { owner = "player", realm = 7, crime = "assault", at = 0 }, { 13 }, law.reportDelayS)
    local reported = LawLedger.due(watch, law.reportDelayS - 1, alive)
    self:check(#reported == 0 and #watch.pending == 2, "nothing is reported before the delay (%d s)", law.reportDelayS)
    dead[11], dead[13] = true, true
    local silenced
    reported, silenced = LawLedger.due(watch, law.reportDelayS, alive)
    self:check(#reported == 1 and reported[1].crime == "murder", "a crime with a witness left alive is reported")
    self:check(silenced == 1 and #watch.pending == 0, "a crime whose only witness was killed is never reported")
    for realm = 7, 8 do
        for _, owner in ipairs({ "player", "faction:9" }) do
            LawLedger.witnessed(watch, { owner = owner, realm = realm, crime = "murder", at = 0 }, { 12 }, law.reportDelayS)
        end
    end
    LawLedger.drop(watch, "player", 7)
    reported = LawLedger.due(watch, law.reportDelayS, alive)
    local dropped = #reported == 3
    for _, offence in ipairs(reported) do dropped = dropped and not (offence.owner == "player" and offence.realm == 7) end
    self:check(dropped, "a realm that lets an offender off forgets what is still to be reported of it, and no more")
end

function LawLedgerTest:saving()
    local law = LawLedger.lawFor("Empire")
    local ledger = LawLedger.new()
    LawLedger.record(ledger, law, { owner = "player", realm = 3, crime = "murder", at = 5, system = 2, hull = "Solo" })
    LawLedger.record(ledger, law, { owner = "faction:9", realm = 3, crime = "theft", at = 6 })
    self:check(plain(ledger), "a ledger is plain data, as the history's save needs")
end

function LawLedgerTest:onInit()
    self.passed, self.failed = 0, 0
    self:laws()
    self:fines()
    self:bounties()
    self:hulls()
    self:tolerance()
    self:witnesses()
    self:saving()
    Log.Info("LawLedgerTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return LawLedgerTest
