-- Checks allegiance in the history (`CivModel:pledge`, `EventsProcess`) on a small hand-made galaxy:
-- - a faction with four systems charters a sub-faction in its strongest system away from its capital,
--   sworn to it, highly loyal, with a share of its stations there and no tension between them;
-- - a branch that breaks away in a governor's system swears to it when they share an origin, and never
--   to a governor of another origin;
-- - a faction's realm holds its sub-factions' systems;
-- - a fallen liege's sub-factions stand alone;
-- - a sub-faction that outgrows its liege grows less loyal and breaks away, to the edge of war
--   (`AllegianceProcess`);
-- - a sub-faction of middling loyalty goes over to a neighbouring governor of its origin;
-- - a weak independent faction joins a far stronger neighbouring governor of its origin.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/history.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/AllegianceTest
local Application = require("States.Application")
local History = require("Shared.History")

---@class HistoryAllegianceTest: Application
local AllegianceTest = Subclass("HistoryAllegianceTest", Application)

function AllegianceTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("AllegianceTest: FAILED: " .. what, ...)
    end
    return ok
end

---A model with `count` systems in a ring, each linked to the two next either way (four links, so no
---cradle is insular), of `habitability` by id (0.6 where not given).
local function galaxy(seed, count, habitability)
    local model = History.standard({ seed = seed })
    for id = 1, count do
        model.systems[id] = {
            id = id, x = id * 10, y = 0, links = {}, owner = nil, holdings = {}, freeStations = 0, freePop = 0,
            contested = false, stations = 0, pop = 0, credits = 0, habitability = habitability[id] or 0.6,
            capital = false, danger = 0,
        }
    end
    for id = 1, count do
        model:link(model.systems[id], model.systems[id % count + 1])
        model:link(model.systems[id], model.systems[(id + 1) % count + 1])
    end
    return model
end

---A faction founded in `cradle`, its capital, holding `stations` there.
local function founder(model, cradle, stations)
    local faction = model:found(nil)
    model:settle(cradle, faction, stations)
    cradle.capital = true
    model:setCradle(faction, cradle)
    return faction
end

function AllegianceTest:charter()
    local model = galaxy(11, 9, {})
    local events = model:process("events")
    local s = model.systems
    local governor = founder(model, s[1], 6)
    for id = 2, 4 do model:settle(s[id], governor, id == 3 and 10 or 4) end
    local _, owned = model:territory()
    local before = model:holding(s[3], governor.id).stations
    events:charter(model, governor, owned[governor.id])
    local subs = model:subjectsOf(governor)
    if not self:check(#subs == 1, "a charter makes one sub-faction (%d)", #subs) then return end
    local sub = subs[1]
    self:check(sub.liege == governor.id and model:liegeOf(sub) == governor, "the sub-faction is sworn to its founder")
    self:check(sub.loyalty >= 0.7 and sub.loyalty <= 1, "it starts highly loyal (%.2f)", sub.loyalty)
    self:check(sub.cradle == 3, "it rises in the founder's strongest system away from its capital (%s)",
        tostring(sub.cradle))
    local held = model:holding(s[3], sub.id)
    self:check(held and math.abs(held.stations - before * events.charterShare) < 1e-9,
        "it holds the charter's share of the stations there (%s)", tostring(held and held.stations))
    self:check(s[3].owner == governor.id, "the founder still governs the system")
    self:check(model:relation(governor.id, sub.id).tension == 0, "no tension between them")
    self:check(model.events[sub.foundingEvent].kind == model.Kind.Charter, "the charter is in the chronicle")

    -- Its realm holds the sub-faction's own system.
    model:settle(s[6], sub, 3)
    local realm = {}
    for _, system in ipairs(model:realm(governor)) do realm[system.id] = true end
    self:check(realm[1] and realm[2] and realm[3] and realm[4] and realm[6] and not realm[5] and not realm[9],
        "the realm is the founder's systems and its sub-faction's")

    -- A fallen liege's sub-factions stand alone.
    model:collapse(governor, model.Kind.Collapse, {})
    self:check(sub.liege == nil and sub.loyalty == nil, "the sub-faction of a fallen liege stands alone")
end

---A branch of `parent` breaks away in system 5, governed by a faction whose cradle has `governorHab`
---habitability; the branch's cradle (system 5) is a garden. Returns the branch and the governor.
function AllegianceTest:branch(seed, governorHab)
    local model = galaxy(seed, 9, { [1] = governorHab, [5] = 0.9 })
    local events = model:process("events")
    local s = model.systems
    local governor = founder(model, s[1], 6)
    model:settle(s[5], governor, 6)
    local parent = founder(model, s[9], 6)
    -- The parent's branch in system 5, cut off from its own (no station of it next door).
    local h = model:hold(s[5], parent.id)
    h.stations = 3
    model:tally(s[5])
    events.branchChance = 1e6
    local held = model:holdingsByFaction()[parent.id]
    events:branchAway(model, parent, held, 1)
    local rebel = model.factions[model.nextFactionId - 1]
    return model, rebel, governor, parent
end

function AllegianceTest:branches()
    -- A governor whose cradle is a garden too: the branch swears to it.
    local model, rebel, governor = self:branch(21, 0.9)
    if self:check(rebel and rebel.cradle == 5, "the branch broke away") then
        self:check(rebel.liege == governor.id, "a branch in a governor's space of its origin swears to it (%s)",
            tostring(rebel.liege))
        self:check(rebel.loyalty >= 0.4 and rebel.loyalty <= 0.8, "with loyalty 0.4..0.8 (%.2f)", rebel.loyalty or -1)
        self:check(model.events[rebel.foundingEvent].outcome == "sworn", "its schism is told as sworn")
    end
    -- Governors of another origin: never sworn to them, over several seeds.
    local swornElsewhere, loyal, alone = 0, 0, 0
    for seed = 31, 60 do
        local m, r, g, parent = self:branch(seed, 0.3)
        if r and r.cradle == 5 then
            if r.liege == g.id then swornElsewhere = swornElsewhere + 1
            elseif r.liege == parent.id then loyal = loyal + 1
            else alone = alone + 1 end
            local outcome = m.events[r.foundingEvent].outcome
            self:check((r.liege == parent.id) == (outcome == "loyal"), "a loyal branch is told as loyal (%s)", outcome)
        end
    end
    self:check(swornElsewhere == 0, "no branch swears to a governor of another origin (%d)", swornElsewhere)
    self:check(loyal > 0 and alone > 0, "some branches stay loyal, the rest stand alone (%d loyal, %d alone)", loyal,
        alone)
end

---A governor in system 1 (with systems 2 and 3) and a sub-faction it chartered in system 3; the sub-faction
---also holds `subStations` stations in system 6.
local function vassal(seed, subStations)
    local model = galaxy(seed, 9, {})
    local s = model.systems
    local governor = founder(model, s[1], 6)
    model:settle(s[2], governor, 4)
    model:settle(s[3], governor, 8)
    local sub = model:found(governor, "founder")
    model:setCradle(sub, s[3])
    model:hold(s[3], sub.id).stations = 2
    model:settle(s[6], sub, subStations)
    model:pledge(sub, governor, 0.9)
    return model, governor, sub
end

function AllegianceTest:dynamics()
    -- Outgrowing its liege: loyalty falls, and it breaks away at war's edge.
    local model, governor, sub = vassal(41, 60)
    local allegiance = model:process("allegiance")
    allegiance.breakChance = 1e6
    local loyalties = {}
    for year = 1, 40 do
        model.year = year
        allegiance:step(model, 1)
        loyalties[#loyalties + 1] = sub.loyalty or -1
        if not sub.liege then break end
    end
    self:check(loyalties[2] < 0.9 and loyalties[2] < loyalties[1] + 1e-9,
        "outgrowing its liege, it grows less loyal (%.2f, %.2f)", loyalties[1], loyalties[2])
    if self:check(sub.liege == nil, "a sub-faction far stronger than its liege breaks away") then
        local e = model.events[#model.events]
        self:check(e.kind == model.Kind.Allegiance and e.outcome == "independent" and e.actors[2] == governor.id,
            "its break is in the chronicle")
        self:check(model:relation(sub.id, governor.id).tension >= model.rates.warAt, "a strong break is at war's edge")
    end

    -- A small sub-faction, loyal, stays.
    model, governor, sub = vassal(42, 1)
    allegiance = model:process("allegiance")
    allegiance.breakChance, allegiance.switchChance = 1e6, 1e6
    for year = 1, 40 do
        model.year = year
        allegiance:step(model, 1)
    end
    self:check(sub.liege == governor.id and sub.loyalty > allegiance.switchAt,
        "a small, well-treated sub-faction stays loyal (%.2f)", sub.loyalty or -1)

    -- Middling loyalty: it goes over to a neighbouring governor of its origin (all have none here).
    model, governor, sub = vassal(43, 1)
    allegiance = model:process("allegiance")
    local other = founder(model, model.systems[7], 20)
    allegiance.breakAt, allegiance.switchChance = 0, 1e6
    sub.loyalty = 0.35
    allegiance.baseLoyalty = 0.3
    model.year = 1
    allegiance:step(model, 1)
    self:check(sub.liege == other.id, "a sub-faction of middling loyalty goes over to a neighbouring governor (%s)",
        tostring(sub.liege))
    local e = model.events[#model.events]
    self:check(e.kind == model.Kind.Allegiance and e.outcome == "switched" and e.actors[3] == other.id,
        "its switch is in the chronicle")

    -- A weak independent next to a far stronger governor of its origin joins it.
    model = galaxy(44, 9, {})
    allegiance = model:process("allegiance")
    local strong = founder(model, model.systems[1], 30)
    for id = 2, 3 do model:settle(model.systems[id], strong, 10) end
    local weak = founder(model, model.systems[4], 2)
    allegiance.absorbChance = 1e6
    model.year = 1
    allegiance:step(model, 1)
    self:check(weak.liege == strong.id, "a weak independent joins a far stronger governor of its origin (%s)",
        tostring(weak.liege))
    self:check(strong.liege == nil, "never the other way round")
end

function AllegianceTest:onInit()
    self.passed, self.failed = 0, 0
    self:charter()
    self:branches()
    self:dynamics()
    Log.Info("AllegianceTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AllegianceTest
