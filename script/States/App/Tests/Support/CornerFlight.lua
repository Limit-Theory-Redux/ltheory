-- Flies a ship round the one corner of a two-leg plan as the order system does: a `PlanFollower` on
-- a `NavWorld` agent, the agent's axes written into the ship's control input, and the nose on course
-- while the drive is active or an arc is flown. The corner is one the travel drive is kept at, or one
-- it is released before, which is rounded with the planner's arc and flown on thrust.

local ConstructComponents = require("Modules.Constructs.Components")
local Corners             = require("Shared.Helpers.SystemPlannerCorners")
local NavAgentHelper      = require("Shared.Helpers.NavAgentHelper")
local NavSpeedCaps        = require("Shared.Helpers.NavSpeedCaps")
local PlanFollower        = require("Shared.Helpers.PlanFollower")
local PlanLine            = require("Shared.Helpers.PlanLine")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")

---@class CornerFlight
local CornerFlight = {}

-- The first leg, the run after the corner and the distance past the corner at which the flight ends,
-- each as the flight time at the run's speed, in seconds. The first leg is long enough for a ship that
-- starts at rest to reach its top speed.
local APPROACH_S = 10
local RUN_ON_S   = 60
local AFTER_S    = 12
-- A corner is reached within the distance a ship covers in this long at top speed, as in `PlanFlight`.
local PASS_TIME_S = 0.1
-- A bound that only turns a flight that never gets past the corner into a failure.
local MAX_S = 120

local function vec(v) return { x = v.x, y = v.y, z = v.z } end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function add(a, b, s) return { x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s } end
local function position(v) return Position(v.x, v.y, v.z) end

local listener = {
    pointPassed = function() end,
    arcFlown = function() end,
    legChanged = function() end,
    finished = function() end,
}

---The distance from `p` to the nearest point of the polyline `line`.
local function distanceToLine(p, line)
    local nearest = math.huge
    for i = 2, #line do
        local a = vec(line[i - 1])
        local leg, from = add(vec(line[i]), a, -1), add(p, a, -1)
        local squared = dot(leg, leg)
        local t = squared > 0 and math.max(0, math.min(1, dot(from, leg) / squared)) or 0
        local gap = add(from, leg, -t)
        nearest = math.min(nearest, math.sqrt(dot(gap, gap)))
    end
    return nearest
end

---Flies the ship from where it is, along its nose, to a corner that turns `degrees` to the right,
---and on along the second leg.
---@param world Physics
---@param ship { entity: Entity, rb: RigidBody }
---@param degrees number
---@param driven boolean Whether the drive is kept at the corner; the ship then flies at its speed already
---@param step fun() One simulation step of the drive, the flight model and the physics
---@param dt number The step's length, seconds
---@return number|nil outside The largest distance outside the second leg, as seconds of flight at the run's speed; nil when the ship never got past the corner
---@return number radius The corner's arc radius, game units; 0 under the drive
---@return number offLine The largest distance of a point of the line `PlanLine` draws from the flown path, as seconds of flight at the run's speed
function CornerFlight.fly(world, ship, degrees, driven, step, dt)
    local rb = ship.rb
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship.entity)
    local input = ship.entity:get(ConstructComponents.ControlInput)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    local accel, drag = profile.thrustForward / profile.mass, profile.linearDrag
    local speed = driven and rb:getSpeed() or profile.maxSpeed

    local theta = math.rad(degrees)
    local rot = rb:getRot()
    local d0, right = vec(rot:getForward()), vec(rot:getRight())
    local d1 = add({ x = d0.x * math.cos(theta), y = d0.y * math.cos(theta), z = d0.z * math.cos(theta) },
        right, math.sin(theta))
    -- Across the second leg, toward the side the first leg's heading points to.
    local across = add(d0, d1, -dot(d0, d1))
    local outward = add({ x = 0, y = 0, z = 0 }, across, 1 / math.sqrt(dot(across, across)))

    local start = vec(rb:getPos())
    local corner = add(start, d0, speed * APPROACH_S)
    local far = add(corner, d1, speed * RUN_ON_S)
    local goal = add(far, d1, speed * RUN_ON_S)

    -- A corner the drive is kept at is passed at the run's speed.
    local radius, cornerSpeed = 0, speed
    if not driven then
        Corners.begin(profile.maxSpeed, 0, accel, drag)
        radius, cornerSpeed = Corners.roundCorner(start.x, start.y, start.z, corner.x, corner.y, corner.z,
            far.x, far.y, far.z, 0)
    end

    NavSpeedCaps.reset()
    local nav = NavWorld.Create(world)
    local agent = NavAgentHelper.addShip(nav, ship.entity, rb)
    local follower = PlanFollower.new({
        nav = nav, agent = agent, rb = rb, frames = {},
        points = {
            { offset = position(corner), radius = radius, speed = cornerSpeed, drive = driven, through = driven, time = 0 },
            { offset = position(far), radius = 0, speed = profile.maxSpeed, drive = driven, through = false, time = 0 },
        },
        goal = { offset = position(goal), radius = 0, speed = 0, drive = driven, time = 0 },
        start = start, passRadius = profile.maxSpeed * PASS_TIME_S, accel = accel, drag = drag,
        driveDrag = Config.game.travelDrive.drag,
    })

    local axes, arrived = ffi.new("double[?]", NavWorld.AxisCount()), ffi.new("bool[?]", 1)
    local outside, past = 0, false
    -- The corners of the line a map draws for the plan, from before the ship has flown any of it.
    local line = {}
    PlanLine.ahead(follower, line)
    local flown = { position(start) }
    for i = 1, math.floor(MAX_S / dt) do
        nav:setNoseOnCourse(agent, drive:isActive() or follower.arc ~= nil)
        nav:step(dt)
        nav:copyAxes(axes, NavWorld.AxisCount())
        nav:copyArrived(arrived, 1)
        NavAgentHelper.writeAxes(axes, agent, ship.entity, input, dt,
            follower:inDriveTurn() and ShipFlightSystem:torqueShare(ship.entity) or nil)
        follower:advance(arrived[0], rb:getSpeed(), i * dt, listener)
        step()

        local from = add(vec(rb:getPos()), corner, -1)
        outside = math.max(outside, dot(from, outward))
        flown[#flown + 1] = position(vec(rb:getPos()))
        if dot(from, d1) > speed * AFTER_S then
            past = true
            break
        end
    end
    -- The last corner of the line is the plan's far point, which the flight ends well before.
    local offLine = 0
    for i = 1, #line - 1 do offLine = math.max(offLine, distanceToLine(vec(line[i]), flown)) end
    return past and outside / speed or nil, radius, offLine / speed
end

return CornerFlight
