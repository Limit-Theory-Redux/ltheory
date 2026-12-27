-- Checks that a route leg with a hidden end still shows its visible part: through a real map camera
-- looking at the leg's far end from a distance, with the near end behind the eye. A leg with both ends
-- shown is unchanged, a leg with both ends hidden and the middle shown is found, and a leg that is
-- wholly hidden gives nothing. Logs each failed check and ends with a failure exit code.

local Application             = require("States.Application")
local MapCamera               = require("Modules.Map.MapCamera")
local RouteOverlayRenderSystem = require("Modules.UI.Systems.RouteOverlayRenderSystem")

---@class UIRouteOverlayClipTest: Application
local RouteOverlayClipTest = Subclass("UIRouteOverlayClipTest", Application)

local VIEW_W, VIEW_H = 1280, 720
local DIST = 1000
local PIXEL_TOLERANCE = 1

function RouteOverlayClipTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("UIRouteOverlayClipTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

local function project(camera, pos)
    return camera:project(pos.x, pos.y, pos.z)
end

function RouteOverlayClipTest:onInit()
    self.passed, self.failed = 0, 0

    -- The eye is DIST in front of the focus (at the origin), looking down -z.
    local camera = MapCamera()
    camera:set(0, 0, 0, DIST)
    camera.yaw, camera.yawTarget, camera.pitch, camera.pitchTarget = 0, 0, 0, 0
    camera:update(0, VIEW_W, VIEW_H)
    local toScreen = function(_, pos) return project(camera, pos) end
    local span = RouteOverlayRenderSystem.visibleSpan

    local focusX, focusY = VIEW_W * 0.5, VIEW_H * 0.5
    local near = function(a, b) return a ~= nil and math.abs(a - b) <= PIXEL_TOLERANCE end

    -- The ship is behind the eye, the target is the focus: the leg shows up to the target.
    local ship, target = Position(0, 0, 3 * DIST), Position(0, 0, 0)
    self:check(toScreen(nil, ship) == nil, "the ship is hidden behind the eye")
    local x1, y1, x2, y2 = span(toScreen, nil, ship, target)
    self:check(x1 ~= nil, "a leg from behind the eye shows its visible part")
    self:check(near(x2, focusX) and near(y2, focusY), "the visible part ends at the target",
        string.format("%s, %s", tostring(x2), tostring(y2)))

    -- The same leg walked from the target: the span runs from the target.
    x1, y1, x2, y2 = span(toScreen, nil, target, ship)
    self:check(near(x1, focusX) and near(y1, focusY), "the span starts at the end nearer the first point")

    -- Both ends shown: unchanged.
    local a, b = Position(-100, 0, 0), Position(100, 0, 0)
    local ax, ay = toScreen(nil, a)
    local bx, by = toScreen(nil, b)
    x1, y1, x2, y2 = span(toScreen, nil, a, b)
    self:check(x1 == ax and y1 == ay and x2 == bx and y2 == by, "a leg with both ends shown is unchanged")

    -- A leg that stays behind the eye is wholly hidden.
    local hidden = span(toScreen, nil, Position(-200, 0, 3 * DIST), Position(200, 0, 3 * DIST))
    self:check(hidden == nil, "a leg that stays behind the eye gives nothing")

    -- A leg from behind the eye through the view shows.
    x1 = span(toScreen, nil, Position(0, 0, 2 * DIST), Position(0, 0, -2 * DIST))
    self:check(x1 ~= nil, "a leg from behind the eye through the view shows")

    -- A leg whose both ends are absurdly far to the side, crossing the view in the middle.
    local left, right = Position(-1e6, 0, 0), Position(1e6, 0, 0)
    x1, y1, x2, y2 = span(toScreen, nil, left, right)
    self:check(x1 ~= nil and x2 ~= nil, "a leg crossing the view with both ends off the screen shows",
        tostring(x1))

    -- The label sits in the middle of the part of a leg that is on the screen.
    local label = RouteOverlayRenderSystem.labelPoint
    local lx, ly = label({ focusX, focusY, focusX + 4 * VIEW_W, focusY }, VIEW_W, VIEW_H)
    self:check(near(lx, (focusX + VIEW_W) * 0.5) and near(ly, focusY), "a leg running off the screen is labelled on it",
        string.format("%s, %s", lx, ly))
    lx, ly = label({ focusX, -VIEW_H, focusX, 2 * VIEW_H }, VIEW_W, VIEW_H)
    self:check(near(lx, focusX) and near(ly, focusY), "a leg with both ends off the screen is labelled on it",
        string.format("%s, %s", lx, ly))
    lx, ly = label({ 100, 100, 300, 200 }, VIEW_W, VIEW_H)
    self:check(near(lx, 200) and near(ly, 150), "a leg on the screen is labelled at its middle")

    Log.Info("UIRouteOverlayClipTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RouteOverlayClipTest
