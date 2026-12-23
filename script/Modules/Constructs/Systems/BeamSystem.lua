---Beam lifecycle: endpoint validation, damage ticks, duration/cleanup.
---
---Runs after ProjectileSystem in the tick order owned by the host state's
---Sim handler (see AIWeaponSystem.lua header).
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ffi = require("ffi")

local NULL_RIGID_BODY = ffi.cast("RigidBody*", nil)
local TICK_EPSILON = 1e-9

---@type ProfessionTracks|false|nil
local cachedProfessionTracks = nil
---@type string|nil
local cachedPlayerTeam = nil

---@param sourceShip Entity|nil
---@return number
local function playerVanguardDamageMult(sourceShip)
    if not sourceShip or not sourceShip.get then return 1.0 end
    local targetable = sourceShip:get(ConstructComponents.Targetable)
    if not targetable or not targetable.getTeam then return 1.0 end
    if cachedPlayerTeam == nil then
        local okF, Factions = pcall(require, "Modules.NPC.Factions")
        cachedPlayerTeam = (okF and Factions and Factions.Player) or "player"
    end
    if targetable:getTeam() ~= cachedPlayerTeam then return 1.0 end
    if cachedProfessionTracks == nil then
        local okP, ProfessionTracks = pcall(require, "Modules.Progression.ProfessionTracks")
        cachedProfessionTracks = (okP and ProfessionTracks and ProfessionTracks.multiplier) and ProfessionTracks or false
    end
    if cachedProfessionTracks then
        return cachedProfessionTracks:multiplier("vanguard")
    end
    return 1.0
end

---@class (exact) BeamSystem
---@field impactSerial integer|nil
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
---@return Position|nil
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

---@param beam WeaponBeam
---@param component BeamComponent
---@param sourcePosition Position|Vec3f|nil
---@param targetPoint Position|Vec3f|nil
---@param hitPosition Position|Vec3f|nil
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

    local visual = component:getVisual() or {}
    local radius = math.max(0, visual.lightRadius or 0)
    local standoff = radius > 0
        and math.max(0.01, math.min(radius * 0.25, 0.12))
        or 0.12
    local dx = (sourcePosition and sourcePosition.x or endpoint.x) - endpoint.x
    local dy = (sourcePosition and sourcePosition.y or endpoint.y) - endpoint.y
    local dz = (sourcePosition and sourcePosition.z or endpoint.z) - endpoint.z
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    local endpointPosition = endpoint
    if length > 1e-6 then
        endpointPosition = Position(
            endpoint.x + dx / length * standoff,
            endpoint.y + dy / length * standoff,
            endpoint.z + dz / length * standoff)
    end

    if transform then
        transform:setPos(Position(
            endpointPosition.x,
            endpointPosition.y,
            endpointPosition.z))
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
---@return Position|Vec3f|nil base target point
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
    local localPosition = Vec3f(
        targetPointLocal.x * scale,
        targetPointLocal.y * scale,
        targetPointLocal.z * scale)
    local rotation = targetBody.getRot and targetBody:getRot() or nil
    local rotated = rotation and rotation:mulV(localPosition) or localPosition
    local center = targetBody:getPos()
    local targetPoint = Position(
        center.x + rotated.x,
        center.y + rotated.y,
        center.z + rotated.z)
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

    ---@type number
    local remaining = duration
    local damageDuration = 0
    while remaining > TICK_EPSILON do
        local step = remaining < nextTick and remaining or nextTick
        remaining = remaining - step
        nextTick = nextTick - step
        if nextTick <= TICK_EPSILON then
            damageDuration = damageDuration + tickInterval
            nextTick = tickInterval
        end
    end

    local beamEnds = component.remainingDuration <= duration + TICK_EPSILON
    if beamEnds and nextTick < tickInterval - TICK_EPSILON then
        damageDuration = damageDuration + nextTick
        nextTick = tickInterval
    end

    component.nextTick = nextTick
    return damageDuration
end

---@param sourcePosition Position
---@param targetPosition Position
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@return Position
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
---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@return boolean, string, Position|Vec3f|nil
function BeamSystem:validateHit(world, sourceBody, targetBody, sourcePosition, targetPosition)
    assert(world and sourceBody and targetBody and sourcePosition and targetPosition)
    local hit = RaycastHelper:castSegment(
        world,
        sourcePosition,
        targetPosition,
        { ignoreBody = sourceBody })
    local hitBody = hit and hit.body
    if hitBody == nil or hitBody == NULL_RIGID_BODY then
        return false, "none", hit and hit.position
    end
    if hitBody == targetBody then
        return true, "target", hit and hit.position
    end
    return false, "blocked", hit and hit.position
end

---@param state WeaponBattery
---@param sourceBody RigidBody|nil
---@param targetBody RigidBody|nil
---@param sourcePosition Position|Vec3f|nil
---@param targetPoint Position|Vec3f|nil
---@return boolean, string, Position|Vec3f|nil
local function validateBeam(state, sourceBody, targetBody, sourcePosition, targetPoint)
    if not state.world then
        -- Isolated component tests do not have a physics world. The live
        -- testbed always supplies one and therefore takes the fail-closed path.
        return true, "unvalidated", nil
    end
    if not sourceBody or not targetBody or not sourcePosition or not targetPoint then
        return false, "missing_context", nil
    end
    return BeamSystem:validateHit(
        state.world,
        sourceBody,
        targetBody,
        sourcePosition,
        targetPoint)
end

--- A beam that grows (`ramp`): how many times its damage it does by now. Each
--- mount keeps count from its first hit on a target; another target, or a gap
--- of more than a missed shot, starts it over.
---@param state WeaponBattery
---@param beam WeaponBeam
---@param target Entity
---@param weapon WeaponDefinition
---@return number
local function rampScale(state, beam, target, weapon)
    local ramp, rampTime = weapon.ramp, weapon.rampTime
    if not ramp or not rampTime or rampTime <= 0 then return 1 end
    local clock = state.beamClock or 0
    state.beamRamps = state.beamRamps or {}
    local held = state.beamRamps[beam.mountId]
    if not held or held.target ~= target or clock - held.last > weapon.cooldown * 2.5 then
        held = { target = target, since = clock, last = clock }
        state.beamRamps[beam.mountId] = held
    end
    held.last = clock
    return 1 + (ramp - 1) * math.min(1, (clock - held.since) / rampTime)
end

--- Cut the ship's engines while a gun that anchors it is firing.
---@param state WeaponBattery
local function holdStill(state)
    local flight = state.ship and state.ship:isValid() and state.ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return end
    local anchored = false
    for _, beam in ipairs(state.beams) do
        local weapon = beam.weaponId and WeaponRegistry:get(beam.weaponId)
        if weapon and weapon.anchors then anchored = true end
    end
    flight.anchored = anchored or nil
end

---@param state WeaponBattery
---@param dt number
function BeamSystem:update(state, dt)
    state.beamClock = (state.beamClock or 0) + dt
    ---@type table<Entity, boolean>
    local destroyedTargets = {}
    ---@type Entity[]
    local destroyedTargetOrder = {}
    for index = #state.beams, 1, -1 do
        local beam = state.beams[index]
        local component = beam.component
        local duration = math.min(dt, math.max(0, component.remainingDuration))
        local baseTargetPoint = updateTargetPoint(component)
        local target = component:getTarget()
        local targetHealth = target and target:get(CoreComponents.Health)
        local targetBodyComponent = target and target:get(PhysicsComponents.RigidBody)
        local targetBody = targetBodyComponent and targetBodyComponent:getRigidBody()
        if not baseTargetPoint and targetBody and targetBody.getPos then
            baseTargetPoint = targetBody:getPos()
            component.baseTargetPoint = baseTargetPoint
        end

        local sourceBody = beam.sourceBody or getRigidBody(component:getSource())
        local sourcePosition = (sourceBody and sourceBody:getPos())
            or getEntityPosition(component:getSource())
        local swayTime = component.swayTime or 0
        local targetPoint = baseTargetPoint
        if sourcePosition and baseTargetPoint then
            local swayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                baseTargetPoint,
                component.swayBasis)
            targetPoint = BeamAimHelper.computeEndpoint(
                sourcePosition,
                baseTargetPoint,
                component:getEffect(),
                swayTime,
                component.swayPhase or 0,
                component.aimAngles,
                swayBasis)
            component.swayBasis = swayBasis
        end
        component.swayTime = swayTime + duration
        component.targetPoint = targetPoint
        beam.targetPoint = targetPoint

        local sourceShip = component.sourceShip
            or (state and state.ship)
            or (component.getSourceShip and component:getSourceShip())
            or component:getSource()

        -- EVE-style RPG hit roll once per beam burst: range + angular velocity +
        -- target size determine hit & quality multiplier. Rolled hits only fail
        -- if physically blocked by another solid body (planet/station).
        if target and component._rpgResolved == nil then
            local profile = WeaponClassData.forWeaponId(beam.weaponId) or WeaponClassData.class("laser")
            local hit, mult = TurretHitModel.roll(sourceShip, target, nil, 1.05, profile)
            component._rpgResolved = true
            component._rpgHit = hit
            component._rpgMult = mult
        end

        local hitValidated, hitReason, hitPosition = validateBeam(
            state,
            sourceBody,
            targetBody,
            sourcePosition,
            baseTargetPoint or targetPoint)
        if component._rpgResolved then
            if not component._rpgHit then
                hitValidated = false
                hitReason = "miss"
            elseif hitReason ~= "blocked" then
                hitValidated = true
            end
        end
        component.hitValidated = hitValidated
        component.hitReason = hitReason
        updateBeamLightTransform(beam, component, sourcePosition, targetPoint, hitPosition)
        local damageDuration = getDamageDuration(component, duration)

        if targetHealth and not targetHealth:isDestroyed()
            and damageDuration > 0 and hitValidated
        then
            -- Defense shields absorb beam damage first; armor mitigates hull damage.
            local profile = WeaponClassData.forWeaponId(beam.weaponId) or WeaponClassData.class("laser")
            local defense = target and target:get(ConstructComponents.Defense) or nil
            local srcLoadout = sourceShip and sourceShip.get and sourceShip:get(ConstructComponents.Loadout)
            local srcFlight = sourceShip and sourceShip.get and sourceShip:get(ConstructComponents.ShipFlightControl)
            local tgtFlight = target and target.get and target:get(ConstructComponents.ShipFlightControl)
            local dmgScale = (srcLoadout and srcLoadout:getStat("weaponDamage", 1.0) or 1.0)
                * playerVanguardDamageMult(sourceShip)
                * (srcFlight and srcFlight.weaponOverclockDmg or 1.0)
                * (tgtFlight and tgtFlight.damageBarrierMult or 1.0)
                * (tgtFlight and tgtFlight.rooted or 1.0)
                * FlightModifierHelper.curse(sourceShip)
            local weapon = beam.weaponId and WeaponRegistry:get(beam.weaponId)
            if weapon then dmgScale = dmgScale * rampScale(state, beam, target, weapon) end
            local thrown = component.damagePerSecond * damageDuration * (component._rpgMult or 1.0) * dmgScale
            local rawDamage = ModuleTraits.incoming(target, thrown, profile and profile.key)
            local hullDamage = rawDamage
            local absorbed = 0
            if defense then
                local targetable = target and target.get and target:get(ConstructComponents.Targetable) or nil
                local targetSizeClass = targetable and targetable.getSizeClass and targetable:getSizeClass() or nil
                hullDamage, absorbed = defense:applyDamage(rawDamage, profile, targetSizeClass)
            end
            if hullDamage > 0 then
                targetHealth:setCurrentHealth(targetHealth:getCurrentHealth() - hullDamage)
            end
            ModuleTraits.struck(target, sourceShip, thrown)
            ModuleTraits.gaze(target, sourceShip, damageDuration)
            -- Who hit what, and whether this tick was the killing blow (CombatLog)
            if state.reportDamage then
                state:reportDamage(target, rawDamage, hullDamage, targetHealth:isDestroyed(),
                    beam.mountId)
            end
            -- Impact flash keyed by shield vs hull, from the beam def.
            local tickInterval = component.effect and component.effect.tickInterval
            if tickInterval and damageDuration >= tickInterval then
                self:spawnImpactEffect(state, component.effect,
                    hitPosition or targetPoint or (targetBody and targetBody:getPos()),
                    defense and absorbed > 0, target)
            end
            local impactPos = hitPosition or targetPoint or (targetBody and targetBody:getPos())
            state.lastBeamImpact = {
                shotSerial = beam.shotSerial,
                mountId = beam.mountId,
                position = impactPos and Position(impactPos.x, impactPos.y, impactPos.z) or nil,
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
    end
    holdStill(state)
    if state.onTargetDestroyed then
        for _, target in ipairs(destroyedTargetOrder) do
            state:onTargetDestroyed(target)
        end
    end
end

---Spawn a transient impact light at the hit position. Effect data comes
---from the beam's visual.impact (hull vs shield variants). Rate-limited by
---the caller to the beam tick interval.
---@param state WeaponBattery
---@param effectDef BeamDefinition Beam effect definition (visual.impact)
---@param position Position|Vec3f|nil Hit position
---@param shieldUp boolean|nil True when the target's shield absorbed the hit
---@param target Entity|nil what was hit (its shield ripples when `shieldUp`)
function BeamSystem:spawnImpactEffect(state, effectDef, position, shieldUp, target)
    local visual = effectDef and effectDef.visual
    local impact = visual and visual.impact
    if not impact or not position then
        return
    end
    local preset = (shieldUp and impact.shield) or impact.hull
    if not preset then
        return
    end
    local ImpactEffectEntity =
        require("Modules.Constructs.Entities.ImpactEffectEntity")
    self.impactSerial = (self.impactSerial or 0) + 1
    local entity = ImpactEffectEntity(self.impactSerial, {
        position = Position(position.x, position.y, position.z),
        color = preset.color,
        intensity = preset.intensity,
        radius = preset.radius,
        duration = preset.duration,
        shieldOf = shieldUp and target or nil,
        targetId = target and target.id or nil,
    })
    state.lightEffects = state.lightEffects or {}
    table.insert(state.lightEffects, entity)
end

---@param beam WeaponBeam
---@param health HealthComponent
---@return boolean
function BeamSystem:applyDamage(beam, health)
    if not beam or not beam.component or not health or health:isDestroyed() then
        return false
    end

    health:setCurrentHealth(health:getCurrentHealth() - beam.component.damagePerSecond)
    return true
end

return BeamSystem()
