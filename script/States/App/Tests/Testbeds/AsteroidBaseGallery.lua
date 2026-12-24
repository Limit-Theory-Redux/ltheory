-- Asteroid base gallery: bases built by `AsteroidBaseGenerator` (doc/script/asteroid-bases.md), each at
-- its true size, lit like a studio (the star behind and above the camera as the key, point lights as
-- fill, rim and bounces), as the asteroid gallery is. Their moving parts (radar bars) turn; berth clamps
-- stand open. Views:
--   grid       a row per hull style, a column per base type and seed (every base on a rock of its own)
--   turntable  one base six times, turned to six sides (LTHEORY_BASE_INDEX=<row>,<col>)
--   close      one base close up, looking down into its cut at a slant (LTHEORY_BASE_VIEW=close)
--   near       its works from over the cut's edge, as a ship coming in sees them (LTHEORY_BASE_VIEW=near)
--   wide       the whole base with what it has outside its cut (LTHEORY_BASE_VIEW=wide)
--   hull       what it has outside close up, where its first hull meets the rock (LTHEORY_BASE_VIEW=hull)
-- LTHEORY_BASE_TOUR=<dir> saves turntable, close and near of every base of the grid into <dir>
-- (<row>-<col>_<style>_<type>_<seed>_<view>.png) and quits; LTHEORY_BASE_TOUR_VIEWS=<view,...> only some.
--
-- Launch: ./bin/ltr Testbeds/AsteroidBaseGallery
-- Camera: right mouse turns, the wheel zooms. Keys: numpad 6 4 next / previous base (turntable),
-- numpad 5 the grid, numpad 0 close-up / turntable.
-- Environment: LTHEORY_BASE_SEED=<n> the first seed (1), LTHEORY_BASE_SEEDS=<n> seeds per base type (2),
-- LTHEORY_BASE_TYPES=<type,...> the base types (every one), LTHEORY_BASE_STYLES=<style,...> the hull
-- styles (every one), LTHEORY_BASE_VIEW=grid|turntable|close|near|wide|hull, LTHEORY_BASE_OUTSIDE=<kind,...> what
-- the bases have outside, in turn (as each draws it).

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local Entity                  = require("Core.ECS.Entity")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local Rendering               = require("Modules.Rendering.Components")
local StationPartEntity       = require("Modules.Constructs.Entities.StationPartEntity")
local StationMotionSystem     = require("Modules.Constructs.Systems.StationMotionSystem")
local AsteroidBaseGenerator   = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local HullStyleDefs           = require("Shared.Definitions.HullStyleDefs")
local HullMaterials           = require("Shared.Helpers.HullMaterials")
local Rulesets                = require("Config.Gen.Rulesets")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")

---@class AsteroidBaseGalleryTestbed: Application
local AsteroidBaseGalleryTestbed = Subclass("AsteroidBaseGalleryTestbed", Application)

local SKY_SEED = 20261128 -- the ship gallery's sky: a neutral nebula, so the light stays white
local CAMERA_NAME = "AsteroidBaseGalleryTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
local SEEDS = tonumber(os.getenv("LTHEORY_BASE_SEEDS")) or 2
local TOUR_FRAMES = 30 -- frames a tour view is shown before it is saved (exposure settles)
-- The largest base's radius, metres: the grid's spacing follows it.
local LARGEST_M = 3200
-- The close views' camera: a little above and to the side; how far the way out of the cut turns off it (radians), how
-- far it is from the cut (in the rock's radius).
local CLOSE_YAW, CLOSE_PITCH = -0.35, 0.15
local CLOSE = { close = { slant = 0.7, distance = 1.35 }, near = { slant = 0.95, distance = 0.55 } }
-- The views of what is outside: how far the way out of it turns off the camera, and how far the camera is (of the
-- base's radius from its middle; in the rock's radius from the hull's foot).
local OUTSIDE = { wide = { slant = 1.25, distance = 2.7 }, hull = { slant = 0.75, distance = 0.95 } }

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 12
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

-- The turntable's six sides: turned about the vertical in thirds, the lower row tipped over to show
-- the top and the underside.
local TURNS = {
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.0),
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 2.094),
    Quat.FromAxisAngle(Vec3f(0, 1, 0), 4.189),
    Quat.FromAxisAngle(Vec3f(1, 0, 0), 1.571),
    Quat.FromAxisAngle(Vec3f(1, 0, 0), -1.571),
    Quat.FromAxisAngle(Vec3f(0, 0, 1), 1.571) * Quat.FromAxisAngle(Vec3f(0, 1, 0), 1.047),
}

local function listOf(name, all)
    local value = os.getenv(name)
    if not value then return all end
    local list = {}
    for item in value:gmatch("[^,]+") do list[#list + 1] = item end
    return list
end

local function envPair(name)
    local a, b = (os.getenv(name) or ""):match("(%d+)%D+(%d+)")
    return tonumber(a), tonumber(b)
end

---The rotation that turns the unit `from` {x, y, z} onto the unit `to`.
local function turnOnto(from, to)
    local ax = Vec3f(from[2] * to[3] - from[3] * to[2], from[3] * to[1] - from[1] * to[3], from[1] * to[2] - from[2] * to[1])
    local d = math.max(-1, math.min(1, from[1] * to[1] + from[2] * to[2] + from[3] * to[3]))
    local l = math.sqrt(ax.x * ax.x + ax.y * ax.y + ax.z * ax.z)
    if l > 1e-6 then return Quat.FromAxisAngle(Vec3f(ax.x / l, ax.y / l, ax.z / l), math.acos(d)) end
    if d < 0 then return Quat.FromAxisAngle(Vec3f(0, 1, 0), math.pi) end
    return Quat.Identity()
end

-- Every base of the grid (built once, up front).
function AsteroidBaseGalleryTestbed:buildBases()
    local styles = {}
    for name in pairs(HullStyleDefs.styles) do styles[#styles + 1] = name end
    table.sort(styles)
    local types = {}
    for name in pairs(Rulesets.Bases.Standard.types) do types[#types + 1] = name end
    table.sort(types)
    self.styles = listOf("LTHEORY_BASE_STYLES", styles)
    self.types = listOf("LTHEORY_BASE_TYPES", types)
    self.columns = #self.types * SEEDS
    self.bases = {}
    local outside = listOf("LTHEORY_BASE_OUTSIDE", {})
    local started = os.clock()
    for row, style in ipairs(self.styles) do
        for t, baseType in ipairs(self.types) do
            for k = 1, SEEDS do
                local col = (t - 1) * SEEDS + k
                local seed = self.seed + k * 7919 + t * 104729 + row * 15485863
                local base = AsteroidBaseGenerator:generate(seed, baseType, style, nil,
                    { outside = #outside > 0 and outside[#self.bases % #outside + 1] or nil })
                local entry = { row = row, col = col, seed = seed, style = style, type = baseType, base = base }
                if base.host then
                    entry.meshes = AsteroidBaseGenerator:meshes(base)
                    local f = base.fallbacks
                    entry.info = string.format("%s rock (%s), %.0f m; %s; %s cave, %s; %d works; %d sockets; %d berths",
                        base.host.archetype, base.host.spec.composition, base.hostRadiusM, tostring(base.outside),
                        tostring(f.cave),
                        base.look and base.look.entrance or "-", #base.modules, #base.sockets, #base.berths)
                    Log.Info("AsteroidBaseGallery: %s %s, seed %d: %s; short of %d berths in its cave and %d outside, "
                        .. "%d dropped (%s); %d sockets dropped; %s", style, baseType, seed, entry.info, f.berthsShort,
                        f.outerShort, f.berthsDropped or 0, tostring(f.glideMet), f.socketsDropped, tostring(f.error))
                else
                    Log.Warn("AsteroidBaseGallery: [%d,%d] has no rock", row, col)
                end
                self.bases[#self.bases + 1] = entry
            end
        end
    end
    Log.Info("AsteroidBaseGallery: %d bases built in %.1f s", #self.bases, os.clock() - started)
end

function AsteroidBaseGalleryTestbed:clearScene()
    for _, e in ipairs(self.shown or {}) do
        if e:isValid() then
            local rbCmp = e:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then self.world:removeRigidBody(rbCmp:getRigidBody()) end
            Registry:destroyEntity(e, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.shown = {}
end

---The scale a base is drawn at: its rock's radius in game units.
local function scaleOf(entry)
    return ScaleConfig:toGameUnits(entry.base.hostRadiusM, "starSystem")
end

---Shows a base at `pos` turned by `rot`: its rock and kit on one body, its moving parts placed on it.
function AsteroidBaseGalleryTestbed:place(entry, pos, rot)
    local meshes = entry.meshes
    if not (meshes and meshes.host) then return end
    local list = { meshes.host }
    if meshes.kit then list[2] = meshes.kit end
    local entity = Entity.CreateKind("AsteroidBaseView", PhysicsComponents.Transform(), PhysicsComponents.RigidBody(),
        Rendering.Render(list))
    local scale = scaleOf(entry)
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setRot(rot)
    t:setScale(scale)
    -- The renderer places a mesh by its rigid body: a kinematic sphere.
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(pos)
    rb:setRot(rot)
    rb:setScale(scale)
    entity:get(PhysicsComponents.RigidBody):setRigidBody(rb)
    self.world:addRigidBody(rb)
    -- Its kit as worn as its look has it.
    if meshes.wear then HullMaterials.setWear(entity, meshes.wear[1], meshes.wear[2]) end
    for i, p in ipairs(meshes.parts) do
        local info = p.part.info or {}
        local child = StationPartEntity(entity, { { mesh = p.mesh, material = p.material } }, {
            pivot = Vec3f(p.part.pivot.x, p.part.pivot.y, p.part.pivot.z),
            axis = Vec3f(p.part.axis.x, p.part.axis.y, p.part.axis.z),
            radius = p.mesh:getRadius(), gravity = info.gravity or 0.5, sign = info.sign or 1,
            -- A berth's clamp stands open; the rest start at angles of their own.
            phase = info.open or (entry.seed * 0.618034 + i * 2.399963) % (2 * math.pi), rate = info.rate,
        })
        Registry:attachEntity(entity, child)
    end
    self.shown[#self.shown + 1] = entity
end

-- A three-quarter view tipped toward the camera, the same for every base of the grid.
local GRID_TURN = Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.6) * Quat.FromAxisAngle(Vec3f(1, 0, 0), 0.35)

function AsteroidBaseGalleryTestbed:spacing()
    return ScaleConfig:toGameUnits(LARGEST_M, "starSystem") * 2.6
end

function AsteroidBaseGalleryTestbed:showGrid()
    self:clearScene()
    self.view, self.current = "grid", nil
    local spacing, rows = self:spacing(), #self.styles
    for _, entry in ipairs(self.bases) do
        self:place(entry, Position((entry.col - (self.columns + 1) / 2) * spacing, ((rows + 1) / 2 - entry.row) * spacing, 0),
            GRID_TURN)
    end
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = spacing * math.max(rows, self.columns * 0.6) * 1.1, minDistance = spacing * 0.1,
        maxDistance = 1000, zoomRatio = 0.15 })
end

function AsteroidBaseGalleryTestbed:showTurntable(index)
    self:clearScene()
    self.view, self.current = "turntable", index
    local entry = self.bases[index]
    local spacing = scaleOf(entry) * 2.6
    for i, turn in ipairs(TURNS) do
        local c, r = (i - 1) % 3, math.floor((i - 1) / 3)
        self:place(entry, Position((c - 1) * spacing, (0.5 - r) * spacing, 0), turn)
    end
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = spacing * 2.55, minDistance = spacing * 0.1, maxDistance = 1000, zoomRatio = 0.15 })
end

---Close up on the base's cut, or from over its edge (`CLOSE`): the way out of it turned off the camera, so its walls
---and what stands along them show their depth; the camera on its floor.
function AsteroidBaseGalleryTestbed:showClose(index, view)
    self:clearScene()
    self.view, self.current = view, index
    local entry, look = self.bases[index], CLOSE[view]
    local base = entry.base
    self.camera:setAngles(CLOSE_YAW, CLOSE_PITCH)
    -- The orbit camera's offset from its target, and the way the cut faces: above it by the slant.
    local pitch = CLOSE_PITCH + look.slant
    local v = { math.cos(pitch) * math.sin(CLOSE_YAW), math.sin(pitch), math.cos(pitch) * math.cos(CLOSE_YAW) }
    local front = base.front or { axis = { 0, 0, 1 }, mouth = { 0, 0, 1 } }
    local cut = base.cave and base.cave.cut
    local turn = turnOnto(front.axis, v)
    if cut then
        -- Its length lies across the view.
        local e = turn:mulV(Vec3f(cut.e1[1], cut.e1[2], cut.e1[3]))
        local rx, rz = math.cos(CLOSE_YAW), -math.sin(CLOSE_YAW)
        local round = v[1] * e.y * rz + v[2] * (e.z * rx - e.x * rz) - v[3] * e.y * rx
        local a = math.atan2(round, e.x * rx + e.z * rz)
        turn = Quat.FromAxisAngle(Vec3f(v[1], v[2], v[3]), a + 0.35) * turn
    end
    local scale = scaleOf(entry)
    self:place(entry, Position(0, 0, 0), turn)
    local at = cut and cut.floor or front.mouth
    local m = turn:mulV(Vec3f(at[1], at[2], at[3]))
    self.focus:get(PhysicsComponents.Transform):setPos(Position(m.x * scale, m.y * scale, m.z * scale))
    self.camera:setDistances({ distance = scale * look.distance, minDistance = scale * 0.1, maxDistance = 1000,
        zoomRatio = 0.15 })
end

---The whole base (`wide`), or where its first hull meets the rock (`hull`): the hull's way out up the picture, turned
---off the camera. A base with nothing outside shows its cut.
function AsteroidBaseGalleryTestbed:showOutside(index, view)
    local entry, look = self.bases[index], OUTSIDE[view]
    local first = entry.base.hulls and entry.base.hulls[1]
    if not first then return self:showClose(index, "close") end
    self:clearScene()
    self.view, self.current = view, index
    self.camera:setAngles(CLOSE_YAW, CLOSE_PITCH)
    local pitch = CLOSE_PITCH + look.slant
    local v = { math.cos(pitch) * math.sin(CLOSE_YAW), math.sin(pitch), math.cos(pitch) * math.cos(CLOSE_YAW) }
    local turn = turnOnto(first.look.out, v)
    local scale = scaleOf(entry)
    self:place(entry, Position(0, 0, 0), turn)
    local at = view == "hull" and first.look.at or { 0, 0, 0 }
    local m = turn:mulV(Vec3f(at[1], at[2], at[3]))
    self.focus:get(PhysicsComponents.Transform):setPos(Position(m.x * scale, m.y * scale, m.z * scale))
    self.camera:setDistances({ distance = scale * look.distance * (view == "wide" and entry.base.radius or 1),
        minDistance = scale * 0.1, maxDistance = 1000, zoomRatio = 0.15 })
end

function AsteroidBaseGalleryTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    GameState.gen.nebulaBrightnessScale = 2.0
    self.skybox = Skybox.Create(SKY_SEED, true) -- the star below lights the scene

    local star = CelestialEntities.Star(SKY_SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    -- The key light: behind the camera (which looks along -z), above and to the right.
    transform:setPos(Position(d * 0.45, d * 0.55, d * 0.7))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self.seed = tonumber(os.getenv("LTHEORY_BASE_SEED")) or 1
    self:buildBases()

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0, initialYaw = 0, distance = 10, minDistance = 0.01, maxDistance = 1000, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()

    -- The star lights a base as in the game; four faint lights besides (cool from low left, warm from behind, neutral
    -- from low right and from below) only keep its shadow sides from going black.
    local span = self:spacing() * math.max(self.columns, #self.styles)
    for _, light in ipairs({
        { Position(-span, -span * 0.3, span * 0.8), Color(0.55, 0.7, 1.0, 1.0), span * 3, 0.5 },
        { Position(span * 0.2, span * 0.6, -span * 1.2), Color(1.0, 0.8, 0.6, 1.0), span * 3, 0.6 },
        { Position(span, -span * 0.4, span * 0.5), Color(0.9, 0.88, 0.85, 1.0), span * 3, 0.2 },
        { Position(-span * 0.2, -span * 1.2, -span * 0.4), Color(0.9, 0.88, 0.85, 1.0), span * 3, 0.2 },
    }) do
        local entity = Registry:createEntity()
        Registry:add(entity, PhysicsComponents.Transform())
        entity:get(PhysicsComponents.Transform):setPos(light[1])
        Registry:add(entity, Rendering.PointLight(light[2], light[3], light[4]))
    end
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)

    -- The tour: a turntable and a close-up of every base, saved one after another.
    self.tourDir = os.getenv("LTHEORY_BASE_TOUR")
    if self.tourDir then
        Directory.Create(self.tourDir)
        self.tour = {}
        for i, entry in ipairs(self.bases) do
            if entry.meshes then
                for _, view in ipairs(listOf("LTHEORY_BASE_TOUR_VIEWS", { "turntable", "close", "near" })) do
                    self.tour[#self.tour + 1] = { index = i, view = view }
                end
            end
        end
        self.tourStep, self.tourFrame = 0, 0
        self:nextTourStep()
        return
    end

    local view = os.getenv("LTHEORY_BASE_VIEW") or "grid"
    local row, col = envPair("LTHEORY_BASE_INDEX")
    local index = row and col and ((row - 1) * self.columns + col) or 1
    if view == "turntable" then self:showTurntable(index)
    elseif CLOSE[view] then self:showClose(index, view)
    elseif OUTSIDE[view] then self:showOutside(index, view)
    else self:showGrid() end
end

function AsteroidBaseGalleryTestbed:nextTourStep()
    self.tourStep = self.tourStep + 1
    local step = self.tour[self.tourStep]
    if not step then
        Log.Info("AsteroidBaseGallery: tour saved %d views to %s", #self.tour, self.tourDir)
        self:quit()
        return
    end
    self.tourFrame = 0
    if CLOSE[step.view] then self:showClose(step.index, step.view)
    elseif OUTSIDE[step.view] then self:showOutside(step.index, step.view)
    else self:showTurntable(step.index) end
end

---@param data EventData
function AsteroidBaseGalleryTestbed:onInput(data)
    self:handleAppInput()
    if self.tour then return end
    local n = #self.bases
    if Input:isPressed(Button.KeyboardNumpad6) then
        self:showTurntable((self.current or 0) % n + 1)
    elseif Input:isPressed(Button.KeyboardNumpad4) then
        self:showTurntable(((self.current or 1) - 2) % n + 1)
    elseif Input:isPressed(Button.KeyboardNumpad5) then
        self:showGrid()
    elseif Input:isPressed(Button.KeyboardNumpad0) and self.current then
        if self.view == "close" then self:showTurntable(self.current) else self:showClose(self.current, "close") end
    end
end

---@param data EventData
function AsteroidBaseGalleryTestbed:onRender(data)
    -- The bases' moving parts are entities of their own, placed on their base and turned as in the game.
    StationMotionSystem:update()
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    local lines
    if self.current then
        local entry = self.bases[self.current]
        lines = { string.format("Asteroid base gallery: row %d, column %d: %s %s, seed %d", entry.row, entry.col,
            entry.style, entry.type, entry.seed) }
        if entry.info then lines[#lines + 1] = entry.info end
        if self.view == "turntable" then lines[#lines + 1] = "six sides: turned 0, 120, 240 degrees; top; underside; on its side" end
    else
        lines = { "Asteroid base gallery (rows from the top):" }
        for row, style in ipairs(self.styles) do lines[#lines + 1] = string.format("%d  %s", row, style) end
        local cols = {}
        for _, t in ipairs(self.types) do cols[#cols + 1] = string.format("%s x%d", t, SEEDS) end
        lines[#lines + 1] = "columns: " .. table.concat(cols, ", ")
    end
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

---@param data EventData
function AsteroidBaseGalleryTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tour then return end
    self.tourFrame = self.tourFrame + 1
    if self.tourFrame == TOUR_FRAMES then
        local step = self.tour[self.tourStep]
        local entry = self.bases[step.index]
        self:captureSave(string.format("%s/%d-%d_%s_%s_%d_%s.png", self.tourDir, entry.row, entry.col,
            entry.style:lower(), entry.type, entry.seed, step.view))
        self:nextTourStep()
    end
end

return AsteroidBaseGalleryTestbed
