-- Fog scenes testbed: fixed views of what the space fog has to get right, in the default
-- scenario's star system, for before/after captures of the fog and its frame time. The HUD is
-- hidden. One shot per run:
--
--   LTHEORY_FOG_SHOT=haze          (default) a planet far off through the global haze, from its
--                                  lit side (run with LTHEORY_NO_CLOUDS=1 LTHEORY_NO_WEATHER=1 for
--                                  the haze alone)
--   LTHEORY_FOG_SHOT=cloud-inside  from inside a planet's nebula cloud, looking at the planet
--   LTHEORY_FOG_SHOT=cloud-behind  the planet seen through its cloud (the cloud between the eye
--                                  and the planet)
--   LTHEORY_FOG_SHOT=cloud-front   the planet in front of its cloud
--   LTHEORY_FOG_SHOT=cloud         a dust cloud whole, from the star's side of it (LTHEORY_FOG_YAW turns
--                                  the view round it: 90 from the side, 170 nearly toward the star;
--                                  LTHEORY_FOG_DIST: how far off, in its reach, default 1.7;
--                                  LTHEORY_FOG_KIND=trojan|wake|collision: the first of that kind)
--   LTHEORY_FOG_SHOT=rings         a ringed planet across its ring, through the haze
--   LTHEORY_FOG_SHOT=belt          the player's ship over the system's widest belt (the star's), at
--                                  its mid radius, looking along it and down onto it
--                                  (LTHEORY_FOG_BAND_AT: the height over its plane, in the band's half
--                                  widths, 0 inside it; default 3)
--   LTHEORY_FOG_SHOT=storm-out     the player's ship outside the nearest ion storm, facing it
--   LTHEORY_FOG_SHOT=storm-in      the player's ship inside it (LTHEORY_JUMP_STORM_AT sets either
--                                  distance, in storm radii; LTHEORY_FOG_STORM_RADIUS=<units> resizes
--                                  the storm, e.g. past the fog grid's far end as in a large system;
--                                  LTHEORY_FOG_STORM_SEED=<n> makes it another storm;
--                                  LTHEORY_FOG_STRIKE=<frame> and LTHEORY_FOG_SPARK=<frame> set off a
--                                  strike, or a small discharge near the ship, at that frame and none
--                                  before; LTHEORY_FOG_DIST: the camera's distance from the ship,
--                                  default 4; LTHEORY_FOG_SHIELD=0 takes the ship's shield down)
--
--   LTHEORY_FOG_SCENARIO=<name>    the star system (default SinglePlanetWithBelt; a star's belt, with
--                                  its collisions' trails, needs e.g. StandardSolarSystem)
--   LTHEORY_FOG_PLANET=<n>         the planet (1 first) of the planet shots; default: the first one
--                                  with what the shot needs (a cloud, a ring)
--   LTHEORY_FOG_DIST=<k>           the camera's distance, in the planet's radii (haze, rings)
--   LTHEORY_FOG_YAW=<deg>          turn the view round the planet by this much
--   LTHEORY_FOG_SPIN=<deg>         keep turning it by this much per frame from frame 120 (the
--                                  camera moving: frame N matches a still shot at YAW + (N-120) SPIN)
--
-- The frame time and the GPU time of the frame are logged every 120 frames (`[FogScenes] gpu`),
-- averaged, with the fog's passes (Apple GPUs time passes that overlap, so only the frame's
-- figures add up):
--   LTHEORY_CAPTURE=shot.png LTHEORY_CAPTURE_FRAME=400 LTHEORY_FOG_SHOT=cloud-behind \
--       ./bin/ltr Testbeds/FogScenes

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CoreComponents      = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local NebulaCloudSystem   = require('Modules.CelestialObjects.Systems.NebulaCloudSystem')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

---@class FogScenesTestbed: LimitTheoryRedux
local FogScenes = Subclass("FogScenesTestbed", Game)

local SHOT = os.getenv('LTHEORY_FOG_SHOT') or 'haze'
local PLANET = tonumber(os.getenv('LTHEORY_FOG_PLANET'))
local DIST = tonumber(os.getenv('LTHEORY_FOG_DIST'))
local YAW = math.rad(tonumber(os.getenv('LTHEORY_FOG_YAW')) or 0)
local SPIN = math.rad(tonumber(os.getenv('LTHEORY_FOG_SPIN')) or 0)
local SPIN_FROM = 120
local STRIKE = tonumber(os.getenv('LTHEORY_FOG_STRIKE'))
local SPARK = tonumber(os.getenv('LTHEORY_FOG_SPARK'))
-- The orbit angles a planet shot set (for the spin)
local orbit = nil
-- Frames over which the GPU times are averaged and logged.
local GPU_LOG_FRAMES = 120

local base = Scenarios.find(os.getenv('LTHEORY_FOG_SCENARIO') or "SinglePlanetWithBelt")
local scenario = {}
for key, value in pairs(base) do scenario[key] = value end
scenario.name = "Fog Scenes Testbed"
scenario.economyDensity = 1

local function posOf(entity)
    return entity:get(PhysicsComponents.Transform):getPos()
end

local function radiusOf(entity)
    return entity:get(PhysicsComponents.Transform):getScale()
end

---The orbit camera on `target`, `dist` from it in the direction (dx, dy, dz) (unit).
local function view(game, target, dx, dy, dz, dist)
    local distances = game:orbitDistances(radiusOf(target))
    distances.distance = dist
    distances.minDistance = math.min(distances.minDistance, dist)
    distances.maxDistance = math.max(distances.maxDistance, dist)
    game:setOrbitFocus(target, distances)
    local c, s = math.cos(YAW), math.sin(YAW)
    dx, dz = c * dx + s * dz, -s * dx + c * dz
    orbit = { yaw = math.atan2(dx, dz), pitch = math.asin(math.max(-1, math.min(1, dy))) }
    game.player:setOrbitAngles(orbit.yaw, orbit.pitch)
end

---The first cloud of the chosen planet (or of any planet), with its planet.
local function findCloud(game)
    for i, planet in ipairs(game.planets) do
        if not PLANET or PLANET == i then
            for _, c in pairs(NebulaCloudSystem.clouds or {}) do
                if c.planetId == planet.id and c.entity:isValid() then return c.entity, planet, i end
            end
        end
    end
end

---The first ringed planet (or the chosen one).
local function findRing(game)
    for entity, _ in Registry:view(CelestialComponents.AsteroidRing) do
        local parent = entity:get(CoreComponents.Parent)
        local planet = parent and parent:getParent()
        for i, p in ipairs(game.planets) do
            if p == planet and (not PLANET or PLANET == i) then return planet, entity, i end
        end
    end
end

---A dust cloud whole, seen from the star's side of it.
local function wholeCloudShot(game)
    local kind = os.getenv('LTHEORY_FOG_KIND')
    local ids = {}
    for id, c in pairs(NebulaCloudSystem.clouds or {}) do
        if c.entity:isValid() and (not kind or c.kind == kind) then ids[#ids + 1] = id end
    end
    table.sort(ids)
    local star
    for entity in Registry:view(CelestialComponents.Star) do star = star or entity end
    if not ids[1] or not star then
        Log.Warn("[FogScenes] no %s cloud in this system", kind or "dust")
        return true
    end
    local cloud = NebulaCloudSystem.clouds[ids[1]].entity
    local s, c = posOf(star), posOf(cloud)
    local dx, dy, dz = s.x - c.x, s.y - c.y, s.z - c.z
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    local reach = cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius()
    -- A little above the plane it lies in, so its breadth shows
    view(game, cloud, dx / l * 0.95, 0.312, dz / l * 0.95, (DIST or 1.7) * reach)
    Log.Info("[FogScenes] cloud: %s %d of %d, reach %.0f, %.0f from the star", kind or "any", ids[1], #ids, reach, l)
    return true
end

local function cloudShot(game)
    local cloud, planet, index = findCloud(game)
    if not cloud then
        Log.Warn("[FogScenes] no planet with a cloud in this system")
        return true
    end
    local p, c = posOf(planet), posOf(cloud)
    local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    dx, dy, dz = dx / l, dy / l, dz / l
    local R = radiusOf(planet)
    local size = cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius()
    if SHOT == 'cloud-inside' then
        -- At the cloud's centre, looking back at the planet.
        view(game, planet, dx, dy, dz, l)
    elseif SHOT == 'cloud-behind' then
        -- Beyond the cloud: the planet behind it.
        view(game, planet, dx, dy, dz, l + size * 1.3)
    else
        -- On the far side of the planet from the cloud: the cloud behind the planet.
        view(game, planet, -dx, -dy, -dz, DIST and DIST * R or 4 * R)
    end
    Log.Info("[FogScenes] %s: planet %d (radius %.0f), cloud %.0f from it, radius %.0f", SHOT, index, R, l, size)
    return true
end

local function hazeShot(game)
    local planet = game.planets[PLANET or 1]
    if not planet then return true end
    local R = radiusOf(planet)
    -- From the lit side, a little above: the haze's glow is toward the star.
    local sun = CameraManager:getStarDir()
    local x, z = sun.x, sun.z
    local l = math.max(1e-6, math.sqrt(x * x + z * z))
    local c, s = math.cos(0.6), math.sin(0.6)
    x, z = (c * x + s * z) / l, (-s * x + c * z) / l
    view(game, planet, x * 0.96, 0.28, z * 0.96, (DIST or 12) * R)
    Log.Info("[FogScenes] haze: planet %d (radius %.0f) from %.0f", PLANET or 1, R, (DIST or 12) * R)
    return true
end

local function ringShot(game)
    local planet, _, index = findRing(game)
    if not planet then
        Log.Warn("[FogScenes] no ringed planet in this system")
        return true
    end
    local R = radiusOf(planet)
    local sun = CameraManager:getStarDir()
    view(game, planet, -sun.x * 0.9, 0.3, -sun.z * 0.9, (DIST or 9) * R)
    Log.Info("[FogScenes] rings: planet %d (radius %.0f)", index, R)
    return true
end

---The player's ship `at` storm radii from the nearest storm's centre, facing it, the camera
---behind it (as Testbeds/JumpDrive's storm shot).
local function stormShot(game)
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    local best, bestD = nil, math.huge
    for _, s in ipairs(WeatherSystem:getStorms()) do
        local d = math.sqrt((s.x - p.x) ^ 2 + (s.y - p.y) ^ 2 + (s.z - p.z) ^ 2)
        if d < bestD then best, bestD = s, d end
    end
    if not best then return false end
    -- A storm's size as a large system's would have it (a storm past the fog grid's far end)
    best.storm.radius = tonumber(os.getenv('LTHEORY_FOG_STORM_RADIUS')) or best.storm.radius
    -- Full grown, and with nothing going off but what the shot asks for
    best.storm.age = math.max(best.storm.age, Config.game.weather.rampS)
    best.storm.nextStrike, WeatherSystem.nextSpark = math.huge, math.huge
    local seed = tonumber(os.getenv('LTHEORY_FOG_STORM_SEED'))
    if seed then
        best.storm.seed, best.shape = seed, require('Modules.Weather.Managers.StormShape').roll(seed)
        best.discharge, best.planned = nil, nil
    end
    game.scenarioData.storm = best
    local at = tonumber(os.getenv('LTHEORY_JUMP_STORM_AT')) or (SHOT == 'storm-in' and 0.45 or 2)
    local planet = game.planets and game.planets[1]
    local from = planet and posOf(planet) or p
    local dx, dy, dz = best.x - from.x, best.y - from.y, best.z - from.z
    local l = math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
    local r = best.storm.radius * at
    body:setPos(Position(best.x + dx / l * r, best.y + dy / l * r, best.z + dz / l * r))
    body:setRot(Quat.FromLook(Vec3f(-dx / l, -dy / l, -dz / l), Vec3f(0, 1, 0)))
    local radius = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
    local distances = game:orbitDistances(radius)
    distances.distance = distances.distance * (DIST or 4)
    game:setOrbitFocus(game.playerShip, distances)
    local defense = game.playerShip:get(ConstructComponents.Defense)
    if os.getenv('LTHEORY_FOG_SHIELD') == '0' then
        defense:setShieldRegen(0)
        defense:setCurrentShield(0)
    else
        -- Whether or not the ship has a generator fitted
        defense:setMaxShield(math.max(defense:getMaxShield(), 100))
        defense:setCurrentShield(defense:getMaxShield())
    end
    game.player:setOrbitAngles(math.atan2(dx, dz), math.asin(math.max(-1, math.min(1, dy / l))) + 0.15)
    Log.Info("[FogScenes] %s: %.0f from a storm of radius %.0f", SHOT, r, best.storm.radius)
    return true
end

---The player's ship over the widest belt (LTHEORY_FOG_BAND_AT half widths above its plane, at its
---mid radius), looking along the belt and down onto it, the camera behind it.
local function beltShot(game)
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local band
    for _, b in ipairs(AsteroidFieldSystem:dustBands(body:getPos(), 64)) do
        if not band or b.radius > band.radius then band = b end
    end
    if not band then
        Log.Warn("[FogScenes] no belt in this system")
        return true
    end
    local p = body:getPos()
    local ox, oy, oz = p.x + band.x, p.y + band.y, p.z + band.z
    -- A point on the band's mid circle: along x in its plane (its normal is +y tilted about +x)
    local at = tonumber(os.getenv('LTHEORY_FOG_BAND_AT')) or 3
    local h = at * band.halfWidth
    local x, y, z = ox + band.radius + band.nx * h, oy + band.ny * h, oz + band.nz * h
    body:setPos(Position(x, y, z))
    -- Along the belt (its tangent there is the plane's normal cross x), tipped down toward the plane
    local tx, ty, tz = 0, -band.nz, band.ny
    local down = at > 0 and 0.35 or 0
    local fx, fy, fz = tx - band.nx * down, ty - band.ny * down, tz - band.nz * down
    local fl = math.sqrt(fx * fx + fy * fy + fz * fz)
    fx, fy, fz = fx / fl, fy / fl, fz / fl
    body:setRot(Quat.FromLook(Vec3f(fx, fy, fz), Vec3f(band.nx, band.ny, band.nz)))
    local radius = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
    local distances = game:orbitDistances(radius)
    distances.distance = distances.distance * 4
    game:setOrbitFocus(game.playerShip, distances)
    -- The orbit angles say where the camera is from the ship: behind it
    game.player:setOrbitAngles(math.atan2(-fx, -fz), math.asin(math.max(-1, math.min(1, -fy))))
    Log.Info("[FogScenes] belt: radius %.0f, half width %.0f, %.1f half widths over its plane",
        band.radius, band.halfWidth, at)
    return true
end

local SHOTS = {
    ['haze'] = hazeShot,
    ['cloud'] = wholeCloudShot,
    ['cloud-inside'] = cloudShot,
    ['cloud-behind'] = cloudShot,
    ['cloud-front'] = cloudShot,
    ['rings'] = ringShot,
    ['belt'] = beltShot,
    ['storm-out'] = stormShot,
    ['storm-in'] = stormShot,
}

scenario.setup = function(game)
    if base.setup then base.setup(game) end
    local data = game.scenarioData
    data.frames, data.gpu, data.passes = 0, 0, {}
    game.hudHidden = true
end

---Adds this frame's GPU times; every GPU_LOG_FRAMES frames logs their averages.
local function sampleGpu(data)
    -- Wall-clock time between frames (captures step the simulation by a fixed dt)
    local now = TimeStamp.Now()
    if data.last then data.dt = (data.dt or 0) + data.last:getDifference(now) end
    data.last = now
    if not Renderer:statsGpuAvailable() then return end
    data.gpu = data.gpu + tonumber(Renderer:statsGpuTotalUs())
    for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
        local label = ffi.string(Renderer:statsGpuPassLabel(i))
        data.passes[label] = (data.passes[label] or 0) + tonumber(Renderer:statsGpuPassUs(i))
    end
    if data.frames % GPU_LOG_FRAMES == 0 then
        local parts = {}
        for label, us in pairs(data.passes) do
            if label:find('[Ff]og') or label:find('Storm') or label:find('composite') then
                parts[#parts + 1] = string.format("%s %.2f", label, us / GPU_LOG_FRAMES / 1000)
            end
        end
        table.sort(parts)
        Log.Info("[FogScenes] gpu frames %d-%d: frame %.2f ms, gpu %.2f ms; %s", data.frames - GPU_LOG_FRAMES + 1,
            data.frames, data.dt / GPU_LOG_FRAMES * 1000, data.gpu / GPU_LOG_FRAMES / 1000, table.concat(parts, ", "))
        data.gpu, data.passes, data.dt = 0, {}, 0
    end
end

---Logs the fog grid's froxels along the view ray through screen uv (u, v): per slice the media
---(light/fog_fill) and the fog accumulated up to it (light/fog_integrate). LTHEORY_FOG_PROBE=u,v.
local function probe(u, v)
    local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
    local atlases = RenderCoreSystem.fogAtlas
    if not atlases then return end
    local function read(tex, pf, n)
        local size = tex:getSize()
        local bytes = tex:getDataBytes(pf, DataFormat.Float)
        return function(x, y)
            bytes:setCursor(((y * size.x) + x) * n * 4)
            local out = {}
            for i = 1, n do out[i] = bytes:readF32() end
            return out
        end
    end
    local cur = atlases.frame % 2 + 1 -- the pair's atlas filled this frame
    local media, haze = read(atlases.media[cur], PixelFormat.RGBA, 4), read(atlases.haze[cur], PixelFormat.RGBA, 4)
    local fog, sky = read(atlases.fog, PixelFormat.RGBA, 4), read(atlases.sky, PixelFormat.RG, 2)
    local cx, cy = math.floor(u * atlases.x), math.floor(v * atlases.y)
    for k = 0, 63 do
        local x, y = (k % 8) * atlases.x + cx, math.floor(k / 8) * atlases.y + cy
        local m, h, f, s = media(x, y), haze(x, y), fog(x, y), sky(x, y)
        Log.Info("[FogScenes] probe %2d: E %.2e %.2e %.2e sigma %.2e | haze %.2e glow %.2e amb %.2e | S %.3f %.3f %.3f T %.3f | A %.3f Tc %.3f",
            k, m[1], m[2], m[3], m[4], h[1], h[2], h[3], f[1], f[2], f[3], f[4], s[1], s[2])
    end
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if not data.placed then
        data.placed = (SHOTS[SHOT] or hazeShot)(game)
    end
    if data.storm and data.frames == STRIKE then data.storm.storm.nextStrike = 0 end
    if data.storm and data.frames == SPARK then WeatherSystem.nextSpark = 0 end
    sampleGpu(data)
    if SPIN ~= 0 and orbit and data.frames > SPIN_FROM then
        game.player:setOrbitAngles(orbit.yaw + (data.frames - SPIN_FROM) * SPIN, orbit.pitch)
    end
    local u, v = (os.getenv('LTHEORY_FOG_PROBE') or ''):match('^([%d.]+),([%d.]+)$')
    if u and data.frames == 150 then probe(tonumber(u), tonumber(v)) end
end

scenario.overlayLines = function(game)
    return { "Fog Scenes Testbed: " .. SHOT }
end

FogScenes.autostartScenario = scenario
FogScenes.autostartSeed = tonumber(os.getenv('LTHEORY_JUMP_SEED')) or 1

return FogScenes
