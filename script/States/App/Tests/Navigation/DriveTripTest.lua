-- Checks that a trip under the travel drive takes a heavy ship about as long as a light one. A MoveTo
-- order flies each flight profile to a point straight off the ship's side, near and far: the ship comes
-- round to it, keeps its nose on it while the drive brakes, and arrives. A ship whose torque is too weak
-- for its size flies past instead. From the moment the drive starts to charge, every profile's trip lasts
-- as long as the Solo's: to the same distance from the point, since a ship has arrived once the point is
-- within its hull, which a huge ship reaches much sooner. The simulation is stepped by hand with `Nav.update`. Logs each trip's time and
-- each failed check, and ends with a failure exit code.

local Application           = require("States.Application")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                   = require("Modules.Navigation")
local NavConfig             = require("Config.Navigation.NavConfig")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightScene           = require("States.App.Tests.Support.FlightScene")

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
}
-- A trip, from the drive's charge on, is within this share of the Solo's.
local SAME_TRIP = 0.1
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
---@return number trip Simulated seconds from then until the ship is, or at its top speed would be, within
---`NavConfig.pointArrival` of the point
function DriveTripTest:fly(case, au)
    local profile = FlightProfileRegistry:get(Enums.FlightProfile[case.profile])
    local ship = FlightScene.spawnShip(self.world, Position(0, 0, 0),
        { profile = profile, radius = ScaleConfig:toGameUnits(case.radiusM, "starSystem") })
    self.world:update(STEP)
    local side, length = ship.rb:getRot():getRight(), ScaleConfig:auToGameUnits(au)
    local goal = Position(side.x * length, side.y * length, side.z * length)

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
    local hullAhead = math.max(0, ScaleConfig:toGameUnits(case.radiusM, "starSystem") - NavConfig.pointArrival())
    return arrived and turn or nil, seconds - turn + hullAhead / profile.maxSpeed
end

function DriveTripTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)

    for _, au in ipairs(TRIPS_AU) do
        local solo
        for _, case in ipairs(SHIPS) do
            local turn, trip = self:fly(case, au)
            if turn then
                solo = solo or trip
                Log.Info("NavigationDriveTripTest: %s, %g AU: %.1f s turning, then %.1f s", case.profile, au,
                    turn, trip)
                self:check(math.abs(trip - solo) <= SAME_TRIP * solo,
                    string.format("%s, %g AU: the trip lasts as long as the Solo's", case.profile, au),
                    string.format("%.1f s against %.1f s", trip, solo))
            end
        end
    end

    Log.Info("NavigationDriveTripTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return DriveTripTest
