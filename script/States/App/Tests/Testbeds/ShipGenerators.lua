-- Ship generators testbed: every hull generator (`HullGenerators`), the legacy ones included, side by
-- side to compare: a row per generator, five designs in each (other seeds). The camera orbits the gallery;
-- the corner text names the rows from the top.
--
-- Launch: ./bin/ltr.exe Testbeds/ShipGenerators
--         (or: cargo run -- Testbeds/ShipGenerators)
-- Camera: right mouse turns, the wheel zooms. LTHEORY_GALLERY_ZOOM, _PITCH and _YAW set where it starts;
-- LTHEORY_GALLERY_TURN turns the ships; LTHEORY_GALLERY_BURNT shows them burnt out;
-- LTHEORY_GALLERY_BREAKUP breaks them up; LTHEORY_GALLERY_FIRE sets them burning;
-- LTHEORY_GALLERY_SHIELD strikes their shields; LTHEORY_GALLERY_STATIONS=1 shows the styles' stations;
-- LTHEORY_GALLERY_GATES=<size> shows the styles' gates of that size (1..3), a column per state.
-- LTHEORY_GALLERY_BIG=1 shows the styles' big working ships (freighters, tankers, barges, industry
-- ships, constructors), each at its size, under the style's frigates and battleships for scale;
-- LTHEORY_GALLERY_FILL=<0..1|ramp> shows their cargo at that fill (ramp: empty to full along a row).
-- LTHEORY_GALLERY_WORK=1 moves their cranes, boom and drill as if they worked (docked, mining).
-- LTHEORY_GALLERY_SHOT=<path> saves a screenshot after a few seconds and quits.
-- Environment: LTHEORY_GALLERY_ONLY=<id,id,...> shows only those generators; LTHEORY_GALLERY_STYLES=1
-- shows the hull styles instead (`HullStyleDefs`): a row per style and ship kind, as factions build them;
-- LTHEORY_GALLERY_ROWS=<n,n,...> keeps only those rows (counted as listed), for a closer look;
-- LTHEORY_GALLERY_COLUMNS=<n> designs a row (5 by default): fewer is a closer look. The gallery is lit
-- like a studio: the star behind and above the camera as the key, point lights as fill and rim.
-- Design: doc/script/ship-generators.md

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local ConstructManager        = require("Modules.Constructs.Managers.ConstructManager")
local HullGenerators          = require("Modules.Constructs.Managers.Generators.HullGenerators")
local HullStyles              = require("Shared.Definitions.HullStyleDefs")
local ShipKinds               = require("Shared.Definitions.ShipKindDefs")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local StationMotionSystem     = require("Modules.Constructs.Systems.StationMotionSystem")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local StudioLights            = require("States.App.Tests.Support.StudioLights")

---@class ShipGeneratorsTestbed: Application
local ShipGeneratorsTestbed = Subclass("ShipGeneratorsTestbed", Application)

local SEED = 20261128
local CAMERA_NAME = "ShipGeneratorsTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
local COLUMNS = tonumber(os.getenv("LTHEORY_GALLERY_COLUMNS")) or 5
-- How much closer than the whole gallery the camera starts (LTHEORY_GALLERY_ZOOM, 1 by default).
local ZOOM = tonumber(os.getenv("LTHEORY_GALLERY_ZOOM")) or 1
-- The camera's starting pitch in radians (LTHEORY_GALLERY_PITCH; a little above by default).
local PITCH = tonumber(os.getenv("LTHEORY_GALLERY_PITCH")) or 0.2
-- The camera's starting yaw in radians (LTHEORY_GALLERY_YAW), to see the hulls from other sides.
local YAW = tonumber(os.getenv("LTHEORY_GALLERY_YAW")) or 0
-- How far the ships are turned from the three-quarter view, in radians (LTHEORY_GALLERY_TURN; pi
-- shows their tails).
local TURN = tonumber(os.getenv("LTHEORY_GALLERY_TURN")) or 0
-- Show the hulls burnt out, as wrecks: LTHEORY_GALLERY_BURNT=<seconds since they burnt>.
local BURNT = tonumber(os.getenv("LTHEORY_GALLERY_BURNT"))
-- Break the hulls up at once, to look at the pieces: LTHEORY_GALLERY_BREAKUP=1.
local BREAKUP = os.getenv("LTHEORY_GALLERY_BREAKUP") == "1"
-- Set the hulls burning for that many seconds: LTHEORY_GALLERY_FIRE=<seconds>.
local FIRE = tonumber(os.getenv("LTHEORY_GALLERY_FIRE"))
-- The big ships' cargo fill: a number 0..1, or "ramp" for empty to full along each row.
local FILL = os.getenv("LTHEORY_GALLERY_FILL")
local WORK = os.getenv("LTHEORY_GALLERY_WORK") == "1"
-- Strike the hulls' shields every half second at random points: LTHEORY_GALLERY_SHIELD=1.
local SHIELD = os.getenv("LTHEORY_GALLERY_SHIELD") == "1"
-- A hull's radius is about 1 before its scale; the gallery's spacing is in game units. Style rows
-- draw each kind at its size in the game (its hull's scale): the hull material's details are in
-- metres, so they show at their true size; the spacing follows the largest hull.
local HULL_SCALE, SPACING_PER_SCALE = 0.01, 3.2
-- A gate gallery's columns: one design in each of its states.
local GATE_STATES = { "active", "building", "damaged", "derelict", "closed" }
-- Save a screenshot to this path after a few seconds, then quit (LTHEORY_GALLERY_SHOT).
local SHOT = os.getenv("LTHEORY_GALLERY_SHOT")
-- The fill's and the rim's light at the gallery's centre (`StudioLights`): the star, the key, is about 1.5.
local STUDIO_FILL, STUDIO_RIM = 0.4, 0.5

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 12
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

---The params of a generator's design in a column: a hard-surface design differs along the row.
---@param id string
---@param column integer
---@return table|nil
local function paramsFor(id, column)
    if id == "hard-surface" then
        -- Fighter-like: swept wings, a pair of nacelles, a canopy and some plating.
        return {
            bevel = 0.35 + 0.1 * column,
            wings = { span = { 1.6, 2.6 }, rootChord = { 0.3, 0.4 }, tipChord = { 0.3, 0.5 },
                sweepDeg = { 15, 40 }, dihedralDeg = { -4, 8 }, thickness = { 0.12, 0.2 }, at = { 0.55, 0.65 } },
            nacelles = column % 2 == 0 and { pairs = 1, radius = { 0.28, 0.36 }, length = { 0.35, 0.45 },
                at = { 0.72, 0.8 }, out = { 1.1, 1.3 }, up = { 0, 0.2 } } or nil,
            parts = { engines = 2, cockpit = true, greebles = 8 },
        }
    end
    return nil
end

function ShipGeneratorsTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    -- A bright nebula behind the ships, to see their silhouettes against it.
    GameState.gen.nebulaBrightnessScale = 9.5
    self.skybox = Skybox.Create(SEED, true) -- the star below lights the scene

    local star = CelestialEntities.Star(SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    -- The key light: behind the camera (which looks along -z), above and to the right.
    transform:setPos(Position(d * 0.45, d * 0.55, d * 0.7))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self.constructs = ConstructManager(Registry, self.world)
    -- Each row: a label and the generation of each column's design.
    self.rows = {}
    if os.getenv("LTHEORY_GALLERY_STYLES") == "1" then
        local styleNames = {}
        for name in pairs(HullStyles.styles) do if name ~= "Legacy" then styleNames[#styleNames + 1] = name end end
        table.sort(styleNames)
        for _, styleName in ipairs(styleNames) do
            for _, kind in ipairs({ "Fighter", "Bomber", "Hauler", "Miner", "Frigate" }) do
                local generation = HullStyles.generationOf(HullStyles.styles[styleName], kind)
                if generation then
                    local hull = ShipKinds[kind] and ShipKinds[kind].hull or Enums.ShipHulls.Solo
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind, generation = function() return generation end,
                        scale = Config.game.shipHulls.scale[hull] }
                end
            end
        end
    end
    -- The stations instead: a row per style and station kind, at a station's size.
    if os.getenv("LTHEORY_GALLERY_STATIONS") == "1" then
        local styleNames = {}
        for name in pairs(HullStyles.styles) do if name ~= "Legacy" then styleNames[#styleNames + 1] = name end end
        table.sort(styleNames)
        for _, styleName in ipairs(styleNames) do
            for _, kind in ipairs({ "PowerPlant", "Refinery", "Foundry", "Outpost", "Colony" }) do
                local generation = HullStyles.stationGenerationOf(HullStyles.styles[styleName], kind)
                if generation then
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind .. " station",
                        generation = function() return generation end, scale = 0.3, station = true }
                end
            end
        end
    end
    -- The big working ships instead: a row per style and big kind, each design at its own size (drawn by
    -- its seed), under a row of the style's frigates and battleships for scale.
    if os.getenv("LTHEORY_GALLERY_BIG") == "1" then
        local metres = function(m) return ScaleConfig:toGameUnits(m, "starSystem") end
        local styleNames = {}
        for name in pairs(HullStyles.styles) do if name ~= "Legacy" then styleNames[#styleNames + 1] = name end end
        table.sort(styleNames)
        for _, styleName in ipairs(styleNames) do
            local style = HullStyles.styles[styleName]
            local frigate = HullStyles.generationOf(style, "Frigate")
            if frigate and style.kinds.Freighter then
                -- Frigates in the odd columns, battleships (the frigate's hull, large) in the even ones.
                self.rows[#self.rows + 1] = { label = styleName .. " Frigate and Battleship (for scale)",
                    generation = function() return frigate end,
                    scale = Config.game.shipHulls.scale[Enums.ShipHulls.Large],
                    scaleOf = function(_, column)
                        local hull = column % 2 == 1 and Enums.ShipHulls.Medium or Enums.ShipHulls.Large
                        return Config.game.shipHulls.scale[hull]
                    end }
            end
            for _, kind in ipairs(HullStyles.BIG_KIND_ORDER) do
                local generation = HullStyles.generationOf(style, kind)
                if generation and generation.id == "freighter" then
                    local freighter = HullGenerators:get("freighter")
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind,
                        generation = function() return generation end,
                        scale = metres(generation.params.radiusM[2]),
                        scaleOf = function(seed) return metres(freighter.radiusOf(seed, generation.params)) end }
                end
            end
        end
    end
    -- The gates instead: a row per style, a column per state, at the size asked for.
    local gateSize = tonumber(os.getenv("LTHEORY_GALLERY_GATES"))
    if gateSize then
        local styleNames = {}
        for name in pairs(HullStyles.styles) do if name ~= "Legacy" then styleNames[#styleNames + 1] = name end end
        table.sort(styleNames)
        for _, styleName in ipairs(styleNames) do
            self.rows[#self.rows + 1] = { label = styleName .. " gate (active, building, damaged, derelict, closed)",
                generation = function(column)
                    return HullStyles.gateGenerationOf(HullStyles.styles[styleName], gateSize, GATE_STATES[column] or "active")
                end, scale = 0.3, station = true, gate = true }
        end
    end
    local ids = HullGenerators:ids()
    local only = os.getenv("LTHEORY_GALLERY_ONLY")
    if only then
        local wanted = {}
        for id in only:gmatch("[^,]+") do wanted[#wanted + 1] = id end
        ids = wanted
    end
    if #self.rows == 0 then
        for _, id in ipairs(ids) do
            self.rows[#self.rows + 1] = { label = id, generation = function(column)
                if id == HullGenerators.Legacy.LayeredCapital then return { id = id } end
                return { id = id, params = paramsFor(id, column) }
            end }
        end
    end
    local keep = os.getenv("LTHEORY_GALLERY_ROWS")
    if keep then
        local kept = {}
        for n in keep:gmatch("%d+") do kept[#kept + 1] = self.rows[tonumber(n)] end
        self.rows = kept
    end
    local rowCount = #self.rows
    local largest = 0
    for _, entry in ipairs(self.rows) do largest = math.max(largest, entry.scale or HULL_SCALE) end
    local SPACING = SPACING_PER_SCALE * largest
    for row, entry in ipairs(self.rows) do
        local id = entry.label
        for column = 1, COLUMNS do
            local position = Position((column - (COLUMNS + 1) / 2) * SPACING, ((rowCount + 1) / 2 - row) * SPACING, 0)
            local generation = entry.generation(column)
            local ok, err = pcall(function()
                if entry.station then
                    -- Upright: its spire (z) standing up, tipped a little toward the camera, turned by TURN.
                    -- A gate's front (-z) faces the camera, turned a little to show its depth.
                    local rotation = entry.gate and Quat.FromAxisAngle(Vec3f(0, 1, 0), math.pi + 0.55 + TURN)
                        or Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.6 + TURN) * Quat.FromAxisAngle(Vec3f(1, 0, 0), -math.pi / 2 + 0.25)
                    local handle = self.constructs:createStation({ seed = SEED + row * 101 + (entry.gate and 0 or column), config = {
                        generation = generation, position = position, scale = entry.scale, isKinematic = true,
                        rotation = rotation } })
                    handle.rigidBody:setScale(handle.rigidBody:getScale() * entry.scale / handle.rigidBody:getBoundingRadius())
                    return
                end
                local seed = SEED + row * 101 + column
                local scale = entry.scaleOf and entry.scaleOf(seed, column) or entry.scale or HULL_SCALE
                local handle = self.constructs:createShip({
                    seed = seed,
                    shipType = generation.id == HullGenerators.Legacy.Basic and Enums.ShipType.Basic or Enums.ShipType.Fighter,
                    config = { generation = generation, position = position, scale = scale, isKinematic = true, hull = 1,
                        -- Three-quarter view: nose to the left and toward the camera, from a little above.
                        rotation = Quat.FromEuler(-2.3 + TURN, -0.35, 0) },
                })
                -- Its scale whatever its generator's own mesh size.
                handle.rigidBody:setScale(scale / math.max(handle.generatedMesh:getRadius(), 1e-6))
                -- A big ship's cargo at the fill asked for ("ramp": empty to full along the row).
                if FILL then
                    local fill = FILL == "ramp" and (column - 1) / math.max(COLUMNS - 1, 1) or tonumber(FILL) or 0
                    require("Modules.Constructs.Managers.CargoLook"):show(handle.root, fill)
                end
                -- Burnt out, as a wreck's hulk is, that many seconds ago.
                if BURNT then handle.root:add(require("Modules.Salvage.Components").Burnt(require("Shared.Helpers.SimClock"):now() - BURNT)) end
                -- Burning, as a wreck whose hull keeps burning, for that many seconds.
                if FIRE then require("Modules.Salvage.Systems.FireSystem"):ignite(handle.root, require("Shared.Helpers.SimClock"):now() + FIRE) end
                if SHIELD then
                    self.shielded = self.shielded or {}
                    self.shielded[#self.shielded + 1] = handle
                end
                -- Broken up where it is, as a lost ship is, its pieces left to drift.
                if BREAKUP then
                    local meshes = handle.root:get(require("Modules.Rendering.Components").Render):getMeshes()
                    require("Modules.Constructs.Systems.DebrisSystem"):breakUp(handle.rigidBody, meshes[1].material)
                    self.constructs:destroy(handle)
                end
            end)
            if not ok then Log.Warn("ShipGeneratorsTestbed: %s, column %d: %s", id, column, tostring(err)) end
        end
    end

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = PITCH, initialYaw = YAW, distance = SPACING * math.max(rowCount * 0.9, COLUMNS * 0.4, 0.8) / ZOOM, minDistance = 0.0005, maxDistance = 5, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
    -- Fill (cool, low left) and rim (warm, behind) lights, so the shadow sides show their shape.
    StudioLights.add(SPACING * math.max(COLUMNS, rowCount), {
        { offset = { -1, -0.3, 0.8 }, color = Color(0.55, 0.7, 1.0, 1.0), level = STUDIO_FILL },
        { offset = { 0.2, 0.6, -1.2 }, color = Color(1.0, 0.8, 0.6, 1.0), level = STUDIO_RIM },
    })
    -- What the camera orbits: the gallery's centre.
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)
end

---@param data EventData
function ShipGeneratorsTestbed:onInput(data)
    self:handleAppInput()
end

---@param data EventData
function ShipGeneratorsTestbed:onRender(data)
    -- Shield strikes for a look at the bubbles.
    if self.shielded and Engine:getTime() - (self.lastStrike or 0) > 0.5 then
        self.lastStrike = Engine:getTime()
        self.strikeRng = self.strikeRng or RNG.Create(77)
        for _, handle in ipairs(self.shielded) do
            local p, dir = handle.rigidBody:getPos(), self.strikeRng:getDir3()
            local r = handle.rigidBody:getBoundingRadius()
            require("Modules.Constructs.Systems.ShieldSystem"):hit(handle.root.id,
                Position(p.x + dir.x * r, p.y + dir.y * r * 0.3, p.z + dir.z * r))
        end
    end
    -- The stations' moving parts (their habitat rings) are entities of their own, placed on their
    -- station, at its scale, and turned by the station motion system as in the game.
    if WORK then
        -- Parts that move only while their ship works move all the time
        for entity in Registry:view(require("Modules.Constructs.Components").StationPart) do
            local part = entity:get(require("Modules.Constructs.Components").StationPart)
            if part.when then part.when, part.phase = nil, part.phase + 1.3 end
        end
    end
    StationMotionSystem:update()
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    local lines = { "Ship generators (rows from the top):" }
    for row, entry in ipairs(self.rows) do lines[#lines + 1] = string.format("%d  %s", row, entry.label) end
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

function ShipGeneratorsTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not SHOT then return end
    self.shotFrames = (self.shotFrames or 0) + 1
    if self.shotFrames == 240 then
        self:captureSave(SHOT)
        Log.Info("ShipGeneratorsTestbed: saved %s", SHOT)
    elseif self.shotFrames > 245 then
        self:quit()
    end
end

return ShipGeneratorsTestbed
