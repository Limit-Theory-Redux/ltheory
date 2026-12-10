-- The volumetric effects' look and cost at fixed views: starts the Galaxy scenario and, in first
-- person, puts the player's ship before the nearest nebula cloud and the nearest ion storm, each
-- from outside and from inside, and away from the nebula at the backdrop (`sky`); then, from the
-- chase camera, it engages the ship's travel drive (`gas`: the drive's gas round it). Each view is measured at the fog's quality, at it with the detail
-- pass (light/fog_detail) at a quarter of the screen's resolution, and without the detail pass: it
-- logs the frame's GPU time, averaged over a second or so, for each, and with LTHEORY_VOLUME_SHOTS
-- (a folder) saves a screenshot of each but the last. For
-- comparing a change to the volumetrics before and after. The passes' own GPU times overlap on a
-- tiled GPU; the frame's do not, so the difference of the two is what the detail costs.
--
-- The variants alternate, ROUNDS times over (a laptop's GPU slows as it warms: each round
-- measures them all at about the same heat). LTHEORY_VOLUME_VIEWS (names, comma-separated) keeps
-- to those views.
--
--   LTHEORY_VOLUME_SHOTS=<dir> ./bin/ltr Tests/Rendering/VolumeProbe
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Game = require('States.App.LTheoryRedux')
local UserSettings = require('Shared.UserSettings')

---@class VolumeProbe: LimitTheoryRedux
local VolumeProbe = Subclass("VolumeProbe", Game)

local SHOTS = os.getenv('LTHEORY_VOLUME_SHOTS')
local ONLY = os.getenv('LTHEORY_VOLUME_VIEWS')
local ROUNDS = 2
local SETTLE_FRAMES = 150
-- Frames each step is held (the fog's history settles), and the last of them whose GPU times
-- are averaged.
local HOLD_FRAMES = 180
local MEASURE_FRAMES = 90
-- The variants of the measured fog quality each view is measured at: its name's suffix and what
-- it changes.
local VARIANTS = {
    { suffix = "", shot = true },
    { suffix = "@quarter", shot = true, detailScale = 4, detailSparse = false },
    { suffix = "-detail", detail = 0 },
}

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
VolumeProbe.autostartScenario = scenario
VolumeProbe.autostartSeed = 7

function VolumeProbe:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function VolumeProbe:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

---Puts the ship `away` times `radius` from `centre` along +x (and a little up), nose at the centre,
---turned `yaw` radians away from it.
function VolumeProbe:face(centre, radius, away, yaw)
    local rb = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = Position(centre.x + radius * away, centre.y + radius * away * 0.15, centre.z)
    rb:setPos(p)
    local d = Vec3f(centre.x - p.x, centre.y - p.y, centre.z - p.z):normalize()
    local c, s = math.cos(yaw or 0), math.sin(yaw or 0)
    d = Vec3f(d.x * c - d.z * s, d.y, d.x * s + d.z * c)
    rb:setRot(Quat.FromLookUp(d, Vec3f(0, 1, 0)))
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The views: the nearest nebula cloud and the nearest ion storm, each from outside and from
---inside, as { name, centre, radius, away }.
function VolumeProbe:views()
    local views = {}
    local eye = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local best, bestD
    for cloud in Registry:view(CelestialComponents.NebulaCloud) do
        local d = cloud:get(PhysicsComponents.Transform):getPos():distance(eye)
        if not bestD or d < bestD then best, bestD = cloud, d end
    end
    if best then
        local centre = best:get(PhysicsComponents.Transform):getPos()
        local radius = best:get(CelestialComponents.NebulaCloud):getBoundingRadius()
        views[#views + 1] = { name = "nebula", centre = centre, radius = radius, away = 1.6 }
        views[#views + 1] = { name = "nebula-inside", centre = centre, radius = radius, away = 0.5 }
        -- Turning (degrees a second): the detail's history reprojected
        views[#views + 1] = { name = "nebula-turning", centre = centre, radius = radius, away = 0.5, turn = 20 }
        -- Turned away from the cloud: the backdrop, and the drive's gas against it
        views[#views + 1] = { name = "sky", centre = centre, radius = radius, away = 3, yaw = math.pi }
        views[#views + 1] = { name = "sky-side", centre = centre, radius = radius, away = 3, yaw = math.pi / 2 }
        views[#views + 1] = { name = "gas", centre = centre, radius = radius, away = 3, yaw = math.pi, gas = true }
    end
    local s = (require('Modules.Weather.Systems.WeatherSystem').storms or {})[1]
    if s then
        local centre = Position(s.x, s.y, s.z)
        views[#views + 1] = { name = "storm", centre = centre, radius = s.storm.radius, away = 1.4 }
        views[#views + 1] = { name = "storm-inside", centre = centre, radius = s.storm.radius, away = 0.6 }
    end
    return views
end

---The steps: every view at each of VARIANTS (added to the fog's qualities and to the Volumetric
---Quality setting's choices), as { view, quality (the setting's index), name, shot }.
function VolumeProbe:steps()
    local fog = Config.render.spaceLight.fog
    local setting = UserSettings.volumeQualities[GameState.render.volumeQuality]
    local base = os.getenv('LTHEORY_FOG_QUALITY') or (setting and setting.quality) or fog.quality
    local names = {}
    for _, variant in ipairs(VARIANTS) do
        local name = base .. variant.suffix
        local quality = {}
        for k, v in pairs(fog.qualities[base]) do quality[k] = v end
        quality.detail = variant.detail or quality.detail
        quality.detailScale = variant.detailScale or quality.detailScale
        if variant.detailSparse ~= nil then quality.detailSparse = variant.detailSparse end
        fog.qualities[name] = quality
        UserSettings.volumeQualities[#UserSettings.volumeQualities + 1] = { name = name, quality = name }
        names[#names + 1] = { name = name, index = #UserSettings.volumeQualities }
    end
    local steps = {}
    for _, view in ipairs(self:views()) do
        if not ONLY or (',' .. ONLY .. ','):find(',' .. view.name .. ',', 1, true) then
            for round = 1, ROUNDS do
                for i, variant in ipairs(VARIANTS) do
                    steps[#steps + 1] = { view = view, quality = names[i].index, name = names[i].name,
                        shot = variant.shot and round == ROUNDS }
                end
            end
        end
    end
    return steps
end

---@param data EventData
function VolumeProbe:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    if not self.list then
        self.list, self.index, self.held = self:steps(), 1, 0
        self.player:setMode(Enums.CameraMode.FirstPerson)
        if #self.list == 0 then Log.Warn("VolumeProbe: no nebula cloud or storm") end
    end
    local step = self.list[self.index]
    if not step then
        self.done = true
        return self:quit(Core.ExitCode.Success)
    end
    local view = step.view
    local drive = self.playerShip:get(ConstructComponents.TravelDrive)
    local input = self.playerShip:get(ConstructComponents.ControlInput)
    if self.held == 0 then
        -- The drive's gas: from a drive at rest, engaged for the hold
        if drive and drive:getState() ~= "idle" then
            input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
            return
        end
        GameState.render.volumeQuality = step.quality
        self.player:setMode(view.gas and Enums.CameraMode.Chase or Enums.CameraMode.FirstPerson)
        self.sum, self.count, self.seen = 0, 0, tonumber(Renderer:statsGpuFrames())
    end
    if view.gas and input then
        input:setDriveRequest(self.held < HOLD_FRAMES and Enums.TravelDriveRequest.Engage
            or Enums.TravelDriveRequest.Disengage)
    end
    self:face(view.centre, view.radius, view.away,
        view.turn and math.rad(view.turn) * (self.held - HOLD_FRAMES) / 60 or view.yaw)
    self.held = self.held + 1
    -- Each frame's GPU time once, over the end of the hold
    local frames = tonumber(Renderer:statsGpuFrames())
    if self.held > HOLD_FRAMES - MEASURE_FRAMES and frames ~= self.seen then
        self.seen = frames
        self.sum, self.count = self.sum + tonumber(Renderer:statsGpuTotalUs()), self.count + 1
    end
    if self.held == HOLD_FRAMES then
        if self.count == 0 then
            Log.Warn("VolumeProbe: %s (%s): no GPU timings", view.name, step.name)
        else
            Log.Info("VolumeProbe: %-14s %-20s GPU %6.2f ms a frame (%d frames)", view.name, step.name,
                self.sum / self.count / 1000, self.count)
        end
        if SHOTS and step.shot then self.shot = string.format("%s/volume-%s-%s.png", SHOTS, view.name, step.name) end
    elseif self.held > HOLD_FRAMES + 2 then
        self.index, self.held = self.index + 1, 0
    end
end

return VolumeProbe
