-- Station gallery testbed: one station kind built in every hull style from several seeds, stood up in a grid facing the
-- default scenario's star and seen from the star's side (every station lit, none behind another): a row for each style,
-- a column for each seed. For judging variety by eye, between styles (their generators, shapes and paint) and within
-- one (its seeds: grammar, layout, paint tone, wear, plate size). Each station is built as the spawner builds it
-- (`HullStyleDefs.stationGenerationOf`, its material included), at the midpoint of its kind's size; it is a hull only,
-- with no economy. The HUD and the berths' holograms (unless asked for) are hidden, and the weather is off: ion storms
-- form between close stations (`WeatherSystem`) and would hang in the grid. The rows, from the camera outward, and
-- each station's grammar go to the log as `[StationGallery]` lines.
--
--   LTHEORY_GALLERY_KIND=<kind>     the station kind (Fabricator by default; `StationEconomyDefs` keys, or Depot)
--   LTHEORY_GALLERY_SEEDS=<n>       seeds per style (5 by default)
--   LTHEORY_GALLERY_STYLES=<a,b>    the styles, comma-separated (every style with stations by default)
--   LTHEORY_GALLERY_ABOVE=<share>   how far above the grid the camera stands (0.25 by default)
--   LTHEORY_GALLERY_NEAR=<share>    how near the camera stands (1 frames the grid, by default; 0.3 with one seed and
--                                   one style looks closely at one station)
--   LTHEORY_GALLERY_SEED=<n>        the first seed (7001 by default)
--   LTHEORY_GALLERY_HOLOS=1         the berths' holograms drawn
--   LTHEORY_GALLERY_UNFOLD=1        depots (the kind Depot) unfold, else they stand open, fuller by the column
--   LTHEORY_GALLERY_SKY=neutral     white light before a dark sky, to judge the hulls' own colours
--   LTHEORY_GALLERY_SHIPS=<a,b>     ships of the first style in front of the stations, near the camera: up to 3 kinds
--                                   (`HullStyleDefs` keys), to see whether a faction's ships and stations look related
--   LTHEORY_STATION_GRAMMAR=<name>  every station grown from one grammar (`StationHull`)
--   LTHEORY_STATION_BODY=<family>   every station built as one body of a family (`StationBodies`), or its own with 1
--
--   LTHEORY_CAPTURE=gallery.png LTHEORY_CAPTURE_FRAME=600 ./bin/ltr Testbeds/StationGallery

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local Rendering           = require('Modules.Rendering.Components')
local BerthGuideSystem    = require('Modules.Docking.Systems.BerthGuideSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local HullStyles          = require('Shared.Definitions.HullStyleDefs')
local HullClasses         = require('Shared.Economy.HullClasses')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local StationEconomies    = require('Shared.Definitions.StationEconomyDefs')
local HullGenerators      = require('Modules.Constructs.Managers.Generators.HullGenerators')
local Construction        = require('Modules.Construction.Components')
local ConstructionConfig  = require('Config.Economy.ConstructionConfig')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local StationHull         = require('Shared.Generation.Hulls.Generators.StationHull')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

local StationGallery = Subclass("StationGalleryTestbed", Game)

local KIND = os.getenv('LTHEORY_GALLERY_KIND') or 'Fabricator'
local SEEDS = tonumber(os.getenv('LTHEORY_GALLERY_SEEDS')) or 5
local ABOVE = tonumber(os.getenv('LTHEORY_GALLERY_ABOVE')) or 0.25
local HOLOS = os.getenv('LTHEORY_GALLERY_HOLOS') == '1'
local UNFOLDS = os.getenv('LTHEORY_GALLERY_UNFOLD') == '1'
local NEUTRAL = os.getenv('LTHEORY_GALLERY_SKY') == 'neutral'
local NEAR = tonumber(os.getenv('LTHEORY_GALLERY_NEAR')) or 1
-- The first seed, and the step between a row's seeds (a prime, so no two land on one design).
local SEED0, SEED_STEP = tonumber(os.getenv('LTHEORY_GALLERY_SEED')) or 7001, 104729
-- How far apart the stations stand, in their radii, and the frame the test quits at (without a capture).
local SPACING, LAST_FRAME = 2.6, 900

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Station Gallery Testbed"

local function bodyOf(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

---The styles to show: those asked for, else every style that builds stations, in a fixed order.
local function stylesShown()
    local names = {}
    local asked = os.getenv('LTHEORY_GALLERY_STYLES')
    if asked then
        for name in asked:gmatch('[^,]+') do names[#names + 1] = name end
    else
        for name, style in pairs(HullStyles.styles) do
            if style.stations then names[#names + 1] = name end
        end
        table.sort(names)
    end
    local styles = {}
    for _, name in ipairs(names) do
        local style = HullStyles.styles[name]
        if style and style.stations then styles[#styles + 1] = style end
    end
    return styles
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    game.scenarioData.frames = 0
    game.hudHidden = true
    if NEUTRAL then GameState.gen.nebulaBrightnessScale = 0.4 end
    WeatherSystem.enabled = false
    WeatherSystem:clear()
end

-- Where the ships stand in the frame (shares of the distance from the camera, to the right and up) and how far off
-- the camera, in their radii.
local SHIP_AT, SHIP_FAR = { { -0.62, -0.3 }, { 0.62, -0.34 }, { 0, -0.52 } }, 4.2

---Ships of a style in front of the stations, each large in the frame whatever its size.
---@param game LimitTheoryRedux
---@param style HullStyle
---@param eye Position The camera's place
---@param dir Vec3f From the grid's middle to the camera
local function buildShips(game, style, eye, dir)
    local right = Vec3f(dir.z, 0, -dir.x):normalize()
    local above = Vec3f(dir.y * right.z - dir.z * right.y, dir.z * right.x - dir.x * right.z,
        dir.x * right.y - dir.y * right.x)
    local n = 0
    for kind in (os.getenv('LTHEORY_GALLERY_SHIPS') or ""):gmatch('[^,]+') do
        n = n + 1
        local seed, at = SEED0 + n * SEED_STEP, SHIP_AT[n]
        local generation = assert(HullStyles.generationOf(style, kind), "StationGallery: no ship kind " .. kind)
        local size = SpawnerSystem.scaleOf({ hull = HullClasses:sizeOf(kind), generation = generation }, seed)
        local d = size * SHIP_FAR
        local function off(axis) return -dir[axis] * d + right[axis] * at[1] * d + above[axis] * at[2] * d end
        -- Its nose to the left and toward the camera, its own up the grid's.
        local ahead = Vec3f(dir.x * 0.55 - right.x, dir.y * 0.55 - right.y, dir.z * 0.55 - right.z):normalize()
        local position = Position(eye.x + off("x"), eye.y + off("y"), eye.z + off("z"))
        local handle = game.constructManager:createShip({
            seed = seed, shipType = Enums.ShipType.Fighter,
            config = { generation = generation, position = position,
                scale = size, hull = 1, isKinematic = true, rotation = Quat.FromLookUp(ahead, above) },
        })
        handle.rigidBody:setScale(size / math.max(handle.generatedMesh:getRadius(), 1e-6))
        Log.Info("[StationGallery] ship %d: %s %s, seed %d", n, style.name, kind, seed)
    end
end

---The grid round the player's ship, across the star's light: columns across it in the system's plane, rows
---stacked up across both, the ship at its middle; the orbit camera on the star's side, a little off the
---light so the hulls show relief.
local function build(game)
    if NEUTRAL then
        for _, star in Registry:view(CelestialComponents.Gen.Star) do star.look.color = Vec3f(1, 1, 1) end
    end
    local styles = stylesShown()
    local range = assert(HullStyles.stationEconomyParams(KIND).radiusM, "StationGallery: no station kind " .. KIND)
    local radiusM = (range[1] + range[2]) / 2
    local radius = ScaleConfig:toGameUnits(radiusM, "starSystem")
    local ship = bodyOf(game.playerShip)
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    -- It stands where a station may be built: it must not be thrown out of its hull, the camera with it.
    ship:setCollidable(false)
    local centre = ship:getPos()
    local sun = CameraManager:getStarDir() or Vec3f(0, 0, 1)
    local flat = Vec3f(sun.x, 0, sun.z)
    flat = flat:length() > 1e-4 and flat:normalize() or Vec3f(0, 0, 1)
    local across = Vec3f(flat.z, 0, -flat.x)
    -- Up the grid: across the light and across the columns.
    local up = Vec3f(sun.y * across.z - sun.z * across.y, sun.z * across.x - sun.x * across.z,
        sun.x * across.y - sun.y * across.x):normalize()
    local step = radius * SPACING
    for row, style in ipairs(styles) do
        local generation = HullStyles.stationGenerationOf(style, KIND)
        for col = 1, SEEDS do
            local seed = SEED0 + (col - 1) * SEED_STEP + row * 7919
            local a = (col - (SEEDS + 1) / 2) * step
            local b = ((#styles + 1) / 2 - row) * step
            local position = Position(centre.x + across.x * a + up.x * b, centre.y + across.y * a + up.y * b,
                centre.z + across.z * a + up.z * b)
            local station = game.constructManager:createStation({
                seed = seed,
                config = { position = position, scale = radius, isKinematic = true, generation = generation },
            })
            if KIND == ConstructionConfig.depot.body then
                -- A depot's racks are filled more from column to column.
                local openAt = MarketplaceSystem:now() + ConstructionConfig.depot.unfoldS
                local depot = Construction.Depot({ openAt = openAt })
                depot.open, depot.filled = not UNFOLDS, UNFOLDS and 0 or SEEDS > 1 and (col - 1) / (SEEDS - 1) or 1
                station.root:add(depot)
            end
            Log.Info("[StationGallery] row %d %s, column %d: seed %d, grammar %s", row, style.name, col, seed,
                tostring(os.getenv('LTHEORY_STATION_GRAMMAR') or StationHull:grammarOf(seed, KIND) or "spire"))
        end
    end
    -- The camera on the star's side, off its light enough for relief, as near as the grid fits the frame.
    local distances = game:orbitDistances(radius)
    distances.distance = math.max(SEEDS * 0.62, #styles * 0.95) * step * NEAR
    distances.minDistance = math.min(distances.minDistance, distances.distance)
    distances.maxDistance = math.max(distances.maxDistance, distances.distance)
    game:setOrbitFocus(game.playerShip, distances)
    local dir = Vec3f(sun.x + across.x * 0.4 + up.x * ABOVE, sun.y + across.y * 0.4 + up.y * ABOVE,
        sun.z + across.z * 0.4 + up.z * ABOVE):normalize()
    game.player:setOrbitAngles(math.atan2(dir.x, dir.z), math.asin(dir.y))
    buildShips(game, styles[1], Position(centre.x + dir.x * distances.distance, centre.y + dir.y * distances.distance,
        centre.z + dir.z * distances.distance), dir)
    Log.Info("[StationGallery] %s: %d styles x %d seeds, %.0f m stations %.0f m apart", KIND, #styles, SEEDS,
        radiusM, radiusM * SPACING)
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if not data.built and game.playerShip and data.frames > 30 then
        data.built = true
        build(game)
    end
    -- The berths' holograms would stand over the hulls: their drawer kept (so none is made again) but
    -- drawing nothing.
    local drawer = BerthGuideSystem.drawer
    if not HOLOS and drawer and drawer:get(Rendering.Render) then drawer:remove(Rendering.Render) end
    if data.frames == LAST_FRAME and not os.getenv('LTHEORY_CAPTURE') then
        game:quit(Core.ExitCode.Success)
    end
end

scenario.overlayLines = function(game)
    return { "Station Gallery Testbed: " .. KIND }
end

StationGallery.autostartScenario = scenario
StationGallery.autostartSeed = 1

return StationGallery
