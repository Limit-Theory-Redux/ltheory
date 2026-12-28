-- A stop reached along a wanted nose direction: the gate, a point back from the stop on that line, and
-- the rounded corner there, so the last leg runs straight along the direction.
-- Design: doc/script/nav/system-planner.md

local NavConfig           = require("Config.Navigation.NavConfig")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local SystemPlanner       = require("Shared.Helpers.SystemPlanner")

-- The most of the straight leg after the gate that the corner's arc takes, so that the ship still has
-- a straight run on which its velocity settles onto the line.
local ARC_LEG_SHARE = 0.7
-- Radians: a turn smaller than this is flown straight through.
local STRAIGHT_ANGLE = 0.02
-- Radians: a turn this close to straight back has no corner either. The two legs lie along each other
-- and leave room only for a circle too small to hold, which a ship may go round without an end.
local REVERSAL_ANGLE = 0.1

---@class ApproachGate
local ApproachGate = {}

---The length of the straight leg from the gate to the stop.
---@param profile FlightProfile
---@return gameunit
function ApproachGate.length(profile)
    return NavConfig.approachGateS * profile.maxSpeed
end

---The gate for a stop, or nil for a ship too near the stop to go out to one.
---@param shipPos Position
---@param stop Position
---@param axis { x: number, y: number, z: number } The unit direction the nose has at the stop
---@param profile FlightProfile
---@return Position|nil
function ApproachGate.before(shipPos, stop, axis, profile)
    local length = ApproachGate.length(profile)
    if shipPos:distance(stop) <= length then return nil end
    return (Position(stop.x - axis.x * length, stop.y - axis.y * length, stop.z - axis.z * length))
end

---The world point of a waypoint at its planned time.
---@param waypoint PlanWaypoint
---@param frames PlanFrame[]
---@return { x: number, y: number, z: number }
local function planned(waypoint, frames)
    local o = waypoint.offset
    if not waypoint.frame then return o end
    local c = frames[waypoint.frame].positionAt(waypoint.time)
    return { x = c.x + o.x, y = c.y + o.y, z = c.z + o.z }
end

---The radius and speed of the corner at the gate, from the leg into it and the axis out of it.
---@param from { x: number, y: number, z: number } The waypoint before the gate
---@param gate { x: number, y: number, z: number }
---@param axis { x: number, y: number, z: number }
---@param profile FlightProfile
---@return number radius Zero for no corner: a turn that is flown straight through, or one straight back
---@return number speed
local function corner(from, gate, axis, profile)
    local x, y, z = gate.x - from.x, gate.y - from.y, gate.z - from.z
    local into = math.sqrt(x * x + y * y + z * z)
    if into <= 0 then return 0, profile.maxSpeed end
    local turn = math.acos(math.max(-1, math.min(1, (x * axis.x + y * axis.y + z * axis.z) / into)))
    if turn < STRAIGHT_ANGLE or turn > math.pi - REVERSAL_ANGLE then return 0, profile.maxSpeed end
    local tangent = math.min(into, ARC_LEG_SHARE * ApproachGate.length(profile))
    local radius = math.min(NavConfig.approachTurnS * profile.maxSpeed, tangent / math.tan(turn / 2))
    local accel = FlightProfileHelper.steeredThrust(profile) / profile.mass
    local speed = SystemPlanner.turnSpeed(accel, profile.linearDrag, radius, profile.maxSpeed)
    return radius, math.max(speed, NavConfig.approachMinSpeedShare * profile.maxSpeed)
end

---Makes the gate, the last waypoint of a path planned to it, a corner, and adds the stop after it.
---A gate with no turn at it is replaced by the stop, so that the leg into it is flown as one that ends
---there: a ship avoids nothing that lies behind the point where it stops. So is one with a turn straight
---back, past the stop on the way to it: the ship turns round where it stops.
---@param waypoints PlanWaypoint[] The path, the gate last
---@param axis { x: number, y: number, z: number } As in `before`
---@param start { x: number, y: number, z: number } Where the path begins
---@param frames PlanFrame[]
---@param profile FlightProfile
---@return boolean cornered Whether the gate is kept, as a corner before the stop
function ApproachGate.append(waypoints, axis, start, frames, profile)
    local gate = waypoints[#waypoints]
    local from = #waypoints > 1 and planned(waypoints[#waypoints - 1], frames) or start
    gate.radius, gate.speed = corner(from, planned(gate, frames), axis, profile)
    gate.through = false
    local length, o = ApproachGate.length(profile), gate.offset
    local stop = {
        frame = gate.frame,
        offset = Position(o.x + axis.x * length, o.y + axis.y * length, o.z + axis.z * length),
        radius = 0, speed = 0, time = gate.time + length / gate.speed,
        drive = false, through = false,
    }
    local cornered = gate.radius > 0
    waypoints[cornered and #waypoints + 1 or #waypoints] = stop
    return cornered
end

return ApproachGate
