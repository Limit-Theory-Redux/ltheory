-- Wormhole lane testbed: the lane scene (`Modules/Travel/Managers/LaneScene`) as a jump has it, without a
-- game: a styled fighter under its travel drive flying at the wormhole's throat, seen from behind and
-- above, through the scene renderer with the lane's lights and effects and the crossing's overlay over
-- it. A made-up crossing runs its course in `LTHEORY_WORMHOLE_SECONDS`, then the plunge, then it starts
-- again. For working on the lane's look without crossing a real galaxy.
--
--   LTHEORY_WORMHOLE_SECONDS  how long the crossing takes (default 12)
--   LTHEORY_WORMHOLE_SHOTS    a folder: screenshots at LTHEORY_WORMHOLE_AT (seconds into the crossing,
--                             comma-separated; default 1,5,10 and the plunge), then it quits
--   LTHEORY_WORMHOLE_YAW      the camera's yaw round the ship (radians; default 0: straight behind)
--   LTHEORY_WORMHOLE_PITCH    its pitch (default 0.3)
local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local SaveGame = require('Core.Save.SaveGame')
local PhysicsComponents = require('Modules.Physics.Components')
local Constructs = require('Modules.Constructs.Components')
local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
local ConstructManager = require('Modules.Constructs.Managers.ConstructManager')
local CameraEntity = require('Modules.Cameras.Entities').Camera
local CameraDataComponent = require('Modules.Cameras.Components.CameraDataComponent')
local OrbitCameraController = require('Modules.Cameras.Managers.CameraControllers.OrbitCameraController')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Skybox = require('Shared.Generation.Skybox')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local JumpTransit = require('UI.HmGui.Pages.JumpTransit')
local LaneScene = require('Modules.Travel.Managers.LaneScene')

-- The systems that draw the ship's travel.
require('Modules.Constructs.Systems.TravelSheathSystem')
require('Modules.Constructs.Systems.JumpEffectSystem')
require('Modules.Constructs.Systems.EngineExhaustSystem')
require('Shared.Definitions.MaterialDefs')

---@class WormholeLaneTestbed: Application
local WormholeLane = Subclass("WormholeLaneTestbed", Application)

local SECONDS = tonumber(os.getenv('LTHEORY_WORMHOLE_SECONDS')) or 12
local SHOTS = os.getenv('LTHEORY_WORMHOLE_SHOTS')
local YAW = tonumber(os.getenv('LTHEORY_WORMHOLE_YAW')) or 0
local PITCH = tonumber(os.getenv('LTHEORY_WORMHOLE_PITCH')) or 0.3
local SEED = 3

local function shotTimes()
    local times = {}
    for v in (os.getenv('LTHEORY_WORMHOLE_AT') or "1,5,10"):gmatch("[^,]+") do times[#times + 1] = tonumber(v) end
    -- The approach's middle, and the plunge's.
    times[#times + 1] = SECONDS + LaneScene.APPROACH_SECONDS * 0.6
    times[#times + 1] = SECONDS + LaneScene.APPROACH_SECONDS + JumpTransit.EXIT_SECONDS * 0.5
    return times
end

function WormholeLane:onInit()
    if SHOTS then
        self.captureMode = true
        self.shots, self.shotIndex = shotTimes(), 1
    end
    self.world = Physics.Create()
    self.world:setLengthUnit(Config.game.physics.lengthUnit)
    -- The materials' environment, as the game keeps the old system's sky for it; not drawn in the lane.
    self.skybox = Skybox.Create(SEED, true)
    self.constructs = ConstructManager(Registry, self.world)
    local generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter")
    local scale = Config.game.shipHulls.scale[Enums.ShipHulls.Solo]
    local handle = self.constructs:createShip({
        seed = SEED, shipType = Enums.ShipType.Fighter,
        config = { generation = generation, position = Position(0, 0, 0), scale = scale, isKinematic = true,
            hull = Enums.ShipHulls.Solo, flightProfile = Enums.FlightProfile.Solo },
    })
    self.ship = handle.root
    self.playerShip = self.ship
    self.ship:add(Constructs.TravelDrive())
    local radius = handle.rigidBody:getBoundingRadius()

    local camera = CameraEntity()
    CameraManager:registerCamera("WormholeLane", camera)
    self.camera = OrbitCameraController(camera, { distance = radius * 4.5, minDistance = radius, maxDistance = radius * 40,
        initialPitch = PITCH, initialYaw = YAW + math.pi })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera("WormholeLane")
    self.camera:enable()
    self.camera:setTarget(self.ship)
    require('Modules.Rendering.Systems.SpeedFeelSystem'):enable(self)
    self:begin()
end

---A crossing for the overlay's map (`JumpTransit`'s route): a link of a galaxy made once from the
---standard ruleset, its first system with a link to the system that link leads to.
---@return table|nil
function WormholeLane:route()
    if self.routeMade then return self.routeMade end
    local Rulesets = require('Config.Gen.Rulesets')
    local graph = require('Shared.Galaxy.GalaxyGenerator').generate(Rulesets.Galaxies.StandardGalaxy, SEED)
    for id, sys in ipairs(graph.systems) do
        if #sys.links > 0 then
            self.routeMade = JumpTransit.describe(graph, sys.links[1], id).route
            break
        end
    end
    return self.routeMade
end

---Starts a made-up crossing.
function WormholeLane:begin()
    if self.lane then self.lane:finish() end
    self.job = {
        kind = "jump", name = "Soupisond", fraction = 0, label = "Charting the system", skyFrom = SEED, skyTo = SEED + 17,
        star = { 1.0, 0.86, 0.7, 2.2 },
        describe = {
            name = "Soupisond",
            line = "Sausoux Cluster   ·   held by Briast Directorate",
            facts = { "Contested by Ceicom Union", "3.0 light years from Pisish", "3 links onward", "Moderate danger" },
            card = {
                { label = "HELD BY", value = "Briast Directorate" },
                { label = "POPULATION", value = "2.4 million  ·  6 stations" },
                { label = "SECURITY", value = "Moderate" },
                { label = "RESOURCES", value = "Metals  ·  Ices" },
                { label = "STAR", charted = true },
            },
            route = self:route(),
        },
    }
    SaveGame.loading = self.job
    JumpTransit:onPageOpen()
    local keep = { [self.ship.id] = true }
    local children = self.ship:get(require('Modules.Core.Components').Children)
    if children then for child in children:iterChildren() do keep[child.id] = true end end
    self.lane = LaneScene()
    self.lane:begin(self.ship, self.job, keep)
    self.lane:depart()
    self.start = Engine:getTime()
end

function WormholeLane:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("WormholeLane: saved %s", path)
end

function WormholeLane:onInput(data)
    self:handleAppInput()
    local t = Engine:getTime() - self.start
    local job = self.job
    -- The made-up build takes `SECONDS`; the lane cruises meanwhile, then approaches and plunges.
    if t < SECONDS then
        job.fraction = t / SECONDS
        job.label = format("Charting the system   %d / 43", math.floor(job.fraction * 43))
    elseif not self.lane.approachAt then
        job.fraction, job.label = 1, "Entering " .. job.name
        job.charted = { star = "G-type", planets = 6, belts = 2 }
        self.lane:startApproach()
    elseif self.lane:approached() and not job.exitAt then
        job.exitAt = Engine:getTime()
    elseif job.exitAt and Engine:getTime() - job.exitAt > JumpTransit.EXIT_SECONDS + 1 then
        if self.shots then return self:quit(Core.ExitCode.Success) end
        self:begin()
    end
    if self.shots and self.shots[self.shotIndex] and t >= self.shots[self.shotIndex] then
        self.shot = format("%s/lane-%d.png", SHOTS, self.shotIndex)
        self.shotIndex = self.shotIndex + 1
    end
end

function WormholeLane:onRender(data)
    local now = Engine:getTime()
    local dt = self.lastRender and math.min(now - self.lastRender, 0.1) or 0
    self.lastRender = now
    local job = self.job
    local leave = job.exitAt and math.min(1, (now - job.exitAt) / JumpTransit.EXIT_SECONDS) or 0
    self.lane:update(dt, math.min(1, (now - self.start) / 1.2), leave)
    RenderCoreSystem:render(data)
    self:immediateUI(function()
        JumpTransit.drawOverlay(self.resX, self.resY)
    end)
end

return WormholeLane
