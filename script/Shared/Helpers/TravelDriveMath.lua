--- Travel-drive maths: the speed cap a body puts on the drive, and the braking law that brings a
--- ship in on a goal. Pure numbers in and out (no entities, no config, no globals), so the game's
--- systems and the system planner kernel, which runs on a worker, share one implementation.
--- Design: doc/script/zones.md, doc/script/nav/system-planner.md.
local exp, log, min, max = math.exp, math.log, math.min, math.max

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

--- The rate a drive's multiplier climbs at, for a ship whose speed doubles every `doubleS` seconds.
---@param doubleS number The flight profile's `driveDoubleS`
---@return number climbRate Per second, of the multiplier's logarithm
function TravelDriveMath.climbRate(doubleS)
    return log(2) / doubleS
end

--- The drive multiplier after `dt` seconds of climbing from `m` toward `target`: it doubles again and
--- again in the same time, whatever the target, so a longer way builds up more speed.
---@param m number
---@param target number 1 or more
---@param climbRate number
---@param dt number
---@return number multiplier
function TravelDriveMath.rise(m, target, climbRate, dt)
    return min(target, max(1, m) * exp(climbRate * dt))
end

--- The most speed a ship has built up `along` the way from where its flight starts, as a multiple of its
--- top speed: it flies at that while the drive charges, and then gains speed evenly with the distance
--- (what a geometric climb comes to), so the climb is one more limit beside the bodies' and the braking law's.
---@param along gameunit
---@param charge number Seconds of charging left
---@param start number The multiplier the climb starts from
---@param climbRate number
---@param maxSpeed number The ship's top speed without the drive
---@return number multiple
function TravelDriveMath.climbLimit(along, charge, start, climbRate, maxSpeed)
    return start + max(0, along / maxSpeed - charge) * climbRate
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

--- The seconds a flight takes longer than `travelTime` says, which has the ship at the braking law's
--- speed from the start: what is left of the charge, flown at the normal top speed, and the climb up to
--- where the braking law or the open cap holds it (`climbLimit`). 0 for a drive that runs as fast as it may.
---@param charge number Seconds of charging left, 0 for a running drive
---@param start number The multiplier the climb starts from: 1, or a running drive's
---@param climbRate number
---@param goalDist gameunit Distance to the goal
---@param maxSpeed number The ship's top speed without the drive
---@param rampDownSpeed number
---@param drag number The drag rate the ship's velocity follows the drive with, per second
---@param openCap number The most the drive gives anywhere
---@return number seconds
function TravelDriveMath.jumpOutDelay(charge, start, climbRate, goalDist, maxSpeed, rampDownSpeed, drag, openCap)
    local braking, climbLength = TravelDriveMath.brakingTime(rampDownSpeed, drag), 1 / climbRate
    -- Where the climb meets the braking law: a multiple `peak` of the top speed, with the law's distance left.
    local peak = min(openCap, (goalDist / maxSpeed - charge + start * climbLength) / (braking + climbLength))
    local seconds, covered = charge, charge
    if peak > start then
        -- The ship's velocity lags the climbing drive by the same share all the way.
        seconds = seconds + (log(peak / start) + log(1 + climbRate / drag)) * climbLength
        covered = covered + (peak - start) * climbLength
    end
    local left = max(0, goalDist - covered * maxSpeed)
    return max(0, seconds + TravelDriveMath.travelTime(left, 0, maxSpeed, rampDownSpeed, drag, openCap, true)
        - TravelDriveMath.travelTime(goalDist, 0, maxSpeed, rampDownSpeed, drag, openCap, true))
end

return TravelDriveMath
