-- Station life testbed: the nearest station of the default scenario's star system, with its moving
-- parts (habitat rings, `StationMotionSystem`) checked and in view (the nearest station when none has
-- any). The HUD is hidden. Checks, logged as `[StationLife]` lines and a summary, on every moving part
-- of every station:
--   - it sits on its station's pivot (the station's body placed at its pivot);
--   - between two samples it turned by the rate that pulls its gravity at its rim (`rateOf`), about its
--     own axis, relative to the station; one that swings turned to and fro no farther than its swing, and
--     one on rails is no farther along its axis than its run (`slide`), and moved;
-- and of the drones (`StationDroneSystem`) round the station in view, except from far off: some are flying,
-- none farther out than their arcs swing.
--
--   LTHEORY_STATION_VIEW=axis   (default) down the station's axis: the rings turn face-on
--   LTHEORY_STATION_VIEW=side   across the axis
--   LTHEORY_STATION_VIEW=far    down the axis from far away (a few dozen radii)
--   LTHEORY_STATION_VIEW=port   out along its first pier's docking port: the hangar's mouth
--   LTHEORY_STATION_VIEW=oblique from above and across: a station grown flat round its axis, three-quarter
--   LTHEORY_STATION_VIEW=lit    from the star's side, a little across (front-lit)
--   LTHEORY_STATION_VIEW=night  from its night side, toward the star
--   LTHEORY_STATION_VIEW=top    above its sunlit face, 55 degrees off its axis: a flat station
--   LTHEORY_STATION_FACE_SUN=1  with `top`: the station turned so its face takes the star's light at 45
--                               degrees (a portrait; the checks after it do not hold)
--   LTHEORY_STATION_DIST=<k>    the camera's distance, in the station's radii
--   LTHEORY_STATION_SEED=<n>    the system's seed (another station)
--
--   LTHEORY_CAPTURE=ring.png LTHEORY_CAPTURE_FRAME=900 LTHEORY_CAPTURE_EXTRA_FRAMES=300,600 \
--       ./bin/ltr Testbeds/StationLife

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local DockingComponents   = require('Modules.Docking.Components')
local StationMotionSystem = require('Modules.Constructs.Systems.StationMotionSystem')
local SimClock            = require('Shared.Helpers.SimClock')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')

---@class StationLifeTestbed: LimitTheoryRedux
local StationLife = Subclass("StationLifeTestbed", Game)

local VIEW = os.getenv('LTHEORY_STATION_VIEW') or 'axis'
local FACE_SUN = os.getenv('LTHEORY_STATION_FACE_SUN') == '1'
local DIST = tonumber(os.getenv('LTHEORY_STATION_DIST'))
-- Frames at which the parts are sampled, and the last frame (the test then quits).
local SAMPLE_A, SAMPLE_B, LAST_FRAME = 240, 480, 1500
-- How far off a part may be: its place (a share of the station's radius) and its angle (radians).
local PLACE_TOLERANCE, ANGLE_TOLERANCE = 1e-3, 0.02

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.name = "Station Life Testbed"
scenario.economyDensity = 1

local function bodyOf(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

---The station with the most moving parts, the nearest to the player's ship of those, and its parts.
local function nearestWithParts(game)
    local partsOf = {}
    for entity in Registry:view(ConstructComponents.StationPart) do
        local station = entity:get(ConstructComponents.StationPart).station
        partsOf[station] = partsOf[station] or {}
        table.insert(partsOf[station], entity)
    end
    local p = bodyOf(game.playerShip):getPos()
    local best, bestD = nil, math.huge
    for station in pairs(partsOf) do
        local body = bodyOf(station)
        if body then
            local q = body:getPos()
            -- The most moving parts first (rings and a radar), then the nearest
            local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2 - #partsOf[station] * 1e30
            if d < bestD then best, bestD = station, d end
        end
    end
    -- None with moving parts (no ring of its own turns): the nearest station.
    if not best then
        for station in Registry:view(ConstructComponents.SpaceStation) do
            local body = bodyOf(station)
            if body then
                local q = body:getPos()
                local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2
                if d < bestD then best, bestD = station, d end
            end
        end
    end
    return best, best and partsOf[best] or {}
end

---The orbit camera on `station`, `k` of its radii away, looking along `dir` (world, unit).
local function view(game, station, dir, k)
    local radius = bodyOf(station):getBoundingRadius()
    local distances = game:orbitDistances(radius)
    local dist = (DIST or k) * radius
    distances.distance = dist
    distances.minDistance = math.min(distances.minDistance, dist)
    distances.maxDistance = math.max(distances.maxDistance, dist)
    game:setOrbitFocus(station, distances)
    game.player:setOrbitAngles(math.atan2(dir.x, dir.z), math.asin(math.max(-1, math.min(1, dir.y))))
    Log.Info("[StationLife] view %s: radius %.1f, camera %.1f radii away", VIEW, radius, DIST or k)
end

---A part's turn about its axis relative to its station (radians, -pi..pi), and how far that rotation
---leans off the axis (the length of its vector part across the axis: 0 when it turns about it alone).
local function turnOf(part, station)
    local q = bodyOf(station):getRot():inverse():mul(bodyOf(part):getRot())
    local a = part:get(ConstructComponents.StationPart).axis
    local s = q.x * a.x + q.y * a.y + q.z * a.z
    local lean = math.sqrt((q.x - s * a.x) ^ 2 + (q.y - s * a.y) ^ 2 + (q.z - s * a.z) ^ 2)
    return 2 * math.atan2(s, q.w), lean
end

---How far along its axis a part is from its pivot (the station mesh's units).
local function runOf(entity, station)
    local part, body = entity:get(ConstructComponents.StationPart), bodyOf(station)
    local s, p, q = body:getScale(), body:getPos(), bodyOf(entity):getPos()
    local a, v = body:getRot():mulV(part.axis), part.pivot
    local at = body:getRot():mulV(Vec3f(v.x * s, v.y * s, v.z * s))
    return ((q.x - p.x - at.x) * a.x + (q.y - p.y - at.y) * a.y + (q.z - p.z - at.z) * a.z) / s
end

local function wrap(a)
    return (a + math.pi) % (2 * math.pi) - math.pi
end

scenario.setup = function(game)
    if Scenarios.default.setup then Scenarios.default.setup(game) end
    game.scenarioData.frames = 0
    game.scenarioData.passed, game.scenarioData.failed = 0, 0
    game.hudHidden = true
end

local function check(data, ok, fmt, ...)
    local line = string.format(fmt, ...)
    if ok then
        data.passed = data.passed + 1
        Log.Info("[StationLife] PASS %s", line)
    else
        data.failed = data.failed + 1
        Log.Warn("[StationLife] FAILED %s", line)
    end
end

scenario.update = function(game, dt)
    local data = game.scenarioData
    if not data.frames then return end
    data.frames = data.frames + 1
    if not data.placed and game.playerShip and data.frames > 30 then
        local body = bodyOf(game.playerShip)
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        data.station, data.parts = nearestWithParts(game)
        local n, stations = 0, {}
        for entity in Registry:view(ConstructComponents.StationPart) do
            local st = entity:get(ConstructComponents.StationPart).station
            n = n + 1
            stations[st.id] = (stations[st.id] or 0) + 1
        end
        for id, count in pairs(stations) do Log.Info("[StationLife] station %s: %d parts", tostring(id), count) end
        local stationCount = 0
        for _ in Registry:view(ConstructComponents.SpaceStation) do stationCount = stationCount + 1 end
        Log.Info("[StationLife] %d parts on %d stations", n, stationCount)
        check(data, data.station ~= nil, "a station with moving parts: %d parts", #data.parts)
        if data.station then
            -- A flat station's portrait: turned so its face takes the star's light at 45 degrees (a station
            -- may lie edge-on to its star, where no flat face shows). Only for the picture: nothing else
            -- in the testbed is checked after it.
            local sunNow = CameraManager:getStarDir()
            if VIEW == 'top' and FACE_SUN and sunNow then
                local body = bodyOf(data.station)
                local axis = body:getRot():mulV(Vec3f(0, 0, 1))
                local d = sunNow.x * axis.x + sunNow.y * axis.y + sunNow.z * axis.z
                local p = Vec3f(axis.x - sunNow.x * d, axis.y - sunNow.y * d, axis.z - sunNow.z * d)
                if p:length() < 1e-4 then p = Vec3f(0, 1, 0) end
                p = p:normalize()
                local a = Vec3f(p.x - sunNow.x, p.y - sunNow.y, p.z - sunNow.z):normalize()
                local up = Vec3f(p.x + sunNow.x, p.y + sunNow.y, p.z + sunNow.z):normalize()
                body:setRot(Quat.FromLookUp(Vec3f(-a.x, -a.y, -a.z), up))
            end
            local rot = bodyOf(data.station):getRot()
            local axis = rot:mulV(Vec3f(0, 0, 1))
            local dir = VIEW == 'side' and rot:mulV(Vec3f(1, 0, 0)) or Vec3f(-axis.x, -axis.y, -axis.z)
            if VIEW == 'oblique' then dir = rot:mulV(Vec3f(0.75, 0.25, -0.6)):normalize() end
            -- Looking along the star's light puts the camera on the star's side (lit); against it, on the
            -- night side.
            local sun = CameraManager:getStarDir()
            if (VIEW == 'lit' or VIEW == 'night') and sun then
                local k = VIEW == 'lit' and 1 or -1
                local o = rot:mulV(Vec3f(0.75, 0.25, -0.6)):normalize()
                dir = Vec3f(k * sun.x + o.x * 0.45, k * sun.y + o.y * 0.45, k * sun.z + o.z * 0.45):normalize()
            end
            -- A flat station from above its sunlit face, 55 degrees off its axis and toward the star's side.
            if VIEW == 'top' and sun then
                local d = sun.x * axis.x + sun.y * axis.y + sun.z * axis.z
                local n = d < 0 and axis or Vec3f(-axis.x, -axis.y, -axis.z)
                local t = Vec3f(sun.x - axis.x * d, sun.y - axis.y * d, sun.z - axis.z * d)
                if t:length() < 1e-4 then t = rot:mulV(Vec3f(1, 0, 0)) end
                t = t:normalize()
                dir = Vec3f(-n.x * 0.57 + t.x * 0.82, -n.y * 0.57 + t.y * 0.82, -n.z * 0.57 + t.z * 0.82):normalize()
            end
            local dock = data.station:get(DockingComponents.DockingPorts)
            local port = dock and (dock:getPort(3) or dock:getPort(1))
            if VIEW == 'port' and port then
                local o = port.offsetRadii
                dir = rot:mulV(Vec3f(o.right, o.up, -o.forward)):normalize()
            end
            view(game, data.station, dir, VIEW == 'far' and 40 or 2.2)
        end
        data.placed = true
    end
    if data.station and (data.frames == SAMPLE_A or data.frames == SAMPLE_B) then
        local t = SimClock:now()
        local stationBody = bodyOf(data.station)
        local scale = stationBody:getScale()
        for i, entity in ipairs(data.parts) do
            local part = entity:get(ConstructComponents.StationPart)
            local turn, lean = turnOf(entity, data.station)
            local along = runOf(entity, data.station)
            check(data, lean <= 1e-3, "part %d turns about its station's axis alone: leans %.4f", i, lean)
            if data.frames == SAMPLE_A then
                part.sampled = { t = t, turn = turn, along = along }
                local p = stationBody:getPos()
                local at = stationBody:getRot():mulV(Vec3f(part.pivot.x * scale, part.pivot.y * scale,
                    part.pivot.z * scale))
                local q = bodyOf(entity):getPos()
                local off = math.sqrt((q.x - p.x - at.x) ^ 2 + (q.y - p.y - at.y) ^ 2 + (q.z - p.z - at.z) ^ 2)
                -- One on rails is off its pivot by what it has run
                if part.slide then off = math.abs(off - math.abs(along) * scale) end
                local radius = stationBody:getBoundingRadius()
                check(data, off <= PLACE_TOLERANCE * radius, "part %d on its pivot: off by %.4f radii", i,
                    off / radius)
            elseif part.swing then
                check(data, math.abs(turn) <= part.swing + ANGLE_TOLERANCE and turn ~= part.sampled.turn,
                    "part %d swings %.2f rad either way: at %.3f, then %.3f", i, part.swing, part.sampled.turn, turn)
            elseif part.slide then
                check(data, math.abs(along) <= part.slide * 1.01 and along ~= part.sampled.along,
                    "part %d runs %.3f either way: at %.3f, then %.3f", i, part.slide, part.sampled.along, along)
            else
                local rate = StationMotionSystem.rateOf(part, scale)
                local expected = part.sign * rate * (t - part.sampled.t)
                local turned = turn - part.sampled.turn
                local miss = math.abs(wrap(turned - expected))
                check(data, rate > 0 and miss <= ANGLE_TOLERANCE,
                    "part %d turns at %.4f rad/s (%.2f g, period %.0f s): turned %.3f rad, expected %.3f",
                    i, rate, part.gravity, 2 * math.pi / math.max(rate, 1e-9), wrap(turned), wrap(expected))
            end
        end
    end
    -- From far off no drone flies (only the stations near the camera have them)
    if data.station and data.frames == SAMPLE_B and VIEW ~= 'far' then
        local body = bodyOf(data.station)
        local p, radius = body:getPos(), body:getBoundingRadius()
        local flying, farthest = 0, 0
        for drone in Registry:view(ConstructComponents.StationDrone) do
            if drone:get(require('Modules.Rendering.Components').Render):isVisible() then
                local q = bodyOf(drone):getPos()
                local d = math.sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2) / radius
                -- Only this station's: another's drones are far off
                if d < 3 then
                    flying = flying + 1
                    farthest = math.max(farthest, d)
                end
            end
        end
        -- No farther than the arcs swing: 1.12 times the farthest bay from the axis, at a bay's height
        local reach, height = 0, 0
        for _, port in ipairs(data.station:get(DockingComponents.DockingPorts):getPorts()) do
            local a = port.approachRadii
            if not port.berth then
                reach = math.max(reach, math.sqrt(a.right * a.right + a.up * a.up))
                height = math.max(height, math.abs(a.forward))
            end
        end
        local limit = math.sqrt((reach * 1.12) ^ 2 + height * height) + 0.05
        check(data, flying > 0 and farthest < limit,
            "drones flying round the station: %d, the farthest %.2f radii out (the arcs reach %.2f)", flying, farthest,
            limit)
    end
    if data.frames == LAST_FRAME and not data.reported then
        data.reported = true
        Log.Info("[StationLife] StationLifeTest: %d checks passed, %d failed", data.passed, data.failed)
        if not os.getenv('LTHEORY_CAPTURE') then
            game:quit(data.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
        end
    end
end

scenario.overlayLines = function(game)
    return { "Station Life Testbed: " .. VIEW }
end

StationLife.autostartScenario = scenario
StationLife.autostartSeed = tonumber(os.getenv('LTHEORY_STATION_SEED')) or 1

return StationLife
