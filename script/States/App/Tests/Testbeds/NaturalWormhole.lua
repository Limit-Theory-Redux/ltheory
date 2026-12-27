-- Natural wormhole testbed: starts a Galaxy game, and in open space of the home system stands a wormhole nobody made
-- (`NaturalWormholeSystem`), which leads to another system of the galaxy: its real sky shows in it. A camera of its
-- own goes through the views (`SHOTS`): a stable one from far off to right before it, with a ship beside it and before
-- a planet; an unstable one at each age, as it opens and as it closes; a few of them on the lowest Volumetric Quality.
-- A view that breaks is logged and left for the next. Ends with a failure exit code when one did.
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
local Skybox = require('Shared.Generation.Skybox')
local Game = require('States.App.LTheoryRedux')

---@class NaturalWormholeTestbed: LimitTheoryRedux
local Testbed = Subclass("NaturalWormholeTestbed", Game)

local SAVES = os.getenv('LTHEORY_WORMHOLE_SHOTS')
local METRE = 1e-4
-- Its radius: 800 m across.
local RADIUS = 400 * METRE
-- Frames the system settles before anything happens, and a view does before its picture.
local SETTLE_FRAMES, VIEW_FRAMES = 150, 45

-- Where the camera is: `away` in radii, `at` the way there from the wormhole (x, y, z), `beside` how far beside the
-- wormhole it looks (radii). The wormhole: `left` seconds an unstable one still has, `phase` and `into` it (seconds),
-- `sky` which of the other systems' skies it shows. `planet`: before a planet. `ship`: one beside it. `low`: the
-- lowest quality.
local SHOTS = {
    { name = "01-far-480km", away = 1200, at = { 0.5, 0.2, 0.85 } },
    { name = "02-far-120km", away = 300, at = { 0.5, 0.2, 0.85 } },
    { name = "03-far-24km", away = 60, at = { 0.5, 0.2, 0.85 } },
    { name = "04-nearing", away = 14, at = { 0.5, 0.2, 0.85 }, beside = 2 },
    { name = "05-near", away = 4.2, at = { 0.5, 0.2, 0.85 }, beside = 0.5 },
    { name = "06-near-other-side", away = 4.2, at = { -0.8, 0.1, -0.6 }, beside = 0.5 },
    { name = "07-with-a-ship", away = 5, at = { 0.5, 0.2, 0.85 }, beside = 0.7, ship = true },
    { name = "08-in-1", away = 2.1, at = { 0.5, 0.2, 0.85 } },
    { name = "09-in-2", away = 1.6, at = { 0.5, 0.2, 0.85 } },
    { name = "10-in-3", away = 1.25, at = { 0.5, 0.2, 0.85 } },
    { name = "11-in-4", away = 1.05, at = { 0.5, 0.2, 0.85 } },
    { name = "12-second-sky", away = 4.2, at = { 0.5, 0.2, 0.85 }, sky = 2 },
    { name = "13-third-sky", away = 4.2, at = { 0.5, 0.2, 0.85 }, sky = 3 },
    { name = "14-before-a-planet", away = 5, planet = true },
    { name = "20-opens-early", away = 6, at = { 0.5, 0.2, 0.85 }, left = 2700, phase = "opens", into = 1.5 },
    { name = "21-opens-half", away = 6, at = { 0.5, 0.2, 0.85 }, left = 2700, phase = "opens", into = 3.6 },
    { name = "22-opens-late", away = 6, at = { 0.5, 0.2, 0.85 }, left = 2700, phase = "opens", into = 5.2 },
    { name = "23-forty-five-minutes", away = 6, at = { 0.5, 0.2, 0.85 }, left = 2700 },
    { name = "24-ten-minutes", away = 6, at = { 0.5, 0.2, 0.85 }, left = 600 },
    { name = "25-three-minutes", away = 6, at = { 0.5, 0.2, 0.85 }, left = 180 },
    { name = "26-one-minute", away = 6, at = { 0.5, 0.2, 0.85 }, left = 60 },
    { name = "27-last-seconds", away = 6, at = { 0.5, 0.2, 0.85 }, left = 3 },
    { name = "28-closes", away = 6, at = { 0.5, 0.2, 0.85 }, left = 0, phase = "closes", into = 2.4 },
    { name = "29-closes-late", away = 6, at = { 0.5, 0.2, 0.85 }, left = 0, phase = "closes", into = 4.3 },
    { name = "30-what-is-left", away = 6, at = { 0.5, 0.2, 0.85 }, left = 0, phase = "trace", into = 12 },
    { name = "31-one-minute-far-24km", away = 60, at = { 0.5, 0.2, 0.85 }, left = 60 },
    { name = "40-low-near", away = 4.2, at = { 0.5, 0.2, 0.85 }, beside = 0.5, low = true },
    { name = "41-low-one-minute", away = 6, at = { 0.5, 0.2, 0.85 }, left = 60, low = true },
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
    Travel.NaturalWormholeSystem:clear()
    Log.Info("NaturalWormhole: %d views, %d failed", #SHOTS, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The skies of three other systems, in colours that differ from the home system's and from each other.
---@return EmptyComponent[]
function Testbed:otherSkies()
    local taken = { [Skybox.shapeOf(self:systemSeed()).colours] = true }
    local skies = {}
    for _, system in ipairs(self.galaxy.systems) do
        local seed = system.seed
        local shape = seed and Skybox.shapeOf(seed)
        if shape and not taken[shape.colours] and #skies < 3 then
            taken[shape.colours] = true
            skies[#skies + 1] = Skybox.CreateDistant(seed)
        end
    end
    return skies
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
    local w = self.wormhole
    if shot.left then w.left = shot.left end
    if (shot.phase or "stands") ~= w.phase then w:go(shot.phase or "stands") end
    w.at = shot.into or w.at
end

---Sets a view up.
---@param shot table
function Testbed:begin(shot)
    Travel.NaturalWormholeSystem:clear()
    self:setQuality(shot.low and "low" or "high")
    local mouth, eye = self.place, nil
    if shot.planet then
        mouth, eye = self:beforePlanet()
        assert(mouth and eye, "the home system has no planet")
    end
    self.wormhole = Travel.NaturalWormholeSystem:add({ mouth = mouth, radius = RADIUS, sky = self.skies[shot.sky or 1],
        isStable = shot.left == nil, left = shot.left, seed = 11 })
    -- In the middle of its movements, not at their start.
    self.wormhole.time = 40
    local to = mouth
    if not eye then
        local way = Vec3f(shot.at[1], shot.at[2], shot.at[3]):normalize()
        local d = shot.away * RADIUS
        eye = Position(mouth.x + way.x * d, mouth.y + way.y * d, mouth.z + way.z * d)
        local side = way:cross(Vec3f(0, 1, 0)):normalize():scale((shot.beside or 0) * RADIUS)
        to = Position(mouth.x + side.x, mouth.y + side.y, mouth.z + side.z)
        if shot.ship then
            local s = side:normalize()
            local at = Position(mouth.x + (way.x * 1.5 + s.x * 1.1) * RADIUS, mouth.y + (way.y * 1.5 - 0.25) * RADIUS,
                mouth.z + (way.z * 1.5 + s.z * 1.1) * RADIUS)
            self.ship = SpawnerSystem:spawnAgent({ kind = "Frigate", position = at, owner = PlayerManager:getPlayer(),
                economy = false })
            self.ship:get(Physics.RigidBody):getRigidBody():setRot(Quat.FromLookUp(
                Vec3f(mouth.x - at.x, mouth.y - at.y, mouth.z - at.z):normalize(), Vec3f(0, 1, 0)))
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
    self.skies = self:otherSkies()
    assert(self.skies[3], "the galaxy has too few skies")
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
