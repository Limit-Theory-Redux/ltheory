-- The benchmark tour's planet leg: one terrain planet seen from far out (the whole world, closing in),
-- from mid height (the horizon's curve, a few hundred kilometres up) and from low over its ground or
-- sea (a few hundred metres up, looking ahead to the horizon), `PHASE_S` simulated seconds each. The
-- sun stands low over the near views, so the relief shows in its shadows.
--
-- A planet moves along its orbit at many kilometres a second and spins, and the ship near it is not
-- carried along (`OrbitalSystem` moves bodies, not ships). So the leg flies the ship in the planet's
-- own frame: each simulation step it gives the ship the velocity that puts it, by the step's end,
-- where its path over the planet's turning ground says it should be. A view stays over the same
-- ground, whatever the planet's orbit.
local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local NameComponent       = require("Modules.Core.Components.NameComponent")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local OrbitalSystem       = require("Modules.CelestialObjects.Systems.OrbitalSystem")
local PlanetLook          = require("Modules.CelestialObjects.PlanetLook")
local PlanetHeight        = require("Modules.CelestialObjects.PlanetHeight")
local Fly                 = require("States.App.Tests.Perf.Tour.Fly")

local PlanetFlight = {}

-- Simulated seconds of each view.
local PHASE_S = 10
-- The far view: from this many radii from the planet's middle in to this many, the lit side ahead.
local FAR_FROM, FAR_TO = 4, 3
-- The far view's angle off the line to the star (degrees): mostly lit, with the dusk line in view.
local FAR_OFF_SUN = 35
-- The mid view: this many radii up, at this speed (m/s) over the ground, the nose this far down
-- (degrees) from level: the horizon high in the view.
local MID_HEIGHT, MID_MS, MID_PITCH = 0.05, 2000, 25
-- The low view: this many metres over the highest ground round its way, at this speed (m/s), the
-- nose this far down (degrees).
local LOW_M, LOW_MS, LOW_PITCH = 300, 120, 8
-- The star's height over the horizon (degrees) where the near views are.
local SUN_ELEVATION = 25
-- The ground's heights round the low view's way: `HEIGHT_N` x `HEIGHT_N` of them, over the way's
-- extent and this much of it again on each side, for a footprint of `HEIGHT_FOOT` radians (the
-- ground's finest detail).
local HEIGHT_N, HEIGHT_PAD, HEIGHT_FOOT = 16, 0.25, 1e-6

local function add(a, b) return { x = a.x + b.x, y = a.y + b.y, z = a.z + b.z } end
local function scale(a, k) return { x = a.x * k, y = a.y * k, z = a.z * k } end
local function cross(a, b)
    return { x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x }
end
local function unit(a) return (Fly.unit(a.x, a.y, a.z)) end
---`a` turned toward `b` (both unit, at right angles) by `deg` degrees.
local function tilt(a, b, deg)
    local r = math.rad(deg)
    return add(scale(a, math.cos(r)), scale(b, math.sin(r)))
end
---`v` turned by `q`, as a table.
local function turn(q, v)
    local r = q:mulV(Vec3f(v.x, v.y, v.z))
    return { x = r.x, y = r.y, z = r.z }
end

---The planet's look, when its ground is terrain (not bands of cloud, not a lumpy body's).
---@param planet Entity
---@return table|nil
local function terrainLook(planet)
    local gen = planet:get(CelestialComponents.Gen.Planet)
    local look = gen and gen:getLook()
    return look and look.style == PlanetLook.Styles.Terrain and look or nil
end

---The planet's name and type, and whether it has a sea and air: "Soupisond III: a Barren planet, no sea,
---no air".
---@param planet Entity
---@param look table
---@return string
local function describe(planet, look)
    local nameCmp, typeCmp = planet:get(NameComponent), planet:get(CoreComponents.Type)
    local kind = typeCmp and typeCmp:getSubtype()
    return string.format("%s: a %splanet, %s, %s", nameCmp and nameCmp:getOwnName() or "a planet with no name",
        kind and (tostring(kind) .. " ") or "", (look.ocean or 0) > 0 and "a sea" or "no sea",
        (look.air or 0) > 0 and "air" or "no air")
end

---The terrain planet to fly: the nearest with a sea, else the nearest; and its look.
---@param p table The ship's place
---@return Entity|nil, table|nil
local function choosePlanet(p)
    local best, bestLook, bestScore = nil, nil, math.huge
    for planet in Registry:view(CelestialComponents.Planet) do
        local look = terrainLook(planet)
        local body = look and Fly.body(planet)
        if body then
            -- A world with a sea first: the low view crosses water or a coast.
            local score = Fly.distance(p, body:getPos()) * ((look.ocean or 0) > 0 and 1 or 1e3)
            if score < bestScore then best, bestLook, bestScore = planet, look, score end
        end
    end
    return best, bestLook
end

---Starts reading the ground's heights round a way over the planet (unit directions in its frame),
---over the face its start lies on; nil when the way runs off that face.
---@param look table
---@param from table
---@param to table
---@return table|nil request
local function requestGround(look, from, to)
    local face, u0, v0 = PlanetHeight.faceOf(from.x, from.y, from.z)
    local toFace, u1, v1 = PlanetHeight.faceOf(to.x, to.y, to.z)
    if toFace ~= face then return nil end
    local pad = HEIGHT_PAD * math.max(math.abs(u1 - u0), math.abs(v1 - v0))
    local x, y = math.min(u0, u1) - pad, math.min(v0, v1) - pad
    local rect = { x = x, y = y, w = math.max(u0, u1) + pad - x, h = math.max(v0, v1) + pad - y }
    if rect.x < 0 or rect.y < 0 or rect.x + rect.w > 1 or rect.y + rect.h > 1 then return nil end
    return PlanetHeight.request(look, face, rect, HEIGHT_N, HEIGHT_FOOT)
end

---The highest and the lowest of the ground's heights read (`h`, 0.5 the sea's level); the highest the
---ground can be (1) when they were not read or have not arrived.
---@param got table|nil|false
---@return number highest, number lowest, boolean read
local function groundH(got)
    if not got then return 1, 1, false end
    local most, least = -math.huge, math.huge
    for _, h in ipairs(got.heights) do most, least = math.max(most, h), math.min(least, h) end
    return most, least, true
end

---The three views, in the planet's frame: each a start (`at`, from the planet's middle, in game
---units), a velocity (`v`), a nose (`dir`) and a top (`up`: the planet's north far out, the sky over
---the ground near it, so the horizon lies level); the low view's start waits for the ground's heights
---round its way (from `site` to `wayEnd`). Also a note on the views.
---@param planet Entity
---@return table[] views, string note
local function plan(planet)
    local body = Fly.body(planet)
    local R = planet:get(PhysicsComponents.Transform):getScale()
    local back = body:getRot():inverse()
    local c, star, starD = body:getPos(), nil, math.huge
    -- The star nearest the planet: in a system of several, the one it is lit by most.
    for entity in Registry:view(CelestialComponents.Star) do
        local at = Fly.posOf(entity)
        local d = Fly.distance(c, at)
        if d < starD then star, starD = at, d end
    end
    -- In the planet's frame (it spins round its y): toward the star, and round the planet from there
    -- along its spin, toward its evening.
    local sun = turn(back, unit(star and { x = star.x - c.x, y = star.y - c.y, z = star.z - c.z } or
        { x = 1, y = 0, z = 0 }))
    local axis = math.abs(sun.y) < 0.95 and { x = 0, y = 1, z = 0 } or { x = 1, y = 0, z = 0 }
    local evening = unit(cross(axis, sun))
    -- The near views' place: where the star stands `SUN_ELEVATION` over the horizon; they fly at right
    -- angles to it, so the relief's shadows fall across the view.
    local site = unit(tilt(sun, evening, 90 - SUN_ELEVATION))
    local ahead = unit(cross(site, sun))

    local far = unit(tilt(sun, evening, FAR_OFF_SUN))
    local views = { { name = "far", at = scale(far, FAR_FROM * R), dir = scale(far, -1), up = axis,
        v = scale(far, -(FAR_FROM - FAR_TO) * R / PHASE_S) } }
    views[2] = { name = "mid height", at = scale(site, R * (1 + MID_HEIGHT)), v = scale(ahead, Fly.units(MID_MS)),
        dir = unit(tilt(ahead, scale(site, -1), MID_PITCH)), up = site }
    views[3] = { name = "low", site = site, radius = R, v = scale(ahead, Fly.units(LOW_MS)),
        dir = unit(tilt(ahead, scale(site, -1), LOW_PITCH)), up = site,
        wayEnd = unit(add(scale(site, R), scale(ahead, Fly.units(LOW_MS) * PHASE_S))) }
    return views, string.format("a planet %.0f km across: from %.0f to"
        .. " %.0f radii out, then %.0f km up at %.0f m/s, then %.0f m over the ground or sea at %.0f m/s",
        Fly.km(2 * R), FAR_FROM, FAR_TO, Fly.km(MID_HEIGHT * R), MID_MS, LOW_M, LOW_MS)
end

---The low view's start: `LOW_M` over the highest ground round its way, never under the planet's
---sphere (the shape it collides with) nor its sea.
---@param s table The leg's state
---@param view table
local function placeLow(s, view)
    local h, low, read = groundH(s.heights)
    local ground = math.max(0, PlanetHeight.altitude(s.look, h))
    view.at = scale(view.site, view.radius * (1 + ground) + Fly.units(LOW_M))
    local function metres(height) return Fly.km(PlanetHeight.altitude(s.look, height) * view.radius) * 1000 end
    local over = not read and "the highest the ground can be (its heights were not read in time)"
        or h <= 0.5 and (s.look.ocean or 0) > 0 and "the sea"
        or string.format("ground %.0f m high (from %.0f m round its way)", metres(h), metres(low))
    s.report:note("low over %s", over)
end

---How fast the planet spins on its axis (radians a second), as `OrbitalSystem` turns it: once in its
---rotation period (hours, a day when it has none set); not at all without one.
---@param planet Entity
---@return number
local function spinOf(planet)
    local period = planet:get(CelestialComponents.RotationPeriod)
    if not period then return 0 end
    return 2 * math.pi / ((period:getRotationPeriod() or 24) * 3600)
end

---Gives the ship the velocity that brings it, over a step of `dt`, to the view's place at the step's
---end: where the planet's middle will be (its velocity on), plus the offset turned as the planet will
---be (its spin on).
local function follow(game, s, dt)
    local ship, body = Fly.body(game.playerShip), Fly.body(s.planet)
    if not ship or not body then return end
    local c = body:getPos()
    local rot = body:getRot():mul(Quat.FromAxisAngle(Vec3f(0, 1, 0), s.spin * dt))
    local vx, vy, vz = OrbitalSystem:velocity(s.planet, 0)
    local offset = turn(rot, add(s.view.at, scale(s.view.v, s.viewS + dt)))
    local p = ship:getPos()
    local tx, ty, tz = c.x + vx * dt + offset.x, c.y + vy * dt + offset.y, c.z + vz * dt + offset.z
    local k = 1 / math.max(dt, 1e-6)
    ship:setVelocity(Vec3f((tx - p.x) * k, (ty - p.y) * k, (tz - p.z) * k), Vec3f(0, 0, 0))
end

---A view's start, nose and top in the world, now.
---@param planet Entity
---@param view table
---@return Position at, table dir, table up
local function inWorld(planet, view)
    local body = Fly.body(planet)
    local rot, c = body:getRot(), body:getPos()
    local at = turn(rot, view.at)
    return Position(c.x + at.x, c.y + at.y, c.z + at.z), turn(rot, view.dir), turn(rot, view.up)
end

---Puts the ship at the start of view `i`, its nose along the view's.
local function startView(game, s, i)
    s.index, s.view, s.viewS = i, s.views[i], 0
    if s.view.site then placeLow(s, s.view) end
    Fly.place(game, inWorld(s.planet, s.view))
end

PlanetFlight.leg = {
    name = "planets", title = "Planet", place = "planet", simS = 3 * PHASE_S, limitS = 300,
    -- Its costs are taken in the low view, over ground that has had time to be made.
    costsAt = 2.4 * PHASE_S,
    -- The far view's start, which moves with the planet.
    entry = function(game)
        local planet, look = choosePlanet(Fly.body(game.playerShip):getPos())
        if not planet then return "no planet with terrain in this system" end
        local at, dir = inWorld(planet, plan(planet)[1])
        return { at = at, dir = dir, frame = planet, planet = planet, look = look }
    end,
    start = function(game, s)
        s.planet, s.look, s.spin = s.entry.planet, s.entry.look, spinOf(s.entry.planet)
        local note
        s.views, note = plan(s.planet)
        s.report:note("%s", describe(s.planet, s.look))
        s.report:note("%s", note)
        local low = s.views[3]
        s.request = requestGround(s.look, low.site, low.wayEnd)
        startView(game, s, 1)
    end,
    sim = function(game, s, dt)
        if not s.planet:isValid() then return "failed", "the planet is gone" end
        local i = math.min(#s.views, math.floor(s.simS / PHASE_S) + 1)
        if i ~= s.index then startView(game, s, i) end
        follow(game, s, dt)
        s.viewS = s.viewS + dt
    end,
    -- The ground's heights arrive over frames; the low view takes them as they are when it starts.
    frame = function(_, s)
        if s.request and s.heights == nil then s.heights = PlanetHeight.poll(s.request) end
    end,
    detail = function(s)
        return s.view and s.view.name or nil
    end,
}

return PlanetFlight
