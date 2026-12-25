local Registry             = require("Core.ECS.Registry")
local CameraManager        = require("Modules.Cameras.Managers.CameraManager")
local CinematicShot        = require("Modules.Cameras.Managers.CinematicShot")
local FilmCamera           = require("Modules.Cameras.Managers.FilmCamera")
local StationOrbit         = require("Modules.Cameras.Managers.StationOrbit")
local CelestialComponents  = require("Modules.CelestialObjects.Components")
local AsteroidFieldSystem  = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local ConstructComponents  = require("Modules.Constructs.Components")
local DockingComponents    = require("Modules.Docking.Components")
local NavComponents        = require("Modules.Navigation.Components")
local PhysicsComponents    = require("Modules.Physics.Components")
local RenderComponents     = require("Modules.Rendering.Components")
local CameraActions        = require("Input.ActionBindings.CameraActions")
local DockPath             = require("Shared.Helpers.DockPath")
local ScaleConfig          = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/cameras.md

local V, ease, direction = CinematicShot.vec, CinematicShot.ease, StationOrbit.direction
local Phase = Enums.DockingPhase
local DEG = math.pi / 180
-- Seconds of film one frame moves at most.
local MAX_DT = 0.1
-- Longer than this without a frame of the view (the map was open): what changed meanwhile is cut to.
local GAP_S = 1
-- How fast the glide goes over what the camera still did when the view took it (seconds it coasts).
local COAST_S = 0.7
-- Once the player has the ship again, the glide back ends within this, and this much more by the square of
-- how much of it is left (a station that died released the ship with all of it to go).
local HAND_OVER_S, HAND_OVER_MORE_S = 1.2, 4
-- The glide back swings round the ship when it starts farther from it than this (its radii), fully from
-- twice as far; from nearer it is as good as in the cockpit.
local SWING_FROM = 1.5
-- Before that it goes round the station until the ship is within this of the way to it, degrees, where the
-- straight way there is clear of the station.
local SAME_SIDE = 50
-- Where a hull stands in its way it swings out by one of these, station radii, the first that is clear
-- with this much room, looked at this many points along this much of it: by the rest the ship, still in
-- its port as the glide starts, is out from the hull.
local SWELLS, SWELL_ROOM, SWELL_POINTS, SWELL_UNTIL = { 0, 0.06, 0.12, 0.2, 0.3, 0.45, 0.6 }, 0.01, 32, 0.65
-- The most it turns, degrees a second, where the ship passes close by the camera.
local MOST_TURN = 110
-- The rocks and the reach (station radii) looked at round the station, and the room kept to each body.
local ROCKS, REACH = 48, 14
local ROOM, WORLD_ROOM = 1.15, 1.03
-- What the camera bindings read from a stick at full tilt.
local STICK_FULL = 3

--- The station view: while the player's ship is docked, a camera that circles the station it is docked at
--- (`StationOrbit`), in place of the flight view behind the docked ship. It is taken as the ship touches
--- down in its port, before it turns round there: from where the flight's camera is, the view glides out
--- and round the station into the orbit. In an asteroid base's cave it first backs out the way the ship
--- came in. When the ship leaves, the view glides back to the flight's camera behind it (at a cave once the
--- ship is on its way out of the mouth), and the flight goes on. Nothing is cut, unless the glide wasn't
--- seen (the map was open).
---
--- It follows the docking by itself (`DockingComponent`); the game state calls `update` once a frame before
--- the scene renders, and `reset` when the scene goes. `GameState.ui.stationView` turns it off.
---@class StationViewSystem
local StationViewSystem = Class("StationViewSystem", function(self)
    self.film = FilmCamera("StationCamera")
    self:clear()
end)

---@private
function StationViewSystem:clear()
    ---@type StationOrbit|nil
    self.orbit = nil
    self.stationId = nil
    self.radius = 0
    -- The station's middle, kept when it is gone.
    self.centre = nil
    -- The glide in: where it started (from the middle), its clock and length, the way out of a cave.
    self.start, self.inS, self.inLength, self.cave = nil, 0, 1, nil
    -- The glide back: how far it is (0..1; nil: not leaving) and how fast it goes.
    self.back, self.backRate, self.handOver = nil, 0, nil
    -- How much of the glide back goes round the ship (0..1).
    self.swing = nil
    -- How much of the way round the station to the ship's side it goes (0..1).
    self.aside = nil
    -- How far the glide back swings out over the station, its radii (`SWELLS`).
    self.swell = nil
    -- Which way the glide back looked last.
    self.looked = nil
    self.turns = {}
end

---@return boolean active Whether the view is the station's (the glides included)
function StationViewSystem:isActive()
    return self.orbit ~= nil
end

---@return boolean settled Whether the camera is in its orbit, with neither glide under way
function StationViewSystem:isSettled()
    return self.orbit ~= nil and self.back == nil and self.inS >= self.inLength
end

--- How much of the view is the station's: 0 in flight, 1 in the orbit, between them in the glides. What
--- helps the pilot fades with it.
---@return number share
function StationViewSystem:getShare()
    if not self.orbit then return 0 end
    return ease(self.inS / math.max(self.inLength, 1e-3) * 2) * (1 - ease((self.back or 0) * 2 - 1))
end

--- Forgets the view (its camera goes with the scene).
function StationViewSystem:reset()
    self:clear()
    self.seen, self.updatedAt = nil, nil
    self.film:reset()
end

-------------------------------------------------------------------------------
-- Angles. A pose is { eye (from the station's middle), yaw, pitch, roll, fov }.

---@param entity Entity|nil
---@return RigidBody|nil
local function bodyOf(entity)
    local cmp = entity and entity:get(PhysicsComponents.RigidBody)
    return cmp and cmp:getRigidBody() or nil
end

--- An angle's nearest turn to `near`.
local function turnNear(angle, near)
    return near + (angle - near + math.pi) % (2 * math.pi) - math.pi
end

--- The level right and up of a view along `forward`.
local function levelAxes(forward)
    local right = V.norm(V.cross(forward, { x = 0, y = 1, z = 0 }), { x = 1, y = 0, z = 0 })
    return right, V.cross(right, forward)
end

---@param forward table
---@param up table
---@return number yaw, number pitch, number roll
local function anglesOf(forward, up)
    local right, level = levelAxes(forward)
    return math.atan2(forward.x, forward.z), math.asin(math.max(-1, math.min(1, forward.y))),
        math.atan2(V.dot(up, right), V.dot(up, level))
end

---@param yaw number
---@param pitch number
---@param roll number
---@return table forward, table up
local function axesOf(yaw, pitch, roll)
    local forward = direction(yaw, pitch)
    local right, level = levelAxes(forward)
    return forward, V.add(V.scale(level, math.cos(roll)), V.scale(right, math.sin(roll)))
end

--- `a` turned to `b` by `k` the way it has turned so far: `key` remembers the difference, so an angle that
--- passes half a turn while the glide runs doesn't flip to the other way round.
---@private
function StationViewSystem:turn(key, a, b, k)
    local off = turnNear(b - a, self.turns[key] or 0)
    self.turns[key] = off
    return a + off * k
end

-------------------------------------------------------------------------------
-- The flight's camera

--- Where the player's own camera is and looks now, from the station's middle. Its controller follows the
--- ship though the view is not its own.
---@private
---@param player PlayerController
---@param dt number
---@return table pose
function StationViewSystem:flightPose(player, dt)
    CameraManager:setFovOverride(nil)
    local controller = player:getActiveController()
    local enabled = controller:isEnabled()
    if not enabled then controller:enable() end
    controller:onPreRender(dt)
    if not enabled then controller:disable() end
    local at, rot = controller:getPosition(), controller:getRotation()
    local f, u = rot:getForward(), rot:getUp()
    local c = self.centre
    local yaw, pitch, roll = anglesOf({ x = f.x, y = f.y, z = f.z }, { x = u.x, y = u.y, z = u.z })
    return { eye = { x = at.x - c.x, y = at.y - c.y, z = at.z - c.z }, yaw = yaw, pitch = pitch, roll = roll,
        fov = CameraManager:getFov() }
end

--- Whether the ship has come to its place in the port: it is about to turn round there, or a cave's last
--- leg begins (where it turns too). A ship that backs into a large berth is watched from its ring on: the
--- flight's camera would back into the hull behind it.
---@param docking DockingComponent
---@param station Entity
---@param radius number
---@return boolean
local function touchesDown(docking, station, radius)
    if docking:getPhase() == Phase.Docked then return true end
    if docking:getPhase() ~= Phase.Entering then return false end
    local port = station:get(DockingComponents.DockingPorts):getPort(docking:getPort())
    if port.berth then return true end
    if port.pathRadii then
        local cave, last, o = docking.cave, port.pathRadii[#port.pathRadii], port.offsetRadii
        if not cave or not last then return false end
        local leg = math.sqrt((last.right - o.right) ^ 2 + (last.up - o.up) ^ 2 + (last.forward - o.forward) ^ 2)
        return cave.s[#cave.s] - cave.s[docking.cursor or 1] <= leg * radius
    end
    return docking.progress * docking.duration >= docking.duration - (docking.turnS or 0)
end

-------------------------------------------------------------------------------
-- Opening

--- What stands round the station, from its middle: the planets and moons, the stations near it and the
--- rocks nearest it.
---@param station Entity
---@param centre table
---@param radius number
---@return StationOrbitBody[]
local function bodiesRound(station, centre, radius)
    local bodies = {}
    local function add(p, r, room, world)
        local at = { x = p.x - centre.x, y = p.y - centre.y, z = p.z - centre.z }
        if world or V.len(at) - r < REACH * radius then
            bodies[#bodies + 1] = { at = at, radius = r * room, world = world }
        end
    end
    for _, kind in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon }) do
        for entity in Registry:view(kind) do
            local transform = entity:get(PhysicsComponents.Transform)
            if transform then add(transform:getPos(), transform:getScale(), WORLD_ROOM, true) end
        end
    end
    for other in Registry:view(ConstructComponents.SpaceStation) do
        local body = other.id ~= station.id and bodyOf(other)
        if body then add(body:getPos(), body:getBoundingRadius(), ROOM) end
    end
    local rocks = {}
    for i = 1, AsteroidFieldSystem:nearestRocks(centre.x, centre.y, centre.z, ROCKS, rocks) do
        local rock = rocks[i]
        local ox, oy, oz = AsteroidFieldSystem.originOf(rock.belt)
        add({ x = ox + rock.rock.px, y = oy + rock.rock.py, z = oz + rock.rock.pz }, rock.rock.scale or 0, ROOM)
    end
    return bodies
end

--- The way to the nearest star, or nil without one.
---@param centre table
---@return table|nil
local function lightAt(centre)
    local best, bestD = nil, math.huge
    for star in Registry:view(CelestialComponents.Star) do
        local transform = star:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            local to = { x = p.x - centre.x, y = p.y - centre.y, z = p.z - centre.z }
            local d = V.len(to)
            if d < bestD then best, bestD = to, d end
        end
    end
    return best and V.norm(best)
end

--- The camera's way out of a cave: from where it is back through the tunnel to past the gate, and the time
--- it takes to the gate and in all. Nil at a port with no path.
---@private
---@param station Entity
---@param port DockingPort
---@return table|nil
function StationViewSystem:wayOut(station, port)
    local path = port.pathRadii
    if not path then return nil end
    local rot, radius = bodyOf(station):getRot(), self.radius
    local function point(offset)
        local w = rot:mulV(Vec3f(offset.right * radius, offset.up * radius, -offset.forward * radius))
        return { w.x, w.y, w.z }
    end
    local from = { self.start.eye.x, self.start.eye.y, self.start.eye.z }
    local gate, top = point(path[1]), point(port.approachRadii)
    -- Past the gate it goes on along the line out by a share of the station's radius.
    local line = DockPath.sub(top, gate)
    local far = math.min(1, 0.6 * radius / math.max(DockPath.len(line), 1e-12))
    local past = { gate[1] + line[1] * far, gate[2] + line[2] * far, gate[3] + line[3] * far }
    local points = { from }
    for i = #path, 1, -1 do
        local at = point(path[i])
        local outer = i > 1 and point(path[i - 1]) or past
        -- (Not back in to a point the camera is already outside of.)
        if DockPath.dot(DockPath.sub(at, from), DockPath.sub(outer, at)) > 0 then points[#points + 1] = at end
    end
    points[#points + 1] = past
    local curve = DockPath.sample(points, 0.02 * radius)
    local gateS = curve.s[curve.knots[#points - 1]]
    local seconds = Math.Clamp(1.9 * curve.total / ScaleConfig:toGameUnits(self.cfg.caveSpeed, "starSystem"), 4, 14)
    -- When it is at the gate: from there on it goes round to its orbit too.
    local gateAt = 0
    while gateAt < 1 and ease(gateAt) * curve.total < gateS do gateAt = gateAt + 0.01 end
    return { curve = curve, seconds = seconds, gateS = gateAt * seconds, cursor = 1 }
end

--- Takes the view: composes the orbit, and glides to it from where the camera is, or is there at once
--- with `cut`.
---@private
---@param station Entity
---@param docking DockingComponent
---@param cut boolean
function StationViewSystem:open(station, docking, cut)
    self.cfg = Config.render.stationView
    local body = bodyOf(station)
    local p, radius = body:getPos(), body:getBoundingRadius()
    self.stationId, self.radius = station.id, radius
    self.centre = { x = p.x, y = p.y, z = p.z }

    local port = station:get(DockingComponents.DockingPorts):getPort(docking:getPort())
    local rot, a = body:getRot(), port.approachRadii
    local out = rot:mulV(Vec3f(a.right, a.up, -a.forward))
    self.side = V.norm({ x = out.x, y = out.y, z = out.z })
    self.orbit = StationOrbit({ radius = radius, bodies = bodiesRound(station, self.centre, radius),
        light = lightAt(self.centre), side = self.side })

    local eye, rotation = CameraManager:getEye(), CameraManager:getViewRot()
    local f, u = rotation:getForward(), rotation:getUp()
    local yaw, pitch, roll = anglesOf({ x = f.x, y = f.y, z = f.z }, { x = u.x, y = u.y, z = u.z })
    self.start = { eye = { x = eye.x - p.x, y = eye.y - p.y, z = eye.z - p.z }, yaw = yaw, pitch = pitch, roll = roll,
        fov = CameraManager:getFov() }
    self.coast = self.seen and self.seen.velocity or { x = 0, y = 0, z = 0 }

    self.inS, self.turns = 0, {}
    if cut then
        self.cave, self.inLength = nil, 0
    else
        self.cave = self:wayOut(station, port)
        local turn = math.acos(math.max(-1, math.min(1, V.dot(self.cave and self.side or V.norm(self.start.eye),
            direction(self.orbit.azimuth, self.orbit.pitch))))) / math.pi
        self.round = self.cfg.glideIn + self.cfg.glideInTurn * turn
        self.inLength = (self.cave and self.cave.gateS or 0) + self.round
    end
    self.film:take()
    Log.Info("StationViewSystem: at %s, %s in %.1f s", tostring(station), cut and "cut" or "glides", self.inLength)
end

-------------------------------------------------------------------------------
-- The poses

--- Where the glide in starts from, as it moves on: the flight's last motion running out, or the way out of
--- the cave, looking back in.
---@private
---@return table eye, number yaw, number pitch, number roll
function StationViewSystem:base()
    local start = self.start
    local coast = V.scale(self.coast, COAST_S * (1 - math.exp(-self.inS / COAST_S)))
    local cave = self.cave
    if not cave then return V.add(start.eye, coast), start.yaw, start.pitch, start.roll end
    local curve = cave.curve
    local share = self.inS / cave.seconds
    local s = ease(share) * curve.total
    local i = cave.cursor
    while i < #curve.s - 1 and curve.s[i + 1] < s do i = i + 1 end
    cave.cursor = i
    local a, b = curve.pts[i], curve.pts[i + 1] or curve.pts[i]
    local t = Math.Clamp((s - curve.s[i]) / math.max((curve.s[i + 1] or s) - curve.s[i], 1e-12), 0, 1)
    local eye = { x = a[1] + (b[1] - a[1]) * t, y = a[2] + (b[2] - a[2]) * t, z = a[3] + (b[3] - a[3]) * t }
    -- It looks back along the curve, a little behind where it is, so a bend turns it gently.
    local j = math.max(1, i - 8)
    local back = curve.pts[j]
    local to = { x = back[1] - eye.x, y = back[2] - eye.y, z = back[3] - eye.z }
    local w = ease(share / 0.6)
    coast = V.scale(coast, 1 - w)
    if V.len(to) < 1e-9 then return V.add(eye, coast), start.yaw, start.pitch, start.roll end
    local yaw, pitch = anglesOf(V.norm(to), { x = 0, y = 1, z = 0 })
    return V.add(eye, coast), self:turn("cave", start.yaw, yaw, w), start.pitch + (pitch - start.pitch) * w,
        start.roll * (1 - w)
end

--- The view's pose without the glide back: the orbit, or on the way to it.
---@private
---@param aspect number
---@return table pose
function StationViewSystem:stationPose(aspect)
    local orbit, fov = self.orbit, self.cfg.fov
    local azimuth, height, distance = orbit:place()
    if self.inS >= self.inLength then
        local eye = V.scale(direction(azimuth, height), distance)
        local yaw, pitch = anglesOf(orbit:lookFrom(eye, fov, aspect), { x = 0, y = 1, z = 0 })
        return { eye = eye, yaw = yaw, pitch = pitch, roll = 0, fov = fov }
    end
    local from, yaw, pitch, roll = self:base()
    local u = math.max(0, self.inS - (self.cave and self.cave.gateS or 0)) / self.round
    -- Out first, then round: it is clear of the hull before it goes far along it.
    local away, round = ease(u / 0.85), ease((u - 0.06) / 0.94)
    local eye = self:between(from, azimuth, height, distance, away, round, "in")
    local limit = orbit:clear(V.norm(eye), V.len(eye))
    if limit < V.len(eye) and limit > V.len(from) then eye = V.scale(V.norm(eye), limit) end
    -- It turns to the station as soon as it goes.
    local k = ease(u / 0.8)
    fov = self.start.fov + (fov - self.start.fov) * ease(u)
    local toYaw, toPitch = anglesOf(orbit:lookFrom(eye, fov, aspect), { x = 0, y = 1, z = 0 })
    return { eye = eye, yaw = self:turn("look", yaw, toYaw, k), pitch = pitch + (toPitch - pitch) * k,
        roll = roll * (1 - k), fov = fov }
end

--- A point on the way round the station's middle from `from` to the angles and distance given: `away` of
--- the change of distance, `round` of the turn.
---@private
function StationViewSystem:between(from, azimuth, height, distance, away, round, key)
    local r = V.len(from)
    local at = V.scale(from, 1 / math.max(r, 1e-12))
    local a, h = math.atan2(at.x, at.z), math.asin(math.max(-1, math.min(1, at.y)))
    return V.scale(direction(self:turn(key, a, azimuth, round), h + (height - h) * round), r + (distance - r) * away)
end

--- The camera on its way back to the flight's, `p` of the way: in to the ship and round it to behind it.
---@private
---@param p number
---@param from table
---@param to table
---@param ship RigidBody
---@return table eye, table middle the ship's, fun(forward: number, above: number): table off, number last
function StationViewSystem:backEye(p, from, to, ship)
    local r = ship:getBoundingRadius()
    local rot, at, c = ship:getRot(), ship:getPos(), self.centre
    local ahead, up = rot:getForward(), rot:getUp()
    local middle = { x = at.x - c.x, y = at.y - c.y, z = at.z - c.z }
    local function off(forward, above)
        return { x = ahead.x * forward + up.x * above, y = ahead.y * forward + up.y * above,
            z = ahead.z * forward + up.z * above }
    end
    -- (From within the ship there is no way round it: it goes straight.)
    self.swing = self.swing or ease((V.len(V.sub(from.eye, middle)) / r - SWING_FROM) / SWING_FROM)

    -- Round the station to the ship's side of it.
    local side = V.norm(middle, V.norm(from.eye))
    if not self.aside then
        local apart = math.acos(math.max(-1, math.min(1, V.dot(V.norm(from.eye), side)))) / DEG
        self.aside = math.max(0, 1 - SAME_SIDE / math.max(apart, 1e-3))
    end
    local start = self:between(from.eye, math.atan2(side.x, side.z), math.asin(math.max(-1, math.min(1, side.y))), 0, 0,
        self.aside * ease(p / 0.6), "aside")
    local away = V.sub(start, middle)

    -- Round the ship to behind it, where the flight's camera is unless it looks out of the cockpit. It comes
    -- close first, so that it goes round between the ship and the station.
    local behind = V.sub(to.eye, middle)
    if V.dot(behind, off(1, 0)) > -r then behind = off(-3 * r, r) end
    local far, close = V.len(away), V.len(behind)
    local d = V.scale(behind, 1 / close)
    local distance = (far ^ (1 / 3) + (close ^ (1 / 3) - far ^ (1 / 3)) * ease(p / 0.85)) ^ 3
    local dir = V.norm(self:between(away, math.atan2(d.x, d.z), math.asin(math.max(-1, math.min(1, d.y))), close, 0,
        ease((p - 0.2) / 0.75), "back"))
    local last = ease((p - 0.7) / 0.3)
    local eye = V.add(middle, V.scale(dir, distance))
    eye = V.add(eye, V.scale(V.sub(to.eye, eye), last))
    local straight = V.add(from.eye, V.scale(V.sub(to.eye, from.eye), ease(p)))
    eye = V.add(straight, V.scale(V.sub(eye, straight), self.swing))
    -- Out over what stands in the way (`swellFor`), most of it halfway, and back well before the end: the
    -- ship is close then, and the turn to it quick.
    local out = (self.swell or 0) * self.radius * ease(p / 0.45) * (1 - ease((p - 0.45) / 0.35))
    return V.add(eye, V.scale(V.norm(eye), out)), middle, off, last
end

--- How far the glide back swings out, so that it goes through no hull: the least that does, with the ship
--- where it is as the glide starts.
---@private
---@param from table
---@param to table
---@param ship RigidBody
---@return number swell
---@return integer hits how many stretches of the way still go through a hull
function StationViewSystem:swellFor(from, to, ship)
    local physics
    for _, navWorld in Registry:view(NavComponents.NavWorld) do physics = navWorld:getPhysics() end
    if not physics then return 0, 0 end
    local c, turns = self.centre, self.turns
    local best, least = 0, math.huge
    for _, swell in ipairs(SWELLS) do
        self.swell, self.turns = swell, {}
        local hits, last = 0, nil
        for i = 0, SWELL_POINTS do
            local eye = self:backEye(SWELL_UNTIL * i / SWELL_POINTS, from, to, ship)
            local at = Position(c.x + eye.x, c.y + eye.y, c.z + eye.z)
            if last and physics:sphereSweep(last, at, SWELL_ROOM * self.radius, ship).body ~= nil then hits = hits + 1 end
            last = at
        end
        if hits < least then best, least = swell, hits end
        if hits == 0 then break end
    end
    self.turns = turns
    return best, least
end

--- The view on its way back to the flight's camera, `self.back` of the way (`backEye`): it looks at the
--- ship, and from behind it where the flight looks, ahead.
---@private
---@param from table
---@param to table
---@param ship RigidBody
---@param dt number
---@return table pose
function StationViewSystem:backPose(from, to, ship, dt)
    -- (Out of a cave there is one way.)
    if not self.swell then self.swell = self.cave and 0 or (self:swellFor(from, to, ship)) end
    local p, r = self.back, ship:getBoundingRadius()
    local eye, middle, off, last = self:backEye(p, from, to, ship)
    -- It looks at the ship, then past it.
    local shipYaw, shipPitch = anglesOf(V.norm(V.sub(V.add(middle, off(6 * r * last, 0)), eye), off(1, 0)),
        { x = 0, y = 1, z = 0 })

    local seek, look = ease(p / 0.4) * self.swing, ease(p) * (1 - self.swing) + last * self.swing
    local yaw = self:turn("backSeek", from.yaw, shipYaw, seek)
    local pitch = from.pitch + (shipPitch - from.pitch) * seek
    -- (The short way round from where it looks as it begins to look ahead.)
    if look <= 1e-4 then self.turns.backLook = nil end
    yaw, pitch = self:turn("backLook", yaw, to.yaw, look), pitch + (to.pitch - pitch) * look
    local toward = direction(yaw, pitch)
    if self.looked then
        local angle = math.acos(math.max(-1, math.min(1, V.dot(self.looked, toward))))
        local most = MOST_TURN * DEG * dt
        if angle > most then
            -- (Along the arc between them.)
            local on = V.norm(V.sub(toward, V.scale(self.looked, V.dot(self.looked, toward))))
            toward = V.add(V.scale(self.looked, math.cos(most)), V.scale(on, math.sin(most)))
            yaw, pitch = anglesOf(toward, { x = 0, y = 1, z = 0 })
        end
    end
    self.looked = toward
    return { eye = eye, yaw = yaw, pitch = pitch,
        roll = self:turn("backRoll", from.roll, to.roll, look), fov = from.fov + (to.fov - from.fov) * ease(p) }
end

-------------------------------------------------------------------------------
-- The frame

--- The player's hand on the camera: a drag with the mouse (`grab`: one may begin), the wheel, the right
--- stick.
---@private
---@param dt number
---@param grab boolean
function StationViewSystem:steer(dt, grab)
    local cfg = self.cfg
    local down = Input:isDown(Button.MouseLeft) or Input:isDown(Button.MouseRight)
    if not down then
        self.held = false
    elseif grab and (Input:isPressed(Button.MouseLeft) or Input:isPressed(Button.MouseRight)) then
        self.held = true
    end
    local yaw, pitch = 0, 0
    if self.held then
        local delta = Input:mouse():delta()
        local k = cfg.dragDegrees * DEG / math.max(Window:height(), 1)
        yaw, pitch = -delta.x * k, delta.y * k
    end
    local pad = cfg.stickDegrees * DEG * dt
    local stickX = CameraActions.Yaw:readDeviceBindings(CameraActions.Yaw.deviceBindings.gamepad)
    local stickY = CameraActions.Pitch:readDeviceBindings(CameraActions.Pitch.deviceBindings.gamepad)
    yaw = yaw - Math.Clamp(stickX / STICK_FULL, -1, 1) * pad
    pitch = pitch + Math.Clamp(stickY / STICK_FULL, -1, 1) * pad
    local wheel = grab and Input:mouse():value(MouseControl.ScrollY) or 0
    self.orbit:input(yaw, pitch, wheel, self.held or yaw ~= 0 or pitch ~= 0 or wheel ~= 0)
end

--- Whether the glide back starts now: as the ship leaves its port, or in a cave as it comes to the mouth.
---@private
---@param docking DockingComponent|nil
---@param phase DockingPhase|nil
---@param length number the glide's, seconds
---@return boolean
function StationViewSystem:leaves(docking, phase, length)
    if not docking or docking:getStation() ~= self.stationId then return true end
    if phase == Phase.Entering or phase == Phase.Docked then return false end
    if phase ~= Phase.Leaving or not docking.cave then return true end
    self.orbit:turnToward(self.side)
    return docking.cave.total - docking.elapsed <= length
end

--- Ends the view: the flight's camera has it again.
---@private
---@param player PlayerController|nil
function StationViewSystem:close(player)
    if not self.orbit then return end
    if player then self:showShip(player, player:getMode() ~= Enums.CameraMode.FirstPerson) end
    self:clear()
    self.film:release()
    Log.Info("StationViewSystem: back to flight")
end

--- Draws the player's ship or not: first person hides it, and the view from outside shows it.
---@private
---@param player PlayerController
---@param shown boolean
function StationViewSystem:showShip(player, shown)
    local render = Registry:alive(player.ship) and player.ship:get(RenderComponents.Render)
    if render and render:isVisible() ~= shown then render:setVisible(shown) end
end

--- Moves the glide back on by a frame.
---@private
---@param flies boolean the player has the ship again
---@param flight table the pose of the flight's camera
---@param dt number
---@return boolean over
function StationViewSystem:goBack(flies, flight, dt)
    -- The rest of the way takes no longer than this then.
    if flies then
        self.handOver = (self.handOver or HAND_OVER_S + HAND_OVER_MORE_S * (1 - self.back) ^ 2) - dt
        local rate = (1 - self.back) / math.max(self.handOver, dt, 1e-3)
        self.backRate = self.backRate + (math.max(self.backRate, rate) - self.backRate) * (1 - math.exp(-6 * dt))
    end
    self.back = self.back + self.backRate * dt
    return self.back >= 1 or V.len(flight.eye) > 4 * REACH * self.radius
end

--- Follows the ship's docking and places the camera. Call once a frame before the scene renders, while the
--- scene is drawn with the player's camera (not in the map or while something else films).
---@param player PlayerController|nil
---@param realDt number wall-clock seconds since the last frame
---@param steers boolean the player's mouse and stick are free for the camera
---@param grab boolean a drag may begin, and the wheel zooms (the mouse isn't on a menu)
function StationViewSystem:update(player, realDt, steers, grab)
    local now = Engine:getTime()
    local late = now - (self.updatedAt or -math.huge) > GAP_S
    self.updatedAt = now
    local ship = player and Registry:alive(player.ship)
    local shipBody = bodyOf(ship)
    if not shipBody or not GameState.ui.stationView then return self:close(ship and player) end
    -- The film stops with the world.
    local dt = GameState.paused and 0 or math.min(realDt, MAX_DT)
    local docking = ship:get(DockingComponents.Docking)
    local phase = docking and docking:getPhase()
    local station = docking and docking:getPort() and Registry:alive(docking:getStation())
    -- (A station that dies loses its ports.)
    local stationBody = station and station:get(DockingComponents.DockingPorts) and bodyOf(station)

    if not self.orbit then
        if not stationBody or (phase ~= Phase.Entering and phase ~= Phase.Docked) then
            self.seen = nil
            return
        end
        if touchesDown(docking, station, stationBody:getBoundingRadius()) then
            self:open(station, docking, late or not self.seen)
        else
            self:watch(stationBody, dt)
            return
        end
    elseif late and self.back == nil and phase ~= Phase.Entering and phase ~= Phase.Docked then
        -- It left while nobody watched.
        return self:close(player)
    end

    if stationBody and station.id == self.stationId then
        local p = stationBody:getPos()
        self.centre = { x = p.x, y = p.y, z = p.z }
    end
    self.inS = self.inS + dt
    if steers and self.back == nil then self:steer(dt, grab) else self.held = false end
    self.orbit:update(dt, ease((self.inS / math.max(self.inLength, 1e-3) - 0.5) * 2))

    local flight = self:flightPose(player, dt)
    local pose = self:stationPose(CameraManager.aspect)
    if self.back == nil then
        local turn = math.acos(math.max(-1, math.min(1, V.dot(V.norm(pose.eye), V.norm(flight.eye))))) / math.pi
        local length = self.cfg.glideOut + self.cfg.glideOutTurn * turn
        if self:leaves(docking, phase, length) then
            self.back, self.backRate = 0, 1 / length
        end
    end
    if self.back then
        if self:goBack(phase == nil, flight, dt) then return self:close(player) end
        pose = self:backPose(pose, flight, shipBody, dt)
    end
    self:placeCamera(player, shipBody, pose)
end

--- Before the view opens: how fast the flight's camera moves, for the glide to start from.
---@private
---@param stationBody RigidBody
---@param dt number
function StationViewSystem:watch(stationBody, dt)
    local eye, c = CameraManager:getEye(), stationBody:getPos()
    local at = { x = eye.x - c.x, y = eye.y - c.y, z = eye.z - c.z }
    local seen = self.seen or { velocity = { x = 0, y = 0, z = 0 } }
    if seen.at and dt > 1e-4 then
        local v = V.scale(V.sub(at, seen.at), 1 / dt)
        seen.velocity = V.add(V.scale(seen.velocity, 0.6), V.scale(v, 0.4))
    end
    seen.at = at
    self.seen = seen
end

--- Puts the camera at a pose.
---@private
---@param player PlayerController
---@param ship RigidBody
---@param pose table
function StationViewSystem:placeCamera(player, ship, pose)
    self.film:hold()
    local c, eye = self.centre, pose.eye
    local at = { x = c.x + eye.x, y = c.y + eye.y, z = c.z + eye.z }
    local p = ship:getPos()
    local off = V.len(V.sub(at, { x = p.x, y = p.y, z = p.z }))
    self:showShip(player, player:getMode() ~= Enums.CameraMode.FirstPerson or off > 1.5 * ship:getBoundingRadius())
    local forward, up = axesOf(pose.yaw, pose.pitch, pose.roll)
    local transform = self.film.entity:get(PhysicsComponents.Transform)
    transform:setPos(Position(at.x, at.y, at.z))
    transform:setRot(Quat.FromLook(Vec3f(forward.x, forward.y, forward.z), Vec3f(up.x, up.y, up.z)))
    CameraManager:setFovOverride(pose.fov)
end

return StationViewSystem()
