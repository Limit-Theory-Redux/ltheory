--- Travel-drive maths: the speed cap a body puts on the drive, and the braking law that brings a
--- ship in on a goal. Pure numbers in and out (no entities, no config, no globals), so the game's
--- systems and the system planner kernel, which runs on a worker, share one implementation.
--- Design: doc/script/zones.md, doc/script/nav/system-planner.md.
local log, min, max = math.log, math.min, math.max

local TravelDriveMath = {}

-- Below this drive multiplier the drive is released and normal flight does the rest.
local HANDOVER_MULT = 2
-- The braking time is this many times the sum of the drive multiplier's and the velocity's lag
-- times. The loop from the distance to the wanted speed is third order, and a margin of 4 gives it
-- real roots, so the ship decays onto the goal without overshooting; 2 oscillates.
local BRAKING_LAG_MARGIN = 4
-- Fixed-point steps that solve the decay rate of the braking law (see `decayRate`).
local DECAY_RATE_ITERATIONS = 12

TravelDriveMath.HANDOVER_MULT = HANDOVER_MULT

--- The height over a body a drive's cap covers in one braking time (`bodyCap`): the braking time times
--- the ship's top speed.
---@param rampDownSpeed number
---@param drag number
---@param maxSpeed number The ship's top speed without the drive
---@return gameunit
function TravelDriveMath.rampLength(rampDownSpeed, drag, maxSpeed)
    return TravelDriveMath.brakingTime(rampDownSpeed, drag) * maxSpeed
end

--- The drive multiplier one body allows at `distance` from its centre: the speed that covers the
--- height over its surface in a braking time (`rampLength` is the braking time times the ship's top
--- speed), so a ship closes on a body under the same law it closes on a goal with, and every
--- approach takes about as long whatever its scale (a moon from its orbit as a star across the
--- system); at least `surfaceCap`, at most `openCap`.
---@param openCap number The most the drive gives anywhere
---@param surfaceCap number The multiplier at the body's surface
---@param bodyRadius gameunit
---@param distance gameunit From the body's centre
---@param rampLength gameunit `brakingTime` times the ship's top speed
---@return number multiplier
function TravelDriveMath.bodyCap(openCap, surfaceCap, bodyRadius, distance, rampLength)
    return min(openCap, max(surfaceCap, (distance - bodyRadius) / rampLength))
end

--- How far from its centre a body holds the drive below `openCap` (`bodyCap`).
---@param openCap number
---@param bodyRadius gameunit
---@param rampLength gameunit
---@return gameunit
function TravelDriveMath.influence(openCap, bodyRadius, rampLength)
    return bodyRadius + openCap * rampLength
end

--- The time constant of the braking law: the wanted speed is the distance to the goal over it.
---@param rampDownSpeed number The drive multiplier's fall rate, per second
---@param drag number The drag rate the ship's velocity follows the drive with, per second
---@return number seconds
function TravelDriveMath.brakingTime(rampDownSpeed, drag)
    return BRAKING_LAG_MARGIN * (1 / rampDownSpeed + 1 / drag)
end

--- How long the drive's drag has to go on after the drive is let go, to bring the ship down to its
--- normal top speed from `speed`: 0 for a ship already that slow, and for one whose own drag slows it
--- as quickly.
---@param speed number The ship's speed as the drive lets go
---@param maxSpeed number The ship's top speed without the drive
---@param drag number The drive's drag rate, per second
---@param ownDrag number The ship's own drag rate, per second
---@return number seconds
function TravelDriveMath.settleTime(speed, maxSpeed, drag, ownDrag)
    if speed <= maxSpeed or ownDrag >= drag then return 0 end
    return log(speed / maxSpeed) / drag
end

--- The drive multiplier after `dt` seconds of climbing from `m` toward `target`: geometric, 1 to
--- `target` in `1 / rampUpSpeed` seconds, so the speed builds slowly and then whips up to the cap.
---@param m number
---@param target number
---@param rampUpSpeed number Share of the climb (in log terms) per second
---@param dt number
---@return number multiplier
function TravelDriveMath.rise(m, target, rampUpSpeed, dt)
    if target <= 1 then return min(m, target) end
    return min(target, max(1, m) * target ^ (rampUpSpeed * dt))
end

--- The speed `t` seconds into a drop out of the drive that takes `duration`: from `from` down to
--- `to`, falling fastest at the start (a cubic ease), so the ship visibly brakes hard.
---@param from number
---@param to number
---@param t number
---@param duration number
---@return number speed
function TravelDriveMath.snapOutSpeed(from, to, t, duration)
    local u = min(1, max(0, 1 - t / duration))
    return to + (from - to) * u * u * u
end

--- The drive multiplier the braking law wants at a distance from the goal. The wanted speed is
--- `goalDist / brakingTime`, and full drive thrust settles at `multiplier · maxSpeed`.
---@param goalDist gameunit
---@param maxSpeed number The ship's top speed without the drive
---@param brakingTime number
---@return number
function TravelDriveMath.brakingMultiplier(goalDist, maxSpeed, brakingTime)
    return goalDist / (brakingTime * maxSpeed)
end

--- The drive multiplier the drive is held to: what the braking law wants, at least 1 (the drive
--- never slows a ship below its normal top speed) and at most what the zone allows.
---@param wanted number From `brakingMultiplier`
---@param zoneMax number The multiplier the zone allows
---@return number
function TravelDriveMath.cappedMultiplier(wanted, zoneMax)
    return min(zoneMax, max(1, wanted))
end

--- The rate (1/s) at which the distance to the goal decays under the braking law. The drive
--- multiplier and the velocity lag the falling cap, so a ship sits ahead of the wanted speed
--- and closes faster than `1 / brakingTime`. For a decay `e^(-r·t)` a first-order lag `τ`
--- scales its input by `1 / (1 - r·τ)`, so `r` solves `r = 1 / (T · (1 - r·τ₁) · (1 - r·τ₂))`;
--- the iteration contracts (factor under 0.5 at `BRAKING_LAG_MARGIN` 4).
---@param rampDownSpeed number
---@param drag number
---@return number rate
function TravelDriveMath.decayRate(rampDownSpeed, drag)
    local driveLag, velocityLag = 1 / rampDownSpeed, 1 / drag
    local gain = 1 / TravelDriveMath.brakingTime(rampDownSpeed, drag)
    local rate = gain
    for _ = 1, DECAY_RATE_ITERATIONS do
        rate = gain / ((1 - driveLag * rate) * (1 - velocityLag * rate))
    end
    return rate
end

--- The seconds a jump out of the drive costs over a ship already at `peak`: it charges for `charge`
--- seconds at its normal top speed, then the multiplier climbs geometrically from 1 to `peak` in
--- `1 / rampUpSpeed` seconds (`rise`), covering `(peak - 1) / (rampUpSpeed · ln peak)` top-speed
--- seconds of distance; at `peak` the same distance takes that over `peak`. 0 for a peak of 1 or less.
---@param charge number Seconds of charging left
---@param rampUpSpeed number
---@param peak number The multiplier the flight climbs to (the braking law's at the start, under the cap)
---@return number seconds
function TravelDriveMath.jumpOutDelay(charge, rampUpSpeed, peak)
    if peak <= 1 then return 0 end
    local rampS = 1 / rampUpSpeed
    local rampDistance = (peak - 1) / (rampUpSpeed * log(peak))
    return charge + rampS - (charge + rampDistance) / peak
end

--- Seconds until the ship is within `arrivalRadius` of the goal, from the braking law: a cruise at
--- the zone's cap while the law wants more, an exponential decay down to the hand-over distance or
--- the arrival radius (whichever is larger), then the flight at `maxSpeed`. Charging and the ramp-up
--- are `jumpOutDelay`'s.
---@param goalDist gameunit Distance to the goal, 0 or more
---@param arrivalRadius gameunit
---@param maxSpeed number The ship's top speed without the drive
---@param rampDownSpeed number
---@param drag number The drag rate the ship's velocity follows the drive with, per second
---@param zoneMax number The drive multiplier the zone allows
---@param driveUsed boolean Whether the drive is, or will be, engaged
---@return number seconds
function TravelDriveMath.travelTime(goalDist, arrivalRadius, maxSpeed, rampDownSpeed, drag, zoneMax, driveUsed)
    local lag = TravelDriveMath.brakingTime(rampDownSpeed, drag)
    local handoverDist = HANDOVER_MULT * lag * maxSpeed
    local decayEnd = max(handoverDist, arrivalRadius)
    if not driveUsed or goalDist <= decayEnd then
        return max(0, goalDist - arrivalRadius) / maxSpeed
    end
    local cruiseSpeed = maxSpeed * max(1, zoneMax)
    -- Beyond `cruiseSpeed · lag` the law wants more than the cap, and the ship flies at the cap.
    local decayTop = min(goalDist, max(cruiseSpeed * lag, decayEnd))
    local seconds = max(0, handoverDist - arrivalRadius) / maxSpeed
    if goalDist > decayTop then
        seconds = seconds + (goalDist - decayTop) / cruiseSpeed
    end
    if decayTop > decayEnd then
        seconds = seconds + log(decayTop / decayEnd) / TravelDriveMath.decayRate(rampDownSpeed, drag)
    end
    return seconds
end

return TravelDriveMath
