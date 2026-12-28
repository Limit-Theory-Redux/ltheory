local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

-- Design: doc/script/law.md

---The law's books, as plain data with no entities in them, so they can be saved with the history and
---tested headless (`LawSystem` feeds them).
---
---- **The law** (`lawFor`): a realm's crimes and their costs, where it acts, its tolerance, witnesses
---  and decay, drawn from `Rulesets.Law.Standard` by its kind of state.
---- **A ledger** (`new`): one row per offender (an owner key: "player", "faction:<history id>", or a
---  live-only key) and realm (a history faction id, or a live-only key), with the `fine` owed, the
---  `bounty` on the offender's head, when the last offence was and where they were last seen, the hulls
---  they were seen in and `flags` (`protectedUntil`: a pirate realm's pass).
---- **A watch** (`newWatch`): the stray-hit tolerance per attacker and victim, and the offences waiting
---  for their witnesses to report them.
---@class LawLedger
local LawLedger = {}

-- Economy seconds in a day, for the decay.
LawLedger.DAY_S = 86400
-- Hulls a row remembers.
LawLedger.HULLS = 4
-- How long a watch remembers a fight that began as a crime (economy seconds): its later hits and a kill
-- within it are judged by how it began, not by the hostility the fight made.
LawLedger.MEMORY_S = 120

---@class LawCrime
---@field fine number
---@field bounty number
---@field standing number

---@class Law
---@field kind string The kind of state that keeps it
---@field strictness number
---@field enforces string "realm", "stations" or "none"
---@field crimes table<string, LawCrime>
---@field payoffFactor number
---@field decayPerDay number
---@field toleranceHits number
---@field toleranceS number
---@field witnessM number
---@field reportDelayS number
---@field fineGraceS number
---@field wantedBounty number
---@field huntedBounty number

local laws = {}

---`lawFor`, read from the ruleset.
local function readLaw(kind)
    local key = kind or "-"
    local rules = Rulesets.Law.Standard
    local context = GenerationContext()
    context:set("kind", kind or "-")
    local rng = RNG.Create(1)
    local function draw(name, default)
        local value = RuleEvaluator.evaluateOr(rng, rules[name], context, name, default)
        if type(value) == "table" and next(value) == nil then return default end -- ByType: no entry
        return value
    end
    local law = {
        kind = key,
        strictness = draw("strictness", 1),
        enforces = kind and draw("enforces", "realm") or "none",
        payoffFactor = draw("payoffFactor", 2),
        decayPerDay = draw("decayPerDay", 0.1),
        toleranceHits = draw("toleranceHits", 4),
        toleranceS = draw("toleranceS", 10),
        witnessM = draw("witnessM", 5000),
        reportDelayS = draw("reportDelayS", 8),
        fineGraceS = draw("fineGraceS", 1800),
        wantedBounty = draw("wantedBounty", 1000),
        huntedBounty = draw("huntedBounty", 20000),
        crimes = {},
    }
    if law.strictness <= 0 then law.enforces = "none" end
    for crime, cost in pairs(rules.crimes) do
        law.crimes[crime] = {
            fine = math.floor(cost.fine * law.strictness + 0.5),
            bounty = math.floor(cost.bounty * law.strictness + 0.5),
            standing = cost.standing * math.min(1, law.strictness),
        }
    end
    laws[key] = law
    return law
end

---A realm's law, by its kind of state (an `Enums.FactionType` name); a kind the ruleset leaves out
---takes the defaults, and nil is a land with no law ("none").
---@param kind string|nil
---@return Law
function LawLedger.lawFor(kind)
    return laws[kind or "-"] or readLaw(kind)
end

-- Ledgers --------------------------------------------------------------------------------------------

---@class LawRow
---@field owner string
---@field realm string|integer
---@field fine number
---@field fineAt number|nil When the oldest unpaid fine was set
---@field bounty number
---@field lastOffence number
---@field decayedAt number
---@field lastSeen { system: integer, at: number }
---@field knownHulls string[]
---@field offences integer
---@field flags table<string, any>

---@return { rows: table<string, LawRow> }
function LawLedger.new()
    return { rows = {} }
end

---@param owner string
---@param realm string|integer
---@return string
function LawLedger.key(owner, realm)
    return owner .. "@" .. tostring(realm)
end

---The row of an offender in a realm, or nil.
---@param ledger table
---@param owner string
---@param realm string|integer
---@return LawRow|nil
function LawLedger.row(ledger, owner, realm)
    return ledger.rows[LawLedger.key(owner, realm)]
end

---Lets a row's bounty decay up to `now`: each day without an offence, once a day has passed since the
---last, takes the law's `decayPerDay` share of it.
---@param row LawRow
---@param law Law
---@param now number
local function decay(row, law, now)
    local from = math.max(row.decayedAt, row.lastOffence + LawLedger.DAY_S)
    if now <= from then return end
    if row.bounty > 0 then
        row.bounty = row.bounty * (1 - law.decayPerDay) ^ ((now - from) / LawLedger.DAY_S)
        if row.bounty < 1 then row.bounty = 0 end
    end
    row.decayedAt = now
end

---An offender's row in a realm, made blank when there is none.
---@param ledger table
---@param owner string
---@param realm string|integer
---@param now number
---@return LawRow
local function rowFor(ledger, owner, realm, now)
    local key = LawLedger.key(owner, realm)
    local row = ledger.rows[key]
    if not row then
        row = { owner = owner, realm = realm, fine = 0, bounty = 0, lastOffence = now, decayedAt = now,
            knownHulls = {}, offences = 0, flags = {} }
        ledger.rows[key] = row
    end
    return row
end

---Writes an offence into the ledger: the crime's fine and bounty by the realm's law, when and where.
---What the realm doesn't enforce is not written. The row, and the standing the offender loses with
---the realm, or nil.
---@param ledger table
---@param law Law
---@param offence { owner: string, realm: string|integer, crime: string, at: number, system: integer|nil, hull: string|nil }
---@return LawRow|nil row
---@return number standing
function LawLedger.record(ledger, law, offence)
    local cost = law.crimes[offence.crime]
    if not cost or law.enforces == "none" then return nil, 0 end
    local row = rowFor(ledger, offence.owner, offence.realm, offence.at)
    decay(row, law, offence.at)
    if cost.fine > 0 then
        row.fine = row.fine + cost.fine
        row.fineAt = row.fineAt or offence.at
    end
    row.bounty = row.bounty + cost.bounty
    row.lastOffence, row.decayedAt = offence.at, offence.at
    row.offences = row.offences + 1
    row.lastSeen = { system = offence.system or 0, at = offence.at }
    if offence.hull then
        local hulls, known = row.knownHulls, false
        for _, hull in ipairs(hulls) do if hull == offence.hull then known = true end end
        if not known then
            table.insert(hulls, 1, offence.hull)
            if #hulls > LawLedger.HULLS then hulls[#hulls] = nil end
        end
    end
    return row, cost.standing
end

---Until when a row's owner has paid the realm for protection, or nil once that has passed.
---@param row LawRow
---@param now number
---@return number|nil
function LawLedger.protectedUntil(row, now)
    local till = row.flags.protectedUntil
    return till and till > now and till or nil
end

---Gives an owner `seconds` more of a realm's protection, from now or from the end of what they have.
---@param ledger table
---@param owner string
---@param realm string|integer
---@param seconds number
---@param now number
---@return number till
function LawLedger.protect(ledger, owner, realm, seconds, now)
    local row = rowFor(ledger, owner, realm, now)
    row.flags.protectedUntil = (LawLedger.protectedUntil(row, now) or now) + seconds
    return row.flags.protectedUntil
end

---Brings the ledger to `now`: a fine past the law's grace becomes a bounty, bounties decay, protection
---ends, and a row with nothing owed and no flags goes.
---@param ledger table
---@param lawOf fun(realm: string|integer): Law The law of each row's realm
---@param now number
function LawLedger.tick(ledger, lawOf, now)
    for key, row in pairs(ledger.rows) do
        local law = lawOf(row.realm)
        if row.fine > 0 and row.fineAt and now - row.fineAt >= law.fineGraceS then
            row.bounty, row.fine, row.fineAt = row.bounty + row.fine, 0, nil
        end
        decay(row, law, now)
        row.flags.protectedUntil = LawLedger.protectedUntil(row, now)
        if row.fine <= 0 and row.bounty <= 0 and next(row.flags) == nil then ledger.rows[key] = nil end
    end
end

---Where an offender stands with a realm's law: "clean", "fined" (a fine owed), "wanted" (a bounty past
---`wantedBounty`) or "hunted" (past `huntedBounty`).
---@param row LawRow|nil
---@param law Law
---@return string
function LawLedger.status(row, law)
    if not row then return "clean" end
    if row.bounty >= law.huntedBounty then return "hunted" end
    if row.bounty >= law.wantedBounty then return "wanted" end
    if row.fine > 0 or row.bounty > 0 then return "fined" end
    return "clean"
end

---Pays what an offender owes a realm: the fine (`what` "fine"), or the bounty and the fine at `factor`
---times their sum ("bounty"; the realm's own stations take 1, others outside it `payoffFactor`). The
---credits it took.
---@param ledger table
---@param owner string
---@param realm string|integer
---@param what string "fine" or "bounty"
---@param factor number|nil
---@return number credits
function LawLedger.pay(ledger, owner, realm, what, factor)
    local row = LawLedger.row(ledger, owner, realm)
    if not row then return 0 end
    local credits = row.fine
    row.fine, row.fineAt = 0, nil
    if what == "bounty" then
        credits = (credits + row.bounty) * (factor or 1)
        row.bounty = 0
    end
    if next(row.flags) == nil and row.bounty <= 0 then ledger.rows[LawLedger.key(owner, realm)] = nil end
    return math.floor(credits + 0.5)
end

---Ends an offender's bounty in a realm without payment: it was claimed (the offender's ship destroyed
---for it) or the realm gave it up. A fine owed stays. The bounty it ended.
---@param ledger table
---@param owner string
---@param realm string|integer
---@return number bounty
function LawLedger.forgive(ledger, owner, realm)
    local row = LawLedger.row(ledger, owner, realm)
    if not row then return 0 end
    local bounty = row.bounty
    row.bounty = 0
    if row.fine <= 0 and next(row.flags) == nil then ledger.rows[LawLedger.key(owner, realm)] = nil end
    return bounty
end

-- Watches --------------------------------------------------------------------------------------------

---@return { hits: table<integer, table<integer, table>>, pending: table[] }
function LawLedger.newWatch()
    return { hits = {}, pending = {} }
end

---The watch of an attacker's hits on a victim, while it is remembered (`MEMORY_S`).
---@param watch table
---@param attacker integer
---@param victim integer
---@param now number
---@return table|nil
local function watchOf(watch, attacker, victim, now)
    local byVictim = watch.hits[attacker]
    local h = byVictim and byVictim[victim]
    if h and now - h.last <= LawLedger.MEMORY_S then return h end
    return nil
end

---Whether an attacker's hits on a victim are being watched: a fight that began as a crime, within
---`MEMORY_S` of its last hit. Its hits count on, though the fight has turned the sides hostile since.
---@param watch table
---@param attacker integer
---@param victim integer
---@param now number
---@return boolean
function LawLedger.watching(watch, attacker, victim, now)
    return watchOf(watch, attacker, victim, now) ~= nil
end

---Counts a hit of an attacker on a victim that is a crime, or goes on a fight that began as one
---(`watching`); hits on an enemy never come here, and nothing is kept of them. True once, when the
---hits within the law's `toleranceS` pass its `toleranceHits`. A new window starts after
---`toleranceS`; its table is the pair's, used again.
---@param watch table
---@param law Law
---@param attacker integer
---@param victim integer
---@param now number
---@return boolean offence
function LawLedger.hit(watch, law, attacker, victim, now)
    local byVictim = watch.hits[attacker]
    if not byVictim then
        byVictim = {}
        watch.hits[attacker] = byVictim
    end
    local h = byVictim[victim]
    if not h then
        h = { first = now, last = now, n = 0, reported = false }
        byVictim[victim] = h
    elseif now - h.first > law.toleranceS then
        h.first, h.n, h.reported = now, 0, false
    end
    h.n, h.last = h.n + 1, now
    if not h.reported and h.n > law.toleranceHits then
        h.reported = true
        return true
    end
    return false
end

---An offence waits for its witnesses (ids) to report it at `dueAt`.
---@param watch table
---@param offence table
---@param witnesses integer[]
---@param dueAt number
function LawLedger.witnessed(watch, offence, witnesses, dueAt)
    watch.pending[#watch.pending + 1] = { offence = offence, witnesses = witnesses, dueAt = dueAt }
end

---Forgets an offender's offences in a realm that are still to be reported.
---@param watch table
---@param owner string
---@param realm integer|string
function LawLedger.drop(watch, owner, realm)
    local keep = {}
    for _, entry in ipairs(watch.pending) do
        if entry.offence.owner ~= owner or entry.offence.realm ~= realm then keep[#keep + 1] = entry end
    end
    watch.pending = keep
end

---The offences reported by `now`: those with a witness still alive (`alive(id)`). The others are
---dropped, as no one is left to tell. Also forgets old hits.
---@param watch table
---@param now number
---@param alive fun(id: integer): boolean
---@return table[] reported
---@return integer silenced How many were dropped
function LawLedger.due(watch, now, alive)
    local reported, silenced, keep = {}, 0, {}
    for _, entry in ipairs(watch.pending) do
        if entry.dueAt > now then
            keep[#keep + 1] = entry
        else
            local told = false
            for _, id in ipairs(entry.witnesses) do
                if alive(id) then told = true break end
            end
            if told then reported[#reported + 1] = entry.offence else silenced = silenced + 1 end
        end
    end
    watch.pending = keep
    for attacker, byVictim in pairs(watch.hits) do
        for victim, h in pairs(byVictim) do
            if now - h.last > LawLedger.MEMORY_S then byVictim[victim] = nil end
        end
        if next(byVictim) == nil then watch.hits[attacker] = nil end
    end
    return reported, silenced
end

return LawLedger
