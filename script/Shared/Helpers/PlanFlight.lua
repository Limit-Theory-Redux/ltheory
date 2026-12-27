-- The flight to a goal under a system plan, shared by every ship that flies one: the stand-off
-- contract, the request for the path and the plan state that comes of it, the phase of the flight,
-- and the travel drive on the plan's legs and on the final approach. The caller owns the NavWorld,
-- steps it, and writes the axes; this module decides the goals and the drive.
-- Design: doc/script/nav/system-planner.md

local ApproachGate         = require("Shared.Helpers.ApproachGate")
local ConstructComponents  = require("Modules.Constructs.Components")
local FlightProfileHelper  = require("Shared.Helpers.FlightProfileHelper")
local NavigationComponents = require("Modules.Navigation.Components")
local NavSpeedCaps         = require("Shared.Helpers.NavSpeedCaps")
local PhysicsComponents    = require("Modules.Physics.Components")
local NavAgentHelper       = require("Shared.Helpers.NavAgentHelper")
local PlanClient           = require("Shared.Helpers.PlanClient")
local PlanFollower         = require("Shared.Helpers.PlanFollower")
local PlannerSnapshot      = require("Shared.Helpers.PlannerSnapshot")
local SystemPlanner        = require("Shared.Helpers.SystemPlanner")
local TravelDriveMath      = require("Shared.Helpers.TravelDriveMath")
local NavConfig            = require("Config.Navigation.NavConfig")

-- A corner is reached within the distance the ship covers at its top speed in this many seconds:
-- longer than a frame's move, and well inside the corner's arc (whose radius is the planner's turn
-- radius at the corner's speed, so a wider reach would put the ship off the arc's circle).
local PASS_TIME_S = 0.1

-- Below this drive multiplier the drive is released and the NavWorld flies the rest.
local HANDOVER_MULT = TravelDriveMath.HANDOVER_MULT

local Status = SystemPlanner.Status
local Drive  = SystemPlanner.Drive
local Body   = SystemPlanner.Body
local BODY_STRIDE = SystemPlanner.BODY_STRIDE

-- A point this far outside a body's safe sphere (a share of its radius) counts as on it, as the
-- planner counts an end (`ENDPOINT_TOUCH`), with room for a stand-off that lies on the sphere.
local SAFE_END_REACH = 1.05
-- The share of the last leg's length by which a ship that has turned onto it may lie off its line
-- before the plan is made again (`leftLastLeg`).
local LAST_LEG_OFFSET_SHARE = 0.005

---The phases of a flight. `Planning`: the request is out, and the ship steers straight to the
---goal in normal flight. `Plan`: the corners of the plan are flown. `Final`: the way to the
---goal from the last corner (or from the start, when the plan has no corner). `Direct`: there is no
---usable plan, and the ship flies straight to the goal as in `Final`, with no detours.
local Phase = { Planning = "planning", Plan = "plan", Final = "final", Direct = "direct" }

-- The plans that are flown. A plan with another status has a leg that is left straight or no path.
local FLYABLE = { [Status.Ok] = true, [Status.GoalNotSettled] = true, [Status.DriveNotTimed] = true }

---The state of one flight under a plan: its phase, the snapshot the plan was made from, the
---follower of its corners, and the drive leg already released.
---@class PlanFlightState
---@field phase string A `PlanFlight.Phase`
---@field snapshot PlannerSnapshot|nil
---@field taskId integer|nil The request that is out
---@field result Plan|nil The reply that has come and is not yet flown (`receive`, `fly`)
---@field start table|nil { x, y, z } where the ship was when the plan was asked for
---@field standOff gameunit|nil The distance the plan's last leg stops short of the target's centre
---@field goal PlanWaypoint|nil The plan's last waypoint
---@field axis { x: number, y: number, z: number }|nil Set when the path is planned to a gate (`ApproachGate`)
---@field gateLength gameunit|nil The straight leg from the gate to the stop, set with `axis`
---@field follower PlanFollower|nil
---@field listener table|nil
---@field released integer|nil The corner whose drive run was released
---@field lastLegChecked boolean|nil Whether `leftLastLeg` has judged the last leg
---@field legs integer How many times the follower has gone on to its next leg (a corner or an arc's end)

---@class PlanFlight
local PlanFlight = { Phase = Phase }

---The distance from a target's centre to a ship's at which the ship stops. Exactly one of `gap` and
---`radii` is given.
---@param targetRadius gameunit 0 for a point
---@param shipRadius gameunit 0 for a ship with no hull
---@param profile FlightProfile The ship's
---@param gap gameunit|nil The wanted distance between the hulls
---@param radii number|nil The wanted distance in target radii; at least `profile.approachGapRadii` ship radii stay between the hulls
---@return gameunit
function PlanFlight.standOff(targetRadius, shipRadius, profile, gap, radii)
    assert((gap == nil) ~= (radii == nil), "PlanFlight.standOff: takes either a gap or radii")
    local touching = targetRadius + shipRadius
    if gap then return touching + gap end
    return (math.max(targetRadius * radii, touching + profile.approachGapRadii * shipRadius))
end

---How far from its stand-off point a ship counts as arrived: `NavConfig.arrivalShare` of the gap
---between the hulls at the stand-off distance, so a ship that coasts in afterwards stops short of the
---target.
---@param targetRadius gameunit As in `standOff`, like the other arguments
---@param shipRadius gameunit
---@param profile FlightProfile
---@param gap gameunit|nil
---@param radii number|nil
---@return gameunit
function PlanFlight.arrivalRadius(targetRadius, shipRadius, profile, gap, radii)
    local standOff = PlanFlight.standOff(targetRadius, shipRadius, profile, gap, radii)
    return NavConfig.arrivalShare * (standOff - targetRadius - shipRadius)
end

---How far apart the places of ships that fly to one entity are (`NavConfig.approachSpread`), no less than
---the arrival radius, inside which a ship may stop anywhere.
---@param shipRadius gameunit
---@param arrivalRadius gameunit
---@return gameunit
function PlanFlight.placeSpacing(shipRadius, arrivalRadius)
    return (math.max(NavConfig.approachSpread * shipRadius, arrivalRadius))
end

---The shortest leg the travel drive is used on: what the ship covers in `NavConfig.driveMinLegTimeS`
---at its top speed without the drive. A shorter leg gains little, and nothing avoids obstacles under
---the drive.
---@param profile FlightProfile
---@return gameunit
function PlanFlight.driveMinLength(profile)
    return NavConfig.driveMinLegTimeS * profile.maxSpeed
end

---An entity's radius for a stand-off distance: its body's bounding radius, else its scale, else 0.
---@param entity Entity|nil
---@return gameunit
function PlanFlight.radiusOf(entity)
    if not entity then return 0 end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() then
        return rbCmp:getRigidBody():getBoundingRadius()
    end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getScale() or 0
end

---The goal a ship flies to: the point on the line from the steering point to the ship that is
---`safeRange` from the steering point. A ship that is already within `safeRange` of its target has
---arrived where it is.
---@param shipPos Position
---@param steerPos Position The point the ship steers at (the target, or its lead intercept)
---@param steerDist number Distance from the ship to `steerPos`
---@param targetDist number Distance from the ship to the target itself
---@param safeRange gameunit Stand-off distance from the target's centre
---@return Position goal
function PlanFlight.standOffGoal(shipPos, steerPos, steerDist, targetDist, safeRange)
    if targetDist <= safeRange or steerDist <= safeRange then
        return shipPos
    end
    local back = safeRange / steerDist
    return (Position(
        steerPos.x + (shipPos.x - steerPos.x) * back,
        steerPos.y + (shipPos.y - steerPos.y) * back,
        steerPos.z + (shipPos.z - steerPos.z) * back))
end

-- A body's place and an offset from it, for one call.
local scratchBody, scratchOffset = Position(), Vec3d()

---Fly the agent to `goal`: a point that moves with `frameBody` keeps its place relative to the
---body, so the NavWorld matches the body's velocity; a bare point, or one whose body is out of the
---physics world, stays where it is.
---@param nav NavWorld
---@param agent integer
---@param frameBody RigidBody|nil
---@param goal Position
---@param arrivalRadius gameunit
function PlanFlight.setGoal(nav, agent, frameBody, goal, arrivalRadius)
    if not frameBody or not nav:hasRigidBody(frameBody) then
        nav:setArrive(agent, goal, arrivalRadius)
        return
    end
    local bodyPos, offset = frameBody:getPos(scratchBody), scratchOffset
    offset.x, offset.y, offset.z = goal.x - bodyPos.x, goal.y - bodyPos.y, goal.z - bodyPos.z
    nav:setArriveRelative(agent, frameBody, offset, arrivalRadius)
end

---The drive multiplier the braking law wants at a distance from the goal (`TravelDriveMath`).
---@param goalDist gameunit
---@param profile FlightProfile
---@return number
local function brakingMultiplier(goalDist, profile)
    local cfg = Config.game.travelDrive
    return TravelDriveMath.brakingMultiplier(goalDist, profile.maxSpeed,
        TravelDriveMath.brakingTime(cfg.rampDownSpeed, cfg.drag))
end

---The jump out a ship's drive still has to make (`TravelDriveMath.jumpOutDelay`): the seconds left of its
---charge, and the multiplier it climbs from.
---@param drive TravelDriveComponent
---@return number charge
---@return number start
function PlanFlight.jumpOutOf(drive)
    local state, charge = drive:getState(), Config.game.travelDrive.chargeRequired
    if state == "active" then return 0, math.max(1, drive:getCurrentMult()) end
    return state == "charging" and math.max(0, charge - drive:getChargeTime()) or charge, 1
end

---Seconds until the ship is within `arrivalRadius` of the goal, from the same law that
---`updateDrive` flies (`TravelDriveMath.travelTime`), with the jump out its drive still has to make.
---@param goalDist gameunit Distance to the goal, 0 or more
---@param arrivalRadius gameunit
---@param profile FlightProfile
---@param zoneMax number The drive multiplier the zone allows
---@param driveUsed boolean Whether the drive is, or will be, engaged
---@param drive TravelDriveComponent|nil The ship's; needed when it is used
---@return number seconds
function PlanFlight.travelTime(goalDist, arrivalRadius, profile, zoneMax, driveUsed, drive)
    local cfg = Config.game.travelDrive
    local seconds = TravelDriveMath.travelTime(goalDist, arrivalRadius, profile.maxSpeed, cfg.rampDownSpeed,
        cfg.drag, zoneMax, driveUsed)
    if not driveUsed or not drive then return seconds end
    local charge, start = PlanFlight.jumpOutOf(drive)
    return seconds + TravelDriveMath.jumpOutDelay(charge, start, TravelDriveMath.climbRate(profile.driveDoubleS),
        goalDist, profile.maxSpeed, cfg.rampDownSpeed, cfg.drag, math.max(1, zoneMax))
end

---Is the drive engaged, or far enough away that it will be?
---@param drive TravelDriveComponent|nil
---@param profile FlightProfile
---@param goalDist gameunit Distance left to the goal (the target's centre less the stand-off distance)
---@return boolean
function PlanFlight.driveWillRun(drive, profile, goalDist)
    local cfg = Config.game.autoPilot or {}
    if not drive or cfg.enableTravelDrive == false then return false end
    return drive:isActive() or goalDist > PlanFlight.driveMinLength(profile)
end

---The angle a ship turns through in its last `seconds` of a turn: easing out, and at its full rate
---before that.
---@param profile FlightProfile
---@param seconds number
---@return number deg
local function turnLeftIn(profile, seconds)
    local rate, easeS = profile.pilotTurnRate, profile.turnEaseS
    if seconds < easeS then return rate / easeS * seconds * seconds / 2 end
    return rate * (seconds - easeS / 2)
end

---Whether a ship's nose is on its way to `point` closely enough for the drive: the rest of the turn
---takes no longer than the drive charges. The drive thrusts along the nose and steers with a share of
---the torque, so a ship that jumps out with its nose off the course flies off to the side.
---@param rb RigidBody
---@param point Position
---@param profile FlightProfile
---@return boolean
function PlanFlight.linedUp(rb, point, profile)
    return NavAgentHelper.noseOff(rb, point) <= turnLeftIn(profile, Config.game.travelDrive.chargeRequired)
end

---Drive the travel drive from the braking law: the cap follows the distance to the goal, and the
---drive is released for the final approach, which the NavWorld flies at normal speed. It is engaged
---once the ship is lined up on the target (`linedUp`).
---@param drive TravelDriveComponent
---@param input ControlInputComponent
---@param rb RigidBody The ship's
---@param goal OrderGoal
---@param profile FlightProfile
---@param zoneMax number
function PlanFlight.updateDrive(drive, input, rb, goal, profile, zoneMax)
    local goalDist = math.max(0, rb:getPos():distance(goal.targetPos) - goal.safeRange)
    local wanted = brakingMultiplier(goalDist, profile)
    -- The drive system ramps its multiplier toward this cap over time.
    input:setDriveSpeedCap(TravelDriveMath.cappedMultiplier(wanted, zoneMax))
    if drive:getState() ~= "idle" and wanted < HANDOVER_MULT then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end

    local cfg = Config.game.autoPilot or {}
    if cfg.enableTravelDrive ~= false and goalDist > PlanFlight.driveMinLength(profile)
        and drive:getState() == "idle" and PlanFlight.linedUp(rb, goal.targetPos, profile) then
        input:setDriveRequest(Enums.TravelDriveRequest.Engage)
    end
end

---Runs the drive on a leg of the plan: engaged at the leg's start, once the ship is lined up on the
---leg (`linedUp`), its cap following the braking law to the end of the drive run, released for the end
---of the run and not engaged again on that leg. A run goes on through a waypoint the plan marks
---`through`, so the drive is kept there and the law brakes on the distance to the run's end. A leg that
---the plan does not fly under the drive, and an arc, are flown with it off.
---@param plan PlanFlightState
---@param drive TravelDriveComponent
---@param input ControlInputComponent
---@param profile FlightProfile
---@param zoneMax number
function PlanFlight.driveLeg(plan, drive, input, profile, zoneMax)
    local follower = plan.follower
    local state = drive:getState()
    if not follower:drives() then
        if state ~= "idle" then input:setDriveRequest(Enums.TravelDriveRequest.Disengage) end
        return
    end
    local wanted = brakingMultiplier(follower:runRemaining(), profile)
    input:setDriveSpeedCap(TravelDriveMath.cappedMultiplier(wanted, zoneMax))
    if state ~= "idle" and wanted < HANDOVER_MULT then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
        plan.released = follower.index
    elseif state == "idle" and wanted >= HANDOVER_MULT and plan.released ~= follower.index
        and PlanFlight.linedUp(follower.rb, follower.target, profile) then
        input:setDriveRequest(Enums.TravelDriveRequest.Engage)
    end
end

---The travel-drive block of a request: the drive's numbers and the shortest leg it is used on.
---@param shipEntity Entity
---@param profile FlightProfile
---@param minLength gameunit
---@param snapshot PlannerSnapshot Gets the spaces round the stations where the ship's drive doesn't run
---@return number[]|nil block Nil when the ship has no drive or the drive is switched off
local function driveBlock(shipEntity, profile, minLength, snapshot)
    local cfg = Config.game.autoPilot
    if not shipEntity:get(ConstructComponents.TravelDrive) or cfg.enableTravelDrive == false then return nil end
    local drive = Config.game.travelDrive
    local block = {}
    block[Drive.OpenCap + 1] = FlightProfileHelper.driveOpenCap(profile)
    block[Drive.Charge + 1] = drive.chargeRequired
    block[Drive.Climb + 1] = TravelDriveMath.climbRate(profile.driveDoubleS)
    block[Drive.RampDown + 1] = drive.rampDownSpeed
    block[Drive.MinLength + 1] = minLength
    block[Drive.Drag + 1] = drive.drag
    block[Drive.OffZones + 1] = snapshot:addDriveOffZones(
        FlightProfileHelper.stationGap(profile, PlanFlight.radiusOf(shipEntity)))
    return block
end

---Sends the request for the path from the ship to `goal` and starts the flight's plan state.
---@param shipEntity Entity
---@param rb RigidBody
---@param profile FlightProfile
---@param goal Position The target's centre (or the point to stop at), in the world
---@param frameEntity Entity|nil The entity the goal rides on, when it is a body of the system
---@param driveMinLength gameunit|nil Legs shorter than this are not flown under the drive; nil asks for no drive
---@param arrivalRadius gameunit How close to the goal the ship counts as arrived
---@param standOff gameunit The distance the last leg stops short of `goal`; 0 for a point
---@return PlanFlightState
local function request(shipEntity, rb, profile, goal, frameEntity, driveMinLength, arrivalRadius, standOff)
    local snapshot = PlannerSnapshot.take(NavigationComponents.CostProfile.ProfileOf(shipEntity))
    local frameIndex = frameEntity and snapshot:indexOf(frameEntity)
    local goalFrame, gx, gy, gz = SystemPlanner.SYSTEM_FRAME, goal.x, goal.y, goal.z
    if frameIndex then
        local centre = snapshot.rigidBodies[frameIndex]:getPos()
        goalFrame, gx, gy, gz = frameIndex - 1, goal.x - centre.x, goal.y - centre.y, goal.z - centre.z
    end
    local at = rb:getPos()
    local drive = driveMinLength and driveBlock(shipEntity, profile, driveMinLength, snapshot) or nil
    local taskId = PlanClient.request({
        bodies = snapshot.bodies,
        count = snapshot.count,
        start = { at.x, at.y, at.z },
        goalFrame = goalFrame,
        goal = { gx, gy, gz },
        speed = profile.maxSpeed,
        accel = FlightProfileHelper.steeredThrust(profile) / profile.mass,
        drag = profile.linearDrag,
        depth = PlanClient.DEPTH_LIMIT,
        capacity = PlanClient.CAPACITY,
        drive = drive,
        arrivalRadius = arrivalRadius,
        standOff = standOff,
        zones = snapshot.zones,
        zoneCount = snapshot.zoneCount,
    })
    return {
        phase = Phase.Planning, snapshot = snapshot, taskId = taskId, start = { x = at.x, y = at.y, z = at.z },
        standOff = standOff, legs = 0,
    }
end

---Starts a flight to `targetPos`: asks the planner for the path from the ship to the target's centre,
---whose last leg stops at the stand-off distance (`SystemPlanner.plan`). A ship already within the
---stand-off distance has no path to plan.
---@param shipEntity Entity
---@param rb RigidBody
---@param targetPos Position|nil The target now; nil when there is none, which flies nothing
---@param safeRange gameunit The stand-off distance from the target's centre; 0 stops at the target
---@param arrivalRadius gameunit
---@param frameEntity Entity|nil The entity the goal rides on
---@param withoutDrive boolean|nil Plan the path with no leg under the travel drive
---@param axis { x: number, y: number, z: number }|nil The unit direction the nose is to have at a stop with no stand-off; the path then ends in a straight leg along it
---@return PlanFlightState
function PlanFlight.begin(shipEntity, rb, targetPos, safeRange, arrivalRadius, frameEntity, withoutDrive, axis)
    local shipPos = rb:getPos()
    local dist = targetPos and shipPos:distance(targetPos) or 0
    -- Within the stand-off distance, or within arrival of a goal that has none, there is nothing to plan.
    local range = math.max(safeRange, arrivalRadius)
    if not targetPos or dist <= range then
        return { phase = Phase.Final, legs = 0 }
    end
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    local gate = axis and safeRange == 0 and ApproachGate.before(shipPos, targetPos, axis, profile)
    local plan = request(shipEntity, rb, profile, gate or targetPos, frameEntity,
        not withoutDrive and PlanFlight.driveMinLength(profile) or nil, arrivalRadius, safeRange)
    if gate then plan.axis, plan.gateLength = axis, ApproachGate.length(profile) end
    return plan
end

---Makes the plan's follower for the corners of a plan.
---@param plan PlanFlightState
---@param result Plan
---@param spec { nav: NavWorld, agent: integer, rb: RigidBody, profile: FlightProfile }
local function follow(plan, result, spec)
    local cornered = plan.axis
        and ApproachGate.append(result.waypoints, plan.axis, plan.start, plan.snapshot.frames, spec.profile)
    local points = {}
    for i = 1, #result.waypoints - 1 do points[i] = result.waypoints[i] end
    plan.goal = result.waypoints[#result.waypoints]
    if #points == 0 then
        plan.phase = Phase.Final
        return
    end
    -- The follower reports the end of the corners; the legs and arcs need no other note.
    plan.listener = {
        pointPassed = function() end,
        arcFlown = function() end,
        legChanged = function() plan.legs = plan.legs + 1 end,
        finished = function()
            plan.phase = Phase.Final
            -- Past a gate the ship holds the corner's speed: the leg is short, and speeding up on it
            -- only to brake again reads as a hesitation.
            if cornered then NavSpeedCaps.cap(spec.nav, spec.agent, points[#points].speed) end
        end,
    }
    plan.follower = PlanFollower.new({
        nav = spec.nav, agent = spec.agent, rb = spec.rb, frames = plan.snapshot.frames, points = points,
        goal = plan.goal, standOff = plan.standOff, start = plan.start,
        passRadius = spec.profile.maxSpeed * PASS_TIME_S,
        accel = FlightProfileHelper.steeredThrust(spec.profile) / spec.profile.mass, drag = spec.profile.linearDrag,
        driveDrag = Config.game.travelDrive.drag,
    })
    plan.phase = Phase.Plan
end

---Takes the reply to the plan's request if it has come, and keeps it on the plan for `fly`. The
---follower is made by `fly`, so that a plan that is asked for while another is flown can wait
---for the moment it takes over.
---@param plan PlanFlightState
---@return boolean come Whether the plan holds its reply
function PlanFlight.receive(plan)
    if plan.result then return true end
    PlanClient.poll()
    local result = PlanClient.take(plan.taskId)
    if not result then return false end
    plan.taskId = nil
    plan.result = result
    return true
end

---Goes on with the reply `receive` took: the ship flies the plan's corners, or, when there is no
---usable plan, straight to the goal (`Direct`).
---@param plan PlanFlightState
---@param spec { nav: NavWorld, agent: integer, rb: RigidBody, profile: FlightProfile }
function PlanFlight.fly(plan, spec)
    local result = plan.result
    plan.result = nil
    -- A new course: the detour held for the one before is not for it.
    spec.nav:refresh(spec.agent)
    NavSpeedCaps.cap(spec.nav, spec.agent, math.huge)
    if not FLYABLE[result.status] then
        Log.Warn("PlanFlight: no usable plan (status %s), flying straight to the goal with no detours",
            tostring(result.status))
        plan.phase = Phase.Direct
        return
    end
    follow(plan, result, spec)
end

---Takes the plan if it has come: the ship goes on to fly its corners, or, when there is no usable
---plan, straight to the goal. Call while the phase is `Planning`.
---@param plan PlanFlightState
---@param spec { nav: NavWorld, agent: integer, rb: RigidBody, profile: FlightProfile }
function PlanFlight.poll(plan, spec)
    if PlanFlight.receive(plan) then PlanFlight.fly(plan, spec) end
end

---Drops a flight's plan; a request still out has its reply thrown away.
---@param plan PlanFlightState|nil
function PlanFlight.drop(plan)
    if plan and plan.taskId then PlanClient.discard(plan.taskId) end
end

---Whether the straight line from `from` to `to` passes through the safe sphere of a body of the plan's
---snapshot, the bodies where they are now. A body whose safe sphere holds an end (the goal's body at its
---stand-off, a body the ship has just left) is not counted: the planner shrinks such a sphere to the end.
---It tells a ship that left the plan's path (a drive's turn can end far from it) that its line is no
---longer one the planner cleared.
---@param plan PlanFlightState
---@param from Position
---@param to Position
---@return boolean
function PlanFlight.crossesBody(plan, from, to)
    local snapshot = plan.snapshot
    if not snapshot then return false end
    local abx, aby, abz = to.x - from.x, to.y - from.y, to.z - from.z
    local lengthSq = abx * abx + aby * aby + abz * abz
    if lengthSq <= 0 then return false end
    local bodies = snapshot.bodies
    for i = 1, snapshot.count do
        local base = (i - 1) * BODY_STRIDE + 1
        local safe = bodies[base + Body.SafeRadius]
        if bodies[base + Body.Radius] > 0 then
            local c = snapshot.rigidBodies[i]:getPos(scratchBody)
            local along = math.max(0, math.min(1,
                ((c.x - from.x) * abx + (c.y - from.y) * aby + (c.z - from.z) * abz) / lengthSq))
            local dx, dy, dz = from.x + abx * along - c.x, from.y + aby * along - c.y, from.z + abz * along - c.z
            local ends = safe * SAFE_END_REACH
            local holdsEnd = from:distance(c) <= ends or to:distance(c) <= ends
            if not holdsEnd and dx * dx + dy * dy + dz * dz < safe * safe then return true end
        end
    end
    return false
end

---Whether the ship, with its velocity settled onto the course to the plan's last point, lies off the
---last leg's line by more than `LAST_LEG_OFFSET_SHARE` of the leg's length: the leg the plan holds is
---then not the one it flies. Judged once per plan, at the first such moment, so a plan made from where
---the ship is does not ask again for the same leg.
---@param plan PlanFlightState
---@return boolean
function PlanFlight.leftLastLeg(plan)
    local follower = plan.phase == Phase.Plan and plan.follower
    if not follower or plan.lastLegChecked then return false end
    local offset, length, settled = follower:lastLegOffset()
    if not settled then return false end
    plan.lastLegChecked = true
    return offset > length * LAST_LEG_OFFSET_SHARE
end

---Whether the ship is on a plan's run-in to its gate, or past it. A new plan from there would round
---the corner tighter, or, from within the gate's distance of the stop, have no gate.
---@param plan PlanFlightState
---@param shipPos Position
---@return boolean
function PlanFlight.runningIn(plan, shipPos)
    if not plan.axis then return false end
    if plan.phase == Phase.Final then return true end
    local follower = plan.phase == Phase.Plan and plan.follower
    if not follower or follower.index < #follower.points or not follower.target then return false end
    return shipPos:distance(follower.target) <= plan.gateLength
end

---Whether the plan's follower is on an arc, where the speed cap of the corner is set.
---@param plan PlanFlightState|nil
---@return boolean
function PlanFlight.onArc(plan)
    return plan ~= nil and plan.follower ~= nil and plan.follower.arc ~= nil
end

return PlanFlight
