-- Starts a new game the way the main menu's New Game does (`GameState.startGame`, which runs
-- `LimitTheoryRedux:newGame` as a task behind the loading screen), and checks the frames go on
-- while the world is generated: no frame of it takes long (each body's surface is generated a
-- slice of a frame at a time), the loading screen counts the bodies, and the game starts with its
-- star system, the player's ship and the stations. Then it runs the game a while and quits.
--
--   LTHEORY_NEWGAME_SEED     the universe seed (default 7)
--   LTHEORY_NEWGAME_FRAMES   frames to run the game after it started (default 120)
--   LTHEORY_NEWGAME_TIMELAPSE=1  keep the history's timelapse: the stations must be built before it
--                            plays, and skipping it must not stall a frame
local Scenarios = require('Config.Scenarios')
local SaveGame  = require('Core.Save.SaveGame')
local Game      = require('States.App.LTheoryRedux')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LoadingGame = require('UI.HmGui.Pages.LoadingGame')

---@class NewGameTest: LimitTheoryRedux
local NewGameTest = Subclass("NewGameTest", Game)

local SEED = tonumber(os.getenv('LTHEORY_NEWGAME_SEED')) or 7
local FRAMES = tonumber(os.getenv('LTHEORY_NEWGAME_FRAMES')) or 120
local TIMELAPSE = os.getenv('LTHEORY_NEWGAME_TIMELAPSE') == '1'
-- Frames of the menu before New Game is pressed.
local MENU_FRAMES = 10
-- The longest a frame of the generation may take, in milliseconds. A load's frames stay under a
-- quarter of a second (`Save/GameSaveTest`); a new game also builds the hulls a load takes from the
-- generators' caches, whose longest single steps (a station hull's generation, a ship's) take up to
-- about 0.2 s; the bakes and the surfaces are spread over frames.
local LONGEST_FRAME_MS = 500
-- A frame this long is logged, with what the generation was doing.
local LONG_FRAME_MS = 250

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100

function NewGameTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("NewGameTest: FAILED: " .. what, ...)
    end
end

function NewGameTest:finish()
    Log.Info("NewGameTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function NewGameTest:onInput(data)
    local now = Engine:getTime()
    local frameMs = self.lastFrame and (now - self.lastFrame) * 1000 or 0
    self.lastFrame = now
    if self.phase == "generating" then
        self.generationFrames = self.generationFrames + 1
        local job = SaveGame.loading
        if frameMs >= LONG_FRAME_MS then
            Log.Info("NewGameTest: a frame of %.0f ms after '%s'", frameMs, tostring(self.lastLabel))
        end
        if frameMs > self.longest then
            -- What the frame before this one did (the label it left).
            self.longest, self.longestLabel = frameMs, self.lastLabel
        end
        if job and job.label ~= self.lastLabel then
            self.lastLabel = job.label
            self.labels = self.labels + 1
        end
        if job and job.backdrop then self.sawBackdrop = true end
    end
    Game.onInput(self, data)

    self.menuFrames = (self.menuFrames or 0) + 1
    if not self.phase and self.menuFrames >= MENU_FRAMES then
        -- Without the timelapse, the game starts as soon as its world is built.
        GameState.gen.historyTimelapse = TIMELAPSE
        self.phase, self.longest, self.generationFrames, self.labels = "generating", 0, 0, 0
        self.clock = TimeStamp.Now()
        self.pageUpdates = LoadingGame.updates
        GameState.startGame(SEED, scenario)
        self:check(self.loadJob ~= nil and self.loadJob.kind == "new", "New Game runs as a task")
        self:check(self.playerShip == nil, "New Game returns before the world is built")
    elseif self.phase == "generating" and not self.loadJob and self.historyTimelapse then
        -- The timelapse plays as the loading view: the world, stations included, is built by now.
        local stations = #SpawnerSystem:getStations()
        self:check(stations > 0, "the stations were built before the timelapse (%d)", stations)
        self.phase, self.skipFrames, self.longestAfterSkip = "timelapse", 0, 0
    elseif self.phase == "timelapse" then
        self.skipFrames = self.skipFrames + 1
        if self.historyTimelapse then
            -- Skip to the present, then end it (a second skip).
            if self.skipFrames == 5 or self.skipFrames == 6 then self.historyTimelapse:skip() end
        else
            -- The frames after it ended: the scenario and the controller only.
            self.longestAfterSkip = math.max(self.longestAfterSkip, frameMs)
            if self.skipFrames > 15 then
                Log.Info("NewGameTest: after the timelapse, the longest frame took %.0f ms", self.longestAfterSkip)
                self:check(self.longestAfterSkip < LONGEST_FRAME_MS, "no frame after the timelapse took %d ms or more (%.0f)",
                    LONGEST_FRAME_MS, self.longestAfterSkip)
                self:check(self.playerShip ~= nil, "the game started with the player's ship")
                self.phase, self.framesAfter = "playing", 0
            end
        end
    elseif self.phase == "generating" and not self.loadJob then
        Log.Info("NewGameTest: generated in %.0f ms over %d frames; the longest frame took %.0f ms (after '%s'); %d progress labels",
            self.clock:getElapsed() * 1000, self.generationFrames, self.longest, tostring(self.longestLabel), self.labels)
        self:check(self.playerShip ~= nil, "the game started with the player's ship")
        local stations = #SpawnerSystem:getStations()
        self:check(stations > 0, "the game started with stations (%d)", stations)
        self:check(self.longest < LONGEST_FRAME_MS, "no frame of the generation took %d ms or more (%.0f)",
            LONGEST_FRAME_MS, self.longest)
        self:check(self.generationFrames > 30, "the generation ran over frames (%d)", self.generationFrames)
        self:check(self.labels > 10, "the loading screen counted the bodies (%d labels)", self.labels)
        self:check(self.sawBackdrop == true, "the loading screen showed the new galaxy")
        local built = LoadingGame.updates - self.pageUpdates
        self:check(built > self.generationFrames * 0.9, "the loading screen was built every frame (%d of %d)",
            built, self.generationFrames)
        self.phase, self.framesAfter = "playing", 0
        if not self.playerShip then self:finish() end
    elseif self.phase == "playing" then
        self.framesAfter = self.framesAfter + 1
        if self.framesAfter >= FRAMES then self:finish() end
    end
end

return NewGameTest
