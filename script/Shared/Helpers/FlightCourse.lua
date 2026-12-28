--- The course of speed along a flight: where a ship is, and how fast, at each moment of the flight a navigation
--- estimate timed (`NavEstimate`). It holds the normal top speed out of the space round a station and while the drive
--- charges, climbs with the distance, is held by the bodies it passes, and brakes for the goal. Every one of those
--- limits is a speed that changes evenly with the distance, so the course is a few stretches of that kind, and a
--- place on it costs one exponential. Pure numbers in and out (no entities, no config, no globals).
--- Design: doc/script/presence.md.
local exp, log, min, max, abs = math.exp, math.log, math.min, math.max, math.abs
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")

-- The bodies' samples along the way are thinned to stretches that keep within this share of each one's speed.
local THIN = 0.03
-- A stretch whose speed changes by less than this share is flown at an even speed.
local EVEN = 1e-6
-- A ship already braking harder than the law keeps its own rate, up to this many times the law's.
local HARD_BRAKING = 1.5
-- The slowest the course gets, as a share of the ship's normal top speed.
local SLOWEST = 0.1

---What a course is made from. Lengths are along the way flown, from its start.
---@class FlightCourseSpec
---@field length gameunit The way to where the ship counts as arrived
---@field distance gameunit The way to where it stops
---@field seconds number How long the flight takes
---@field maxSpeed number The ship's top speed without the drive
---@field driven boolean Whether the drive is used
---@field out gameunit|nil The way out of the space round a station, flown without the drive
---@field charge number|nil Seconds of charging left
---@field startSpeed number|nil The speed a ship under its drive starts at
---@field climbRate number|nil
---@field rampDownSpeed number|nil
---@field drag number|nil
---@field openCap number|nil The drive multiplier in open space
---@field stretch gameunit|nil How far before the stop the drive ends for a station
---@field samples number[][]|nil `{ along, share }`: the share of the open space's speed near bodies, in any order

---@class FlightCourse
---@field length gameunit
---@field seconds number
---@field count integer Its stretches
---@field at number[] When each begins
---@field from gameunit[] Where each begins
---@field speed number[] How fast the ship is there
---@field slope number[] How much faster it gets for each unit of length
---@field chargeAt number When the drive begins to charge
---@field driveAt number When it engages (never: later than the end)
---@field offAt number When it lets go

---@class FlightCourse
local FlightCourse = {}

---@param course FlightCourse
---@param from gameunit
---@param to gameunit
---@param v0 number
---@param v1 number
local function add(course, from, to, v0, v1)
    if to <= from then return end
    local slope, seconds = 0, (to - from) / v0
    if abs(v1 / v0 - 1) > EVEN then
        slope = (v1 - v0) / (to - from)
        seconds = log(v1 / v0) / slope
    end
    local n = course.count + 1
    course.count = n
    course.at[n], course.from[n], course.speed[n], course.slope[n] = course.seconds, from, v0, slope
    course.seconds = course.seconds + seconds
end

---The places where the open space's limits meet, with the speed at each: the climb, the drive's cap and the braking.
---@param spec FlightCourseSpec
---@param from gameunit Where the climb begins
---@param v0 number The speed there
---@param target gameunit The place the ship brakes for
---@param to gameunit Where the drive lets go
---@return fun(u: gameunit): number free
---@return number[][] points
local function openLimits(spec, from, v0, target, to)
    local climb, cap = spec.climbRate, spec.openCap * spec.maxSpeed
    local brake = TravelDriveMath.decayRate(spec.rampDownSpeed, spec.drag)
    if v0 > brake * (target - from) then
        brake = min(v0 / (target - from), HARD_BRAKING * brake)
        v0 = min(v0, brake * (target - from))
    end
    local function free(u) return (min(v0 + climb * (u - from), cap, brake * (target - u))) end
    local points = { { from, free(from) }, { to, free(to) } }
    for _, u in ipairs({ from + (cap - v0) / climb, target - cap / brake,
        (brake * target - v0 + climb * from) / (climb + brake) }) do
        if u > from and u < to then points[#points + 1] = { u, free(u) } end
    end
    return free, points
end

---Adds the stretches through the points, leaving out those the line past them tells within `THIN`.
---@param course FlightCourse
---@param points number[][] In order
local function addThinned(course, points)
    local a, low, high = 1, -math.huge, math.huge
    for i = 2, #points do
        local step = points[i][1] - points[a][1]
        local v0, v = points[a][2], points[i][2]
        if i > a + 1 and step > 0 and ((v - v0) / step < low or (v - v0) / step > high) then
            add(course, points[a][1], points[i - 1][1], v0, points[i - 1][2])
            a, low, high = i - 1, -math.huge, math.huge
            step, v0 = points[i][1] - points[a][1], points[a][2]
        end
        if step > 0 then
            low, high = max(low, (v * (1 - THIN) - v0) / step), min(high, (v * (1 + THIN) - v0) / step)
        end
    end
    add(course, points[a][1], points[#points][1], points[a][2], points[#points][2])
end

---The driven part of a course. Returns where it ends.
---@param course FlightCourse
---@param spec FlightCourseSpec
---@return gameunit
local function addDriven(course, spec)
    local top = spec.maxSpeed
    local running, start = spec.startSpeed ~= nil, spec.out or 0
    if not running then
        course.chargeAt = start / top
        -- The ship's velocity lags the climbing drive by the same share all the way.
        start = start + ((spec.charge or 0) + log(1 + spec.climbRate / spec.drag) / spec.climbRate) * top
    end
    local lag = TravelDriveMath.brakingTime(spec.rampDownSpeed, spec.drag)
    local inset = TravelDriveMath.brakingInset(spec.stretch or 0, lag * top)
    local handover = TravelDriveMath.HANDOVER_MULT * lag * top
    if inset > 0 then handover = max(handover - inset, lag * top) end
    local target = spec.distance - inset
    local off = min(target - handover, spec.length)
    if off <= start then return 0 end
    add(course, 0, start, top, top)
    course.driveAt = running and 0 or course.chargeAt + (spec.charge or 0)
    local free, points = openLimits(spec, start, running and max(spec.startSpeed, top) or top, target, off)
    for _, sample in ipairs(spec.samples or {}) do
        local u = sample[1]
        if u > start and u < off then points[#points + 1] = { u, max(free(u) * sample[2], SLOWEST * top) } end
    end
    table.sort(points, function(a, b) return a[1] < b[1] end)
    addThinned(course, points)
    course.offAt = course.seconds
    return off
end

---Has a course take `seconds`, every stretch slower or faster alike.
---@param course FlightCourse
---@param seconds number
function FlightCourse.retime(course, seconds)
    if course.seconds <= 0 then return end
    local share = seconds / course.seconds
    for i = 1, course.count do
        course.at[i] = course.at[i] * share
        course.speed[i], course.slope[i] = course.speed[i] / share, course.slope[i] / share
    end
    course.seconds = seconds
    course.chargeAt, course.driveAt = course.chargeAt * share, course.driveAt * share
    course.offAt = course.offAt * share
end

---@param spec FlightCourseSpec
---@return FlightCourse
function FlightCourse.of(spec)
    local course = { length = spec.length, seconds = 0, count = 0, at = {}, from = {}, speed = {}, slope = {},
        chargeAt = math.huge, driveAt = math.huge, offAt = math.huge }
    local from = spec.driven and addDriven(course, spec) or 0
    add(course, from, spec.length, spec.maxSpeed, spec.maxSpeed)
    if course.count == 0 or spec.seconds <= 0 then
        course.length, course.seconds = 0, 0
        return course
    end
    -- To the estimate's time, which is worked out by its own sum.
    FlightCourse.retime(course, spec.seconds)
    return course
end

---Where the ship is `t` seconds into its flight.
---@param course FlightCourse
---@param t number
---@param i integer|nil The stretch it was on at an earlier moment, for a quicker look
---@return gameunit along
---@return number speed
---@return integer stretch
function FlightCourse.place(course, t, i)
    if t >= course.seconds then return course.length, course.speed[course.count] or 0, course.count end
    local at, n = course.at, course.count
    i = i or 1
    while i < n and t >= at[i + 1] do i = i + 1 end
    local v0, slope, left = course.speed[i], course.slope[i], t - at[i]
    if slope == 0 then return course.from[i] + v0 * left, v0, i end
    local grown = exp(slope * left)
    return course.from[i] + v0 * (grown - 1) / slope, v0 * grown, i
end

---How much faster the ship gets `t` seconds into its flight, as a share of its speed for each second.
---@param course FlightCourse
---@param t number
---@return number
function FlightCourse.slopeAt(course, t)
    local _, _, stretch = FlightCourse.place(course, t)
    return course.slope[stretch] or 0
end

---How a drive stands `t` seconds into the flight.
---@param course FlightCourse
---@param t number
---@return "idle"|"charging"|"active" state
---@return number since Seconds it has been in it
function FlightCourse.driveOf(course, t)
    if t >= course.offAt or t < min(course.chargeAt, course.driveAt) then return "idle", 0 end
    if t < course.driveAt then return "charging", t - course.chargeAt end
    return "active", t - course.driveAt
end

return FlightCourse
