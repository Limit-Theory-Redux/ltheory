-- Measures how a ship flown by the player's autopilot turns at the corners of a planned path. It flies
-- round a large moon to a goal beyond it (several moon sizes, two course lengths): under the travel
-- drive the nose must not turn away from a corner's course. It flies to a station's port from off the
-- ports' plane: on the corner's arc the nose must turn no further than the arc. A failed check is
-- logged and ends with a failure exit code.

local Application         = require("States.Application")
local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local ControlOwnerSystem  = require("Modules.Constructs.Systems.ControlOwnerSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                 = require("Modules.Navigation")
local FlightScene         = require("States.App.Tests.Support.FlightScene")
local NoseSwing           = require("States.App.Tests.Support.NoseSwing")
local DockingComponents   = require("Modules.Docking.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class ConstructsTurnWiggleTest: Application
local TurnWiggleTest = Subclass("ConstructsTurnWiggleTest", Application)

local STEP = 1 / 60
-- Safety limits that turn a hang into a failure: the wait for the plan, and the flight, in seconds.
local PLAN_WAIT_S = 30
local MAX_FLIGHT_S = 3000
local MS_PER_S = 1000

-- The course lengths in game units.
local COURSES = { { name = "short", length = 12000 }, { name = "long", length = 2e6 } }
-- The radius of the moon in the way, as a share of the course's length.
local BLOCKER_SHARES = { 0.15, 0.2, 0.3 }
local WELL_SHARE = 1.2
local GOAL_RADIUS = 136
local START_GAP = 1000

-- A turn rate above this, in radians per second, is a turn; one against the last such is a reversal.
local TURNING_RATE = 0.02
local TRACE_EVERY_STEPS = 6
-- A turn is traced for this long after the ship is sent on to a corner, in seconds.
local TRACE_AFTER_CORNER_S = 5
-- How much further off the course than when it was sent on the nose may swing, in radians.
local TURN_AWAY_TOLERANCE = math.rad(5)
-- A corner is sharp when the nose is more than this off the new course, in radians.
local SHARP_TURN = math.rad(90)

-- A station of real size, and starts off its ports' plane, in game units.
local STATION_M = 3000
local PORT_STARTS = { { 0, 5, 0 }, { 5, 5, 5 }, { 2, -5, 1 }, { 0, 5000, 0 } }
-- How much more than an arc's angle the nose may turn while it is flown, in radians.
local ARC_TURN_TOLERANCE = math.rad(10)

local angleBetween = NoseSwing.angleBetween

function TurnWiggleTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("ConstructsTurnWiggleTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---One simulation step in the order the apps use.
function TurnWiggleTest:step()
    Nav.update(STEP)
    AutoPilotSystem:update()
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---Waits for the plan of the flight that has just been engaged, which a worker makes.
---@return boolean planned False when the wait ran out
function TurnWiggleTest:awaitPlan(ship)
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

---Flies one course and logs its turns.
---@param course { name: string, length: gameunit }
---@param share number
function TurnWiggleTest:fly(course, share)
    local label = string.format("%s %.2f", course.name, share)
    local length = course.length
    local radius = share * length

    local blocker = FlightScene.spawnMoon(self.world, Position(length / 2, 0, 0), radius, WELL_SHARE * radius)
    local goal = FlightScene.spawnMoon(self.world, Position(length, 0, 0), GOAL_RADIUS)
    GravityWellSystem:collectZones()
    local ship = FlightScene.spawnShip(self.world, Position(START_GAP, 0, 0), { autoPilot = true })
    ControlOwnerSystem:setManual(ship.entity, true)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    -- Sensing and the planner read the query index as the last physics update left it.
    self.world:update(STEP)
    Nav.attach(self.world)
    AutoPilotSystem:engage(ship.entity, goal.entity)
    local order = ship.entity:get(ConstructComponents.AutoPilot):getOrder()
    self:check(self:awaitPlan(ship), label .. ": the plan comes")
    Nav.update(STEP)

    local lastForward, lastTurn, arrivedAt, plan, index = ship.rb:getRot():getForward(), nil, nil, nil, nil
    local reversals, onArc, changedAt = 0, false, 0
    -- How far off the course the nose was when sent on, and the most it has swung beyond that.
    local offAtChange, turnedAway = nil, 0
    for stepIndex = 1, math.floor(MAX_FLIGHT_S / STEP) do
        self:step()
        local at = stepIndex * STEP
        local flight = order:isValid() and order:get(Nav.Components.OrderFlight)
        local current = flight and flight.plan
        local follower = current and current.follower or nil
        if follower and current ~= plan then
            plan = current
            local turns, from = {}, ship.rb:getPos()
            local points = { from }
            for _, point in ipairs(follower.points) do points[#points + 1] = follower:pointPlanned(point) end
            points[#points + 1] = follower:pointPlanned(follower.goal)
            for i = 2, #points - 1 do
                local a, b, c = points[i - 1], points[i], points[i + 1]
                local turn = angleBetween({ x = b.x - a.x, y = b.y - a.y, z = b.z - a.z },
                    { x = c.x - b.x, y = c.y - b.y, z = c.z - b.z })
                local corner = follower.points[i - 1]
                turns[#turns + 1] = string.format("%.0f deg%s%s", math.deg(turn),
                    corner.radius > 0 and " arc" or "", corner.drive and " drive" or "")
            end
            Log.Info("TurnWiggle %s t=%.1f: plan with %d corners: %s", label, at, #follower.points,
                table.concat(turns, ", "))
        end

        local forward = ship.rb:getRot():getForward()
        local turn = {
            x = (lastForward.y * forward.z - lastForward.z * forward.y) / STEP,
            y = (lastForward.z * forward.x - lastForward.x * forward.z) / STEP,
            z = (lastForward.x * forward.y - lastForward.y * forward.x) / STEP,
        }
        lastForward = forward
        local rate = math.sqrt(turn.x * turn.x + turn.y * turn.y + turn.z * turn.z)

        local reversed = false
        if rate > TURNING_RATE then
            if lastTurn and turn.x * lastTurn.x + turn.y * lastTurn.y + turn.z * lastTurn.z < 0 then
                reversals, reversed = reversals + 1, true
            end
            lastTurn = turn
        end

        local arc = follower ~= nil and follower.arc ~= nil
        local changed = follower and (follower.index ~= index or arc ~= onArc)
        if follower then index, onArc = follower.index, arc end

        if changed then changedAt, offAtChange = at, nil end
        if follower and not follower.finished and drive:isActive() and at - changedAt <= TRACE_AFTER_CORNER_S then
            local pos, target = ship.rb:getPos(), follower.target
            local off = angleBetween(forward, { x = target.x - pos.x, y = target.y - pos.y, z = target.z - pos.z })
            if not offAtChange then
                offAtChange = off
                if off > SHARP_TURN then self.sharpTurns = self.sharpTurns + 1 end
            end
            turnedAway = math.max(turnedAway, off - offAtChange)
        end
        local tracing = at - changedAt <= TRACE_AFTER_CORNER_S and stepIndex % TRACE_EVERY_STEPS == 0
        if follower and (changed or reversed or tracing) then
            local input = ship.entity:get(ConstructComponents.ControlInput)
            local rot = ship.rb:getRot()
            local f, r, u = forward, rot:getRight(), rot:getUp()
            local tf, tr, tu = input:getThrustForward(), input:getThrustRight(), input:getThrustUp()
            local thrust = {
                x = f.x * tf + r.x * tr + u.x * tu,
                y = f.y * tf + r.y * tr + u.y * tu,
                z = f.z * tf + r.z * tr + u.z * tu,
            }
            local pos, velocity = ship.rb:getPos(), ship.rb:getVelocity()
            local target = follower.target
            local course_ = { x = target.x - pos.x, y = target.y - pos.y, z = target.z - pos.z }
            Log.Info("TurnWiggle %s t=%.2f: corner %d%s%s%s, nose off course %.1f, velocity off course %.1f, nose off velocity %.1f, thrust off course %.1f, nose off thrust %.1f deg, thrust %.2f %.2f %.2f, rate %.3f, speed %.0f, to target %.0f",
                label, at, follower.index, follower.finished and " finished" or "", arc and " arc" or "",
                reversed and " REVERSAL" or "", math.deg(angleBetween(forward, course_)),
                math.deg(angleBetween(velocity, course_)), math.deg(angleBetween(forward, velocity)),
                math.deg(angleBetween(thrust, course_)), math.deg(angleBetween(forward, thrust)),
                tf, tr, tu, rate, velocity:length(), pos:distance(target))
            if drive:isActive() and changed then Log.Info("TurnWiggle %s t=%.2f: under the drive", label, at) end
        end

        if not AutoPilotSystem:isActive(ship.entity) then
            arrivedAt = at
            break
        end
    end

    self:check(arrivedAt ~= nil, label .. ": the ship arrives")
    self:check(turnedAway <= TURN_AWAY_TOLERANCE, label .. ": the nose turns toward the course",
        string.format("%.1f deg further off it", math.deg(turnedAway)))
    Log.Info("TurnWiggle %s: %d reversals of the nose, arrival after %s s", label, reversals, tostring(arrivedAt))

    AutoPilotSystem:disengage(ship.entity)
    Nav.update(0)
    AutoPilotSystem:update()
    Nav.detach()
    Registry:destroyEntity(blocker.zone)
    Registry:destroyEntity(goal.zone)
    FlightScene.despawn(self.world, { ship, blocker, goal })
    GravityWellSystem:collectZones()
end

---Flies to a port of a station of real size from `from`, which is off the ports' plane, so the way in
---ends on a corner's arc. On the arc the nose must turn no further than the arc does.
---@param from number[] Game units from the station
function TurnWiggleTest:flyToPort(from)
    local label = string.format("port from %.0f,%.0f,%.0f", from[1], from[2], from[3])
    local body = FlightScene.spawnBody(self.world, Position(0, 0, 0), UniverseScaleConfig:toGameUnits(STATION_M,
        "starSystem"))
    body.entity:add(ConstructComponents.SpaceStation())
    body.entity:add(DockingComponents.DockingPorts())
    GravityWellSystem:collectZones()
    local ship = FlightScene.spawnShip(self.world, Position(from[1], from[2], from[3]), { autoPilot = true })
    ControlOwnerSystem:setManual(ship.entity, true)
    self.world:update(STEP)
    Nav.attach(self.world)
    AutoPilotSystem:engage(ship.entity, body.entity)
    local order = ship.entity:get(ConstructComponents.AutoPilot):getOrder()
    self:check(self:awaitPlan(ship), label .. ": the plan comes")

    local lastForward, arcTurn, turned, arrived = ship.rb:getRot():getForward(), nil, 0, false
    for _ = 1, math.floor(MAX_FLIGHT_S / STEP) do
        self:step()
        if not AutoPilotSystem:isActive(ship.entity) then
            arrived = true
            break
        end
        local plan = order:get(Nav.Components.OrderFlight).plan
        local follower = plan and plan.follower
        local forward = ship.rb:getRot():getForward()
        if follower and follower.arc then
            local arc = follower:currentArc()
            if arc then arcTurn = arc.turn end
            turned = turned + angleBetween(lastForward, forward)
        end
        lastForward = forward
    end

    self:check(arrived, label .. ": the ship arrives")
    self:check(arcTurn ~= nil, label .. ": the way in has an arc")
    if arcTurn then
        self:check(turned <= arcTurn + ARC_TURN_TOLERANCE, label .. ": the nose turns no further than the arc",
            string.format("%.0f deg on an arc of %.0f", math.deg(turned), math.deg(arcTurn)))
    end

    AutoPilotSystem:disengage(ship.entity)
    Nav.update(0)
    AutoPilotSystem:update()
    Nav.detach()
    FlightScene.despawn(self.world, { ship, body })
    GravityWellSystem:collectZones()
end

function TurnWiggleTest:onInit()
    self.passed, self.failed, self.sharpTurns = 0, 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    for _, course in ipairs(COURSES) do
        for _, share in ipairs(BLOCKER_SHARES) do self:fly(course, share) end
    end

    self:check(self.sharpTurns > 0, "a sharp corner is flown under the drive")
    for _, from in ipairs(PORT_STARTS) do self:flyToPort(from) end

    Log.Info("ConstructsTurnWiggleTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TurnWiggleTest
