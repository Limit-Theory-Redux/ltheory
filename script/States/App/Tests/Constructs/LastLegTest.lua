-- Checks that the route the autopilot shows ends in the leg the ship flies: a ship flown by the
-- player's autopilot round a large moon to a goal in a small well turns at the detour corner under the
-- travel drive, and once it has turned, the last leg the route shows (`Nav.route`) is the line it
-- flies, not the plan's line from the corner. Logs how far the ship is from the planned last leg when
-- it has turned, and each failed check, and ends with a failure exit code.

local Application         = require("States.Application")
local ConstructComponents = require("Modules.Constructs.Components")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local ControlOwnerSystem  = require("Modules.Constructs.Systems.ControlOwnerSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                 = require("Modules.Navigation")
local FlightScene         = require("States.App.Tests.Support.FlightScene")

---@class ConstructsLastLegTest: Application
local LastLegTest = Subclass("ConstructsLastLegTest", Application)

local STEP = 1 / 60
-- Safety limits that turn a hang into a failure: the wait for the plan, and the flight, in seconds.
local PLAN_WAIT_S = 30
local MAX_FLIGHT_S = 3000
local MS_PER_S = 1000

-- The scene, in game units: a large moon on the course, with a well a little wider than itself, and
-- the goal moon beyond it. The course passes through the large moon, so the plan has one detour corner.
local BLOCKER_AT = 1e6
local BLOCKER_RADIUS = 3e5
local BLOCKER_WELL = 1.2 * BLOCKER_RADIUS
local GOAL_AT = 2e6
local GOAL_RADIUS = 136
local START_GAP = 1000
-- How far the ship may lie from the line of the route's last leg once the plan is made from where it
-- had settled, as a share of its distance from the goal then (before the fix: about a tenth).
local MAX_OFF_ROUTE_SHARE = 0.01

local function offset(from, to)
    return { x = to.x - from.x, y = to.y - from.y, z = to.z - from.z }
end

---How far `point` lies from the line through `a` and `b`, game units.
local function distanceFromLine(point, a, b)
    local along, from = offset(a, b), offset(a, point)
    local length = math.sqrt(along.x * along.x + along.y * along.y + along.z * along.z)
    local cx = along.y * from.z - along.z * from.y
    local cy = along.z * from.x - along.x * from.z
    local cz = along.x * from.y - along.y * from.x
    return math.sqrt(cx * cx + cy * cy + cz * cz) / length
end

function LastLegTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("ConstructsLastLegTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---One simulation step in the order the apps use.
---@param order Entity
function LastLegTest:step(order)
    Nav.update(STEP)
    if not self.endedAs and order:get(Nav.Components.OrderStatus):hasEnded() then self.endedAs = Nav.status(order) end
    AutoPilotSystem:update()
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---Waits for the plan of the flight that has just been engaged, which a worker makes.
---@return boolean planned False when the wait ran out
function LastLegTest:awaitPlan(ship)
    Nav.update(0)
    AutoPilotSystem:update()
    local waitStart = InstantTime.Now()
    while AutoPilotSystem:isPlanning(ship.entity)
        and InstantTime.Now():durationSince(waitStart) < PLAN_WAIT_S * MS_PER_S do
        Nav.update(0)
        AutoPilotSystem:update()
    end
    return not AutoPilotSystem:isPlanning(ship.entity)
end

function LastLegTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    local blocker = FlightScene.spawnMoon(self.world, Position(BLOCKER_AT, 0, 0), BLOCKER_RADIUS, BLOCKER_WELL)
    local goalMoon = FlightScene.spawnMoon(self.world, Position(GOAL_AT, 0, 0), GOAL_RADIUS)
    GravityWellSystem:collectZones()

    local ship = FlightScene.spawnShip(self.world, Position(START_GAP, 0, 0), { autoPilot = true })
    ControlOwnerSystem:setManual(ship.entity, true)
    -- Sensing and the planner read the query index as the last physics update left it.
    self.world:update(STEP)
    Nav.attach(self.world)
    AutoPilotSystem:engage(ship.entity, goalMoon.entity)
    local order = ship.entity:get(ConstructComponents.AutoPilot):getOrder()

    self:check(self:awaitPlan(ship), "the plan comes")
    Nav.update(STEP)

    -- The last route drawn while the ship was on its way to the corner before the last one, and the
    -- planned last leg from it; where the ship was when it had turned; and how far the route's last
    -- leg then lies from the ship, over the rest of the flight.
    local drawn, turnedAt, turnedPlan = nil, nil, nil
    local worstAfter, arrivedAt, replanned, flownFrom = 0, nil, false, 0
    local route = {}
    for stepIndex = 1, math.floor(MAX_FLIGHT_S / STEP) do
        self:step(order)
        local flight = order:isValid() and order:get(Nav.Components.OrderFlight)
        local plan = flight and flight.plan
        local follower = plan and plan.follower
        if follower and not follower.finished then
            Nav.route(order, route)
            local count = #route
            if follower.index < #follower.points then
                if count >= 3 then drawn = { route[count - 1], route[count] } end
            elseif not turnedAt and drawn then
                turnedAt, turnedPlan = ship.rb:getPos(), plan
                Log.Info("ConstructsLastLegTest: turned at %.1f s; %d corners; %.0f from the planned last leg, which is %.0f long",
                    stepIndex * STEP, #follower.points, distanceFromLine(turnedAt, drawn[1], drawn[2]),
                    drawn[1]:distance(drawn[2]))
            end
            -- Only the plan made from where the ship had turned is judged, once it is flown.
            if turnedAt and plan ~= turnedPlan and count >= 2 then
                if not replanned then flownFrom = ship.rb:getPos():distance(route[count]) end
                replanned = true
                worstAfter = math.max(worstAfter, distanceFromLine(ship.rb:getPos(), route[count - 1], route[count]))
            end
        end
        if not AutoPilotSystem:isActive(ship.entity) then
            arrivedAt = stepIndex * STEP
            break
        end
    end

    self:check(turnedAt ~= nil, "the ship turns at the detour corner and flies the last leg")
    self:check(replanned, "the plan is made again once the ship has turned onto the last leg")
    self:check(worstAfter <= MAX_OFF_ROUTE_SHARE * flownFrom, "the ship flies the route's last leg",
        string.format("%.0f off it against %.0f", worstAfter, MAX_OFF_ROUTE_SHARE * flownFrom))
    self:check(arrivedAt ~= nil and self.endedAs == Enums.NavOrderStatus.Done, "the ship arrives",
        string.format("%s s, ended as %s", tostring(arrivedAt), tostring(self.endedAs)))
    Log.Info("ConstructsLastLegTest: after the turn the ship is at most %.0f from the route's last leg; arrival after %s s",
        worstAfter, tostring(arrivedAt))

    AutoPilotSystem:disengage(ship.entity)
    Nav.update(0)
    AutoPilotSystem:update()
    Nav.detach()
    FlightScene.despawn(self.world, { ship })

    Log.Info("ConstructsLastLegTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return LastLegTest
