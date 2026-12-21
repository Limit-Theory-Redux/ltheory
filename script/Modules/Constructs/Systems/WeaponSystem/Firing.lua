-- WeaponSystem submodule: Firing
-- Attached onto WeaponSystem by Modules/Constructs/Systems/WeaponSystem.lua.

---@param WeaponSystemClass WeaponSystem
---@param D WeaponSystemDeps
return function(WeaponSystemClass, D)
    -- Declared here so the methods below extend the class
    ---@class WeaponSystem
    local WeaponSystem = WeaponSystemClass
    local WeaponRegistry = D.WeaponRegistry
    local PointLightEffectEntity = D.PointLightEffectEntity
    local PhysicsComponents = D.PhysicsComponents
    local ROOT_EPSILON = D.ROOT_EPSILON
    local EMPTY = {}

---Turn the mounts' aims (WeaponTrackingSystem) into fire: line of sight, readiness, the fire plan.
---@param state WeaponBattery
function WeaponSystem:updateFromTracking(state)
    local control = state.control
    local targetBody = state.weaponTargetBody
    local turrets = state.turrets or EMPTY
    local turretCount = #turrets

    if not targetBody then
        self:releaseStateCapacitorReservation(state)
        control.interShotGap = 0
        for i = 1, turretCount do
            local turret = turrets[i].component
            turret.burstRemaining = 0
            turret.burstGap = 0
            turret.fireSolution = nil
            turret.aimPosition = nil
            turret.inRange = false
            turret.hasLineOfSight = false
            turret.ready = false
        end
        return
    end

    local trackingByMount = state.trackingByMount or EMPTY
    local readyByMount = state._readyByMountScratch
    if not readyByMount then
        readyByMount = {}
        state._readyByMountScratch = readyByMount
    end
    local weaponByMount = state._weaponByMountScratch
    if not weaponByMount then
        weaponByMount = {}
        state._weaponByMountScratch = weaponByMount
    end

    local deltaTime = state.deltaTime or 0
    for i = 1, turretCount do
        local mount = turrets[i]
        local mountId = mount.mountId
        local turret = mount.component
        local tracking = trackingByMount[mountId] or EMPTY
        local weapon = tracking.weapon or self:resolveWeapon(turret)
        assert(weapon, "unregistered weapon: " .. tostring(turret.weaponId))
        weaponByMount[mountId] = weapon
        turret.burstGap = math.max(0, (turret.burstGap or 0) - deltaTime)
        turret.cooldown = math.max(0, (turret.cooldown or 0) - deltaTime)
        turret.shotGlow = math.max(0, (turret.shotGlow or 0) - deltaTime * 4)

        local solution = tracking.solution
        local aimPosition = tracking.aimPosition or targetBody:getPos()
        local targetPoint = tracking.targetPoint or targetBody:getPos()
        local sourcePosition = tracking.sourcePosition or mount.body:getPos()
        local aim = tracking.aim
        local dx = sourcePosition.x - targetPoint.x
        local dy = sourcePosition.y - targetPoint.y
        local dz = sourcePosition.z - targetPoint.z
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        local inRange = distance <= weapon.range
        turret.fireSolution = solution
        turret.aimPosition = aimPosition
        turret.inRange = inRange
        turret.ready = aim ~= nil and aim.ready == true
        local burstRemaining = turret.burstRemaining or 0
        local burstReady = burstRemaining > 0
            and (turret.burstGap or 0) <= 0
        local canFire = not turret.groupDisabled
            and solution ~= nil
            and inRange
            and turret.ready
            and (turret.cooldown <= 0 or burstReady)
            and (burstRemaining == 0 or (turret.burstGap or 0) <= 0)
            and (control.triggerHeld == true or burstRemaining > 0)
        local hasSight = nil
        if canFire then
            -- LOS validates against THIS mount's engaged contact; role
            -- groups engaging different contacts don't block each other.
            local mountTargetBody = tracking.targetBody or targetBody
            hasSight = self:hasLineOfSight(
                state.world,
                mount.body,
                mountTargetBody,
                sourcePosition,
                targetPoint,
                state.losObstacles)
        end
        turret.hasLineOfSight = hasSight
        readyByMount[mountId] = canFire and hasSight == true
    end

    local hasBurstPending = false
    for i = 1, turretCount do
        if (turrets[i].component.burstRemaining or 0) > 0 then
            hasBurstPending = true
            break
        end
    end
    if not control.triggerHeld and not hasBurstPending then
        self:releaseStateCapacitorReservation(state)
        return
    end

    -- Trigger released with bursts still going: those bursts finish, nothing
    -- new starts (otherwise every new burst shot keeps the battery firing).
    local fireable = readyByMount
    if not control.triggerHeld then
        fireable = state._fireableScratch
        if not fireable then
            fireable = {}
            state._fireableScratch = fireable
        end
        for i = 1, turretCount do
            local mount = turrets[i]
            local mountId = mount.mountId
            fireable[mountId] = readyByMount[mountId] == true
                and (mount.component.burstRemaining or 0) > 0
        end
    end

    -- Point-defense mounts bypass the shared battery cadence: each fires on
    -- its own cooldown as long as it holds a solution, so PD coverage is a
    -- continuous stream instead of one round-robin slot among all mounts.
    local pdShots = state._pdShotsScratch
    if not pdShots then
        pdShots = {}
        state._pdShotsScratch = pdShots
    else
        for i = #pdShots, 1, -1 do
            pdShots[i] = nil
        end
    end
    local pdRole = Enums.Weapon.CombatRole.PointDefense
    for i = 1, turretCount do
        local mount = turrets[i]
        local mountId = mount.mountId
        local weapon = weaponByMount[mountId]
        if weapon and weapon.combatRole == pdRole
            and fireable[mountId]
            and (mount.component.cooldown or 0) <= 0
            and mount.component.fireSolution
        then
            pdShots[#pdShots + 1] = mountId
        end
    end
    if #pdShots > 0 then
        local pdPlan = state._pdPlanScratch
        if not pdPlan then
            pdPlan = { shots = pdShots, nextIndex = control.sequenceIndex, startIndex = control.sequenceIndex }
            state._pdPlanScratch = pdPlan
        else
            pdPlan.shots = pdShots
            pdPlan.nextIndex = control.sequenceIndex
            pdPlan.startIndex = control.sequenceIndex
        end
        if self:fundStateFirePlan(state, Enums.Weapon.FireMode.Volley, pdPlan, weaponByMount) then
            for i = 1, #pdShots do
                local mountId = pdShots[i]
                local mount = state.turretsById[mountId]
                local weapon = weaponByMount[mountId]
                if mount and mount.component.fireSolution then
                    control.shotSerial = control.shotSerial + 1
                    self:spawnFiringLight(state, mount, weapon, control.shotSerial)
                    mount.component.cooldown = weapon.cooldown
                    mount.component.shotGlow = 1
                    state:spawnProjectile(mount, mount.component.fireSolution, weapon, control.shotSerial)
                    -- Exclude this mount from the shared battery plan so it cannot
                    -- be fired twice in one update.
                    fireable[mountId] = nil
                end
            end
        end
    end

    if control.interShotGap > 0 then
        return
    end

    local order = control.mode == Enums.Weapon.FireMode.Sequence and control.sequence or state.mountIds
    local firePlanScratch = state._firePlanScratch
    if not firePlanScratch then
        firePlanScratch = { shots = {}, nextIndex = 1, startIndex = 1 }
        state._firePlanScratch = firePlanScratch
    end
    local plan = self:planFire(control.mode, order, fireable, control.sequenceIndex, firePlanScratch)
    if not self:fundStateFirePlan(state, control.mode, plan, weaponByMount) then
        return
    end
    local shotCount = #plan.shots
    if shotCount == 0 then
        return
    end

    for i = 1, shotCount do
        local mountId = plan.shots[i]
        local mount = state.turretsById[mountId]
        local weapon = weaponByMount[mountId]
        if mount and mount.component.fireSolution then
            control.shotSerial = control.shotSerial + 1
            self:spawnFiringLight(state, mount, weapon, control.shotSerial)
            mount.component.cooldown = weapon.cooldown
            mount.component.shotGlow = 1
            if weapon.effect.kind == Enums.Weapon.Effect.Beam then
                state:spawnBeam(mount, mount.component.fireSolution, weapon, control.shotSerial)
            elseif weapon.effect.kind == Enums.Weapon.Effect.Projectile then
                state:spawnProjectile(mount, mount.component.fireSolution, weapon, control.shotSerial)
            else
                error("unsupported weapon effect kind: " .. tostring(weapon.effect.kind))
            end
            self:advanceBurst(mount.component, weapon)
        end
    end

    control.sequenceIndex = plan.nextIndex
    control.interShotGap = weaponByMount[plan.shots[1]].interShotGap
    local lastShotOrder = state.lastShotOrder
    if not lastShotOrder then
        lastShotOrder = {}
        state.lastShotOrder = lastShotOrder
    end
    for i = 1, shotCount do
        lastShotOrder[i] = plan.shots[i]
    end
    for i = #lastShotOrder, shotCount + 1, -1 do
        lastShotOrder[i] = nil
    end
end

---@param state WeaponBattery
---@param mount WeaponMount
---@param weapon WeaponDefinition
---@param shotSerial integer
---@return Entity|nil
function WeaponSystem:spawnFiringLight(state, mount, weapon, shotSerial)
    local presentation = WeaponRegistry:getPresentation(weapon)
    local firingLight = presentation and presentation.firingLight
    if not presentation or not firingLight or not mount or not mount.body then
        return nil
    end

    local origin = mount.body:getPos()
    ---@type Vec3f|nil
    local direction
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
    if not direction and mount.entity then
        local rigidBodyComponent = mount.entity:get(PhysicsComponents.RigidBody)
        if rigidBodyComponent then
            direction = rigidBodyComponent:getForward() --[[@as Vec3f|nil]]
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
