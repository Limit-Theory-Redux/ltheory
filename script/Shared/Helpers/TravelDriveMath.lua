--- Travel-drive maths: the speed cap a body puts on the drive, and the braking law that brings a
--- ship in on a goal. Pure numbers in and out (no entities, no config, no globals), so the game's
--- systems and the system planner kernel, which runs on a worker, share one implementation.
--- Design: doc/script/zones.md, doc/script/nav/system-planner.md.
local exp, log, min, max, sqrt = math.exp, math.log, math.min, math.max, math.sqrt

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
    return (min(openCap, max(surfaceCap, (distance - bodyRadius) / rampLength)))
end

--- The share of a full drive's charge a hit knocks out.
---@param hull number The damage to the hull (and its armor)
---@param shield number What the shield took of it
---@param strength number The damage to the hull that empties a full drive, above 0
---@param shieldShare number How much damage to the shield counts against that to the hull
---@return number
function TravelDriveMath.chargeLost(hull, shield, strength, shieldShare)
    return (hull + shield * shieldShare) / strength
end

--- Whether steady fire keeps a ship's drive from filling: the shield is down before it is full, and the hull takes
--- more after that than the reactor makes good.
---@param rate number Damage a second
---@param shield number What the shield still takes
---@param strength number The damage to the hull that empties a full drive, above 0
---@param shieldShare number How much damage to the shield counts against that to the hull
---@param chargeS number Seconds a drive charges without fire
---@param exposedS number Seconds the ship is under fire before its drive may charge
---@return boolean
function TravelDriveMath.heldBy(rate, shield, strength, shieldShare, chargeS, exposedS)
    if rate <= 0 or chargeS * rate < strength then return false end
    local covered = max(0, shield / rate - exposedS)
    return covered * max(0, 1 - chargeS * shieldShare * rate / strength) < chargeS
end

--- The multiplier a drive reaches with part of its charge: that share of `target` on a log scale, so all of
--- it full and the ship's own top speed empty.
---@param target number The multiplier with a full charge, 1 or more
---@param charge number 0 to 1
---@return number
function TravelDriveMath.chargedMultiplier(target, charge)
    return charge < 1 and target ^ max(0, charge) or target
end

--- The drive multiplier a station ahead allows, `toEdge` before the edge of the space round it in which no
--- drive runs: the braking law, for a point one `rampLength` inside that edge, so the ship is down to its
--- normal top speed as it gets there.
---@param openCap number The most the drive gives anywhere
---@param toEdge gameunit 0 or less at the edge and inside
---@param rampLength gameunit As in `bodyCap`
---@return number multiplier
function TravelDriveMath.stationCap(openCap, toEdge, rampLength)
    return (min(openCap, 1 + max(0, toEdge) / rampLength))
end

--- Where a line crosses a sphere, as distances along it: the sphere's centre is at (wx, wy, wz) from the
--- line's start, which lies ahead of the first distance when that is below 0.
---@param wx number
---@param wy number
---@param wz number
---@param ux number The line's direction, a unit vector
---@param uy number
---@param uz number
---@param radius gameunit
---@return number|nil from Nil for a line that misses the sphere
---@return number|nil to
function TravelDriveMath.crossing(wx, wy, wz, ux, uy, uz, radius)
    local along = wx * ux + wy * uy + wz * uz
    -- How far the line passes from the centre, by the cross product: across a system the difference of the two squares
    -- it also is would be off by many times a station's size.
    local cx, cy, cz = wy * uz - wz * uy, wz * ux - wx * uz, wx * uy - wy * ux
    local reach2 = radius * radius - (cx * cx + cy * cy + cz * cz)
    if reach2 <= 0 then return nil end
    local half = sqrt(reach2)
    return along - half, along + half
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
    return (min(target, max(1, m) * exp(climbRate * dt)))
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

--- How far before a goal the point lies that a ship brakes for (`brakingMultiplier`) when the drive has to
--- stop `stretch` before the goal for a station: `stationCap`'s, one `rampLength` past where the drive stops,
--- or the goal itself when that comes first.
---@param stretch gameunit
---@param rampLength gameunit As in `bodyCap`
---@return gameunit
function TravelDriveMath.brakingInset(stretch, rampLength)
    return (max(0, stretch - rampLength))
end

--- The drive multiplier the drive is held to: what the braking law wants, at least 1 (the drive
--- never slows a ship below its normal top speed) and at most what the zone allows.
---@param wanted number From `brakingMultiplier`
---@param zoneMax number The multiplier the zone allows
---@return number
function TravelDriveMath.cappedMultiplier(wanted, zoneMax)
    return (min(zoneMax, max(1, wanted)))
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
--- are `jumpOutDelay`'s. On a way that ends in the space round a station where no drive runs, the ship is down
--- to its normal top speed at that space's edge (`stationCap`) and flies the last `stretch` at it.
---@param goalDist gameunit Distance to the goal, 0 or more
---@param arrivalRadius gameunit
---@param maxSpeed number The ship's top speed without the drive
---@param rampDownSpeed number
---@param drag number The drag rate the ship's velocity follows the drive with, per second
---@param zoneMax number The drive multiplier the zone allows
---@param driveUsed boolean Whether the drive is, or will be, engaged
---@param stretch gameunit|nil How far before the goal the drive has to stop for a station; none for nil
---@return number seconds
function TravelDriveMath.travelTime(goalDist, arrivalRadius, maxSpeed, rampDownSpeed, drag, zoneMax, driveUsed, stretch)
    local lag = TravelDriveMath.brakingTime(rampDownSpeed, drag)
    if not driveUsed then return max(0, goalDist - arrivalRadius) / maxSpeed end
    -- The point the ship brakes for (`brakingInset`), and the distance to it at which the drive lets go.
    local inset, handoverDist = TravelDriveMath.brakingInset(stretch or 0, lag * maxSpeed), HANDOVER_MULT * lag * maxSpeed
    if inset > 0 then handoverDist = max(handoverDist - inset, lag * maxSpeed) end
    goalDist, arrivalRadius = goalDist - inset, arrivalRadius - inset
    local decayEnd = max(handoverDist, arrivalRadius)
    if goalDist <= decayEnd then return max(0, goalDist - arrivalRadius) / maxSpeed end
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
    return (max(0, seconds + TravelDriveMath.travelTime(left, 0, maxSpeed, rampDownSpeed, drag, openCap, true)
        - TravelDriveMath.travelTime(goalDist, 0, maxSpeed, rampDownSpeed, drag, openCap, true)))
end

return TravelDriveMath
