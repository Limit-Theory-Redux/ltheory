-- Checks why things happen in a history (`Shared/History/Reasons`, doc/script/history.md, "Every event says why"):
-- - over whole histories, every new war has a reason that is true in the model at the moment it is written down;
-- - every peace, broken oath, breakaway and coup has one too, and all of them are told whole;
-- - a history without reasons (a save from before them) is told without one, by its good where it has one;
-- - a war whose system came back has lost its point.
-- Logs how often each reason came and each failed check, and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/ReasonsTest
local Application = require("States.Application")
local History = require("Shared.History")

local Reasons, Narrator = History.Reasons, History.Narrator
local Why = Reasons.Why
-- The galaxies it runs: seed, systems, years.
local GALAXIES = { { 5, 80, 500 }, { 11, 60, 800 }, { 23, 80, 500 } }

---@class HistoryReasonsTest: Application
local ReasonsTest = Subclass("HistoryReasonsTest", Application)

function ReasonsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ReasonsTest: FAILED: " .. what, ...)
    end
    return ok
end

-- What must hold in the model when a war is declared for a reason.
local TRUE = {
    [Why.Lost] = function(m, e)
        local lost = m.events[e.whyOf]
        return lost.actors[1] == e.actors[2] and lost.actors[2] == e.actors[1]
            and m.systems[lost.place].owner == e.actors[2]
    end,
    [Why.Good] = function(m, e)
        return m.factions[e.actors[1]].needs[e.whyOf] > 0
            and e.outcome == History.Processes.Market.Goods[e.whyOf].name
    end,
    [Why.Border] = function(m, e)
        local s = m.systems[e.whyOf]
        local a, b = m:holding(s, e.actors[1]), m:holding(s, e.actors[2])
        return s.owner == e.actors[1] or s.owner == e.actors[2] or a and b and a.stations > 0 and b.stations > 0
    end,
    [Why.Grudge] = function(m, e) return m.factions[e.actors[2]].ruler == e.whyOf end,
    [Why.Sworn] = function(m, e)
        local a = m.factions[e.actors[1]]
        return e.whyOf == e.actors[1] or a.liege == e.whyOf
    end,
    [Why.Word] = function(m, e)
        local broke = m.events[e.whyOf]
        return broke.actors[1] == e.actors[2] and broke.actors[2] == e.actors[1] and m.year - broke.year <= 60
    end,
    [Why.Free] = function(m, e)
        local broke = m.events[e.whyOf]
        return broke.actors[1] == e.actors[1] and broke.actors[2] == e.actors[2]
    end,
}

-- The kinds that always have a reason.
local ASKS = { warDeclared = true, treaty = true, schism = true, allegiance = true, coup = true }

---A history that checks each war as it is written down.
function ReasonsTest:galaxy(seed, systems, years)
    local wars, wrong, first = 0, 0, nil
    local model = History.runOnGalaxy(nil, seed, years, { systems = systems, legends = false, onModel = function(model)
        local record = model.record
        function model:record(kind, fields)
            local id = record(self, kind, fields)
            if kind == self.Kind.WarDeclared then
                wars = wars + 1
                local holds = TRUE[fields.why]
                if not (holds and holds(self, self.events[id])) then
                    wrong, first = wrong + 1, first or tostring(fields.why) .. " in " .. self.year
                end
            end
            return id
        end
    end })
    self:check(wars > 0 and wrong == 0, "seed %d: %d of %d wars have no true reason (%s)", seed, wrong, wars,
        tostring(first))
    local count, mute, broken = {}, nil, nil
    for _, e in ipairs(model.events) do
        local kind = e.kind
        if ASKS[kind] then
            if not e.why then mute = mute or e end
            count[kind .. " " .. tostring(e.why)] = (count[kind .. " " .. tostring(e.why)] or 0) + 1
            for _, teller in ipairs({ 0, e.actors[1], e.actors[2] }) do
                local line = Narrator.line(model, e, teller > 0 and teller or nil)
                if line:find("nil") or line:find("%%") or line:find("  ", 1, true) then broken = line end
            end
            local bare = {}
            for k, v in pairs(e) do bare[k] = v end
            bare.why, bare.whyOf = nil, nil
            local with, without = Narrator.line(model, e), Narrator.line(model, bare)
            if #with < #without or e.why and e.why ~= Why.Good and #with == #without then
                broken = broken or "no reason in: " .. with
            end
        end
    end
    self:check(not mute, "seed %d: a %s in %s has no reason", seed, tostring(mute and mute.kind),
        tostring(mute and mute.year))
    self:check(not broken, "seed %d: a broken line: %s", seed, tostring(broken))
    local names = {}
    for name, n in pairs(count) do names[#names + 1] = name .. " " .. n end
    table.sort(names)
    Log.Info("ReasonsTest: seed %d: %s", seed, table.concat(names, ", "))
    return model
end

---A war for a lost system has a point as long as the system is the other's.
function ReasonsTest:point(model)
    for _, e in ipairs(model.events) do
        if e.kind == "warDeclared" and e.why == Why.Lost then
            local s = model.systems[model.events[e.whyOf].place]
            local owner = s.owner
            s.owner = e.actors[2]
            local before = Reasons.stands(model, e)
            s.owner = e.actors[1]
            self:check(before and not Reasons.stands(model, e), "a war for a system that came back still has a point")
            s.owner = owner
            return true
        end
    end
    return false
end

function ReasonsTest:onInit()
    self.passed, self.failed = 0, 0
    local pointed = false
    for _, g in ipairs(GALAXIES) do
        local model = self:galaxy(g[1], g[2], g[3])
        pointed = pointed or self:point(model)
    end
    self:check(pointed, "no war was fought for a lost system")
    Log.Info("ReasonsTest: %d passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ReasonsTest
