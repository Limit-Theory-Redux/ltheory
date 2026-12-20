local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")

--- Tactical turret hit & damage-quality calculation.
---
--- Hit chance is determined by:
---   1. Distance vs weapon optimal + effective falloff band
---   2. Target orbit speed (angular velocity) vs turret tracking
---   3. Target hull size profile
---
--- Returns a hit boolean and damage quality multiplier:
---   Miss (0.0x) | Glancing (0.65x) | Hit (1.0x) | Penetrating (1.20x) | Critical (1.50x)
---@class TurretHitModel
local TurretHitModel = {}

local SIZE_PROFILE = {
    [Enums.Target.SizeClass.Small]   = 0.72,
    [Enums.Target.SizeClass.Medium]  = 1.00,
    [Enums.Target.SizeClass.Large]   = 1.48,
    [Enums.Target.SizeClass.Capital] = 2.15,
    small   = 0.72,
    medium  = 1.00,
    large   = 1.48,
    capital = 2.15,
}

-- Calibrates weapon tracking (0.42..2.25) against real combat angular velocities
-- (0.05..0.28 rad/s) so orbiting at speed genuinely slashes incoming hit rates
-- while sitting stationary at 0 m/s exposes you to full accuracy.
local TRACK_TO_RAD_S = 0.14

---@param entity Entity|nil
---@return Position|nil pos, Vec3f|nil vel
local function entityKinematics(entity)
    if not entity or (entity.isValid and not entity:isValid()) then return nil, nil end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then
        local vel = body.getVelocity and body:getVelocity() or Vec3f(0, 0, 0)
        return body:getPos(), vel
    end
    local tr = entity:get(PhysicsComponents.Transform)
    return tr and tr:getPos() or nil, Vec3f(0, 0, 0)
end

--- Classify a target distance against a weapon's optimal & falloff range band.
---@param dist number game units
---@param profile table|nil WeaponClassData profile
---@param fallbackRange number|nil
---@return string band "OPTIMAL"|"FALLOFF"|"OUT"
function TurretHitModel.rangeBand(dist, profile, fallbackRange)
    local optimal = profile and profile.optimal or ((fallbackRange or 3.5) * 0.75)
    local falloff = profile and profile.falloff or math.max(0.5, (fallbackRange or 3.5) * 0.40)
    if dist <= optimal then return "OPTIMAL"
    elseif dist <= optimal + falloff * 1.35 then return "FALLOFF"
    else return "OUT" end
end

--- Compute hit probability (0.10 .. 0.96) for a shot from `sourceShip` at `targetEntity`.
---@param sourceShip Entity|nil
---@param targetEntity Entity|nil
---@param weaponRange number|nil
---@param trackingSpeed number|nil rad/s
---@param profile table|nil WeaponClassData profile
---@return number chance, number damageScale, string lockTag, string rangeBand
function TurretHitModel.hitChance(sourceShip, targetEntity, weaponRange, trackingSpeed, profile)
    local sPos, sVel = entityKinematics(sourceShip)
    local tPos, tVel = entityKinematics(targetEntity)
    if not sPos or not tPos then return 0.82, 1.0, "LOCK", "OPTIMAL" end

    local dx = tPos.x - sPos.x
    local dy = tPos.y - sPos.y
    local dz = tPos.z - sPos.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 1e-4 then return 0.92, 1.0, "LOCK", "OPTIMAL" end

    local srcLoadout = sourceShip and sourceShip:get(ConstructComponents.Loadout)
    local srcFlight  = sourceShip and sourceShip:get(ConstructComponents.ShipFlightControl)
    local rangeScale = (srcLoadout and srcLoadout:getStat("weaponRange", 1.0) or 1.0)
        * (srcFlight and srcFlight.fireControlRange or 1.0)
    local trackScale = (srcLoadout and srcLoadout:getStat("weaponTracking", 1.0) or 1.0)
        * (srcFlight and srcFlight.fireControlTrack or 1.0)

    local range = math.max(1.5, (weaponRange or 3.5) * rangeScale)
    local optimal = ((profile and profile.optimal) or (range * 0.75)) * rangeScale
    local falloff = ((profile and profile.falloff) or math.max(0.5, range * 0.40)) * rangeScale
    local band = dist <= optimal and "OPTIMAL"
        or (dist <= optimal + falloff * 1.35 and "FALLOFF" or "OUT")
    local rangeExp = 0
    if dist > optimal then
        local over = (dist - optimal) / math.max(0.25, falloff)
        rangeExp = over * over
    end

    local targetable = targetEntity and targetEntity:get(ConstructComponents.Targetable)
    local sizeClass = targetable and targetable:getSizeClass() or "medium"
    local hullProfile = SIZE_PROFILE[sizeClass] or 1.0

    -- Active Mirage Shroud / decoy field on target cuts incoming hit chance
    local tgtFlight = targetEntity and targetEntity:get(ConstructComponents.ShipFlightControl)
    local shroudMult = (tgtFlight and tgtFlight.chaffStrength)
        and math.max(0.25, 1.0 - tgtFlight.chaffStrength) or 1.0

    -- Guided missiles ignore orbit speed; scale application by target hull size
    if profile and profile.guided then
        local chance = math.max(0.10, math.min(0.96, (0.5 ^ rangeExp) * shroudMult))
        local sigScale = math.min(1.18, math.max(0.65, hullProfile))
        local pct = math.floor(chance * 100 + 0.5)
        local tag = band == "OUT" and "OUT"
            or (band == "FALLOFF" and "FALLOFF" or (pct < 65 and "TRACKING" or "LOCK"))
        return chance, sigScale, tag, band
    end

    -- Tangential (orbit) speed -> angular velocity
    local ux, uy, uz = dx / dist, dy / dist, dz / dist
    local rvx = (tVel and tVel.x or 0) - (sVel and sVel.x or 0)
    local rvy = (tVel and tVel.y or 0) - (sVel and sVel.y or 0)
    local rvz = (tVel and tVel.z or 0) - (sVel and sVel.z or 0)
    local radial = rvx * ux + rvy * uy + rvz * uz
    local tx, ty, tz = rvx - ux * radial, rvy - uy * radial, rvz - uz * radial
    local vOrbit = math.sqrt(tx * tx + ty * ty + tz * tz)
    local omega = vOrbit / math.max(dist, 0.55)

    -- Agile/smaller attackers track orbiting targets better than heavy capitals
    local srcTargetable = sourceShip and sourceShip:get(ConstructComponents.Targetable)
    local srcSize = srcTargetable and srcTargetable:getSizeClass() or "medium"
    local srcTrackBonus = (srcSize == "small" or srcSize == Enums.Target.SizeClass.Small) and 1.30
        or ((srcSize == "large" or srcSize == Enums.Target.SizeClass.Large) and 0.78
        or ((srcSize == "capital" or srcSize == Enums.Target.SizeClass.Capital) and 0.55 or 1.05))

    local baseTrack = ((profile and profile.tracking) or trackingSpeed or 1.10)
        * TRACK_TO_RAD_S * srcTrackBonus * trackScale
    local effectiveTrack = baseTrack * hullProfile
    local trackRatio = omega / math.max(0.015, effectiveTrack)
    local trackExp = trackRatio * trackRatio * 0.85

    local chance = math.max(0.10, math.min(0.95, (0.5 ^ (rangeExp + trackExp)) * shroudMult))
    local bonusScale = 1.0
    if profile and profile.antiSwarm and (sizeClass == "small" or sizeClass == Enums.Target.SizeClass.Small) then
        bonusScale = 1.45
    end
    local pct = math.floor(chance * 100 + 0.5)
    local tag
    if band == "OUT" then
        tag = "OUT"
    elseif trackExp > rangeExp and pct < 50 then
        tag = "EVADING"
    elseif band == "FALLOFF" then
        tag = "FALLOFF"
    elseif pct < 65 then
        tag = "TRACKING"
    else
        tag = "LOCK"
    end
    return chance, bonusScale, tag, band
end

--- Estimate defender's current orbit evasion (0..0.90) against an attacker's
--- typical turret tracking, for HUD feedback.
---@param defenderShip Entity|nil
---@param attackerShip Entity|nil
---@return number evasion 0..0.90
function TurretHitModel.evasionVs(defenderShip, attackerShip)
    if not defenderShip or not attackerShip then return 0 end
    local chance = TurretHitModel.hitChance(attackerShip, defenderShip, 5.5, 1.25, nil)
    return math.max(0, math.min(0.90, 1.0 - chance))
end

--- Roll hit & damage quality multiplier.
---@param sourceShip Entity|nil
---@param targetEntity Entity|nil
---@param weaponRange number|nil
---@param trackingSpeed number|nil rad/s
---@param profile table|nil WeaponClassData profile
---@return boolean hit, number damageMult, string quality
function TurretHitModel.roll(sourceShip, targetEntity, weaponRange, trackingSpeed, profile)
    local chance, bonusScale = TurretHitModel.hitChance(sourceShip, targetEntity, weaponRange, trackingSpeed, profile)
    local r = math.random()
    if r > chance then
        return false, 0.0, "miss"
    end
    local q = r / math.max(1e-6, chance)
    if q < 0.08 then
        return true, 1.50 * bonusScale, "wrecking"
    elseif q < 0.35 then
        return true, 1.20 * bonusScale, "penetrating"
    elseif q < 0.82 then
        return true, 1.00 * bonusScale, "hit"
    else
        return true, 0.65 * bonusScale, "glancing"
    end
end

return TurretHitModel
