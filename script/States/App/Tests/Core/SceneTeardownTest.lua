-- Ends a running game and checks nothing of it is left: starts the Galaxy scenario with its economy,
-- runs it a while (ships trade, projects start, markets post orders, people are hired), goes back
-- to the main menu (`LimitTheoryRedux:returnToMainMenu`), and checks the game's teardown left
-- nothing for its last sweep (`sweepGame`, which names in the log what each owner forgot) and
-- that nothing made during the game is still in the registry. Lists any such entity by its
-- components.
--
--   LTHEORY_TEARDOWN_FRAMES   frames to run the game first (default 600)
local Registry  = require('Core.ECS.Registry')
local Entity    = require('Core.ECS.Entity')
local Scenarios = require('Config.Scenarios')
local Game      = require('States.App.LTheoryRedux')

---@class SceneTeardownTest: LimitTheoryRedux
local SceneTeardownTest = Subclass("SceneTeardownTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_TEARDOWN_FRAMES')) or 600

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
SceneTeardownTest.autostartScenario = scenario
SceneTeardownTest.autostartSeed = 7

function SceneTeardownTest:startGame(seed, s, options)
    -- Everything with a larger id was made by this game.
    self.since = self.since or tonumber(Guid.Create())
    Game.startGame(self, seed, s, options)
end

function SceneTeardownTest:onPostSim(data)
    Game.onPostSim(self, data)
    if self.playerShip and not self.historyTimelapse then self.frames = (self.frames or 0) + 1 end
end

---Entities made since `since` and before `untilId` that are still alive, grouped by their
---components' class names.
local function survivors(since, untilId)
    local groups, count = {}, 0
    for id, classes in pairs(Registry.entities) do
        if id > since and id < untilId then
            count = count + 1
            local names = {}
            for cls in pairs(classes) do names[#names + 1] = tostring(cls) end
            table.sort(names)
            local key = table.concat(names, " ")
            groups[key] = (groups[key] or 0) + 1
        end
    end
    return count, groups
end

function SceneTeardownTest:onInput(data)
    Game.onInput(self, data)
    if self.done or (self.frames or 0) < FRAMES then return end
    self.done = true
    local alive = 0
    for _ in pairs(Registry.entities) do alive = alive + 1 end
    Log.Info("SceneTeardownTest: %d entities after %d frames; back to the menu", alive, self.frames)
    local untilId = tonumber(Guid.Create())
    self:returnToMainMenu()
    -- The menu makes its own scene after the game's ids: only the game's are counted.
    local count, groups = survivors(self.since, untilId)
    local lines = {}
    for key, n in pairs(groups) do lines[#lines + 1] = { key = key, n = n } end
    table.sort(lines, function(a, b) return a.n > b.n end)
    for i = 1, math.min(#lines, 30) do
        Log.Info("SceneTeardownTest: left behind %4d x {%s}", lines[i].n, lines[i].key)
    end
    Log.Info("SceneTeardownTest: %d entities of the game left behind; the last sweep found %d", count,
        self.lastSweep or -1)
    -- Nothing keeps the game's physics world: the menu's is the only one the app holds, and no
    -- cloud record names another (each would keep every collider of the old scene alive).
    local clouds = require('Modules.CelestialObjects.Systems.NebulaCloudSystem').clouds
    local worldHeld = self.constructManager ~= nil or self.world ~= self.menuWorld
    for _, cloud in pairs(clouds) do
        if cloud.world ~= self.menuWorld then worldHeld = true end
    end
    Log.Info("SceneTeardownTest: the game's physics world %s", worldHeld and "is still held" or "is let go")
    -- The menu's New Game works again after a game ended.
    local started, err = pcall(GameState.startGame, self.autostartSeed, scenario)
    local newGame = started and self.loadJob ~= nil and self.loadJob.kind == "new"
    Log.Info("SceneTeardownTest: New Game from the menu after the game %s%s", newGame and "started" or "FAILED",
        started and "" or (": " .. tostring(err)))
    local ok = count == 0 and self.lastSweep == 0 and newGame and not worldHeld
    self:quit(ok and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SceneTeardownTest
