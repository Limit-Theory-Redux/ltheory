-- Checks what the page Realms reads from the history (`Shared/Diplomacy/RealmFacts`, `Standing`), without a scene:
-- every living realm has a line, the nearest first; its page names its leader and where they live; the reasons are
-- the same when they are read again, and reading changes nothing; what a realm fears is stronger than it is; the
-- player's deeds count, for and against.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/diplomacy.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Diplomacy/RealmFactsTest
local Application = require("States.Application")
local History = require("Shared.History")
local RealmFacts = require("Shared.Diplomacy.RealmFacts")
local Standing = require("Shared.Diplomacy.Standing")

---@class RealmFactsTest: Application
local RealmFactsTest = Subclass("RealmFactsTest", Application)

function RealmFactsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("RealmFactsTest: FAILED: " .. what, ...)
    end
    return ok
end

---What a page says, as one string.
local function told(page)
    local parts = { page.name, page.head, page.leader or "", page.mood, page.short, page.plenty }
    for _, reason in ipairs(page.reasons) do parts[#parts + 1] = reason.text .. reason.marks end
    for _, line in ipairs(page.story) do parts[#parts + 1] = line.text .. line.when end
    return table.concat(parts, "|")
end

function RealmFactsTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, 11, 500, { systems = 70, legends = false })
    local here
    for _, s in ipairs(model.systems) do if s.capital and not here then here = s.id end end
    model.player = { standing = {} }
    local events = #model.events
    local lines = RealmFacts.list(model, here)
    self:check(#lines > 1, "there are realms (%d)", #lines)
    self:check(lines[1].jumps == 0 and lines[1].near, "the first is here")
    local leaders, feared = 0, 0
    for i, line in ipairs(lines) do
        self:check(i == 1 or (lines[i - 1].jumps or 1e9) <= (line.jumps or 1e9), "%s is out of order", line.name)
        local page = RealmFacts.of(model, line.id, 0)
        if page.leader then leaders = leaders + 1 end
        local lives = page.seat and model:holding(model.systems[page.seat], line.id)
        self:check(lives, "%s's leader lives in its space", line.name)
        self:check(told(page) == told(RealmFacts.of(model, line.id, 0)), "%s reads alike twice", line.name)
        if page.afraid then
            feared = feared + 1
            local theirs, own = Standing.power(model, page.afraid), Standing.power(model, line.id)
            self:check(theirs > 0.6 * own, "%s fears a weaker one", line.name)
        end
        for _, reason in ipairs(page.reasons) do
            local good = reason.marks >= 1 and reason.marks <= 3 and #reason.text > 5
            self:check(good, "a reason of %s has no words", line.name)
        end
    end
    self:check(leaders == #lines and feared > 0, "%d of %d are led, %d fear another", leaders, #lines, feared)
    self:check(#model.events == events, "reading changed the history")
    -- The player's deeds.
    local id = lines[1].id
    local _, before = Standing.mood(model, id, Standing.playerId(model))
    model.player.standing[id] = 0.8
    local mood, helped = Standing.mood(model, id, Standing.playerId(model))
    self:check(helped > before and mood == "friendly", "help makes friends (%s)", mood)
    model.player.standing[id] = -0.8
    self:check(Standing.mood(model, id, Standing.playerId(model)) == "cold", "harm makes none")
    Log.Info("RealmFactsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RealmFactsTest
