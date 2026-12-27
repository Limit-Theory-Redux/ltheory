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
--   LTHEORY_JUMP_SHOT=leave   seen from beside the player's parked ship (the camera fixed on it), a
--                             hauler next to it spools up and jumps out, away from the camera
--   LTHEORY_JUMP_SHOT=approach the same fixed view: a hauler far ahead comes in under its drive,
--                             head on, and drops out of it just ahead of the player's ship
--   LTHEORY_JUMP_SHOT=cruise  a ship of LTHEORY_JUMP_KIND (a `ShipKindDefs` name, Hauler by default;
--                             LTHEORY_JUMP_HULL_SEED its hull's design seed) spools up, jumps out
--                             and cruises, the camera riding beside it: other hulls and sizes
--   LTHEORY_JUMP_SHOT=fleet   LTHEORY_JUMP_FLEET haulers (12 by default) in a block beside the player's
--                             ship spool up together and jump out: many ships' gas at once; with
--                             LTHEORY_JUMP_RIDE=1 the camera rides with the fleet (on its middle ship)
--   LTHEORY_JUMP_SHOT=player  the player's own ship spools up, jumps out and, `DROP_S` seconds
--                             later, drops out again, in third person
--   LTHEORY_JUMP_SHOT=station the player flies their ship straight at the nearest station under the drive, which
--                             has to stop before it. Logged (`[JumpDrive] station`): the ship's speed where the
--                             drive has to be off and how near it came in the next seconds, against its top speed.
--                             Then the key is pressed again, too near now. With LTHEORY_CAPTURE set, pictures are
--                             taken on the way, as the drive stops and of the refusal, which ends the run
--                             (give LTHEORY_CAPTURE_FRAME a high frame, only for a flight that never gets there)
--   LTHEORY_JUMP_SHOT=storm   the player's ship waits outside the nearest ion storm, facing it
--                             (LTHEORY_JUMP_STORM_AT: its distance from the storm's centre, in storm
--                             radii, 2 by default; under 1 is inside), then flies into it
--
-- LTHEORY_JUMP_HITS=<share> hits the ship that jumps out twice a second, each time for that share of its hull:
-- its drive loses charge, and its gas flickers and sparks.
-- LTHEORY_JUMP_CLEAN=1 hides the HUD and this testbed's own line, for clips to share.
-- LTHEORY_JUMP_VIEW=first watches the player shot from the cockpit instead.
-- LTHEORY_JUMP_ANGLE=<degrees> turns the side-on view of the player, leave and approach shots round
-- the ship (+ toward its nose); LTHEORY_JUMP_DROP_S=<seconds> how long the player shot cruises.
-- With LTHEORY_NO_FOG, LTHEORY_NO_CLOUDS, LTHEORY_NO_GODRAYS, LTHEORY_NO_AO and LTHEORY_NO_WEATHER
-- the scene is bare stars besides the ships. LTHEORY_GPU_LOG=<seconds> logs the GPU's frame time.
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
local DamageEvents       = require('Shared.Helpers.DamageEvents')
local CoreComponents     = require('Modules.Core.Components')
local WeatherSystem      = require('Modules.Weather.Systems.WeatherSystem')
local CameraManager      = require('Modules.Cameras.Managers.CameraManager')
local GravityWellSystem  = require('Modules.Physics.Systems.GravityWellSystem')
local FlightProfileHelper = require('Shared.Helpers.FlightProfileHelper')
local clearOfStations    = require('States.App.Tests.Support.ClearOfStations')
local Game               = require('States.App.LTheoryRedux')

---@class JumpDriveTestbed: LimitTheoryRedux
local JumpDrive = Subclass("JumpDriveTestbed", Game)

local SHOT = os.getenv('LTHEORY_JUMP_SHOT') or 'depart'
local CLEAN = os.getenv('LTHEORY_JUMP_CLEAN') == '1'
local FIRST_PERSON = os.getenv('LTHEORY_JUMP_VIEW') == 'first'
-- The share of the hull each hit on the ship that jumps out takes, and the seconds between them.
local HITS, HIT_EVERY_S = tonumber(os.getenv('LTHEORY_JUMP_HITS')) or 0, 0.5
-- Seconds after the setup at which the shot's drive is started.
local START_S = 2.0
-- Seconds after its jump out at which the player shot's ship drops out of its drive.
local DROP_S = tonumber(os.getenv('LTHEORY_JUMP_DROP_S')) or 2.5
-- Degrees the side-on view is turned toward the ship's nose.
local ANGLE = math.rad(tonumber(os.getenv('LTHEORY_JUMP_ANGLE')) or 0)
-- The approach shot: where the hauler starts and where it is to stop (player-ship radii ahead of
-- the player's ship), and the seconds it takes to come in at full speed.
local APPROACH_FROM, APPROACH_TO, APPROACH_S = 3000, 6, 2.4

-- The station shot: how far before the place where the drive has to be off the flight starts, in seconds at the
-- ship's top speed, and the seconds after the drive stopped at which the key is pressed again.
local STATION_FROM_S, PRESS_AGAIN_S = 200, 2
-- How long before that place a picture shows the drive's bar saying a station is ahead, in seconds of flight, and how
-- many frames after a moment its picture is taken.
local AHEAD_S, PICTURE_FRAMES = 5, 12

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Jump Drive Testbed"
scenario.economyDensity = 1

---A ship outside the economy (a hauler, or `kind` of `seed`), `ahead` and `side` player-ship radii
---from the player's ship, pointing the way it does.
local function spawnHauler(game, side, up, ahead, name, kind, seed)
    local rbc = game.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbc:getRigidBody()
    local p, rot = body:getPos(), body:getRot()
    local r = rbc:getRadius()
    local f, ri, u = rot:getForward(), rot:getRight(), rot:getUp()
    local at = Position(
        p.x + (f.x * ahead + ri.x * side + u.x * up) * r,
        p.y + (f.y * ahead + ri.y * side + u.y * up) * r,
        p.z + (f.z * ahead + ri.z * side + u.z * up) * r)
    local ship = SpawnerSystem:spawnAgent({ kind = kind or "Hauler", position = at, name = name, economy = false, seed = seed })
    ship:get(PhysicsComponents.RigidBody):getRigidBody():setRot(rot)
    return ship
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    clearOfStations(game.playerShip)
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
    elseif SHOT == 'leave' or SHOT == 'approach' then
        -- The camera stays on the player's ship, which stays where it is.
        local r = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
        local distances = game:orbitDistances(r)
        distances.distance = distances.distance * 4
        game:setOrbitFocus(game.playerShip, distances)
        -- The camera's side is chosen once the star is known (`observerView`); the haulers wait there.
        data.observer = SHOT
    elseif SHOT == 'station' then
        data.station = { phase = "start" }
    elseif SHOT == 'storm' then
        data.stormShot = true
    elseif SHOT == 'fleet' then
        local r = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
        local distances = game:orbitDistances(r)
        distances.distance = distances.distance * 7
        game:setOrbitFocus(game.playerShip, distances)
        data.observer = SHOT
    elseif SHOT == 'cruise' then
        -- The ship and the view are set once the star is known (`observerView`).
        data.observer = SHOT
    elseif SHOT == 'player' then
        local distances = game:orbitDistances(game.playerShip:get(PhysicsComponents.RigidBody):getRadius())
        game:setOrbitFocus(game.playerShip, distances)
        -- From its side, the star behind the camera (`observerView`).
        data.observer = SHOT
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

---Takes a picture a few frames from now, into its own file beside the run's.
local function picture(game, what)
    if not game.capturePath then return end
    local frame = game.frameCount + PICTURE_FRAMES
    game.captureExtraFrames[frame] = true
    Log.Info("[JumpDrive] station: %s in frame %d", what, frame)
end

---Turns a ship's nose at `target`, and stops its turn.
local function lookAt(body, target)
    local p = body:getPos()
    local x, y, z = target.x - p.x, target.y - p.y, target.z - p.z
    local d = math.sqrt(x * x + y * y + z * z)
    body:setRot(Quat.FromLookUp(Vec3f(x / d, y / d, z / d), math.abs(y / d) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    body:setVelocity(body:getVelocity(), Vec3f(0, 0, 0))
end

---The station shot: starts the flight, and follows it to where the drive stops and is refused.
local function flyAtStation(game, data)
    local ship, shot = game.playerShip, data.station
    local body, profile = ship:get(PhysicsComponents.RigidBody):getRigidBody(), ConstructComponents.FlightProfile.ProfileOf(ship)
    local gap = FlightProfileHelper.stationGap(profile, body:getBoundingRadius())
    local drive, top = ship:get(ConstructComponents.TravelDrive), profile.maxSpeed
    if shot.phase == "start" then
        if data.t < START_S then return end
        local p, best, bestD = body:getPos(), nil, math.huge
        for _, station in ipairs(SpawnerSystem:getStations()) do
            local at = station.entity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
            if p:distance(at) < bestD then best, bestD = station, p:distance(at) end
        end
        if not best then return end
        -- On the side it is on already, its nose at the station.
        local hull = best.entity:get(PhysicsComponents.RigidBody)
        local at = hull:getRigidBody():getPos()
        local x, y, z = (p.x - at.x) / bestD, (p.y - at.y) / bestD, (p.z - at.z) / bestD
        local from = hull:getRadius() + gap + STATION_FROM_S * top
        body:setPos(Position(at.x + x * from, at.y + y * from, at.z + z * from))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        shot.phase, shot.fastest, shot.target = "charge", 0, hull
        Log.Info("[JumpDrive] station: at %s from %.0f s of flight before its space, which is %.1f s wide", best.name,
            STATION_FROM_S, gap / top)
        return
    end
    -- As a player who keeps the nose on it, wherever the mouse is.
    lookAt(body, shot.target:getRigidBody():getPos())
    -- The first time a step after the ship is placed, once the drive knows where it is.
    if shot.phase == "charge" then
        if drive:getState() == "idle" then game.player:toggleDrive() end
        if drive:getState() == "active" then shot.phase = "fly" end
        return
    end
    local speed = body:getSpeed()
    local ahead = GravityWellSystem:distanceToStation(body:getPos(), body:getRot():getForward(), gap)
    if shot.phase == "fly" then
        shot.fastest = math.max(shot.fastest, speed)
        if not shot.seen and ahead < AHEAD_S * speed and speed > 2 * top then
            shot.seen = true
            picture(game, "the station ahead")
        end
        if drive:getState() == "active" then
            shot.before = speed
            return
        end
        shot.phase, shot.t = "stopped", data.t
        Log.Info("[JumpDrive] station: the drive stops at %.2f times the ship's top speed (%.0f at the fastest), %.1f s of flight inside its space",
            shot.before / top, shot.fastest / top, GravityWellSystem:wayFromStations(body:getPos(), gap) / top)
        picture(game, "the drive stopped")
    elseif shot.phase == "stopped" and data.t >= shot.t + PRESS_AGAIN_S then
        shot.phase = "refused"
        local left = gap - GravityWellSystem:wayFromStations(body:getPos(), gap)
        Log.Info("[JumpDrive] station: %.0f s later at %.2f times its top speed, %.1f s of flight from its hull", PRESS_AGAIN_S,
            speed / top, left / top)
        game.player:toggleDrive()
        Log.Info("[JumpDrive] station: the drive is %s when asked for there", drive:getState())
        picture(game, "the drive refused")
        shot.lastFrame = game.frameCount and game.frameCount + 2 * PICTURE_FRAMES
    elseif shot.phase == "refused" and game.capturePath and game.frameCount >= shot.lastFrame then
        game:quit()
    end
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

---The observer shots' view, once the star's direction is known: square to the side of the way the
---ships fly, on the star's side (the star behind the camera) and a little above, so the ships cross
---the view; the hauler on the far side of the player's ship from it, a little ahead.
local function observerView(game, data)
    local rot = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getRot()
    local f, ri, u = rot:getForward(), rot:getRight(), rot:getUp()
    local star = CameraManager:getStarDir()
    local side = (star.x * ri.x + star.y * ri.y + star.z * ri.z) >= 0 and 1 or -1
    local cs, sn = math.cos(ANGLE), math.sin(ANGLE)
    local cx = side * ri.x * cs + f.x * sn + 0.15 * u.x
    local cy = side * ri.y * cs + f.y * sn + 0.15 * u.y
    local cz = side * ri.z * cs + f.z * sn + 0.15 * u.z
    local l = math.sqrt(cx * cx + cy * cy + cz * cz)
    data.orbitAngles = { math.atan2(cx / l, cz / l), math.asin(cy / l) }
    if data.observer == 'fleet' then
        data.fleet = {}
        local count = tonumber(os.getenv('LTHEORY_JUMP_FLEET')) or 12
        for i = 0, count - 1 do
            local col, row = i % 4, math.floor(i / 4)
            data.fleet[#data.fleet + 1] = spawnHauler(game, -6 * side - row * 5, (col - 1.5) * 4, 6 + col * 2,
                "Fleet " .. (i + 1))
        end
        if os.getenv('LTHEORY_JUMP_RIDE') == '1' then
            local middle = data.fleet[math.min(#data.fleet, 6)]
            local distances = game:orbitDistances(middle:get(PhysicsComponents.RigidBody):getRadius())
            distances.distance = distances.distance * 3
            game:setOrbitFocus(middle, distances)
        end
    elseif data.observer == 'cruise' then
        local seed = tonumber(os.getenv('LTHEORY_JUMP_HULL_SEED'))
        data.jumper = spawnHauler(game, -6 * side, 0, 30, "Cruiser", os.getenv('LTHEORY_JUMP_KIND') or "Hauler", seed)
        local r = data.jumper:get(PhysicsComponents.RigidBody):getRadius()
        game:setOrbitFocus(data.jumper, game:orbitDistances(r))
        Log.Info("[JumpDrive] cruiser %s, radius %.4f", os.getenv('LTHEORY_JUMP_KIND') or "Hauler", r)
    elseif data.observer == 'leave' then
        data.jumper = spawnHauler(game, -4 * side, 0, 3, "Jumper")
    elseif data.observer == 'approach' then
        data.approacher = spawnHauler(game, -4 * side, 0, APPROACH_FROM, "Approaching")
        data.approacher:get(PhysicsComponents.RigidBody):getRigidBody()
            :setRot(Quat.FromLook(Vec3f(-f.x, -f.y, -f.z), Vec3f(u.x, u.y, u.z)))
    end
    data.observer = nil
end

---The approach shot's hauler under its drive: held to the speed that brings it in in `APPROACH_S`,
---and switched off where its drop out ends just ahead of the player's ship.
local function flyApproach(game, data)
    local ship = data.approacher
    local drive = ship:get(ConstructComponents.TravelDrive)
    local input = ship:get(ConstructComponents.ControlInput)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local rbc = game.playerShip:get(PhysicsComponents.RigidBody)
    local r = rbc:getRadius()
    local span = (APPROACH_FROM - APPROACH_TO) * r
    input:setDriveSpeedCap(span / APPROACH_S / profile.maxSpeed)
    if drive:getState() ~= "active" then
        if drive:getState() == "idle" and data.dropped and not data.settledLogged and data.t > data.dropped + 1 then
            data.settledLogged = true
            local p = ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
            local q = rbc:getRigidBody():getPos()
            local f = rbc:getRigidBody():getRot():getForward()
            Log.Info("[JumpDrive] approach settled %.1f radii ahead of the player's ship",
                ((p.x - q.x) * f.x + (p.y - q.y) * f.y + (p.z - q.z) * f.z) / r)
        end
        return
    end
    -- How far it still has to go, along the player's forward (it flies back along it).
    local f = rbc:getRigidBody():getRot():getForward()
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, q = body:getPos(), rbc:getRigidBody():getPos()
    local ahead = ((p.x - q.x) * f.x + (p.y - q.y) * f.y + (p.z - q.z) * f.z) - APPROACH_TO * r
    local v = body:getSpeed()
    -- The drop out covers about a quarter of its speed times its length beyond its own top speed;
    -- its brakes lag the curve a little, hence the margin.
    local cfg = Config.game.travelDrive
    if ahead <= 1.62 * v * cfg.snapOutS / 4 + v / 60 then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
        data.dropped = data.t
        Log.Info("[JumpDrive] approach drops out %.1f radii short, at %.0f radii a second", ahead / r, v / r)
    end
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.t then return end
    if CLEAN then game.hudHidden = true end
    -- The star's direction is set once the scene is lit; until then it is straight up.
    local star = CameraManager:getStarDir()
    if data.observer and data.frames >= 10 and math.abs(star.y) < 0.999 then observerView(game, data) end
    if data.orbitAngles then game.player:setOrbitAngles(data.orbitAngles[1], data.orbitAngles[2]) end
    if FIRST_PERSON and SHOT == 'player' and game.player:getMode() ~= Enums.CameraMode.FirstPerson then
        game.player:setMode(Enums.CameraMode.FirstPerson)
    end
    if data.stormShot and not data.placed then
        data.placed = placeByStorm(game)
    end
    -- A step is at most a tenth of a second: the first one, run without a capture's fixed step, holds
    -- all of the loading.
    dt = math.min(dt, 0.1)
    local before = data.t
    data.t, data.frames = data.t + dt, data.frames + 1
    local drop = START_S + Config.game.travelDrive.chargeRequired + DROP_S
    if SHOT == 'player' and before < drop and data.t >= drop then
        game.playerShip:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
    if data.jumper and HITS > 0 and math.floor(before / HIT_EVERY_S) < math.floor(data.t / HIT_EVERY_S) then
        -- Only told, not dealt: the ship stays whole.
        local health = data.jumper:get(CoreComponents.Health)
        DamageEvents:report(data.jumper.id, nil, health:getMaxHealth() * HITS, 0, false)
    end
    if data.watch then watchPush(data, dt) end
    if data.station then flyAtStation(game, data) end
    if data.approacher and Registry:hasEntity(data.approacher) then flyApproach(game, data) end
    if before < START_S and data.t >= START_S then
        if data.approacher then
            data.approacher:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Engage)
        elseif data.fleet then
            for _, ship in ipairs(data.fleet) do
                ship:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Engage)
            end
        elseif data.jumper then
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
