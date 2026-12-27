--- Navigation estimates: what a flight from one point to another would take, without planning it.
--- The straight line, lengthened by a detour factor, is timed with the travel-drive law, slowed
--- where the line crosses a body's drive zone (a body in the way is flown round), with the jump out
--- (charging and the climb) for a drive not yet running, and without the drive near a station at either
--- end; the risk is the cost of the cost zones the
--- line crosses. Positions are those of the moment the scene was taken: bodies and zones don't move
--- during an estimate. Pure numbers in and out (no entities, no globals), so it runs inline and on a
--- worker.
--- Design: doc/script/nav/navigation.md.
local sqrt, min, max, abs, atan2 = math.sqrt, math.min, math.max, math.abs, math.atan2
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")
local FlightCourse = require("Shared.Helpers.FlightCourse")

---@class NavEstimateScene
---@field bodies number[] `bodyCount * BODY_STRIDE` numbers, laid out by `NavEstimate.Body`
---@field bodyCount integer
---@field zones number[] `zoneCount * ZONE_STRIDE` numbers, laid out by `NavEstimate.Zone`
---@field zoneCount integer

---What flies: the ship's top speed, the drive's open-space multiplier, fall rate and drag (nil
---without a drive), and how much longer than the straight line a real flight is.
---@class NavEstimateShip
---@field maxSpeed number Game units per second, without the drive
---@field openCap number|nil The drive multiplier in open space; nil for a ship with no drive
---@field rampDownSpeed number|nil The drive multiplier's fall rate, per second
---@field driveDrag number|nil The drag rate the ship's velocity follows the drive with, per second
---@field climbRate number|nil The drive multiplier's climb rate (`TravelDriveMath.climbRate`), for a ship with a drive
---@field charge number|nil Seconds of charging left before the drive engages (none when nil)
---@field startSpeed number|nil The speed a ship whose drive runs starts at, for its course (`NavEstimate.course`)
---@field startMult number|nil The multiplier the drive climbs from (1 when nil); a running drive's own
---@field stationGap number|nil How far from a station's hull the drive stops, for a ship with a drive (`FlightProfileHelper.stationGap`)
---@field detourFactor number Path length over straight distance, 1 or more

---@class NavEstimateResult
---@field reachable boolean False when the start or the goal is inside a body's hull
---@field time number|nil Seconds until the ship is within the arrival radius of the goal
---@field distance gameunit|nil The path's length
---@field course FlightCourse|nil Only when asked for (`NavEstimate.course`)
---@field risk number|nil Cost zone cost times the length crossed, summed (0 with no zones)

local BODY_X, BODY_Y, BODY_Z, BODY_HULL, BODY_ZONE_RADIUS, BODY_ZONE_CAP, BODY_SAFE = 0, 1, 2, 3, 4, 5, 6
local BODY_STATION, BODY_STRIDE = 7, 8
local ZONE_X, ZONE_Y, ZONE_Z, ZONE_RADIUS, ZONE_COST, ZONE_STRIDE = 0, 1, 2, 3, 4, 5
local GOAL_X, GOAL_Y, GOAL_Z, GOAL_ARRIVAL, GOAL_DRIVE_MIN, GOAL_STRIDE = 0, 1, 2, 3, 4, 5
local RESULT_REACHABLE, RESULT_TIME, RESULT_DISTANCE, RESULT_RISK, RESULT_STRIDE = 0, 1, 2, 3, 4

-- A stretch of the line inside one or more drive zones' influence is integrated at this many steps.
local ZONE_SAMPLES = 32
-- So is each side of a body the line is flown round, or passes within `CLOSE_PASS` of the radii a plan keeps clear of
-- it: the drive is held as low beside it as on the way round. Each side of one passed within `WIDE_PASS` of them gets
-- fewer, and farther out the stretch's even steps tell it well enough.
local WIDE_SAMPLES = 10
local CLOSE_PASS, WIDE_PASS = 8, 100
-- A flight passes a body in its way this much farther out than the radius a plan keeps clear, and an end of the
-- flight inside that radius shrinks it to this much under the end: the planner's `DETOUR_MARGIN` and
-- `ENDPOINT_SHRINK` (`SystemPlannerScene`).
local ENDPOINT_SHRINK = 0.01
local DETOUR_MARGIN = 0.1

local NavEstimate = {
    -- The arrival radius of a goal that doesn't exist (its target is gone): it is not reachable.
    NO_GOAL = -1,
    BODY_STRIDE = BODY_STRIDE,
    -- A body: its centre, hull radius, drive zone radius (0 for none), the drive multiplier at its centre and the
    -- radius a plan keeps clear of it; `Station` is 1 for a station, near which no drive runs, else 0.
    Body = { X = BODY_X, Y = BODY_Y, Z = BODY_Z, Hull = BODY_HULL, ZoneRadius = BODY_ZONE_RADIUS,
        ZoneCap = BODY_ZONE_CAP, Safe = BODY_SAFE, Station = BODY_STATION },
    ZONE_STRIDE = ZONE_STRIDE,
    -- A cost zone: its centre, radius and cost per unit of length crossed.
    Zone = { X = ZONE_X, Y = ZONE_Y, Z = ZONE_Z, Radius = ZONE_RADIUS, Cost = ZONE_COST },
    GOAL_STRIDE = GOAL_STRIDE,
    -- A goal: the point the ship stops at, how close counts as arrived, and the shortest flight the drive is used on.
    Goal = { X = GOAL_X, Y = GOAL_Y, Z = GOAL_Z, ArrivalRadius = GOAL_ARRIVAL, DriveMinLength = GOAL_DRIVE_MIN },
    RESULT_STRIDE = RESULT_STRIDE,
    Result = { Reachable = RESULT_REACHABLE, Time = RESULT_TIME, Distance = RESULT_DISTANCE, Risk = RESULT_RISK },
}

---Whether a point is inside a body's hull.
---@param scene NavEstimateScene
---@return boolean
local function insideHull(scene, x, y, z)
    local bodies = scene.bodies
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        local dx, dy, dz = x - bodies[base + BODY_X], y - bodies[base + BODY_Y], z - bodies[base + BODY_Z]
        local hull = bodies[base + BODY_HULL]
        if dx * dx + dy * dy + dz * dz < hull * hull then return true end
    end
    return false
end

---How much of the line at its start and at its end is too near a station for the drive.
---@return number first The way out of the spaces round the stations the start is near, 0 for none
---@return number last The way in to those the end is near, 0 for none
local function nearStations(scene, ship, ax, ay, az, ux, uy, uz, length)
    local bodies, first, last = scene.bodies, 0, 0
    local gap = ship.stationGap
    if not gap then return 0, 0 end
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        if bodies[base + BODY_STATION] == 1 then
            local from, to = TravelDriveMath.crossing(bodies[base + BODY_X] - ax, bodies[base + BODY_Y] - ay,
                bodies[base + BODY_Z] - az, ux, uy, uz, bodies[base + BODY_HULL] + gap)
            if from then
                if from <= 0 and to > 0 then first = max(first, min(to, length)) end
                if from < length and to >= length then last = max(last, min(length - from, length)) end
            end
        end
    end
    return first, last
end

---The part of the segment from (ax, ay, az) along the unit vector u that is inside a sphere.
---@return number|nil from Distance along the segment; nil when it misses the sphere
---@return number|nil to
local function chord(ax, ay, az, ux, uy, uz, length, cx, cy, cz, radius)
    local wx, wy, wz = cx - ax, cy - ay, cz - az
    local along = wx * ux + wy * uy + wz * uz
    local reach2 = radius * radius - (wx * wx + wy * wy + wz * wz - along * along)
    if reach2 <= 0 then return nil end
    local half = sqrt(reach2)
    local from, to = max(0, along - half), min(length, along + half)
    if to <= from then return nil end
    return from, to
end

---The cost zones' risk: each zone's cost times the length of the line inside it.
local function riskAlong(scene, ax, ay, az, ux, uy, uz, length)
    local zones, risk = scene.zones, 0
    for i = 0, scene.zoneCount - 1 do
        local base = i * ZONE_STRIDE + 1
        local from, to = chord(ax, ay, az, ux, uy, uz, length, zones[base + ZONE_X], zones[base + ZONE_Y],
            zones[base + ZONE_Z], zones[base + ZONE_RADIUS])
        if from then risk = risk + zones[base + ZONE_COST] * (to - from) end
    end
    return risk
end

---The stretches of the line within the influence of a body that caps the drive (`TravelDriveMath.influence`),
---sorted and merged.
---@return number[][] intervals `{ from, to }` pairs
local function zoneIntervals(scene, ax, ay, az, ux, uy, uz, length, openCap, rampLength)
    local bodies, found = scene.bodies, {}
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        if bodies[base + BODY_ZONE_RADIUS] > 0 then
            local from, to = chord(ax, ay, az, ux, uy, uz, length, bodies[base + BODY_X], bodies[base + BODY_Y],
                bodies[base + BODY_Z], TravelDriveMath.influence(openCap, bodies[base + BODY_HULL], rampLength))
            if from then found[#found + 1] = { from, to } end
        end
    end
    table.sort(found, function(a, b) return a[1] < b[1] end)
    local merged = {}
    for _, interval in ipairs(found) do
        local last = merged[#merged]
        if last and interval[1] <= last[2] then
            last[2] = max(last[2], interval[2])
        else
            merged[#merged + 1] = interval
        end
    end
    return merged
end

---The way round a body in the way of the line: the tangents from the line's two ends to the sphere it is
---passed at, and the arc between them.
---@class NavEstimateDetour
---@field at number Where the line is nearest the body's centre
---@field round2 number The square of the sphere's radius
---@field halfArc number Half the arc's length
---@field before number The way's length over the line's, up to `at`
---@field after number The same, past `at`

---The bodies the line runs into, or passes closer than a plan's detour does (`DETOUR_MARGIN`), and the way
---round each. The radii are the planner's (`Scene.detourPoint`).
---@return table<integer, NavEstimateDetour>|nil detours By body index, 0-based; nil when nothing is in the way
local function detoursOf(scene, ax, ay, az, ux, uy, uz, length)
    local bodies, detours = scene.bodies, nil
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        local hull = bodies[base + BODY_HULL]
        local wx, wy, wz = bodies[base + BODY_X] - ax, bodies[base + BODY_Y] - ay, bodies[base + BODY_Z] - az
        local along, start2 = wx * ux + wy * uy + wz * uz, wx * wx + wy * wy + wz * wz
        local clear, nearest2 = bodies[base + BODY_SAFE], max(start2 - along * along, 0)
        local round = clear * (1 + DETOUR_MARGIN)
        if along > 0 and along < length and nearest2 < round * round then
            local goal2 = nearest2 + (length - along) * (length - along)
            local near = sqrt(min(start2, goal2))
            if near <= clear then clear = max(hull, near * (1 - ENDPOINT_SHRINK)) end
            round = min(clear * (1 + DETOUR_MARGIN), (clear + near) * 0.5)
            if nearest2 < round * round then
                local first, last = sqrt(max(0, start2 - round * round)), sqrt(max(0, goal2 - round * round))
                -- The arc turns by the angle between the ends, seen from the centre, less the tangents'.
                local nearest = sqrt(nearest2)
                local halfArc = 0.5 * round * max(0, atan2(along, nearest) + atan2(length - along, nearest)
                    - atan2(first, round) - atan2(last, round))
                detours = detours or {}
                detours[i] = { at = along, round2 = round * round, halfArc = halfArc,
                    before = (first + halfArc) / along, after = (last + halfArc) / (length - along) }
            end
        end
    end
    return detours
end

---The lowest drive multiplier the bodies with zones allow (`TravelDriveMath.bodyCap`) at `s` along the line, on the
---way round the bodies in the way.
---@param detours table<integer, NavEstimateDetour>|nil
---@return number multiplier
---@return number stretch The way's length there over the line's, 1 where nothing is in the way
local function zoneMultiplier(scene, detours, x, y, z, s, openCap, rampLength)
    local bodies, lowest, stretch = scene.bodies, openCap, 1
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        if bodies[base + BODY_ZONE_RADIUS] > 0 then
            local dx, dy, dz = x - bodies[base + BODY_X], y - bodies[base + BODY_Y], z - bodies[base + BODY_Z]
            local d2 = dx * dx + dy * dy + dz * dz
            local detour = detours and detours[i]
            if detour then
                -- What is left of the tangent the ship is on; none on the arc.
                local ratio = s > detour.at and detour.after or detour.before
                local left = max(0, abs(s - detour.at) * ratio - detour.halfArc)
                d2, stretch = detour.round2 + left * left, max(stretch, ratio)
            end
            lowest = min(lowest, TravelDriveMath.bodyCap(openCap, bodies[base + BODY_ZONE_CAP],
                bodies[base + BODY_HULL], sqrt(d2), rampLength))
        end
    end
    return lowest, stretch
end

---@class NavEstimateMark
---@field at number Along the line
---@field samples integer The steps each side of it is integrated at

---Where the line is nearest the bodies that hold the drive low: those in the way, those it passes by, and its
---start for those it leaves behind (`CLOSE_PASS`, `WIDE_PASS`).
---@return NavEstimateMark[] marks In the line's order
local function marksOf(scene, detours, ax, ay, az, ux, uy, uz, length)
    local bodies, marks, leaves = scene.bodies, {}, false
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        local wx, wy, wz = bodies[base + BODY_X] - ax, bodies[base + BODY_Y] - ay, bodies[base + BODY_Z] - az
        local along = wx * ux + wy * uy + wz * uz
        if along > 0 and along < length then
            local off2, clear = wx * wx + wy * wy + wz * wz - along * along, bodies[base + BODY_SAFE]
            local zoned = bodies[base + BODY_ZONE_RADIUS] > 0
            if (detours and detours[i]) or (zoned and off2 < (CLOSE_PASS * clear) ^ 2) then
                marks[#marks + 1] = { at = along, samples = ZONE_SAMPLES }
            elseif zoned and off2 < (WIDE_PASS * clear) ^ 2 then
                marks[#marks + 1] = { at = along, samples = WIDE_SAMPLES }
            end
        elseif along <= 0 and bodies[base + BODY_ZONE_RADIUS] > 0
            and wx * wx + wy * wy + wz * wz < (CLOSE_PASS * bodies[base + BODY_SAFE]) ^ 2 then
            leaves = true
        end
    end
    if leaves then marks[#marks + 1] = { at = 0, samples = ZONE_SAMPLES } end
    table.sort(marks, function(a, b) return a.at < b.at end)
    return marks
end

---@class NavEstimatePart A piece of the line, sampled the denser the nearer to a mark
---@field near number The mark's end
---@field far number The other, either way along the line
---@field samples integer

---The interval's parts, two for each mark in it (`marksOf`), one for a mark at its start; none without one.
---@param interval number[]
---@param marks NavEstimateMark[]
---@return NavEstimatePart[]
local function partsAt(interval, marks)
    local parts, from, last = {}, interval[1], nil
    for _, mark in ipairs(marks) do
        if mark.at >= interval[1] and mark.at < interval[2] then
            if last then
                from = (last.at + mark.at) * 0.5
                parts[#parts].far = from
            end
            if mark.at > from then parts[#parts + 1] = { near = mark.at, far = from, samples = mark.samples } end
            parts[#parts + 1] = { near = mark.at, far = interval[2], samples = mark.samples }
            last = mark
        end
    end
    return parts
end

---The time lost on `step` of the line about `s`: at the zones' multiplier instead of the one the braking law and the
---climb out of the start give in open space, where the drive is on (they allow the hand-over multiplier or more).
---The drive is off on the first `out` of the way, and the ship brakes for a point `inset` before its end. The share
---of the open space's speed it has there goes to `samples`, when given (`FlightCourseSpec`).
local function lostOn(scene, ship, detours, ax, ay, az, ux, uy, uz, length, braking, out, inset, samples, s, step)
    local free = TravelDriveMath.cappedMultiplier(TravelDriveMath.brakingMultiplier(
        (length - s) * ship.detourFactor - inset, ship.maxSpeed, braking), ship.openCap)
    free = min(free, TravelDriveMath.climbLimit(s * ship.detourFactor - out, ship.charge or 0, ship.startMult or 1,
        ship.climbRate, ship.maxSpeed))
    if free < TravelDriveMath.HANDOVER_MULT then return 0 end
    local zone, stretch = zoneMultiplier(scene, detours, ax + ux * s, ay + uy * s, az + uz * s, s, ship.openCap,
        braking * ship.maxSpeed) -- `TravelDriveMath.rampLength`
    local held = TravelDriveMath.cappedMultiplier(free, zone)
    if samples then samples[#samples + 1] = { s * ship.detourFactor, held / (free * stretch) } end
    return step * ship.detourFactor * (stretch / held - 1 / free) / ship.maxSpeed
end

---The seconds a flight under the drive loses in the drive zones the line crosses, and on the way round the bodies in
---its way (`out`, `inset` and `samples` as in `lostOn`).
local function zoneDelay(scene, ship, ax, ay, az, ux, uy, uz, length, out, inset, samples)
    local braking = TravelDriveMath.brakingTime(ship.rampDownSpeed, ship.driveDrag)
    local rampLength = braking * ship.maxSpeed -- `TravelDriveMath.rampLength`
    local detours = detoursOf(scene, ax, ay, az, ux, uy, uz, length)
    local marks = marksOf(scene, detours, ax, ay, az, ux, uy, uz, length)
    local delay = 0
    for _, interval in ipairs(zoneIntervals(scene, ax, ay, az, ux, uy, uz, length, ship.openCap, rampLength)) do
        local parts = partsAt(interval, marks)
        for _, part in ipairs(parts) do
            local before, reach = 0, part.far - part.near
            for k = 1, part.samples do
                local share = (k / part.samples) ^ 3
                delay = delay + lostOn(scene, ship, detours, ax, ay, az, ux, uy, uz, length, braking, out, inset, samples,
                    part.near + reach * (before + share) * 0.5, abs(reach) * (share - before))
                before = share
            end
        end
        if #parts == 0 then
            local step = (interval[2] - interval[1]) / ZONE_SAMPLES
            for k = 0, ZONE_SAMPLES - 1 do
                delay = delay + lostOn(scene, ship, detours, ax, ay, az, ux, uy, uz, length, braking, out, inset, samples,
                    interval[1] + (k + 0.5) * step, step)
            end
        end
    end
    return delay
end

---Estimates one flight.
---@param scene NavEstimateScene
---@param ship NavEstimateShip
---@param start number[] { x, y, z }
---@param goals number[] `NavEstimate.Goal` layout, `GOAL_STRIDE` numbers per goal, 1-based
---@param index integer 0-based goal index
---@param withCourse boolean|nil Whether its course is wanted
---@return NavEstimateResult
local function estimateOne(scene, ship, start, goals, index, withCourse)
    local base = index * GOAL_STRIDE + 1
    local gx, gy, gz = goals[base + GOAL_X], goals[base + GOAL_Y], goals[base + GOAL_Z]
    local ax, ay, az = start[1], start[2], start[3]
    if goals[base + GOAL_ARRIVAL] == NavEstimate.NO_GOAL or insideHull(scene, ax, ay, az)
        or insideHull(scene, gx, gy, gz) then
        return { reachable = false }
    end

    local dx, dy, dz = gx - ax, gy - ay, gz - az
    local length = sqrt(dx * dx + dy * dy + dz * dz)
    local distance = length * ship.detourFactor
    if length == 0 then return { reachable = true, time = 0, distance = 0, risk = 0 } end
    local ux, uy, uz = dx / length, dy / length, dz / length

    local driveUsed = ship.openCap ~= nil and distance > goals[base + GOAL_DRIVE_MIN]
    -- The way out of the space round a station, flown before the drive charges, and the last stretch into one.
    local out, stretch = 0, 0
    if driveUsed then
        out, stretch = nearStations(scene, ship, ax, ay, az, ux, uy, uz, length)
        out, stretch = out * ship.detourFactor, stretch * ship.detourFactor
        driveUsed = distance - out > goals[base + GOAL_DRIVE_MIN]
    end
    if not driveUsed then out = 0 end
    local time = out / ship.maxSpeed + TravelDriveMath.travelTime(distance - out, goals[base + GOAL_ARRIVAL],
        ship.maxSpeed, ship.rampDownSpeed or 1, ship.driveDrag or 1, ship.openCap or 1, driveUsed, stretch)
    local samples = withCourse and driveUsed and {} or nil
    if driveUsed then
        local ramp = TravelDriveMath.rampLength(ship.rampDownSpeed, ship.driveDrag, ship.maxSpeed)
        local inset = TravelDriveMath.brakingInset(stretch, ramp)
        time = time + zoneDelay(scene, ship, ax, ay, az, ux, uy, uz, length, out, inset, samples)
        -- The jump out: charging, then the climb to where the braking law holds the ship.
        time = time + TravelDriveMath.jumpOutDelay(ship.charge or 0, ship.startMult or 1, ship.climbRate,
            distance - out - inset, ship.maxSpeed, ship.rampDownSpeed, ship.driveDrag, ship.openCap)
    end
    local course = withCourse and FlightCourse.of({
        length = max(0, distance - goals[base + GOAL_ARRIVAL]), distance = distance, seconds = time,
        maxSpeed = ship.maxSpeed, driven = driveUsed, out = out, stretch = stretch, samples = samples,
        charge = ship.charge, startSpeed = ship.startSpeed, climbRate = ship.climbRate,
        rampDownSpeed = ship.rampDownSpeed, drag = ship.driveDrag, openCap = ship.openCap,
    }) or nil
    return { reachable = true, time = time, distance = distance, course = course,
        risk = riskAlong(scene, ax, ay, az, ux, uy, uz, length) }
end

---The point a flight is estimated from or to for a ship that flies straight through bodies (a virtual one,
---`DormantShipSystem`): the point itself, or for one inside a hull the place over it where the way round the body
---passes.
---@param scene NavEstimateScene
---@return number x
---@return number y
---@return number z
function NavEstimate.outside(scene, x, y, z)
    local bodies = scene.bodies
    for i = 0, scene.bodyCount - 1 do
        local base = i * BODY_STRIDE + 1
        local cx, cy, cz = bodies[base + BODY_X], bodies[base + BODY_Y], bodies[base + BODY_Z]
        local dx, dy, dz = x - cx, y - cy, z - cz
        local d = sqrt(dx * dx + dy * dy + dz * dz)
        if d < bodies[base + BODY_HULL] then
            local round = bodies[base + BODY_SAFE] * (1 + DETOUR_MARGIN)
            if d == 0 then return cx + round, cy, cz end
            return cx + dx / d * round, cy + dy / d * round, cz + dz / d * round
        end
    end
    return x, y, z
end

---The course of a flight from `start` to a goal (`FlightCourse`): how fast the ship is where on the way the estimate
---times. Its lengths are the way flown, `detourFactor` times the straight line.
---@param scene NavEstimateScene
---@param ship NavEstimateShip
---@param start number[] { x, y, z }
---@param goal number[] `NavEstimate.Goal` layout
---@return FlightCourse|nil course Nil for a goal that can't be reached
function NavEstimate.course(scene, ship, start, goal)
    return estimateOne(scene, ship, start, goal, 0, true).course
end

---Estimates a flight from `start` to each goal.
---@param scene NavEstimateScene
---@param ship NavEstimateShip
---@param start number[] { x, y, z }
---@param goals number[] `goalCount * GOAL_STRIDE` numbers
---@param goalCount integer
---@return NavEstimateResult[] results In the goals' order
function NavEstimate.many(scene, ship, start, goals, goalCount)
    local results = {}
    for i = 0, goalCount - 1 do results[i + 1] = estimateOne(scene, ship, start, goals, i) end
    return results
end

return NavEstimate
