-- Checks the navigation estimates: a flight in open space (with and without the travel drive), a stand-off
-- to an entity, a destination or a start inside a hull and a target that is gone, the risk of a
-- cost zone on the line and how a cost profile weighs it, the slowdown in a planet's drive zone, a planet in the
-- way and one beside it at a star system's scale, a goal just past a body, and the batch form on a worker (the
-- same numbers as the single form, in the targets' order, and a discarded request). Logs each failed check and ends with a failure exit code.

local Application          = require("States.Application")
local Registry             = require("Core.ECS.Registry")
local CoreComponents       = require("Modules.Core.Components")
local PhysicsComponents    = require("Modules.Physics.Components")
local SpatialComponents    = require("Modules.Spatial.Components")
local SpatialEntities      = require("Modules.Spatial.Entities")
local ConstructComponents  = require("Modules.Constructs.Components")
local NavigationComponents = require("Modules.Navigation.Components")
local Nav                  = require("Modules.Navigation")
local NavConfig            = require("Config.Navigation.NavConfig")
local CostProfileRegistry  = require("Shared.Registries.CostProfileRegistry")
local PlanFlight           = require("Shared.Helpers.PlanFlight")
local ApproachSpecs        = require("Shared.Helpers.ApproachSpecs")
local TravelDriveMath      = require("Shared.Helpers.TravelDriveMath")
local NavEstimate          = require("Shared.Helpers.NavEstimate")
local FlightScene          = require("States.App.Tests.Support.FlightScene")

---@class NavigationEstimateTest: Application
local EstimateTest = Subclass("NavigationEstimateTest", Application)

-- A bound that turns a worker that never answers into a failure.
local WORKER_WAIT_S = 60
local MS_PER_S      = 1000
-- Relative tolerance between two estimates that are computed the same way.
local SAME = 1e-9

-- Distances, in game units. A flight beyond the drive's shortest leg (about 1.8 for the test ship:
-- `NavConfig.driveMinLegTimeS` at its top speed, and twice `NEAR` is under it) uses the drive.
local FAR       = 20000
local NEAR      = 0.5
local BODY_AT   = 80
local BODY_RADIUS = 25
-- The cost zone on the line: its place along it, radius and cost per unit of length.
local ZONE_AT, ZONE_RADIUS, ZONE_COST = 5000, 400, 2.5
-- The planet that slows the drive: where it lies across the line, its radius and the speed it orbits at.
-- Early on the line, where the drive wants more than the planet's zone allows near its centre.
local PLANET_AT = { x = 3000, y = 300, z = 0 }
local PLANET_RADIUS = 50
local PLANET_SPEEDUP = 0.01
-- A planet in the way: its radius, where it lies along the line and how far off it (inside its radius: the
-- line runs through it), and how far an estimate may be from the plan's time.
local BLOCKER_RADIUS = 600
local BLOCKED = { { at = 8000, off = 0 }, { at = 8000, off = 500 }, { at = 630, off = 0 } }
local BLOCKED_WITHIN = 0.3
-- Beside the line, at a star system's scale (game units of 10 km): a flight of 2 AU by a planet of the Earth's size
-- half way, this many of its radii off the line, the first just in its way; and how far an estimate may be from a
-- fine integration of the drive's law along the line.
local AU, EARTH_RADIUS, OPEN_CAP = 1.496e7, 637.1, 5e8
local BESIDE = { 1.64, 1.66, 3, 10, 60 }
local BESIDE_WITHIN = 0.1

function EstimateTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("NavigationEstimateTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---@param a number|nil
---@param b number|nil
---@return boolean
local function same(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) <= SAME * math.max(1, math.abs(a), math.abs(b))
end

---A sphere cost zone on the line, with a cost and tags.
---@param at Position
---@param tag string
---@return Entity
local function costZone(at, tag)
    local zone = SpatialEntities.Zone()
    zone:get(SpatialComponents.Shape):setShape(Enums.ZoneShape.Sphere)
    zone:get(SpatialComponents.Shape):setRadius(ZONE_RADIUS)
    zone:get(PhysicsComponents.Transform):setPos(at)
    zone:add(NavigationComponents.PathCost(ZONE_COST))
    zone:add(CoreComponents.Tag(tag))
    return zone
end

function EstimateTest:ship(at)
    local ship = FlightScene.spawnShip(self.world, at)
    self.world:update(1 / 60)
    return ship
end

function EstimateTest:release(things)
    FlightScene.despawn(self.world, things)
    self.world:update(1 / 60)
end

---What the travel-drive law says for a flight in open space.
---@param profile FlightProfile
---@param length gameunit The straight distance
---@param arrival gameunit
---@param driveUsed boolean
---@return number seconds
local function lawTime(profile, length, arrival, driveUsed)
    local cfg = Config.game.travelDrive
    local openCap = cfg.maxSpeedByZone[Enums.GravityWellZone.OpenSpace]
    local distance = length * NavConfig.estimateDetourFactor
    local time = TravelDriveMath.travelTime(distance, arrival, profile.maxSpeed, cfg.rampDownSpeed, cfg.drag,
        openCap, driveUsed)
    if not driveUsed then return time end
    -- A ship standing still with its drive idle: the jump out, charging and the climb.
    return time + TravelDriveMath.jumpOutDelay(cfg.chargeRequired, 1, TravelDriveMath.climbRate(profile.driveDoubleS),
        distance, profile.maxSpeed, cfg.rampDownSpeed, cfg.drag, openCap)
end

---Flights in open space: the lengthened distance, top speed for a near point and the drive for a far
---one, a point start (which needs a flight profile and has no drive), and a ship already at its goal.
function EstimateTest:caseOpenSpace()
    local name = "open space: "
    local ship = self:ship(Position(0, 0, 0))
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship.entity)
    local arrival = NavConfig.pointArrival()

    local far = Nav.estimate(ship.entity, Position(FAR, 0, 0))
    self:check(far.reachable, name .. "a point is reachable")
    self:check(same(far.distance, FAR * NavConfig.estimateDetourFactor), name .. "the distance is the line's, lengthened",
        tostring(far.distance))
    self:check(same(far.time, lawTime(profile, FAR, arrival, true)), name .. "a far point is timed under the drive",
        tostring(far.time))
    self:check(far.risk == 0, name .. "no cost zone, no risk")

    local near = Nav.estimate(ship.entity, Position(NEAR, 0, 0))
    self:check(same(near.time, lawTime(profile, NEAR, arrival, false)), name .. "a near point is flown at top speed",
        tostring(near.time))
    local twice = Nav.estimate(ship.entity, Position(2 * NEAR, 0, 0))
    self:check(near.time > 0 and twice.time > near.time, name .. "a farther point takes longer (no drive)")
    self:check(far.time < lawTime(profile, FAR, arrival, false),name .. "the drive beats top speed on a far point")

    local noDrive = Nav.estimate(Position(0, 0, 0), Position(FAR, 0, 0), profile)
    self:check(same(noDrive.time, lawTime(profile, FAR, arrival, false)), name .. "a start that is a point flies with no drive")
    self:check(noDrive.time > far.time, name .. "the drive is faster")

    -- The jump out: the charge and the climb on a far flight; less while the drive charges or climbs,
    -- none once it runs as fast as the braking law has it.
    local cfg = Config.game.travelDrive
    local lawOnly = TravelDriveMath.travelTime(FAR * NavConfig.estimateDetourFactor, arrival, profile.maxSpeed,
        cfg.rampDownSpeed, cfg.drag, cfg.maxSpeedByZone[Enums.GravityWellZone.OpenSpace], true)
    local jumpOut = far.time - lawOnly
    local lawMult = TravelDriveMath.brakingMultiplier(FAR * NavConfig.estimateDetourFactor, profile.maxSpeed,
        TravelDriveMath.brakingTime(cfg.rampDownSpeed, cfg.drag))
    local climbS = profile.driveDoubleS * math.log(lawMult) / math.log(2)
    self:check(jumpOut > cfg.chargeRequired + climbS / 2 and jumpOut < cfg.chargeRequired + climbS,
        name .. "a standing start pays the jump out: the charge and the climb", tostring(jumpOut))
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    drive:setState("charging")
    drive:setChargeTime(cfg.chargeRequired * 0.5)
    local charging = Nav.estimate(ship.entity, Position(FAR, 0, 0))
    -- Half the charge left saves about half of it (less its share flown at the peak).
    self:check(math.abs(far.time - charging.time - cfg.chargeRequired * 0.5) < 1e-3,
        name .. "a charging drive pays what is left",
        tostring(far.time - charging.time))
    drive:setState("active")
    drive:setCurrentMult(math.sqrt(lawMult))
    local climbing = Nav.estimate(ship.entity, Position(FAR, 0, 0))
    self:check(climbing.time > lawOnly and climbing.time < charging.time - climbS / 4,
        name .. "a drive half way up its climb pays the rest of it", tostring(climbing.time - lawOnly))
    drive:setCurrentMult(lawMult)
    local running = Nav.estimate(ship.entity, Position(FAR, 0, 0))
    self:check(same(far.time - running.time, jumpOut), name .. "a running drive pays no jump out",
        tostring(far.time - running.time))
    drive:setState("idle")
    drive:setChargeTime(0)
    drive:setCurrentMult(1)

    local here = Nav.estimate(ship.entity, ship.rb:getPos())
    self:check(here.reachable and here.time == 0 and here.distance == 0, name .. "a ship at its goal needs no time")
    self:check(not pcall(Nav.estimate, Position(0, 0, 0), Position(NEAR, 0, 0)), name .. "a point start needs a flight profile")
    self:release({ ship })
end

---An entity target is estimated to its stand-off; a ship already inside it has arrived, and a target
---that is gone is not reachable.
function EstimateTest:caseEntityTarget()
    local name = "an entity: "
    local ship = self:ship(Position(0, 0, 0))
    local body = FlightScene.spawnBody(self.world, Position(BODY_AT, 0, 0), BODY_RADIUS)
    self.world:update(1 / 60)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship.entity)

    local spec = ApproachSpecs.For(body.entity, nil, profile)
    local hull = ship.rb:getBoundingRadius()
    local standOff = PlanFlight.standOff(BODY_RADIUS, hull, profile, spec:getGap(), spec:getRadii())
    local result = Nav.estimate(ship.entity, body.entity)
    self:check(result.reachable and same(result.distance, (BODY_AT - standOff) * NavConfig.estimateDetourFactor),
        name .. "the path ends at the stand-off", tostring(result.distance))
    local length = BODY_AT - standOff
    local driveUsed = length * NavConfig.estimateDetourFactor > PlanFlight.driveMinLength(profile)
    local arrival = PlanFlight.arrivalRadius(BODY_RADIUS, hull, profile, spec:getGap(), spec:getRadii())
    self:check(same(result.time, lawTime(profile, length, arrival, driveUsed)),
        name .. "and counts the stand-off's arrival radius", tostring(result.time))

    local inside = Nav.estimate(Position(BODY_AT - standOff / 2, 0, 0), body.entity, profile)
    self:check(inside.reachable and inside.time == 0, name .. "a ship already inside the stand-off has arrived")

    local gone = FlightScene.spawnBody(self.world, Position(BODY_AT, BODY_AT, 0), BODY_RADIUS)
    self:release({ gone })
    local missing = Nav.estimate(ship.entity, gone.entity)
    self:check(not missing.reachable and missing.time == nil, name .. "a target that is gone is not reachable")
    self:release({ ship, body })
end

---A goal or a start inside a body's hull is not reachable.
function EstimateTest:caseHull()
    local name = "a hull: "
    local ship = self:ship(Position(0, 0, 0))
    -- A station is a body of the system, which the estimate keeps clear of.
    local station = FlightScene.spawnBody(self.world, Position(BODY_AT, 0, 0), BODY_RADIUS)
    station.entity:add(ConstructComponents.SpaceStation())
    self.world:update(1 / 60)

    local inside = Nav.estimate(ship.entity, Position(BODY_AT + BODY_RADIUS / 2, 0, 0))
    self:check(not inside.reachable and inside.time == nil and inside.distance == nil and inside.risk == nil,
        name .. "a point inside a body is not reachable")
    local outside = Nav.estimate(ship.entity, Position(BODY_AT + BODY_RADIUS * 2, 0, 0))
    self:check(outside.reachable, name .. "a point outside it is")
    local startInside = Nav.estimate(Position(BODY_AT, 0, 0), Position(0, 0, 0),
        ConstructComponents.FlightProfile.ProfileOf(ship.entity))
    self:check(not startInside.reachable, name .. "a start inside a body is not reachable")
    self:release({ ship, station })
end

---The risk of a cost zone on the line is its cost times the chord, weighed by the cost profile, and 0
---for a line that misses it.
function EstimateTest:caseRisk()
    local name = "a cost zone: "
    local ship = self:ship(Position(0, 0, 0))
    local zone = costZone(Position(ZONE_AT, 0, 0), "AsteroidField")
    local goal = Position(FAR, 0, 0)

    local plain = Nav.estimate(ship.entity, goal)
    self:check(same(plain.risk, ZONE_COST * 2 * ZONE_RADIUS), name .. "the risk is the cost times the chord",
        tostring(plain.risk))

    local cautious = Nav.estimate(ship.entity, goal, nil, CostProfileRegistry:get(Enums.CostProfile.Cautious))
    local weight = CostProfileRegistry:get(Enums.CostProfile.Cautious):weightOf(CoreComponents.Tag("AsteroidField"))
    self:check(weight > 1 and same(cautious.risk, plain.risk * weight), name .. "a cautious profile weighs it more",
        tostring(cautious.risk))
    local bold = Nav.estimate(ship.entity, goal, nil, CostProfileRegistry:get(Enums.CostProfile.Bold))
    self:check(bold.risk == 0, name .. "a bold profile makes it free")

    local aside = Nav.estimate(ship.entity, Position(FAR, 2 * ZONE_RADIUS * 4, 0))
    self:check(aside.risk == 0, name .. "a line that misses the zone has no risk")
    local short = Nav.estimate(ship.entity, Position(ZONE_AT, 0, 0))
    self:check(same(short.risk, ZONE_COST * ZONE_RADIUS), name .. "a line that ends in the zone counts the part inside",
        tostring(short.risk))
    Registry:destroyEntity(zone)
    self:release({ ship })
end

---A planet's drive zone on the line slows a drive flight, and neither a flight with no drive nor a line
---that misses the zone.
function EstimateTest:caseDriveZone()
    local name = "a drive zone: "
    local ship = self:ship(Position(0, 0, 0))
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship.entity)
    local goal = Position(FAR, 0, 0)
    local clear = Nav.estimate(ship.entity, goal)

    local well = FlightScene.buildWell(self.world, Position(PLANET_AT.x, PLANET_AT.y, PLANET_AT.z), PLANET_RADIUS,
        PLANET_SPEEDUP)
    self.world:update(1 / 60)
    local slowed = Nav.estimate(ship.entity, goal)
    self:check(slowed.reachable and slowed.time > clear.time, name .. "a planet's zone on the line slows the drive",
        string.format("%.1f against %.1f", slowed.time, clear.time))
    -- The planet holds the drive at least to its cap where the line passes closest (`TravelDriveMath.bodyCap`):
    -- the flight can't take longer than the whole line flown at that cap.
    local drive = Config.game.travelDrive
    local ramp = TravelDriveMath.rampLength(drive.rampDownSpeed, drive.drag, profile.maxSpeed)
    local closest = math.sqrt(PLANET_AT.y * PLANET_AT.y + PLANET_AT.z * PLANET_AT.z)
    local lowest = TravelDriveMath.bodyCap(drive.maxSpeedByZone[Enums.GravityWellZone.OpenSpace],
        drive.maxSpeedByZone[Enums.GravityWellZone.Planet], PLANET_RADIUS, closest, ramp)
    local ceiling = FAR * NavConfig.estimateDetourFactor / (profile.maxSpeed * lowest) + clear.time
    self:check(slowed.time < ceiling, name .. "by less than the line flown at the planet's cap where it passes",
        string.format("%.1f of at most %.1f", slowed.time, ceiling))
    local noDrive = Nav.estimate(Position(0, 0, 0), goal, profile)
    self:check(same(noDrive.time, lawTime(profile, FAR, NavConfig.pointArrival(), false)),
        name .. "a flight with no drive is not slowed by a zone")
    -- A body caps the drive by the height over it, at any distance: a line leading away from the planet
    -- is slowed less than one that passes it.
    local behind = Nav.estimate(ship.entity, Position(-FAR, 0, 0))
    self:check(behind.time < slowed.time, name .. "a line leading away from the planet is slowed less",
        string.format("%.1f against %.1f", behind.time, slowed.time))
    FlightScene.despawnWell(self.world, well)
    FlightScene.despawn(self.world, { well.planetBody })
    self:release({ ship })
end

---The seconds the planner's own path to a point takes; nil when no plan came.
---@param ship table
---@param goal Position
---@return number|nil
local function plannedTime(ship, goal)
    local plan = PlanFlight.begin(ship.entity, ship.entity:get(PhysicsComponents.RigidBody):getRigidBody(), goal, 0,
        NavConfig.pointArrival())
    local start = InstantTime.Now()
    while InstantTime.Now():durationSince(start) < WORKER_WAIT_S * MS_PER_S do
        if PlanFlight.receive(plan) then return plan.result.times[#plan.result.times] end
    end
    return nil
end

---A planet in the way is flown round: the flight is timed on that way, about as the planner's own path is, from
---far off and from low over the planet, and not along the line through the planet.
function EstimateTest:caseBodyInTheWay()
    local name = "a planet in the way: "
    local goal = Position(FAR, 0, 0)
    for _, case in ipairs(BLOCKED) do
        local ship = self:ship(Position(0, 0, 0))
        local well = FlightScene.buildWell(self.world, Position(case.at, case.off, 0), BLOCKER_RADIUS, PLANET_SPEEDUP)
        self.world:update(1 / 60)
        local estimate, planned = Nav.estimate(ship.entity, goal), plannedTime(ship, goal)
        Log.Info("NavigationEstimateTest: %splanet at %g, %g off the line: estimated %.1f s, planned %.1f s", name,
            case.at, case.off, estimate.time or -1, planned or -1)
        self:check(planned ~= nil and estimate.reachable and math.abs(estimate.time / planned - 1) <= BLOCKED_WITHIN,
            name .. "the estimate is about the plan's time", string.format("%.1f against %.1f", estimate.time or -1,
                planned or -1))
        FlightScene.despawnWell(self.world, well)
        FlightScene.despawn(self.world, { well.planetBody })
        self:release({ ship })
    end
end

---A ship at a star system's scale, its drive at full speed already, and a body as the estimate's scene has it.
local FAST = { maxSpeed = 0.03, detourFactor = 1, openCap = OPEN_CAP, rampDownSpeed = 2, driveDrag = 1, climbRate = 1,
    startMult = OPEN_CAP }
---@param x number
---@param y number
---@param radius number
---@return NavEstimateScene
local function sceneWith(x, y, radius)
    local Body, body = NavEstimate.Body, {}
    body[Body.X + 1], body[Body.Y + 1], body[Body.Z + 1] = x, y, 0
    body[Body.Hull + 1], body[Body.ZoneRadius + 1] = radius, 3 * radius
    body[Body.ZoneCap + 1], body[Body.Safe + 1] = 2, 1.5 * radius
    return { bodies = body, bodyCount = 1, zones = {}, zoneCount = 0 }
end

---The estimated seconds from the origin to a point of the line's plane.
---@return number
local function secondsTo(scene, x, y)
    return NavEstimate.many(scene, FAST, { 0, 0, 0 }, { x, y, 0, 0.1, 1 }, 1)[1].time
end

---The seconds the drive's law loses beside a body, integrated finely along the line.
---@param off number Of the body from the line, half way
---@param length number
---@return number
local function lostBeside(off, length)
    local braking = TravelDriveMath.brakingTime(FAST.rampDownSpeed, FAST.driveDrag)
    local ramp, lost, steps = braking * FAST.maxSpeed, 0, 20000
    for side = -1, 1, 2 do
        local before = 0
        for k = 1, steps do
            local to = (k / steps) ^ 4 * length * 0.5
            local along = (before + to) * 0.5
            local free = TravelDriveMath.cappedMultiplier(
                TravelDriveMath.brakingMultiplier(length * 0.5 + side * along, FAST.maxSpeed, braking), OPEN_CAP)
            if free >= TravelDriveMath.HANDOVER_MULT then
                local held = TravelDriveMath.cappedMultiplier(free, TravelDriveMath.bodyCap(OPEN_CAP, 2, EARTH_RADIUS,
                    math.sqrt(off * off + along * along), ramp))
                lost = lost + (to - before) * (1 / held - 1 / free) / FAST.maxSpeed
            end
            before = to
        end
    end
    return lost
end

---A planet beside the line holds the drive as low as one just in its way: the time doesn't jump as the line clears
---it, and is about what the law gives.
function EstimateTest:caseBodyBesideTheLine()
    local name, length = "a planet beside the line: ", 2 * AU
    local open = secondsTo(sceneWith(length * 0.5, 100 * AU, 1), length, 0)
    local before
    for _, radii in ipairs(BESIDE) do
        local off = radii * EARTH_RADIUS
        local time = secondsTo(sceneWith(length * 0.5, off, EARTH_RADIUS), length, 0)
        if radii > 1.65 then
            local law = open + lostBeside(off, length)
            self:check(math.abs(time / law - 1) <= BESIDE_WITHIN, name .. "the drive's law's time",
                string.format("%g radii off: %.1f against %.1f", radii, time, law))
        end
        if radii == 1.66 then
            self:check(math.abs(time / before - 1) <= 0.05, name .. "no jump as the line clears it",
                string.format("%.1f against %.1f", time, before))
        end
        before = time
    end
end

---A goal just off a body's surface, on its far side, tens of AU out, has a time, though what is left of the way there
---past the body is less than the numbers tell apart.
function EstimateTest:caseGoalJustPastABody()
    local without, far = 0, 30 * AU
    for k = 0, 2000 do
        local radius = 170 + k * 0.01
        local time = secondsTo(sceneWith(far, 0, radius), far + radius * (1 + 1e-6 * (k % 7)), 1e-4 * k)
        if time ~= time then without = without + 1 end
    end
    self:check(without == 0, "a goal just past a moon: every flight has a time", string.format("%d without", without))
end

---Waits for the estimates of a request, for at most `WORKER_WAIT_S` of real time.
---@param request integer
---@return NavEstimateResult[]|nil
local function awaitEstimates(request)
    local start = InstantTime.Now()
    while InstantTime.Now():durationSince(start) < WORKER_WAIT_S * MS_PER_S do
        local estimates = Nav.takeEstimates(request)
        if estimates then return estimates end
    end
    return nil
end

---The batch form on the worker gives the single form's numbers in the targets' order, once, and a
---discarded request is never given and doesn't block the next.
function EstimateTest:caseBatch()
    local name = "a batch: "
    local ship = self:ship(Position(0, 0, 0))
    local body = FlightScene.spawnBody(self.world, Position(BODY_AT, 0, 0), BODY_RADIUS)
    local station = FlightScene.spawnBody(self.world, Position(0, BODY_AT, 0), BODY_RADIUS)
    station.entity:add(ConstructComponents.SpaceStation())
    local gone = FlightScene.spawnBody(self.world, Position(0, 0, BODY_AT), BODY_RADIUS)
    local zone = costZone(Position(ZONE_AT, 0, 0), "AsteroidField")
    self.world:update(1 / 60)
    local targets = { Position(FAR, 0, 0), body.entity, Position(0, BODY_AT, 0), gone.entity, Position(NEAR, 0, 0) }
    self:release({ gone })

    local request = Nav.estimateMany(ship.entity, targets, nil, CostProfileRegistry:get(Enums.CostProfile.Cautious))
    local estimates = awaitEstimates(request)
    self:check(estimates ~= nil, name .. "the estimates come back")
    if estimates then
        self:check(#estimates == #targets, name .. "one estimate per target", tostring(#estimates))
        for i, target in ipairs(targets) do
            local single = Nav.estimate(ship.entity, target, nil, CostProfileRegistry:get(Enums.CostProfile.Cautious))
            local batch = estimates[i]
            self:check(batch.reachable == single.reachable and (not single.reachable or
                same(batch.time, single.time) and same(batch.distance, single.distance) and same(batch.risk, single.risk)),
                name .. "target " .. i .. " is the single estimate's")
        end
        self:check(estimates[1].reachable and not estimates[3].reachable and not estimates[4].reachable,
            name .. "the order is the targets'")
    end
    self:check(Nav.takeEstimates(request) == nil, name .. "estimates are given once")

    local dropped = Nav.estimateMany(ship.entity, targets)
    Nav.discardEstimates(dropped)
    local after = Nav.estimateMany(ship.entity, { Position(FAR, 0, 0) })
    local second = awaitEstimates(after)
    self:check(second ~= nil and #second == 1, name .. "a discarded request doesn't block the next")
    self:check(Nav.takeEstimates(dropped) == nil, name .. "a discarded request is never given")
    Registry:destroyEntity(zone)
    self:release({ ship, body, station })
end

function EstimateTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    self:caseOpenSpace()
    self:caseEntityTarget()
    self:caseHull()
    self:caseRisk()
    self:caseDriveZone()
    self:caseBodyInTheWay()
    self:caseBodyBesideTheLine()
    self:caseGoalJustPastABody()
    self:caseBatch()

    Log.Info("NavigationEstimateTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return EstimateTest
