-- Natural wormhole testbed: starts a Galaxy game, and in open space of the home system stands a wormhole nobody made
-- (`OwnWormholeSystem:addNatural`). A camera of its own goes through the views (`SHOTS`): a stable one from far off to
-- right before it, from the side and behind, with a ship beside it and before a planet; an unstable one as it tears
-- open, with less and less time left, and as it falls shut; a few of them on the lowest Volumetric Quality. A view that
-- breaks is logged and left for the next. Ends with a failure exit code when one did.
--
--   LTHEORY_WORMHOLE_SHOTS   a folder: a screenshot of every view
--   LTHEORY_WORMHOLE_VIEWS   the views to go through, by name with commas between (default all)
local Scenarios = require('Config.Scenarios')
local UserSettings = require('Shared.UserSettings')
local Registry = require('Core.ECS.Registry')
local Physics = require('Modules.Physics.Components')
local Travel = require('Modules.Travel')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CameraEntity = require('Modules.Cameras.Entities').Camera
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Game = require('States.App.LTheoryRedux')

---@class NaturalWormholeTestbed: LimitTheoryRedux
local Testbed = Subclass("NaturalWormholeTestbed", Game)

local SAVES = os.getenv('LTHEORY_WORMHOLE_SHOTS')
local METRE = 1e-4
-- Its radius: 800 m across.
local RADIUS = 400 * METRE
-- Frames the system settles before anything happens, and a view does before its picture.
local SETTLE_FRAMES, VIEW_FRAMES = 150, 45
-- The way to the camera that a view without one of its own has.
local IN_FRONT = { 0.9, 0.35, 3.4 }

-- Where the camera is: `away` in radii, `at` the way there in the wormhole's frame (its right, up and forward; default
-- in front), `beside` how far beside the wormhole it looks (radii). The wormhole: `left` the seconds an unstable one
-- still has, `phase` and `into` it (seconds). `planet`: before a planet. `ship`: one beside it. `low`: the lowest
-- quality.
local SHOTS = {
    { name = "01-far-200km", away = 500 },
    { name = "02-far-24km", away = 60 },
    { name = "03-far-10km", away = 25 },
    { name = "04-near", away = 3.6 },
    { name = "05-rim", away = 1.5, at = { 0.75, 0.3, 1.15 }, beside = 0.9 },
    { name = "06-side", away = 4.2, at = { 4.2, 0.4, 0.5 } },
    { name = "07-behind", away = 3.6, at = { 1.0, 0.5, -3.4 } },
    { name = "08-with-a-ship", away = 4.2, ship = true },
    { name = "09-before-a-planet", away = 4.2, planet = true },
    { name = "10-in-1", away = 2.0, at = { 0.15, 0.1, 1 } },
    { name = "11-in-2", away = 0.8, at = { 0.1, 0.05, 1 } },
    { name = "20-gathers", away = 4.2, left = 2700, phase = "gather", into = 6 },
    { name = "21-tears", away = 4.2, left = 2700, phase = "tear", into = 1.7 },
    { name = "22-forty-five-minutes", away = 4.2, left = 2700 },
    { name = "23-ten-minutes", away = 4.2, left = 600 },
    { name = "24-three-minutes", away = 4.2, left = 180 },
    { name = "25-one-minute", away = 4.2, left = 60 },
    { name = "26-one-minute-side", away = 4.2, at = { 4.2, 0.4, 0.5 }, left = 60 },
    { name = "27-falls-shut", away = 4.2, left = 0, phase = "close", into = 2.4 },
    { name = "28-last-glow", away = 4.2, left = 0, phase = "close", into = 3.9 },
    { name = "29-what-is-left", away = 4.2, left = 0, phase = "trace", into = 25 },
    { name = "40-low-near", away = 3.6, low = true },
    { name = "41-low-one-minute", away = 4.2, left = 60, low = true },
}

local WANTED = os.getenv('LTHEORY_WORMHOLE_VIEWS')
if WANTED then
    for i = #SHOTS, 1, -1 do
        if not ("," .. WANTED .. ","):find("," .. SHOTS[i].name .. ",", 1, true) then table.remove(SHOTS, i) end
    end
end

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
Testbed.autostartScenario = scenario
Testbed.autostartSeed = 7

function Testbed:onInit()
    Game.onInit(self)
    self.captureMode = SAVES ~= nil
end

function Testbed:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("NaturalWormhole: saved %s", path)
end

function Testbed:finish()
    Travel.OwnWormholeSystem:clear()
    Log.Info("NaturalWormhole: %d views, %d failed", #SHOTS, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param quality string
function Testbed:setQuality(quality)
    for i, volume in ipairs(UserSettings.volumeQualities) do
        if volume.quality == quality then GameState.render.volumeQuality = i end
    end
end

---The place before the home system's first planet from which the wormhole stands before its day side.
---@return Position|nil mouth
---@return Position|nil eye
function Testbed:beforePlanet()
    local planet = self.planets and self.planets[1]
    if not planet then return nil end
    local body = planet:get(Physics.RigidBody):getRigidBody()
    local p, radius = body:getPos(), body:getBoundingRadius()
    local star = self.starEntity and self.starEntity:get(Physics.RigidBody):getRigidBody():getPos() or Position(0, 0, 0)
    local toStar = Vec3f(star.x - p.x, star.y - p.y, star.z - p.z):normalize()
    local side = toStar:cross(Vec3f(0, 1, 0)):normalize()
    local way = Vec3f(toStar.x + 0.8 * side.x, toStar.y + 0.25, toStar.z + 0.8 * side.z):normalize()
    local d = radius * 3.2
    local eye = Position(p.x + way.x * d, p.y + way.y * d, p.z + way.z * d)
    -- A little beside the planet's middle, so that its edge is bent too.
    local off = radius * 0.75
    local to = Vec3f(p.x + side.x * off - eye.x, p.y - eye.y, p.z + side.z * off - eye.z):normalize()
    local away = 5 * RADIUS
    return Position(eye.x + to.x * away, eye.y + to.y * away, eye.z + to.z * away), eye
end

---@param from Position
---@param to Position
function Testbed:look(from, to)
    if not self.camera then
        self.camera = CameraEntity()
        CameraManager:registerCamera("NaturalWormhole", self.camera)
    end
    local transform = self.camera:get(Physics.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), Vec3f(0, 1, 0)))
    self:holdCamera()
end

---Keeps looking through the scene's own camera: the player's own keys and ship may take it away.
function Testbed:holdCamera()
    if self.camera and CameraManager:getActiveCameraEntity() ~= self.camera then
        CameraManager:setActiveCamera("NaturalWormhole")
    end
end

---Has the wormhole at the moment a view shows.
---@param shot table
function Testbed:hold(shot)
    local w, phase = self.wormhole, shot.phase or "open"
    if shot.left then w.nature.left = math.max(shot.left, 1) end
    w.isLeft = nil
    if phase == "gather" then w.torn = 0 elseif phase == "tear" then w.gathered = 1 end
    if w.phase ~= phase then w:go(phase) end
    -- (An unstable one that is open has settled.)
    w.at = shot.into or 60
end

---Sets a view up.
---@param shot table
function Testbed:begin(shot)
    Travel.OwnWormholeSystem:clear()
    self:setQuality(shot.low and "low" or "high")
    local mouth, eye = self.place, nil
    if shot.planet then
        mouth, eye = self:beforePlanet()
        assert(mouth and eye, "the home system has no planet")
    end
    local system = Travel.OwnWormholeSystem
    local toEye = eye and Vec3f(eye.x - mouth.x, eye.y - mouth.y, eye.z - mouth.z):normalize() or Vec3f(0, 0, 1)
    self.wormhole = system:addNatural(system.frameFor(mouth, RADIUS, toEye, Vec3f(0, 1, 0)),
        { isStable = shot.left == nil, left = shot.left, seed = 11, isOpen = true })
    -- In the middle of its movements, not at their start.
    self.wormhole.time = 40
    local to = mouth
    if not eye then
        local at = shot.at or IN_FRONT
        local way = Vec3f(at[1], at[2], at[3]):normalize()
        local d = shot.away * RADIUS
        eye = Position(mouth.x + way.x * d, mouth.y + way.y * d, mouth.z + way.z * d)
        local s = way:cross(Vec3f(0, 1, 0)):normalize()
        local side = s:scale((shot.beside or 0) * RADIUS)
        to = Position(mouth.x + side.x, mouth.y + side.y, mouth.z + side.z)
        if shot.ship then
            local by = Position(mouth.x + (way.x * 1.5 + s.x * 1.1) * RADIUS, mouth.y + (way.y * 1.5 - 0.25) * RADIUS,
                mouth.z + (way.z * 1.5 + s.z * 1.1) * RADIUS)
            self.ship = SpawnerSystem:spawnAgent({ kind = "Frigate", position = by, owner = PlayerManager:getPlayer(),
                economy = false })
            self.ship:get(Physics.RigidBody):getRigidBody():setRot(Quat.FromLookUp(
                Vec3f(mouth.x - by.x, mouth.y - by.y, mouth.z - by.z):normalize(), Vec3f(0, 1, 0)))
        end
    end
    self:look(eye, to)
end

function Testbed:settle()
    if self.frames < SETTLE_FRAMES then return end
    local _, gate = next(self.gates or {})
    assert(gate, "the home system has no gate")
    self.hudHidden = true
    local mouth, radius, f, r = Travel.GateManager:frameOf(gate)
    self.place = Position(mouth.x + (f.x * 260 + r.x * 90) * radius, mouth.y + 40 * radius,
        mouth.z + (f.z * 260 + r.z * 90) * radius)
    self:placeShip(self.playerShip, Position(self.place.x + 60 * radius, self.place.y, self.place.z), Vec3f(1, 0, 0), 0)
    self.at, self.viewed = 1, 0
end

function Testbed:step()
    if not self.at then return self:settle() end
    local shot = SHOTS[self.at]
    if not shot then return self:finish() end
    if self.viewed == 0 then self:begin(shot) end
    self:hold(shot)
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return end
    if self.viewed == VIEW_FRAMES then
        if SAVES then self.shot = string.format("%s/%s.png", SAVES, shot.name) end
        return
    end
    -- (The picture is saved after the step that asked for it.)
    if self.ship then
        Registry:destroyEntity(self.ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.ship = nil
    end
    self.at, self.viewed = self.at + 1, 0
end

function Testbed:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    self:holdCamera()
    if self.shot then return end
    local ok, err = pcall(self.step, self)
    if ok then return end
    -- One view that breaks must not take the others with it.
    self.failed = (self.failed or 0) + 1
    Log.Warn("NaturalWormhole: FAILED: %s: %s", self.at and SHOTS[self.at] and SHOTS[self.at].name or "settling",
        tostring(err))
    if not self.at then return self:finish() end
    self.at, self.viewed = self.at + 1, 0
end

return Testbed
