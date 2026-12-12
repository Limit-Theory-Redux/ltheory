-- Planet gallery: every planet type (`Enums.Gen.PlanetTypes`), its body and look drawn by the shared
-- planet rules (`Config/Gen/Rulesets/Shared/PlanetBodies`) and materialized as the game does
-- (`SolarSystemVisualizer`), lit by one star from the left so its terminator shows. Views:
--   grid   every type side by side (as `Config/UI/PlanetTypes` orders them), at one seed
--   seeds  one type at six seeds (LTHEORY_PLANET_TYPE)
--   close  one type close up, its limb and terminator (LTHEORY_PLANET_TYPE)
-- LTHEORY_PLANET_TOUR=<dir> saves the grid at three seeds, then each type's seeds and close-up into
-- <dir> (grid_<seed>.png, <type>_seeds.png, <type>_close.png) and quits.
--
-- Launch: ./bin/ltr Testbeds/PlanetGallery
-- Camera: right mouse turns, the wheel zooms. Keys: numpad 6 4 next / previous type (close-up),
-- numpad 5 the grid, numpad 0 the type's seeds.
-- Environment: LTHEORY_PLANET_SEED=<n> (1), LTHEORY_PLANET_VIEW=grid|seeds|close,
-- LTHEORY_PLANET_TYPE=<type> (Rocky), LTHEORY_PLANET_TEMPERATURE=<K> the temperature its rules see,
-- LTHEORY_PLANET_YAW=<radians> the close-up's camera round the planet.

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
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local PlanetTypes             = require("Config.UI.PlanetTypes")

---@class PlanetGalleryTestbed: Application
local PlanetGalleryTestbed = Subclass("PlanetGalleryTestbed", Application)

local SKY_SEED = 20261128 -- a neutral nebula, so the starlight stays white
local CAMERA_NAME = "PlanetGalleryTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
local RADIUS = 1.0      -- every planet's radius (game units)
local SPACING = 2.7     -- between planet centres
local GRID_COLUMNS = 5
local GRID_RES, CLOSE_RES = 512, 1024 -- surface map face sizes
local TOUR_FRAMES = 20  -- frames a tour view is shown before it is saved
local TOUR_SEEDS = { 1, 2, 3 }

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 12
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

---A planet of `planetType` at `seed`: its look drawn by its type's rules (its air by its body's
---atmosphere chance), materialized at `pos`.
function PlanetGalleryTestbed:place(planetType, seed, pos, res)
    local rng = RNG.Create(seed * 7919 + #planetType)
    local body = PlanetLook.body(nil, planetType)
    local context = GenerationContext()
    context:set("planetType", planetType)
    context:set("temperature", self.temperature or (240 + 20 * (seed % 5)))
    local look = PlanetLook.draw(rng, body.look or {}, context, planetType)
    local air = body.atmosphere and RuleEvaluator.evaluate(rng, body.atmosphere, context, planetType .. ".atmosphere")
    if not air then PlanetLook.withoutAir(look) end

    local entity = CelestialEntities.Planet(seed)
    entity:add(CoreComponents.Type(planetType))
    entity:add(CelestialComponents.Gen.Planet(look))
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setScale(RADIUS)
    local saved = Config.game.planetTexRes
    Config.game.planetTexRes = res
    SolarSystemVisualizer:materializeEntity(entity, self.world)
    Config.game.planetTexRes = saved
    self.shown[#self.shown + 1] = entity
end

function PlanetGalleryTestbed:clearScene()
    for _, e in ipairs(self.shown or {}) do
        if e:isValid() then
            local rbCmp = e:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then self.world:removeRigidBody(rbCmp:getRigidBody()) end
            Registry:destroyEntity(e, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.shown = {}
end

function PlanetGalleryTestbed:showGrid(seed)
    self:clearScene()
    self.view, self.seed = "grid", seed
    local order = PlanetTypes.order
    local rows = math.ceil(#order / GRID_COLUMNS)
    for i, shown in ipairs(order) do
        local c, r = (i - 1) % GRID_COLUMNS, math.floor((i - 1) / GRID_COLUMNS)
        local pos = Position((c - (GRID_COLUMNS - 1) / 2) * SPACING, ((rows - 1) / 2 - r) * SPACING, 0)
        self:place(shown.type, seed, pos, GRID_RES)
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = SPACING * GRID_COLUMNS * 0.95, minDistance = RADIUS * 1.05, maxDistance = 200,
        zoomRatio = 0.15 })
end

function PlanetGalleryTestbed:showSeeds(planetType)
    self:clearScene()
    self.view, self.planetType = "seeds", planetType
    for i = 1, 6 do
        local c, r = (i - 1) % 3, math.floor((i - 1) / 3)
        self:place(planetType, self.firstSeed + i - 1, Position((c - 1) * SPACING, (0.5 - r) * SPACING, 0), GRID_RES)
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = SPACING * 2.9, minDistance = RADIUS * 1.05, maxDistance = 200,
        zoomRatio = 0.15 })
end

function PlanetGalleryTestbed:showClose(planetType)
    self:clearScene()
    self.view, self.planetType = "close", planetType
    self:place(planetType, self.firstSeed, Position(0, 0, 0), CLOSE_RES)
    -- From a little to the night side and above: the terminator and the limb across the frame.
    self.camera:setAngles(tonumber(os.getenv("LTHEORY_PLANET_YAW")) or 0.45, 0.2)
    self.camera:setDistances({ distance = RADIUS * 2.1, minDistance = RADIUS * 1.05, maxDistance = 200,
        zoomRatio = 0.15 })
end

function PlanetGalleryTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    GameState.gen.nebulaBrightnessScale = 1.0
    self.skybox = Skybox.Create(SKY_SEED)

    -- The star: to the left of the camera (which looks along -z), a little above and in front.
    local star = CelestialEntities.Star(SKY_SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    transform:setPos(Position(-d * 0.8, d * 0.3, d * 0.52))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self.firstSeed = tonumber(os.getenv("LTHEORY_PLANET_SEED")) or 1
    self.temperature = tonumber(os.getenv("LTHEORY_PLANET_TEMPERATURE"))

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0, initialYaw = 0, distance = 10, minDistance = 0.05, maxDistance = 200, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)

    self.tourDir = os.getenv("LTHEORY_PLANET_TOUR")
    if self.tourDir then
        Directory.Create(self.tourDir)
        self.tour = {}
        for _, seed in ipairs(TOUR_SEEDS) do self.tour[#self.tour + 1] = { view = "grid", seed = seed } end
        for _, shown in ipairs(PlanetTypes.order) do
            self.tour[#self.tour + 1] = { view = "seeds", type = shown.type }
            self.tour[#self.tour + 1] = { view = "close", type = shown.type }
        end
        self.tourStep = 0
        self:nextTourStep()
        return
    end

    local view = os.getenv("LTHEORY_PLANET_VIEW") or "grid"
    local planetType = os.getenv("LTHEORY_PLANET_TYPE") or Enums.Gen.PlanetTypes.Rocky
    if view == "seeds" then self:showSeeds(planetType)
    elseif view == "close" then self:showClose(planetType)
    else self:showGrid(self.firstSeed) end
end

function PlanetGalleryTestbed:nextTourStep()
    self.tourStep = self.tourStep + 1
    local step = self.tour[self.tourStep]
    if not step then
        Log.Info("PlanetGallery: tour saved %d views to %s", #self.tour, self.tourDir)
        self:quit()
        return
    end
    self.tourFrame = 0
    if step.view == "grid" then self:showGrid(step.seed)
    elseif step.view == "seeds" then self:showSeeds(step.type)
    else self:showClose(step.type) end
end

---The type `offset` places on from the one shown, in the gallery's order.
local function nextType(planetType, offset)
    local order = PlanetTypes.order
    for i, shown in ipairs(order) do
        if shown.type == planetType then return order[(i - 1 + offset) % #order + 1].type end
    end
    return order[1].type
end

---@param data EventData
function PlanetGalleryTestbed:onInput(data)
    self:handleAppInput()
    if self.tour then return end
    local current = self.planetType or Enums.Gen.PlanetTypes.Rocky
    if Input:isPressed(Button.KeyboardNumpad6) then
        self:showClose(nextType(current, 1))
    elseif Input:isPressed(Button.KeyboardNumpad4) then
        self:showClose(nextType(current, -1))
    elseif Input:isPressed(Button.KeyboardNumpad5) then
        self:showGrid(self.firstSeed)
    elseif Input:isPressed(Button.KeyboardNumpad0) then
        self:showSeeds(current)
    end
end

---@param data EventData
function PlanetGalleryTestbed:onRender(data)
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    local lines
    if self.view == "grid" then
        local names = {}
        for i, shown in ipairs(PlanetTypes.order) do
            local row = math.floor((i - 1) / GRID_COLUMNS) + 1
            names[row] = (names[row] and names[row] .. ", " or "") .. shown.name
        end
        lines = { string.format("Planet gallery, seed %d", self.seed) }
        for _, n in ipairs(names) do lines[#lines + 1] = n end
    else
        lines = { string.format("Planet gallery: %s, %s", PlanetTypes.of(self.planetType).name,
            self.view == "seeds" and string.format("seeds %d-%d", self.firstSeed, self.firstSeed + 5)
            or string.format("seed %d", self.firstSeed)) }
    end
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

---@param data EventData
function PlanetGalleryTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tour then return end
    self.tourFrame = self.tourFrame + 1
    if self.tourFrame == TOUR_FRAMES then
        local step = self.tour[self.tourStep]
        local name = step.view == "grid" and string.format("grid_%d", step.seed)
            or string.format("%s_%s", step.type, step.view)
        self:captureSave(string.format("%s/%s.png", self.tourDir, name))
        self:nextTourStep()
    end
end

return PlanetGalleryTestbed
