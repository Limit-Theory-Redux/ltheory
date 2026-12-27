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
--   `HEIGHTS` (alt_<metres>.png, or LTHEORY_ALTITUDE_HEIGHTS=<m,m,...>'s) and quits,
--   LTHEORY_ALTITUDE_SUN=<degrees> the star's elevation over the horizon (8),
--   LTHEORY_ALTITUDE_SUN_TURN=<degrees> how far the star stands turned about the vertical (0; 180 behind the camera),
--   LTHEORY_ALTITUDE_STAR=<star type> its type (G; `Enums.Gen.StarTypes`): its temperature, colour and radius by its
--   body's rules, as far off as warms the world like an Earth,
--   LTHEORY_ALTITUDE_FLARE=1 draws the star's lens flare,
--   LTHEORY_ALTITUDE_AIR=1 gives a world its type's air even where its seed has it stripped,
--   LTHEORY_ALTITUDE_DAYS=<days> how long the world's weather has run (0),
--   LTHEORY_ALTITUDE_NEBULA=<scale> the sky's nebulae's brightness (1),
--   LTHEORY_ALTITUDE_SITE=<x,y,z> the direction (in the planet's frame) the camera stands over, rather
--   than the icosahedron's vertex (with the terrain drawn, any place shows the ground as it is),
--   LTHEORY_ALTITUDE_LAND=<h> stands on the nearest ground round the site whose height (`h`, 0.5 the sea's
--   level, 1 the highest land) is at least that; LTHEORY_ALTITUDE_SEA=1 over the nearest sea instead,
--   LTHEORY_ALTITUDE_PEAK=1 on the highest ground round the site; LTHEORY_ALTITUDE_SPAN=<s> how much of
--   the site's cube face those look round (0.2; 1 the whole face).
--   LTHEORY_ALTITUDE_PLAIN=1 stands on the levelest dry ground within some 100 km of the site the others find.
--   LTHEORY_ALTITUDE_RIVER=<share> stands over the world's largest river (`PlanetDrainage`) where it carries that
--   share of its mouth's water (0.3: well down its course; 1 its mouth), wherever on the world it is.
--   LTHEORY_ALTITUDE_LAKE=<n> stands on the shore of the world's nth largest lake, looking over it;
--   LTHEORY_ALTITUDE_LAKE=dry on its largest closed lake's.
--   LTHEORY_ALTITUDE_COLD=<C> stands on wet land that is as warm at this time of its year (by its climate's map):
--   about 0 the edge of its snow, -15 deep in it; with LTHEORY_ALTITUDE_SEA=1 on the sea, with
--   LTHEORY_ALTITUDE_LAKE=cold on the shore of the lake nearest that. LTHEORY_ALTITUDE_RAIN=<mm> beside it: on land
--   about that wet instead (by its rain a year: 25 C and 700 a savanna, 26 and 2500 a rain forest).
--   LTHEORY_ALTITUDE_SNOW=<m> stands on wet land where the year's snow lies nearest that deep now (0.1: patches of it).
--   LTHEORY_ALTITUDE_LAVA=1 stands on the shore of the world's broadest lava, looking over it.
--   LTHEORY_ALTITUDE_VALLEY=1 stands over the world's deepest carved valley, on a river, looking down it;
--   LTHEORY_ALTITUDE_VALLEY=gorge over the one with the steepest walls.
--   LTHEORY_ALTITUDE_ALONG=<x,y,z> turns the world so the camera looks along that direction (in the planet's
--   frame) from the site.
--   LTHEORY_ALTITUDE_RING=<class> (dense|sheer|faint; `RingOptics`) gives the world a ring, tilted so that its shadow
--   falls on the site: LTHEORY_ALTITUDE_RING_AT=<x> the part of it over the site (0.4; 0 its inner edge, 1 its outer),
--   LTHEORY_ALTITUDE_RING_SEED=<n> its seed (its own by the world's).
--   LTHEORY_ALTITUDE_PORTRAIT=1 makes each height a distance from the ground under the site (a summit, with
--   PEAK), the camera a little above its level looking at it, LTHEORY_ALTITUDE_YAW=<degrees> round it.
-- Keys: numpad 8 / 2 raise / lower the camera tenfold.
local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CoreComponents          = require("Modules.Core.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local CelestialComponents     = require("Modules.CelestialObjects.Components")
local SpatialComponents       = require("Modules.Spatial.Components")
local StarLook                = require("Modules.CelestialObjects.StarLook")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local AsteroidFieldGenerator  = require("Modules.CelestialObjects.Managers.UniverseManager.AsteroidFieldGenerator")
local RuleEvaluator           = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext       = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local PlanetLook              = require("Modules.CelestialObjects.PlanetLook")
local MarketplaceSystem       = require("Modules.Economy.Systems.MarketplaceSystem")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local LensFlareSystem         = require("Modules.Rendering.Systems.LensFlareSystem")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
---@diagnostic disable-next-line: unused-local
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ffi                     = require("ffi")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local PlanetHeight            = require("Modules.CelestialObjects.PlanetHeight")
local PlanetTerrain           = require("Modules.CelestialObjects.PlanetTerrain")
local PlanetDrainage          = require("Modules.CelestialObjects.PlanetDrainage")
local TreeImages              = require("Modules.CelestialObjects.TreeImages")
local PlanetTerrainSystem     = require("Modules.CelestialObjects.Systems.PlanetTerrainSystem")
local Climate                 = require("Modules.CelestialObjects.Climate")
local PlanetSurfaceMaps       = require("Modules.CelestialObjects.PlanetSurfaceMaps")
local PlanetClimate           = require("Modules.CelestialObjects.PlanetClimate")
local ClimateMap              = require("Modules.CelestialObjects.ClimateMap")

---@class PlanetAltitudeTestbed: Application
local PlanetAltitudeTestbed = Subclass("PlanetAltitudeTestbed", Application)

local SKY_SEED = 20261128
local CAMERA_NAME = "PlanetAltitudeTestbed"
local AU_M = 1.496e11
-- The heights a tour shows (metres over the ground).
local HEIGHTS = { 300000, 10000, 1000, 100, 10, 2 }
if os.getenv("LTHEORY_ALTITUDE_HEIGHTS") then
    HEIGHTS = {}
    for m in os.getenv("LTHEORY_ALTITUDE_HEIGHTS"):gmatch("[^,]+") do HEIGHTS[#HEIGHTS + 1] = tonumber(m) end
end
local TOUR_FRAMES, TOUR_MAX_FRAMES = 30, 600
-- The frames a settled height is held for, their time measured, before its capture.
local TOUR_HOLD_FRAMES = 30
-- How far ahead the camera looks, in its heights: the ground from below it out toward the horizon; and
-- from a walker's height (below `WALK_M` metres), at `WALK_AHEAD_M` metres, nearly level.
local LOOK_AHEAD = 6
local WALK_M, WALK_AHEAD_M = 20, 60
-- The star: low over the horizon ahead and to the right (elevation about 8 degrees, or
-- LTHEORY_ALTITUDE_SUN's), so the relief casts long shadows toward the camera's left.
local STAR_DIR = Vec3f(0.55, 0.14, -0.82)
local sunElevation = tonumber(os.getenv("LTHEORY_ALTITUDE_SUN"))
if sunElevation then
    local e = math.rad(sunElevation)
    local flat = math.sqrt(0.55 * 0.55 + 0.82 * 0.82)
    STAR_DIR = Vec3f(0.55 / flat * math.cos(e), math.sin(e), -0.82 / flat * math.cos(e))
end
local sunTurn = math.rad(tonumber(os.getenv("LTHEORY_ALTITUDE_SUN_TURN")) or 0)
if sunTurn ~= 0 then
    local c, s = math.cos(sunTurn), math.sin(sunTurn)
    STAR_DIR = Vec3f(c * STAR_DIR.x - s * STAR_DIR.z, STAR_DIR.y, s * STAR_DIR.x + c * STAR_DIR.z)
end
-- The vertex the camera stands over: one of the icosahedron's own (include `Primitive.IcoSphere`). With
-- the terrain drawn, the height is over the terrain's ground there.
local GOLDEN = (1 + math.sqrt(5)) / 2
local SITE = Vec3f(0, GOLDEN, 1):normalize()
local siteEnv = os.getenv("LTHEORY_ALTITUDE_SITE")
if siteEnv then
    local x, y, z = siteEnv:match("([^,]+),([^,]+),([^,]+)")
    SITE = Vec3f(tonumber(x), tonumber(y), tonumber(z)):normalize()
end
local ALONG
local alongEnv = os.getenv("LTHEORY_ALTITUDE_ALONG")
if alongEnv then
    local x, y, z = alongEnv:match("([^,]+),([^,]+),([^,]+)")
    ALONG = Vec3f(tonumber(x), tonumber(y), tonumber(z)):normalize()
end
local HUD_FONT, HUD_FONT_SIZE, HUD_X, HUD_Y = 'Unageo-Medium', 12, 40, 40

---The planet's climate (`CelestialComponents.Climate`) as its generation would give it, from its body's rules
---(size, albedo, day, tilt, pressure, greenhouse), under the starlight that warms a world like Earth to 284 K:
---its climate map shades its ground (`PlanetClimate`): its snow, sea ice, deserts and plants.
local function climateOf(body, look, seed, planetType, context, air)
    local rng = RNG.Create(seed * 7919 + #planetType + 3)
    local function draw(key, default)
        local v = body[key] and RuleEvaluator.evaluate(rng, body[key], context, planetType .. "." .. key)
        if v == nil then return default end
        return v
    end
    local size, density = draw("size", 1), draw("density", 5500)
    local inputs = {
        flux = 1361 * (284 / 287) ^ 4, albedo = draw("albedo", 0.3), day = draw("day", 24),
        tilt = draw("tilt", 0), pressure = air and draw("pressure", 1) or 0,
        greenhouse = air and draw("greenhouse", 0.84) or 0, ocean = PlanetLook.water(look), year = 8766,
        eccentricity = 0, radius = size * 6.371e6, gravity = 9.81 * size * density / 5514, locked = false,
    }
    return CelestialComponents.Climate(inputs, Climate.solve(inputs))
end

function PlanetAltitudeTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    GameState.gen.nebulaBrightnessScale = tonumber(os.getenv("LTHEORY_ALTITUDE_NEBULA")) or 1.0
    self.skybox = Skybox.Create(SKY_SEED)

    self.planetType = os.getenv("LTHEORY_ALTITUDE_TYPE") or Enums.Gen.PlanetTypes.Rocky
    self.seed = tonumber(os.getenv("LTHEORY_ALTITUDE_SEED")) or 1
    self.radii = tonumber(os.getenv("LTHEORY_ALTITUDE_RADII")) or 1
    self.radius = ScaleConfig:earthRadiiToGameUnits(self.radii)
    self.metresPerUnit = 1 / ScaleConfig:toGameUnits(1, "planet")

    self.star = self:makeStar(os.getenv("LTHEORY_ALTITUDE_STAR") or Enums.Gen.StarTypes.G)

    local land = tonumber(os.getenv("LTHEORY_ALTITUDE_LAND"))
    if land then self:findLand(land) end
    if os.getenv("LTHEORY_ALTITUDE_SEA") == "1" then self:findLand(nil, 0.497) end
    if os.getenv("LTHEORY_ALTITUDE_PEAK") == "1" then self:findLand(nil, nil, true) end
    local river = tonumber(os.getenv("LTHEORY_ALTITUDE_RIVER"))
    if river then self:findRiver(river) end
    local lake = os.getenv("LTHEORY_ALTITUDE_LAKE")
    local cold = tonumber(os.getenv("LTHEORY_ALTITUDE_COLD"))
    local snow = tonumber(os.getenv("LTHEORY_ALTITUDE_SNOW"))
    if lake then self:findLake(lake, cold) elseif cold then self:findCold(cold) end
    if snow then self:findSnow(snow) end
    if os.getenv("LTHEORY_ALTITUDE_LAVA") == "1" then self:findLava() end
    local valley = os.getenv("LTHEORY_ALTITUDE_VALLEY")
    if valley == "1" or valley == "gorge" then self:findValley(valley == "gorge") end
    if os.getenv("LTHEORY_ALTITUDE_PLAIN") == "1" then self:findPlain() end
    self:placePlanet()
    -- The ground under the camera (game units over the sphere), as the terrain has it.
    self.ground = 0
    if os.getenv("LTHEORY_TERRAIN") ~= "0" then
        PlanetDrainage.prepare(self.look) -- its rivers' valleys, so the camera stands over the ground as carved
        local h = PlanetHeight.heightNow(self.look, SITE.x, SITE.y, SITE.z, 1e-8) or 0.5
        if (self.look.ocean or 0) > 0 then h = math.max(h, 0.5) end
        self.ground = (h - 0.5) * PlanetTerrain.reliefOf(self.look) * self.radius
    end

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

---The look `placePlanet` draws, from the same seed and context (its air aside).
function PlanetAltitudeTestbed:drawLook()
    local rng = RNG.Create(self.seed * 7919 + #self.planetType)
    local context = GenerationContext()
    context:set("planetType", self.planetType)
    context:set("temperature", 260)
    context:set("planetSize", self.radii)
    local look = PlanetLook.draw(rng, PlanetLook.body(nil, self.planetType).look or {}, context, self.planetType)
    look.earthRadii = self.radii
    return look
end

---Moves `SITE` over the world's deepest carved valley on a river (a channel's cell, outside lakes), or with
---`gorge` over the one whose walls climb the most over their run.
---@param gorge boolean
function PlanetAltitudeTestbed:findValley(gorge)
    local map = PlanetDrainage.prepare(self:drawLook())
    if not map then
        Log.Warn("PlanetAltitude: a %s world has no rivers", self.planetType)
        return
    end
    local channelArea = 8 * 4 * math.pi / map.count -- a channel: 8 cells' rain or more
    local radii = 0.012 * (self:drawLook().relief or 1) -- planet radii a unit of its heights
    local c, best = -1, 0
    for o = 0, map.ordered - 1 do
        local k = map.order[o]
        if map.lake[k] == 0 and map.area[k] >= channelArea and map.depth[k] > 0 then
            local score = map.depth[k]
            if gorge then score = score / map.halfWidth[k] end
            if score > best then c, best = k, score end
        end
    end
    if c < 0 then return end
    local grid = PlanetDrainage.grid(map.n)
    SITE = Vec3f(grid.x[c], grid.y[c], grid.z[c]):normalize()
    local r = map.receiver[c]
    ALONG = (Vec3f(grid.x[r], grid.y[r], grid.z[r]):normalize() - SITE):normalize()
    Log.Info("PlanetAltitude: over a valley %.0f m deep and %.0f m across (a river draining %.0f km2, on an Earth) "
        .. "(LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f LTHEORY_ALTITUDE_ALONG=%.6f,%.6f,%.6f)",
        map.depth[c] * radii * 6371000, 2 * map.halfWidth[c] * 6371000, map.area[c] * 6371 ^ 2,
        SITE.x, SITE.y, SITE.z, ALONG.x, ALONG.y, ALONG.z)
end

---The world's climate map, solved here and now, and what the site's air is at (C) this time of its year: at a cell, or
---the ground's own height at a direction.
---@return ClimateMapValues
---@return fun(k: integer, metres: number): number
function PlanetAltitudeTestbed:climateMap()
    local look, body = self:drawLook(), PlanetLook.body(nil, self.planetType)
    local context = GenerationContext()
    context:set("planetType", self.planetType)
    context:set("temperature", 260)
    context:set("planetSize", self.radii)
    local climate = climateOf(body, look, self.seed, self.planetType, context, body.atmosphere)
    local inputs, summary = climate:getInputs(), climate:getSummary()
    local n, patches = ClimateMap.N, {}
    for face = 1, 6 do
        patches[face] = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, 4 * n, math.pi / 8 / n)
    end
    local land, elevation = ClimateMap.landFrom(look, patches, n, inputs.radius)
    local map = ClimateMap.solve(inputs, summary, land, n, nil, elevation)
    return map, function(k, metres) return ClimateMap.at(map, k, 0) - 0.0065 * math.max(metres, 0) - 273.15 end
end

---Moves `SITE` to the wet land (the sea with LTHEORY_ALTITUDE_SEA=1; with LTHEORY_ALTITUDE_RAIN land about that wet)
---whose air is nearest `celsius` now.
---@param celsius number
function PlanetAltitudeTestbed:findCold(celsius)
    local map, airAt = self:climateMap()
    local look, atSea = self:drawLook(), os.getenv("LTHEORY_ALTITUDE_SEA") == "1"
    local grid = ClimateMap.grid(ClimateMap.N)
    local relief = ClimateMap.relief(look, self.radii * 6.371e6)
    local wet = tonumber(os.getenv("LTHEORY_ALTITUDE_RAIN"))
    -- How far a cell's rain is off what is asked for, in degrees: twice or half as much counts as 7.
    local function offRain(k) return wet and 10 * math.abs(math.log(math.max(map.rain[k], 1) / wet)) or 0 end
    local cells = {}
    for k = 1, grid.count do
        local fits = (wet or map.rain[k] > 400) and (atSea and map.land[k] < 0.02 or not atSea and map.land[k] > 0.97)
        if fits then
            local off = math.abs(airAt(k, atSea and 0 or map.elevation[k]) - celsius) + offRain(k)
            cells[#cells + 1] = { k = k, off = off }
        end
    end
    table.sort(cells, function(a, b) return a.off < b.off end)
    local best, bestOff, bestAt = nil, math.huge, 0
    for i = 1, math.min(#cells, 24) do
        local k = cells[i].k
        local h = PlanetHeight.heightNow(look, grid.x[k], grid.y[k], grid.z[k], 1e-6) or 0.5
        local at = airAt(k, (h - 0.5) * relief)
        local off = math.abs(at - celsius) + offRain(k)
        if (h > 0.5) ~= atSea and off < bestOff then
            best, bestOff, bestAt = k, off, at
        end
    end
    if not best then
        Log.Warn("PlanetAltitude: nowhere on this %s world is as warm as %.0f C", self.planetType, celsius)
        return
    end
    SITE = Vec3f(grid.x[best], grid.y[best], grid.z[best]):normalize()
    Log.Info("PlanetAltitude: at %.1f C, %.0f mm of rain and snow a year (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f)",
        bestAt, map.rain[best], SITE.x, SITE.y, SITE.z)
end

---How deep (m) the year's snow lies now where it is `air(phase)` C at each phase of the year and `rain` mm fall: as
---include/planet_climate's `snowPack` gives it.
---@param air fun(phase: number): number
---@param rain number
---@return number
local function snowDepth(air, rain)
    local water, gain = 0, 0
    for i = 0, 11 do
        local t = air(-(11.5 - i) / 12)
        local s = Math.Saturate((t + 5) / 12)
        local melt = 30.4 * 3 * 2.3 * math.log(1 + math.exp(math.min(t / 2.3, 40)))
        local change = rain / 12 * (1 - s * s * (3 - 2 * s)) - melt
        gain, water = gain + change, math.max(water + change, 0)
    end
    local s = Math.Saturate((air(0) + 8) / 11)
    return (water + 20 * math.max(gain, 0)) / (180 + 140 * s * s * (3 - 2 * s))
end

-- 32-bit words multiplied and added as shaders do.
local function word(a, b, c)
    return tonumber((ffi.cast('uint64_t', a) * b + c) % 0x100000000ULL)
end

---include/planet_detail's `gradNoise` at (x, y, z).
---@return number
local function gradNoise(x, y, z, salt)
    local ix, iy, iz = math.floor(x), math.floor(y), math.floor(z)
    local fx, fy, fz = x - ix, y - iy, z - iz
    local function fade(f) return f * f * f * (f * (f * 6 - 15) + 10) end
    local ux, uy, uz = fade(fx), fade(fy), fade(fz)
    local sum = 0
    for c = 0, 7 do
        local cx, cy, cz = c % 2, math.floor(c / 2) % 2, math.floor(c / 4)
        local a = word((ix + cx + salt) % 2 ^ 32, 1664525, 1013904223)
        local b = word((iy + cy + 7 * salt) % 2 ^ 32, 1664525, 1013904223)
        local d = word((iz + cz + 13 * salt) % 2 ^ 32, 1664525, 1013904223)
        a = word(b, d, a)
        b = word(d, a, b)
        d = word(a, b, d)
        a, b, d = bit.bxor(a, bit.rshift(a, 16)) % 2 ^ 32, bit.bxor(b, bit.rshift(b, 16)) % 2 ^ 32,
            bit.bxor(d, bit.rshift(d, 16)) % 2 ^ 32
        a = word(b, d, a)
        b = word(d, a, b)
        d = word(a, b, d)
        local s = 2 / 4294967295
        local n = (a * s - 1) * (fx - cx) + (b * s - 1) * (fy - cy) + (d * s - 1) * (fz - cz)
        sum = sum + n * (cx == 1 and ux or 1 - ux) * (cy == 1 and uy or 1 - uy) * (cz == 1 and uz or 1 - uz)
    end
    return 1.6 * sum
end

---The climate the ground at a unit direction reads (include/climate_place's `climatePlace`), between the map's cells as
---its cube's texels are: its mean, its seasons' harmonic and its rain. (Without the finest noise that moves the place,
---which frays an edge by some tens of kilometres.)
---@param map ClimateMapValues
---@return { mean: number[], re: number[], im: number[], rain: number[] } one cell's, for `ClimateMap.at(it, 1, phase)`
local function climateHere(map, x, y, z)
    local place = Vec3f(
        x + 0.03 * gradNoise(20 * x, 20 * y, 20 * z, 71), y + 0.03 * gradNoise(20 * x, 20 * y, 20 * z, 72),
        z + 0.03 * gradNoise(20 * x, 20 * y, 20 * z, 73)):normalize()
    local n = ClimateMap.N
    local face, u, v = PlanetHeight.faceOf(place.x, place.y, place.z)
    local i, j = u * n - 0.5, v * n - 0.5
    local i0, j0 = math.floor(i), math.floor(j)
    local here = { mean = { 0 }, re = { 0 }, im = { 0 }, rain = { 0 } }
    for c = 0, 3 do
        local ci, cj = i0 + c % 2, j0 + math.floor(c / 2)
        local w = (1 - math.abs(i - ci)) * (1 - math.abs(j - cj))
        local k = (face - 1) * n * n + Math.Clamp(cj, 0, n - 1) * n + Math.Clamp(ci, 0, n - 1) + 1
        for name, value in pairs(here) do value[1] = value[1] + w * map[name][k] end
    end
    return here
end

---Moves `SITE` to the wet land where the year's snow lies nearest `depth` metres deep now: a cell of the climate's map,
---or a place about its middle, whose own height makes it colder or warmer.
---@param depth number
function PlanetAltitudeTestbed:findSnow(depth)
    local map = self:climateMap()
    local look, grid = self:drawLook(), ClimateMap.grid(ClimateMap.N)
    local relief = ClimateMap.relief(look, self.radii * 6.371e6)
    local best, bestOff, bestDepth, bestAir, bestRain = nil, math.huge, 0, 0, 0
    -- How deep it lies at (x, y, z); kept when it and what lies on ground a little colder and warmer (as the ground's
    -- variation makes it: include/climate_place's `climateJitter`) are nearer `depth` than any before.
    local function try(x, y, z)
        local at = Vec3f(x, y, z):normalize()
        local h = PlanetHeight.heightNow(look, at.x, at.y, at.z, 1e-6) or 0.5
        local here = climateHere(map, at.x, at.y, at.z)
        local jitter = 0.7 * gradNoise(80 * at.x, 80 * at.y, 80 * at.z, 74)
        local function lies(more)
            return snowDepth(function(phase)
                return ClimateMap.at(here, 1, phase) - 0.0065 * math.max((h - 0.5) * relief, 0) - 273.15
                    + 1.5 * (jitter + more)
            end, here.rain[1])
        end
        local deep = lies(0)
        local off = math.max(math.abs(deep - depth), math.abs(lies(-0.3) - depth), math.abs(lies(0.3) - depth))
        if h > 0.5 and off < bestOff then
            best, bestOff, bestDepth, bestRain = at, off, deep, here.rain[1]
            bestAir = ClimateMap.at(here, 1, 0) - 0.0065 * math.max((h - 0.5) * relief, 0) - 273.15
        end
        return deep
    end
    for k = 1, grid.count do
        if map.rain[k] > 400 and map.land[k] > 0.97 and map.mean[k] < 290 then
            local x, y, z = grid.x[k], grid.y[k], grid.z[k]
            local lies = try(x, y, z)
            if lies > 0 and lies < 4 * depth + 1 then
                for i = 1, 24 do
                    local a, r = i * 2.4, 0.01 * math.sqrt(i / 24)
                    try(x + r * math.cos(a), y + r * math.sin(a), z + r * math.sin(1.7 * a))
                end
            end
        end
    end
    if not best then return end
    SITE = best
    Log.Info("PlanetAltitude: %.2f m of snow at %.1f C, %.0f mm a year (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f)",
        bestDepth, bestAir, bestRain, SITE.x, SITE.y, SITE.z)
end

---Moves `SITE` over a lake's shore: the lake's cell nearest one of its neighbours on land, looking toward its middle.
---@param which string its rank by size, "dry" for the largest closed one, "cold" for the one nearest `celsius`
---@param celsius number|nil
function PlanetAltitudeTestbed:findLake(which, celsius)
    local map = PlanetDrainage.prepare(self:drawLook())
    if not map then
        Log.Warn("PlanetAltitude: a %s world has no lakes", self.planetType)
        return
    end
    local grid, lakes = PlanetDrainage.grid(map.n), {}
    for i, l in ipairs(map.lakes) do
        if which ~= "dry" or l.closed then lakes[#lakes + 1] = { index = i, lake = l } end
    end
    -- (By its water: a closed lake's basin is far wider.)
    local function size(l) return l.lake.closed and l.lake.water or l.lake.cells end
    table.sort(lakes, function(a, b) return size(a) > size(b) end)
    if which == "cold" then
        local climate, airAt = self:climateMap()
        local off = {}
        for k = 0, map.count - 1 do
            local lake = map.lakes[map.lake[k]]
            if lake and not off[lake] then
                local cell = ClimateMap.cellOf(ClimateMap.N, grid.x[k], grid.y[k], grid.z[k])
                off[lake] = math.abs(airAt(cell, climate.elevation[cell]) - (celsius or -10))
                    + (size({ lake = lake }) < 4 and 1000 or 0)
            end
        end
        table.sort(lakes, function(a, b) return (off[a.lake] or 1e9) < (off[b.lake] or 1e9) end)
    end
    local chosen = lakes[tonumber(which) or 1]
    if not chosen then return end
    local middle, cells = Vec3f(0, 0, 0), {}
    for k = 0, map.count - 1 do
        if map.lake[k] == chosen.index then
            cells[#cells + 1] = k
            middle = middle + Vec3f(grid.x[k], grid.y[k], grid.z[k])
        end
    end
    middle = middle:normalize()
    -- The cell farthest from its middle, and that one's neighbour on land farther still: its shore lies between.
    local function far(k) return 1 - (grid.x[k] * middle.x + grid.y[k] * middle.y + grid.z[k] * middle.z) end
    table.sort(cells, function(a, b) return far(a) > far(b) end)
    local c, out = cells[1], cells[1]
    for t = 0, 7 do
        local m = grid.near[c * 8 + t]
        if m >= 0 and map.lake[m] ~= chosen.index and far(m) > far(out) then out = m end
    end
    local a = Vec3f(grid.x[c], grid.y[c], grid.z[c])
    local b = Vec3f(grid.x[out], grid.y[out], grid.z[out])
    SITE = (a * 0.55 + b * 0.45):normalize()
    ALONG = (middle - SITE):normalize()
    Log.Info("PlanetAltitude: by a %s lake of %d cells, one of %d (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f)",
        chosen.lake.closed and "closed" or "open", size(chosen), #map.lakes, SITE.x, SITE.y, SITE.z)
end

---Moves `SITE` to the shore of the world's broadest lava (its map's `w`: the distance to it, below 0 within it) and
---turns the camera toward its middle.
function PlanetAltitudeTestbed:findLava()
    local n = 256
    local cube = PlanetLook.bake(self:drawLook(), n)
    local deepest, middle, shores = 0, nil, {}
    for face = 1, 6 do
        local f = PlanetHeight.FACES[face]
        local right = f.up:cross(f.look):normalize()
        local map = Renderer:readSync(cube:faceMipView(face - 1, 0), 0, 0, n, n, TexFormat.RGBA32F)
        if map:isEmpty() then return end
        map:rewind()
        for k = 0, n * n - 1 do
            for _ = 1, 3 do map:readF32() end
            local w = map:readF32()
            if w < deepest or (w > 0 and w < 0.4) then
                local fx, fy = (k % n + 0.5) / n * 2 - 1, (math.floor(k / n) + 0.5) / n * 2 - 1
                local at = Vec3f(f.look.x + right.x * fx - f.up.x * fy, f.look.y + right.y * fx - f.up.y * fy,
                    f.look.z + right.z * fx - f.up.z * fy):normalize()
                if w < deepest then deepest, middle = w, at else shores[#shores + 1] = at end
            end
        end
    end
    if not middle then
        Log.Warn("PlanetAltitude: this %s world has no lava", self.planetType)
        return
    end
    table.sort(shores, function(a, b) return a:dot(middle) > b:dot(middle) end)
    if not shores[1] then return end
    -- The map's shore is a texel wide: on to where the ground sinks under a sea of it, and a little back.
    local look = self:drawLook()
    PlanetDrainage.prepare(look)
    local function heightAt(p) return PlanetHeight.heightNow(look, p.x, p.y, p.z, 1e-6) or 0.5 end
    local dry, molten = shores[1], middle
    if heightAt(dry) > 0.5 and heightAt(molten) < 0.5 then
        while dry:distance(molten) > 1e-4 do
            local half = (dry + molten):normalize()
            if heightAt(half) > 0.5 then dry = half else molten = half end
        end
    end
    SITE, ALONG = dry, (middle - dry):normalize()
    Log.Info("PlanetAltitude: by lava (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f LTHEORY_ALTITUDE_ALONG=%.6f,%.6f,%.6f)",
        SITE.x, SITE.y, SITE.z, ALONG.x, ALONG.y, ALONG.z)
end

---Moves `SITE` over the largest river's course where it carries `share` of the water at its mouth: up from its
---mouth, always up the larger branch, and on past any lake there.
---@param share number
function PlanetAltitudeTestbed:findRiver(share)
    local map = PlanetDrainage.prepare(self:drawLook())
    if not map then
        Log.Warn("PlanetAltitude: a %s world has no rivers", self.planetType)
        return
    end
    local mouth, most = -1, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        if map.lake[c] == 0 and map.flow[c] > most then mouth, most = c, map.flow[c] end
    end
    local c = mouth
    while c >= 0 and map.flow[c] > share * most do
        local up, upFlow = -1, 0
        for k = 0, map.count - 1 do
            if map.receiver[k] == c and map.flow[k] > upFlow then up, upFlow = k, map.flow[k] end
        end
        if up < 0 or upFlow < share * most then break end
        c = up
    end
    -- A lake holds its level, uncarved: on up its larger inflow to where the river runs again.
    while c >= 0 and map.lake[c] ~= 0 do
        local up, upFlow = -1, 0
        for k = 0, map.count - 1 do
            if map.receiver[k] == c and map.flow[k] > upFlow then up, upFlow = k, map.flow[k] end
        end
        if up < 0 then break end
        c = up
    end
    local grid = PlanetDrainage.grid(map.n)
    SITE = Vec3f(grid.x[c], grid.y[c], grid.z[c]):normalize()
    Log.Info("PlanetAltitude: over a river draining %.0f km2 (on an Earth), %.0f%% of its mouth's water, valley "
        .. "%.0f m deep (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f)", map.area[c] * 6371 ^ 2, 100 * map.flow[c] / most,
        map.depth[c] * 0.012 * (self:drawLook().relief or 1) * 6371000, SITE.x, SITE.y, SITE.z)
end

---Moves `SITE` to the nearest point round it whose height (`h`) is at least `minH` and at most `maxH` (the
---look's heights over a patch of its cube face), if there is any; with `highest`, to the patch's highest point.
---@param minH number|nil
---@param maxH number|nil
---@param highest boolean|nil
function PlanetAltitudeTestbed:findLand(minH, maxH, highest)
    minH, maxH = minH or -math.huge, maxH or math.huge
    local look = self:drawLook()
    local n, span = 64, tonumber(os.getenv("LTHEORY_ALTITUDE_SPAN")) or 0.2
    local face, u, v = PlanetHeight.faceOf(SITE.x, SITE.y, SITE.z)
    local rect = { x = u - 0.5 * span, y = v - 0.5 * span, w = span, h = span }
    local got = PlanetHeight.readNow(look, face, rect, n, 1e-6)
    if not got then return end
    local best, bestD
    for j = 0, n - 1 do
        for i = 0, n - 1 do
            local h = got.heights[j * n + i + 1]
            local d = highest and -(h or 0) or (i - n / 2) ^ 2 + (j - n / 2) ^ 2
            if h and h >= minH and h <= maxH and (not bestD or d < bestD) then best, bestD = { i, j }, d end
        end
    end
    if not best then
        Log.Warn("PlanetAltitude: no ground %.3f to %.3f high round the site", minH, maxH)
        return
    end
    local f = PlanetHeight.FACES[face]
    local right = f.up:cross(f.look):normalize()
    local fx = (rect.x + (best[1] + 0.5) / n * span) * 2 - 1
    local fy = (rect.y + (best[2] + 0.5) / n * span) * 2 - 1
    SITE = Vec3f(f.look.x + right.x * fx - f.up.x * fy, f.look.y + right.y * fx - f.up.y * fy,
        f.look.z + right.z * fx - f.up.z * fy):normalize()
    Log.Info("PlanetAltitude: standing on ground %.3f high", got.heights[best[2] * n + best[1] + 1])
end

---Moves `SITE` to the levelest dry ground round it: of the 24 levelest places of a grid 200 km wide, the one that rises
---least within 200 m.
function PlanetAltitudeTestbed:findPlain()
    local look = self:drawLook()
    local face, u, v = PlanetHeight.faceOf(SITE.x, SITE.y, SITE.z)
    local n, span, near, m = 48, 0.02 / self.radii, 4e-5 / self.radii, 12
    local rect = { x = u - 0.5 * span, y = v - 0.5 * span, w = span, h = span }
    local got = PlanetHeight.readNow(look, face, rect, n, 1e-5)
    if not got then return end
    local sea = (look.ocean or 0) > 0 and 0.5005 or 0
    -- No lake's floor: its water stands over it.
    local map = PlanetDrainage.prepare(look)
    local function underLake(pu, pv)
        if not map then return false end
        for k = 0, 8 do
            local i = math.floor(pu * map.n) + k % 3 - 1
            local j = math.floor(pv * map.n) + math.floor(k / 3) - 1
            local inside = i >= 0 and j >= 0 and i < map.n and j < map.n
            if inside and map.lake[(face - 1) * map.n * map.n + j * map.n + i] ~= 0 then return true end
        end
        return false
    end
    local places = {}
    for j = 1, n - 2 do
        for i = 1, n - 2 do
            local k = j * n + i + 1
            local h = got.heights
            local rise = math.abs(h[k + 1] - h[k - 1]) + math.abs(h[k + n] - h[k - n])
            local dry = h[k] > sea and not underLake(u + ((i + 0.5) / n - 0.5) * span, v + ((j + 0.5) / n - 0.5) * span)
            if dry then places[#places + 1] = { i = i, j = j, rise = rise } end
        end
    end
    table.sort(places, function(a, b) return a.rise < b.rise end)
    local best, bestRise
    for k = 1, math.min(24, #places) do
        local pu = u + ((places[k].i + 0.5) / n - 0.5) * span
        local pv = v + ((places[k].j + 0.5) / n - 0.5) * span
        rect = { x = pu - 0.5 * near, y = pv - 0.5 * near, w = near, h = near }
        local here = PlanetHeight.readNow(look, face, rect, m, 1e-7)
        if here then
            local lo, hi = math.huge, -math.huge
            for c = 1, m * m do lo, hi = math.min(lo, here.heights[c]), math.max(hi, here.heights[c]) end
            if lo > sea and (not best or hi - lo < bestRise) then best, bestRise = { pu, pv }, hi - lo end
        end
    end
    if not best then return end
    local f = PlanetHeight.FACES[face]
    local right = f.up:cross(f.look):normalize()
    local fx, fy = best[1] * 2 - 1, best[2] * 2 - 1
    SITE = Vec3f(f.look.x + right.x * fx - f.up.x * fy, f.look.y + right.y * fx - f.up.y * fy,
        f.look.z + right.z * fx - f.up.z * fy):normalize()
    Log.Info("PlanetAltitude: on a plain that rises %.1f m within 200 m (LTHEORY_ALTITUDE_SITE=%.6f,%.6f,%.6f)",
        bestRise * ClimateMap.relief(look, self.radii * 6.371e6), SITE.x, SITE.y, SITE.z)
end

---A star of `starType` along STAR_DIR, drawn by its type's rules, as far off as its light is an Earth's.
---@param starType string
---@return Entity
function PlanetAltitudeTestbed:makeStar(starType)
    local rng = RNG.Create(self.seed * 7919 + #starType)
    local body = StarLook.body(nil, starType)
    local context = GenerationContext()
    context:set("starType", starType)
    local function draw(key)
        return body[key] and RuleEvaluator.evaluate(rng, body[key], context, starType .. "." .. key)
    end
    local kelvin, radius = draw("temperature") or 5772, draw("radius") or 1
    local luminosity = draw("luminosity") or StarLook.luminosity(radius, kelvin)
    local star = CelestialEntities.Star(SKY_SEED)
    star:add(CoreComponents.Type(starType))
    star:add(CelestialComponents.Temperature(kelvin))
    star:add(CelestialComponents.Luminosity(luminosity))
    star:add(CelestialComponents.Gen.Star(StarLook.draw(rng, body.look or {}, context, kelvin, starType)))
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:solarRadiiToGameUnits(radius))
    local d = ScaleConfig:toGameUnits(math.sqrt(luminosity) * AU_M, "starSystem")
    transform:setPos(Position(STAR_DIR.x * d, STAR_DIR.y * d, STAR_DIR.z * d))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    Log.Info("PlanetAltitude: %s star, %d K, %.2f solar radii, %.3f AU off", starType, kelvin, radius,
        math.sqrt(luminosity))
    return star
end

---A ring of `class` (`RingOptics`) round `planet`, tilted so that its shadow falls on the site (its top, where +y
---points): the star's ray to the site crosses the ring's plane at `at` of its breadth.
---@param planet Entity
---@param class string
---@param at number
---@param seed integer
function PlanetAltitudeTestbed:addRing(planet, class, at, seed)
    -- Its radii are `SolarSystemVisualizer`'s, drawn from its seed.
    local orbit, breadth = 2.0 + RNG.Create(seed + 777):getUniform() * 3.0, 0.25
    local d = orbit * (1 + breadth * (at - 0.5)) -- planet radii from the planet's middle to where the ray crosses
    local climb = STAR_DIR.y
    local s = math.sqrt(climb * climb + d * d - 1) - climb -- and as far from the site along the ray
    -- The plane's normal is +y turned about +x: (0, cos, sin); the crossing lies in the plane.
    local tilt = math.deg(math.atan(-(1 + s * climb) / (s * STAR_DIR.z)))

    local context = GenerationContext()
    context:set("planetType", self.planetType)
    local icy = Enums.Gen.AsteroidRingTypes.Icy
    local _, depth, albedo, thickness = AsteroidFieldGenerator.ringOptics(RNG.Create(seed), nil, context, icy, class)
    local ring = CelestialEntities.AsteroidRing(seed)
    ring:get(PhysicsComponents.Transform):setPos(Position(0, -self.radius, 0))
    ring:add(CoreComponents.Type(icy))
    ring:add(CelestialComponents.Density(0.1))
    ring:add(SpatialComponents.Width(orbit * breadth * self.radius))
    ring:add(SpatialComponents.Inclination(tilt))
    ring:add(CelestialComponents.RingOptics(class, depth, albedo))
    ring:add(CelestialComponents.Thickness(thickness))
    Registry:attachEntity(planet, ring)
    Log.Info("PlanetAltitude: a %s ring, %.2f deep, %.2f radii out, tilted %.1f degrees", class, depth, orbit, tilt)
end

---The planet, turned so its vertex `SITE` points up (+y) (and `ALONG`, if set, ahead) and placed so that vertex
---is the origin.
function PlanetAltitudeTestbed:placePlanet()
    local rng = RNG.Create(self.seed * 7919 + #self.planetType)
    local body = PlanetLook.body(nil, self.planetType)
    local context = GenerationContext()
    context:set("planetType", self.planetType)
    context:set("temperature", 260)
    context:set("planetSize", self.radii)
    local look = PlanetLook.draw(rng, body.look or {}, context, self.planetType)
    look.earthRadii = self.radii
    local air = body.atmosphere
        and RuleEvaluator.evaluate(rng, body.atmosphere, context, self.planetType .. ".atmosphere")
    if not air and os.getenv("LTHEORY_ALTITUDE_AIR") ~= "1" then PlanetLook.withoutAir(look) end
    Log.Info("PlanetAltitude: air %.2f, haze %.2f, clouds %.2f", look.air, look.haze, look.clouds)
    -- As dense as an Earth, so its gravity goes by its size.
    local radii = self.radius / ScaleConfig:earthRadiiToGameUnits(1)
    PlanetLook.setAir(look, radii, radii, 260)
    -- LTHEORY_ALTITUDE_DAYS: the weather runs on this clock.
    MarketplaceSystem.time = (tonumber(os.getenv("LTHEORY_ALTITUDE_DAYS")) or 0) * 86400
    -- LTHEORY_ALTITUDE_WEATHER=rain|dust|mist: that weather nearly everywhere; snow: rain over a frozen world.
    local weather = os.getenv("LTHEORY_ALTITUDE_WEATHER")
    if weather == "rain" or weather == "snow" then look.clouds, look.rainy = 1, 50 end
    if weather == "dust" then look.dusty = 50 end
    if weather == "mist" then look.misty = 50 end
    if weather == "clear" then look.clouds, look.rainy, look.dusty, look.misty = 0, 0, 0, 0 end
    if os.getenv("LTHEORY_ALTITUDE_CLOUDS") then look.clouds = tonumber(os.getenv("LTHEORY_ALTITUDE_CLOUDS")) end
    self.look = look

    local entity = CelestialEntities.Planet(self.seed)
    entity:add(CoreComponents.Type(self.planetType))
    entity:add(CelestialComponents.Gen.Planet(look))
    if look.style == PlanetLook.Styles.Terrain and os.getenv("LTHEORY_ALTITUDE_CLIMATE") ~= "0" then
        entity:add(climateOf(body, look, self.seed, self.planetType, context, air))
    end
    local t = entity:get(PhysicsComponents.Transform)
    local centre, turn = Position(0, -self.radius, 0), Quat.FromRotateTo(SITE, Vec3f(0, 1, 0))
    if ALONG then
        -- Then about the vertical, so `ALONG` runs ahead (-z), where the camera looks.
        local d = turn:mulV(ALONG)
        turn = Quat.FromAxisAngle(Vec3f(0, 1, 0), math.atan2(d.x, -d.z)) * turn
        d = turn:mulV(ALONG)
        Log.Info("PlanetAltitude: looking along %.3f,%.3f,%.3f", d.x, d.y, d.z)
    end
    t:setPos(centre)
    t:setRot(turn)
    t:setScale(self.radius)
    local ringClass = os.getenv("LTHEORY_ALTITUDE_RING")
    if ringClass then
        self:addRing(entity, ringClass, tonumber(os.getenv("LTHEORY_ALTITUDE_RING_AT")) or 0.4,
            tonumber(os.getenv("LTHEORY_ALTITUDE_RING_SEED")) or self.seed + 1)
    end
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

---Holds the camera `metres` over the ground, looking out `LOOK_AHEAD` heights ahead along -z; in a
---portrait (LTHEORY_ALTITUDE_PORTRAIT=1), `metres` from the ground under the site (a summit, with
---LTHEORY_ALTITUDE_PEAK), a little above its level, looking at it from LTHEORY_ALTITUDE_YAW degrees round.
function PlanetAltitudeTestbed:setHeight(metres)
    self.height = metres
    if os.getenv("LTHEORY_ALTITUDE_PORTRAIT") == "1" then
        local d = metres / self.metresPerUnit
        self.focus:get(PhysicsComponents.Transform):setPos(Position(0, self.ground or 0, 0))
        self.camera:setAngles(math.rad(tonumber(os.getenv("LTHEORY_ALTITUDE_YAW")) or 0), math.atan2(0.12, 1))
        self.camera:setDistances({ distance = d, minDistance = 1e-5, maxDistance = 1e6, zoomRatio = 0.15 })
        return
    end
    local h = metres / self.metresPerUnit
    local ahead = metres < WALK_M and WALK_AHEAD_M / self.metresPerUnit or h * LOOK_AHEAD
    -- From far off, still at the planet: no farther round it than this share of its radius.
    ahead = math.min(ahead, 0.6 * self.radius)
    local ground = self.ground or 0
    -- The ground ahead falls away with the planet's curve.
    local drop = self.radius - math.sqrt(math.max(self.radius * self.radius - ahead * ahead, 0))
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, ground - drop, -ahead))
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
    local terrain = PlanetTerrainSystem:terrainOf(self.planet)
    local stats = terrain and PlanetTerrainSystem:isShowing(self.planet)
        and string.format("terrain: %d patches, %d tiles, %d made, %d wanted, LOD %.2f", terrain.stats.drawn,
            terrain.stats.used, terrain.stats.made, terrain.stats.wanted, terrain.lodScale)
        or "far body"
    if self.tourDir and self.tourFrame % 20 == 1 then
        local now = TimeStamp.Now()
        local ms = self.lastStamp and self.lastStamp:getDifference(now) * 1000 / 20 or 0
        self.lastStamp = now
        Log.Info("PlanetAltitude: %s m, frame %d (%.1f ms a frame): %s", self.height, self.tourFrame, ms, stats)
        if self.tourFrame == 21 and Renderer:statsGpuAvailable() then
            local passes = {}
            for i = 0, math.min(5, Renderer:statsGpuPassCount()) - 1 do
                passes[#passes + 1] = string.format("%s %.1f", ffi.string(Renderer:statsGpuPassLabel(i)),
                    tonumber(Renderer:statsGpuPassSmoothUs(i)) / 1000)
            end
            Log.Info("  GPU %.1f ms busy: %s", tonumber(Renderer:statsGpuBusyUs()) / 1000, table.concat(passes, ", "))
        end
    end
    self:immediateUI(function()
        if os.getenv("LTHEORY_ALTITUDE_FLARE") == "1" then
            LensFlareSystem:drawStar(self.star, { { entity = self.planet } })
        end
        DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y, 40, 20, 0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        DrawEx.TextAdditive(HUD_FONT, stats, HUD_FONT_SIZE, HUD_X, HUD_Y + 22, 40, 20, 0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
    end)
end

---@param data EventData
function PlanetAltitudeTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tourDir then return end
    self.tourFrame = self.tourFrame + 1
    -- Once the terrain has every tile it wants (and its morphs have settled), its grass made, its climate map
    -- and the trees' pictures come and its full surface map drawn, or after a while regardless.
    local terrain = PlanetTerrainSystem:terrainOf(self.planet)
    local settled = not PlanetClimate.busy() and not select(2, PlanetSurfaceMaps.state())
        and (not terrain or (terrain.stats.wanted == 0 and terrain.stats.made == 0 and terrain.stats.grass == 0))
        and (not terrain or not terrain.trees.wanted or TreeImages.ready())
    if self.tourFrame < TOUR_FRAMES or (not settled and self.tourFrame < TOUR_MAX_FRAMES) then return end
    -- Settled: held still a while, the frames' time measured (the terrain's steady cost), then captured.
    if not self.holdStamp then
        self.holdStamp, self.holdFrames = TimeStamp.Now(), 0
        if terrain then
            for k in pairs(terrain.cpu) do terrain.cpu[k] = 0 end
        end
        return
    end
    self.holdFrames = self.holdFrames + 1
    if self.holdFrames < TOUR_HOLD_FRAMES then return end
    Log.Info("PlanetAltitude: %s m settled: %.1f ms a frame over %d frames, %d patches", self.height,
        self.holdStamp:getDifference(TimeStamp.Now()) * 1000 / self.holdFrames, self.holdFrames,
        terrain and terrain.stats.drawn or 0)
    if terrain then
        local cpu, n = terrain.cpu, self.holdFrames
        Log.Info("PlanetAltitude: %s m terrain CPU a frame: walk %.2f ms, generate %.2f, draw %.2f, shadow %.2f "
            .. "(%.0f shadow draws, %.0fk quads)", self.height, cpu.update / n, cpu.generate / n, cpu.draw / n,
            cpu.shadow / n, cpu.shadowDraws / n, cpu.shadowQuads / n / 1000)
    end
    if Renderer:statsGpuAvailable() then
        Log.Info("PlanetAltitude: %s m GPU %.1f ms busy, %.1f ms first pass to last: %s", self.height,
            tonumber(Renderer:statsGpuBusyUs()) / 1000, tonumber(Renderer:statsGpuTotalUs()) / 1000,
            ffi.string(Renderer:statsGpuSummary(32)))
    end
    self.holdStamp = nil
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
