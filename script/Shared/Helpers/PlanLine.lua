-- The line a plan is flown along, as world points for a map: the arc of a rounded corner and the
-- drive turn of a corner the drive is kept at, not the bare corners. Points are where their frame
-- bodies are now.
-- Design: doc/script/nav/navigation.md
local SystemPlanner = require("Shared.Helpers.SystemPlanner")

---@class PlanLine
local PlanLine = {}

-- An arc is drawn as chords that turn at most this many radians each.
local CHORD_ANGLE = math.rad(5)
-- A drive turn is drawn as this many chords.
local DRIVE_CHORDS = 16
-- A corner that turns less than this many radians is drawn as it is.
local STRAIGHT_ANGLE = 1e-3

---The unit vector from `a` to `b`, or nil when they coincide.
local function direction(a, b)
    local x, y, z = b.x - a.x, b.y - a.y, b.z - a.z
    local length = math.sqrt(x * x + y * y + z * z)
    if length <= 0 then return nil end
    return x / length, y / length, z / length
end

---The points of the arc of corner `index`, and each one's angle from the entry.
---@param follower PlanFollower
---@param arc PlanArc
---@return Position[] points
---@return number[] angles
local function arcPoints(follower, arc)
    local points, angles = {}, {}
    local centre, entry, normal = arc.centre, arc.entry, arc.normal
    local chords = math.max(1, math.ceil(arc.turn / CHORD_ANGLE))
    for j = 0, chords do
        local angle = arc.turn * j / chords
        points[#points + 1] = Position(SystemPlanner.pointOnArc(centre.x, centre.y, centre.z,
            entry.x, entry.y, entry.z, normal.x, normal.y, normal.z, angle))
        angles[#angles + 1] = angle
    end
    return points, angles
end

---The points of the drive turn of corner `index`, from the lead before the corner until the ship
---has settled on the new leg, and the unit direction of that leg. Nil for a corner that barely
---turns.
---@param follower PlanFollower
---@param index integer
---@return Position[]|nil points
---@return number|nil ux
---@return number|nil uy
---@return number|nil uz
local function drivePoints(follower, index)
    local waypoint = follower.points[index]
    local before = index == 1 and follower.start or follower:pointNow(follower.points[index - 1])
    local corner = follower:pointNow(waypoint)
    local after = follower:pointNow(follower.points[index + 1] or follower.goal)
    local ax, ay, az = direction(before, corner)
    local bx, by, bz = direction(corner, after)
    if not ax or not bx then return nil end
    local turn = math.acos(math.max(-1, math.min(1, ax * bx + ay * by + az * bz)))
    if turn < STRAIGHT_ANGLE then return nil end
    local lead = SystemPlanner.driveTurnLead(waypoint.speed, follower.drag)
    local settle = SystemPlanner.driveTurnSettle(turn)
    local points = {}
    for j = 0, DRIVE_CHORDS do
        points[#points + 1] = Position(SystemPlanner.pointOnDriveTurn(corner.x, corner.y, corner.z,
            ax, ay, az, bx, by, bz, lead, settle * j / DRIVE_CHORDS))
    end
    return points, bx, by, bz
end

---Whether the follower turns into the new leg before corner `index`, as `PlanFollower:reachedCorner`
---does.
local function isDriveTurn(follower, index)
    local waypoint = follower.points[index]
    return waypoint.through and waypoint.radius <= 0 and not follower:isEntry(index)
end

---Appends what corner `index` is drawn as. `keep(point, angle)` filters the points of its curve
---(`angle` only for an arc); a corner with no curve is appended when `whole`.
local function appendCorner(out, follower, index, whole, keep)
    local points, angles
    if follower.points[index].radius > 0 then
        local arc = follower:arcAt(index)
        if arc then points, angles = arcPoints(follower, arc) end
    elseif isDriveTurn(follower, index) then
        points = drivePoints(follower, index)
    end
    if not points then
        if whole then out[#out + 1] = follower:pointNow(follower.points[index]) end
        return
    end
    for j, point in ipairs(points) do
        if not keep or keep(point, angles and angles[j]) then out[#out + 1] = point end
    end
end

---For a ship in the drive turn of the corner it last passed: a test of whether a point of that turn
---is still ahead of it. Nil when it is in none.
---@param follower PlanFollower
---@return integer|nil index The corner being turned
---@return (fun(point: Position): boolean)|nil ahead
local function driveTurnAhead(follower)
    local index = follower.index - 1
    if not follower.turning or index < 1 or not isDriveTurn(follower, index) then return nil end
    local points, ux, uy, uz = drivePoints(follower, index)
    if not points then return nil end
    local ship = follower.rb:getPos()
    return index, function(point)
        return (point.x - ship.x) * ux + (point.y - ship.y) * uy + (point.z - ship.z) * uz > 0
    end
end

---The angle of the arc the ship is on that it has swept, or nil on a leg.
local function sweptAngle(follower)
    if not follower.arc then return nil end
    local arc = follower:arcAt(follower.index)
    return arc and follower:arcAngle(arc)
end

---Appends the line the ship has left up to the plan's last corner: what remains of a turn or an arc
---it is in, then each corner ahead. The goal is not appended.
---@param follower PlanFollower
---@param out Position[]
function PlanLine.ahead(follower, out)
    local turning, ahead = driveTurnAhead(follower)
    if turning then appendCorner(out, follower, turning, false, ahead) end
    local swept = sweptAngle(follower)
    for index = follower.index, #follower.points do
        local keep = swept and index == follower.index
            and function(_, angle) return angle > swept end or nil
        appendCorner(out, follower, index, true, keep)
    end
end

---Appends the line the ship has flown from the plan's start up to where it is: each corner passed,
---and what is behind it of the turn or the arc it is in. The start is not appended.
---@param follower PlanFollower
---@param out Position[]
function PlanLine.flown(follower, out)
    local turning, ahead = driveTurnAhead(follower)
    for index = 1, math.min(follower.index - 1, #follower.points) do
        local keep = index == turning and function(point) return not ahead(point) end or nil
        appendCorner(out, follower, index, index ~= turning, keep)
    end
    local swept = sweptAngle(follower)
    if swept then
        appendCorner(out, follower, follower.index, false, function(_, angle) return angle <= swept end)
    end
end

return PlanLine
