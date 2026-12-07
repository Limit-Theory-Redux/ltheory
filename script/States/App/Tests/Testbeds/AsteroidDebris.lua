-- Asteroid debris testbed: the default scenario's star system, the camera in its
-- asteroid field round the player's ship (which starts next to a belt rock), to
-- look at the small rocks, gravel and motes round the camera
-- (AsteroidDebrisSystem) and measure what they cost. The HUD is hidden.
--
--   LTHEORY_DEBRIS_SHOT=ship     (default) the player's ship, the star to one side
--   LTHEORY_DEBRIS_SHOT=sun      the ship against the star (the motes glint)
--   LTHEORY_DEBRIS_SHOT=rock     the nearest big belt rock and the rubble round it
--   LTHEORY_DEBRIS_SHOT=wide     far back from the ship, into the field
--   LTHEORY_DEBRIS_SHOT=core     the ship moved well into a star-system belt's band, where the
--                                debris is near its densest but the belt's dust (the space fog's
--                                medium, densest in the band's middle) is thin: 70% of the way
--                                out to its rim, half a sigma off its plane; the star to one side
--   LTHEORY_DEBRIS_SHOT=pocket   the ship moved into the nearest rubble pocket of a star-system
--                                belt, LTHEORY_DEBRIS_POCKET_AT (default 0.5) of its radius
--                                from its centre, facing it (_FLY flies it through)
--   LTHEORY_DEBRIS_QUALITY=Off|Low|Medium|High   whatever the setting says
--   LTHEORY_DEBRIS_YAW=<deg>     turn the view round its target by this much
--   LTHEORY_DEBRIS_DIST=<k>      the camera's distance, in the target's radii
--   LTHEORY_DEBRIS_FLY=<u/s>     the ship flies straight ahead at this speed (units a second)
--   LTHEORY_DEBRIS_SHIELD=<n>    give the ship a shield this strong (the rubble's hits light it)
--   LTHEORY_DEBRIS_AB=<frames>   from frame 300, switch the debris off and on every this many
--                                frames (on at the quality above, default Medium) and log the
--                                GPU time of each phase: the cost, with and without, in one run
--   LTHEORY_DEBRIS_PHASES=<q,q,...>  with _AB: these qualities in turn instead (e.g.
--                                Off,High,High-shadows,High-motes,High-rocks: a part's cost)
--   LTHEORY_DEBRIS_LOG=<frames>  log the debris' CPU time, the field and each tier's cull this often
--   LTHEORY_DEBRIS_DEBUG=<n>     what decides where the rocks are (AsteroidDebrisSystem.setDebugMode):
--                                1 every slot, 2 the band, 3 the clusters, 4 the rubble round big rocks
--   LTHEORY_DEBRIS_DEBUGSEQ=a,b,...  debug mode a from frame 150, b from 300, ...
--
-- The GPU time of the frame is logged every 120 frames (`[AsteroidDebris] gpu`):
--   LTHEORY_CAPTURE=shot.png LTHEORY_CAPTURE_FRAME=400 ./bin/ltr Testbeds/AsteroidDebris

local PhysicsComponents   = require('Modules.Physics.Components')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local AsteroidDebrisSystem = require('Modules.CelestialObjects.Systems.AsteroidDebrisSystem')
local AsteroidRubbleSystem = require('Modules.CelestialObjects.Systems.AsteroidRubbleSystem')
local AsteroidPockets     = require('Modules.CelestialObjects.Systems.AsteroidPockets')
local CoreComponents      = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Registry            = require('Core.ECS.Registry')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

---@class AsteroidDebrisTestbed: LimitTheoryRedux
local AsteroidDebrisTestbed = Subclass("AsteroidDebrisTestbed", Game)

local SHOT = os.getenv('LTHEORY_DEBRIS_SHOT') or 'ship'
local QUALITY = os.getenv('LTHEORY_DEBRIS_QUALITY')
local YAW = math.rad(tonumber(os.getenv('LTHEORY_DEBRIS_YAW')) or 0)
local DIST = tonumber(os.getenv('LTHEORY_DEBRIS_DIST'))
local FLY = tonumber(os.getenv('LTHEORY_DEBRIS_FLY'))
local AB = tonumber(os.getenv('LTHEORY_DEBRIS_AB'))
local AB_FROM = 300
local PHASES = nil
if os.getenv('LTHEORY_DEBRIS_PHASES') then
    PHASES = {}
    for q in os.getenv('LTHEORY_DEBRIS_PHASES'):gmatch('[^,]+') do PHASES[#PHASES + 1] = q end
end
local GPU_LOG_FRAMES = 120
local LOG_EVERY = tonumber(os.getenv('LTHEORY_DEBRIS_LOG'))

-- A quality with parts left out, "High-shadows-motes": its name and the parts to skip
local function setQuality(label)
    local skip = {}
    if label then
        for part in label:gmatch("%-(%a+)") do skip[part] = true end
        label = label:match("^[^%-]+")
    end
    AsteroidDebrisSystem:setQualityOverride(label, skip)
end

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Asteroid Debris Testbed"

-- Orbit `target` (an entity of radius `radius`) from direction (dx, dy, dz),
-- turned by YAW about the vertical, at `dist`
local function view(game, target, radius, dx, dy, dz, dist)
    local distances = game:orbitDistances(radius)
    distances.distance = dist
    distances.minDistance = math.min(distances.minDistance, dist)
    distances.maxDistance = math.max(distances.maxDistance, dist)
    game:setOrbitFocus(target, distances)
    local c, s = math.cos(YAW), math.sin(YAW)
    dx, dz = c * dx + s * dz, -s * dx + c * dz
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    game.player:setOrbitAngles(math.atan2(dx, dz), math.asin(math.max(-1, math.min(1, dy / l))))
end

-- Move the ship to the middle of the band of the belt it is in (same angle round it)
local function toCore(game)
    local ship = game.playerShip
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    -- A belt round the star, not a planet's ring: the nearest one
    local best, bestD = nil, math.huge
    for belt in Registry:view(CelestialComponents.AsteroidBelt) do
        local cmp = belt:get(CelestialComponents.AsteroidBeltData)
        if cmp then
            local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
            local x, y, z = p.x - ox, p.y - oy, p.z - oz
            local d = math.abs(math.sqrt(x * x + y * y + z * z) - cmp:getOrbitRadius())
            if d < bestD then best, bestD = belt, d end
        end
    end
    if best then
        local belt = best
        local cmp = belt:get(CelestialComponents.AsteroidBeltData)
        local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
        local x, y, z = p.x - ox, p.y - oy, p.z - oz
        local incl = cmp:getInclination()
        local nx, ny, nz = 0, math.cos(incl), math.sin(incl)
        local h = x * nx + y * ny + z * nz
        local px, py, pz = x - h * nx, y - h * ny, z - h * nz
        local r = math.sqrt(px * px + py * py + pz * pz)
        local R, w = cmp:getOrbitRadius(), cmp:getWidth()
        local k = (R + 0.35 * w * (r >= R and 1 or -1)) / math.max(r, 1e-6)
        local off = 0.5 * 0.08 * w
        body:setPos(Position(ox + px * k + nx * off, oy + py * k + ny * off, oz + pz * k + nz * off))
        Log.Info("[AsteroidDebris] core: belt of radius %.0f, width %.0f; 70%% out in its band, %.1f off its plane",
            R, w, off)
    end
end

-- Move the ship into the nearest rubble pocket of a star-system belt, facing its centre
local function toPocket(game)
    local ship = game.playerShip
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    local best, bestD, bestO = nil, math.huge, nil
    for belt in Registry:view(CelestialComponents.AsteroidBelt) do
        local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
        for _, pk in ipairs(AsteroidPockets.of(belt)) do
            local d = math.sqrt((ox + pk.x - p.x) ^ 2 + (oy + pk.y - p.y) ^ 2 + (oz + pk.z - p.z) ^ 2)
            if d < bestD then best, bestD, bestO = pk, d, { ox, oy, oz } end
        end
    end
    if not best then
        Log.Warn("[AsteroidDebris] pocket: no pocket in a star-system belt")
        return
    end
    local at = tonumber(os.getenv('LTHEORY_DEBRIS_POCKET_AT')) or 0.5
    local cx, cy, cz = bestO[1] + best.x, bestO[2] + best.y, bestO[3] + best.z
    -- From the side the ship was on
    local dx, dy, dz = p.x - cx, p.y - cy, p.z - cz
    local l = math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
    dx, dy, dz = dx / l, dy / l, dz / l
    local r = best.radius * at
    body:setPos(Position(cx + dx * r, cy + dy * r, cz + dz * r))
    body:setRot(Quat.FromLook(Vec3f(-dx, -dy, -dz), Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    Log.Info("[AsteroidDebris] pocket: radius %.2f, ship %.2f of it from its centre", best.radius, at)
end

local function place(game)
    local ship = game.playerShip
    local radius = ship:get(PhysicsComponents.RigidBody):getRadius()
    local sun = CameraManager:getStarDir()
    if SHOT == 'rock' then
        local p = ship:get(PhysicsComponents.Transform):getPos()
        local near = {}
        if AsteroidFieldSystem:nearestRocks(p.x, p.y, p.z, 1, near) == 0 then return false end
        for _, r in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
            if r.scale == near[1].rock.scale then
                view(game, r.entity, r.scale, sun.z, 0.25, -sun.x, (DIST or 3.5) * r.scale)
                Log.Info("[AsteroidDebris] rock: radius %.3f", r.scale)
                return true
            end
        end
        return false
    elseif SHOT == 'sun' then
        view(game, ship, radius, -sun.x, -sun.y + 0.1, -sun.z, (DIST or 6) * radius)
    elseif SHOT == 'pocket' then
        view(game, ship, radius, sun.z * 0.8 + sun.x * 0.3, 0.2, -sun.x * 0.8 + sun.z * 0.3, (DIST or 6) * radius)
    elseif SHOT == 'core' then
        view(game, ship, radius, sun.z * 0.8 + sun.x * 0.3, 0.2, -sun.x * 0.8 + sun.z * 0.3, (DIST or 6) * radius)
    elseif SHOT == 'wide' then
        view(game, ship, radius, sun.z, 0.2, -sun.x, (DIST or 60) * radius)
    else
        view(game, ship, radius, sun.z * 0.8 + sun.x * 0.3, 0.2, -sun.x * 0.8 + sun.z * 0.3, (DIST or 6) * radius)
    end
    Log.Info("[AsteroidDebris] %s: ship radius %.4f", SHOT, radius)
    return true
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    local data = game.scenarioData
    data.frames, data.gpu, data.cpu, data.n = 0, 0, 0, 0
    game.hudHidden = true
    setQuality(QUALITY)
    AsteroidDebrisSystem.setDebugMode(tonumber(os.getenv('LTHEORY_DEBRIS_DEBUG')) or 0)
    AsteroidDebrisSystem:measure(true)
    AsteroidRubbleSystem:measure(true)
end

scenario.teardown = function(game)
    AsteroidDebrisSystem:setQualityOverride(nil)
    AsteroidDebrisSystem.setDebugMode(0)
    AsteroidDebrisSystem:measure(false)
    AsteroidRubbleSystem:measure(false)
end

local function sampleGpu(data)
    local now = TimeStamp.Now()
    if data.last then data.cpu = data.cpu + data.last:getDifference(now) end
    data.last = now
    if Renderer:statsGpuAvailable() then data.gpu = data.gpu + tonumber(Renderer:statsGpuTotalUs()) end
    data.n = data.n + 1
end

local function logGpu(data, label)
    if data.n == 0 then return end
    Log.Info("[AsteroidDebris] gpu %s frames %d-%d: frame %.2f ms, gpu %.2f ms", label, data.frames - data.n + 1,
        data.frames, data.cpu / data.n * 1000, data.gpu / data.n / 1000)
    data.gpu, data.cpu, data.n = 0, 0, 0
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if SHOT == 'core' and data.frames == 3 then toCore(game) end
    if SHOT == 'pocket' and data.frames == 3 then toPocket(game) end
    local shield = tonumber(os.getenv('LTHEORY_DEBRIS_SHIELD'))
    if shield and data.frames == 4 then
        local defense = game.playerShip:get(ConstructComponents.Defense)
        if defense then
            defense:setMaxShield(shield)
            defense:setCurrentShield(shield)
        else
            Log.Warn("[AsteroidDebris] the ship has no Defense component for a shield")
        end
    end
    if data.frames % 120 == 0 then
        local rocks, bodies, hits, damage, cpuMs = AsteroidRubbleSystem:stats()
        local ship = game.playerShip
        local defense = ship:get(ConstructComponents.Defense)
        local health = ship:get(CoreComponents.Health)
        Log.Info("[AsteroidDebris] rubble: %d rocks, %d bodies, %d hits, %.1f damage, cpu %.3f ms a frame; shield %s, hull %s",
            rocks, bodies, hits, damage, cpuMs / 120, defense and string.format("%.0f", defense:getCurrentShield()) or "-",
            health and string.format("%.0f", health:getCurrentHealth()) or "-")
    end
    if LOG_EVERY and data.frames % LOG_EVERY == 0 then
        local report = AsteroidDebrisSystem:report(LOG_EVERY)
        if report then Log.Info("[AsteroidDebris] %s", report) end
    end
    local seq = os.getenv('LTHEORY_DEBRIS_DEBUGSEQ')
    if seq and data.frames % 150 == 0 then
        local modes = {}
        for m in seq:gmatch('%d+') do modes[#modes + 1] = tonumber(m) end
        local m = modes[data.frames / 150]
        if m then AsteroidDebrisSystem.setDebugMode(m) end
    end
    if not data.placed and data.frames > 5 then data.placed = place(game) end
    if FLY then
        local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        local f = body:getRot():getForward()
        body:setVelocity(Vec3f(f.x * FLY, f.y * FLY, f.z * FLY), Vec3f(0, 0, 0))
    end
    if AB and data.frames >= AB_FROM then
        -- Off and on in turns; the first 30 frames of each phase settle and are not counted
        local phase = math.floor((data.frames - AB_FROM) / AB)
        local label = phase % 2 == 1 and (QUALITY or "Medium") or "Off"
        if PHASES then label = PHASES[phase % #PHASES + 1] end
        local at = (data.frames - AB_FROM) % AB
        if at == 0 then setQuality(label) end
        if at == 30 then data.gpu, data.cpu, data.n, data.last = 0, 0, 0, nil end
        if at > 30 then sampleGpu(data) end
        if at == AB - 1 then logGpu(data, label) end
    else
        sampleGpu(data)
        if data.frames % GPU_LOG_FRAMES == 0 then logGpu(data, QUALITY or "setting") end
    end
end

scenario.overlayLines = function(game)
    return { "Asteroid Debris Testbed: " .. SHOT }
end

AsteroidDebrisTestbed.autostartScenario = scenario
AsteroidDebrisTestbed.autostartSeed = tonumber(os.getenv('LTHEORY_DEBRIS_SEED')) or 1

return AsteroidDebrisTestbed
