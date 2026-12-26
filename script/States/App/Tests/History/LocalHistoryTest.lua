-- Checks what the end of New Game's loading tells of the start system (`Shared/History/LocalHistory`,
-- doc/script/history.md) over a number of galaxies: each is generated as New Game would from the seed, its
-- history run, and the story of the start system and of every other system compared with the model. The
-- model must be as it was before. Logs each start system's story, how long one takes and each failed check,
-- and ends with a failure exit code.
--
--   LTHEORY_LOCAL_SEEDS   the first and the last seed (default "1-6")
--   LTHEORY_LOCAL_YEARS   years of history (default 1000)
--   LTHEORY_LOCAL_SIZE    the galaxies' size (`GalaxySettings.sizes`, default Small)
local Application = require("States.Application")
local History = require("Shared.History")
local Rulesets = require("Config.Gen.Rulesets")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local UniverseManager = require("Modules.CelestialObjects.Managers.UniverseManager")
local StoryChecks = require("States.App.Tests.Support.StoryChecks")

---@class LocalHistoryTest: Application
local LocalHistoryTest = Subclass("LocalHistoryTest", Application)

local FIRST, LAST = (os.getenv("LTHEORY_LOCAL_SEEDS") or "1-6"):match("(%d+)-(%d+)")
local YEARS = tonumber(os.getenv("LTHEORY_LOCAL_YEARS")) or 1000
local SIZE = os.getenv("LTHEORY_LOCAL_SIZE") or "Small"

function LocalHistoryTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("LocalHistoryTest: FAILED: " .. what, ...)
    end
end

---One galaxy: the story of its start system, logged, and of all its others.
function LocalHistoryTest:galaxy(seed)
    local gen = Config.gen
    local settings = DeepClone(gen.galaxy)
    settings.size, settings.dimensions = SIZE, 3
    local galaxy = UniverseManager:createGalaxy(Rulesets.Galaxies.StandardGalaxy, GalaxySettings.galaxySeed(seed),
        settings)
    local model, frames, annals = History.runOnGalaxy(galaxy, seed, YEARS, { systems = gen.historySystems,
        record = gen.historyTimelapseEvery, model = { settleDifficulty = gen.historySettleDifficulty } })
    local events, remnants = #model.events, #model.remnants
    local function check(ok, what, ...) self:check(ok, what, ...) end
    local clock = TimeStamp.Now()
    for id = 1, #model.systems do
        local story = History.LocalHistory.of(model, annals, frames, id)
        local lines = StoryChecks(model, frames, story, check)
        if id == galaxy.start then
            local wars = 0
            for _, n in ipairs(story.neighbours) do if n.war then wars = wars + 1 end end
            Log.Info("LocalHistoryTest: seed %d starts in %s, %s", seed, History.LocalHistory.systemName(model, id),
                wars > 0 and "at war with " .. wars or "at peace")
            for _, line in ipairs(lines) do Log.Info("LocalHistoryTest:     %s", line) end
        end
    end
    Log.Info("LocalHistoryTest: a story takes %.2f ms with its checks", clock:getElapsed() * 1000 / #model.systems)
    self:check(#model.events == events and #model.remnants == remnants, "the model is as it was")
end

function LocalHistoryTest:onInit()
    self.passed, self.failed = 0, 0
    for seed = tonumber(FIRST), tonumber(LAST) do self:galaxy(seed) end
    Log.Info("LocalHistoryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return LocalHistoryTest
