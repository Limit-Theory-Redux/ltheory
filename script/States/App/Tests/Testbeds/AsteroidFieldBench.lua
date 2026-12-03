-- Asteroid field bench: the default scenario's star system with the player's ship where it
-- starts (next to the belt rock nearest the first planet), the HUD hidden, to measure what the
-- belt and the rocks spawned as entities round the ship cost to draw. Every 120 frames it logs
-- the frame and GPU time, the vertices drawn and the heaviest GPU passes (`[FieldBench]`).
--
--   LTHEORY_BENCH_SEED=<n>   the star system's seed (default 1)
--   LTHEORY_BENCH_YAW=<deg>  turn the view round the ship by this much
--   LTHEORY_BENCH_DIST=<k>   the camera's distance, in the ship's radii (default 6)
--   LTHEORY_BENCH_CORE=1     move the ship well into its belt's band first (70% out to its rim,
--                            next to a belt rock), where the belt's rocks are dense
--   LTHEORY_BENCH_ROCK=<k>   from frame 300, orbit the nearest rock spawned as an entity at k of
--                            its radii (a close-up of a rock up near)
--
--   LTHEORY_CAPTURE=shot.png LTHEORY_CAPTURE_FRAME=600 ./bin/ltr Testbeds/AsteroidFieldBench

local ffi               = require('ffi')
local Registry          = require('Core.ECS.Registry')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CoreComponents    = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')

---@class AsteroidFieldBench: LimitTheoryRedux
local AsteroidFieldBench = Subclass("AsteroidFieldBench", Game)

local YAW = math.rad(tonumber(os.getenv('LTHEORY_BENCH_YAW')) or 0)
local DIST = tonumber(os.getenv('LTHEORY_BENCH_DIST')) or 6
local LOG_FRAMES = 120

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Asteroid Field Bench"

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    game.scenarioData.frames = 0
    game.scenarioData.passes = {}
    game.scenarioData.gpu, game.scenarioData.verts, game.scenarioData.n = 0, 0, 0
    game.hudHidden = true
end

-- The ship into the nearest star-system belt's band, away from its middle's thickest dust
local function toCore(game)
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    local best, bestD = nil, math.huge
    for belt in Registry:view(CelestialComponents.AsteroidBelt) do
        local cmp = belt:get(CelestialComponents.AsteroidBeltData)
        if cmp then
            local d = math.abs(math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) - cmp:getOrbitRadius())
            if d < bestD then best, bestD = belt, d end
        end
    end
    if not best then return end
    local cmp = best:get(CelestialComponents.AsteroidBeltData)
    -- The field's origin: its parent's place when it has one (as AsteroidFieldSystem places its rocks)
    local originEntity = best
    local parent = best:get(CoreComponents.Parent)
    if parent and parent:getParent() and parent:getParent():get(PhysicsComponents.Transform) then
        originEntity = parent:getParent()
    end
    local o = originEntity:get(PhysicsComponents.Transform):getPos()
    local ox, oy, oz = o.x, o.y, o.z
    -- Next to a belt rock at the ship's angle round the belt, 70% out to its band's rim
    local R, w = cmp:getOrbitRadius(), cmp:getWidth()
    local angle = math.atan2(p.z - oz, p.x - ox)
    local target = R + 0.35 * w
    local bestRock, bestScore = nil, math.huge
    for _, a in ipairs(cmp:getAsteroidData()) do
        local da = math.abs((math.atan2(a.pz, a.px) - angle + math.pi) % (2 * math.pi) - math.pi)
        if da < 0.01 then
            local score = math.abs(math.sqrt(a.px * a.px + a.pz * a.pz) - target)
            if score < bestScore then bestRock, bestScore = a, score end
        end
    end
    if not bestRock then return end
    local a = bestRock
    body:setPos(Position(ox + a.px, oy + a.py + 2.5 * a.scale + 0.05, oz + a.pz))
end

local function place(game)
    local ship = game.playerShip
    local radius = ship:get(PhysicsComponents.RigidBody):getRadius()
    local sun = CameraManager:getStarDir()
    local distances = game:orbitDistances(radius)
    distances.distance = DIST * radius
    distances.minDistance = math.min(distances.minDistance, distances.distance)
    game:setOrbitFocus(ship, distances)
    local dx, dz = sun.z * 0.8 + sun.x * 0.3, -sun.x * 0.8 + sun.z * 0.3
    local c, s = math.cos(YAW), math.sin(YAW)
    dx, dz = c * dx + s * dz, -s * dx + c * dz
    game.player:setOrbitAngles(math.atan2(dx, dz), 0.2)
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if data.frames == 3 and os.getenv('LTHEORY_BENCH_CORE') == '1' then toCore(game) end
    if data.frames == 6 then place(game) end
    -- LTHEORY_BENCH_CASTERS_AT=<frame>: from that frame the belt's shadow casters all use one
    -- mesh, as before they picked theirs per cascade (to compare in one run)
    local castersAt = tonumber(os.getenv('LTHEORY_BENCH_CASTERS_AT'))
    if castersAt and data.frames == castersAt then
        Config.render.spaceLight.shadows.beltCasterLods = false
    end
    local rockAt = tonumber(os.getenv('LTHEORY_BENCH_ROCK'))
    if rockAt and data.frames == 300 then
        local p = game.playerShip:get(PhysicsComponents.Transform):getPos()
        local best, bestD = nil, math.huge
        for _, r in ipairs(require('Modules.CelestialObjects.Systems.AsteroidFieldSystem'):getSpawnedEntities()) do
            local d = (r.pos.x - p.x) ^ 2 + (r.pos.y - p.y) ^ 2 + (r.pos.z - p.z) ^ 2
            if d < bestD then best, bestD = r, d end
        end
        if best then
            local distances = game:orbitDistances(best.scale)
            distances.distance = rockAt * best.scale
            game:setOrbitFocus(best.entity, distances)
        end
    end
    if not Renderer:statsGpuAvailable() then return end
    data.gpu = data.gpu + tonumber(Renderer:statsGpuTotalUs())
    data.verts = data.verts + tonumber(Renderer:statsVertices())
    data.n = data.n + 1
    for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
        local label = ffi.string(Renderer:statsGpuPassLabel(i))
        data.passes[label] = (data.passes[label] or 0) + tonumber(Renderer:statsGpuPassUs(i))
    end
    if data.frames % LOG_FRAMES == 0 then
        local parts = {}
        for label, us in pairs(data.passes) do
            local ms = us / data.n / 1000
            if ms >= 1 then parts[#parts + 1] = { label, ms } end
        end
        table.sort(parts, function(a, b) return a[2] > b[2] end)
        local text = {}
        for i = 1, math.min(6, #parts) do text[i] = string.format("%s %.1f", parts[i][1], parts[i][2]) end
        Log.Info("[FieldBench] frames %d-%d: gpu %.2f ms, %.1f M vertices | %s", data.frames - data.n + 1,
            data.frames, data.gpu / data.n / 1000, data.verts / data.n / 1e6, table.concat(text, ", "))
        data.gpu, data.verts, data.n, data.passes = 0, 0, 0, {}
    end
end

scenario.overlayLines = function(game)
    return { "Asteroid Field Bench" }
end

AsteroidFieldBench.autostartScenario = scenario
AsteroidFieldBench.autostartSeed = tonumber(os.getenv('LTHEORY_BENCH_SEED')) or 1

return AsteroidFieldBench
