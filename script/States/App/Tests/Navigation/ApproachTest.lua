-- Checks where a ship stops at a target:
--   * which approach applies: the default of each kind, a profile's own radii, a spec an order names;
--   * the stop distance: the gap between the hulls, the least gap of a distance in target radii, and
--     the Point approaches that have none;
--   * flights to a large and to a small asteroid, which end outside the hull;
--   * an Orbit's radius, with and without an altitude, and a flight onto its circle;
--   * the plan to a stop inside a body's safe sphere;
--   * the estimates from a ship and from a point;
--   * the flight profiles that are refused.
-- The simulation is stepped by hand with `Nav.update`. Logs each failed check and ends with a failure
-- exit code.

local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local CelestialComponents   = require("Modules.CelestialObjects.Components")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                   = require("Modules.Navigation")
local NavConfig             = require("Config.Navigation.NavConfig")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local ApproachSpec          = require("Shared.Types.ApproachSpec")
local FlightProfile         = require("Shared.Types.FlightProfile")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local ApproachSpecs         = require("Shared.Helpers.ApproachSpecs")
local OrderGoals            = require("Shared.Helpers.OrderGoals")
local PlanFlight            = require("Shared.Helpers.PlanFlight")
local FlightScene           = require("States.App.Tests.Support.FlightScene")

---@class NavigationApproachTest: Application
local ApproachTest = Subclass("NavigationApproachTest", Application)

local Status = Enums.NavOrderStatus
local Kind   = Enums.ApproachKind

local STEP = 1 / 60
-- Bounds that turn a flight or a wait that never ends into a failure.
local PLAN_WAIT_S  = 30
local MS_PER_S     = 1000
local MAX_FLIGHT_S = 240
local MAX_SETTLE_S = 120
local MAX_ORBIT_S  = 600
-- A ship that has arrived is within this many arrival radii of its goal.
local ARRIVED_SLACK = 2
-- The engine counts a ship as arrived within at least this many of its radii.
local MIN_ARRIVAL_RADII = 2
-- The speed under which a ship is at rest, in game units per second.
local STOPPED = 1e-4
-- Relative tolerance between two distances that are computed the same way.
local SAME = 1e-6

-- Distances, in game units: how far a body is from the ship's start, a large body and a rock so small
-- that the least gap between the hulls decides its stop.
local BODY_AT     = 100
local BODY_RADIUS = 10
local ROCK_RADIUS = 0.01
-- A ship's radius for the checks of the formula alone.
local HULL        = 0.005
-- The share of an orbit's radius a ship on the circle may stray from it.
local ORBIT_STRAY = 0.25

-- Ids of the profiles the test registers.
local OVERRIDE_ID, PARTIAL_ID, WIDE_GAP_ID, REFUSED_ID, INSIDE_ID = 2001, 2002, 2003, 2004, 2005
local OWN_RADII = { planet = 2, moon = 2.5, asteroid = 3, station = 4 }
local WIDE_GAP_RADII = 10
-- Planet radii below the planner's safe radius factor.
local INSIDE_RADII = 1.2

local KINDS = {
    { key = "planet",   marker = CelestialComponents.Planet,       spec = Enums.ApproachSpec.PlanetStandOff },
    { key = "moon",     marker = CelestialComponents.Moon,         spec = Enums.ApproachSpec.MoonStandOff },
    { key = "asteroid", marker = CelestialComponents.Asteroid,     spec = Enums.ApproachSpec.AsteroidStandOff },
    { key = "station",  marker = ConstructComponents.SpaceStation, spec = Enums.ApproachSpec.StationApproach },
}

function ApproachTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("NavigationApproachTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---@param got number|nil
---@param want number
---@param what string
function ApproachTest:checkSame(got, want, what)
    self:check(got ~= nil and math.abs(got - want) <= SAME * math.max(1, math.abs(want)), what,
        string.format("%s, want %.6f", tostring(got), want))
end

---The arguments of a profile: the Solo one's, with `changes`.
---@param id FlightProfileId
---@param changes table
---@return table
local function profileArgs(id, changes)
    local args = {}
    for field, value in pairs(FlightProfileRegistry:get(Enums.FlightProfile.Solo)) do args[field] = value end
    args.id, args.name = id, "ApproachTest" .. id
    for field, value in pairs(changes) do args[field] = value end
    return args
end

---@param at Position
---@param profile FlightProfile|nil The Solo one when nil
---@return { entity: Entity, rb: RigidBody }
function ApproachTest:ship(at, profile)
    local ship = FlightScene.spawnShip(self.world, at, { profile = profile })
    self.world:update(STEP)
    return ship
end

---A fixed sphere of `radius` at `BODY_AT` along x, of the kind of `marker` when given.
---@param radius gameunit
---@param marker table|nil A component class
---@return { entity: Entity, rb: RigidBody }
function ApproachTest:body(radius, marker)
    local body = FlightScene.spawnBody(self.world, Position(BODY_AT, 0, 0), radius)
    if marker then body.entity:add(marker()) end
    self.world:update(STEP)
    return body
end

function ApproachTest:despawn(things)
    FlightScene.despawn(self.world, things)
    self.world:update(STEP)
end

---One step of the simulation, in the order a frame runs it.
function ApproachTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---Steps until `done()` holds, for at most `seconds` of simulated time.
---@param done fun(): boolean
---@param seconds number
---@return boolean reached
function ApproachTest:flyUntil(done, seconds)
    for _ = 1, math.floor(seconds / STEP) do
        if done() then return true end
        self:step()
    end
    return done()
end

---Updates with no time passing until the order's plan has come back; the ship doesn't move.
---@param order Entity
function ApproachTest:awaitPlan(order)
    local start = InstantTime.Now()
    while Nav.status(order) == Status.Planning
        and InstantTime.Now():durationSince(start) < PLAN_WAIT_S * MS_PER_S do
        Nav.update(0)
    end
    self:check(Nav.status(order) ~= Status.Planning, "the plan comes back")
end

---The default of each kind, a profile's own radii in its place, and a named spec over both.
function ApproachTest:caseResolution()
    local solo = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    local named = ApproachSpec.Of { kind = Kind.StandOff, radii = BODY_RADIUS }
    for _, kind in ipairs(KINDS) do
        local name = "the approach to a " .. kind.key .. ": "
        local entity = Registry:createEntity()
        entity:add(kind.marker())
        self:check(ApproachSpecs.For(entity, nil, solo) == ApproachSpec.Of(kind.spec), name .. "the kind's default")
        self:checkRadii(name .. "the default: ", entity, solo, NavConfig.approachRadii[kind.key], kind.key)
        self:checkRadii(name .. "the profile's own: ", entity, self.own, OWN_RADII[kind.key], kind.key)
        local partial = kind.key == "asteroid" and OWN_RADII.asteroid or NavConfig.approachRadii[kind.key]
        self:checkRadii(name .. "a profile with the asteroid's only: ", entity, self.partial, partial, kind.key)
        self:check(ApproachSpecs.For(entity, named, self.own) == named, name .. "a named spec comes first")
        Registry:destroyEntity(entity)
    end

    local other = Registry:createEntity()
    local spec = ApproachSpecs.For(other, nil, self.own)
    self:check(ApproachSpecs.RadiiFor(other, self.own) == nil and spec:getRadii() == nil and spec:getGap() ~= nil,
        "a target of no kind has no radii, and a gap")
    Registry:destroyEntity(other)
end

---The spec of a target is at `radii`: a stand-off, or for a station a point that far ahead of its nose.
---@param name string
---@param target Entity
---@param profile FlightProfile
---@param radii number
---@param kind string
function ApproachTest:checkRadii(name, target, profile, radii, kind)
    self:check(ApproachSpecs.RadiiFor(target, profile) == radii, name .. "the radii")
    local spec = ApproachSpecs.For(target, nil, profile)
    if kind ~= "station" then
        self:check(not spec:isPoint() and spec:getRadii() == radii, name .. "a stand-off at the radii")
        return
    end
    self:check(spec:isPoint(), name .. "a point")
    if not spec:isPoint() then return end
    local centre, rotation = Position(0, 0, 0), Quat.Identity()
    local point = spec:pointOf(centre, BODY_RADIUS, rotation)
    local nose = rotation:getForward()
    self:checkSame(point.x * nose.x + point.y * nose.y + point.z * nose.z, radii * BODY_RADIUS,
        name .. "ahead of the nose")
    self:checkSame(point:distance(centre), radii * BODY_RADIUS, name .. "on the nose's line")
end

---The distance in target radii, or the least gap between the hulls when that is farther; a gap as it is.
function ApproachTest:caseStandOff()
    local solo = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    local least = (1 + solo.approachGapRadii) * HULL
    local standOff = PlanFlight.standOff
    self:checkSame(standOff(BODY_AT, HULL, solo, nil, 1.5), BODY_AT * 1.5, "a large target: its radii")
    self:checkSame(standOff(ROCK_RADIUS, HULL, solo, nil, 1.5), ROCK_RADIUS + least, "a small target: the least gap")
    self:checkSame(standOff(ROCK_RADIUS, HULL, self.wideGap, nil, 1.5), ROCK_RADIUS + (1 + WIDE_GAP_RADII) * HULL,
        "a profile's wider least gap")
    self:checkSame(standOff(0, HULL, solo, nil, 1.5), least, "a target of no radius")
    self:checkSame(standOff(BODY_AT, HULL, solo, nil, 0.5), BODY_AT + least, "radii inside the target")
    self:checkSame(standOff(ROCK_RADIUS, 0, solo, nil, 1.5), ROCK_RADIUS * 1.5, "a ship with no hull")

    -- Smaller than the least gap, which a gap doesn't get.
    local gap = HULL / 5
    self:checkSame(standOff(BODY_AT, HULL, solo, gap), BODY_AT + HULL + gap, "a gap is between the hulls")
    self:checkSame(PlanFlight.arrivalRadius(BODY_AT, HULL, solo, gap), NavConfig.arrivalShare * gap,
        "a gap's arrival radius is a share of it")
    self:checkSame(PlanFlight.arrivalRadius(BODY_AT, HULL, solo, nil, 1.5),
        NavConfig.arrivalShare * (BODY_AT * 0.5 - HULL), "the arrival radius is a share of the space between the hulls")
    self:check(not pcall(standOff, BODY_AT, HULL, solo), "neither a gap nor radii is refused")
    self:check(not pcall(standOff, BODY_AT, HULL, solo, gap, 1.5), "both a gap and radii are refused")
end

---The goals an order flies to: a named spec's gap or radii, and a point, which has no least gap.
function ApproachTest:caseGoals()
    local solo = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    local rock = self:body(ROCK_RADIUS, CelestialComponents.Asteroid)
    local radius = rock.rb:getBoundingRadius()

    local inside = ApproachSpec.Of { kind = Kind.StandOff, radii = 0.5 }
    local goal = OrderGoals.approach(rock.entity, inside, HULL, solo)
    self:checkSame(goal.safeRange, radius + (1 + solo.approachGapRadii) * HULL,
        "a named spec's radii get the least gap")

    local gapM = 10
    local gap = ScaleConfig:toGameUnits(gapM, "starSystem")
    goal = OrderGoals.approach(rock.entity, ApproachSpec.Of { kind = Kind.StandOff, gapM = gapM }, HULL, solo)
    self:checkSame(goal.safeRange, radius + HULL + gap, "a named spec's gap counts the ship's radius")
    self:checkSame(goal.arrivalRadius, NavConfig.arrivalShare * gap, "and arrives within a share of the gap")
    self:despawn({ rock })

    local station = self:body(ROCK_RADIUS, ConstructComponents.SpaceStation)
    goal = OrderGoals.moveTo(station.entity, nil, HULL, solo)
    self:checkSame(goal.targetPos:distance(station.rb:getPos()),
        NavConfig.approachRadii.station * station.rb:getBoundingRadius(), "a point stays where its spec puts it")
    self:despawn({ station })
end

---Flies a MoveTo to an asteroid: the ship stops at its stand-off, comes to rest and never touches it.
---@param name string
---@param radius gameunit
function ApproachTest:flyTo(name, radius)
    local ship = self:ship(Position(0, 0, 0))
    local body = self:body(radius, CelestialComponents.Asteroid)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship.entity)
    local hull, target = ship.rb:getBoundingRadius(), body.rb:getBoundingRadius()
    local radii = NavConfig.approachRadii.asteroid
    local stop = PlanFlight.standOff(target, hull, profile, nil, radii)
    local tolerance = ARRIVED_SLACK * math.max(PlanFlight.arrivalRadius(target, hull, profile, nil, radii),
        MIN_ARRIVAL_RADII * hull)

    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = body.entity })
    Nav.update(0)
    self:awaitPlan(order)
    local closest = math.huge
    local function distance()
        local dist = ship.rb:getPos():distance(body.rb:getPos())
        closest = math.min(closest, dist)
        return dist
    end
    local done = self:flyUntil(function()
        distance()
        return Nav.status(order) == Status.Done
    end, MAX_FLIGHT_S)
    local atEnd = distance()
    self:check(done, name .. "the order is done", string.format("%.4f from the centre", atEnd))
    self:check(math.abs(atEnd - stop) <= tolerance, name .. "the ship is at the stand-off",
        string.format("%.4f of %.4f", atEnd, stop))

    local rested = self:flyUntil(function()
        distance()
        return ship.rb:getSpeed() < STOPPED
    end, MAX_SETTLE_S)
    self:check(rested, name .. "the ship comes to rest", tostring(ship.rb:getSpeed()))
    self:check(closest > target + hull, name .. "the ship stays outside the hull",
        string.format("%.4f of %.4f", closest, target + hull))

    if not done then Nav.cancel(order) end
    self:step()
    Nav.release(order)
    self:despawn({ ship, body })
end

---The radius of the circle an Orbit flies to, from the distance the order reports as left.
---@param profile FlightProfile
---@param radius gameunit The target's
---@param marker table|nil
---@param altitude number|nil
---@return gameunit|nil circle
---@return gameunit target The target body's radius
---@return gameunit hull The ship's radius
function ApproachTest:circleOf(profile, radius, marker, altitude)
    local ship = self:ship(Position(0, 0, 0), profile)
    local body = self:body(radius, marker)
    local order = Nav.order(ship.entity, Nav.Orders.Orbit { target = body.entity, altitude = altitude })
    Nav.update(0)
    local left = Nav.progress(order).distanceLeft
    local circle = left and ship.rb:getPos():distance(body.rb:getPos()) - left or nil
    local target, hull = body.rb:getBoundingRadius(), ship.rb:getBoundingRadius()
    Nav.cancel(order)
    self:step()
    Nav.release(order)
    self:despawn({ ship, body })
    return circle, target, hull
end

function ApproachTest:caseOrbitRadius()
    local solo = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    for _, kind in ipairs(KINDS) do
        local name = "an orbit of a " .. kind.key .. ": "
        local circle, target = self:circleOf(solo, BODY_RADIUS, kind.marker)
        self:checkSame(circle, target * NavConfig.approachRadii[kind.key], name .. "the kind's radii")
        circle, target = self:circleOf(self.own, BODY_RADIUS, kind.marker)
        self:checkSame(circle, target * OWN_RADII[kind.key], name .. "the profile's own radii")
    end

    local circle, target = self:circleOf(self.own, BODY_RADIUS)
    self:checkSame(circle, target * NavConfig.genericOrbitRadii, "an orbit of a target of no kind: the generic radii")
    circle, target = self:circleOf(self.own, BODY_RADIUS, CelestialComponents.Asteroid, 2)
    self:checkSame(circle, target * 2, "an orbit at an altitude: the altitude, over the profile's radii")
    local hull
    circle, target, hull = self:circleOf(solo, ROCK_RADIUS, CelestialComponents.Asteroid, 1.2)
    self:checkSame(circle, target + (1 + solo.approachGapRadii) * hull,
        "an orbit at a low altitude of a small target: the least gap")
end

---An Orbit at a profile's own radii flies onto its circle.
function ApproachTest:caseOrbitFlight()
    local name = "a flight onto an orbit: "
    local ship = self:ship(Position(0, 0, 0), self.own)
    local body = self:body(BODY_RADIUS / 2, CelestialComponents.Asteroid)
    local circle = body.rb:getBoundingRadius() * OWN_RADII.asteroid
    local order = Nav.order(ship.entity, Nav.Orders.Orbit { target = body.entity })
    local flight = order:get(Nav.Components.OrderFlight)
    local function straying()
        return math.abs(ship.rb:getPos():distance(body.rb:getPos()) - circle)
    end
    Nav.update(0)
    self:awaitPlan(order)
    local joined = self:flyUntil(function() return flight.tracking end, MAX_FLIGHT_S)
    self:check(joined, name .. "the order tracks the circle", string.format("off by %.2f", straying()))
    local settled = self:flyUntil(function() return flight.tracking and straying() <= ORBIT_STRAY * circle end,
        MAX_ORBIT_S)
    self:check(settled, name .. "the ship is on the circle", string.format("off by %.2f of %.2f", straying(), circle))
    Nav.cancel(order)
    self:step()
    Nav.release(order)
    self:despawn({ ship, body })
end

---A profile's radii below the planner's safe radius factor stop the ship inside the body's safe
---sphere, and the ship still gets a plan there, round a body in the way too.
function ApproachTest:caseInsideSafeSphere()
    self:check(INSIDE_RADII < Config.game.autoPilot.safeRadiusFactor.planet,
        "a stop inside a safe sphere: the radii are below the safe factor")
    for _, blocked in ipairs({ false, true }) do
        local name = "a stop inside a safe sphere" .. (blocked and ", past a body: " or ": ")
        local ship = self:ship(Position(0, 0, 0), self.inside)
        local things = { ship, self:body(BODY_RADIUS, CelestialComponents.Planet) }
        if blocked then
            local between = FlightScene.spawnBody(self.world, Position(BODY_AT / 2, 1, 0), BODY_RADIUS / 2)
            between.entity:add(CelestialComponents.Planet())
            self.world:update(STEP)
            things[#things + 1] = between
        end

        local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = things[2].entity })
        Nav.update(0)
        self:awaitPlan(order)
        local plan = order:get(Nav.Components.OrderFlight).plan
        local want = blocked and PlanFlight.Phase.Plan or PlanFlight.Phase.Final
        self:check(plan ~= nil and plan.phase == want, name .. "the plan is flown",
            string.format("phase %s, want %s", tostring(plan and plan.phase), want))
        if blocked then
            -- A line a ship drifts onto is told from one that clears the body in the way.
            local from = ship.rb:getPos()
            local aside = Position(BODY_AT / 2, BODY_AT, 0)
            self:check(PlanFlight.crossesBody(plan, from, Position(BODY_AT, 0, 0)),
                name .. "the line through the body in the way is blocked")
            self:check(not PlanFlight.crossesBody(plan, from, aside),
                name .. "a line that clears the body in the way is not blocked")
            self:check(not PlanFlight.crossesBody(plan, Position(BODY_AT / 2, 0, 0), aside),
                name .. "a line that starts inside the body's safe sphere is not blocked by it")
        end

        Nav.cancel(order)
        self:step()
        Nav.release(order)
        self:despawn(things)
    end
end

---An estimate ends where the flight would: at the ship's stand-off, and for a start that is a point at
---the profile's, with no hull.
function ApproachTest:caseEstimates()
    local solo = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    for _, case in ipairs({
        { name = "the default", profile = solo, radius = BODY_RADIUS, radii = NavConfig.approachRadii.asteroid },
        { name = "the profile's own radii", profile = self.own, radius = BODY_RADIUS, radii = OWN_RADII.asteroid },
        { name = "the least gap", profile = self.wideGap, radius = ROCK_RADIUS, radii = NavConfig.approachRadii.asteroid },
    }) do
        local name = "an estimate, " .. case.name .. ": "
        local ship = self:ship(Position(0, 0, 0), case.profile)
        local body = self:body(case.radius, CelestialComponents.Asteroid)
        local target, hull = body.rb:getBoundingRadius(), ship.rb:getBoundingRadius()
        local length = ship.rb:getPos():distance(body.rb:getPos())

        local stop = PlanFlight.standOff(target, hull, case.profile, nil, case.radii)
        local fromShip = Nav.estimate(ship.entity, body.entity)
        self:checkSame(fromShip.distance, (length - stop) * NavConfig.estimateDetourFactor, name .. "from a ship")

        local fromPoint = Nav.estimate(Position(0, 0, 0), body.entity, case.profile)
        self:checkSame(fromPoint.distance, (BODY_AT - target * case.radii) * NavConfig.estimateDetourFactor,
            name .. "from a point")
        self:despawn({ ship, body })
    end
end

function ApproachTest:caseRefusedProfiles()
    local function refused(what, changes)
        self:check(not pcall(FlightProfile, profileArgs(REFUSED_ID, changes)), "a profile with " .. what .. " is refused")
    end
    local missing = profileArgs(REFUSED_ID, {})
    missing.approachGapRadii = nil
    self:check(not pcall(FlightProfile, missing), "a profile with no least gap is refused")
    refused("a least gap of 0", { approachGapRadii = 0 })
    refused("a negative least gap", { approachGapRadii = -1 })
    refused("approach radii of 1", { approachRadii = { planet = 1 } })
    refused("approach radii below 1", { approachRadii = { moon = 0.5 } })
    refused("infinite approach radii", { approachRadii = { asteroid = math.huge } })
    refused("approach radii that are not a number", { approachRadii = { station = 0 / 0 } })
    refused("approach radii as text", { approachRadii = { station = "2" } })
    refused("approach radii of an unknown kind", { approachRadii = { comet = 2 } })
    refused("one number for its approach radii", { approachRadii = 2 })
    self:check(not FlightProfileRegistry:has(REFUSED_ID), "a refused profile is not registered")
end

function ApproachTest:onInit()
    self.passed, self.failed = 0, 0

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    self.own = FlightProfile(profileArgs(OVERRIDE_ID, { approachRadii = OWN_RADII }))
    self.partial = FlightProfile(profileArgs(PARTIAL_ID, { approachRadii = { asteroid = OWN_RADII.asteroid } }))
    self.wideGap = FlightProfile(profileArgs(WIDE_GAP_ID, { approachGapRadii = WIDE_GAP_RADII }))
    self.inside = FlightProfile(profileArgs(INSIDE_ID, { approachRadii = { planet = INSIDE_RADII } }))

    Nav.attach(self.world)

    self:caseResolution()
    self:caseStandOff()
    self:caseGoals()
    self:flyTo("a flight to a large asteroid: ", BODY_RADIUS)
    self:flyTo("a flight to a small asteroid: ", ROCK_RADIUS)
    self:caseOrbitRadius()
    self:caseOrbitFlight()
    self:caseInsideSafeSphere()
    self:caseEstimates()
    self:caseRefusedProfiles()

    Nav.detach()
    Log.Info("NavigationApproachTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ApproachTest
