-- Checks the ways between a history's systems (`Shared/History/Ways`), on generated galaxies, without a scene:
-- - under the open rule the ways are recorded once, with a gate between every two civilized systems and a way out of
--   the start system, and the galaxy's gates show them;
-- - a realm that falls leaves its gates standing;
-- - a system settled later joins its civilized neighbours, and gates made before show it.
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
        if both ~= works and not start then wrong = wrong + 1 end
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

function WaysTest:onInit()
    self.passed, self.failed = 0, 0
    self:open()
    Log.Info("WaysTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WaysTest
