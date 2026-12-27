-- Checks that a trip under the travel drive takes a ship as long as it is estimated to, light or heavy. A MoveTo
-- order flies each flight profile to a point straight off the ship's side, near and far: the ship comes
-- round to it, keeps its nose on it while the drive brakes, and arrives. A ship whose torque is too weak
-- for its size flies past instead. From the moment the drive starts to charge, the trip lasts as long as
-- the estimate from rest says, which counts the charge and the ship's own climb: to the same distance from the
-- point, since a ship has arrived once the point is within its hull, which a huge ship reaches much sooner. A
-- heavier ship builds up speed more slowly, so its trip is the longer one. Then ships fly from one station to
-- another, past a third in the way: no drive runs or charges near a station, the route goes round the third with
-- the drive running, and the trip lasts as long as estimated. Last, a ship loses some thrust under the drive: it
-- keeps its plan until the drive is off, and arrives by a new one. The simulation is stepped by hand with
-- `Nav.update`. Logs each trip's time and each failed check, and ends with a failure exit code.

local Application           = require("States.Application")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                   = require("Modules.Navigation")
local NavConfig             = require("Config.Navigation.NavConfig")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightScene           = require("States.App.Tests.Support.FlightScene")
local TravelDriveMath       = require("Shared.Helpers.TravelDriveMath")
local FlightProfileHelper   = require("Shared.Helpers.FlightProfileHelper")
local GravityWellSystem     = require("Modules.Physics.Systems.GravityWellSystem")

---@class NavigationDriveTripTest: Application
local DriveTripTest = Subclass("NavigationDriveTripTest", Application)

local Status = Enums.NavOrderStatus

local STEP = 1 / 60
-- The lengths of the trips, in astronomical units.
local TRIPS_AU = { 0.01, 1 }
-- The test hulls are spheres: `radiusM` gives each the turning inertia of the largest ship that flies
-- the profile. A long, slim hull 1 km in radius turns like a sphere of 800 m.
local SHIPS = {
    { profile = "Solo",      radiusM = 15 },
    { profile = "Drone",     radiusM = 18 },
    { profile = "Freighter", radiusM = 25 },
    { profile = "Warship",   radiusM = 90 },
    { profile = "Bulk",      radiusM = 400 },
    { profile = "Capital",   radiusM = 800 },
    { profile = "Dreadnought", radiusM = 1650 },
}
-- A trip, from the drive's charge on, is within this share of its estimate.
local AS_ESTIMATED = 0.1
-- The trips between stations: which ships, how far, and the stations' radius and how far off the straight way
-- the one between them lies, in metres.
local STATION_SHIPS = { "Solo", "Freighter", "Bulk" }
local STATION_TRIP_M, STATION_RADIUS_M, STATION_OFF_M = 200e3, 1000, 1500
-- The gap between the hulls at which a trip between stations starts, in ship radii.
local START_GAP_RADII = 4
-- The share of its thrust a ship has left when it loses some under the drive.
local THRUST_LEFT = 0.9
-- Bounds that turn a trip or a plan that never ends into a failure.
local MAX_TRIP_S  = 400
local PLAN_WAIT_S = 30
local MS_PER_S    = 1000

function DriveTripTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("NavigationDriveTripTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---One step of the simulation, in the order a frame runs it.
function DriveTripTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---Updates with no time passing until the order's plan has come back; the ship doesn't move.
---@param order Entity
function DriveTripTest:awaitPlan(order)
    local start = InstantTime.Now()
    repeat
        Nav.update(0)
    until Nav.status(order) ~= Status.Planning
        or InstantTime.Now():durationSince(start) > PLAN_WAIT_S * MS_PER_S
end

---Flies one ship to a point off its right side.
---@param case { profile: string, radiusM: number }
---@param au number The trip's length
---@return number|nil turn Simulated seconds until the drive charged; nil when the ship did not arrive
---@return number trip Simulated seconds from then until the ship is, or flying on would be, within
---`NavConfig.pointArrival` of the point
---@return number estimated Seconds the estimate gives the trip, from rest
function DriveTripTest:fly(case, au)
    local profile = FlightProfileRegistry:get(Enums.FlightProfile[case.profile])
    local ship = FlightScene.spawnShip(self.world, Position(0, 0, 0),
        { profile = profile, radius = ScaleConfig:toGameUnits(case.radiusM, "starSystem") })
    self.world:update(STEP)
    local side, length = ship.rb:getRot():getRight(), ScaleConfig:auToGameUnits(au)
    local goal = Position(side.x * length, side.y * length, side.z * length)

    local estimated = Nav.estimate(ship.entity, goal).time
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = goal })
    self:awaitPlan(order)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    local seconds, turn, driven = 0, nil, false
    while Nav.status(order) == Status.Active and seconds < MAX_TRIP_S do
        self:step()
        if drive:getState() ~= "idle" then turn = turn or seconds end
        seconds = seconds + STEP
        driven = driven or drive:isActive()
    end
    local arrived = Nav.status(order) == Status.Done
    local name = string.format("%s, %g AU: ", case.profile, au)
    self:check(arrived, name .. "the ship arrives", string.format("status %s after %.0f s, %.3g of the way left",
        tostring(Nav.status(order)), seconds, ship.rb:getPos():distance(goal) / length))
    self:check(driven, name .. "the travel drive runs")
    if not arrived then
        Nav.cancel(order)
        self:step()
    end
    Nav.release(order)
    FlightScene.despawn(self.world, { ship })
    self.world:update(STEP)
    turn = turn or 0
    -- What is left inside a hull larger than the arrival distance, as the braking law flies it.
    local arrival, tuning = NavConfig.pointArrival(), Config.game.travelDrive
    local hullAhead = TravelDriveMath.travelTime(math.max(arrival, ScaleConfig:toGameUnits(case.radiusM, "starSystem")),
        arrival, profile.maxSpeed, tuning.rampDownSpeed, tuning.drag,
        tuning.maxSpeedByZone[Enums.GravityWellZone.OpenSpace], true)
    return arrived and turn or nil, seconds - turn + hullAhead, estimated
end

---Flies one ship from beside a station to another, past a third.
---@param case { profile: string, radiusM: number }
function DriveTripTest:flyBetweenStations(case)
    local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end
    local profile = FlightProfileRegistry:get(Enums.FlightProfile[case.profile])
    local radius, stationRadius, length = units(case.radiusM), units(STATION_RADIUS_M), units(STATION_TRIP_M)
    local from = FlightScene.spawnStation(self.world, Position(0, 0, 0), stationRadius)
    local between = FlightScene.spawnStation(self.world, Position(units(STATION_OFF_M), 0, length / 2), stationRadius)
    local to = FlightScene.spawnStation(self.world, Position(0, 0, length), stationRadius)
    local start = Position(0, 0, stationRadius + radius * (1 + START_GAP_RADII))
    local ship = FlightScene.spawnShip(self.world, start, { profile = profile, radius = radius })
    ship.rb:setRot(Quat.FromLook(Vec3f(0, 0, 1), Vec3f(0, 1, 0)))
    self.world:update(STEP)

    local name = case.profile .. ", between stations: "
    local estimated = Nav.estimate(ship.entity, to.entity).time
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = to.entity })
    self:awaitPlan(order)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    local gap = FlightProfileHelper.stationGap(profile, ship.rb:getBoundingRadius())
    local seconds, starts, nearSteps, fastest, wasNear, wasActive = 0, 0, 0, 0, true, false
    while Nav.status(order) == Status.Active and seconds < MAX_TRIP_S do
        self:step()
        seconds = seconds + STEP
        local state = drive:getState()
        local near = GravityWellSystem:isStationNear(ship.rb:getPos(), gap)
        -- (a ship may enter in the step after the drive system looked)
        if near and wasNear and (state == "active" or state == "charging") then nearSteps = nearSteps + 1 end
        if near then fastest = math.max(fastest, wasNear and ShipFlightSystem:getSpeed(ship.entity) or 0) end
        if state == "active" and not wasActive then starts = starts + 1 end
        wasNear, wasActive = near, state == "active"
    end
    local arrived = Nav.status(order) == Status.Done
    -- What is left inside a hull larger than the arrival distance, near the station at top speed.
    seconds = seconds + math.max(0, radius - NavConfig.pointArrival()) / profile.maxSpeed
    Log.Info("NavigationDriveTripTest: %s%.1f s (estimated %.1f s), %d jumps, fastest near a station %.2f of its top speed",
        name, seconds, estimated, starts, fastest / profile.maxSpeed)
    self:check(arrived, name .. "the ship arrives", string.format("status %s", tostring(Nav.status(order))))
    self:check(nearSteps == 0, name .. "no drive runs or charges near a station", nearSteps .. " steps")
    self:check(starts == 1, name .. "the drive runs all the way round the station between", starts .. " jumps")
    self:check(math.abs(seconds - estimated) <= AS_ESTIMATED * estimated, name .. "the trip lasts as long as estimated",
        string.format("%.1f s against %.1f s", seconds, estimated))
    if not arrived then
        Nav.cancel(order)
        self:step()
    end
    Nav.release(order)
    FlightScene.despawn(self.world, { ship, from, between, to })
    GravityWellSystem:refreshStations()
    self.world:update(STEP)
end

---Flies a ship straight ahead that loses some of its thrust as soon as the drive runs.
function DriveTripTest:flyWithLessThrust()
    local ship = FlightScene.spawnShip(self.world, Position(0, 0, 0))
    self.world:update(STEP)
    local entity, nose, length = ship.entity, ship.rb:getRot():getForward(), ScaleConfig:auToGameUnits(TRIPS_AU[1])
    local goal = Position(nose.x * length, nose.y * length, nose.z * length)
    local estimated = Nav.estimate(entity, goal).time
    local order = Nav.order(entity, Nav.Orders.MoveTo { target = goal })
    self:awaitPlan(order)
    local drive, flight = entity:get(ConstructComponents.TravelDrive), entity:get(ConstructComponents.FlightProfile)
    local status, agent = order:get(Nav.Components.OrderStatus), entity:get(Nav.Components.NavAgent)
    local seconds, underDrive, afterDrive, weaker = 0, 0, 0, false
    while not status:hasEnded() and seconds < MAX_TRIP_S do
        if drive:isActive() and not weaker then
            local own = flight:getOwn()
            for name, value in pairs(flight:getClass()) do own[name] = value end
            own.thrustForward, own.thrustReverse = own.thrustForward * THRUST_LEFT, own.thrustReverse * THRUST_LEFT
            flight:setProfile(own)
            weaker = true
        end
        local idle = drive:getState() == "idle"
        self:step()
        seconds = seconds + STEP
        -- A new plan comes with a new agent.
        local now = entity:get(Nav.Components.NavAgent)
        if now and now ~= agent then
            if idle then afterDrive = afterDrive + 1 else underDrive = underDrive + 1 end
            agent = now
            self:awaitPlan(order)
        end
    end
    Log.Info("NavigationDriveTripTest: less thrust under the drive: %.1f s (estimated %.1f s)", seconds, estimated)
    self:check(weaker and underDrive == 0, "less thrust under the drive: the ship keeps its plan while the drive runs",
        underDrive .. " new ones")
    self:check(afterDrive == 1, "less thrust under the drive: it gets a new one once the drive is off",
        afterDrive .. " new ones")
    self:check(Nav.status(order) == Status.Done, "less thrust under the drive: the ship arrives",
        string.format("status %s", tostring(Nav.status(order))))
    self:check(math.abs(seconds - estimated) <= AS_ESTIMATED * estimated,
        "less thrust under the drive: the trip lasts as long as estimated",
        string.format("%.1f s against %.1f s", seconds, estimated))
    Nav.release(order)
    FlightScene.despawn(self.world, { ship })
    self.world:update(STEP)
end

function DriveTripTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)

    local soloDoubleS = FlightProfileRegistry:get(Enums.FlightProfile.Solo).driveDoubleS
    for _, au in ipairs(TRIPS_AU) do
        local solo
        for _, case in ipairs(SHIPS) do
            local turn, trip, estimated = self:fly(case, au)
            if turn then
                solo = solo or trip
                Log.Info("NavigationDriveTripTest: %s, %g AU: %.1f s turning, then %.1f s (estimated %.1f s)",
                    case.profile, au, turn, trip, estimated)
                self:check(math.abs(trip - estimated) <= AS_ESTIMATED * estimated,
                    string.format("%s, %g AU: the trip lasts as long as estimated", case.profile, au),
                    string.format("%.1f s against %.1f s", trip, estimated))
                self:check(FlightProfileRegistry:get(Enums.FlightProfile[case.profile]).driveDoubleS <= soloDoubleS
                    or trip > solo, string.format("%s, %g AU: a heavier ship takes longer than the Solo", case.profile, au),
                    string.format("%.1f s against %.1f s", trip, solo))
            end
        end
    end

    for _, case in ipairs(SHIPS) do
        for _, profile in ipairs(STATION_SHIPS) do
            if case.profile == profile then self:flyBetweenStations(case) end
        end
    end
    self:flyWithLessThrust()

    Log.Info("NavigationDriveTripTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return DriveTripTest
