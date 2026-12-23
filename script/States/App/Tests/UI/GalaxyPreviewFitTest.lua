-- Opens New Game's galaxy step and checks that its preview holds its size while the galaxy turns:
-- the scale of every projection the preview draws (`GalaxyMap:projector`) stays within
-- SCALE_TOLERANCE of the first while the yaw turns through TURN radians, in the 3D map and side
-- views. Logs each failed check and ends with a failure exit code.
local Game = require('States.App.LTheoryRedux')
local GalaxyMap = require('UI.GalaxyMap')
local UIPageMainMenu = require('UI.HmGui.Pages.MainMenu')
local Scenarios = require('Config.Scenarios')

---@class GalaxyPreviewFitTest: LimitTheoryRedux
local GalaxyPreviewFitTest = Subclass("GalaxyPreviewFitTest", Game)

-- How far the scale may move over the turn (the preview's own rounding is far below this).
local SCALE_TOLERANCE = 1e-3
-- The turn each view is watched through, radians (the preview turns 0.12 a second on its own).
local TURN = 0.6
-- Frames each view is given at most, and before its preview is drawn at all.
local VIEW_FRAMES = 3600
local START = 30

function GalaxyPreviewFitTest:onInit()
    Game.onInit(self)
    self.passed, self.failed = 0, 0
    self.frames = 0
    -- Every projection the preview asks for, by its yaw: its scale.
    local test = self
    local projector = GalaxyMap.projector
    GalaxyMap.projector = function(map, xs, ys, zs, x0, y0, w, h, tilt, yaw, ...)
        local project, params = projector(map, xs, ys, zs, x0, y0, w, h, tilt, yaw, ...)
        if test.watch then test:record(yaw, params.scale) end
        return project, params
    end
end

function GalaxyPreviewFitTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("GalaxyPreviewFitTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

function GalaxyPreviewFitTest:record(yaw, scale)
    local w = self.watch
    if not w.yaw0 then w.yaw0, w.scale0, w.low, w.high = yaw, scale, scale, scale end
    w.low, w.high, w.turned = math.min(w.low, scale), math.max(w.high, scale), math.abs(yaw - w.yaw0)
end

---Watches the preview in the view named `name` (its index in the view list is `index`).
function GalaxyPreviewFitTest:watchView(index, name)
    local View = require('UI.HmGui.Views.MainMenu.NewgameGalaxy')
    View.setPreviewView(index)
    self.watch = { name = name, from = self.frames }
end

---Ends the watched view's check: the scale's spread over the turn.
function GalaxyPreviewFitTest:endView()
    local w = self.watch
    self.watch = nil
    if not w.scale0 then return self:check(false, w.name .. ": the preview was drawn") end
    local spread = (w.high - w.low) / w.scale0
    Log.Info("GalaxyPreviewFitTest: %s turned %.2f rad, scale %.4g..%.4g (spread %.2e)", w.name, w.turned,
        w.low, w.high, spread)
    self:check(w.turned >= TURN, w.name .. ": the preview turned", string.format("%.2f rad", w.turned))
    self:check(spread <= SCALE_TOLERANCE, w.name .. ": the preview's scale holds as it turns",
        string.format("spread %.2e", spread))
end

function GalaxyPreviewFitTest:onInput(data)
    Game.onInput(self, data)
    self.frames = self.frames + 1
    local f = self.frames
    if f == START then
        for i, s in ipairs(Scenarios) do
            if s.id == 'Galaxy' then require('UI.HmGui.Views.MainMenu.Newgame').setScenarioIndex(i) end
        end
        UIPageMainMenu:setView('NewgameGalaxy')
        self.views = { { 1, "3D map" }, { 2, "side" } }
        self.next = 1
    elseif self.views and not self.watch then
        local v = self.views[self.next]
        if not v then
            Log.Info("GalaxyPreviewFitTest: %d checks passed, %d failed", self.passed, self.failed)
            self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
            self.views = nil
            return
        end
        self.next = self.next + 1
        self:watchView(v[1], v[2])
    elseif self.watch then
        local w = self.watch
        if (w.turned or 0) >= TURN or f - w.from >= VIEW_FRAMES then self:endView() end
    end
end

return GalaxyPreviewFitTest
