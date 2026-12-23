-- WeaponSystem submodule: Targeting
-- Attached onto WeaponSystem by Modules/Constructs/Systems/WeaponSystem.lua.

---@param WeaponSystemClass WeaponSystem
---@param D WeaponSystemDeps
return function(WeaponSystemClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) WeaponSystem
    local WeaponSystem = WeaponSystemClass
    local ROOT_EPSILON = D.ROOT_EPSILON
    local clamp = D.clamp
    local wrapAngle = D.wrapAngle
    local stepAngle = D.stepAngle
    local EMPTY = {}

---The mounts that fire this turn: every ready one (volley), or the next ready one in order (sequence).
---@param mode integer a Weapon.FireMode
---@param mountIds string[] the firing order
---@param readyByMount table<string, boolean>
---@param sequenceIndex integer|nil where the sequence goes on from
---@param outPlan WeaponFirePlan|nil optional scratch plan table reused in place
---@return WeaponFirePlan
function WeaponSystem:planFire(mode, mountIds, readyByMount, sequenceIndex, outPlan)
    local fireModes = Enums.Weapon.FireMode
    assert(mode == fireModes.Volley or mode == fireModes.Sequence, "unsupported weapon fire mode")
    assert(mountIds and readyByMount)

    local plan = outPlan
    ---@type string[]
    local shots
    if plan then
        shots = plan.shots
        if shots then
            for i = #shots, 1, -1 do
                shots[i] = nil
            end
        else
            shots = {}
            plan.shots = shots
        end
        plan.nextIndex = sequenceIndex or 1
        plan.startIndex = sequenceIndex or 1
    else
        shots = {}
        plan = {
            shots = shots,
            nextIndex = sequenceIndex or 1,
            startIndex = sequenceIndex or 1,
        }
    end

    if #mountIds == 0 then
        return plan
    end

    if mode == Enums.Weapon.FireMode.Volley then
        for i = 1, #mountIds do
            local mountId = mountIds[i]
            if readyByMount[mountId] then
                shots[#shots + 1] = mountId
            end
        end
        return plan
    end

    local index = sequenceIndex or 1
    index = ((index - 1) % #mountIds) + 1
    for offset = 0, #mountIds - 1 do
        local candidateIndex = ((index + offset - 1) % #mountIds) + 1
        local mountId = mountIds[candidateIndex]
        if readyByMount[mountId] then
            shots[#shots + 1] = mountId
            plan.nextIndex = (candidateIndex % #mountIds) + 1
            break
        end
    end

    return plan
end

---@class (exact) WeaponAIConfig
---@field targetRange number|nil
---@field defaultMode integer|nil
---@field modeBySizeClass table<string, integer>|nil

---@class (exact) TurretAimResult
---@field yaw number
---@field pitch number
---@field desiredYaw number
---@field desiredPitch number
---@field rawDesiredYaw number
---@field rawDesiredPitch number
---@field aimError number
---@field withinLimits boolean
---@field ready boolean

---@param sizeClass string|nil
---@param aiConfig WeaponAIConfig|nil
---@return integer
function WeaponSystem:selectFireMode(sizeClass, aiConfig)
    aiConfig = aiConfig or EMPTY
    local modeBySizeClass = aiConfig.modeBySizeClass or EMPTY
    local mode = modeBySizeClass[sizeClass or "small"]
        or aiConfig.defaultMode
        or Enums.Weapon.FireMode.Sequence
    assert(mode == Enums.Weapon.FireMode.Volley or mode == Enums.Weapon.FireMode.Sequence,
        "AI weapon mode must be a known enum value")
    return mode
end

---@param origin Position|Vec3f
---@param candidates WeaponContact[]
---@param range number
---@return WeaponContact|nil
function WeaponSystem:selectNearestTarget(origin, candidates, range)
    assert(origin and candidates and range >= 0)

    local rangeSquared = range * range
    local best = nil
    local bestDistanceSquared = math.huge

    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx * dx + dy * dy + dz * dz

            local closer = distanceSquared < bestDistanceSquared
            local tied = math.abs(distanceSquared - bestDistanceSquared) < ROOT_EPSILON
            local lowerId = best and candidate.id < best.id

            if distanceSquared <= rangeSquared and (not best or closer or (tied and lowerId)) then
                best = candidate
                bestDistanceSquared = distanceSquared
            end
        end
    end

    return best
end



---Select the highest-priority target in range for a weapon role.
---Score = sizeClassPriority / distance; closer and role-appropriate
---contacts win. Hysteresis keeps the current target unless a candidate
---scores decisively better.
---@param origin Position|Vec3f
---@param candidates WeaponContact[]
---@param range number
---@param combatRole string|nil
---@param currentEntity Entity|nil
---@return WeaponContact|nil best, number bestScore
function WeaponSystem:selectPriorityTarget(
    origin, candidates, range, combatRole, currentEntity)
    assert(origin and candidates and range >= 0)

    local priorities = Config.weapons.targetPriorityByRole
    local weights = (combatRole and priorities[combatRole])
        or priorities[Enums.Weapon.CombatRole.Line]
    local rangeSquared = range * range
    local switchHysteresis = 1.3

    local best, bestScore, bestIsCurrent = nil, 0.0, false
    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx * dx + dy * dy + dz * dz
            if distanceSquared <= rangeSquared then
                local distance = math.sqrt(distanceSquared)
                local weight = weights[candidate.sizeClass] or 1.0
                -- Weight dominates; distance applies a soft falloff so a
                -- high-priority large hull beats a close low-priority one.
                local distanceFactor = range / math.max(distance, 0.0001)
                local score = weight * (0.5 + 0.5 * math.min(distanceFactor, 2.0))
                local isCurrent = currentEntity ~= nil
                    and candidate.entity == currentEntity
                if not best
                    or score > bestScore * (bestIsCurrent and switchHysteresis or 1.0)
                    or (isCurrent and not bestIsCurrent
                        and score >= bestScore / switchHysteresis)
                then
                    best = candidate
                    bestScore = score
                    bestIsCurrent = isCurrent
                end
            end
        end
    end

    return best, bestScore
end

---Choose the best target for one weapon mount from live candidates.
---Scoring: role-based size-class weight divided by distance. An explicit
---focusTarget (set by external systems) overrides scoring when valid and
---in range.
---@param mount WeaponMount
---@param candidates WeaponContact[] Live candidate records
---@param origin Position|Vec3f
---@param range number Weapon range in game units
---@param combatRole string|nil Weapon combat role for priority weights
---@param focusTargetEntity Entity|nil External focus override
---@return WeaponContact|nil best Chosen candidate record
function WeaponSystem:chooseBestTarget(
    mount, candidates, origin, range, combatRole, focusTargetEntity)
    assert(mount and candidates and origin and range >= 0)

    local priorities = Config.weapons.targetPriorityByRole
    local weights = (combatRole and priorities[combatRole])
        or priorities[Enums.Weapon.CombatRole.Line]

    -- Focus override: external systems can command this mount onto a
    -- specific contact; validity and range are still enforced. Compared by
    -- id: the registry hands out a fresh Entity handle each walk, so the
    -- candidate's handle is never the one the caller holds.
    if focusTargetEntity then
        for _, candidate in ipairs(candidates) do
            if candidate.entity and candidate.entity.id == focusTargetEntity.id
                and candidate.enabled ~= false
                and candidate.position
            then
                local dx = candidate.position.x - origin.x
                local dy = candidate.position.y - origin.y
                local dz = candidate.position.z - origin.z
                if dx*dx + dy*dy + dz*dz <= range * range then
                    return candidate
                end
            end
        end
        -- Focus invalid/out of range: fall through to scoring.
    end

    -- X4-style threat scoring:
    --   threat   = base danger the contact represents (size class)
    --   killEase = damaged contacts are cheaper to finish off
    --   distance = soft falloff, tie-breaker only (not dominant)
    --   role     = mount-role vs contact-size matching multiplier
    local best, bestScore = nil, -math.huge
    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx*dx + dy*dy + dz*dz
            if distanceSquared <= range * range then
                local distance = math.max(math.sqrt(distanceSquared), 0.0001)

                -- Threat: how dangerous is this contact class?
                local threat = weights[candidate.sizeClass] or 1.0

                -- Kill ease: weakened contacts are attractive finishes.
                local killEase = 1.0
                if candidate.healthFraction ~= nil then
                    local fraction = clamp(candidate.healthFraction, 0.05, 1.0)
                    killEase = 0.75 + 0.85 * (1.0 - fraction)
                end

                -- Role match: PD guns value small prey, capital guns value
                -- big hulls; mismatched pairings are penalized.
                local roleMatch = 1.0
                if combatRole == Enums.Weapon.CombatRole.PointDefense then
                    roleMatch = candidate.sizeClass == Enums.Target.SizeClass.Small and 2.0
                        or candidate.sizeClass == Enums.Target.SizeClass.Medium and 1.0
                        or 0.35
                elseif combatRole == Enums.Weapon.CombatRole.CapitalHeavy then
                    roleMatch = candidate.sizeClass == Enums.Target.SizeClass.Capital and 2.2
                        or candidate.sizeClass == Enums.Target.SizeClass.Large and 1.6
                        or 0.5
                elseif combatRole == Enums.Weapon.CombatRole.Line
                    or combatRole == Enums.Weapon.CombatRole.Heavy
                then
                    roleMatch = candidate.sizeClass == Enums.Target.SizeClass.Capital and 1.8
                        or candidate.sizeClass == Enums.Target.SizeClass.Large and 1.6
                        or candidate.sizeClass == Enums.Target.SizeClass.Medium and 1.2
                        or 0.8
                end

                -- Distance: soft falloff so it breaks ties but doesn't
                -- dominate the threat decision.
                local distanceFactor = range / (distance + range * 0.25)

                local score = threat * killEase * roleMatch
                    * (0.6 + 0.4 * math.min(distanceFactor, 2.0))
                if score > bestScore then
                    bestScore = score
                    best = candidate
                end
            end
        end
    end
    return best
end

---Scalar-return turret aimer for hot tracking loops (zero allocations).
---@param turret TurretComponent
---@param sx number
---@param sy number
---@param sz number
---@param tx number
---@param ty number
---@param tz number
---@param dt number
---@param weapon WeaponDefinition
---@param baseRotation Quat|nil
---@param trackingConfig WeaponTrackingConfig|nil
---@return number yaw, number pitch, boolean ready
function WeaponSystem:aimTurretScalar(turret, sx, sy, sz, tx, ty, tz, dt, weapon, baseRotation, trackingConfig)
    local dx = tx - sx
    local dy = ty - sy
    local dz = tz - sz
    local adx, ady, adz = dx, dy, dz
    if baseRotation then
        -- Into the mount's axes: the base rotation's inverse (its conjugate, a unit quaternion).
        local qx = -baseRotation.x
        local qy = -baseRotation.y
        local qz = -baseRotation.z
        local qw = baseRotation.w
        local txq = 2 * (qy * dz - qz * dy)
        local tyq = 2 * (qz * dx - qx * dz)
        local tzq = 2 * (qx * dy - qy * dx)
        adx = dx + qw * txq + (qy * tzq - qz * tyq)
        ady = dy + qw * tyq + (qz * txq - qx * tzq)
        adz = dz + qw * tzq + (qx * tyq - qy * txq)
    end
    local rawDesiredYaw, rawDesiredPitch = 0, 0
    local horizontal = math.sqrt(adx * adx + adz * adz)
    if horizontal >= ROOT_EPSILON or math.abs(ady) >= ROOT_EPSILON then
        rawDesiredYaw, rawDesiredPitch = math.atan2(-adx, -adz), math.atan2(ady, horizontal)
    end
    local desiredYaw = clamp(rawDesiredYaw, turret.yawMin, turret.yawMax)
    local desiredPitch = clamp(rawDesiredPitch, turret.pitchMin, turret.pitchMax)

    turret.desiredYaw = desiredYaw
    turret.desiredPitch = desiredPitch
    local tracking = trackingConfig or weapon.tracking or EMPTY
    local step = (tracking.traverseRate or turret.traverseRate) * dt
    turret.yaw = stepAngle(turret.yaw, desiredYaw, step)
    turret.pitch = stepAngle(turret.pitch, desiredPitch, step)

    local yawError = math.abs(wrapAngle(rawDesiredYaw - turret.yaw))
    local pitchError = math.abs(rawDesiredPitch - turret.pitch)
    local aimError = math.max(yawError, pitchError)
    local withinLimits = math.abs(rawDesiredYaw - desiredYaw) <= ROOT_EPSILON
        and math.abs(rawDesiredPitch - desiredPitch) <= ROOT_EPSILON
    local ready = withinLimits and aimError <= ((tracking.aimTolerance) or 0.01)

    turret.ready = ready
    turret.aimError = aimError
    turret.withinAimLimits = withinLimits

    return turret.yaw, turret.pitch, ready
end

---@param turret TurretComponent
---@param origin Position|Vec3f
---@param target Position|Vec3f
---@param dt number
---@param weapon WeaponDefinition
---@param baseRotation Quat|nil
---@param trackingConfig WeaponTrackingConfig|nil
---@param out TurretAimResult|nil optional scratch output table reused in place
---@return TurretAimResult
function WeaponSystem:aimTurret(turret, origin, target, dt, weapon, baseRotation, trackingConfig, out)
    assert(turret and origin and target and dt >= 0 and weapon)

    local dx = target.x - origin.x
    local dy = target.y - origin.y
    local dz = target.z - origin.z
    local adx, ady, adz = dx, dy, dz
    if baseRotation then
        -- Into the mount's axes: the base rotation's inverse (its conjugate, a unit quaternion).
        local qx = -baseRotation.x
        local qy = -baseRotation.y
        local qz = -baseRotation.z
        local qw = baseRotation.w
        local tx = 2 * (qy * dz - qz * dy)
        local ty = 2 * (qz * dx - qx * dz)
        local tz = 2 * (qx * dy - qy * dx)
        adx = dx + qw * tx + (qy * tz - qz * ty)
        ady = dy + qw * ty + (qz * tx - qx * tz)
        adz = dz + qw * tz + (qx * ty - qy * tx)
    end
    local rawDesiredYaw, rawDesiredPitch = 0, 0
    local horizontal = math.sqrt(adx * adx + adz * adz)
    if horizontal >= ROOT_EPSILON or math.abs(ady) >= ROOT_EPSILON then
        rawDesiredYaw, rawDesiredPitch = math.atan2(-adx, -adz), math.atan2(ady, horizontal)
    end
    local desiredYaw = clamp(rawDesiredYaw, turret.yawMin, turret.yawMax)
    local desiredPitch = clamp(rawDesiredPitch, turret.pitchMin, turret.pitchMax)

    turret.desiredYaw = desiredYaw
    turret.desiredPitch = desiredPitch
    local tracking = trackingConfig or weapon.tracking or EMPTY
    turret.yaw = stepAngle(turret.yaw, desiredYaw, (tracking.traverseRate or turret.traverseRate) * dt)
    turret.pitch = stepAngle(turret.pitch, desiredPitch, (tracking.traverseRate or turret.traverseRate) * dt)

    local yawError = math.abs(wrapAngle(rawDesiredYaw - turret.yaw))
    local pitchError = math.abs(rawDesiredPitch - turret.pitch)
    local aimError = math.max(yawError, pitchError)
    local withinLimits = math.abs(rawDesiredYaw - desiredYaw) <= ROOT_EPSILON
        and math.abs(rawDesiredPitch - desiredPitch) <= ROOT_EPSILON
    local ready = withinLimits and aimError <= ((tracking.aimTolerance) or 0.01)

    turret.ready = ready
    turret.aimError = aimError
    turret.withinAimLimits = withinLimits

    if out then
        out.yaw = turret.yaw
        out.pitch = turret.pitch
        out.desiredYaw = desiredYaw
        out.desiredPitch = desiredPitch
        out.rawDesiredYaw = rawDesiredYaw
        out.rawDesiredPitch = rawDesiredPitch
        out.aimError = aimError
        out.withinLimits = withinLimits
        out.ready = ready
        return out
    end

    return {
        yaw = turret.yaw,
        pitch = turret.pitch,
        desiredYaw = desiredYaw,
        desiredPitch = desiredPitch,
        rawDesiredYaw = rawDesiredYaw,
        rawDesiredPitch = rawDesiredPitch,
        aimError = aimError,
        withinLimits = withinLimits,
        ready = ready,
    }
end

---@param turret TurretComponent
---@param weapon WeaponDefinition
---@return integer remaining shots after the current shot
function WeaponSystem:advanceBurst(turret, weapon)
    assert(turret and weapon, "burst advancement requires a turret and weapon")
    local burst = weapon.effect and weapon.effect.burst
    if not burst then
        turret.burstRemaining = 0
        turret.burstGap = 0
        return 0
    end

    local count = math.max(1, math.floor(burst.count or 1))
    if (turret.burstRemaining or 0) <= 0 then
        turret.burstRemaining = count - 1
    else
        turret.burstRemaining = math.max(0, turret.burstRemaining - 1)
    end
    turret.burstGap = turret.burstRemaining > 0
        and math.max(0, burst.gap or weapon.interShotGap or 0)
        or 0
    return turret.burstRemaining
end
end
