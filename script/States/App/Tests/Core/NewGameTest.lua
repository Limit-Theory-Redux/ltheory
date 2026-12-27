-- Starts a new game the way the main menu's New Game does (`GameState.startGame`, which runs
-- `LimitTheoryRedux:newGame` as a task behind the loading screen), and checks the frames go on
-- while the world is generated: no frame of it takes long (each body's surface is generated a
-- slice of a frame at a time), the loading screen counts the bodies, and the game starts with its
-- star system, the player's ship and the stations. Then it runs the game a while and quits.
--
--   LTHEORY_NEWGAME_SEED     the universe seed (default 7)
--   LTHEORY_NEWGAME_FRAMES   frames to run the game after it started (default 120)
--   LTHEORY_NEWGAME_YEARS    years of history with the timelapse (default 1000)
--   LTHEORY_NEWGAME_SIZE     the galaxy's size (`GalaxySettings.sizes`), LTHEORY_NEWGAME_DIMS its
--                            dimensions (2 or 3); New Game's settings by default
--   LTHEORY_NEWGAME_TIMELAPSE=1  keep the history's timelapse, the loading screen: it must play while
--                            the star system is still generated, and be skipped once the world is built
--   LTHEORY_NEWGAME_TIMELAPSE=early  the timelapse, skipped as soon as it shows (the history still
--                            being made)
--   Both must end on the screen the player enters the game from (`UI/EnterScreen`): it tells who holds
--   the start system, its neighbours and what happened there, each as the history has it, and waits
--   there, the prompt only once the world is built; then one press begins the game, and a long frame of
--   its start stays behind the black.
--   LTHEORY_NEWGAME_TIMELAPSE=alone  as early, in a run nobody watches: the game must begin without a press
--   LTHEORY_NEWGAME_SHOTS    a folder: with the timelapse, a screenshot while the system is generated,
--                            and the last screen's at its first line, complete and as the game comes up
--   LTHEORY_NEWGAME_WINDOWS  with the shots, window sizes ("1920x1080,960x540") to show the complete last
--                            screen in as well
local Scenarios = require('Config.Scenarios')
local SaveGame  = require('Core.Save.SaveGame')
local Game      = require('States.App.LTheoryRedux')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LoadingGame = require('UI.HmGui.Pages.LoadingGame')
local EnterScreen = require('UI.EnterScreen')
local LocalHistory = require('Shared.History.LocalHistory')
local StoryChecks = require('States.App.Tests.Support.StoryChecks')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local PhotoModeSystem = require('Modules.Cameras.Systems.PhotoModeSystem')

---@class NewGameTest: LimitTheoryRedux
local NewGameTest = Subclass("NewGameTest", Game)

local SEED = tonumber(os.getenv('LTHEORY_NEWGAME_SEED')) or 7
local FRAMES = tonumber(os.getenv('LTHEORY_NEWGAME_FRAMES')) or 120
local MODE = os.getenv('LTHEORY_NEWGAME_TIMELAPSE')
local ALONE = MODE == 'alone'
local EARLY_SKIP = MODE == 'early' or ALONE
local TIMELAPSE = MODE == '1' or EARLY_SKIP
local YEARS = tonumber(os.getenv('LTHEORY_NEWGAME_YEARS')) or 1000
local SIZE, DIMS = os.getenv('LTHEORY_NEWGAME_SIZE'), tonumber(os.getenv('LTHEORY_NEWGAME_DIMS'))
-- Seconds until the prompt has come up, and the frames after it that it must wait unanswered.
local PROMPT_SHOWN = 1
local WAIT_FRAMES = 60
-- The longest frame while the game comes up out of the black that may show, in milliseconds, and how much
-- of the black must cover a longer one.
local SEEN_FRAME_MS, COVERED = 150, 0.98
local SHOTS = os.getenv('LTHEORY_NEWGAME_SHOTS')
-- The last screen's other window sizes, and the frames each is given before its picture.
local WINDOWS, SETTLE_FRAMES = {}, 20
for size in (SHOTS and os.getenv('LTHEORY_NEWGAME_WINDOWS') or ''):gmatch("[^,]+") do WINDOWS[#WINDOWS + 1] = size end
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
scenario.historyYears = TIMELAPSE and YEARS or 100
if SIZE or DIMS then
    scenario.galaxySettings = DeepClone(Config.gen.galaxy)
    scenario.galaxySettings.size = SIZE or scenario.galaxySettings.size
    scenario.galaxySettings.dimensions = DIMS or scenario.galaxySettings.dimensions
end

function NewGameTest:onInit()
    Game.onInit(self)
    -- The test presses the key itself, but in the run nobody watches.
    self.unattended = ALONE
    if SHOTS and TIMELAPSE then self.captureMode = true end
end

function NewGameTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    -- The time the picture takes is not the frame's.
    self.lastFrame = nil
    Log.Info("NewGameTest: saved %s", path)
end

---The timelapse as the loading screen: it plays while the system is generated; once the world is built
---it is skipped to the present.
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
        self:check(#SpawnerSystem:getStations() > 0, "the stations are built while the timelapse waits (%d)",
            #SpawnerSystem:getStations())
        self:check(self.player == nil, "the game waits for the timelapse")
    elseif self.readyFrames == 5 and not job.enter then
        timelapse:skip()
        self:check(timelapse:atPresent(), "a skip goes to the present")
    end
end

---What the last screen tells is what the history has.
function NewGameTest:checkStory(timelapse, enter)
    local story = enter.story
    self:check(story.system == self.galaxySystem, "the story is the start system's (%s)", tostring(story.system))
    self:check(#story.neighbours > 0, "it names the neighbours")
    self:check(#story.events > 0, "it tells of a local event")
    StoryChecks(timelapse.model, timelapse.frames, story, function(...) self:check(...) end)
    for _, line in ipairs(enter.lines) do
        self:check(not (line.text or ""):find("nil"), "a line has all its words (%s)", tostring(line.text))
        Log.Info("NewGameTest: the screen tells: %s%s%s", line.year and line.year .. "  " or "",
            line.name and line.name .. " (" .. line.systems .. " systems)  " or "", line.text or "")
    end
end

---The last screen: it waits for the key, the prompt only on a built world, and one press enters.
function NewGameTest:watchEnter(job, timelapse, enter)
    self.enterFrames = (self.enterFrames or 0) + 1
    if self.enterFrames == 1 then
        Log.Info("NewGameTest: the last screen came with the world %s (%.0f%%)",
            job.ready and "built" or "still being built", job.fraction * 100)
        local clock = TimeStamp.Now()
        LocalHistory.of(timelapse.model, timelapse.annals, timelapse.frames, enter.system)
        Log.Info("NewGameTest: the story takes %.1f ms", clock:getElapsed() * 1000)
        self:checkStory(timelapse, enter)
    end
    if SHOTS and not self.firstShot and enter.age > enter.lines[2].at then
        self.firstShot = true
        self.shot = string.format("%s/enter-first-line.png", SHOTS)
    end
    self:check(self.player == nil or enter:isDone(), "the game waits behind the last screen")
    if enter.prompted and not job.ready then self:check(false, "the prompt waits for the world") end
    if not enter.prompted then return end
    if ALONE or enter.prompted < PROMPT_SHOWN then return end
    self.promptFrames = (self.promptFrames or 0) + 1
    if self.promptFrames == WAIT_FRAMES then
        self:check(not enter.leaving and not enter:isDone(), "the screen waits for the key")
        self:check(self:maxFps() == Config.render.general.menuFps,
            "while it waits for the key the frames are limited (%d)", self:maxFps())
        if SHOTS then self.shot = string.format("%s/enter-complete.png", SHOTS) end
        self.windowWas = { Window:width(), Window:height() }
        return
    end
    -- Then in each other window size, and back in its own the press.
    local after = self.promptFrames - WAIT_FRAMES
    local index = math.floor(after / SETTLE_FRAMES)
    if after <= 0 then return end
    if after % SETTLE_FRAMES == 0 and index <= #WINDOWS then
        local x, y = WINDOWS[index]:match("(%d+)x(%d+)")
        Window:setSize(tonumber(x), tonumber(y))
    elseif after % SETTLE_FRAMES == SETTLE_FRAMES - 1 and index >= 1 and index <= #WINDOWS then
        self.shot = string.format("%s/enter-complete-%s.png", SHOTS, WINDOWS[index])
    elseif after == SETTLE_FRAMES * (#WINDOWS + 1) then
        if #WINDOWS > 0 then Window:setSize(self.windowWas[1], self.windowWas[2]) end
    elseif after == SETTLE_FRAMES * (#WINDOWS + 2) then
        enter:press()
        self.pressed = true
        self:check(enter.leaving ~= nil, "one press enters the game")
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
        if job and job.enter then self.named = job.enter.story.place end
        if job and job.enter then self:watchEnter(job, job.timelapse, job.enter) end
    elseif self.phase == "playing" then
        -- The frame before this one was drawn under `lastCover`.
        self.longestStart = math.max(self.longestStart or 0, frameMs)
        if (self.lastCover or 1) < COVERED then self.longestSeen = math.max(self.longestSeen or 0, frameMs) end
        if SHOTS and not self.arrivalShot and EnterScreen.cover() > 0 and EnterScreen.cover() < 0.5 then
            self.arrivalShot = true
            self.shot = string.format("%s/enter-arrival.png", SHOTS)
        end
        self.lastCover = EnterScreen.cover()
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
        if TIMELAPSE then
            self:check(self.enterFrames ~= nil, "the loading ended on the last screen")
            self:check(ALONE or self.pressed == true, "the game began with the press")
            self:check(self.historyTimelapse == nil and not GameState.paused, "the timelapse is gone, the game runs")
            self:check(EnterScreen.cover() == 1, "the game starts behind the black")
            local remnant = self.named and self.named.remnant
            self:check(require('Modules.Missions').NamedPlace.kept() == (remnant and remnant.id),
                "the place the screen named is kept (%s)", self.named and self.named.kind or "none named")
        end
        if EARLY_SKIP then
            self:check(self.skippedEarly == true, "the timelapse was skipped while the history was made")
        elseif TIMELAPSE then
            self:check((self.playedWhileLoading or 0) > 30, "the timelapse played while the system was generated (%d frames)",
                self.playedWhileLoading or 0)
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
        if self.framesAfter >= FRAMES and EnterScreen.cover() == 0 then
            if TIMELAPSE then
                Log.Info("NewGameTest: the longest frame of the game's start took %.0f ms, the longest seen %.0f ms",
                    self.longestStart or 0, self.longestSeen or 0)
                self:check((self.longestSeen or 0) < SEEN_FRAME_MS,
                    "no long frame shows as the game comes up (%.0f ms)", self.longestSeen or 0)
            end
            self:finish()
        end
    end
end

return NewGameTest
