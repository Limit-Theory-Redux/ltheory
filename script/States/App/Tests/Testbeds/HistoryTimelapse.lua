-- History timelapse testbed: generates a galaxy (`Shared/Galaxy`), runs its history (`Shared/History`) on
-- it, recording a frame every few years, and plays the ownership timelapse (`UI/HistoryTimelapse`) as
-- New Game's loading screen does: the history runs as a task over frames and plays as it is made, paced
-- to a set length whatever the history's, skippable by a click or a key, settling on the present. Logs
-- the time the galaxy and the history took. With LTHEORY_CAPTURE and LTHEORY_CAPTURE_EXTRA_FRAMES it
-- saves frames for a video; with LTHEORY_TIMELAPSE_SHOTS (a folder), a screenshot while the history is
-- still being made and one at the present, then it quits.
--
--   LTHEORY_MUTE=1 LTHEORY_TIMELAPSE_YEARS=500 ./bin/ltr Testbeds/HistoryTimelapse
--
-- Environment (all optional):
--   LTHEORY_TIMELAPSE_YEARS    years of history (default 500)
--   LTHEORY_TIMELAPSE_EVERY    years between frames (default 2)
--   LTHEORY_TIMELAPSE_SECONDS  the playback's length (default 30)
--   LTHEORY_TIMELAPSE_SEED     the galaxy's and the history's seed (default 1)
--   LTHEORY_TIMELAPSE_COUNT    systems in the galaxy (default: the ruleset's)
--   LTHEORY_TIMELAPSE_RULESET  the galaxy ruleset (default StandardGalaxy)
--   LTHEORY_TIMELAPSE_SHOTS    a folder: the two screenshots
--   LTHEORY_TIMELAPSE_REALMS   1: the realms on from the start (the R key turns them on and off)
-- Design: doc/script/history.md, doc/script/galaxy.md

local Application = require('States.Application')
local History = require('Shared.History')
local Galaxy = require('Shared.Galaxy')
local HistoryTimelapse = require('UI.HistoryTimelapse')

---@class HistoryTimelapseTestbed: Application
local TimelapseTest = Subclass("HistoryTimelapseTestbed", Application)

local YEARS = tonumber(os.getenv('LTHEORY_TIMELAPSE_YEARS')) or 500
local EVERY = tonumber(os.getenv('LTHEORY_TIMELAPSE_EVERY')) or 2
local SECONDS = tonumber(os.getenv('LTHEORY_TIMELAPSE_SECONDS')) or 30
local SEED = tonumber(os.getenv('LTHEORY_TIMELAPSE_SEED')) or 1
local SHOTS = os.getenv('LTHEORY_TIMELAPSE_SHOTS')
local FrameScheduler = require('Shared.Tools.FrameScheduler')

function TimelapseTest:onInit()
    local Rulesets = require('Config.Gen.Rulesets')
    local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
    local name = os.getenv('LTHEORY_TIMELAPSE_RULESET') or "StandardGalaxy"
    local ruleset = GalaxySettings.apply(Rulesets.Galaxies[name] or Rulesets.Galaxies.StandardGalaxy,
        { count = tonumber(os.getenv('LTHEORY_TIMELAPSE_COUNT')) })
    local clock = TimeStamp.Now()
    self.graph = Galaxy.Generator.generate(ruleset, SEED)
    local galaxySeconds = clock:getElapsed()
    -- The history as a task, played as its frames come.
    local frames = {}
    local timelapse = HistoryTimelapse(self.graph, nil, frames, nil, { seconds = SECONDS,
        total = 1 + math.ceil(YEARS / EVERY), complete = false })
    self.timelapse = timelapse
    timelapse.realms = os.getenv('LTHEORY_TIMELAPSE_REALMS') == '1'
    if SHOTS then self.captureMode = true end
    FrameScheduler:spawn("history", function()
        clock = TimeStamp.Now()
        local model, _, annals = History.runOnGalaxy(self.graph, SEED, YEARS, { record = EVERY, frames = frames,
            onModel = function(m) timelapse:setModel(m) end, onStep = function() FrameScheduler:checkpoint() end })
        timelapse:finish(model, annals)
        Log.Info("HistoryTimelapse: galaxy of %d systems in %.2f s; %d years of history, %d frames, %d events in %.2f s (over frames)",
            #self.graph.systems, galaxySeconds, YEARS, #frames, #model.events, clock:getElapsed())
    end)
end

function TimelapseTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("HistoryTimelapse: saved %s", path)
end

function TimelapseTest:onInput(data)
    self:handleAppInput()
    if not self.timelapse then return end
    self.timelapse:handleInput()
end

function TimelapseTest:onPreRender(data)
    Application.onPreRender(self, data)
    if not self.timelapse then return end
    local timelapse = self.timelapse
    timelapse:update(data:deltaTime())
    if SHOTS then
        -- One while the history is still being written (or early, when it was quick), one at the present.
        self.shotFrames = (self.shotFrames or 0) + 1
        if self.shotFrames == 90 then
            self.shot = string.format("%s/timelapse-early.png", SHOTS)
            Log.Info("HistoryTimelapse: early shot at %.1f s, %d frames made, complete %s", timelapse.elapsed, #timelapse.frames,
                tostring(timelapse.complete))
        end
        if self.shotFrames >= 100 and not timelapse:atPresent() then timelapse:skip() end
        if timelapse.presentFor and timelapse.presentFor > 1.5 and not self.lastShot then
            self.lastShot = true
            self.shot = string.format("%s/timelapse-present.png", SHOTS)
        end
        if self.lastShot and not self.shot then self:quit() end
        return
    end
    if timelapse.done and not self.capturePath then self:quit() end
end

function TimelapseTest:onRender(data)
    Application.onRender(self, data)
    if not self.timelapse then return end
    self:immediateUI(function()
        self.timelapse:draw(0, 0, self.resX, self.resY)
    end)
end

return TimelapseTest
