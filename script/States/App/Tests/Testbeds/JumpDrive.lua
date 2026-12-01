-- Jump drive testbed: the travel drive's moments as others see them (JumpEffectSystem) and the
-- arrival's shockwave (JumpShockwaveSystem), on real drives, in the default scenario. It spawns
-- haulers by the player's ship, outside the economy, and runs one shot:
--
--   LTHEORY_JUMP_SHOT=depart  (default) a hauler spools up for its drive's charge time and jumps out;
--                             the camera orbits a hauler beside it
--   LTHEORY_JUMP_SHOT=arrive  a hauler drops out of its drive next to two others, which the
--                             shockwave pushes away; the camera orbits one of them. How far each
--                             is pushed is logged (`[JumpDrive] push`): away from the arrival, in
--                             the arriving ship's radii, with the fastest it was moving away
--   LTHEORY_JUMP_SHOT=player  the player's own ship spools up, jumps out and, `DROP_S` seconds
--                             later, drops out again, in third person
--   LTHEORY_JUMP_SHOT=storm   the player's ship waits outside the nearest ion storm, facing it
--                             (LTHEORY_JUMP_STORM_AT: its distance from the storm's centre, in storm
--                             radii, 2 by default; under 1 is inside), then flies into it
--
-- LTHEORY_JUMP_CLEAN=1 hides the HUD and this testbed's own line, for clips to share.
-- LTHEORY_JUMP_VIEW=first watches the player shot from the cockpit instead.
--
-- Each moment is logged with its frame, so screenshots can be taken at them:
--   LTHEORY_CAPTURE=shot.png LTHEORY_CAPTURE_FRAME=420 LTHEORY_CAPTURE_EXTRA_FRAMES=200,330 \
--       ./bin/ltr Testbeds/JumpDrive

local Registry           = require('Core.ECS.Registry')
local PhysicsComponents  = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Scenarios          = require('Config.Scenarios')
local SpawnerSystem      = require('Modules.Spawning.Systems.SpawnerSystem')
local JumpEvents         = require('Shared.Helpers.JumpEvents')
local WeatherSystem      = require('Modules.Weather.Systems.WeatherSystem')
local Game               = require('States.App.LTheoryRedux')

---@class JumpDriveTestbed: LimitTheoryRedux
local JumpDrive = Subclass("JumpDriveTestbed", Game)

local SHOT = os.getenv('LTHEORY_JUMP_SHOT') or 'depart'
local CLEAN = os.getenv('LTHEORY_JUMP_CLEAN') == '1'
local FIRST_PERSON = os.getenv('LTHEORY_JUMP_VIEW') == 'first'
-- Seconds after the setup at which the shot's drive is started.
local START_S = 2.0
-- Seconds after its jump out at which the player shot's ship drops out of its drive.
local DROP_S = 2.5

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Jump Drive Testbed"
scenario.economyDensity = 1

---A hauler outside the economy, `ahead` and `side` player-ship radii from the player's ship.
local function spawnHauler(game, side, up, ahead, name)
    local rbc = game.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbc:getRigidBody()
    local p, rot = body:getPos(), body:getRot()
    local r = rbc:getRadius()
    local f, ri, u = rot:getForward(), rot:getRight(), rot:getUp()
    local at = Position(
        p.x + (f.x * ahead + ri.x * side + u.x * up) * r,
        p.y + (f.y * ahead + ri.y * side + u.y * up) * r,
        p.z + (f.z * ahead + ri.z * side + u.z * up) * r)
    local ship = SpawnerSystem:spawnAgent({ kind = "Hauler", position = at, name = name, economy = false })
    ship:get(PhysicsComponents.RigidBody):getRigidBody():setRot(rot)
    return ship
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    local data = game.scenarioData
    data.t = 0
    data.unsubscribe = JumpEvents:subscribe(function(kind, ship, pos)
        Log.Info("[JumpDrive] %s %s at frame %d (t %.2f)", kind, tostring(ship.id), data.frames or 0, data.t)
        if kind == JumpEvents.Arrive and ship == data.arriver then
            data.watch = { at = Position(pos.x, pos.y, pos.z), t = data.t, ships = {}, logged = 0,
                r = ship:get(PhysicsComponents.RigidBody):getRadius() }
            for _, bystander in ipairs({ data.focus, data.bystander }) do
                local p = bystander:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
                local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                data.watch.ships[#data.watch.ships + 1] = { entity = bystander, d0 = d, away = 0, lastAway = 0, peak = 0,
                    ux = dx / d, uy = dy / d, uz = dz / d, x0 = p.x, y0 = p.y, z0 = p.z }
            end
        end
    end)
    data.frames = 0
    if SHOT == 'arrive' then
        -- Two bystanders well inside the shockwave's reach of where the hauler drops out.
        data.arriver = spawnHauler(game, 40, 0, 80, "Arriving")
        data.focus = spawnHauler(game, 52, 3, 86, "Bystander 1")
        data.bystander = spawnHauler(game, 30, -4, 92, "Bystander 2")
        local distances = game:orbitDistances(data.arriver:get(PhysicsComponents.RigidBody):getRadius())
        distances.distance = distances.distance * 16
        game:setOrbitFocus(data.arriver, distances)
    elseif SHOT == 'storm' then
        data.stormShot = true
    elseif SHOT == 'player' then
        local distances = game:orbitDistances(game.playerShip:get(PhysicsComponents.RigidBody):getRadius())
        game:setOrbitFocus(game.playerShip, distances)
        data.jumper = game.playerShip
    else
        -- The camera stays with a bystander while the jumper beside it spools up and goes.
        data.focus = spawnHauler(game, 40, 0, 60, "Bystander")
        data.jumper = spawnHauler(game, 55, 5, 75, "Jumper")
        local distances = game:orbitDistances(data.focus:get(PhysicsComponents.RigidBody):getRadius())
        distances.distance = distances.distance * 7
        game:setOrbitFocus(data.focus, distances)
    end
end

---Puts the player's ship `at` storm radii from the nearest storm's centre, facing it.
local function placeByStorm(game)
    local body = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    local best, bestD = nil, math.huge
    for _, s in ipairs(WeatherSystem:getStorms()) do
        local d = math.sqrt((s.x - p.x) ^ 2 + (s.y - p.y) ^ 2 + (s.z - p.z) ^ 2)
        if d < bestD then best, bestD = s, d end
    end
    if not best then return false end
    local at = tonumber(os.getenv('LTHEORY_JUMP_STORM_AT')) or 2
    -- On the side of the storm away from the nearest planet, so the planet doesn't hide it.
    local planet = game.planets and game.planets[1]
    local from = planet and planet:get(PhysicsComponents.Transform):getPos() or p
    local dx, dy, dz = best.x - from.x, best.y - from.y, best.z - from.z
    local l = math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
    local r = best.storm.radius * at
    body:setPos(Position(best.x + dx / l * r, best.y + dy / l * r, best.z + dz / l * r))
    body:setRot(Quat.FromLook(Vec3f(-dx / l, -dy / l, -dz / l), Vec3f(0, 1, 0)))
    -- The orbit camera behind the ship, looking past it at the storm.
    local radius = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
    local distances = game:orbitDistances(radius)
    distances.distance = distances.distance * 4
    game:setOrbitFocus(game.playerShip, distances)
    game.player:setOrbitAngles(math.atan2(dx, dz), math.asin(math.max(-1, math.min(1, dy / l))) + 0.15)
    Log.Info("[JumpDrive] placed %.0f from a storm of radius %.0f (ship radius %.2f)", r, best.storm.radius,
        game.playerShip:get(PhysicsComponents.RigidBody):getRadius())
    return true
end

-- Seconds after the arrival at which the bystanders' push is logged.
local PUSH_LOG_S = { 0.5, 1.0, 2.0, 4.0 }

---Follows the bystanders after the arrival: how far each has moved away from it, and how fast.
local function watchPush(data, dt)
    local watch = data.watch
    local since = data.t - watch.t
    for _, w in ipairs(watch.ships) do
        if Registry:hasEntity(w.entity) then
            local p = w.entity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
            local away = (p.x - w.x0) * w.ux + (p.y - w.y0) * w.uy + (p.z - w.z0) * w.uz
            if dt > 0 then w.peak = math.max(w.peak, (away - w.lastAway) / dt) end
            w.lastAway = away
            w.away = away
        end
    end
    local due = PUSH_LOG_S[watch.logged + 1]
    if due and since >= due then
        watch.logged = watch.logged + 1
        for i, w in ipairs(watch.ships) do
            Log.Info("[JumpDrive] push bystander %d at %.2f s: %.1f r from the arrival, moved %.2f r away, fastest %.2f r/s",
                i, since, w.d0 / watch.r, w.away / watch.r, w.peak / watch.r)
        end
    end
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.t then return end
    if CLEAN then game.hudHidden = true end
    if FIRST_PERSON and SHOT == 'player' and game.player:getMode() ~= Enums.CameraMode.FirstPerson then
        game.player:setMode(Enums.CameraMode.FirstPerson)
    end
    if data.stormShot and not data.placed then
        data.placed = placeByStorm(game)
    end
    local before = data.t
    data.t, data.frames = data.t + dt, data.frames + 1
    local drop = START_S + Config.game.travelDrive.chargeRequired + DROP_S
    if SHOT == 'player' and before < drop and data.t >= drop then
        game.playerShip:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
    if data.watch then watchPush(data, dt) end
    if before < START_S and data.t >= START_S then
        if data.jumper then
            data.jumper:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Engage)
        elseif data.arriver and Registry:hasEntity(data.arriver) then
            -- As if it had been under way: active, and told to drop out (the drive reports the arrival).
            local drive = data.arriver:get(ConstructComponents.TravelDrive)
            drive:setState("active")
            drive:setCurrentMult(200)
            data.arriver:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
        end
    end
end

scenario.teardown = function(game)
    local data = game.scenarioData
    if data.unsubscribe then data.unsubscribe() end
end

scenario.overlayLines = function(game)
    if CLEAN then return {} end
    local data = game.scenarioData
    return { string.format("Jump Drive Testbed: %s   t %.2f s   frame %d", SHOT, data.t or 0, data.frames or 0) }
end

JumpDrive.autostartScenario = scenario
JumpDrive.autostartSeed = tonumber(os.getenv('LTHEORY_JUMP_SEED')) or 1

return JumpDrive
