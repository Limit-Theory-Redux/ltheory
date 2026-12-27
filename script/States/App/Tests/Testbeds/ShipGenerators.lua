-- Ship generators testbed: every hull generator (`HullGenerators`), the legacy ones included, side by
-- side to compare: a row per generator, five designs in each (other seeds). The camera orbits the gallery;
-- the corner text names the rows from the top.
--
-- Launch: ./bin/ltr.exe Testbeds/ShipGenerators
--         (or: cargo run -- Testbeds/ShipGenerators)
-- Camera: right mouse turns, the wheel zooms. LTHEORY_GALLERY_ZOOM, _PITCH and _YAW set where it starts;
-- LTHEORY_GALLERY_TURN turns the ships; LTHEORY_GALLERY_BURNT shows them burnt out;
-- LTHEORY_GALLERY_BREAKUP breaks them up; LTHEORY_GALLERY_FIRE sets them burning;
-- LTHEORY_GALLERY_THRUST=<0..1|ramp> burns their drives that hard (ramp: idle to full along a row; else cold);
-- LTHEORY_GALLERY_SHIELD strikes their shields; LTHEORY_GALLERY_STATIONS=1 shows the styles' stations;
-- LTHEORY_GALLERY_GATES=<size> shows the styles' gates of that size (1..3), a column per state.
-- LTHEORY_GALLERY_BIG=1 shows the styles' big working ships (freighters, tankers, barges, industry
-- ships, constructors), each at its size, under the style's frigates and battleships for scale;
-- LTHEORY_GALLERY_CAPITAL=1 shows the styles' battleships and dreadnoughts, a row of each per style;
-- LTHEORY_GALLERY_FILL=<0..1|ramp> shows their cargo at that fill (ramp: empty to full along a row).
-- LTHEORY_GALLERY_WORK=1 moves their cranes, boom and drill as if they worked (docked, mining).
-- LTHEORY_GALLERY_SLOTS=1 marks each hull's slots (`SlotLayout`): weapon mounts as squares (energy cyan,
-- missile orange, ballistic yellow), engine slots as triangles (hollow without a nozzle), internal slots
-- as diamonds, a colour for each type of slot (the reactor's red, the thrusters' green, a free slot's
-- white); the row labels give the first design's counts.
-- LTHEORY_GALLERY_SHOT=<path> saves a screenshot after a few seconds and quits.
-- Environment: LTHEORY_GALLERY_ONLY=<id,id,...> shows only those generators; LTHEORY_GALLERY_STYLES=1
-- shows the hull styles instead (`HullStyleDefs`): a row per style and ship kind, as factions build them;
-- LTHEORY_GALLERY_ROWS=<n,n,...> keeps only those rows (counted as listed), for a closer look;
-- LTHEORY_GALLERY_COLUMNS=<n> designs a row (5 by default): fewer is a closer look. The gallery is lit
-- like a studio: the star behind and above the camera as the key, point lights as fill and rim.
-- LTHEORY_GALLERY_SKY=neutral shows them in white light before a dark sky, to judge their own colours.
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
local HullClasses             = require("Shared.Economy.HullClasses")
local SpawnerSystem           = require("Modules.Spawning.Systems.SpawnerSystem")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local StationMotionSystem     = require("Modules.Constructs.Systems.StationMotionSystem")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local StationEconomies        = require("Shared.Definitions.StationEconomyDefs")
local ScreenProjection        = require("Shared.Helpers.ScreenProjection")
local FittingComponents       = require("Modules.Fitting.Components")
local SlotLayout              = require("Modules.Fitting.SlotLayout")
local StudioLights            = require("States.App.Tests.Support.StudioLights")
local WeatherSystem           = require("Modules.Weather.Systems.WeatherSystem")
local CelestialComponents     = require("Modules.CelestialObjects.Components")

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
-- Their forward thrust: a number 0..1, or "ramp" for none to full along each row. Without it they have no
-- controls, and their drives are cold.
local THRUST = os.getenv("LTHEORY_GALLERY_THRUST")
-- The big ships' cargo fill: a number 0..1, or "ramp" for empty to full along each row.
local FILL = os.getenv("LTHEORY_GALLERY_FILL")
local WORK = os.getenv("LTHEORY_GALLERY_WORK") == "1"
-- Strike the hulls' shields every half second at random points: LTHEORY_GALLERY_SHIELD=1.
local SHIELD = os.getenv("LTHEORY_GALLERY_SHIELD") == "1"
-- Mark the hulls' slots: LTHEORY_GALLERY_SLOTS=1.
local SLOTS = os.getenv("LTHEORY_GALLERY_SLOTS") == "1"
-- A hull's radius is about 1 before its scale; the gallery's spacing is in game units. Style rows
-- draw each kind at its size in the game (its hull's scale): the hull material's details are in
-- metres, so they show at their true size; the spacing follows the largest hull. A hull is built at its
-- size in the game (`size`: its slots follow from it), then scaled for the gallery.
local HULL_SCALE, SPACING_PER_SCALE = 0.01, 3.2
-- A gate gallery's columns: one design in each of its states.
local GATE_STATES = { "active", "building", "damaged", "derelict", "closed" }
-- Save a screenshot to this path after a few seconds, then quit (LTHEORY_GALLERY_SHOT).
local SHOT = os.getenv("LTHEORY_GALLERY_SHOT")
-- The fill's and the rim's light at the gallery's centre (`StudioLights`): the star, the key, is about 1.5.
local STUDIO_FILL, STUDIO_RIM = 0.4, 0.5

local NEUTRAL = os.getenv("LTHEORY_GALLERY_SKY") == "neutral"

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
    GameState.gen.nebulaBrightnessScale = NEUTRAL and 0.4 or 9.5
    self.skybox = Skybox.Create(SEED, true) -- the star below lights the scene

    local star = CelestialEntities.Star(SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    -- The key light: behind the camera (which looks along -z), above and to the right.
    transform:setPos(Position(d * 0.45, d * 0.55, d * 0.7))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star
    if NEUTRAL then star:get(CelestialComponents.Gen.Star).look.color = Vec3f(1, 1, 1) end

    self.constructs = ConstructManager(Registry, self.world)
    -- Ion storms form between close stations and gates: none in the gallery.
    WeatherSystem.enabled = false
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
                    local hull = HullClasses:sizeOf(kind)
                    local scale = Config.game.shipHulls.scale[hull]
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind,
                        generation = function() return generation end, scale = scale, size = scale,
                        blueprint = function() return kind end }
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
                    local radiusM = StationEconomies[kind] and StationEconomies[kind].radiusM
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind .. " station",
                        generation = function() return generation end, scale = 0.3, station = true,
                        size = radiusM and ScaleConfig:toGameUnits((radiusM[1] + radiusM[2]) / 2, "starSystem") }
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
            local battleship = HullStyles.generationOf(style, "Battleship")
            if frigate and battleship and style.kinds.Freighter then
                -- Frigates in the odd columns, battleships in the even ones.
                self.rows[#self.rows + 1] = { label = styleName .. " Frigate and Battleship (for scale)",
                    generation = function(column) return column % 2 == 1 and frigate or battleship end,
                    scale = metres(battleship.params.radiusM[2]),
                    scaleOf = function(seed, column)
                        local generation = column % 2 == 1 and frigate or battleship
                        return SpawnerSystem.scaleOf({ hull = Enums.ShipHulls.Medium, generation = generation }, seed)
                    end,
                    blueprint = function(column) return column % 2 == 1 and "Frigate" or "Battleship" end }
            end
            for _, kind in ipairs(HullStyles.BIG_KIND_ORDER) do
                local generation = HullStyles.generationOf(style, kind)
                if generation and generation.id == "freighter" then
                    local freighter = HullGenerators:get("freighter")
                    self.rows[#self.rows + 1] = { label = styleName .. " " .. kind,
                        generation = function() return generation end,
                        scale = metres(generation.params.radiusM[2]),
                        scaleOf = function(seed) return metres(freighter.radiusOf(seed, generation.params)) end,
                        blueprint = function() return kind end }
                end
            end
        end
    end
    -- The larger warships instead: a row per style and kind, each design at its own size.
    if os.getenv("LTHEORY_GALLERY_CAPITAL") == "1" then
        local styleNames = {}
        for name in pairs(HullStyles.styles) do if name ~= "Legacy" then styleNames[#styleNames + 1] = name end end
        table.sort(styleNames)
        for _, styleName in ipairs(styleNames) do
            for _, kind in ipairs({ "Corvette", "Destroyer", "Cruiser", "Battleship", "Dreadnought" }) do
                local generation = HullStyles.generationOf(HullStyles.styles[styleName], kind)
                self.rows[#self.rows + 1] = { label = styleName .. " " .. kind,
                    generation = function() return generation end,
                    scale = ScaleConfig:toGameUnits(generation.params.radiusM[2], "starSystem"),
                    scaleOf = function(seed) return SpawnerSystem.scaleOf({ generation = generation }, seed) end,
                    blueprint = function() return kind end }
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
                    return HullStyles.gateGenerationOf(HullStyles.styles[styleName], gateSize,
                        GATE_STATES[column] or "active")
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
                        or Quat.FromAxisAngle(Vec3f(0, 1, 0), 0.6 + TURN)
                        * Quat.FromAxisAngle(Vec3f(1, 0, 0), -math.pi / 2 + 0.25)
                    local handle = self.constructs:createStation({
                        seed = SEED + row * 101 + (entry.gate and 0 or column),
                        config = { generation = generation, position = position, scale = entry.size or entry.scale,
                            isKinematic = true, rotation = rotation },
                    })
                    local body = handle.rigidBody
                    body:setScale(body:getScale() * entry.scale / body:getBoundingRadius())
                    self:keepSlots(handle, row, column)
                    return
                end
                local seed = SEED + row * 101 + column
                local scale = entry.scaleOf and entry.scaleOf(seed, column) or entry.scale or HULL_SCALE
                -- Its size in the game, which its slots follow: the drawn scale in a row whose designs each
                -- have their own (`scaleOf`), else the row's size or a solo hull's.
                local size = entry.scaleOf and scale or entry.size or Config.game.shipHulls.scale[Enums.ShipHulls.Solo]
                local handle = self.constructs:createShip({
                    seed = seed,
                    shipType = generation.id == HullGenerators.Legacy.Basic and Enums.ShipType.Basic
                        or Enums.ShipType.Fighter,
                    config = { generation = generation, position = position, isKinematic = true, hull = 1,
                        scale = size, loadout = entry.blueprint and entry.blueprint(column) or nil,
                        -- Three-quarter view: nose to the left and toward the camera, from a little above.
                        rotation = Quat.FromEuler(-2.3 + TURN, -0.35, 0) },
                })
                -- Its scale whatever its generator's own mesh size.
                handle.rigidBody:setScale(scale / math.max(handle.generatedMesh:getRadius(), 1e-6))
                if not BREAKUP then self:keepSlots(handle, row, column) end
                -- A big ship's cargo at the fill asked for ("ramp": empty to full along the row).
                if FILL then
                    local fill = FILL == "ramp" and (column - 1) / math.max(COLUMNS - 1, 1) or tonumber(FILL) or 0
                    require("Modules.Constructs.Managers.CargoLook"):show(handle.root, fill)
                end
                if THRUST then
                    local ControlInput = require("Modules.Constructs.Components").ControlInput
                    if not handle.root:get(ControlInput) then handle.root:add(ControlInput()) end
                    local thrust = THRUST == "ramp" and (column - 1) / math.max(COLUMNS - 1, 1) or tonumber(THRUST) or 0
                    handle.root:get(ControlInput):setThrustForward(thrust)
                end
                -- Burnt out, as a wreck's hulk is, that many seconds ago.
                if BURNT then
                    local now = require("Shared.Helpers.SimClock"):now()
                    handle.root:add(require("Modules.Salvage.Components").Burnt(now - BURNT))
                end
                -- Burning, as a wreck whose hull keeps burning, for that many seconds.
                if FIRE then
                    local now = require("Shared.Helpers.SimClock"):now()
                    require("Modules.Salvage.Systems.FireSystem"):ignite(handle.root, now + FIRE)
                end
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
        initialPitch = PITCH, initialYaw = YAW,
        distance = SPACING * math.max(rowCount * 0.9, COLUMNS * 0.4, 0.8) / ZOOM,
        minDistance = 0.0005, maxDistance = 5, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
    -- Fill (cool, low left) and rim (warm, behind) lights, so the shadow sides show their shape.
    local white = Color(1, 1, 1, 1)
    StudioLights.add(SPACING * math.max(COLUMNS, rowCount), {
        { offset = { -1, -0.3, 0.8 }, color = NEUTRAL and white or Color(0.55, 0.7, 1.0, 1.0), level = STUDIO_FILL },
        { offset = { 0.2, 0.6, -1.2 }, color = NEUTRAL and white or Color(1.0, 0.8, 0.6, 1.0), level = STUDIO_RIM },
    })
    -- What the camera orbits: the gallery's centre.
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)
end

---Keeps a hull's slots to mark (LTHEORY_GALLERY_SLOTS), and the first design's counts for its row's label.
---@param handle table Its construct
---@param row integer
---@param column integer
function ShipGeneratorsTestbed:keepSlots(handle, row, column)
    local slots = handle.root:get(FittingComponents.Slots)
    if not SLOTS or not slots then return end
    self.slotted = self.slotted or {}
    self.slotted[#self.slotted + 1] = { body = handle.rigidBody, slots = slots }
    if column == 1 then
        local all = slots:getSlots()
        local function counted(n, word) return string.format("%d %s%s", n, word, n == 1 and "" or "s") end
        self.rows[row].counts = string.format("size %d (%.0f m): %d internal, %s, %s", slots:getSizeClass(),
            slots:getLengthM(), SlotLayout.count(all, "internal"), counted(SlotLayout.count(all, "engine"), "engine"),
            counted(SlotLayout.count(all, "mount"), "mount"))
    end
end

local SLOT_COLORS = {
    energy = Color(0.3, 0.85, 1.0, 1.0), missile = Color(1.0, 0.6, 0.2, 1.0), ballistic = Color(1.0, 0.9, 0.3, 1.0),
    engine = Color(1.0, 0.45, 0.25, 1.0), reactor = Color(1.0, 0.25, 0.25, 1.0),
    maneuvering = Color(0.4, 1.0, 0.45, 1.0), shield = Color(0.35, 0.65, 1.0, 1.0),
    armor = Color(0.55, 0.6, 0.65, 1.0), capacitor = Color(0.95, 0.95, 0.4, 1.0),
    sensor = Color(0.75, 0.65, 1.0, 1.0), computer = Color(0.6, 0.45, 0.95, 1.0), comms = Color(0.9, 0.55, 0.95, 1.0),
    cargo = Color(0.75, 0.55, 0.35, 1.0), dronebay = Color(0.3, 0.85, 0.7, 1.0), mining = Color(0.55, 0.95, 0.75, 1.0),
    free = Color(1.0, 1.0, 1.0, 1.0),
}
local OTHER_SLOT_COLOR = Color(0.7, 0.7, 0.7, 1.0)
local SLOT_MARK = 5 -- px, half a mark's width

---Marks one slot at the pixel (px, py) by its kind and type.
---@param slot HullSlot
local function markSlot(slot, px, py)
    local color, r = SLOT_COLORS[slot.type] or OTHER_SLOT_COLOR, SLOT_MARK
    if slot.kind == "mount" then
        DrawEx.SimpleRect(px - r, py - r, 2 * r, 2 * r, color)
    elseif slot.kind == "engine" then
        if slot.nozzle then
            DrawEx.SimpleTri(px - r, py - r, px + r, py - r, px, py + r, color)
        else
            DrawEx.SimpleLine(px - r, py - r, px + r, py - r, color, 2)
            DrawEx.SimpleLine(px + r, py - r, px, py + r, color, 2)
            DrawEx.SimpleLine(px, py + r, px - r, py - r, color, 2)
        end
    else
        DrawEx.SimpleTri(px - r, py, px, py - r, px + r, py, color)
        DrawEx.SimpleTri(px - r, py, px + r, py, px, py + r, color)
    end
end

---Marks every kept hull's slots where they are on screen.
function ShipGeneratorsTestbed:markSlots()
    local projector = ScreenProjection.active(self.projector)
    self.projector = projector
    for _, kept in ipairs(self.slotted or {}) do
        local body = kept.body
        local pos, rot, s = body:getPos(), body:getRot(), body:getScale()
        for _, slot in ipairs(kept.slots:getSlots()) do
            local p = slot.position
            local w = rot:mulV(Vec3f(p.x * s, p.y * s, p.z * s))
            local px, py = ScreenProjection.toScreen(projector, Position(pos.x + w.x, pos.y + w.y, pos.z + w.z))
            if px and ScreenProjection.inViewport(projector, px, py) then markSlot(slot, px, py) end
        end
    end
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
    for row, entry in ipairs(self.rows) do
        local counts = entry.counts and ("   " .. entry.counts) or ""
        lines[#lines + 1] = string.format("%d  %s", row, entry.label) .. counts
    end
    self:immediateUI(function()
        if SLOTS then self:markSlots() end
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
