-- Light scenes testbed: fixed views of how surfaces are lit, in the default scenario's star system,
-- for before/after captures of the lighting and its GPU time. The HUD is hidden. One shot per run:
--
--   LTHEORY_LIGHT_SHOT=fighter-lit   (default) the player's ship from the star's side
--   LTHEORY_LIGHT_SHOT=fighter-dark  the player's ship from the side turned away from the star
--   LTHEORY_LIGHT_SHOT=fighter-edge  the player's ship across the line between its lit and dark sides
--   LTHEORY_LIGHT_SHOT=fighter-planet the player's ship moved over the nearest planet's day side, from outside it
--   LTHEORY_LIGHT_SHOT=station-lit   the nearest station from the star's side
--   LTHEORY_LIGHT_SHOT=station-dark  the nearest station from the side turned away from the star
--   LTHEORY_LIGHT_SHOT=asteroid      the nearest asteroid, half lit
--   LTHEORY_LIGHT_SHOT=fighter-cloud the player's ship moved into the nearest local nebula cloud's
--                                    densest gas, from the side turned away from the star
--
--   LTHEORY_LIGHT_DIST=<k>           the camera's distance, in the target's radii
--   LTHEORY_LIGHT_YAW=<deg>          turn the view round the target by this much
--   LTHEORY_LIGHT_VIEW=light|albedo  the light gathered alone, or the albedo alone (RenderCoreSystem)
--
-- The GPU time of the frame and of the lighting passes is logged every 120 frames
-- (`[LightScenes] gpu`):
--   LTHEORY_CAPTURE=shot.png LTHEORY_CAPTURE_FRAME=300 LTHEORY_LIGHT_SHOT=fighter-dark \
--       ./bin/ltr Testbeds/LightScenes

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

---@class LightScenesTestbed: LimitTheoryRedux
local LightScenes = Subclass("LightScenesTestbed", Game)

local SHOT = os.getenv('LTHEORY_LIGHT_SHOT') or 'fighter-lit'
local DIST = tonumber(os.getenv('LTHEORY_LIGHT_DIST'))
local YAW = math.rad(tonumber(os.getenv('LTHEORY_LIGHT_YAW')) or 0)
-- Frames over which the GPU times are averaged and logged.
local GPU_LOG_FRAMES = 120

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Light Scenes Testbed"
scenario.economyDensity = 1

local function posOf(entity)
    return entity:get(PhysicsComponents.Transform):getPos()
end

local function radiusOf(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    if rb then return rb:getRadius() end
    return entity:get(PhysicsComponents.Transform):getScale()
end

---The orbit camera on `target`, `k` of its radii away, toward the star turned by `turn` (radians)
---round the vertical, `lift` up; `starDir` the way to the star there, unless it is the camera's.
local function view(game, target, turn, lift, k, starDir)
    -- The orbit angles point the camera's view: away from the star puts the camera on its side
    local sun = starDir or CameraManager:getStarDir()
    local x, z = -sun.x, -sun.z
    local l = math.max(1e-6, math.sqrt(x * x + z * z))
    local c, s = math.cos(turn + YAW), math.sin(turn + YAW)
    x, z = (c * x + s * z) / l, (-s * x + c * z) / l
    local radius = radiusOf(target)
    local distances = game:orbitDistances(radius)
    local dist = (DIST or k) * radius
    distances.distance = dist
    distances.minDistance = math.min(distances.minDistance, dist)
    distances.maxDistance = math.max(distances.maxDistance, dist)
    game:setOrbitFocus(target, distances)
    game.player:setOrbitAngles(math.atan2(x, z), lift)
    Log.Info("[LightScenes] %s: radius %.1f, camera %.1f radii away", SHOT, radius, DIST or k)
end

---The nearest entity with `component` to the player's ship.
local function nearest(game, component)
    local p = posOf(game.playerShip)
    local best, bestD = nil, math.huge
    for entity in Registry:view(component) do
        local t = entity:get(PhysicsComponents.Transform)
        if t and entity ~= game.playerShip then
            local q = t:getPos()
            local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2
            if d < bestD then best, bestD = entity, d end
        end
    end
    return best
end

---Moves the player's ship into the densest gas of the local nebula cloud nearest it (its strongest
---blob, half way out from its middle toward the star), held still there.
local function intoCloud(game)
    local CelestialComponents = require('Modules.CelestialObjects.Components')
    local cloud = nearest(game, CelestialComponents.NebulaCloud)
    if not cloud then
        Log.Warn("[LightScenes] fighter-cloud: no nebula cloud in this system")
        return
    end
    local cmp = cloud:get(CelestialComponents.NebulaCloud)
    local best, bestWeight = nil, -math.huge
    for _, b in ipairs(cmp:getBlobs()) do
        local weight = b.density * b.radii.x * b.radii.y * b.radii.z
        if b.density > 0 and weight > bestWeight then best, bestWeight = b, weight end
    end
    local c = cloud:get(PhysicsComponents.Transform):getPos()
    local sun = CameraManager:getStarDir()
    local r = best and math.min(best.radii.x, best.radii.y, best.radii.z) or 0
    local o = best and best.offset or { x = 0, y = 0, z = 0 }
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(Position(c.x + o.x - sun.x * 0.5 * r, c.y + o.y - sun.y * 0.5 * r, c.z + o.z - sun.z * 0.5 * r))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    Log.Info("[LightScenes] fighter-cloud: in cloud %d, blob radius %.1f", cloud.id, r)
end

---Moves the player's ship over the day side of the planet nearest it, half a planet's radius up, held still there,
---and views it from the star's side with the planet behind it.
local function overPlanet(game)
    local planet = nearest(game, CelestialComponents.Planet)
    local star = nearest(game, CelestialComponents.Star)
    if not planet or not star then
        Log.Warn("[LightScenes] fighter-planet: no planet or no star in this system")
        return
    end
    local c, s, r = posOf(planet), posOf(star), 1.5 * radiusOf(planet)
    local x, y, z = s.x - c.x, s.y - c.y, s.z - c.z
    local l = math.sqrt(x * x + y * y + z * z)
    x, y, z = x / l, y / l, z / l
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(Position(c.x + x * r, c.y + y * r, c.z + z * r))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    Log.Info("[LightScenes] fighter-planet: over planet %d, radius %.1f", planet.id, r / 1.5)
    -- The star stands elsewhere in the sky here than where the ship was
    view(game, game.playerShip, 0.35, 0.15, 4, { x = x, y = y, z = z })
end

local SHOTS = {
    ['fighter-planet'] = overPlanet,
    ['fighter-lit'] = function(game) view(game, game.playerShip, 0.6, 0.25, 3) end,
    ['fighter-dark'] = function(game) view(game, game.playerShip, math.pi + 0.6, 0.25, 3) end,
    ['fighter-edge'] = function(game) view(game, game.playerShip, 0.5 * math.pi, 0.2, 3) end,
    ['station-lit'] = function(game)
        local s = nearest(game, ConstructComponents.SpaceStation)
        if s then view(game, s, 0.6, 0.3, 2.5) end
    end,
    ['station-dark'] = function(game)
        local s = nearest(game, ConstructComponents.SpaceStation)
        if s then view(game, s, math.pi + 0.6, 0.3, 2.5) end
    end,
    ['fighter-cloud'] = function(game)
        intoCloud(game)
        view(game, game.playerShip, math.pi + 0.6, 0.25, 3)
    end,
    ['asteroid'] = function(game)
        local a = nearest(game, CelestialComponents.Asteroid)
        if a then view(game, a, 0.5 * math.pi, 0.2, 4) end
    end,
}

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    local data = game.scenarioData
    data.frames, data.gpu, data.passes = 0, 0, {}
    game.hudHidden = true
end

---Adds this frame's GPU times; every GPU_LOG_FRAMES frames logs their averages.
local function sampleGpu(data)
    if not Renderer:statsGpuAvailable() then return end
    data.gpu = data.gpu + tonumber(Renderer:statsGpuTotalUs())
    for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
        local label = ffi.string(Renderer:statsGpuPassLabel(i))
        data.passes[label] = (data.passes[label] or 0) + tonumber(Renderer:statsGpuPassUs(i))
    end
    if data.frames % GPU_LOG_FRAMES == 0 then
        local parts = {}
        for label, us in pairs(data.passes) do
            if label:find('Light') or label:find('[Cc]omposite') or label:find('AO') then
                parts[#parts + 1] = string.format("%s %.2f", label, us / GPU_LOG_FRAMES / 1000)
            end
        end
        table.sort(parts)
        Log.Info("[LightScenes] gpu frames %d-%d: gpu %.2f ms; %s", data.frames - GPU_LOG_FRAMES + 1, data.frames,
            data.gpu / GPU_LOG_FRAMES / 1000, table.concat(parts, ", "))
        data.gpu, data.passes = 0, {}
    end
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if not data.placed and game.playerShip then
        -- Held still, so every run frames the same view
        local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local shot = SHOTS[SHOT] or SHOTS['fighter-lit']
        shot(game)
        data.placed = true
    end
    sampleGpu(data)
end

scenario.overlayLines = function(game)
    return { "Light Scenes Testbed: " .. SHOT }
end

LightScenes.autostartScenario = scenario
LightScenes.autostartSeed = tonumber(os.getenv('LTHEORY_LIGHT_SEED')) or 1

return LightScenes
