-- Checks the factions' emblems (`Shared/Generation/Emblems/EmblemRecipe`) on a history of its own: every faction has
-- one, the same when it is made again; none is of a kind the rules forbid; no two are alike. Then asks for them on the
-- screen (`UI/Emblems`) and checks that every one comes from the worker, at a large and a small size.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/emblems.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/EmblemTest
local Application = require("States.Application")
local EmblemFacts = require("Shared.Generation.Emblems.EmblemFacts")
local Emblems = require("UI.Emblems")
local History = require("Shared.History")
local HistoryTimelapse = require("UI.HistoryTimelapse")
local Recipes = require("Shared.Generation.Emblems.EmblemRecipe")

---@class EmblemTest: Application
local EmblemTest = Subclass("EmblemTest", Application)

-- How many are asked for on the screen, their size there, and the seconds they have to come.
local SHOWN, SIZE, PATIENCE_S = 60, 96, 60

function EmblemTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("EmblemTest: FAILED: " .. what, ...)
    end
    return ok
end

---A recipe as text, its parts in order.
local function told(value)
    if type(value) ~= "table" then return tostring(value) end
    local keys, out = {}, {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, key in ipairs(keys) do out[i] = tostring(key) .. "=" .. told(value[key]) end
    return "{" .. table.concat(out, ",") .. "}"
end

function EmblemTest:onInit()
    self.passed, self.failed = 0, 0
    self.model = History.runOnGalaxy(nil, 11, 500, { systems = 70, legends = false })
    local rules = require("Config.Gen.Rulesets").Factions.Emblems
    local facts = EmblemFacts.since(self.model, 1, function() return "G" end, HistoryTimelapse.factionColor)
    local function all()
        local by, looks = {}, {}
        for _, f in ipairs(facts) do by[f.id] = Recipes.of(rules, f, looks, f.parent and by[f.parent]) end
        return by, looks
    end
    local by, looks = all()
    local again = all()
    self:check(#facts > 5, "there are factions (%d)", #facts)
    for i, f in ipairs(facts) do
        self:check(told(by[f.id]) == told(again[f.id]), "faction %d's emblem is another the second time", f.id)
        local why = Recipes.forbidden(by[f.id])
        self:check(not why, "faction %d's emblem is forbidden: %s", f.id, tostring(why))
        for j = 1, i - 1 do
            local unlike = Recipes.unlike(looks[i], looks[j])
            self:check(unlike >= 1, "factions %d and %d are alike (%.2f)", f.id, facts[j].id, unlike)
        end
    end
    self.ids = {}
    for i = 1, math.min(SHOWN, #facts) do self.ids[i] = facts[i].id end
    self.since = TimeStamp.Now()
end

function EmblemTest:onRender()
    local desc = RenderPassDesc.Create('EmblemTest.draw')
    desc:backbuffer(self.resX, self.resY, LoadOp.Clear, 0.035, 0.05, 0.07, 1.0)
    local pass = Renderer:beginPass(desc)
    local columns, missing = math.max(1, math.floor(self.resX / (SIZE + 32))), 0
    for i, id in ipairs(self.ids) do
        local x, y = (i - 1) % columns * (SIZE + 32) + 4, math.floor((i - 1) / columns) * (SIZE + 8) + 4
        local large = Emblems.draw(self.model, nil, id, x, y, SIZE)
        local small = Emblems.draw(self.model, nil, id, x + SIZE + 4, y, 22)
        if not (large and small) then missing = missing + 1 end
    end
    pass:finish()
    if self.done then return end
    local late = self.since:getDifference(TimeStamp.Now()) > PATIENCE_S
    if missing == 0 or late then
        self.done = true
        self:check(missing == 0, "%d of %d emblems never came", missing, #self.ids)
        self:check(not Emblems.draw(self.model, nil, self.model.nextFactionId + 5, 0, 0, SIZE), "no faction, no emblem")
        Log.Info("EmblemTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return EmblemTest
