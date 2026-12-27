-- Flies a player's hull and an independent hauler's into materialized planets, gas giants and moons through
-- the flight and drive systems (slow, at full boost and under the travel drive), along a mountainside, round a
-- planet on the autopilot, and rests them near and under the ground. Each flight logs how far the ship's centre
-- stayed over the body's surface as drawn (below 0: inside). The simulation runs a few steps a frame, as
-- the ground's heights arrive over frames. Ends with a failure exit code on any failed case.
local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local CameraManager         = require("Modules.Cameras.Managers.CameraManager")
local CameraEntity          = require("Modules.Cameras.Entities").Camera
local Entity                = require("Core.ECS.Entity")
local PhysicsComponents     = require("Modules.Physics.Components")
local CoreComponents        = require("Modules.Core.Components")
local CelestialComponents   = require("Modules.CelestialObjects.Components")
local CelestialEntities     = require("Modules.CelestialObjects.Entities")
local ConstructComponents   = require("Modules.Constructs.Components")
local SpatialComponents     = require("Modules.Spatial.Components")
local SpatialEntities       = require("Modules.Spatial.Entities")
local SolarSystemVisualizer = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local GroundContactSystem   = require("Modules.CelestialObjects.Systems.GroundContactSystem")
local PlanetHeight          = require("Modules.CelestialObjects.PlanetHeight")
local PlanetLook            = require("Modules.CelestialObjects.PlanetLook")
local ShipGenerator         = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local AutoPilotSystem       = require("Modules.Constructs.Systems.AutoPilotSystem")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem     = require("Modules.Physics.Systems.GravityWellSystem")
local Nav                   = require("Modules.Navigation")
local SpawnerSystem         = require("Modules.Spawning.Systems.SpawnerSystem")
local ShipKinds             = require("Shared.Definitions.ShipKindDefs")
local FlightScene           = require("States.App.Tests.Support.FlightScene")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local NearbyBodies          = require("Shared.Helpers.NearbyBodies")
local RaycastHelper         = require("Shared.Helpers.RaycastHelper")
local BeamSystem            = require("Modules.Constructs.Systems.BeamSystem")

---@class PlanetCollisionTest: Application
local PlanetCollisionTest   = Subclass("PlanetCollisionTest", Application)

local STEP                  = 1 / 60
local STEPS_A_FRAME         = 8
-- Near the highest ground the drawn ground under a ship is read this often, on its own readback.
local SAMPLE_STEPS          = 4
local DRIVE_SECONDS         = 90
local TRIP_SECONDS          = 300
local GRID                  = 128 -- heights a side of each cube face searched for a body's highest ground
local METRE                 = ScaleConfig:toGameUnits(1, "starSystem")
local TOLERANCE             = 15 * METRE -- the drawn tiles' detail against a height read on its own

local BODIES                = {
    { name = "rocky planet", kind = "Planet", type = "Rocky",    radii = 1,    seed = 7 },
    { name = "gas giant",    kind = "Planet", type = "GasGiant", radii = 11,   seed = 11 },
    { name = "moon",         kind = "Moon",   type = "Barren",   radii = 0.27, seed = 3 },
}

local MODES                 = { "slow", "boost", "drive" }

local function length(x, y, z) return math.sqrt(x * x + y * y + z * z) end

function PlanetCollisionTest:check(ok, what, ...)
    if ok then self.passed = self.passed + 1 else self.failed = self.failed + 1 end
    Log.Info("PlanetCollisionTest: %s " .. what, ok and "pass" or "FAIL", ...)
end

---A body of `spec` materialized at `at`, with a gravity well; a body of a lumpy shape is drawn again from
---the next seed.
function PlanetCollisionTest:makeBody(spec, at)
    local radius = ScaleConfig:earthRadiiToGameUnits(spec.radii)
    local seed, entity, look = spec.seed, nil, nil
    repeat
        entity = CelestialEntities[spec.kind](seed)
        entity:add(CoreComponents.Type(spec.type))
        local transform = entity:get(PhysicsComponents.Transform)
        transform:setPos(at)
        transform:setScale(radius)
        SolarSystemVisualizer:materializeEntity(entity, self.world)
        local gen = entity:get(CelestialComponents.Gen.Planet) or entity:get(CelestialComponents.Gen.Moon)
        look = gen:getLook()
        local lumpy = (look.lumpy or 0) > 0
        if lumpy then
            self.world:removeRigidBody(entity:get(PhysicsComponents.RigidBody):getRigidBody())
            Registry:destroyEntity(entity)
            seed = seed + 1
        end
    until not lumpy
    local zone = SpatialEntities.Zone()
    zone:get(SpatialComponents.Shape):setRadius(radius * 40)
    Registry:attachEntity(entity, zone)
    return { radius = radius, look = look, rb = entity:get(PhysicsComponents.RigidBody):getRigidBody() }
end

---The drawn surface's distance from a body's centre in a unit direction: the ground, or a sea's surface.
function PlanetCollisionTest:ground(body, x, y, z)
    local look = body.look
    if look.style ~= PlanetLook.Styles.Terrain then return body.radius end
    local h = PlanetHeight.heightNow(look, x, y, z, 1e-6) or 0.5
    if (look.ocean or 0) > 0 then h = math.max(h, 0.5) end
    return body.radius * (1 + (h - 0.5) * PlanetHeight.terrainScale(look))
end

---The direction of a terrain body's highest ground (`sign` 1) or lowest (-1).
function PlanetCollisionTest:peak(look, sign)
    sign = sign or 1
    local best, dir = -math.huge, nil
    for face = 1, 6 do
        local got = assert(PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, GRID, 1e-3))
        for k = 1, GRID * GRID do
            if sign * got.heights[k] > best then
                local i, j = (k - 1) % GRID, math.floor((k - 1) / GRID)
                best, dir = sign * got.heights[k], PlanetHeight.direction(face, (i + 0.5) / GRID, (j + 0.5) / GRID)
            end
        end
    end
    return dir.x, dir.y, dir.z
end

---A hull in the world with what flying needs, resting at `park`.
function PlanetCollisionTest:addShip(name, seed, config, park)
    config.position = park
    local entity = ShipGenerator:createFighter(seed, config)
    local profile = ConstructComponents.FlightProfile.ProfileOf(entity)
    entity:add(ConstructComponents.TravelDrive())
    entity:add(ConstructComponents.ControlInput())
    entity:add(PhysicsComponents.GravityWell(profile.linearDrag))
    local rb = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    self.world:addRigidBody(rb)
    return { name = name, entity = entity, rb = rb, profile = profile, park = park }
end

---One simulation step, as the game orders it; yields to the next frame every few.
function PlanetCollisionTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
    GroundContactSystem:update(self.world, STEP)
    self.steps = self.steps + 1
    if self.steps % STEPS_A_FRAME == 0 then coroutine.yield() end
end

---Steps a flight for `seconds` and returns the least distance of the ship's centre over the drawn surface under
---it, the longest way it moved in a step, its last distance from the centre, and its last over that surface.
function PlanetCollisionTest:watch(ship, body, seconds, done)
    local center, rb = body.center, ship.rb
    local least, jump, was, r, over = math.huge, 0, rb:getPos(), 0, 0
    local near = body.radius * (1 + PlanetHeight.terrainScale(body.look)) + 1000 * METRE
    local function sample()
        local p = rb:getPos()
        local x, y, z = p.x - center.x, p.y - center.y, p.z - center.z
        local d = length(x, y, z)
        over = d - self:ground(body, x / d, y / d, z / d)
        least = math.min(least, over)
    end
    for n = 1, math.ceil(seconds / STEP) do
        self:step()
        local p = rb:getPos()
        jump = math.max(jump, length(p.x - was.x, p.y - was.y, p.z - was.z))
        was = p
        r = length(p.x - center.x, p.y - center.y, p.z - center.z)
        if n % SAMPLE_STEPS == 0 and r < near then sample() end
        if r < body.radius * 0.5 or (done and done()) then break end
    end
    sample()
    return least, jump, r, over
end

---Puts `ship` at `distance` from a body's centre in direction `d`, its nose along `n`, moving at `speed`.
function PlanetCollisionTest:place(ship, body, dx, dy, dz, distance, nx, ny, nz, speed)
    local c, rb = body.center, ship.rb
    rb:setPos(Position(c.x + dx * distance, c.y + dy * distance, c.z + dz * distance))
    rb:setRot(Quat.FromRotateTo(Quat.Identity():getForward(), Vec3f(nx, ny, nz)))
    rb:setVelocity(Vec3f(nx * speed, ny * speed, nz * speed), Vec3f(0, 0, 0))
end

---Steps a third of a second: a body nobody was near has seen a ship just put by it, as it has one that flew
---there.
function PlanetCollisionTest:settle()
    for _ = 1, 20 do self:step() end
end

---Takes a ship's controls back and parks it.
function PlanetCollisionTest:park(ship)
    local input = ship.entity:get(ConstructComponents.ControlInput)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    input:setThrustForward(0)
    input:setBoost(0)
    input:setDriveRequest(Enums.TravelDriveRequest.None)
    drive:setState("idle")
    drive:setCurrentMult(1)
    drive:setSettleTime(0)
    ship.rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    ship.rb:setPos(ship.park)
    self:step()
end

---Flies a ship at a body's centre from direction `d`.
function PlanetCollisionTest:dive(ship, body, target, mode)
    local dx, dy, dz = target.x, target.y, target.z
    local profile = ship.profile
    local input = ship.entity:get(ConstructComponents.ControlInput)
    -- From over the ground and the sphere; into a valley, from over the ground alone.
    local top = self:ground(body, dx, dy, dz)
    if not target.low then top = math.max(top, body.radius) end
    local speed, gap, seconds, throttle, boost = 0, body.radius * 2, DRIVE_SECONDS, 1, 0
    if mode == "slow" then
        speed = 100 * METRE
        gap, throttle = 0.02, speed / profile.maxSpeed
        seconds = gap / speed + 8
    elseif mode == "boost" then
        speed = profile.maxSpeed * (1 + profile.boostGain)
        gap, boost, seconds = speed * 2, 1, 10
    end
    self:place(ship, body, dx, dy, dz, top + gap, -dx, -dy, -dz, 0)
    self:settle()
    ship.rb:setVelocity(Vec3f(-dx * speed, -dy * speed, -dz * speed), Vec3f(0, 0, 0))
    input:setThrustForward(throttle)
    input:setBoost(boost)
    if mode == "drive" then input:setDriveRequest(Enums.TravelDriveRequest.Engage) end
    local least, _, r, over = self:watch(ship, body, seconds)
    -- A ship that slid off a height ends below the spot it aimed at, over the ground under it.
    local past = r - self:ground(body, dx, dy, dz)
    self:check(least >= -TOLERANCE and past < 2000 * METRE,
        "%s, %s, %s, %s: over the ground under it %.0f m at least, %.0f m at the end; %.0f m over the spot aimed at",
        body.name, target.name, ship.name, mode, least / METRE, over / METRE, past / METRE)
    self:park(ship)
end

---Flies level into the side of a body's highest ground from 3 km off, a kilometre under its top.
function PlanetCollisionTest:mountainside(ship, body, peak)
    local dx, dy, dz = peak.x, peak.y, peak.z
    local tx, ty, tz = dz, 0, -dx
    local tl = length(tx, ty, tz)
    tx, ty, tz = tx / tl, ty / tl, tz / tl
    local off = 3000 * METRE / body.radius
    local sx, sy, sz = dx + tx * off, dy + ty * off, dz + tz * off
    local sl = length(sx, sy, sz)
    sx, sy, sz = sx / sl, sy / sl, sz / sl
    local from = math.max(self:ground(body, sx, sy, sz) + 100 * METRE, self:ground(body, dx, dy, dz) - 1000 * METRE)
    local speed = ship.profile.maxSpeed * (1 + ship.profile.boostGain)
    self:place(ship, body, sx, sy, sz, from, -tx, -ty, -tz, 0)
    self:settle()
    ship.rb:setVelocity(Vec3f(-tx * speed, -ty * speed, -tz * speed), Vec3f(0, 0, 0))
    local input = ship.entity:get(ConstructComponents.ControlInput)
    input:setThrustForward(1)
    input:setBoost(1)
    local least, jump, r = self:watch(ship, body, 12)
    self:check(least >= -TOLERANCE,
        "%s, mountainside, %s: least %.0f m over the ground, moved %.0f m in a step at most, ends %.0f m higher",
        body.name, ship.name, least / METRE, jump / METRE, (r - from) / METRE)
    self:park(ship)
end

---Rests a ship 100 m over the ground, then 500 m under it: the first stays put, the second rises to the
---surface a little at a time.
function PlanetCollisionTest:rest(ship, body, target)
    local dx, dy, dz = target.x, target.y, target.z
    local ground = self:ground(body, dx, dy, dz)
    self:place(ship, body, dx, dy, dz, ground + 100 * METRE, -dx, -dy, -dz, 0)
    local start = ship.rb:getPos()
    local _, _, r = self:watch(ship, body, 5)
    local moved = start:distance(ship.rb:getPos())
    self:check(moved < METRE, "%s, %s resting 100 m over the ground: moved %.1f m", body.name, ship.name, moved / METRE)
    self:place(ship, body, dx, dy, dz, ground - 500 * METRE, -dx, -dy, -dz, 0)
    local _, jump, after = self:watch(ship, body, 20)
    self:check(after - ground >= -TOLERANCE and after - ground < 100 * METRE and jump < 20 * METRE,
        "%s, %s placed 500 m under the ground: ends %.0f m over it, moved %.0f m in a step at most", body.name,
        ship.name, (after - ground) / METRE, jump / METRE)
    self:park(ship)
end

---What the ground system costs a step with no ship near, over `count` more moons (milliseconds).
function PlanetCollisionTest:idleCost(look, radius, count)
    local function measure()
        local spent = 0
        for _ = 1, 640 do
            local t = Engine:getTime()
            GroundContactSystem:update(self.world, STEP)
            spent = spent + (Engine:getTime() - t)
        end
        return spent / 640 * 1000
    end
    self:step()
    local without = measure()
    local added = {}
    for i = 1, count do
        local moon = Entity.CreateKind("MoonEntity", CelestialComponents.Moon(), CelestialComponents.Gen.Moon(look))
        local rb = RigidBody.CreateSphere()
        rb:setKinematic(true)
        rb:setScale(radius)
        rb:setPos(Position(i * 1000, 0, 5e5))
        moon:add(PhysicsComponents.RigidBody()):setRigidBody(rb)
        self.world:addRigidBody(rb)
        added[i] = { entity = moon, rb = rb }
    end
    self:step()
    local with = measure()
    Log.Info("PlanetCollisionTest: idle cost a step %.3f ms, %.3f ms with %d more moons", without, with, count)
    FlightScene.despawn(self.world, added)
    self:step()
    local held = 0
    for _ in pairs(GroundContactSystem.bodies) do held = held + 1 end
    self:check(held <= #BODIES, "gone moons are given up: %d bodies held", held)
end

---Two ships in a body's lowest valley, under its sphere: a ray between them and one from high over reach the
---other ship, and one to the far side of the body is stopped.
function PlanetCollisionTest:valley(one, two, body)
    local x, y, z = self:peak(body.look, -1)
    local tx, ty, tz = z, 0, -x
    local tl = length(tx, ty, tz)
    local off = 500 * METRE / body.radius
    local sx, sy, sz = x + tx / tl * off, y + ty / tl * off, z + tz / tl * off
    local sl = length(sx, sy, sz)
    sx, sy, sz = sx / sl, sy / sl, sz / sl
    self:place(one, body, x, y, z, self:ground(body, x, y, z) + 100 * METRE, -x, -y, -z, 0)
    self:place(two, body, sx, sy, sz, self:ground(body, sx, sy, sz) + 100 * METRE, -sx, -sy, -sz, 0)
    self:settle()
    local c = body.center
    local from, to = one.rb:getPos(), two.rb:getPos()
    local under = body.radius - length(to.x - c.x, to.y - c.y, to.z - c.z)
    local function reaches(a, b, own, other)
        local hit = RaycastHelper:castSegment(self.world, a, b, { ignoreBody = own })
        return hit ~= nil and hit.body == other
    end
    local high = Position(c.x + x * (body.radius + 2000 * METRE), c.y + y * (body.radius + 2000 * METRE),
        c.z + z * (body.radius + 2000 * METRE))
    local far = Position(c.x - x * body.radius * 1.5, c.y - y * body.radius * 1.5, c.z - z * body.radius * 1.5)
    local across, down = reaches(from, to, one.rb, two.rb), reaches(high, to, one.rb, two.rb)
    local through = reaches(from, far, one.rb, body.rb)
    -- A beam's own hit test, from the ship in the valley and from high over it.
    local beam = BeamSystem:validateHit(self.world, one.rb, two.rb, from, to)
    local beamDown = BeamSystem:validateHit(self.world, one.rb, two.rb, high, to)
    self:check(beam and beamDown, "%s, beam in the valley: ship to ship %s, from above %s", body.name,
        tostring(beam), tostring(beamDown))
    self:check(under > 0 and across and down and through,
        "%s, valley %.0f m under the sphere: ship to ship %s, from above %s, stopped by the body to the far side %s",
        body.name, under / METRE, tostring(across), tostring(down), tostring(through))
    self:park(one)
    self:park(two)
end

---Both ships into a sea, which only the ground system holds them over.
function PlanetCollisionTest:sea(ships, body, modes)
    local x, y, z = self:peak(body.look, -1)
    local depth = self:ground(body, x, y, z) - body.radius
    self:check((body.look.ocean or 0) > 0 and depth < METRE, "%s: its lowest spot is sea, %.0f m over the sphere",
        body.name, depth / METRE)
    for _, ship in ipairs(ships) do
        for _, mode in ipairs(modes or { "boost", "drive" }) do
            self:dive(ship, body, { name = "sea", x = x, y = y, z = z }, mode)
        end
    end
end

---Both ships into a dry body's lowest ground, under its sphere, and rays there.
function PlanetCollisionTest:low(ships, body)
    local x, y, z = self:peak(body.look, -1)
    local depth = body.radius - self:ground(body, x, y, z)
    self:check(depth > 100 * METRE, "%s: its lowest ground lies %.0f m under the sphere", body.name, depth / METRE)
    local target = { name = "lowest ground", x = x, y = y, z = z, low = true }
    for _, ship in ipairs(ships) do
        self:dive(ship, body, target, "slow")
        self:dive(ship, body, target, "drive")
    end
    self:valley(ships[1], ships[2], body)
end

---Terrain planets' and moons' spheres are in the ground's collision group, which the ships held there are
---masked from; a gas giant's and a star's are not.
function PlanetCollisionTest:groups(bodies)
    local star = CelestialEntities.Star(5)
    local transform = star:get(PhysicsComponents.Transform)
    local at, radius = Position(0, 0, -1e7), ScaleConfig:solarRadiiToGameUnits(1)
    transform:setPos(at)
    transform:setScale(radius)
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self:step()
    ---Whether a ray through a sphere's middle meets it under a mask.
    local function meets(center, r, rb, mask)
        local ray = Ray()
        ray.tMin, ray.tMax = 0, 1
        ray.px, ray.py, ray.pz = center.x + 2 * r, center.y, center.z
        ray.dirx, ray.diry, ray.dirz = -4 * r, 0, 0
        return self.world:rayCastFiltered(ray, nil, mask).body == rb
    end
    for _, body in ipairs(bodies) do
        local ground = body.look.style == PlanetLook.Styles.Terrain
        local there = meets(body.center, body.radius, body.rb, NearbyBodies.ALL_GROUPS)
        local passed = not meets(body.center, body.radius, body.rb, NearbyBodies.ALL_BUT_GROUND)
        self:check(there and passed == ground, "%s: its sphere in the ground's group %s", body.name, tostring(passed))
    end
    local rb = star:get(PhysicsComponents.RigidBody):getRigidBody()
    self:check(meets(at, radius, rb, NearbyBodies.ALL_BUT_GROUND), "a star's sphere is not in the ground's group")
end

---The autopilot from one side of a body to a station on the other.
function PlanetCollisionTest:trip(ship, body)
    local c = body.center
    local at = Position(c.x, c.y, c.z + 1.8 * body.radius)
    local station = FlightScene.spawnBody(self.world, at, 0.3)
    station.entity:add(ConstructComponents.SpaceStation())
    self:place(ship, body, 0, 0, -1, 1.8 * body.radius, 0, 0, -1, 0)
    ship.entity:add(ConstructComponents.AutoPilot())
    self:step()
    AutoPilotSystem:engage(ship.entity, station.entity)
    local order = ship.entity:get(ConstructComponents.AutoPilot):getOrder()
    local nearest = math.huge
    local _, _, r = self:watch(ship, body, TRIP_SECONDS, function()
        local p = ship.rb:getPos()
        nearest = math.min(nearest, length(p.x - c.x, p.y - c.y, p.z - c.z))
        return Nav.status(order) == Enums.NavOrderStatus.Done
    end)
    local done = Nav.status(order) == Enums.NavOrderStatus.Done
    self:check(done and nearest > body.radius * (1 + PlanetHeight.terrainScale(body.look)),
        "%s, autopilot to the far side, %s: order done %s, nearest %.2f radii, ends %.2f radii from the centre",
        body.name, ship.name, tostring(done), nearest / body.radius, r / body.radius)
    if done then Nav.release(order) else Nav.cancelAndRelease(order) end
    self:park(ship)
end

---The two hulls and the three bodies, with their gravity wells.
function PlanetCollisionTest:scene()
    local hauler = SpawnerSystem.hullConfigOf(ShipKinds.Hauler, {})
    hauler.scale = SpawnerSystem.scaleOf(hauler, 29)
    local ships = {
        self:addShip("player hull", 17, {
            scale = Config.game.shipHulls.scale[Enums.ShipHulls.Solo], flightProfile = Enums.FlightProfile.Solo,
        }, Position(0, 1000, 0)),
        self:addShip("AI hauler", 29, hauler, Position(0, 2000, 0)),
    }

    local bodies = {}
    for n, spec in ipairs(BODIES) do
        -- As far from the origin as a planet stands from its star.
        local center = Position(ScaleConfig:auToGameUnits(1), 0, n * 1e5)
        local body = self:makeBody(spec, center)
        body.name, body.center = spec.name, center
        bodies[#bodies + 1] = body
    end
    GravityWellSystem:collectZones()
    return ships, bodies
end

function PlanetCollisionTest:run()
    local ships, bodies = self:scene()
    for _, body in ipairs(bodies) do
        local targets = { { name = "open spot", x = 0.6, y = 0.64, z = 0.48 } }
        local peak = nil
        if body.look.style == PlanetLook.Styles.Terrain then
            local x, y, z = self:peak(body.look)
            peak = { name = "highest ground", x = x, y = y, z = z }
            targets[#targets + 1] = peak
        end
        for _, ship in ipairs(ships) do
            for _, target in ipairs(targets) do
                for _, mode in ipairs(MODES) do self:dive(ship, body, target, mode) end
            end
            if peak then
                self:mountainside(ship, body, peak)
                self:rest(ship, body, targets[1])
            end
        end
    end
    self:sea(ships, bodies[1])
    self:low(ships, bodies[3])
    self:groups(bodies)
    self:trip(ships[1], bodies[1])
    self:idleCost(bodies[3].look, bodies[3].radius, 100)
end

function PlanetCollisionTest:onInit()
    self.passed, self.failed, self.steps = 0, 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    -- The planets' surface maps are drawn over the frames for where the eye is.
    local camera = CameraEntity()
    CameraManager:registerCamera("collision", camera)
    CameraManager:setActiveCamera("collision")
    self.flights = coroutine.create(function() self:run() end)
end

function PlanetCollisionTest:onSim(data)
    if coroutine.status(self.flights) == "dead" then return end
    local ok, err = coroutine.resume(self.flights)
    if not ok then
        Log.Warn("PlanetCollisionTest: %s", debug.traceback(self.flights, tostring(err)))
        self.failed = self.failed + 1
    end
    if coroutine.status(self.flights) == "dead" then
        Log.Info("PlanetCollisionTest: %d cases passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return PlanetCollisionTest
