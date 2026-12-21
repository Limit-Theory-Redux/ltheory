-- Station gallery testbed: one station kind built in every hull style from several seeds, stood up in a grid facing the
-- default scenario's star and seen from the star's side (every station lit, none behind another): a row for each style,
-- a column for each seed. For judging variety by eye, between styles (their generators, shapes and paint) and within
-- one (its seeds: grammar, layout, paint tone, wear, plate size). Each station is built as the spawner builds it
-- (`HullStyleDefs.stationGenerationOf`, its material included), at the midpoint of its kind's size; it is a hull only,
-- with no economy. The HUD and the berths' holograms are hidden, and the weather is off: ion storms form between close
-- stations (`WeatherSystem`) and would hang in the grid. The rows, from the camera outward, and each station's grammar
-- go to the log as `[StationGallery]` lines.
--
--   LTHEORY_GALLERY_KIND=<kind>     the station kind (Fabricator by default; `StationEconomyDefs` keys)
--   LTHEORY_GALLERY_SEEDS=<n>       seeds per style (5 by default)
--   LTHEORY_GALLERY_STYLES=<a,b>    the styles, comma-separated (every style with stations by default)
--   LTHEORY_GALLERY_ABOVE=<share>   how far above the grid the camera stands (0.25 by default; 1.5 looks down on
--                                   stations that lie flat in the system's plane)
--   LTHEORY_STATION_GRAMMAR=<name>  every station grown from one grammar (`StationHull`)
--   LTHEORY_STATION_LAYOUT=<name>   every station laid out in modules in one shape family (`StationLayout`), or each
--                                   in its own with `1`
--
--   LTHEORY_CAPTURE=gallery.png LTHEORY_CAPTURE_FRAME=600 ./bin/ltr Testbeds/StationGallery

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local Rendering           = require('Modules.Rendering.Components')
local BerthGuideSystem    = require('Modules.Docking.Systems.BerthGuideSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local HullStyles          = require('Shared.Definitions.HullStyleDefs')
local StationEconomies    = require('Shared.Definitions.StationEconomyDefs')
local StationHull         = require('Shared.Generation.Hulls.Generators.StationHull')
local StationLayout       = require('Shared.Generation.Hulls.StationLayout')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

local StationGallery = Subclass("StationGalleryTestbed", Game)

local KIND = os.getenv('LTHEORY_GALLERY_KIND') or 'Fabricator'
local SEEDS = tonumber(os.getenv('LTHEORY_GALLERY_SEEDS')) or 5
local ABOVE = tonumber(os.getenv('LTHEORY_GALLERY_ABOVE')) or 0.25
-- The first seed, and the step between a row's seeds (a prime, so no two land on one design).
local SEED0, SEED_STEP = 7001, 104729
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

---What a station is built by: its grammar, or its shape family where it is laid out in modules.
local function designOf(seed, form)
    local layout = os.getenv('LTHEORY_STATION_LAYOUT')
    if layout and layout ~= '0' then
        return "layout " .. (layout ~= '1' and layout or StationLayout:familyOf(seed, KIND, form or "industrial"))
    end
    return "grammar " .. tostring(os.getenv('LTHEORY_STATION_GRAMMAR') or StationHull:grammarOf(seed, KIND) or "spire")
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    game.scenarioData.frames = 0
    game.hudHidden = true
    WeatherSystem.enabled = false
    WeatherSystem:clear()
end

---The grid round the player's ship, across the star's light: columns across it in the system's plane, rows
---stacked up across both, the ship at its middle; the orbit camera on the star's side, a little off the
---light so the hulls show relief.
local function build(game)
    local styles = stylesShown()
    local range = assert(StationEconomies[KIND], "StationGallery: no station kind " .. KIND).radiusM
    local radiusM = (range[1] + range[2]) / 2
    local radius = ScaleConfig:toGameUnits(radiusM, "starSystem")
    local ship = bodyOf(game.playerShip)
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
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
            local handle = game.constructManager:createStation({
                seed = seed,
                config = { position = position, scale = radius, isKinematic = true, generation = generation },
            })
            local body = handle.rigidBody
            body:setScale(body:getScale() * radius / body:getBoundingRadius())
            Log.Info("[StationGallery] row %d %s, column %d: seed %d, %s", row, style.name, col, seed,
                designOf(seed, generation.params.form))
        end
    end
    -- The camera on the star's side, off its light enough for relief, as near as the grid fits the frame.
    local distances = game:orbitDistances(radius)
    distances.distance = math.max(SEEDS * 0.62, #styles * 0.95) * step
    distances.minDistance = math.min(distances.minDistance, distances.distance)
    distances.maxDistance = math.max(distances.maxDistance, distances.distance)
    game:setOrbitFocus(game.playerShip, distances)
    local dir = Vec3f(sun.x + across.x * 0.4 + up.x * ABOVE, sun.y + across.y * 0.4 + up.y * ABOVE,
        sun.z + across.z * 0.4 + up.z * ABOVE):normalize()
    game.player:setOrbitAngles(math.atan2(dir.x, dir.z), math.asin(dir.y))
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
    if drawer and drawer:get(Rendering.Render) then drawer:remove(Rendering.Render) end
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
