-- Shows the same station from the chase camera and from first person: starts the Galaxy scenario,
-- puts the player's ship facing the first station a few of its radii away, and logs, for each view,
-- the field of view and how big the station is on screen. Checks that the view is drawn with the
-- vertical angle that spans the (horizontal) setting across the screen, and that both views show
-- the station alike. With LTHEORY_VIEW_SHOTS (a folder) it saves a screenshot of each view.
--   LTHEORY_VIEW_FOV      the field of view setting (horizontal degrees) instead of the user's
--   LTHEORY_VIEW_PANINI   the wide-angle correction (Panini projection) strength, 0 to 1
local Scenarios = require('Config.Scenarios')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Game = require('States.App.LTheoryRedux')

---@class ViewSizeProbe: LimitTheoryRedux
local ViewSizeProbe = Subclass("ViewSizeProbe", Game)

local SHOTS = os.getenv('LTHEORY_VIEW_SHOTS')
local SETTLE_FRAMES = 120
local VIEW_FRAMES = 90
local DISTANCE_RADII = 6
-- How far apart the two views' sizes of the station may be, as a share (the chase camera's eye is
-- a little behind the cockpit's).
local SIZE_SHARE = 0.05

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
ViewSizeProbe.autostartScenario = scenario
ViewSizeProbe.autostartSeed = 7

function ViewSizeProbe:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    local fov, panini = tonumber(os.getenv('LTHEORY_VIEW_FOV') or ''), tonumber(os.getenv('LTHEORY_VIEW_PANINI') or '')
    if fov then GameState.render.fov = fov end
    if panini then GameState.render.panini = panini end
    require('Shared.UserSettings').applyFov()
end

function ViewSizeProbe:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

---Puts the ship `DISTANCE_RADII` station radii from the station's centre, still, nose at it.
function ViewSizeProbe:place()
    local sb = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = sb:getPos(), sb:getBoundingRadius()
    local ship = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local at = Position(p.x + r * DISTANCE_RADII, p.y, p.z)
    ship:setPos(at)
    ship:setRot(Quat.FromLookUp(Vec3f(-1, 0, 0), Vec3f(0, 1, 0)))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function ViewSizeProbe:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ViewSizeProbe: FAILED: " .. what, ...)
    end
    return ok
end

---Logs the view's field of view, the eye's distance to the station and the station's size on screen.
---@param name string
---@return number share The station's radius as a share of half the screen's height
function ViewSizeProbe:measure(name)
    local sb = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = sb:getPos(), sb:getBoundingRadius()
    local eye = CameraManager.activeCameraTransform:getPos()
    local d = eye:distance(p)
    local fov = CameraManager:getFov()
    -- The station's radius as a share of half the screen's height: its angular radius over the
    -- half field of view's tangent.
    local share = math.tan(math.asin(math.min(1, r / d))) / math.tan(math.rad(fov) * 0.5)
    local panini = CameraManager:getPanini()
    -- Through the Panini projection the middle of the view is drawn larger by its crop.
    if panini then share = share / panini.scale end
    Log.Info("ViewSizeProbe: %s: fov %.1f deg (offset %.1f), panini %s, eye %.3f station radii from its centre, " ..
        "station radius %.0f%% of half the screen height", name, fov, CameraManager:getFovOffset(),
        panini and string.format("%.2f (crop %.3f)", panini.distance, panini.scale) or "off", d / r, share * 100)
    local wanted = CameraManager:verticalFov(Config.render.camera.fov + CameraManager:getFovOffset())
    self:check(math.abs(fov - wanted) < 1e-6, "%s is drawn with the vertical angle of the %.0f deg setting (%.2f, not %.2f)",
        name, Config.render.camera.fov, wanted, fov)
    return share
end

---@param data EventData
function ViewSizeProbe:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if not self.station then
        if self.frames < SETTLE_FRAMES then return end
        local s = SpawnerSystem:getStations()[1]
        if not s then return end
        self.station, self.frames = s.entity, 0
        self.player:setMode(Enums.CameraMode.Chase)
    end
    self:place()
    if self.frames == VIEW_FRAMES then
        self.chase = self:measure("chase")
        if SHOTS then self.shot = SHOTS .. "/view-chase.png" end
    elseif self.frames == VIEW_FRAMES + 5 then
        self.player:setMode(Enums.CameraMode.FirstPerson)
    elseif self.frames == 2 * VIEW_FRAMES then
        local first = self:measure("first person")
        self:check(math.abs(first - self.chase) <= SIZE_SHARE * self.chase,
            "first person shows the station as large as the chase camera (%.3f against %.3f)", first, self.chase)
        if SHOTS then self.shot = SHOTS .. "/view-first.png" end
    elseif self.frames == 2 * VIEW_FRAMES + 10 then
        self.done = true
        Log.Info("ViewSizeProbe: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
        self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return ViewSizeProbe
