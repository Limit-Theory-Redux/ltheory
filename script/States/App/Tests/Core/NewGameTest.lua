-- Starts a new game the way the main menu's New Game does (`GameState.startGame`, which runs
-- `LimitTheoryRedux:newGame` as a task behind the loading screen), and checks the frames go on
-- while the world is generated: no frame of it takes long (each body's surface is generated a
-- slice of a frame at a time), the loading screen counts the bodies, and the game starts with its
-- star system, the player's ship and the stations. Then it runs the game a while and quits.
--
--   LTHEORY_NEWGAME_SEED     the universe seed (default 7)
--   LTHEORY_NEWGAME_FRAMES   frames to run the game after it started (default 120)
--   LTHEORY_NEWGAME_TIMELAPSE=1  keep the history's timelapse, the loading screen: it must play while
--                            the star system is still generated, wait at the present once the world
--                            is built, and skipping it must begin the game without a stalled frame
--   LTHEORY_NEWGAME_TIMELAPSE=early  the timelapse, skipped as soon as it shows (the history still
--                            being made): the game must begin once the history and the world are made,
--                            without the timelapse played
--   LTHEORY_NEWGAME_SHOTS    a folder: with the timelapse, a screenshot while the system is generated
--                            and one at the present
local Scenarios = require('Config.Scenarios')
local SaveGame  = require('Core.Save.SaveGame')
local Game      = require('States.App.LTheoryRedux')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LoadingGame = require('UI.HmGui.Pages.LoadingGame')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local PhotoModeSystem = require('Modules.Cameras.Systems.PhotoModeSystem')

---@class NewGameTest: LimitTheoryRedux
local NewGameTest = Subclass("NewGameTest", Game)

local SEED = tonumber(os.getenv('LTHEORY_NEWGAME_SEED')) or 7
local FRAMES = tonumber(os.getenv('LTHEORY_NEWGAME_FRAMES')) or 120
local EARLY_SKIP = os.getenv('LTHEORY_NEWGAME_TIMELAPSE') == 'early'
local TIMELAPSE = os.getenv('LTHEORY_NEWGAME_TIMELAPSE') == '1' or EARLY_SKIP
local SHOTS = os.getenv('LTHEORY_NEWGAME_SHOTS')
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
scenario.historyYears = TIMELAPSE and 1000 or 100

function NewGameTest:onInit()
    Game.onInit(self)
    if SHOTS and TIMELAPSE then self.captureMode = true end
end

function NewGameTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("NewGameTest: saved %s", path)
end

---The timelapse as the loading screen: it plays while the system is generated; once the world is built
---it waits, then is skipped to the present and begun.
function NewGameTest:watchTimelapse(job, timelapse)
    if EARLY_SKIP then
        if not self.skippedEarly and not timelapse.complete then
            self.skippedEarly = true
            timelapse:skip()
            self:check(timelapse.skipWanted and not timelapse.done, "a skip while the history is made is kept for later")
            self:check(timelapse:hintText():find("once the history is made") ~= nil,
                "the key's text says the skip waits for the history (%s)", timelapse:hintText())
        end
        return
    end
    if job.label ~= "Ready" then
        if job.fraction < 0.9 and timelapse.elapsed > 0 and #timelapse.frames > 1 then
            self.playedWhileLoading = (self.playedWhileLoading or 0) + 1
        end
        if SHOTS and not self.earlyShot and job.fraction > 0.4 then
            self.earlyShot = true
            self.shot = string.format("%s/newgame-loading.png", SHOTS)
        end
        return
    end
    self.readyFrames = (self.readyFrames or 0) + 1
    if self.readyFrames == 1 then
        Log.Info("NewGameTest: the world was built %.1f s into the timelapse (%d of %d frames made, complete %s)",
            timelapse.elapsed, #timelapse.frames, timelapse.total, tostring(timelapse.complete))
        self:check(#SpawnerSystem:getStations() > 0, "the stations are built while the timelapse waits (%d)", #SpawnerSystem:getStations())
        self:check(not timelapse.done and self.player == nil, "the game waits for the timelapse")
    elseif self.readyFrames == 5 then
        timelapse:skip()
        self:check(timelapse:atPresent(), "a skip goes to the present")
    elseif self.readyFrames == 70 then
        if SHOTS then self.shot = string.format("%s/newgame-present.png", SHOTS) end
    elseif self.readyFrames == 80 then
        timelapse:skip()
        self:check(timelapse.done, "a second skip begins the game")
    end
end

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
        if job and job.timelapse then self:watchTimelapse(job, job.timelapse) end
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
    elseif self.phase == "generating" and not self.loadJob then
        if EARLY_SKIP then
            self:check(self.skippedEarly == true, "the timelapse was skipped while the history was made")
            self:check(self.historyTimelapse == nil and not GameState.paused, "the early skip began the game")
        elseif TIMELAPSE then
            self:check((self.playedWhileLoading or 0) > 30, "the timelapse played while the system was generated (%d frames)",
                self.playedWhileLoading or 0)
            self:check(self.readyFrames ~= nil and self.readyFrames >= 80, "the game began once the timelapse was skipped")
            self:check(self.historyTimelapse == nil and not GameState.paused, "the timelapse is gone and the game runs")
        end
        Log.Info("NewGameTest: generated in %.0f ms over %d frames; the longest frame took %.0f ms (after '%s'); %d progress labels",
            self.clock:getElapsed() * 1000, self.generationFrames, self.longest, tostring(self.longestLabel), self.labels)
        self:check(self.playerShip ~= nil, "the game started with the player's ship")
        -- The menu's attract camera films behind the menu only: the game begins in flight.
        self:check(not CinematicDirector:isActive() and not PhotoModeSystem:isActive(),
            "the game begins in flight, not filming (cinematic %s, photo %s)", tostring(CinematicDirector:isActive()),
            tostring(PhotoModeSystem:isActive()))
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
