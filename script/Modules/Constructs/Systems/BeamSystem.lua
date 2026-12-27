---Beam lifecycle: endpoint validation, damage ticks, duration/cleanup.
---
---Runs after ProjectileSystem in the tick order owned by the host state's
---Sim handler (see AIWeaponSystem.lua header).
local CoreComponents = require("Modules.Core.Components")
local FieldMark = require("Shared.Helpers.FieldMark")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local TimedRayCheck = require("Shared.Helpers.TimedRayCheck")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local CombatEvents = require("Shared.Helpers.CombatEvents")
local DamageChain = require("Shared.Helpers.DamageChain")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local SizeDamage = require("Shared.Combat.SizeDamage")
local GunSize = require("Shared.Helpers.GunSize")
local ffi = require("ffi")

local NULL_RIGID_BODY = ffi.cast("RigidBody*", nil)
local TICK_EPSILON = 1e-9
local clearTable = require("table.clear")

local EMPTY = {}

-- Values a call works with and nobody keeps.
local scratchSource, scratchCenter = Position(), Position()
local scratchLocal, scratchTurned, scratchRot = Vec3f(), Vec3f(), Quat()
-- The contacts a battery's beams destroyed in the step under way, and the same in order.
local destroyedTargets, destroyedTargetOrder = {}, {}

-- The shields' system, looked up at the first beam (not while the modules load).
local ShieldSystem = nil

---A beam's own position by the name `key`, written to each step instead of making a new one.
---@param beam table The beam's record, or its component
---@param key string
---@return Position
local function ownPosition(beam, key)
    local position = beam[key]
    if not position then
        position = Position()
        beam[key] = position
    end
    return position
end

---A position of its own, for what outlives the step.
---@param p Position|Vec3f|nil
---@return Position|nil
local function copyOf(p)
    return p and Position(p.x, p.y, p.z) or nil
end

---@class BeamSystem
---@overload fun(): BeamSystem
local BeamSystem = Class("BeamSystem", function() end)

---@param entity Entity|nil
---@return RigidBody|nil
local function getRigidBody(entity)
    if not entity or not entity.get then
        return nil
    end
    local bodyComponent = entity:get(PhysicsComponents.RigidBody)
    return bodyComponent and bodyComponent:getRigidBody()
end

---@param entity Entity|nil
---@return Vec3f|nil
local function getEntityPosition(entity)
    local body = getRigidBody(entity)
    if body and body.getPos then
        return body:getPos()
    end
    if not entity or not entity.get then
        return nil
    end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform.getPos and transform:getPos() or nil
end

---@param beam table
---@param component BeamComponent
---@param sourcePosition Vec3f|nil
---@param targetPoint Vec3f|nil
---@param hitPosition Vec3f|nil
local function updateBeamLightTransform(beam, component, sourcePosition, targetPoint, hitPosition)
    local entity = beam and beam.entity
    if not entity or (entity.isValid and not entity:isValid()) then
        return
    end
    local transform = entity:get(PhysicsComponents.Transform)
    local pointLight = entity:get(RenderingComponents.PointLight)
    local endpoint = hitPosition or targetPoint
    if not endpoint then
        return
    end

    local visual = component:getVisual() or EMPTY
    local radius = math.max(0, visual.lightRadius or 0)
    local standoff = radius > 0
        and math.max(0.01, math.min(radius * 0.25, 0.12))
        or 0.12
    local dx = (sourcePosition and sourcePosition.x or endpoint.x) - endpoint.x
    local dy = (sourcePosition and sourcePosition.y or endpoint.y) - endpoint.y
    local dz = (sourcePosition and sourcePosition.z or endpoint.z) - endpoint.z
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if transform then
        -- (The transform keeps the position it is given: the beam's own.)
        local k = length > 1e-6 and standoff / length or 0
        local at = ownPosition(beam, "lightAt")
        at.x, at.y, at.z = endpoint.x + dx * k, endpoint.y + dy * k, endpoint.z + dz * k
        transform:setPos(at)
    end
    if not pointLight then
        return
    end

    -- The visible beam already supplies the lengthwise additive treatment. Keep
    -- deferred point lighting at the actual impact endpoint only; a synthetic
    -- source or midpoint light reads as an unrelated floating bulb and does
    -- not reliably illuminate a hull.
    pointLight:setSources(nil)
end

---@param component BeamComponent
---@return Vec3f|nil base target point
local function updateTargetPoint(component)
    local targetPointLocal = component:getTargetPointLocal()
    local target = component:getTarget()
    local baseTargetPoint = component.getBaseTargetPoint
        and component:getBaseTargetPoint()
        or component:getTargetPoint()
    if not targetPointLocal or not target
        or (target.isValid and not target:isValid())
    then
        return baseTargetPoint
    end

    local targetBodyComponent = target:get(PhysicsComponents.RigidBody)
    local targetBody = targetBodyComponent and targetBodyComponent:getRigidBody()
    if not targetBody then
        return baseTargetPoint
    end

    local scale = targetBody.getScale and targetBody:getScale() or 1
    local localPosition = scratchLocal
    localPosition.x, localPosition.y, localPosition.z = targetPointLocal.x * scale, targetPointLocal.y * scale,
        targetPointLocal.z * scale
    local rotated = targetBody:getRot(scratchRot):mulV(localPosition, scratchTurned)
    local center = targetBody:getPos(scratchCenter)
    local targetPoint = ownPosition(component, "ownBase")
    targetPoint.x, targetPoint.y, targetPoint.z = center.x + rotated.x, center.y + rotated.y, center.z + rotated.z
    component.baseTargetPoint = targetPoint
    return targetPoint
end

---@param component BeamComponent
---@param duration number
---@return number damageDuration
local function getDamageDuration(component, duration)
    local effect = component:getEffect()
    local tickInterval = effect and effect.tickInterval or 0
    if not tickInterval or tickInterval <= 0 then
        return duration
    end

    local nextTick = component.nextTick
    if not nextTick or nextTick <= 0 then
        nextTick = tickInterval
    end

    if duration ~= duration or duration == math.huge or tickInterval < TICK_EPSILON then
        Log.Warn("BeamSystem: no damage ticks for a duration of %s at a tick interval of %s", tostring(duration),
            tostring(tickInterval))
        return 0
    end
    local remaining = duration
    local damageDuration = 0
    while remaining > TICK_EPSILON do
        local step = math.min(remaining, nextTick)
        remaining = remaining - step
        nextTick = nextTick - step
        if nextTick <= TICK_EPSILON then
            damageDuration = damageDuration + tickInterval
            nextTick = tickInterval
        end
    end

    local beamEnds = component.remainingDuration <= duration + TICK_EPSILON
    if beamEnds and nextTick < tickInterval - TICK_EPSILON then
        -- The part of the tick that has passed.
        damageDuration = damageDuration + (tickInterval - nextTick)
        nextTick = tickInterval
    end

    component.nextTick = nextTick
    return damageDuration
end

---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@return Vec3f
function BeamSystem:computeSwayedTargetPoint(sourcePosition, targetPosition, effect, time, phase)
    return BeamAimHelper.computeEndpoint(
        sourcePosition,
        targetPosition,
        effect,
        time,
        phase,
        Vec3f())
end

---@param world Physics
---@param sourceBody RigidBody
---@param targetBody RigidBody
---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@return boolean, string, Vec3f|nil
---@param ignoreBody RigidBody|nil A body the beam passes through (a small ship's own hull); the
---source's own body when nil
function BeamSystem:validateHit(world, sourceBody, targetBody, sourcePosition, targetPosition, ignoreBody)
    assert(world and sourceBody and targetBody and sourcePosition and targetPosition)
    local hit = RaycastHelper:castSegment(
        world,
        sourcePosition,
        targetPosition,
        RaycastHelper.passing(ignoreBody or sourceBody))
    local hitBody = hit and hit.body
    if hitBody == nil or hitBody == NULL_RIGID_BODY then
        return false, "none", hit and hit.position
    end
    if hitBody == targetBody then
        return true, "target", hit.position
    end
    return false, "blocked", hit.position
end

---@param state table
---@param sourceBody RigidBody|nil
---@param targetBody RigidBody|nil
---@param sourcePosition Vec3f|nil
---@param targetPoint Vec3f|nil
---@return boolean, string, Vec3f|nil
local function validateBeam(state, sourceBody, targetBody, sourcePosition, targetPoint)
    if not state.world then
        -- Isolated component tests do not have a physics world. The live
        -- testbed always supplies one and therefore takes the fail-closed path.
        return true, "unvalidated", nil
    end
    if not sourceBody or not targetBody or not sourcePosition or not targetPoint then
        return false, "missing_context", nil
    end
    if FieldMark.is(targetBody) then
        -- A missile in flight is in no physics world: the beam strikes it when nothing stands between.
        local hit = RaycastHelper:castSegment(state.world, sourcePosition, targetPoint,
            RaycastHelper.passing(state.losIgnoreBody or sourceBody))
        local hitBody = hit and hit.body
        if hitBody == nil or hitBody == NULL_RIGID_BODY then return true, "target", targetPoint end
        return false, "blocked", hit.position
    end
    return BeamSystem:validateHit(
        state.world,
        sourceBody,
        targetBody,
        sourcePosition,
        targetPoint,
        state.losIgnoreBody)
end

-- How long a beam's hit check is taken as known (seconds of the beam's own time): a ray a step for
-- every beam was a large share of a battle. The hit point is not kept: it follows the target.
local VALIDATE_PERIOD_S = 0.1

---Where a beam strikes its target's hull: where its last ray check met it, carried along with the target.
---@param beam table
---@param targetBody RigidBody|nil
---@param met Position|nil Where a new ray check met the hull
---@return Position|nil
local function struckPoint(beam, targetBody, met)
    if not targetBody then return met end
    local c = targetBody:getPos()
    if met then beam.struck = { x = met.x - c.x, y = met.y - c.y, z = met.z - c.z } end
    local o = beam.struck
    return o and Position(c.x + o.x, c.y + o.y, c.z + o.z)
end

---Counts what a beam did, and reports who hit whom (`DamageEvents`) once a damage tick: all it did since the
---last report.
---@param beam table
---@param targetHealth HealthComponent
---@param damage number
---@param absorbed number The shield's part of it
---@param seconds number The beam's time it took
---@return number|nil reported What it told of; nil when it didn't
local function reportDamage(beam, targetHealth, damage, absorbed, seconds)
    local component = beam.component
    beam.unreported = (beam.unreported or 0) + damage
    beam.unreportedShield = (beam.unreportedShield or 0) + absorbed
    beam.reportIn = (beam.reportIn or 0) - seconds
    if beam.reportIn > 0 and not targetHealth:isDestroyed() then return nil end
    local reported = beam.unreported
    DamageEvents:report(targetHealth:getEntityId(), component:getSource(), reported, beam.unreportedShield)
    beam.unreported, beam.unreportedShield = 0, 0
    beam.reportIn = component.effect and component.effect.tickInterval or 0.25
    return reported
end

---A free beam's line this step (one fired at nothing, `beam.free`): from its mount along where the
---mount points (`beam.freeDirLocal`, in the mount's frame) for its reach, up to the first Targetable
---contact it crosses (`ProjectileSystem`'s contacts, its own ship left out). Returns its end, and the
---contact it strikes and where, if any.
---@param beam table
---@return Position|nil endpoint, table|nil contact, Position|nil hitPosition
local function freeBeamLine(beam)
    local body = beam.sourceBody
    if not body or not body.getPos then return nil end
    local source = body:getPos()
    local dir = body:getRot():mulV(beam.freeDirLocal)
    local reach = beam.freeReach
    local finish = Position(source.x + dir.x * reach, source.y + dir.y * reach, source.z + dir.z * reach)
    local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
    local contacts = ProjectileSystem.contacts or ProjectileSystem:refreshContacts()
    local best, bestT
    for _, contact in ipairs(contacts) do
        if contact.entity ~= beam.sourceShip and contact.radius > 0
            and (not contact.health or not contact.health:isDestroyed()) then
            local cx, cy, cz = contact.x - source.x, contact.y - source.y, contact.z - source.z
            local along = cx * dir.x + cy * dir.y + cz * dir.z
            if along > 0 and along < reach + contact.radius then
                local qx, qy, qz = dir.x * along - cx, dir.y * along - cy, dir.z * along - cz
                if qx * qx + qy * qy + qz * qz <= contact.radius * contact.radius then
                    local hit = ProjectileSystem:segmentSphereHit(source, finish, contact.position, contact.radius)
                    if hit and (not bestT or hit.t < bestT) then
                        best, bestT = { contact = contact, hit = hit }, hit.t
                    end
                end
            end
        end
    end
    if best then return best.hit.position, best.contact, best.hit.position end
    return finish
end

---@param state table
---@param dt number
function BeamSystem:update(state, dt)
    if #state.beams == 0 then return end
    ShieldSystem = ShieldSystem or require("Modules.Constructs.Systems.ShieldSystem")
    clearTable(destroyedTargets)
    clearTable(destroyedTargetOrder)
    for index = #state.beams, 1, -1 do
        local beam = state.beams[index]
        local component = beam.component
        local duration = math.min(dt, math.max(0, component.remainingDuration))
        if beam.free then
            self:updateFreeBeam(state, beam, index, dt, duration)
            goto continue
        end
        local baseTargetPoint = updateTargetPoint(component)
        local target = component:getTarget()
        local targetHealth = target and target:get(CoreComponents.Health)
        local targetBodyComponent = target and target:get(PhysicsComponents.RigidBody)
        local targetBody = beam.targetBody
            or (targetBodyComponent and targetBodyComponent:getRigidBody())
        if beam.targetBody then
            -- A missile in flight (`FieldMark`): the beam stays on its centre as it flies.
            baseTargetPoint = targetBody:getPos(ownPosition(component, "ownBase"))
            component.baseTargetPoint = baseTargetPoint
        elseif not baseTargetPoint and targetBody and targetBody.getPos then
            baseTargetPoint = targetBody:getPos(ownPosition(component, "ownBase"))
            component.baseTargetPoint = baseTargetPoint
        end

        local sourceBody = beam.sourceBody or getRigidBody(component:getSource())
        local sourcePosition = beam.sourcePosition
            or (sourceBody and sourceBody.getPos and sourceBody:getPos(scratchSource))
            or getEntityPosition(component:getSource())
        local swayTime = component.swayTime or 0
        local targetPoint = baseTargetPoint
        if sourcePosition and baseTargetPoint then
            local swayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                baseTargetPoint,
                component.swayBasis,
                component.swayBasis)
            targetPoint = BeamAimHelper.computeEndpoint(
                sourcePosition,
                baseTargetPoint,
                component:getEffect(),
                swayTime,
                component.swayPhase or 0,
                component.aimAngles,
                swayBasis,
                ownPosition(component, "ownEnd"))
            component.swayBasis = swayBasis
        end
        component.swayTime = swayTime + duration
        component.targetPoint = targetPoint
        beam.baseTargetPoint = baseTargetPoint
        beam.targetPoint = targetPoint

        -- Damage validation raycasts to the TRUE hull point; sway only
        -- offsets the visual endpoint so beams don't "miss" a target they
        -- are locked onto.
        beam.validation = beam.validation or TimedRayCheck(VALIDATE_PERIOD_S)
        local fresh, hitValidated, hitReason, hitPosition = beam.validation:get(targetBody, swayTime, validateBeam,
            state, sourceBody, targetBody, sourcePosition, baseTargetPoint or targetPoint)
        local struckAt = struckPoint(beam, targetBody, fresh and hitPosition or nil)
        -- A kept hit follows the target: it strikes where the beam points now.
        if not fresh and hitValidated then hitPosition = baseTargetPoint or targetPoint end
        -- A shield up stops the beam at its bubble: the beam ends there, and strikes there.
        local onShield = nil
        if hitValidated and target then
            onShield = ShieldSystem:surface(target.id, sourcePosition,
                hitPosition or baseTargetPoint or targetPoint, sourcePosition)
            if onShield then
                hitPosition = onShield
                component.targetPoint = onShield
                beam.targetPoint = onShield
            end
        end
        component.hitValidated = hitValidated
        component.hitReason = hitReason
        beam.hitValidated = hitValidated
        beam.hitReason = hitReason
        beam.hitPosition = hitPosition
        updateBeamLightTransform(beam, component, sourcePosition, targetPoint, hitPosition)
        local damageDuration = getDamageDuration(component, duration)

        if targetHealth and not targetHealth:isDestroyed()
            and damageDuration > 0 and hitValidated
        then
            -- Only a shield the beam crossed takes its share.
            local rawDamage = component.damagePerSecond * damageDuration
                * SizeDamage.shareOn(beam.mountRole, target)
            local absorbed = DamageChain.deal(target, rawDamage, not onShield, nil, nil, struckAt)
            reportDamage(beam, targetHealth, rawDamage, absorbed, damageDuration)
            -- Impact flash keyed by shield vs hull, from the beam def.
            local tickInterval = component.effect and component.effect.tickInterval
            if tickInterval and damageDuration >= tickInterval then
                self:spawnImpactEffect(state, component.effect,
                    hitPosition or targetPoint or (targetBody and targetBody:getPos()),
                    absorbed > 0, target.id, rawDamage, component:getGunScale())
            end
            state.lastBeamImpact = {
                shotSerial = beam.shotSerial,
                mountId = beam.mountId,
                position = copyOf(hitPosition or targetPoint) or (targetBody and targetBody:getPos()),
            }
            if targetHealth:isDestroyed() and not destroyedTargets[target] then
                destroyedTargets[target] = true
                table.insert(destroyedTargetOrder, target)
                Log.Info("WeaponSystem beam destroyed target entity "
                    .. tostring(target.id))
            end
        end
        component.remainingDuration = component.remainingDuration - dt
        if component.remainingDuration <= 0
            or not targetHealth
            or targetHealth:isDestroyed()
        then
            state:removeBeam(index)
        end
        ::continue::
    end
    if state.onTargetDestroyed then
        for _, target in ipairs(destroyedTargetOrder) do
            state:onTargetDestroyed(target)
        end
    end
end

---A free beam (fired at nothing, `freeBeamLine`): it lasts its duration whatever it meets, follows
---its mount, and burns the first contact on its line as a targeted beam burns its target (down the
---`DamageChain`, a damage report each tick, an impact flash each tick).
---@param state table
---@param beam table
---@param index integer
---@param dt number
---@param duration number this step's share of the beam's time
function BeamSystem:updateFreeBeam(state, beam, index, dt, duration)
    local component = beam.component
    local endpoint, contact, hitPosition = freeBeamLine(beam)
    if endpoint then
        component.targetPoint = endpoint
        component.baseTargetPoint = endpoint
        beam.targetPoint = endpoint
    end
    local target = contact and contact.entity
    local targetHealth = contact and contact.health
    if target and hitPosition then
        local onShield = require("Modules.Constructs.Systems.ShieldSystem"):surface(target.id,
            beam.sourceBody:getPos(), hitPosition)
        if onShield then
            hitPosition = onShield
            component.targetPoint, beam.targetPoint = onShield, onShield
        end
    end
    beam.hitPosition = hitPosition
    component.hitValidated = target ~= nil
    updateBeamLightTransform(beam, component, beam.sourceBody and beam.sourceBody:getPos(), component.targetPoint,
        hitPosition)
    local damageDuration = getDamageDuration(component, duration)
    if targetHealth and not targetHealth:isDestroyed() and damageDuration > 0 then
        local rawDamage = component.damagePerSecond * damageDuration
            * SizeDamage.shareOn(beam.mountRole, target)
        local absorbed = DamageChain.deal(target, rawDamage, nil, nil, nil, hitPosition)
        local reported = reportDamage(beam, targetHealth, rawDamage, absorbed, damageDuration)
        if reported then
            self:spawnImpactEffect(state, component.effect, hitPosition, absorbed > 0, target.id, reported,
                component:getGunScale())
        end
        if targetHealth:isDestroyed() and not destroyedTargets[target] then
            destroyedTargets[target] = true
            table.insert(destroyedTargetOrder, target)
        end
    end
    component.remainingDuration = component.remainingDuration - dt
    if component.remainingDuration <= 0 then state:removeBeam(index) end
end

---Spawn a transient impact light at the hit position. Effect data comes
---from the beam's visual.impact (hull vs shield variants). Rate-limited by
---the caller to the beam tick interval.
---@param state table
---@param effectDef table Beam effect definition (visual.impact)
---@param position Position|Vec3f|nil Hit position
---@param shieldUp boolean|nil True when the target's shield absorbed the hit
---@param targetId integer|nil The entity hit (its impact lights are budgeted)
---@param damage number|nil What the beam did since its last flash (the flash's size, `ImpactEffectEntity`)
---@param gunScale number|nil The scale of the gun it leaves, which the flash follows too (`GunSize`)
function BeamSystem:spawnImpactEffect(state, effectDef, position, shieldUp, targetId, damage, gunScale)
    CombatEvents:impact(targetId, position, shieldUp, damage, true)
    -- A beam keeps its impacts on itself (`BeamDefs`); its visual may be a laser profile's.
    local impact = effectDef and (effectDef.impact or effectDef.visual and effectDef.visual.impact)
    if not impact or not position then
        return
    end
    local size = GunSize.hit(gunScale)
    -- A shield hit lights the target's shield bubble.
    if shieldUp then require("Modules.Constructs.Systems.ShieldSystem"):hit(targetId, position, damage, size) end
    local preset = (shieldUp and impact.shield) or impact.hull
    if not preset then
        return
    end
    -- A target lights a few impacts at once, the heaviest, the more lit the dimmer (`ImpactLightBudget`).
    local share, place = require("Shared.Helpers.ImpactLightBudget").claim(targetId, preset.duration,
        Engine:getTime(), damage)
    if not share then
        return
    end
    local ImpactEffectEntity =
        require("Modules.Constructs.Entities.ImpactEffectEntity")
    self.impactSerial = (self.impactSerial or 0) + 1
    local entity = ImpactEffectEntity(self.impactSerial, {
        position = Position(position.x, position.y, position.z),
        color = preset.color,
        intensity = preset.intensity,
        dim = share,
        radius = preset.radius * size,
        duration = preset.duration,
        kind = shieldUp and "shield" or preset.kind,
        damage = damage,
        targetId = targetId,
        place = place,
    })
    state.lightEffects = state.lightEffects or {}
    table.insert(state.lightEffects, entity)
end

return BeamSystem()
