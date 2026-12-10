-- Checks the flight's aim marker and cursor: starts the default scenario and, in the chase camera,
-- checks that the system cursor is hidden and locked (only its movement is read, on every platform),
-- that the view frames the ship a little below the screen's middle,
-- that the flight's cursor starts at the centre and steers the ship where it is put, and that the
-- marker is drawn there; in first person, that the flight's cursor steers too and stays where the
-- mouse put it (no drift back to centre), so the ship keeps turning toward it. With LTHEORY_AIM_SHOT (a folder) it saves a screenshot of each.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/AimMarkerTest
-- Design: doc/script/player.md

local Scenarios = require('Config.Scenarios')
local ConstructComponents = require('Modules.Constructs.Components')
local CursorManager = require('Input.CursorManager')
local Game = require('States.App.LTheoryRedux')

---@class AimMarkerTest: LimitTheoryRedux
local AimMarkerTest = Subclass("AimMarkerTest", Game)

local SHOTS = os.getenv('LTHEORY_AIM_SHOT')
local SETTLE_FRAMES = 90
local STEER_FRAMES = 30

AimMarkerTest.autostartScenario = Scenarios.default
AimMarkerTest.autostartSeed = 1

function AimMarkerTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function AimMarkerTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function AimMarkerTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("AimMarkerTest: FAILED: " .. what, ...)
    end
    return ok
end

function AimMarkerTest:finish()
    Log.Info("AimMarkerTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param data EventData
function AimMarkerTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local player = self.player
    local w, h = Window:width(), Window:height()
    if self.frames == SETTLE_FRAMES then
        player:setMode(Enums.CameraMode.Chase)
        self:check(not CursorManager:isVisible() and CursorManager:getGrabMode() == CursorGrabMode.Locked,
            "the chase flight hides and locks the system cursor")
        local x, y, kind = player:aimMarker()
        self:check(kind == "cursor" and math.abs(x - w / 2) < 1e-6 and math.abs(y - h / 2) < 1e-6,
            "its cursor starts at the centre (%s at %s, %s)", tostring(kind), tostring(x), tostring(y))
    elseif self.frames > SETTLE_FRAMES and self.frames < SETTLE_FRAMES + STEER_FRAMES then
        -- The cursor up and to the right, as mouse movement puts it.
        player.cursorX, player.cursorY = 0.5, -0.4
    elseif self.frames == SETTLE_FRAMES + STEER_FRAMES then
        local x, y, kind = player:aimMarker()
        self:check(kind == "cursor" and math.abs(x - w * 0.75) < 1e-6 and math.abs(y - h * 0.3) < 1e-6,
            "the marker is drawn at the cursor (%s, %s)", tostring(x), tostring(y))
        local flight = self.playerShip:get(ConstructComponents.ShipFlightControl)
        self:check(flight:getYaw() > 0 and flight:getPitch() > 0,
            "the cursor up and right turns the ship right and up (yaw %.2f, pitch %.2f)", flight:getYaw(), flight:getPitch())
        -- The chase view frames the ship below the screen's middle.
        local CameraManager = require('Modules.Cameras.Managers.CameraManager')
        local eye = CameraManager:getEye()
        local p = self.playerShip:get(require('Modules.Physics.Components').RigidBody):getRigidBody():getPos()
        local _, ndcY = CameraManager:projectDirection(Vec3f(p.x - eye.x, p.y - eye.y, p.z - eye.z), w / h)
        self:check(math.abs(ndcY + 0.2) < 0.06, "the chase view puts the ship below the middle (%.2f of half the height)", ndcY)
        if SHOTS then self.shot = SHOTS .. "/aim-chase.png" end
    elseif self.frames == SETTLE_FRAMES + STEER_FRAMES + 2 then
        player:setMode(Enums.CameraMode.FirstPerson)
    elseif self.frames == SETTLE_FRAMES + STEER_FRAMES + 3 then
        local x, y, kind = player:aimMarker()
        self:check(kind == "cursor" and math.abs(x - w / 2) < 1e-6 and math.abs(y - h / 2) < 1e-6,
            "in first person the flight's cursor starts at the centre (%s at %s, %s)", tostring(kind), tostring(x), tostring(y))
        -- Put left and up once, as one mouse movement would; nothing holds it there after.
        player.cursorX, player.cursorY = -0.3, -0.2
    elseif self.frames == SETTLE_FRAMES + 2 * STEER_FRAMES then
        local x, y, kind = player:aimMarker()
        self:check(kind == "cursor" and math.abs(x - w * 0.35) < 1e-6 and math.abs(y - h * 0.4) < 1e-6,
            "in first person the cursor stays where the mouse put it (%s at %s, %s)", tostring(kind), tostring(x), tostring(y))
        local flight = self.playerShip:get(ConstructComponents.ShipFlightControl)
        self:check(flight:getYaw() < 0 and flight:getPitch() > 0,
            "and keeps turning the ship toward it (yaw %.2f, pitch %.2f)", flight:getYaw(), flight:getPitch())
        if SHOTS then self.shot = SHOTS .. "/aim-first.png" end
    elseif self.frames == SETTLE_FRAMES + 2 * STEER_FRAMES + 5 then
        self:finish()
    end
end

return AimMarkerTest
