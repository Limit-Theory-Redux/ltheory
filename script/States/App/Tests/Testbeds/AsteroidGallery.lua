-- Asteroid gallery: the procedural asteroids (AsteroidProcMesh), lit like a studio (the star
-- behind and above the camera as the key, point lights as fill and rim), as the ship generators
-- testbed does. Views:
--   grid       a row per archetype (rubble, binary, elongated, cratered, shard, metallic), a column
--              per seed (small, small, medium, medium, large, large); every rock at the same size
--   turntable  one rock six times, turned to six sides (LTHEORY_ASTEROID_ROCK=<row>,<col>)
--   close      one rock filling the frame (LTHEORY_ASTEROID_ROCK and LTHEORY_ASTEROID_VIEW=close)
--   ores       one rock in each of the six ores
--   palette    a field profile's palette (LTHEORY_ASTEROID_PROFILE, Default when unset)
--   belt       the grid inside a small belt of that profile, drawn by the belt renderer as a
--              star system's belt is
--   surface    the ground of one rock from LTHEORY_ASTEROID_DIST metres (300) above a point of it, seen
--              at a slant
-- LTHEORY_ASTEROID_TOUR=<dir> saves a turntable and a close-up of every rock of the grid into <dir>
-- (<row>-<col>_<name>_turntable.png / _close.png) and quits.
-- LTHEORY_ASTEROID_SHOTS="<view> <row> <col> [<yaw> <pitch> [<dist>]]; ..." saves those views one after
-- another into LTHEORY_ASTEROID_SHOTDIR (shots) as <n>_<name>_<view>.png and quits: the angles in
-- radians, the distance in metres (surface).
--
-- Launch: ./bin/ltr.exe Testbeds/AsteroidGallery
--         (or: cargo run -- Testbeds/AsteroidGallery)
-- Camera: right mouse turns, the wheel zooms. Keys: numpad 6 4 next / previous rock (turntable),
-- numpad 5 the grid, numpad 0 close-up / turntable, numpad Enter the belt on / off.
-- Environment: LTHEORY_ASTEROID_SEED=<n> the first column's seed (1 by default),
-- LTHEORY_ASTEROID_COLUMNS=<n> seeds per row (6),
-- LTHEORY_ASTEROID_VIEW=grid|turntable|close|surface|ores|palette|belt,
-- LTHEORY_ASTEROID_RADIUS=<m> every rock's radius (5000): its surface's detail follows its true size,
-- LTHEORY_ASTEROID_ORE=<item> another ore on the close-up, LTHEORY_ASTEROID_CAM=<yaw,pitch> its camera angle,
-- LTHEORY_ASTEROID_SCAN=<0..1> the close-up in the scan look (RockScanLook), that far over it,
-- LTHEORY_ASTEROID_DETAIL=1..4 the Asteroid Detail setting (Off, Low, Medium, High),
-- LTHEORY_ASTEROID_CARVE=1 every rock large with a carved cave, a close-up turned to look into its mouth.

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local CelestialComponents     = require("Modules.CelestialObjects.Components")
local AsteroidBeltRenderer    = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local RenderComp              = require("Modules.Rendering.Components").Render
local Rendering               = require("Modules.Rendering.Components")
local Materials               = require("Shared.Registries.Materials")
local AsteroidProcMesh        = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local HullRays                = require("Shared.Helpers.HullRays")
local AsteroidMeshPool        = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidOre             = require("Modules.CelestialObjects.Systems.AsteroidOre")
local RockScanLook            = require("Shared.Rendering.RockScanLook")
local Items                   = require("Shared.Registries.Items")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")

---@class AsteroidGalleryTestbed: Application
local AsteroidGalleryTestbed = Subclass("AsteroidGalleryTestbed", Application)

local SKY_SEED = 20261128 -- the ship gallery's sky: a neutral nebula, so the light stays white
local CAMERA_NAME = "AsteroidGalleryTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
local COLUMNS = tonumber(os.getenv("LTHEORY_ASTEROID_COLUMNS")) or 6
local COLUMN_CLASS = { "small", "small", "medium", "medium", "large", "large" }
-- Every rock's radius (game units); the scene's other lengths and its lights follow it
local RADIUS = ScaleConfig:toGameUnits(tonumber(os.getenv("LTHEORY_ASTEROID_RADIUS")) or 5000, "starSystem")
local SPACING = 3 * RADIUS  -- between rock centres in the grid and the turntable
local FARTHEST = 200 * RADIUS -- the camera's
local TOUR_FRAMES = 30 -- frames a tour view is shown before it is saved (exposure settles)
local SCAN = tonumber(os.getenv("LTHEORY_ASTEROID_SCAN"))
local CARVE = os.getenv("LTHEORY_ASTEROID_CARVE") == "1"

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 12
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

-- The turntable's six sides: turned about the vertical in thirds, the lower row tipped over to
-- show the top and the underside
local TURNS = {
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.0),
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 2.094),
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 4.189),
    Quat.FromAxisAngle(Vec3f(1, 0, 0), 1.571),
    Quat.FromAxisAngle(Vec3f(1, 0, 0), -1.571),
    Quat.FromAxisAngle(Vec3f(0, 0, 1), 1.571) * Quat.FromAxisAngle(Vec3f(0, 1, 0), 1.047),
}

local function envPair(name)
    local a, b = (os.getenv(name) or ""):match("(%d+)%D+(%d+)")
    return tonumber(a), tonumber(b)
end

-- Every rock of the grid, by row and column (each generated when it is first shown)
function AsteroidGalleryTestbed:listRocks()
    self.rows = {}
    for _, a in ipairs(AsteroidProcMesh.ARCHETYPES) do self.rows[#self.rows + 1] = a end
    self.rocks = {}
    for r, kind in ipairs(self.rows) do
        for col = 1, COLUMNS do
            -- (r + 1: the seeds the rocks had under the legacy row the grid once had on top)
            local seed = self.seed + col * 7919 + (r + 1) * 104729
            self.rocks[#self.rocks + 1] = { row = r, col = col, seed = seed, kind = kind, name = kind }
        end
    end
end

-- A rock's mesh, its material and its name, made once
function AsteroidGalleryTestbed:buildRock(rock)
    if rock.built then return end
    rock.built = true
    local kind, seed = rock.kind, rock.seed
    local sizeClass = CARVE and "large" or COLUMN_CLASS[(rock.col - 1) % #COLUMN_CLASS + 1]
    local spec = AsteroidProcMesh.roll(seed, { archetype = kind, sizeClass = sizeClass, carve = CARVE })
    local ok, lodMesh, stats = pcall(AsteroidProcMesh.generate, spec)
    if not ok then
        -- Left empty in the grid
        Log.Warn("AsteroidGallery: [%d,%d] generation failed (%s)", rock.row, rock.col, tostring(lodMesh))
        rock.name = kind .. " (failed)"
        return
    end
    rock.lodMesh, rock.spec, rock.cave = lodMesh, spec, stats.cave
    -- Its ore, by its composition, in its veins
    local ore, richness = AsteroidOre.forComposition(seed, spec.composition)
    local veins = AsteroidOre.veinsFor(spec, stats.xform)
    rock.material = function(oreOverride)
        local m = Materials.AsteroidProc:instance()
        AsteroidProcMesh.writeSurface(m:params(), spec)
        AsteroidOre.writeMaterial(m, oreOverride or ore, richness, veins)
        m:commit()
        if SCAN and veins then RockScanLook.write(m, veins.spots) end
        return m
    end
    rock.name = string.format("%s %s-type %s", kind, spec.composition, spec.sizeClass)
    rock.info = string.format("%s; %s, richness %.2f, %d vein roots", AsteroidProcMesh.describe(spec),
        Items:getDefinition(ore).name, richness, veins and #veins.spots or 0)
    Log.Info("AsteroidGallery: [%d,%d] %s made in %.0f ms, %d vertices", rock.row, rock.col, rock.name, stats.ms,
        stats.verts)
end

-- The camera `distance` from what it looks at, and how near the wheel takes it
function AsteroidGalleryTestbed:standOff(distance, nearest)
    self.camera:setDistances({ distance = distance, minDistance = nearest, maxDistance = FARTHEST, zoomRatio = 0.15 })
end

function AsteroidGalleryTestbed:clearScene()
    for _, e in ipairs(self.shown or {}) do
        if e:isValid() then
            local rbCmp = e:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then self.world:removeRigidBody(rbCmp:getRigidBody()) end
            Registry:destroyEntity(e, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.shown = {}
    if self.focus then self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0)) end
end

function AsteroidGalleryTestbed:place(rock, pos, rot, ore)
    if rock.kind then self:buildRock(rock) end
    if not rock.lodMesh then return end
    local entity = CelestialEntities.Asteroid(rock.seed)
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setRot(rot)
    t:setScale(RADIUS)
    entity:remove(RenderComp)
    entity:add(RenderComp({ { mesh = rock.lodMesh:get(0), material = rock.material(ore) } }))
    -- The renderer places a mesh by its rigid body: a kinematic sphere
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(pos)
    rb:setRot(rot)
    rb:setScale(RADIUS)
    entity:add(PhysicsComponents.RigidBody()):setRigidBody(rb)
    self.world:addRigidBody(rb)
    self.shown[#self.shown + 1] = entity
end

-- A three-quarter view tipped toward the camera, the same for every rock of the grid
local GRID_TURN = Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.6) * Quat.FromAxisAngle(Vec3f(1, 0, 0), 0.35)

function AsteroidGalleryTestbed:showGrid()
    self:clearScene()
    self.view, self.current = "grid", nil
    local nRows = #self.rows
    for _, rock in ipairs(self.rocks) do
        self:place(rock, Position((rock.col - (COLUMNS + 1) / 2) * SPACING, ((nRows + 1) / 2 - rock.row) * SPACING, 0), GRID_TURN)
    end
    self.camera:setAngles(0, 0)
    self:standOff(SPACING * nRows * 1.05, RADIUS)
end

function AsteroidGalleryTestbed:showTurntable(index)
    self:clearScene()
    self.view, self.current = "turntable", index
    local rock = self.rocks[index]
    for i, turn in ipairs(TURNS) do
        local c, r = (i - 1) % 3, math.floor((i - 1) / 3)
        self:place(rock, Position((c - 1) * SPACING, (0.5 - r) * SPACING, 0), turn)
    end
    self.camera:setAngles(0, 0)
    self:standOff(SPACING * 2.55, RADIUS)
end

-- Every ore on one rock: the six ores (Config.gen.asteroids.ore.looks), 3 x 2, the same side up
local ORE_NAMES = { "SilicateOre", "IronOre", "CopperOre", "AluminumOre", "BerylliumOre", "ThoriumOre" }

function AsteroidGalleryTestbed:showOres(index)
    self:clearScene()
    self.view, self.current = "ores", index
    local rock = self.rocks[index]
    for i, name in ipairs(ORE_NAMES) do
        local c, r = (i - 1) % 3, math.floor((i - 1) / 3)
        self:place(rock, Position((c - 1) * SPACING, (0.5 - r) * SPACING, 0), GRID_TURN, Items.RawMaterials[name].id)
    end
    self.camera:setAngles(0, 0)
    self:standOff(SPACING * 2.55, RADIUS)
end

-- A field profile's palette (LTHEORY_ASTEROID_PROFILE, Default when unset): every
-- variant a belt of that profile draws, each with an ore by its composition
function AsteroidGalleryTestbed:showPalette()
    self:clearScene()
    self.view, self.current = "palette", nil
    local name = os.getenv("LTHEORY_ASTEROID_PROFILE") or "Default"
    local set = AsteroidMeshPool:beltSet(name, self.seed)
    self.paletteName = name
    local n = #set.variants
    local cols = math.ceil(math.sqrt(n * 1.6))
    local rows = math.ceil(n / cols)
    for i, v in ipairs(set.variants) do
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        local ore, richness = AsteroidOre.forComposition(self.seed + i, v.spec.composition)
        local rock = { seed = self.seed + i, lodMesh = v.lodMesh,
            material = function() return set:material(v, ore, richness) end }
        self:place(rock, Position((c - (cols - 1) / 2) * SPACING, ((rows - 1) / 2 - r) * SPACING, 0), GRID_TURN)
    end
    self.camera:setAngles(0, 0)
    self:standOff(SPACING * math.max(rows, cols * 0.6) * 1.15, RADIUS)
end

-- A belt through the grid's plane, round its middle, in the field profile LTHEORY_ASTEROID_PROFILE
-- names: the profile's palette drawn by the belt renderer, as a star system's belt is
local BELT_RADIUS, BELT_WIDTH = 120 * RADIUS, 28 * RADIUS

function AsteroidGalleryTestbed:showBelt(on)
    if self.belt then
        if self.belt:isValid() then Registry:destroyEntity(self.belt) end
        self.belt = nil
    end
    if not on then return end
    local profile = AsteroidMeshPool.profile(os.getenv("LTHEORY_ASTEROID_PROFILE"))
    local set = AsteroidMeshPool:beltSet(profile, self.seed)
    local asteroids = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = BELT_RADIUS, width = BELT_WIDTH, count = 6000, inclination = 0,
        seed = self.seed, minScale = 0.06 * RADIUS, maxScale = 2.4 * RADIUS, sizePower = profile.sizes.power,
    })
    -- The grid itself kept clear: rocks near it moved above or below it
    local clear = SPACING * math.max(COLUMNS, #self.rows)
    for _, a in ipairs(asteroids) do
        local dx, dz = a.px - BELT_RADIUS, a.pz
        if dx * dx + dz * dz < (clear * 0.7) ^ 2 and math.abs(a.py) < clear then
            a.py = a.py + (a.py >= 0 and 1 or -1) * clear
        end
    end
    AsteroidOre.assignBelt(asteroids, nil, self.seed, profile.ore)
    local belt = CelestialEntities.AsteroidBelt(self.seed + 99)
    -- Its ring passes through the grid's centre, running toward and away from the camera
    belt:get(PhysicsComponents.Transform):setPos(Position(-BELT_RADIUS, 0, 0))
    belt:add(CelestialComponents.AsteroidBeltData(asteroids, BELT_RADIUS, BELT_WIDTH, set))
    local render = belt:get(RenderComp)
    if not render then render = belt:add(RenderComp()) end
    render:setRenderFn(AsteroidBeltRenderer.createRenderFn(asteroids, set))
    render:setVisible(true)
    self.belt = belt
end

function AsteroidGalleryTestbed:showClose(index, yaw, pitch)
    self:clearScene()
    self.view, self.current = "close", index
    -- LTHEORY_ASTEROID_ORE=<item, e.g. IronOre> shows that ore instead of the rock's own
    local oreName = os.getenv("LTHEORY_ASTEROID_ORE")
    local ore = oreName and Items.RawMaterials[oreName] and Items.RawMaterials[oreName].id
    -- A little above and to the side: the key light grazes the near face
    -- (LTHEORY_ASTEROID_CAM=<yaw,pitch> another angle, radians)
    yaw, pitch = self:cameraAngles(yaw, pitch)
    self.camera:setAngles(yaw, pitch)
    local rock = self.rocks[index]
    self:buildRock(rock)
    local turn = GRID_TURN
    if rock.cave and rock.cave.mode ~= "none" then
        -- A carved rock turned so its mouth faces the camera (the orbit camera's offset from its target)
        local a = rock.cave.axis
        local v = { math.cos(pitch) * math.sin(yaw), math.sin(pitch), math.cos(pitch) * math.cos(yaw) }
        local ax = Vec3f(a[2] * v[3] - a[3] * v[2], a[3] * v[1] - a[1] * v[3], a[1] * v[2] - a[2] * v[1])
        local dot = math.max(-1, math.min(1, a[1] * v[1] + a[2] * v[2] + a[3] * v[3]))
        local len = math.sqrt(ax.x * ax.x + ax.y * ax.y + ax.z * ax.z)
        if len > 1e-6 then
            turn = Quat.FromAxisAngle(Vec3f(ax.x / len, ax.y / len, ax.z / len), math.acos(dot))
        elseif dot < 0 then
            turn = Quat.FromAxisAngle(Vec3f(0, 1, 0), math.pi)
        else
            turn = Quat.Identity()
        end
    end
    self:place(rock, Position(0, 0, 0), turn, ore)
    if SCAN then RockScanLook.show(self.shown[1], SCAN) end
    self:standOff(RADIUS * 2.4, RADIUS * 1.05)
end

-- The angles given, else the environment's, else a little above and to the side
function AsteroidGalleryTestbed:cameraAngles(yaw, pitch)
    local y, p = (os.getenv("LTHEORY_ASTEROID_CAM") or ""):match("([-%d%.]+)[^-%d%.]+([-%d%.]+)")
    return yaw or tonumber(y) or -0.35, pitch or tonumber(p) or 0.15
end

-- The ground from `distM` metres off: the camera looks at the point of the rock that lies `SLANT` round
-- it from the camera's side, so the ground runs away under it
local SLANT = 0.6

function AsteroidGalleryTestbed:showSurface(index, yaw, pitch, distM)
    self:clearScene()
    self.view, self.current = "surface", index
    yaw, pitch = self:cameraAngles(yaw, pitch)
    distM = distM or tonumber(os.getenv("LTHEORY_ASTEROID_DIST")) or 300
    local rock = self.rocks[index]
    self:buildRock(rock)
    self:place(rock, Position(0, 0, 0), GRID_TURN)
    if not rock.lodMesh then return end
    local p = pitch + SLANT
    local out = Vec3f(math.cos(p) * math.sin(yaw), math.sin(p), math.cos(p) * math.cos(yaw))
    local from = GRID_TURN:inverse():mulV(out)
    local mesh = AsteroidMeshPool.meshAt(rock.lodMesh, 1)
    local t = HullRays.of(mesh):castLocalRay(Vec3f(from.x * 2, from.y * 2, from.z * 2),
        Vec3f(-from.x * 2, -from.y * 2, -from.z * 2), 1)
    local r = RADIUS * 2 * (1 - math.max(t, 0))
    self.focus:get(PhysicsComponents.Transform):setPos(Position(out.x * r, out.y * r, out.z * r))
    self.camera:setAngles(yaw, pitch)
    local d = ScaleConfig:toGameUnits(distM, "starSystem")
    self:standOff(d, d * 0.05)
end

function AsteroidGalleryTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    -- A faint nebula behind the rocks: their silhouettes read against it, and it
    -- barely tints the studio light
    GameState.gen.nebulaBrightnessScale = tonumber(os.getenv("LTHEORY_ASTEROID_SKY")) or 2.0
    self.skybox = Skybox.Create(SKY_SEED, true) -- the star below lights the scene

    local star = CelestialEntities.Star(SKY_SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    -- The key light: behind the camera (which looks along -z), above and to the right
    -- (LTHEORY_ASTEROID_KEY=<x,y,z> another direction)
    local key = { 0.45, 0.55, 0.7 }
    local k = os.getenv("LTHEORY_ASTEROID_KEY")
    if k then
        local i = 0
        for n in k:gmatch("[-%d%.]+") do i = i + 1; key[i] = tonumber(n) end
    end
    transform:setPos(Position(d * key[1], d * key[2], d * key[3]))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self.seed = tonumber(os.getenv("LTHEORY_ASTEROID_SEED")) or 1
    GameState.render.asteroidDetail = tonumber(os.getenv("LTHEORY_ASTEROID_DETAIL")) or GameState.render.asteroidDetail
    self:listRocks()

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0, initialYaw = 0, distance = 20 * RADIUS, minDistance = 0.1 * RADIUS, maxDistance = FARTHEST,
        zoomRatio = 0.15, mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()

    -- Fill (cool, low left) and rim (warm, behind) lights, so the shadow sides show their shape,
    -- and two soft neutral bounces (low right, and from below) at a third of the fill, so no
    -- face turned from all of them goes black. All well under the star's light, as they would burn out
    -- dusty rock where they add to it (LTHEORY_ASTEROID_FILL=<fill,rim> their intensities, the bounces
    -- following the fill; 0 turns them off)
    local span = SPACING * math.max(COLUMNS, #self.rows)
    local fill, rim = 0.6, 0.7
    local f = os.getenv("LTHEORY_ASTEROID_FILL")
    if f then fill, rim = f:match("([%d%.]+)%D+([%d%.]+)"); fill, rim = tonumber(fill), tonumber(rim) end
    for _, light in ipairs({
        { Position(-span, -span * 0.3, span * 0.8), Color(0.55, 0.7, 1.0, 1.0), span * 3, fill },
        { Position(span * 0.2, span * 0.6, -span * 1.2), Color(1.0, 0.8, 0.6, 1.0), span * 3, rim },
        { Position(span, -span * 0.4, span * 0.5), Color(0.9, 0.88, 0.85, 1.0), span * 3, fill / 3 },
        { Position(-span * 0.2, -span * 1.2, -span * 0.4), Color(0.9, 0.88, 0.85, 1.0), span * 3, fill / 3 },
    }) do
        local entity = Registry:createEntity()
        Registry:add(entity, PhysicsComponents.Transform())
        entity:get(PhysicsComponents.Transform):setPos(light[1])
        -- A point light falls off with distance: as strong in a scene of any size
        Registry:add(entity, Rendering.PointLight(light[2], light[3], light[4] * 2 * RADIUS))
    end
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)

    -- The tour: a turntable and a close-up of every rock, saved one after another
    self.tourDir = os.getenv("LTHEORY_ASTEROID_TOUR")
    if self.tourDir then
        Directory.Create(self.tourDir)
        self.tour = {}
        for i = 1, #self.rocks do
            self.tour[#self.tour + 1] = { index = i, view = "turntable" }
            self.tour[#self.tour + 1] = { index = i, view = "close" }
        end
        self.tourStep, self.tourFrame = 0, 0
        self:nextTourStep()
        return
    end

    local shots = os.getenv("LTHEORY_ASTEROID_SHOTS")
    if shots then
        self.tourDir = os.getenv("LTHEORY_ASTEROID_SHOTDIR") or "shots"
        Directory.Create(self.tourDir)
        self.tour = {}
        for shot in shots:gmatch("[^;]+") do
            local v, r, c, rest = shot:match("(%a+)%s*(%d*)%s*(%d*)(.*)")
            local n = {}
            for x in (rest or ""):gmatch("[-%d%.]+") do n[#n + 1] = tonumber(x) end
            if v then
                self.tour[#self.tour + 1] = { view = v, index = ((tonumber(r) or 1) - 1) * COLUMNS + (tonumber(c) or 1),
                    yaw = n[1], pitch = n[2], dist = n[3], numbered = true }
            end
        end
        self.tourStep, self.tourFrame = 0, 0
        self:nextTourStep()
        return
    end

    local view = os.getenv("LTHEORY_ASTEROID_VIEW") or "grid"
    local row, col = envPair("LTHEORY_ASTEROID_ROCK")
    local index = row and col and ((row - 1) * COLUMNS + col) or 1
    self:show({ view = view, index = index })
end

---Shows one view: { view, index, yaw, pitch, dist }.
function AsteroidGalleryTestbed:show(shot)
    local view = shot.view
    if view == "turntable" then self:showTurntable(shot.index)
    elseif view == "ores" then self:showOres(shot.index)
    elseif view == "palette" then self:showPalette()
    elseif view == "close" then self:showClose(shot.index, shot.yaw, shot.pitch)
    elseif view == "surface" then self:showSurface(shot.index, shot.yaw, shot.pitch, shot.dist)
    else
        self:showGrid()
        self:showBelt(view == "belt")
    end
end

function AsteroidGalleryTestbed:nextTourStep()
    self.tourStep = self.tourStep + 1
    local step = self.tour[self.tourStep]
    if not step then
        Log.Info("AsteroidGallery: tour saved %d views to %s", #self.tour, self.tourDir)
        self:quit()
        return
    end
    self.tourFrame = 0
    self:show(step)
end

---@param data EventData
function AsteroidGalleryTestbed:onInput(data)
    self:handleAppInput()
    if self.tour then return end
    local n = #self.rocks
    if Input:isPressed(Button.KeyboardNumpad6) then
        self:showTurntable((self.current or 0) % n + 1)
    elseif Input:isPressed(Button.KeyboardNumpad4) then
        self:showTurntable(((self.current or 1) - 2) % n + 1)
    elseif Input:isPressed(Button.KeyboardNumpad5) then
        self:showGrid()
    elseif Input:isPressed(Button.KeyboardNumpadEnter) then
        self:showBelt(not self.belt)
    elseif Input:isPressed(Button.KeyboardNumpad0) and self.current then
        if self.view == "close" then self:showTurntable(self.current) else self:showClose(self.current) end
    end
end

---@param data EventData
function AsteroidGalleryTestbed:onRender(data)
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    local lines
    if self.view == "palette" then
        lines = { string.format("Field profile %s: its palette (small rocks first, then medium, large), each with an ore", self.paletteName) }
    elseif self.current then
        local rock = self.rocks[self.current]
        lines = { string.format("Asteroid gallery: row %d, column %d, seed %d", rock.row, rock.col, rock.seed), rock.name }
        if rock.info then lines[#lines + 1] = rock.info end
        if self.view == "turntable" then lines[#lines + 1] = "six sides: turned 0, 120, 240 degrees; top; underside; on its side" end
        if self.view == "ores" then lines[#lines + 1] = "ores: silicate, iron, copper (top); aluminium, beryllium, thorium (bottom)" end
    else
        lines = { "Asteroid gallery (rows from the top):" }
        for row, kind in ipairs(self.rows) do lines[#lines + 1] = string.format("%d  %s", row, kind) end
        lines[#lines + 1] = "columns: small, small, medium, medium, large, large"
    end
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

---@param data EventData
function AsteroidGalleryTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tour then return end
    self.tourFrame = self.tourFrame + 1
    if self.tourFrame == TOUR_FRAMES then
        local step = self.tour[self.tourStep]
        local rock = self.rocks[step.index]
        local name = rock.name:gsub("[^%w]+", "-"):lower()
        local at = step.numbered and string.format("%02d", self.tourStep) or string.format("%d-%d", rock.row, rock.col)
        self:captureSave(string.format("%s/%s_%s_%s.png", self.tourDir, at, name, step.view))
        self:nextTourStep()
    end
end

return AsteroidGalleryTestbed
