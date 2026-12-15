-- Testbed: a terrain planet seen from low over its ground, at true scale: an Earth-sized world, the
-- camera held at a set height over its surface, looking out toward the horizon with the star low ahead,
-- so the ground's relief shows in long shadows. For judging the surface from orbit down to the ground.
--
-- The camera stands over one of the icosahedron's own vertices, where the planet's mesh touches the true
-- sphere (between vertices its flat facets sag below it), so the height is the height over the mesh.
--
-- Environment:
--   LTHEORY_ALTITUDE_TYPE=<planet type> (Rocky), LTHEORY_ALTITUDE_SEED=<n> (1),
--   LTHEORY_ALTITUDE_RADII=<Earth radii> (1),
--   LTHEORY_ALTITUDE=<metres> the camera's height (1000), LTHEORY_ALTITUDE_TOUR=<dir> saves each of
--   `HEIGHTS` (alt_<metres>.png) and quits.
-- Keys: numpad 8 / 2 raise / lower the camera tenfold.
local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CoreComponents          = require("Modules.Core.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local CelestialComponents     = require("Modules.CelestialObjects.Components")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local RuleEvaluator           = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext       = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local PlanetLook              = require("Modules.CelestialObjects.PlanetLook")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
---@diagnostic disable-next-line: unused-local
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")

---@class PlanetAltitudeTestbed: Application
local PlanetAltitudeTestbed = Subclass("PlanetAltitudeTestbed", Application)

local SKY_SEED = 20261128
local CAMERA_NAME = "PlanetAltitudeTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
-- The heights a tour shows (metres over the ground).
local HEIGHTS = { 10000, 1000, 100, 10 }
local TOUR_FRAMES = 30
-- How far ahead the camera looks, in its heights: the ground from below it out toward the horizon.
local LOOK_AHEAD = 6
-- The star: low over the horizon ahead and to the right (elevation about 8 degrees), so the relief
-- casts long shadows toward the camera's left.
local STAR_DIR = Vec3f(0.55, 0.14, -0.82)
-- The vertex the camera stands over: one of the icosahedron's own (include `Primitive.IcoSphere`).
local GOLDEN = (1 + math.sqrt(5)) / 2
local SITE = Vec3f(0, GOLDEN, 1):normalize()
local HUD_FONT, HUD_FONT_SIZE, HUD_X, HUD_Y = 'Unageo-Medium', 12, 40, 40

function PlanetAltitudeTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    GameState.gen.nebulaBrightnessScale = 1.0
    self.skybox = Skybox.Create(SKY_SEED)

    self.planetType = os.getenv("LTHEORY_ALTITUDE_TYPE") or Enums.Gen.PlanetTypes.Rocky
    self.seed = tonumber(os.getenv("LTHEORY_ALTITUDE_SEED")) or 1
    self.radius = ScaleConfig:earthRadiiToGameUnits(tonumber(os.getenv("LTHEORY_ALTITUDE_RADII")) or 1)
    self.metresPerUnit = 1 / ScaleConfig:toGameUnits(1, "planet")

    -- The star, far away along STAR_DIR.
    local star = CelestialEntities.Star(SKY_SEED)
    local st = star:get(PhysicsComponents.Transform)
    st:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    st:setPos(Position(STAR_DIR.x * d, STAR_DIR.y * d, STAR_DIR.z * d))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self:placePlanet()

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0, initialYaw = 0, distance = 1, minDistance = 1e-5, maxDistance = 1e6, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.camera:setTarget(self.focus)

    self.tourDir = os.getenv("LTHEORY_ALTITUDE_TOUR")
    if self.tourDir then
        Directory.Create(self.tourDir)
        self.tourStep, self.tourFrame = 1, 0
        self:setHeight(HEIGHTS[1])
    else
        self:setHeight(tonumber(os.getenv("LTHEORY_ALTITUDE")) or 1000)
    end
end

---The planet, turned so its vertex `SITE` points up (+y) and placed so that vertex is the origin.
function PlanetAltitudeTestbed:placePlanet()
    local rng = RNG.Create(self.seed * 7919 + #self.planetType)
    local body = PlanetLook.body(nil, self.planetType)
    local context = GenerationContext()
    context:set("planetType", self.planetType)
    context:set("temperature", 260)
    context:set("planetSize", 1)
    local look = PlanetLook.draw(rng, body.look or {}, context, self.planetType)
    local air = body.atmosphere
        and RuleEvaluator.evaluate(rng, body.atmosphere, context, self.planetType .. ".atmosphere")
    if not air then PlanetLook.withoutAir(look) end
    self.look = look

    local entity = CelestialEntities.Planet(self.seed)
    entity:add(CoreComponents.Type(self.planetType))
    entity:add(CelestialComponents.Gen.Planet(look))
    local t = entity:get(PhysicsComponents.Transform)
    local centre, turn = Position(0, -self.radius, 0), Quat.FromRotateTo(SITE, Vec3f(0, 1, 0))
    t:setPos(centre)
    t:setRot(turn)
    t:setScale(self.radius)
    SolarSystemVisualizer:materializeEntity(entity, self.world)
    -- Its body too: what is drawn follows it.
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then
        rb:setPos(centre)
        rb:setRot(turn)
    end
    self.planet = entity
end

---Holds the camera `metres` over the ground, looking out `LOOK_AHEAD` heights ahead along -z.
function PlanetAltitudeTestbed:setHeight(metres)
    self.height = metres
    local h = metres / self.metresPerUnit
    local ahead = h * LOOK_AHEAD
    -- The ground ahead falls away with the planet's curve.
    local drop = self.radius - math.sqrt(math.max(self.radius * self.radius - ahead * ahead, 0))
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, -drop, -ahead))
    self.camera:setAngles(0, math.atan2(h + drop, ahead))
    self.camera:setDistances({ distance = math.sqrt(ahead * ahead + (h + drop) ^ 2), minDistance = 1e-5,
        maxDistance = 1e6, zoomRatio = 0.15 })
end

---@param data EventData
function PlanetAltitudeTestbed:onInput(data)
    self:handleAppInput()
    if self.tourDir then return end
    if Input:isPressed(Button.KeyboardNumpad8) then
        self:setHeight(self.height * 10)
    elseif Input:isPressed(Button.KeyboardNumpad2) then
        self:setHeight(math.max(self.height / 10, 1))
    end
end

---@param data EventData
function PlanetAltitudeTestbed:onRender(data)
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    local line = string.format("%s, seed %d, %.0f km radius: %s m over the ground", self.planetType, self.seed,
        self.radius * self.metresPerUnit / 1000, tostring(self.height))
    self:immediateUI(function()
        DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y, 40, 20, 0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
    end)
end

---@param data EventData
function PlanetAltitudeTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tourDir then return end
    self.tourFrame = self.tourFrame + 1
    if self.tourFrame < TOUR_FRAMES then return end
    self:captureSave(string.format("%s/alt_%d.png", self.tourDir, HEIGHTS[self.tourStep]))
    self.tourStep, self.tourFrame = self.tourStep + 1, 0
    if not HEIGHTS[self.tourStep] then
        Log.Info("PlanetAltitude: saved %d heights to %s", #HEIGHTS, self.tourDir)
        self:quit()
        return
    end
    self:setHeight(HEIGHTS[self.tourStep])
end

return PlanetAltitudeTestbed
