-- Checks colonies in the history (`CivModel`, doc/script/history.md#colonies):
-- - a system's habitable worlds grow with its habitability, within `maxWorlds`, the same for the same seed;
-- - settling a system founds a colony on its best world; a faction founds more on free worlds
--   (`InvestmentProcess:foundColony`), told in the chronicle;
-- - a holding's people grow toward what its stations and colonies support, and a colony's people and size
--   are its share of them;
-- - colonies weigh in who controls a system (`ControlProcess`);
-- - a faction driven out of a system by force hands its colonies to the taker; one that leaves frees them,
--   and the next settler takes them;
-- - a model without colonies (an old save) gets them as settling would have given them;
-- - over a whole history, colonies keep their rules: at most one a world, each held by a faction present
--   with stations, and some grow into cities.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/ColonyTest
local Application = require("States.Application")
local History = require("Shared.History")

---@class HistoryColonyTest: Application
local ColonyTest = Subclass("HistoryColonyTest", Application)

function ColonyTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ColonyTest: FAILED: " .. what, ...)
    end
    return ok
end

---A model with `count` systems in a row, each linked to the next, of `habitability` by id (0.9 where not
---given), each with its worlds.
local function galaxy(seed, count, habitability)
    local model = History.standard({ seed = seed })
    for id = 1, count do
        local s = {
            id = id, x = id * 10, y = 0, links = {}, owner = nil, holdings = {}, freeStations = 0, freePop = 0,
            contested = false, stations = 0, pop = 0, credits = 0, habitability = habitability[id] or 0.9,
            capital = false, danger = 0, colonies = {},
        }
        model.systems[id] = s
        s.worlds = model:worldsFor(s)
    end
    for id = 1, count - 1 do model:link(model.systems[id], model.systems[id + 1]) end
    return model
end

function ColonyTest:worlds()
    local a, b = galaxy(5, 60, {}), galaxy(5, 60, {})
    local poor = {}
    for id = 1, 60 do poor[id] = 0.2 end
    local c = galaxy(5, 60, poor)
    local rich, scant, same, inRange = 0, 0, true, true
    for id = 1, 60 do
        local w = a.systems[id].worlds
        rich, scant = rich + w, scant + c.systems[id].worlds
        same = same and w == b.systems[id].worlds
        inRange = inRange and w >= 0 and w <= a.rates.maxWorlds and c.systems[id].worlds <= 1
    end
    self:check(same, "the same seed gives the same worlds")
    self:check(inRange, "worlds stay within their bounds")
    self:check(rich > scant * 2, "habitable systems have more worlds (%d against %d)", rich, scant)
end

function ColonyTest:settling()
    local model = galaxy(7, 4, {})
    local s = model.systems
    for id = 1, 4 do s[id].worlds = 3 end
    local f = model:found(nil)
    model:settle(s[1], f, 4)
    local mine = model:coloniesOf(s[1], f.id)
    self:check(#mine == 1 and mine[1].world == 1, "settling founds a colony on the best world")
    model:settle(s[1], f, 1)
    self:check(#model:coloniesOf(s[1], f.id) == 1, "settling again founds no second colony")

    -- A faction with means founds a colony on a free world where its people are most.
    model:settle(s[2], f, 2)
    model:holding(s[1], f.id).pop = 10
    f.treasury = model.rates.stationCost * 3
    local before = #model.events
    local held = model:holdingsByFaction()[f.id]
    model:process("investment"):foundColony(model, f, held)
    mine = model:coloniesOf(s[1], f.id)
    self:check(#mine == 2 and mine[2].world == 2, "a faction founds a colony on the next free world")
    self:check(f.treasury < model.rates.stationCost * 3, "the colony costs it")
    local e = model.events[#model.events]
    self:check(#model.events == before + 1 and e.kind == model.Kind.Colony and e.outcome == "world",
        "the chronicle records the new colony")
    local line = History.Narrator.line(model, e)
    self:check(line and line:find("founds a colony", 1, true) ~= nil, "the chronicle tells it (%s)", tostring(line))
    for _ = 1, 3 do model:process("investment"):foundColony(model, f, model:holdingsByFaction()[f.id]) end
    self:check(#s[1].colonies <= s[1].worlds, "no more colonies than worlds (%d of %d)", #s[1].colonies, s[1].worlds)

    -- People grow toward what the stations and colonies support, and colonies take their share.
    local h = model:holding(s[1], f.id)
    h.pop = 0
    model:process("economy"):step(model, 200)
    local supported = model:supported(s[1], h)
    local crews = h.stations * model.rates.popPerStation * s[1].habitability
    self:check(supported > crews, "colonies support people over the stations' crews")
    self:check(math.abs(h.pop - supported) < supported * 0.05, "people grow toward what is supported (%.2f of %.2f)",
        h.pop, supported)
    local total = 0
    for _, c in ipairs(model:coloniesOf(s[1], f.id)) do total = total + model:colonyPop(s[1], c) end
    self:check(total > 0 and total < h.pop, "the colonies hold a share of the people (%.2f of %.2f)", total, h.pop)
    local first = model:coloniesOf(s[1], f.id)[1]
    self:check(model:colonySize(s[1], first) == "city", "a full colony on the best world is a city (%s, %.2f M)",
        model:colonySize(s[1], first), model:colonyPop(s[1], first))
    local last = model:coloniesOf(s[1], f.id)[#model:coloniesOf(s[1], f.id)]
    self:check(model:colonyPop(s[1], last) < model:colonyPop(s[1], first), "a poorer world holds fewer people")
end

function ColonyTest:control()
    local model = galaxy(9, 2, {})
    local s = model.systems[1]
    s.worlds = 3
    local a, b = model:found(nil), model:found(nil)
    model:settle(s, a, 4)
    model:settle(s, b, 4)
    self:check(s.owner == a.id, "the first settler controls the system")
    model:colonize(s, b)
    model:process("control"):step(model, 1)
    self:check(s.owner == b.id, "a faction its colonies lift over the owner takes control (owner %s)", tostring(s.owner))

    -- Driven out by force, its colonies pass to the taker.
    model:shift(s, model:holding(s, a.id), b.id, 1, 0.5)
    self:check(#model:coloniesOf(s, a.id) == 0 and #model:coloniesOf(s, b.id) == 3,
        "the taker takes the colonies of a faction it drives out")

    -- A faction that leaves frees its colonies; the next settler takes them.
    model:release(s, b.id)
    local free = 0
    for _, c in ipairs(s.colonies) do if not c.faction then free = free + 1 end end
    self:check(free == 3 and #model:coloniesOf(s, b.id) == 0, "a faction that leaves frees its colonies")
    local c = model:found(nil)
    model:settle(s, c, 2)
    local taken = model:coloniesOf(s, c.id)
    self:check(#taken == 1 and taken[1].world == 1 and #s.colonies == 3,
        "the next settler takes the best free colony")
end

function ColonyTest:oldSave()
    local model = galaxy(13, 3, {})
    local f = model:found(nil)
    model:settle(model.systems[2], f, 4)
    for _, s in ipairs(model.systems) do s.colonies, s.worlds = nil, nil end
    model:ensureColonies()
    local s = model.systems[2]
    self:check(model.systems[1].colonies and model.systems[1].worlds ~= nil, "every system gets its worlds")
    self:check(s.worlds == 0 or #model:coloniesOf(s, f.id) == 1, "a settled system gets its settler's colony")
end

function ColonyTest:history()
    local model = History.runOnGalaxy(nil, 21, 400, { systems = 200, annals = false })
    local colonies, cities, worlds, broken, cut = 0, 0, 0, 0, 0
    for _, s in ipairs(model.systems) do
        worlds = worlds + (s.worlds or 0)
        local seen = {}
        for _, c in ipairs(s.colonies or {}) do
            colonies = colonies + 1
            if seen[c.world] or c.world > s.worlds then broken = broken + 1 end
            seen[c.world] = true
            if c.faction then
                local h = model:holding(s, c.faction)
                if not (h and h.stations > 0) then cut = cut + 1 end
                if model:colonySize(s, c) == "city" then cities = cities + 1 end
            end
        end
    end
    Log.Info("ColonyTest: %d colonies on %d worlds, %d cities", colonies, worlds, cities)
    self:check(colonies > 0 and colonies <= worlds, "a history founds colonies (%d on %d worlds)", colonies, worlds)
    self:check(broken == 0, "at most one colony a world (%d broken)", broken)
    self:check(cut == 0, "every held colony's faction holds stations there (%d not)", cut)
    self:check(cities > 0, "some colonies grow into cities")
    local told = 0
    for _, e in ipairs(model.events) do
        if e.kind == model.Kind.Colony and e.outcome == "world" then told = told + 1 end
    end
    self:check(told > 0, "the chronicle tells of colonies founded on further worlds (%d)", told)
end

function ColonyTest:onInit()
    self.passed, self.failed = 0, 0
    self:worlds()
    self:settling()
    self:control()
    self:oldSave()
    self:history()
    Log.Info("ColonyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ColonyTest
