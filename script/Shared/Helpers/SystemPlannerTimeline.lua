-- System planner kernel, part 4 of 6: the travel drive of a plan, and the timeline of a leg flown
-- under it, where that is sooner than the planning speed. Not reentrant: it keeps module scratch
-- state, set by `setDrive`.
-- Design: doc/script/nav/system-planner.md.

local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")
local Layout          = require("Shared.Helpers.SystemPlannerLayout")
local Profile         = require("Shared.Helpers.SystemPlannerProfile")
local Scene           = require("Shared.Helpers.SystemPlannerScene")

local exp, log = math.exp, math.log
local max, min, abs = math.max, math.min, math.abs

local DRIVE_OPEN_CAP, DRIVE_CHARGE, DRIVE_CLIMB = Layout.DRIVE_OPEN_CAP, Layout.DRIVE_CHARGE, Layout.DRIVE_CLIMB
local DRIVE_RAMP_DOWN, DRIVE_MIN_LENGTH, DRIVE_DRAG = Layout.DRIVE_RAMP_DOWN, Layout.DRIVE_MIN_LENGTH, Layout.DRIVE_DRAG
local DRIVE_OFF_ZONES = Layout.DRIVE_OFF_ZONES
local HALF, isFinite = Layout.HALF, Layout.isFinite
local zoneState, DRIVE_FEATURE_STEP = Scene.zoneState, Scene.DRIVE_FEATURE_STEP
local flatProfile = Profile.flat

local Timeline = {}

-- While the drive's multiplier or the ship's speed is off its target by more than this share, a
-- step is at most `DRIVE_TRANSIENT_STEP` of the shortest time constant that governs them. While the
-- multiplier climbs, a step is at most `DRIVE_CLIMB_STEP` of the climb's time constant: the ship's speed
-- and way are worked out exactly there, so the step only bounds the curve between two samples.
local DRIVE_TRANSIENT_TOLERANCE = 1e-3
local DRIVE_TRANSIENT_STEP = 0.1
local DRIVE_CLIMB_STEP = 0.15
-- The shortest step (seconds), which ends a search that would creep, and the most steps of one
-- leg, past which the leg is flown without the drive.
local DRIVE_MIN_STEP_S = 1e-6
local MAX_DRIVE_STEPS = 20000

-- The planning speed of the running plan.
local speed
-- The travel drive: whether it is planned, the multiplier in open space, the charge time, the
-- climb and fall rates, the length below which a leg is not driven and the drag rate the ship's speed
-- follows the drive with, the shortest time constant of the drive and the ship's speed, the braking
-- law's time constant, the distance from a leg's end at which the drive is released, and how many of the
-- plan's zones stop it.
local driveOn, driveOpenCap, driveCharge, driveClimb, driveRampDown = false, 1, 0, 1, 1
local driveMinLength, driveDrag = 0, 1
local driveShortestLag, driveBrakingTime, driveRelease = 1, 1, 0
local driveOffZones = 0

---Sets the drive scratch from the drive block, or turns the drive off for none. The drive's drag is
---above zero (its braking law divides by it). `planSpeed` is the ship's speed without the drive.
---@return boolean valid
function Timeline.setDrive(drive, planSpeed)
    speed = planSpeed
    driveOn, driveOffZones = drive ~= nil, 0
    if not driveOn then return true end
    local openCap, charge = drive[DRIVE_OPEN_CAP], drive[DRIVE_CHARGE]
    local climb, rampDown = drive[DRIVE_CLIMB], drive[DRIVE_RAMP_DOWN]
    local minLength, drag, offZones = drive[DRIVE_MIN_LENGTH], drive[DRIVE_DRAG], drive[DRIVE_OFF_ZONES]
    local valid = isFinite(openCap) and openCap >= 1 and isFinite(charge) and charge >= 0
        and isFinite(climb) and climb > 0 and isFinite(rampDown) and rampDown > 0
        and isFinite(minLength) and minLength >= 0 and isFinite(drag) and drag > 0
        and offZones >= 0 and offZones == math.floor(offZones) and isFinite(offZones)
    if not valid then
        driveOn = false
        return false
    end
    driveOpenCap, driveCharge, driveClimb, driveRampDown = openCap, charge, climb, rampDown
    driveMinLength, driveDrag, driveOffZones = minLength, drag, offZones
    driveShortestLag = min(1 / climb, 1 / rampDown, 1 / drag)
    driveBrakingTime = TravelDriveMath.brakingTime(rampDown, drag)
    driveRelease = TravelDriveMath.HANDOVER_MULT * driveBrakingTime * speed
    return true
end

---Whether the plan has a drive.
function Timeline.isOn() return driveOn end

---The drive multiplier in open space.
function Timeline.openCap() return driveOpenCap end

---The length below which a leg that does not continue a run is not driven.
function Timeline.minLength() return driveMinLength end

---The drag rate the ship's velocity follows the drive with.
function Timeline.drag() return driveDrag end

---How many zones at the end of the zone buffer stop the drive.
function Timeline.offZones() return driveOffZones end

---The distance from a leg's end at which the drive is released.
function Timeline.release() return driveRelease end

---One step of the drive's multiplier `m` and the ship's speed `v` over `dt` seconds toward a
---target multiplier: it climbs geometrically (`TravelDriveMath.rise`) and falls toward the target
---exponentially; the speed follows the drive's top speed `speed · m` with the drive's drag. A step that
---climbs all the way through is exact.
---@return number m
---@return number v
---@return number way The length flown
local function driveStep(m, v, target, dt)
    local decay = exp(-driveDrag * dt)
    if m < target then
        local mNew, growth = TravelDriveMath.rise(m, target, driveClimb, dt), exp(driveClimb * dt)
        if mNew < target then
            -- What the speed tends to while the drive climbs: the same share of the drive's speed all along.
            local led = speed * m * driveDrag / (driveDrag + driveClimb)
            return mNew, led * growth + (v - led) * decay,
                led * (growth - 1) / driveClimb + (v - led) * (1 - decay) / driveDrag
        end
        local vTarget = speed * mNew
        local vNew = vTarget + (v - vTarget) * decay
        return mNew, vNew, HALF * (v + vNew) * dt
    end
    local mNew = target + (m - target) * exp(-driveRampDown * dt)
    local vTarget = speed * mNew
    local vNew = vTarget + (v - vTarget) * decay
    return mNew, vNew, HALF * (v + vNew) * dt
end

---Fills `profile` with the leg of `length` from `a` along `u` as it is flown under the drive from
---time `t0`, and returns whether that worked. The ship flies at the planning speed while the
---drive charges, then the drive follows the lowest of the zones' cap at the ship's point and
---time and the braking law's multiplier for the distance left, and it is released `driveRelease`
---before the leg's end, from where the leg is flown at the planning speed. The timeline is a
---chain of samples, each step bounded by the zones' features, by the share of the distance left
---and, while the drive or the speed is off its target, by a share of a time constant (the climb's while
---the multiplier climbs, else the shortest).
---A leg that continues a run starts from the multiplier `carryM` and speed `carryV` with no
---charge. A leg after which the run goes on for `beyond` more length (above zero) is not
---released: it ends at the end of the leg with the multiplier and speed it has there, and the
---braking law and the step bound see the distance left to the end of the run.
---The drive is used on the part of the leg from `first` to `last` (`Scene.drivePart`): the ship flies
---out of the space round a station before it charges, and is down to the planning speed where it enters
---one (`TravelDriveMath.brakingInset`); a run doesn't go on past that.
---False for a leg too short to charge and release, or one that needs more than `MAX_DRIVE_STEPS`.
local function driveProfile(profile, t0, length, ax, ay, az, ux, uy, uz, beyond, carryM, carryV, first, last)
    local continues = beyond > 0 and last >= length
    if not continues then beyond = 0 end
    local sEnd = continues and length or min(length - driveRelease, last)
    local inset = TravelDriveMath.brakingInset(length - last, driveBrakingTime * speed)
    local t, s, m, v = t0 + first / speed + driveCharge, first + speed * driveCharge, 1, speed
    if carryM then t, s, m, v = t0, 0, carryM, carryV end
    if s >= sEnd then return false end
    local times, along, vmax = profile.t, profile.s, profile.vmax
    times[1], along[1] = t0, 0
    local count = 1
    if not carryM and s > 0 then
        times[2], along[2], vmax[1], count = t, s, speed, 2
    end
    for _ = 1, MAX_DRIVE_STEPS do
        local limit, dt = zoneState(driveOpenCap, driveBrakingTime * speed, ax + ux * s, ay + uy * s, az + uz * s, t, v)
        local runLeft = length - s + beyond - inset
        local wanted = TravelDriveMath.brakingMultiplier(runLeft, speed, driveBrakingTime)
        local target = max(1, min(limit, wanted))
        dt = min(dt, DRIVE_FEATURE_STEP * runLeft / v)
        local offTarget = abs(m - target) > DRIVE_TRANSIENT_TOLERANCE * target
        local lagging = abs(v - speed * m) > DRIVE_TRANSIENT_TOLERANCE * v
        if offTarget and m < target then
            dt = min(dt, DRIVE_CLIMB_STEP / driveClimb, max(log(target / m) / driveClimb, DRIVE_TRANSIENT_STEP * driveShortestLag))
        elseif offTarget or lagging then
            dt = min(dt, DRIVE_TRANSIENT_STEP * driveShortestLag)
        end
        dt = max(dt, DRIVE_MIN_STEP_S)
        local mNew, vNew, way = driveStep(m, v, target, dt)
        local sNew = s + way
        local done = sNew >= sEnd
        if done then
            dt = dt * (sEnd - s) / (sNew - s)
            sNew = sEnd
            -- The state the run carries on from is the one at the clipped time.
            if continues then mNew, vNew = driveStep(m, v, target, dt) end
        end
        count = count + 1
        times[count], along[count], vmax[count - 1] = t + dt, sNew, max(v, vNew)
        t, s, m, v = t + dt, sNew, mNew, vNew
        if done then
            if continues then
                profile.count, profile.drive, profile.through = count, true, true
                profile.endM, profile.endV = m, v
            else
                times[count + 1], along[count + 1], vmax[count] = t + (length - s) / speed, length, speed
                profile.count, profile.drive, profile.through = count + 1, true, false
            end
            return true
        end
    end
    return false
end

---Fills `profile` with the leg of `length` from `a` along `u` from time `t0`: under the drive when
---that gets to the end sooner, else at the planning speed. A leg shorter than the drive's minimum
---length, counted from where the drive can be used, is not timed under the drive, unless it continues a run. `run` (or nil) describes the
---run the leg belongs to: `beyond`, the length the run goes on past the leg, and `m` and `v`, the
---drive multiplier and speed it starts from when it continues a run.
---@return boolean notTimed True when a leg long enough to be driven could not be timed under the drive
function Timeline.buildProfile(profile, t0, length, ax, ay, az, ux, uy, uz, run)
    local carried = run and run.m
    local notTimed = false
    if driveOn and (carried or length >= driveMinLength) then
        local first, last = Scene.drivePart(ax, ay, az, ux, uy, uz, length, t0)
        if carried or length - first >= driveMinLength then
            local timed = driveProfile(profile, t0, length, ax, ay, az, ux, uy, uz, run and run.beyond or 0, carried,
                run and run.v, first, last)
            if timed and profile.t[profile.count] < t0 + length / speed then return false end
            notTimed = not timed and min(length - driveRelease, last) > first + speed * driveCharge
        end
    end
    flatProfile(profile, t0, length, speed)
    return notTimed
end

return Timeline
