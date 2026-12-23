-- WeaponSystem submodule: Firing
-- Attached onto WeaponSystem by Modules/Constructs/Systems/WeaponSystem.lua.

---@param WeaponSystemClass WeaponSystem
---@param D WeaponSystemDeps
return function(WeaponSystemClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) WeaponSystem
    local WeaponSystem = WeaponSystemClass
    local WeaponRegistry = D.WeaponRegistry
    local PointLightEffectEntity = D.PointLightEffectEntity
    local PhysicsComponents = D.PhysicsComponents
    local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
    local ROOT_EPSILON = D.ROOT_EPSILON

local MODEL_NAME_BY_CODE = {
    [1] = "intercept",
    [2] = "closest-approach",
    [3] = "beam-direct",
}

---Materialize a WeaponFireSolution from flat buffers on demand (only when a mount actually fires).
---@param state WeaponBattery
---@param buf WeaponTrackingBuffers
---@param mountIndex integer
---@return WeaponFireSolution|nil
local function materializeSolution(state, buf, mountIndex)
    if state.materializeFireSolution then
        return state:materializeFireSolution(mountIndex)
    end
    if not buf.active or buf.hasSolution[mountIndex] == 0 then
        return nil
    end
    local targetPointLocal = nil
    if buf.hasTargetPointLocal[mountIndex] == 1 then
        targetPointLocal = Vec3f(buf.locX[mountIndex], buf.locY[mountIndex], buf.locZ[mountIndex])
    end
    local swayBasis = nil
    if buf.hasSwayBasis[mountIndex] == 1 then
        swayBasis = buf.swayBasis[mountIndex]
    end
    return {
        time = buf.solTime[mountIndex],
        position = Position(buf.aimX[mountIndex], buf.aimY[mountIndex], buf.aimZ[mountIndex]),
        aimOffset = Vec3f(buf.offX[mountIndex], buf.offY[mountIndex], buf.offZ[mountIndex]),
        aimAngles = Vec3f(buf.angX[mountIndex], buf.angY[mountIndex], 0),
        targetPoint = Position(buf.tgtX[mountIndex], buf.tgtY[mountIndex], buf.tgtZ[mountIndex]),
        targetPointLocal = targetPointLocal,
        swayPhase = buf.swayPhase[mountIndex],
        swayTime = buf.swayTime[mountIndex],
        swayBasis = swayBasis,
        confidence = buf.solConf[mountIndex],
        model = MODEL_NAME_BY_CODE[buf.modelCode[mountIndex]] or "intercept",
    }
end

---Zero-allocation flat-buffer firing pipeline for WeaponBattery states.
---@param self WeaponSystem
---@param state WeaponBattery
---@param buf WeaponTrackingBuffers
local function updateFromTrackingBuffers(self, state, buf)
    local control = state.control
    local targetBody = state.weaponTargetBody
    local turrets = state.turrets
    local mountCount = state.mountCount or (turrets and #turrets or 0)

    if not targetBody then
        self:releaseStateCapacitorReservation(state)
        control.interShotGap = 0
        if turrets then
            for i = 1, mountCount do
                local turret = turrets[i].component
                turret.burstRemaining = 0
                turret.burstGap = 0
                turret.fireSolution = nil
                turret.aimPosition = nil
                turret.inRange = false
                turret.hasLineOfSight = false
                turret.ready = false
            end
        end
        return
    end

    local dt = state.deltaTime or 0
    local triggerHeld = control.triggerHeld == true
    local bufActive = buf.active
    local bufWeapon = buf.weapon
    local bufTargetBody = buf.targetBody
    local bufHasSolution = buf.hasSolution
    local bufAimReady = buf.aimReady
    local bufSrcX, bufSrcY, bufSrcZ = buf.srcX, buf.srcY, buf.srcZ
    local bufTgtX, bufTgtY, bufTgtZ = buf.tgtX, buf.tgtY, buf.tgtZ
    local bufReady = buf.ready
    local bufFireable = buf.fireable
    local losSrc = buf.losSrc
    local losTgt = buf.losTgt
    local getResolvedWeapon = state.getResolvedWeapon

    local hasBurstPending = false
    local anyReady = false
    local fallbackTargetPos = nil
    local rangeScale = LoadoutRangePolicy.batteryRangeScale(state)

    for i = 1, mountCount do
        local mount = turrets[i]
        local turret = mount.component
        local weapon = bufWeapon[i] or (getResolvedWeapon and getResolvedWeapon(state, i)) or self:resolveWeapon(turret)
        bufWeapon[i] = weapon

        local burstGap = (turret.burstGap or 0) - dt
        turret.burstGap = burstGap > 0 and burstGap or 0
        local cooldown = (turret.cooldown or 0) - dt
        turret.cooldown = cooldown > 0 and cooldown or 0
        local shotGlow = (turret.shotGlow or 0) - dt * 4
        turret.shotGlow = shotGlow > 0 and shotGlow or 0

        local hasSol = bufActive and bufHasSolution[i] == 1
        ---@type number, number, number
        local sx, sy, sz
        ---@type number, number, number
        local tx, ty, tz
        if bufActive then
            sx, sy, sz = bufSrcX[i], bufSrcY[i], bufSrcZ[i]
            tx, ty, tz = bufTgtX[i], bufTgtY[i], bufTgtZ[i]
        else
            local sp = mount.body:getPos()
            sx, sy, sz = sp.x, sp.y, sp.z
            if not fallbackTargetPos then
                fallbackTargetPos = targetBody:getPos()
            end
            tx, ty, tz = fallbackTargetPos.x, fallbackTargetPos.y, fallbackTargetPos.z
        end

        local dx = sx - tx
        local dy = sy - ty
        local dz = sz - tz
        local weaponRange = weapon.range * rangeScale
        local inRange = (dx * dx + dy * dy + dz * dz) <= weaponRange * weaponRange
        local aimReady = bufActive and bufAimReady[i] == 1
        turret.inRange = inRange
        turret.ready = aimReady

        local burstRemaining = turret.burstRemaining or 0
        if burstRemaining > 0 then
            hasBurstPending = true
        end
        local burstReady = burstRemaining > 0 and turret.burstGap <= 0
        local canFire = not turret.groupDisabled
            and not turret.silenced
            and hasSol
            and inRange
            and aimReady
            and (turret.cooldown <= 0 or burstReady)
            and (burstRemaining == 0 or turret.burstGap <= 0)
            and (triggerHeld or burstRemaining > 0)

        local hasSight = nil
        if canFire then
            losSrc.x, losSrc.y, losSrc.z = sx, sy, sz
            losTgt.x, losTgt.y, losTgt.z = tx, ty, tz
            local mountTargetBody = bufTargetBody[i] or targetBody
            hasSight = self:hasLineOfSight(
                state.world,
                mount.body,
                mountTargetBody,
                losSrc,
                losTgt,
                state.losObstacles)
        end
        turret.hasLineOfSight = hasSight
        if canFire and hasSight == true then
            bufReady[i] = 1
            anyReady = true
        else
            bufReady[i] = 0
        end
    end

    if not triggerHeld and not hasBurstPending then
        self:releaseStateCapacitorReservation(state)
        return
    end

    if not anyReady then
        if control.interShotGap <= 0 and state.weaponCapacitorRequestId then
            self:releaseStateCapacitorReservation(state)
        end
        return
    end

    -- Trigger released with bursts still going: only mounts with active bursts may fire.
    local anyFireable = false
    for i = 1, mountCount do
        if bufReady[i] == 1 and (triggerHeld or (turrets[i].component.burstRemaining or 0) > 0) then
            bufFireable[i] = 1
            anyFireable = true
        else
            bufFireable[i] = 0
        end
    end
    if not anyFireable then
        if control.interShotGap <= 0 and state.weaponCapacitorRequestId then
            self:releaseStateCapacitorReservation(state)
        end
        return
    end

    local pdRole = Enums.Weapon.CombatRole.PointDefense
    local pdIndices = buf.pdShotIndices
    local pdCount = 0
    for i = 1, mountCount do
        local weapon = bufWeapon[i]
        if bufFireable[i] == 1
            and weapon
            and weapon.combatRole == pdRole
            and (turrets[i].component.cooldown or 0) <= 0
            and bufHasSolution[i] == 1
        then
            pdCount = pdCount + 1
            pdIndices[pdCount] = i
        end
    end

    local weaponByMount = buf.weaponByMount
    if pdCount > 0 then
        local pdPlan = buf.pdPlan
        local pdShots = pdPlan.shots
        for k = 1, pdCount do
            local idx = pdIndices[k]
            local mountId = turrets[idx].mountId
            pdShots[k] = mountId
            weaponByMount[mountId] = bufWeapon[idx]
        end
        for k = #pdShots, pdCount + 1, -1 do
            pdShots[k] = nil
        end
        pdPlan.nextIndex = control.sequenceIndex
        if self:fundStateFirePlan(state, Enums.Weapon.FireMode.Volley, pdPlan, weaponByMount) then
            for k = 1, pdCount do
                local idx = pdIndices[k]
                local mount = turrets[idx]
                local weapon = bufWeapon[idx]
                local solution = materializeSolution(state, buf, idx)
                if mount and solution then
                    mount.component.fireSolution = solution
                    control.shotSerial = control.shotSerial + 1
                    self:spawnFiringLight(state, mount, weapon, control.shotSerial, idx)
                    mount.component.cooldown = weapon.cooldown
                    mount.component.shotGlow = 1
                    state:spawnProjectile(mount, solution, weapon, control.shotSerial)
                    bufFireable[idx] = 0
                end
            end
        end
    end

    if control.interShotGap > 0 then
        return
    end

    local planIndices = buf.planShotIndices
    local planCount = 0
    local nextIndex = control.sequenceIndex or 1
    local fireModes = Enums.Weapon.FireMode
    local mode = control.mode

    if mode == fireModes.Volley then
        for i = 1, mountCount do
            if bufFireable[i] == 1 then
                planCount = planCount + 1
                planIndices[planCount] = i
            end
        end
    else
        local order = control.sequence or state.mountIds
        local orderCount = order and #order or 0
        if orderCount > 0 then
            local mountIndexById = state.mountIndexById
            local startIdx = ((nextIndex - 1) % orderCount) + 1
            for offset = 0, orderCount - 1 do
                local candidateIndex = ((startIdx + offset - 1) % orderCount) + 1
                local mountId = order[candidateIndex]
                local idx = mountIndexById and mountIndexById[mountId]
                if not idx then
                    for m = 1, mountCount do
                        if turrets[m].mountId == mountId then
                            idx = m
                            break
                        end
                    end
                end
                if idx and bufFireable[idx] == 1 then
                    planCount = 1
                    planIndices[1] = idx
                    nextIndex = (candidateIndex % orderCount) + 1
                    break
                end
            end
        end
    end

    if planCount == 0 then
        if state.weaponCapacitorRequestId then
            self:releaseStateCapacitorReservation(state)
        end
        return
    end

    local firePlan = buf.firePlan
    local planShots = firePlan.shots
    for k = 1, planCount do
        local idx = planIndices[k]
        local mountId = turrets[idx].mountId
        planShots[k] = mountId
        weaponByMount[mountId] = bufWeapon[idx]
    end
    for k = #planShots, planCount + 1, -1 do
        planShots[k] = nil
    end
    firePlan.nextIndex = nextIndex
    firePlan.startIndex = control.sequenceIndex or 1

    if not self:fundStateFirePlan(state, mode, firePlan, weaponByMount) then
        return
    end

    local beamKind = Enums.Weapon.Effect.Beam
    local projKind = Enums.Weapon.Effect.Projectile
    for k = 1, planCount do
        local idx = planIndices[k]
        local mount = turrets[idx]
        local weapon = bufWeapon[idx]
        local solution = materializeSolution(state, buf, idx)
        if mount and solution then
            mount.component.fireSolution = solution
            control.shotSerial = control.shotSerial + 1
            self:spawnFiringLight(state, mount, weapon, control.shotSerial, idx)
            mount.component.cooldown = weapon.cooldown
            mount.component.shotGlow = 1
            if weapon.effect.kind == beamKind then
                state:spawnBeam(mount, solution, weapon, control.shotSerial)
            elseif weapon.effect.kind == projKind then
                state:spawnProjectile(mount, solution, weapon, control.shotSerial)
            else
                error("unsupported weapon effect kind: " .. tostring(weapon.effect.kind))
            end
            self:advanceBurst(mount.component, weapon)
        end
    end

    control.sequenceIndex = nextIndex
    control.interShotGap = bufWeapon[planIndices[1]].interShotGap
    local lastShotOrder = state.lastShotOrder
    if not lastShotOrder then
        lastShotOrder = {}
        state.lastShotOrder = lastShotOrder
    end
    for k = 1, planCount do
        lastShotOrder[k] = planShots[k]
    end
    for k = #lastShotOrder, planCount + 1, -1 do
        lastShotOrder[k] = nil
    end
end

---Turn the mounts' aims (WeaponTrackingSystem) into fire: line of sight, readiness, the fire plan.
---@param state WeaponBattery
function WeaponSystem:updateFromTracking(state)
    local buf = assert(state.trackingBuffers, "WeaponBattery.trackingBuffers is required")
    updateFromTrackingBuffers(self, state, buf)
end

---@param state WeaponBattery
---@param mount WeaponMount
---@param weapon WeaponDefinition
---@param shotSerial integer
---@param mountIndex integer|nil
---@return Entity|nil
function WeaponSystem:spawnFiringLight(state, mount, weapon, shotSerial, mountIndex)
    local presentation = WeaponRegistry:getPresentation(weapon)
    local firingLight = presentation and presentation.firingLight
    if not presentation or not firingLight or not mount or not mount.body then
        return nil
    end

    local origin = mount.body:getPos()
    ---@type Vec3f|nil
    local direction
    local buf = state.trackingBuffers
    if mountIndex and buf and buf.active and buf.hasSolution[mountIndex] == 1 then
        local dx = buf.aimX[mountIndex] - origin.x
        local dy = buf.aimY[mountIndex] - origin.y
        local dz = buf.aimZ[mountIndex] - origin.z
        local length = math.sqrt(dx * dx + dy * dy + dz * dz)
        if length > ROOT_EPSILON then
            direction = Vec3f(dx / length, dy / length, dz / length)
        end
    else
        local aimPosition = mount.component and mount.component.aimPosition
        if aimPosition then
            local dx = aimPosition.x - origin.x
            local dy = aimPosition.y - origin.y
            local dz = aimPosition.z - origin.z
            local length = math.sqrt(dx * dx + dy * dy + dz * dz)
            if length > ROOT_EPSILON then
                direction = Vec3f(dx / length, dy / length, dz / length)
            end
        end
    end
    if not direction and mount.entity then
        local rigidBodyComponent = mount.entity:get(PhysicsComponents.RigidBody)
        if rigidBodyComponent then
            direction = rigidBodyComponent:getForward()
        end
    end

    local muzzleOffset = math.max(0, firingLight.muzzleOffset or 0)
    local position = Position(origin.x, origin.y, origin.z)
    if direction then
        position = Position(
            origin.x + direction.x * muzzleOffset,
            origin.y + direction.y * muzzleOffset,
            origin.z + direction.z * muzzleOffset)
    end

    local entity = PointLightEffectEntity(shotSerial, {
        kind = "weapon_firing",
        position = position,
        pointLight = {
            color = firingLight.color or presentation.lightColor,
            radius = firingLight.radius,
            intensity = firingLight.intensity,
        },
        duration = firingLight.duration,
        fadeOutDuration = firingLight.fadeOutDuration,
    })
    state.lightEffects = state.lightEffects or {}
    table.insert(state.lightEffects, entity)
    return entity
end

---@param state WeaponBattery
---@param dt number
function WeaponSystem:update(state, dt)
    local control = state.control
    if not control then
        return
    end

    control.interShotGap = math.max(0, (control.interShotGap or 0) - dt)
    if state.weaponCapacitor then
        self:rechargeCapacitors(state.weaponCapacitor, dt)
    end

    state.deltaTime = dt
    self:updateFromTracking(state)
end
end
