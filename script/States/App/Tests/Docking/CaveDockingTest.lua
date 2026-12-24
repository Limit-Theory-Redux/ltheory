-- Ships dock inside asteroid bases (doc/script/docking.md, doc/script/asteroid-bases.md): bases built by
-- `AsteroidBaseGenerator` and made stations by `AsteroidBaseConstruct`, each far from the others, with
-- ships flying in from open space.
--   * at bases with a tunnel and with a dent, a fighter, a hauler and a frigate ask to dock at once: each
--     reaches `Docked` and leaves again (its docking ends), the frigate in a berth outside the cave and
--     the small ships in the cave while it has berths that take them;
--   * a crowd of small ships, more than the cave has berths, asks to dock at once at one base: none
--     takes a berth that is held, the overflow takes a berth outside or waits outside, and every one
--     docks and leaves;
--   * at every step: no two ships' spheres (their bodies' bounding radii) overlap, at most one ship
--     glides at a base and at most one is inside its rock and not docked, and no ship is within its
--     radius of the base's rock or kit; every sample of every glide keeps that clearance too;
--   * each berth has room for the largest ship it takes, off the rock, the kit and the other berths;
--   * a glide at an ordinary station's port is the one it was (its legs, sampled, against a copy of
--     them as they stood before cave docking).
-- Ends with "<n> checks passed, <m> failed"; a wait that never ends is a failure.
-- LTHEORY_CAVE_BASES=<n,n,…> takes only these of its bases (1 to 5), so the test can run in parts.
-- LTHEORY_CAVE_SHOTS=<dir> saves a sequence of shots of one ship docking and leaving (a camera looking
-- down the cave's mouth, one on its berth) into <dir>.

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local Nav                     = require("Modules.Navigation")
local PhysicsComponents       = require("Modules.Physics.Components")
local ConstructComponents     = require("Modules.Constructs.Components")
local Docking                 = require("Modules.Docking.Components")
local DockingSystem           = require("Modules.Docking.Systems.DockingSystem")
-- Required for its event subscriptions: it moves the clamps and the guide lights.
local _                       = require("Modules.Docking.Systems.DockingEffectsSystem")
local HullRays                = require("Shared.Helpers.HullRays")
local ShipGenerator           = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local AsteroidBaseGenerator   = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local AsteroidBaseConstruct   = require("Modules.Constructs.Managers.Generators.AsteroidBaseConstruct")
local ShipFlightSystem        = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem       = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem       = require("Modules.Physics.Systems.GravityWellSystem")
local StationMotionSystem     = require("Modules.Constructs.Systems.StationMotionSystem")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local HullStyleDefs           = require("Shared.Definitions.HullStyleDefs")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local SimPacing               = require("States.App.Tests.Support.SimPacing")
local SimClock                = require("Shared.Helpers.SimClock")

---@class CaveDockingTest: Application
local CaveDockingTest = Subclass("CaveDockingTest", Application)

local SKY_SEED = 20261128
local STYLE = "Industrial"
-- The bases: seeds and rocks with a tunnel or a dent (`AsteroidBaseTest`'s), what is asked at each.
local BASES = {
    { seed = 117648, type = "den", archetype = "chunk", case = "kinds", shots = true },
    { seed = 327106, type = "den", archetype = "slab", case = "kinds" },
    { seed = 230296, type = "miningOutpost", archetype = "crag", case = "kinds" },
    { seed = 649212, type = "miningOutpost", archetype = "elongated", case = "kinds" },
    { seed = 753941, type = "miningOutpost", archetype = "cratered", case = "crowd" },
}
-- How many more small ships than the cave has berths the crowd has.
local CROWD_EXTRA = 3
-- The bases stand this far apart, in metres (past the range glides are drawn smoothly, but the first).
local BASE_SPACING_M = 90e3
-- Where every base's mouth faces (a base is turned so), and the star (behind the camera, above).
local MOUTH_WAY = { 0.25, 0.15, 1.0 }
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
-- The ships start this many of the base's radii out in front of it, this far apart (metres).
local START_RADII, START_SPACING_M = 3.2, 700
-- Seconds a ship stays docked before it asks to leave.
local DWELL_S = 6
-- A launched ship flies on this far from its base (metres) along the mouth's way, spread sideways.
local AWAY_M, AWAY_SPREAD_M = 15e3, 2500
-- A wait that never ends becomes a failure after this many seconds of simulated time.
local MAX_WAIT_S = 3000
-- Simulated seconds per second of the clock, at most (`SimPacing`).
local TIME_SCALE = 8
CaveDockingTest.maxStepS = TIME_SCALE / 60
local SUBSTEP_S = 0.05
-- Ships not gliding or docked are checked against the rock every this many steps.
local FREE_CHECK_STEPS = 10
-- A clearance check's rays: this many directions, this far (in ship radii) to measure the nearest.
local CHECK_RAYS, MEASURE_RADII = 26, 3
-- Shots: frames a shot is held (the sim all but stopped) before it is saved, the time scale meanwhile.
local SHOT_FRAMES, SHOT_SCALE = 24, 1e-6

local UP = Vec3f(0, 1, 0)
local KINDS = {
    Fighter = { hull = Enums.ShipHulls.Solo, profile = "Solo" },
    Hauler = { hull = Enums.ShipHulls.Small, profile = "Freighter" },
    Frigate = { hull = Enums.ShipHulls.Medium, profile = "Warship" },
}

local DIRS = {}
do
    local golden = math.pi * (3 - math.sqrt(5))
    for i = 0, CHECK_RAYS - 1 do
        local y = 1 - 2 * (i + 0.5) / CHECK_RAYS
        local r = math.sqrt(1 - y * y)
        DIRS[#DIRS + 1] = { math.cos(golden * i) * r, y, math.sin(golden * i) * r }
    end
end

local function norm(a)
    local l = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
    return { a[1] / l, a[2] / l, a[3] / l }
end

---The rotation that turns the unit `from` {x, y, z} onto the unit `to`.
local function turnOnto(from, to)
    local ax = Vec3f(from[2] * to[3] - from[3] * to[2], from[3] * to[1] - from[1] * to[3], from[1] * to[2] - from[2] * to[1])
    local d = math.max(-1, math.min(1, from[1] * to[1] + from[2] * to[2] + from[3] * to[3]))
    local l = math.sqrt(ax.x * ax.x + ax.y * ax.y + ax.z * ax.z)
    if l > 1e-6 then return Quat.FromAxisAngle(Vec3f(ax.x / l, ax.y / l, ax.z / l), math.acos(d)) end
    if d < 0 then return Quat.FromAxisAngle(Vec3f(0, 1, 0), math.pi) end
    return Quat.Identity()
end

-- An ordinary station port's glide as it stood before cave docking (`DockingSystem`), kept to compare.
local Frozen = {}
do
    local function scaled(offset, radius)
        return { right = offset.right * radius, up = offset.up * radius, forward = offset.forward * radius }
    end
    local function length(v) return math.sqrt(v.right * v.right + v.up * v.up + v.forward * v.forward) end
    local function times(v, k) return { right = v.right * k, up = v.up * k, forward = v.forward * k } end
    local function slerpDirection(a, b, t)
        local dot = math.max(-1, math.min(1, a.right * b.right + a.up * b.up + a.forward * b.forward))
        local angle = math.acos(dot)
        if angle < 1e-4 then return b end
        if math.pi - angle < 1e-3 then
            local side = { right = -a.forward, up = 0, forward = a.right }
            if length(side) < 1e-6 then side = { right = 1, up = 0, forward = 0 } end
            side = times(side, 1 / length(side))
            local phi = t * math.pi
            return {
                right = a.right * math.cos(phi) + side.right * math.sin(phi),
                up = a.up * math.cos(phi) + side.up * math.sin(phi),
                forward = a.forward * math.cos(phi) + side.forward * math.sin(phi),
            }
        end
        local wa, wb = math.sin((1 - t) * angle) / math.sin(angle), math.sin(t * angle) / math.sin(angle)
        return { right = a.right * wa + b.right * wb, up = a.up * wa + b.up * wb, forward = a.forward * wa + b.forward * wb }
    end
    function Frozen.gliderPath(from, port, radius, phase)
        local inPort = scaled(port.offsetRadii, radius)
        local ring = length(scaled(port.approachRadii, radius))
        local portDir = times(inPort, 1 / length(inPort))
        local legs = {}
        if phase == Enums.DockingPhase.Leaving then
            legs[1] = { kind = "line", a = from, b = times(portDir, ring) }
        else
            local fromLength = length(from)
            local fromDir = fromLength > 1e-9 and times(from, 1 / fromLength) or portDir
            local onRing = times(fromDir, ring)
            local dot = math.max(-1, math.min(1, fromDir.right * portDir.right + fromDir.up * portDir.up + fromDir.forward * portDir.forward))
            legs[1] = { kind = "line", a = from, b = onRing }
            legs[2] = { kind = "arc", a = fromDir, b = portDir, r = ring, length = ring * math.acos(dot) }
            legs[3] = { kind = "line", a = times(portDir, ring), b = inPort }
        end
        local total = 0
        for _, leg in ipairs(legs) do
            if leg.kind == "line" then
                leg.length = length({ right = leg.b.right - leg.a.right, up = leg.b.up - leg.a.up, forward = leg.b.forward - leg.a.forward })
            end
            total = total + leg.length
        end
        return legs, total
    end
    function Frozen.pointOnPath(legs, distance)
        for i, leg in ipairs(legs) do
            if distance <= leg.length or i == #legs then
                local t = leg.length > 1e-12 and math.min(1, math.max(0, distance / leg.length)) or 1
                if leg.kind == "arc" then return times(slerpDirection(leg.a, leg.b, t), leg.r) end
                return {
                    right = leg.a.right + (leg.b.right - leg.a.right) * t,
                    up = leg.a.up + (leg.b.up - leg.a.up) * t,
                    forward = leg.a.forward + (leg.b.forward - leg.a.forward) * t,
                }
            end
            distance = distance - leg.length
        end
        return legs[#legs].b
    end
end

function CaveDockingTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("CaveDockingTest: %s failed", string.format(what, ...))
    end
    return ok
end

---Each glide at an ordinary station's port, from places round it and out of it, against the frozen
---copy: the same legs, length and points along them.
function CaveDockingTest:checkStationGlides()
    local ports = Docking.DockingPorts()
    local radius = 2.5
    local fromPorts = {
        { right = 9, up = 1, forward = -4 }, { right = -3, up = -2, forward = 7 }, { right = 0, up = 0, forward = -6 },
        { right = 0.1, up = 6, forward = 0 }, { right = 0, up = 0, forward = 0 },
    }
    local equal, compared = true, 0
    for index, port in ipairs(ports:getPorts()) do
        -- The large berths place ships by size, past the frozen copy's ports (`BerthDockingTest`).
        if port.berth then goto continue end
        local inPort = { right = port.offsetRadii.right * radius, up = port.offsetRadii.up * radius,
            forward = port.offsetRadii.forward * radius }
        for _, phase in ipairs({ Enums.DockingPhase.Entering, Enums.DockingPhase.Leaving }) do
            local list = phase == Enums.DockingPhase.Leaving and { inPort } or fromPorts
            for _, from in ipairs(list) do
                local legsA, totalA = DockingSystem.gliderPath(from, port, radius, phase)
                local legsB, totalB = Frozen.gliderPath(from, port, radius, phase)
                local same = totalA == totalB and #legsA == #legsB
                for k = 0, 40 do
                    local a = DockingSystem.pointOnPath(legsA, totalA * k / 40)
                    local b = Frozen.pointOnPath(legsB, totalB * k / 40)
                    same = same and a.right == b.right and a.up == b.up and a.forward == b.forward
                    compared = compared + 1
                end
                if not same then
                    equal = false
                    Log.Warn("CaveDockingTest: port %d, phase %d: a station glide differs", index, phase)
                end
            end
        end
        ::continue::
    end
    self:check(equal, "an ordinary station's glides are unchanged (%d points compared)", compared)
    Log.Info("CaveDockingTest: station glides compared at %d points", compared)
end

---The nearest of the base's rock and kit to `q` (rock units, its own coordinates) within `reach`, or nil.
local function nearestOf(site, q, reach)
    local best
    local origin = Vec3f(q[1], q[2], q[3])
    for _, body in ipairs(site.bodies) do
        for _, d in ipairs(DIRS) do
            local t = body:castLocalRay(origin, Vec3f(d[1] * reach, d[2] * reach, d[3] * reach), 1)
            if t >= 0 and (not best or t * reach < best) then best = t * reach end
        end
    end
    return best
end

---A world position in the base's rock units, its own coordinates.
local function rockPoint(site, p)
    local d = site.rotInv:mulV(Vec3f(p.x - site.pos.x, p.y - site.pos.y, p.z - site.pos.z))
    return { d.x / site.scale, d.y / site.scale, d.z / site.scale }
end

---Checks every berth has room for the largest ship it takes: off the rock and the kit, and off the
---other berths' ships.
function CaveDockingTest:checkBerths(site)
    local base = site.base
    local mPerUnit = base.hostRadiusM / Config.gen.asteroids.radius
    for i, p in ipairs(base.ports) do
        local cap = p.maxShipRadiusM / mPerUnit
        local hit = nearestOf(site, { p.x, p.y, p.z }, cap)
        self:check(hit == nil, "%s: berth %d (%s) has room for a ship of %.0f m (rock at %.0f m)", site.name, i,
            p.outer and "outer" or "inner", p.maxShipRadiusM, (hit or 0) * mPerUnit)
        for j = i + 1, #base.ports do
            local q = base.ports[j]
            local d = math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2) * mPerUnit
            self:check(d >= p.maxShipRadiusM + q.maxShipRadiusM, "%s: berths %d and %d are apart (%.0f m for %.0f m)",
                site.name, i, j, d, p.maxShipRadiusM + q.maxShipRadiusM)
        end
    end
end

function CaveDockingTest:buildBase(index, spec)
    local base = AsteroidBaseGenerator:generate(spec.seed, spec.type, STYLE, nil, { archetype = spec.archetype })
    local name = string.format("%s %s %d (%s cave)", spec.archetype, spec.type, spec.seed, tostring(base.fallbacks.cave))
    if not self:check(base.host and #base.ports > 0, "%s: built with berths", name) then return nil end
    local rotation = turnOnto(base.front.axis, norm(MOUTH_WAY))
    local position = Position((index - 1) * ScaleConfig:toGameUnits(BASE_SPACING_M, "starSystem"), 0, 0)
    local station, info = AsteroidBaseConstruct.create(base, { position = position, rotation = rotation, world = self.world })
    local site = {
        index = index, spec = spec, name = name, base = base, station = station, info = info,
        pos = position, rot = rotation, rotInv = rotation:inverse(), scale = info.scale,
        bodies = { base.host.rays }, ships = {}, inner = 0, outer = 0,
    }
    if base.kit and base.kit.mesh then site.bodies[2] = HullRays.of(base.kit.mesh) end
    site.innerCap, site.outerCap, site.clamps = 0, 0, 0
    for _, p in ipairs(base.ports) do
        if p.clamp then site.clamps = site.clamps + 1 end
        if p.outer then
            site.outer, site.outerCap = site.outer + 1, math.max(site.outerCap, p.maxShipRadiusM)
        else
            site.inner, site.innerCap = site.inner + 1, math.max(site.innerCap, p.maxShipRadiusM)
        end
    end
    Log.Info("CaveDockingTest: %s: %.0f m rock, %d inner berths (to %.0f m ships), %d outer (to %.0f m), %d clamps, body radius %.0f m",
        name, base.hostRadiusM, site.inner, site.innerCap, site.outer, site.outerCap, site.clamps,
        info.radius / ScaleConfig:toGameUnits(1, "starSystem"))
    self:checkBerths(site)
    return site
end

---A ship of a kind (`KINDS`) at `position`, facing `lookAt`, in the physics world.
function CaveDockingTest:spawnShip(kindName, seed, position, lookAt)
    local kind = KINDS[kindName]
    local facing = Vec3f(lookAt.x - position.x, lookAt.y - position.y, lookAt.z - position.z):normalize()
    local ok, generation = pcall(HullStyleDefs.generationOf, HullStyleDefs.styles[STYLE], kindName)
    local entity = ShipGenerator:createFighter(seed, {
        hull = kind.hull, position = position, rotation = Quat.FromLook(facing, UP),
        scale = Config.game.shipHulls.scale[kind.hull], isKinematic = false,
        flightProfile = Enums.FlightProfile[kind.profile], generation = ok and generation or nil,
    })
    entity:add(ConstructComponents.TravelDrive())
    entity:add(ConstructComponents.ControlInput())
    entity:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(entity).linearDrag))
    local rb = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    self.world:addRigidBody(rb)
    return entity, rb
end

---The ships of a base's case, out in front of it along its mouth's way, side by side.
function CaveDockingTest:spawnCase(site)
    local kinds = { "Fighter", "Hauler", "Frigate" }
    if site.spec.case == "crowd" then
        kinds = {}
        for i = 1, site.inner + CROWD_EXTRA do kinds[i] = i % 2 == 1 and "Fighter" or "Hauler" end
    end
    local way = norm(MOUTH_WAY)
    local side = norm({ way[3], 0, -way[1] })
    local out = START_RADII * site.info.radius
    local spacing = ScaleConfig:toGameUnits(START_SPACING_M, "starSystem")
    for i, kindName in ipairs(kinds) do
        local lateral = (i - (#kinds + 1) / 2) * spacing
        local position = Position(site.pos.x + way[1] * out + side[1] * lateral, site.pos.y + way[2] * out + ((i % 2) - 0.5) * spacing,
            site.pos.z + way[3] * out + side[3] * lateral)
        local entity, rb = self:spawnShip(kindName, site.spec.seed + i * 131, position, site.pos)
        local ship = {
            entity = entity, rb = rb, kind = kindName, site = site, label = string.format("%s %s %d", site.name, kindName, i),
            radius = rb:getBoundingRadius(), phases = {}, lateral = lateral,
        }
        site.ships[#site.ships + 1] = ship
        self.ships[#self.ships + 1] = ship
        self.radiiM[kindName] = ship.radius / ScaleConfig:toGameUnits(1, "starSystem")
    end
end

function CaveDockingTest:onInit()
    self.passed, self.failed = 0, 0
    self.simSteps = 0
    self.ships, self.sites, self.radiiM = {}, {}, {}
    self.stats = { samples = 0, glides = 0, minClearM = math.huge, minClearRadii = math.huge, minGapM = math.huge,
        minCentreM = math.huge, waited = 0, overflowOuter = 0, stepChecks = 0 }

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    GameState.gen.nebulaBrightnessScale = 2.0
    self.skybox = Skybox.Create(SKY_SEED)

    local way = norm(MOUTH_WAY)
    local star = CelestialEntities.Star(SKY_SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    local sun = norm({ way[1] + 0.5, way[2] + 0.8, way[3] })
    transform:setPos(Position(sun[1] * d, sun[2] * d, sun[3] * d))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    self:checkStationGlides()
    local started = os.clock()
    local only
    for n in (os.getenv("LTHEORY_CAVE_BASES") or ""):gmatch("%d+") do
        only = only or {}
        only[#only + 1] = BASES[tonumber(n)]
    end
    for i, spec in ipairs(only or BASES) do
        local site = self:buildBase(i, spec)
        if site then self.sites[#self.sites + 1] = site end
    end
    Log.Info("CaveDockingTest: %d bases built in %.1f s", #self.sites, os.clock() - started)
    for _, site in ipairs(self.sites) do self:spawnCase(site) end
    for kindName, r in pairs(self.radiiM) do Log.Info("CaveDockingTest: a %s's radius is %.1f m", kindName, r) end

    self:createCamera()
    self.shotsDir = os.getenv("LTHEORY_CAVE_SHOTS")
    if self.shotsDir then
        Directory.Create(self.shotsDir)
        self:planShots()
    end

    self.pacing = SimPacing(TIME_SCALE, CaveDockingTest.maxStepS)
    self.pacing:start()
    self.cases = coroutine.create(function() self:run() end)
end

function CaveDockingTest:createCamera()
    local camera = CameraEntity()
    CameraManager:registerCamera("CaveDockingTest", camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0.2, initialYaw = 0, distance = 10, minDistance = 1e-4, maxDistance = 1e4, zoomRatio = 0.15,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera("CaveDockingTest")
    self.camera:enable()
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.camera:setTarget(self.focus)
    -- The first base, from in front of it.
    local site = self.sites[1]
    if site then self:aim(site.pos, norm(MOUTH_WAY), site.info.radius * 3.5) end
end

---Puts the camera `distance` from `at`, the way `dir` (a unit {x, y, z} in the world) off it.
function CaveDockingTest:aim(at, dir, distance)
    self.focus:get(PhysicsComponents.Transform):setPos(at)
    self.camera:setAngles(math.atan2(dir[1], dir[3]), math.asin(math.max(-1, math.min(1, dir[2]))))
    self.camera:setDistances({ distance = distance, minDistance = distance * 0.1, maxDistance = distance * 10, zoomRatio = 0.15 })
end

---Waits, a frame at a time, until `done()` holds.
function CaveDockingTest:waitUntil(done, what)
    local start = SimClock:now()
    while not done() do
        if SimClock:now() - start > MAX_WAIT_S then
            self:check(false, "%s (ran out of time)", what)
            return false
        end
        coroutine.yield()
    end
    Log.Info("CaveDockingTest: %s at %.0f s", what, SimClock:now())
    return true
end

---The base port a ship holds, or nil.
local function portOf(ship)
    local docking = ship.entity:get(Docking.Docking)
    local index = docking and docking:getPort()
    return index and ship.site.base.ports[index], index
end

function CaveDockingTest:run()
    -- Bodies made this frame are in the planner's index after one physics step.
    coroutine.yield()
    coroutine.yield()
    for _, ship in ipairs(self.ships) do
        local radiusM = ship.radius / ScaleConfig:toGameUnits(1, "starSystem")
        local fits = false
        for _, p in ipairs(ship.site.base.ports) do fits = fits or radiusM <= p.maxShipRadiusM end
        ship.asked = DockingSystem:requestDock(ship.entity, ship.site.station)
        ship.fits = fits
        self:check(ship.asked == fits, "%s: asks to dock (%s) as a berth takes it (%s)", ship.label, tostring(ship.asked),
            tostring(fits))
    end
    local function allDone()
        for _, ship in ipairs(self.ships) do
            if ship.asked and not ship.launched then return false end
        end
        return true
    end
    self:waitUntil(allDone, "every ship docked and left")
    -- The last launched fly clear.
    local until_ = SimClock:now() + 20
    while SimClock:now() < until_ do coroutine.yield() end
    self:finish()
end

---Each ship's docking, a step at a time: the phases it went through; a docked ship asks to leave after
---its dwell; a ship that has left flies on, away from the base.
function CaveDockingTest:followShips()
    local now = SimClock:now()
    for _, ship in ipairs(self.ships) do
        local docking = ship.entity:get(Docking.Docking)
        local phase = docking and docking:getPhase()
        if phase and ship.phases[#ship.phases] ~= phase then
            ship.phases[#ship.phases + 1] = phase
            if phase == Enums.DockingPhase.Docked then
                ship.dockedAt = now
                local port = portOf(ship)
                ship.port = port
                if port then
                    if port.outer and ship.kind ~= "Frigate" then ship.site.overflowOuter = (ship.site.overflowOuter or 0) + 1 end
                end
            elseif phase == Enums.DockingPhase.Failed then
                self:check(false, "%s: its docking failed", ship.label)
                ship.launched = true
            end
        end
        if phase == Enums.DockingPhase.Approaching and not docking:getPort() and not ship.waited then
            ship.waited = true
            self.stats.waited = self.stats.waited + 1
        end
        if phase == Enums.DockingPhase.Docked and ship.dockedAt and now - ship.dockedAt > DWELL_S and not ship.leaving then
            ship.leaving = true
            DockingSystem:undock(ship.entity)
        end
        if ship.asked and not docking and #ship.phases > 0 and not ship.launched then
            ship.launched = true
            local way = norm(MOUTH_WAY)
            local side = norm({ way[3], 0, -way[1] })
            local g = ScaleConfig:toGameUnits(1, "starSystem")
            local lateral = ship.lateral / ScaleConfig:toGameUnits(START_SPACING_M, "starSystem") * AWAY_SPREAD_M
            local site = ship.site
            local target = Position(site.pos.x + (way[1] * (AWAY_M + site.info.radius / g * START_RADII) + side[1] * lateral) * g,
                site.pos.y + way[2] * (AWAY_M + site.info.radius / g * START_RADII) * g,
                site.pos.z + (way[3] * (AWAY_M + site.info.radius / g * START_RADII) + side[3] * lateral) * g)
            Nav.order(ship.entity, Nav.Orders.MoveTo { target = target })
        end
    end
end

---The step's checks: spheres apart, one glide a base, clearance off the rock, berths held once.
function CaveDockingTest:checkStep()
    local stats = self.stats
    stats.stepChecks = stats.stepChecks + 1
    local g = ScaleConfig:toGameUnits(1, "starSystem")
    local ships = self.ships
    for i = 1, #ships do
        local a = ships[i]
        local pa = a.rb:getPos()
        for j = i + 1, #ships do
            local b = ships[j]
            if a.site == b.site then
                local d = pa:distance(b.rb:getPos())
                local gap = d - a.radius - b.radius
                stats.minCentreM = math.min(stats.minCentreM, d / g)
                if gap < stats.minGapM * g then stats.minGapM = gap / g; stats.closest = a.label .. " / " .. b.label end
                if gap < 0 and not (a.overlapWith == b) then
                    a.overlapWith = b
                    self:check(false, "%s and %s keep apart (%.1f m between their spheres at %.0f s)", a.label, b.label, gap / g,
                        SimClock:now())
                end
            end
        end
    end
    for _, site in ipairs(self.sites) do
        local gliding, inside, held = 0, 0, {}
        local limit = site.base.radius
        for _, ship in ipairs(site.ships) do
            local docking = ship.entity:get(Docking.Docking)
            local phase = docking and docking:getPhase()
            local q = rockPoint(site, ship.rb:getPos())
            local r = ship.radius / site.scale
            local moving = phase == Enums.DockingPhase.Entering or phase == Enums.DockingPhase.Leaving
            if moving then gliding = gliding + 1 end
            if phase ~= Enums.DockingPhase.Docked and math.sqrt(q[1] * q[1] + q[2] * q[2] + q[3] * q[3]) < limit then
                inside = inside + 1
            end
            local index = docking and docking:getPort()
            if index then
                if held[index] and not site.doubleHeld then
                    site.doubleHeld = true
                    self:check(false, "%s: berth %d is held by %s and %s", site.name, index, held[index], ship.label)
                end
                held[index] = ship.label
            end
            if moving or phase == Enums.DockingPhase.Docked or self.simSteps % FREE_CHECK_STEPS == 0 then
                local hit = nearestOf(site, q, r * MEASURE_RADII)
                if hit then
                    local m = hit * site.scale / g
                    if m < stats.minClearM then stats.minClearM, stats.minClearAt = m, ship.label end
                    stats.minClearRadii = math.min(stats.minClearRadii, hit / r)
                    if hit < r and not ship.clipped then
                        ship.clipped = true
                        self:check(false, "%s: keeps its radius (%.0f m) off the rock (%.1f m, %s, at %.0f s)", ship.label,
                            r * site.scale / g, m, tostring(phase), SimClock:now())
                    end
                end
            end
            -- A new glide: every sample of it, checked once.
            local cave = docking and docking.cave
            if cave and cave ~= ship.checkedCave then
                ship.checkedCave = cave
                self:checkGlide(site, ship, cave)
            end
        end
        if gliding > 1 and not site.twoGliding then
            site.twoGliding = true
            self:check(false, "%s: one ship glides at a time (%d at %.0f s)", site.name, gliding, SimClock:now())
        end
        if inside > 1 and not site.twoInside then
            site.twoInside = true
            self:check(false, "%s: one ship inside the rock at a time, not docked (%d at %.0f s)", site.name, inside,
                SimClock:now())
        end
    end
end

---Every sample of a glide keeps the ship's radius off the rock and the kit.
function CaveDockingTest:checkGlide(site, ship, cave)
    local stats = self.stats
    local g = ScaleConfig:toGameUnits(1, "starSystem")
    local r = ship.radius / site.scale
    local worst
    stats.glides = stats.glides + 1
    for _, p in ipairs(cave.pts) do
        local q = { p[1] / site.scale, p[2] / site.scale, p[3] / site.scale }
        local hit = nearestOf(site, q, r * MEASURE_RADII)
        stats.samples = stats.samples + 1
        if hit then
            worst = math.min(worst or math.huge, hit)
            local m = hit * site.scale / g
            if m < stats.minClearM then stats.minClearM, stats.minClearAt = m, ship.label .. " (glide sample)" end
            stats.minClearRadii = math.min(stats.minClearRadii, hit / r)
        end
    end
    self:check(not worst or worst >= r, "%s: every sample of its %s glide (%d) keeps its radius (%.0f m) off the rock (%.1f m)",
        ship.label, cave.entering and "docking" or "launch", #cave.pts, r * site.scale / g, (worst or r) * site.scale / g)
end

function CaveDockingTest:finish()
    local stats = self.stats
    for _, ship in ipairs(self.ships) do
        if ship.asked then
            local seen = {}
            for _, p in ipairs(ship.phases) do seen[p] = true end
            self:check(seen[Enums.DockingPhase.Entering] and seen[Enums.DockingPhase.Docked] and seen[Enums.DockingPhase.Leaving]
                and ship.launched and not ship.entity:get(Docking.Docking),
                "%s: glided in, docked, glided out and left (phases %s)", ship.label, table.concat(ship.phases, ","))
            if ship.port then
                local radiusM = ship.radius / ScaleConfig:toGameUnits(1, "starSystem")
                self:check(radiusM <= ship.port.maxShipRadiusM, "%s: its berth takes it (%.0f m, to %.0f m)", ship.label,
                    radiusM, ship.port.maxShipRadiusM)
                if ship.kind == "Frigate" then
                    self:check(ship.port.outer, "%s: docks at a berth outside the cave", ship.label)
                elseif ship.site.spec.case == "kinds" and ship.site.inner >= 2 and radiusM <= ship.site.innerCap then
                    self:check(not ship.port.outer, "%s: docks in the cave", ship.label)
                end
            end
        end
    end
    for _, site in ipairs(self.sites) do
        if site.spec.case == "crowd" then
            local waited = 0
            for _, ship in ipairs(site.ships) do if ship.waited then waited = waited + 1 end end
            self:check(waited + (site.overflowOuter or 0) >= CROWD_EXTRA,
                "%s: the crowd's overflow docked outside the cave (%d) or waited (%d)", site.name, site.overflowOuter or 0,
                waited)
            Log.Info("CaveDockingTest: %s: %d ships, %d inner berths: %d docked outside, %d waited for a berth", site.name,
                #site.ships, site.inner, site.overflowOuter or 0, waited)
        end
    end
    Log.Info("CaveDockingTest: %d glides, %d glide samples checked; closest to the rock %.1f m (%.2f ship radii, %s)",
        stats.glides, stats.samples, stats.minClearM, stats.minClearRadii, tostring(stats.minClearAt))
    Log.Info("CaveDockingTest: closest ships %.1f m apart (centres), %.1f m between spheres (%s); %d steps checked",
        stats.minCentreM, stats.minGapM, tostring(stats.closest), stats.stepChecks)
    Log.Info("CaveDockingTest: %.0f s of simulated time, %d checks passed, %d failed", SimClock:now(), self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- Shots ------------------------------------------------------------------------------------------------

---The sequence: the first base's hauler docking and leaving, a camera looking down the mouth and one on
---its berth.
function CaveDockingTest:planShots()
    local site = self.sites[1]
    for _, ship in ipairs(site and site.ships or {}) do
        if ship.kind == "Hauler" then self.subject = ship end
    end
    -- `chase`: from behind the ship on its curve (`behind` ship radii back, lifted `lift` of that), looking
    -- down the mouth past it; `berth`: from the chamber's side of its berth.
    self.shots = {
        { name = "01_approach", glide = "in", at = "gate", ahead = -14, cam = "chase", behind = 22, lift = 0.35 },
        { name = "02_line", glide = "in", at = "gate", ahead = -3, cam = "chase", behind = 7, lift = 0.25 },
        { name = "03_mouth", glide = "in", at = "gate", ahead = 4, cam = "chase", behind = 6, lift = 0.2 },
        { name = "04_tunnel", glide = "in", at = "tunnel", cam = "chase", behind = 5, lift = 0.15 },
        { name = "05_chamber", glide = "in", at = "end", ahead = -10, cam = "chase", behind = 6, lift = 0.25 },
        { name = "06_berth", glide = "in", at = "end", ahead = -2.5, cam = "berth" },
        { name = "07_clamp", docked = 0.3 * DockingSystem.clampS, cam = "berth" },
        { name = "08_clamped", docked = DockingSystem.clampS + 0.5, cam = "berth" },
        { name = "09_release", glide = "out", elapsed = -0.4 * DockingSystem.clampS, cam = "berth" },
        { name = "10_leave", glide = "out", at = "start", ahead = 4, cam = "berth" },
        { name = "11_tunnel", glide = "out", at = "tunnel", cam = "chase", behind = 5, lift = 0.15 },
        { name = "12_exit", glide = "out", at = "gate", ahead = 3, cam = "chase", behind = 8, lift = 0.2 },
    }
    self.shotIndex = 1
end

---Whether the subject is where the next shot wants it.
function CaveDockingTest:shotDue(shot)
    local ship = self.subject
    local docking = ship.entity:get(Docking.Docking)
    if not docking then return false end
    local phase = docking:getPhase()
    if shot.docked then
        return phase == Enums.DockingPhase.Docked and docking.dockedAt and SimClock:now() - docking.dockedAt >= shot.docked
    end
    local cave = docking.cave
    local want = shot.glide == "in" and Enums.DockingPhase.Entering or Enums.DockingPhase.Leaving
    if phase ~= want or not cave then return false end
    if shot.elapsed then return docking.elapsed >= shot.elapsed end
    if docking.elapsed <= 0 then return false end
    local here = cave.s[docking.cursor or 1]
    local unit = ship.radius
    local total = cave.s[#cave.s]
    local port = portOf(ship)
    -- The gate: the curve's point nearest the port's first path point.
    if not cave.gateS then
        local g = port and port.via and port.via[1]
        local best, bestD = 0, math.huge
        if g then
            for i, p in ipairs(cave.pts) do
                local d = (p[1] / self.sites[1].scale - g[1]) ^ 2 + (p[2] / self.sites[1].scale - g[2]) ^ 2
                    + (p[3] / self.sites[1].scale - g[3]) ^ 2
                if d < bestD then best, bestD = cave.s[i], d end
            end
        end
        cave.gateS = best
    end
    local target
    if shot.at == "gate" then
        target = cave.gateS + shot.ahead * unit
    elseif shot.at == "tunnel" then
        target = cave.entering and (cave.gateS + total) * 0.5 or cave.gateS * 0.5
    elseif shot.at == "end" then
        target = total + shot.ahead * unit
    else
        target = shot.ahead * unit
    end
    return here >= target
end

---Points the camera for a shot.
function CaveDockingTest:aimShot(shot)
    local site, ship = self.sites[1], self.subject
    local base = site.base
    local function world(p)
        local w = site.rot:mulV(Vec3f(p[1] * site.scale, p[2] * site.scale, p[3] * site.scale))
        return Position(site.pos.x + w.x, site.pos.y + w.y, site.pos.z + w.z)
    end
    local function worldDir(d)
        local w = site.rot:mulV(Vec3f(d[1], d[2], d[3]))
        return { w.x, w.y, w.z }
    end
    local axis = base.front.axis
    local side = norm({ axis[3], 0, -axis[1] })
    if shot.cam == "chase" then
        -- The point `behind` ship radii back along the glide (straight on past its start).
        local docking = ship.entity:get(Docking.Docking)
        local cave = docking.cave
        local i = docking.cursor or 1
        local back = shot.behind * ship.radius
        local j = i
        while j > 1 and cave.s[i] - cave.s[j] < back do j = j - 1 end
        local p, q = cave.pts[i], cave.pts[j]
        local d = { q[1] - p[1], q[2] - p[2], q[3] - p[3] }
        local l = math.sqrt(d[1] * d[1] + d[2] * d[2] + d[3] * d[3])
        if l < back * 0.5 then
            local n = cave.pts[math.min(#cave.pts, i + 1)]
            d = norm({ p[1] - n[1], p[2] - n[2], p[3] - n[3] })
            d = { d[1] * back, d[2] * back, d[3] * back }
            l = back
        end
        local up = { 0, l * shot.lift, 0 }
        local dir = worldDir(norm({ d[1] + up[1], d[2] + up[2], d[3] + up[3] }))
        self:aim(ship.rb:getPos(), dir, l)
    else
        -- Off the berth toward the chamber's middle (its way in is clear), turned aside and up as far as
        -- a clear line of sight allows, so the ship and its clamp show.
        local port = portOf(ship) or ship.port
        local at = { port.x, port.y, port.z }
        local hub = port.via and port.via[#port.via] or { port.x + port.dx, port.y + port.dy, port.z + port.dz }
        local toHub = norm({ hub[1] - at[1], hub[2] - at[2], hub[3] - at[3] })
        local across = math.abs(toHub[2]) < 0.95 and norm({ -toHub[3], 0, toHub[1] }) or { 1, 0, 0 }
        local distance = ship.radius * 4.5
        local reach = distance / site.scale
        local dir = toHub
        for _, k in ipairs({ { 0.7, 0.4 }, { -0.7, 0.4 }, { 0.5, -0.3 }, { -0.5, -0.3 }, { 0.3, 0.2 }, { -0.3, 0.2 }, { 0, 0 } }) do
            local d = norm({ toHub[1] + across[1] * k[1], toHub[2] + across[2] * k[1] + k[2], toHub[3] + across[3] * k[1] })
            local hit = false
            for _, body in ipairs(site.bodies) do
                if body:castLocalRay(Vec3f(at[1], at[2], at[3]), Vec3f(d[1] * reach * 1.2, d[2] * reach * 1.2, d[3] * reach * 1.2), 1) >= 0 then
                    hit = true
                end
            end
            if not hit then dir = d; break end
        end
        self:aim(world(at), worldDir(dir), distance)
    end
end

function CaveDockingTest:updateShots()
    if not self.shots or self.shot or not self.subject then return end
    local shot = self.shots[self.shotIndex]
    if shot and self:shotDue(shot) then
        self.shot = shot
        self.shotFrames = 0
        self:aimShot(shot)
        EventBus:setTimeScale(SHOT_SCALE)
    end
end

---@param data EventData
function CaveDockingTest:onPreSim(data)
    local ok, err = coroutine.resume(self.cases)
    if not ok then
        Log.Warn("CaveDockingTest: %s", tostring(err))
        self.failed = self.failed + 1
        self:quit(Core.ExitCode.Failure)
    end
end

---@param data EventData
function CaveDockingTest:onSim(data)
    if not self.shot then self.pacing:fit(data:deltaTime()) end
    local advance = math.min(data:deltaTime(), self.maxStepS)
    local steps = math.max(1, math.ceil(advance / SUBSTEP_S))
    for _ = 1, steps do
        local dt = advance / steps
        self.simSteps = self.simSteps + 1
        GravityWellSystem:update(dt, self.world:getSolverSubsteps())
        TravelDriveSystem:update(dt)
        ShipFlightSystem:update()
        self.world:update(dt)
    end
    if self.simSteps > 2 then
        self:followShips()
        self:checkStep()
        self:updateShots()
    end
end

---@param data EventData
function CaveDockingTest:onInput(data)
    self:handleAppInput()
    if self.shot then EventBus:setTimeScale(SHOT_SCALE) else self.pacing:apply() end
end

---@param data EventData
function CaveDockingTest:onRender(data)
    StationMotionSystem:update()
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
end

---@param data EventData
function CaveDockingTest:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.shot then return end
    self.shotFrames = self.shotFrames + 1
    if self.shotFrames >= SHOT_FRAMES then
        local path = string.format("%s/%s.png", self.shotsDir, self.shot.name)
        self:captureSave(path)
        Log.Info("CaveDockingTest: shot %s", path)
        self.shot = nil
        self.shotIndex = self.shotIndex + 1
        self.pacing:apply()
    end
end

return CaveDockingTest
