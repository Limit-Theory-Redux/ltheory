-- Checks the ways between a history's systems (`Shared/History/Ways`), on generated galaxies, without a scene:
-- - under the open rule the ways are recorded once, with a gate between every two civilized systems and a way out of
--   the start system, and the galaxy's gates show them;
-- - a realm that falls leaves its gates standing;
-- - a system settled later joins its civilized neighbours, and gates made before show it;
-- - where ways have to be opened, a people starts without a gate, stable wormholes are open from the start, every held
--   system can be reached, part of the galaxy stays wild, the start has settled neighbours, and it all comes back from
--   a save; a galaxy saved before keeps its wild links as stable wormholes behind the gates they had.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/history.md ("Ways")
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/WaysTest
local Application = require("States.Application")
local History = require("Shared.History")
local Galaxy = require("Shared.Galaxy")
local GalaxyGates = require("Shared.Galaxy.GalaxyGates")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local Rulesets = require("Config.Gen.Rulesets")

local Ways = History.Ways

---@class HistoryWaysTest: Application
local WaysTest = Subclass("HistoryWaysTest", Application)

function WaysTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("WaysTest: FAILED: " .. what, ...)
    end
    return ok
end

---A galaxy of `count` systems.
local function galaxyOf(count, seed)
    return Galaxy.Generator.generate(GalaxySettings.apply(Rulesets.Galaxies.StandardGalaxy,
        { count = count, connection = "Normal", clustering = "Normal", dimensions = 2 }), seed)
end

function WaysTest:open()
    local graph = galaxyOf(40, 7)
    local model = History.runOnGalaxy(graph, 7, 60, { legends = false })
    local gates = GalaxyGates.build(graph, model)
    local wrong, open, out = 0, 0, false
    for index, link in ipairs(graph.links) do
        local both = Ways.civilized(model.systems[link.a]) and Ways.civilized(model.systems[link.b])
        local works = gates:crossable(link.a, link.b)
        if works then open = open + 1 end
        local start = link.a == graph.start or link.b == graph.start
        out = out or (start and works)
        if both ~= works and not start and link.kind ~= "stable" then wrong = wrong + 1 end
        if works ~= Ways.works(model.ways[index].state) then wrong = wrong + 1 end
    end
    self:check(wrong == 0, "a gate stands between every two civilized systems, and nowhere else (%d wrong)", wrong)
    self:check(out, "the start system has a way out")
    -- A realm falls: its gates stay.
    local alive = model:territory()
    model:collapse(alive[1], model.Kind.Collapse, {})
    local kept = GalaxyGates.build(graph, model):count()
    self:check(kept == open, "a fallen realm's gates stay (%d of %d)", kept, open)
    -- A wild system is settled.
    local wild, neighbour
    for _, s in ipairs(model.systems) do
        for _, id in ipairs(s.links) do
            if not wild and not Ways.civilized(s) and Ways.civilized(model.systems[id])
                and not gates:crossable(s.id, id) then
                wild, neighbour = s, id
            end
        end
    end
    if self:check(wild ~= nil, "a system is left to settle") then
        model:settle(wild, alive[2], 1)
        self:check(gates:refresh() and gates:crossable(wild.id, neighbour), "a system settled later joins")
        self:check(not gates:refresh(), "and the gates are up to date")
    end
end

---Whether each system's `open` list holds what its working ways reach, and nothing else.
local function listsMatch(model)
    for _, s in ipairs(model.systems) do
        local reached = 0
        for i, index in ipairs(s.ways) do
            local way = model.ways[index]
            local listed = false
            for _, id in ipairs(s.open) do listed = listed or id == s.links[i] end
            if listed ~= Ways.works(way.state) then return false end
            if listed then reached = reached + 1 end
        end
        if reached ~= #s.open then return false end
    end
    return true
end

function WaysTest:spread()
    local graph = galaxyOf(100, 5)
    local options = { legends = false, model = { spread = "StandardSpread" } }
    local first = History.runOnGalaxy(graph, 5, 1, options)
    local gates, stable, home = 0, 0, {}
    for _, id in ipairs(Ways.region(first, graph.start)) do home[id] = true end
    for _, way in ipairs(first.ways) do
        if way.kind == "stable" then
            stable = stable + (Ways.works(way.state) and 1 or 0)
        elseif Ways.works(way.state) and not home[way.a] then
            gates = gates + 1
        end
    end
    self:check(stable >= 1, "stable wormholes are open from the start (%d)", stable)
    self:check(gates == 0, "no people has gates in its first year, but round the start (%d)", gates)
    local model = History.runOnGalaxy(graph, 5, 1000, options)
    local settled, cut = 0, 0
    for _, s in ipairs(model.systems) do
        if s.owner then settled = settled + 1 end
        if s.owner and #s.open == 0 and not s.capital then cut = cut + 1 end
    end
    self:check(settled > 0.1 * #model.systems and settled < 0.98 * #model.systems,
        "part of the galaxy stays wild (%d of %d)", settled, #model.systems)
    self:check(cut == 0, "a colony has a way in (%d have none)", cut)
    self:check(listsMatch(model), "what a system reaches is what its ways say")
    self:check(#Ways.region(model, graph.start) >= Ways.rules(model).startSystems, "the start has settled neighbours")
    local again = History.runOnGalaxy(graph, 5, 1000, options)
    self:check(#again.events == #model.events and again.wayVersion == model.wayVersion, "the same seed gives the same ways")
end

function WaysTest:older()
    local graph = galaxyOf(100, 5)
    local data = graph:toData()
    local wild
    for _, link in ipairs(data.links) do
        if link.kind == "stable" then link.kind, link.gated, wild = "wild", nil, true end
    end
    if not self:check(wild, "the galaxy has a stable wormhole") then return end
    local loaded = Galaxy.Graph.fromData(data)
    local stable, gated = 0, 0
    for _, link in ipairs(loaded.links) do
        if link.kind == "stable" then
            stable = stable + 1
            if link.gated then gated = gated + 1 end
        end
    end
    self:check(stable > 0 and stable == gated, "wild links of an older save are stable wormholes with gates (%d of %d)",
        gated, stable)
end

function WaysTest:onInit()
    self.passed, self.failed = 0, 0
    self:open()
    self:spread()
    self:older()
    Log.Info("WaysTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WaysTest
