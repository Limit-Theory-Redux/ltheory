-- History timelapse testbed: generates a galaxy (`Shared/Galaxy`), runs its history (`Shared/History`) on
-- it, recording a frame every few years, and plays the ownership timelapse (`UI/HistoryTimelapse`) as the
-- loading screen will: paced to a set length whatever the history's, skippable by a click or a key,
-- settling on the present. Logs the time the galaxy and the history took. With LTHEORY_CAPTURE and
-- LTHEORY_CAPTURE_EXTRA_FRAMES it saves frames for a video.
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
-- Design: doc/script/history.md, doc/script/galaxy.md

local Application = require('States.Application')
local History = require('Shared.History')
local Recorder = require('Shared.History.Recorder')
local Galaxy = require('Shared.Galaxy')
local HistoryTimelapse = require('UI.HistoryTimelapse')

---@class HistoryTimelapseTestbed: Application
local TimelapseTest = Subclass("HistoryTimelapseTestbed", Application)

local YEARS = tonumber(os.getenv('LTHEORY_TIMELAPSE_YEARS')) or 500
local EVERY = tonumber(os.getenv('LTHEORY_TIMELAPSE_EVERY')) or 2
local SECONDS = tonumber(os.getenv('LTHEORY_TIMELAPSE_SECONDS')) or 30
local SEED = tonumber(os.getenv('LTHEORY_TIMELAPSE_SEED')) or 1

function TimelapseTest:onInit()
    local Rulesets = require('Config.Gen.Rulesets')
    local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
    local name = os.getenv('LTHEORY_TIMELAPSE_RULESET') or "StandardGalaxy"
    local ruleset = GalaxySettings.apply(Rulesets.Galaxies[name] or Rulesets.Galaxies.StandardGalaxy,
        { count = tonumber(os.getenv('LTHEORY_TIMELAPSE_COUNT')) })
    local clock = TimeStamp.Now()
    self.graph = Galaxy.Generator.generate(ruleset, SEED)
    local galaxySeconds = clock:getElapsed()
    clock = TimeStamp.Now()
    local model = History.standard({ seed = SEED })
    model:fromGalaxy(self.graph, math.max(1, math.floor(#self.graph.systems / 12)))
    local frames = Recorder.run(model, YEARS, EVERY)
    local annals = History.Annals(model):compile()
    Log.Info("HistoryTimelapse: galaxy of %d systems in %.2f s; %d years of history, %d frames, %d events in %.2f s",
        #self.graph.systems, galaxySeconds, YEARS, #frames, #model.events, clock:getElapsed())
    self.timelapse = HistoryTimelapse(self.graph, model, frames, annals, { seconds = SECONDS })
end

function TimelapseTest:onInput(data)
    self:handleAppInput()
    if not self.timelapse then return end
    for _, button in ipairs({ Button.MouseLeft, Button.KeyboardSpace, Button.KeyboardEnter, Button.KeyboardEscape }) do
        if Input:isPressed(button) then self.timelapse:skip() end
    end
end

function TimelapseTest:onPreRender(data)
    Application.onPreRender(self, data)
    if not self.timelapse then return end
    self.timelapse:update(data:deltaTime())
    if self.timelapse.done and not self.capturePath then self:quit() end
end

function TimelapseTest:onRender(data)
    Application.onRender(self, data)
    if not self.timelapse then return end
    self:immediateUI(function()
        self.timelapse:draw(0, 0, self.resX, self.resY)
    end)
end

return TimelapseTest
