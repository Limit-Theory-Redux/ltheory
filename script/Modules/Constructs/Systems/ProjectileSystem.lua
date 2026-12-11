---Projectile movement, guidance, collision, damage, lifetime.
---
---Runs after WeaponSystem:update in the tick order owned by the host
---state's Sim handler (see AIWeaponSystem.lua header).
---@class ProjectileSystem
local PhysicsComponents = require("Modules.Physics.Components")
---@overload fun(): ProjectileSystem
local ProjectileSystem = Class("ProjectileSystem", function() end)

local EPSILON = 0.000001

---@param startPosition Vec3f
---@param endPosition Vec3f
---@param center Vec3f
---@param radius number
---@return table|nil
function ProjectileSystem:segmentSphereHit(startPosition, endPosition, center, radius)
    assert(startPosition and endPosition and center and radius >= 0)

    local dx = endPosition.x - startPosition.x
    local dy = endPosition.y - startPosition.y
    local dz = endPosition.z - startPosition.z
    local fx = startPosition.x - center.x
    local fy = startPosition.y - center.y
    local fz = startPosition.z - center.z

    local a = dx * dx + dy * dy + dz * dz
    local c = fx * fx + fy * fy + fz * fz - radius * radius

    if c <= 0 then
        return { t = 0, position = Position(startPosition.x, startPosition.y, startPosition.z) }
    end
    if a < EPSILON then
        return nil
    end

    local b = 2 * (fx * dx + fy * dy + fz * dz)
    local discriminant = b * b - 4 * a * c
    if discriminant < 0 then
        return nil
    end

    local root = math.sqrt(math.max(0, discriminant))
    local first = (-b - root) / (2 * a)
    local second = (-b + root) / (2 * a)
    local t = nil

    if first >= 0 and first <= 1 then
        t = first
    end
    if second >= 0 and second <= 1 and (not t or second < t) then
        t = second
    end
    if not t then
        return nil
    end

    -- Double precision, like the world positions
    return {
        t = t,
        position = Position(
            startPosition.x + dx * t,
            startPosition.y + dy * t,
            startPosition.z + dz * t
        )
    }
end

local function length(vector)
    return math.sqrt(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
end

local function normalize(vector)
    local magnitude = length(vector)
    if magnitude < EPSILON then
        return Vec3f(0, 0, -1)
    end
    return Vec3f(vector.x / magnitude, vector.y / magnitude, vector.z / magnitude)
end

local function scale(vector, amount)
    return Vec3f(vector.x * amount, vector.y * amount, vector.z * amount)
end

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function cross(a, b)
    return Vec3f(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x)
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

local function rotateDirection(current, desired, maximumAngle)
    maximumAngle = math.max(0, maximumAngle or 0)
    local cosine = clamp(dot(current, desired), -1, 1)
    local angle = math.acos(cosine)
    if angle <= maximumAngle or angle < EPSILON then
        return desired
    end

    local axis = cross(current, desired)
    local axisLength = length(axis)
    if axisLength < EPSILON then
        local basis = math.abs(current.x) < 0.8 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)
        axis = normalize(cross(current, basis))
    else
        axis = scale(axis, 1 / axisLength)
    end
    local cosineStep = math.cos(maximumAngle)
    local sineStep = math.sin(maximumAngle)
    return normalize(Vec3f(
        current.x * cosineStep + cross(axis, current).x * sineStep,
        current.y * cosineStep + cross(axis, current).y * sineStep,
        current.z * cosineStep + cross(axis, current).z * sineStep))
end

---@param component ProjectileComponent
---@param position Vec3f
---@param dt number
function ProjectileSystem:updateGuidance(component, position, dt)
    local guidance = component.guidance
    local targetBody = component.targetBody
    local targetEntity = component.targetEntity
    component.guidanceState = component.guidanceState or {}
    if not guidance or not targetBody or not targetBody.getPos then
        return
    end
    if targetEntity and targetEntity.isValid and not targetEntity:isValid() then
        component.guidanceState.targetLost = true
        component.targetBody = nil
        component.targetEntity = nil
        return
    end
    if component.guidanceFuel and component.guidanceFuel <= 0 then
        component.guidanceState.fuelExpired = true
        return
    end

    local targetPosition = targetBody:getPos()
    local targetVelocity = targetBody.getVelocity and targetBody:getVelocity() or Vec3f()
    local seekerLead = guidance.seekerLeadTime or 0.35
    local desiredPosition = Position(
        targetPosition.x + targetVelocity.x * seekerLead,
        targetPosition.y + targetVelocity.y * seekerLead,
        targetPosition.z + targetVelocity.z * seekerLead)
    local desiredDirection = normalize(Vec3f(
        desiredPosition.x - position.x,
        desiredPosition.y - position.y,
        desiredPosition.z - position.z))
    local velocity = component:getVelocity()
    local speed = length(velocity)
    local currentDirection = normalize(velocity)
    local maximumTurnRate = guidance.maximumTurnRate or math.rad(45)
    local direction = rotateDirection(currentDirection, desiredDirection, maximumTurnRate * dt)
    local acceleration = guidance.maximumAcceleration or guidance.thrust or 0
    local maximumSpeed = guidance.maximumSpeed or (speed + acceleration * math.max(dt, 0.1))
    local newSpeed = math.min(maximumSpeed, speed + acceleration * dt)
    component:setVelocity(Vec3f(direction.x * newSpeed, direction.y * newSpeed, direction.z * newSpeed))
    if component.guidanceFuel then
        component.guidanceFuel = math.max(0, component.guidanceFuel - dt)
        if component.guidanceFuel <= 0 then
            component.guidanceState.fuelExpired = true
        end
    end
    component.guidanceState.targetPosition = desiredPosition
    component.guidanceState.direction = direction
    component.guidanceState.turnRate = math.min(maximumTurnRate,
        math.acos(clamp(dot(currentDirection, direction), -1, 1)) / math.max(dt, EPSILON))
end

---@param projectile table
---@return boolean
function ProjectileSystem:beginDissipation(projectile)
    if projectile.dissipating then
        return true
    end

    local component = projectile.component
    local duration = component and component.dissipationDuration or 0
    if duration <= 0 then
        return false
    end

    projectile.dissipating = true
    projectile.dissipationDuration = duration
    projectile.dissipationRemaining = duration
    projectile.lightBaseIntensity = projectile.lightBaseIntensity
        or (projectile.entity
            and projectile.entity:get(require("Modules.Rendering.Components").PointLight)
            and projectile.entity:get(require("Modules.Rendering.Components").PointLight):getIntensity())
        or projectile.lightIntensity

    return true
end

---Gathers the live Targetable contacts shots can hit this frame: each one's position, radius and
---health, read once for all of a frame's projectiles, before their shots are stepped (the contacts'
---positions don't change meanwhile).
---@return table[] contacts
function ProjectileSystem:refreshContacts()
    local Registry = require("Core.ECS.Registry")
    local CoreComponents = require("Modules.Core.Components")
    local ConstructComponents = require("Modules.Constructs.Components")
    local contacts = {}
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        if targetable:isEnabled() then
            local rbComponent = entity:get(PhysicsComponents.RigidBody)
            local body = rbComponent and rbComponent:getRigidBody()
            if body then
                local position = body:getPos()
                local v = body:getVelocity()
                contacts[#contacts + 1] = {
                    entity = entity, position = position, x = position.x, y = position.y, z = position.z,
                    vx = v.x, vy = v.y, vz = v.z,
                    radius = rbComponent:getRadius() or 0, health = entity:get(CoreComponents.Health),
                }
            end
        end
    end
    self.contacts = contacts
    return contacts
end

---@param state table
---@param dt number
function ProjectileSystem:update(state, dt)
    local targetDestroyed = false
    for index = #state.projectiles, 1, -1 do
        local projectile = state.projectiles[index]
        local component = projectile.component

        if projectile.dissipating then
            projectile.dissipationRemaining = projectile.dissipationRemaining - dt
            local fraction = math.max(0,
                projectile.dissipationRemaining / projectile.dissipationDuration)
            -- Its head fades with it (`ProjectileRenderSystem`).
            if component then component.fade = fraction end
            if projectile.entity then
                local pointLight = projectile.entity:get(
                    require("Modules.Rendering.Components").PointLight)
                if pointLight then
                    pointLight:setIntensity((projectile.lightBaseIntensity or 0) * fraction)
                end
            end
            if projectile.dissipationRemaining <= 0 then
                state:removeProjectile(index)
            end
            goto continue
        end

        local body = projectile.body
        local startPosition = component.previousPosition or body:getPos()
        self:updateGuidance(component, startPosition, dt)
        local velocity = component:getVelocity()
        local endPosition = Position(
            startPosition.x + velocity.x * dt,
            startPosition.y + velocity.y * dt,
            startPosition.z + velocity.z * dt)

        body:setPos(endPosition)
        component.previousPosition = endPosition

        local stepDx = endPosition.x - startPosition.x
        local stepDy = endPosition.y - startPosition.y
        local stepDz = endPosition.z - startPosition.z
        local stepDistance = math.sqrt(stepDx * stepDx + stepDy * stepDy + stepDz * stepDz)
        -- How far it has flown: its streak is never drawn longer (`ProjectileRenderSystem`).
        component.flown = (component.flown or 0) + stepDistance

        -- Hit detection sweeps every live Targetable contact (`refreshContacts`, gathered once a
        -- frame, after the physics step): the closest segment-sphere intersection along this step
        -- wins. The sweep is in each contact's own frame: the contact moved during the step too, so
        -- the step starts where the shot was relative to where the contact was then (a crossing
        -- fighter moves tens of metres in a frame, more than its own size). Guided projectiles
        -- keep their proximity bonus against their own target; unguided shots hit whatever they
        -- actually touch. The projectile's own source entity is excluded. A plain closest-approach
        -- test rules out the contacts the step passes clear of before the exact intersection. The
        -- ship that fired it is passed by too: its mounts sit inside its own bounds.
        local contacts = self.contacts or self:refreshContacts()
        local bestHit, bestHitEntity, bestHitT = nil, nil, math.huge
        local sx, sy, sz = startPosition.x, startPosition.y, startPosition.z
        local guidance = component.guidance
        local proximity = guidance and guidance.proximityRadius
        for i = 1, #contacts do
            local contact = contacts[i]
            local entity = contact.entity
            if entity ~= component.source and entity ~= component.sourceShip then
                local radius = contact.radius
                if proximity and component.targetEntity == entity then radius = math.max(radius, proximity) end
                if radius > 0 then
                    -- The step relative to the contact: from start + its motion this step, to the end.
                    local mx, my, mz = (contact.vx or 0) * dt, (contact.vy or 0) * dt, (contact.vz or 0) * dt
                    local rx, ry, rz = sx + mx, sy + my, sz + mz
                    local rdx, rdy, rdz = stepDx - mx, stepDy - my, stepDz - mz
                    local length2 = rdx * rdx + rdy * rdy + rdz * rdz
                    local cx, cy, cz = contact.x - rx, contact.y - ry, contact.z - rz
                    local t = length2 > 0 and (cx * rdx + cy * rdy + cz * rdz) / length2 or 0
                    if t < 0 then t = 0 elseif t > 1 then t = 1 end
                    local qx, qy, qz = rdx * t - cx, rdy * t - cy, rdz * t - cz
                    if qx * qx + qy * qy + qz * qz <= radius * radius
                        and (not contact.health or not contact.health:isDestroyed())
                    then
                        local hit = self:segmentSphereHit(Position(rx, ry, rz), endPosition, contact.position, radius)
                        -- Its position is on the contact where the contact is now (the impact's place).
                        if hit and (hit.t or 1) < bestHitT then
                            bestHit = hit
                            bestHitEntity = entity
                            bestHitT = hit.t or 1
                        end
                    end
                end
            end
        end
        -- A shield up stops the shot at its bubble, wherever in this step it crosses it; till then the
        -- shot flies on (its contact's sphere, round the hull's farthest reach, is wider than the
        -- bubble in places).
        local onShield = nil
        if bestHit then
            local Shields = require("Modules.Constructs.Systems.ShieldSystem")
            onShield = Shields:surface(bestHitEntity.id, startPosition, endPosition, component.origin)
            if not onShield and Shields:guards(bestHitEntity.id, component.origin) then bestHit = nil end
        end
        if bestHit then
            local hitPosition = bestHit.position
            if onShield then hitPosition = onShield end
            body:setPos(Position(hitPosition.x, hitPosition.y, hitPosition.z))
            component.previousPosition = Position(
                hitPosition.x,
                hitPosition.y,
                hitPosition.z)
            -- Damage the contact actually struck; shields absorb first.
            local impactHealth = bestHitEntity
                and bestHitEntity:get(require("Modules.Core.Components").Health)
            if impactHealth then
                local defense = bestHitEntity:get(
                    require("Modules.Constructs.Components").Defense)
                -- A shot may hit shields harder or softer than hulls (`shieldMultiplier`,
                -- `hullMultiplier`): the shield takes its share first, the hull what got through.
                local totalDamage = component:getDamage()
                local shieldMultiplier = component.shieldMultiplier or 1
                local absorbed = 0
                if defense and onShield then
                    absorbed = math.min(defense:getCurrentShield(), totalDamage * shieldMultiplier)
                    defense:setCurrentShield(defense:getCurrentShield() - absorbed)
                    if absorbed > 0 then require("Modules.Constructs.Systems.ShieldSystem"):absorbed(bestHitEntity.id) end
                end
                local remaining = (totalDamage - absorbed / shieldMultiplier) * (component.hullMultiplier or 1)
                if remaining > 0 then
                    self:applyDamage(component, impactHealth, remaining)
                end
                -- Impact effect: shield shimmer vs hull strike,
                -- data-driven from the projectile visual.impact def.
                self:spawnImpactEffect(state, component.visual, hitPosition,
                    defense and absorbed > 0, bestHitEntity and bestHitEntity.id, totalDamage)
                state.lastImpact = {
                    shotSerial = projectile.shotSerial,
                    mountId = projectile.mountId,
                    position = hitPosition,
                }
                if impactHealth:isDestroyed() then
                    Log.Info("WeaponSystem projectile destroyed target entity "
                        .. tostring(bestHitEntity and bestHitEntity.id or "?"))
                end
                targetDestroyed = impactHealth:isDestroyed() or targetDestroyed
            end
            if not self:beginDissipation(projectile) then
                state:removeProjectile(index)
            end
            goto continue
        end

        component.remainingLifetime = component.remainingLifetime - dt
        if component.remainingLifetime <= 0 then
            if not self:beginDissipation(projectile) then
                state:removeProjectile(index)
            end
        end

        ::continue::
    end
    if targetDestroyed and state.onTargetDestroyed then
        state:onTargetDestroyed()
    end
end

---@param state table
---@param projectile table
---@param hit table
---@param deferTargetDestroyed boolean|nil
---@return boolean
function ProjectileSystem:applyImpact(state, projectile, hit, deferTargetDestroyed)
    assert(state and projectile and projectile.component and hit and hit.position)
    local component = projectile.component
    local health = component.targetEntity
        and component.targetEntity.isValid
        and component.targetEntity:isValid()
        and component.targetEntity:get(require("Modules.Core.Components").Health)
    if not health or not self:applyDamage(projectile.component, health) then
        return false
    end

    state.lastImpact = {
        shotSerial = projectile.shotSerial,
        mountId = projectile.mountId,
        position = hit.position,
    }

    if health:isDestroyed() and not deferTargetDestroyed and state.onTargetDestroyed then
        state:onTargetDestroyed()
    end
    return true
end
---Spawn a transient impact light at the hit position. Effect data comes
---from the weapon's effect.visual.impact (hull vs shield variants).
---@param state table
---@param effectDef table Projectile/beam effect definition (visual.impact)
---@param position Position|Vec3f Hit position
---@param shieldUp boolean|nil True when the target's shield absorbed the hit
---@param targetId integer|nil The entity hit (its impact lights are budgeted)
---@param damage number|nil The hit's (its burst's size, `ImpactEffectEntity`)
function ProjectileSystem:spawnImpactEffect(state, visual, position, shieldUp, targetId, damage)
    local impact = visual and visual.impact
    self.impactDiagCount = (self.impactDiagCount or 0) + 1
    if self.impactDiagCount <= 5 then
        Log.Info(string.format(
            "impact diag %d: visual=%s impact=%s shieldUp=%s",
            self.impactDiagCount,
            tostring(visual ~= nil),
            tostring(impact ~= nil),
            tostring(shieldUp)))
    end
    if not impact then
        return
    end
    -- A shield hit lights the target's shield bubble.
    if shieldUp then require("Modules.Constructs.Systems.ShieldSystem"):hit(targetId, position) end
    local preset = (shieldUp and impact.shield) or impact.hull
    if not preset then
        return
    end
    -- A target lights a few impacts at once, the more lit the dimmer (`ImpactLightBudget`).
    local intensity = require("Shared.Helpers.ImpactLightBudget").claim(targetId, preset.intensity,
        preset.duration, Engine:getTime())
    if not intensity then
        return
    end
    local ImpactEffectEntity =
        require("Modules.Constructs.Entities.ImpactEffectEntity")
    self.impactSerial = (self.impactSerial or 0) + 1
    local entity = ImpactEffectEntity(self.impactSerial, {
        position = Position(position.x, position.y, position.z),
        color = preset.color,
        intensity = intensity,
        radius = preset.radius,
        duration = preset.duration,
        kind = shieldUp and "shield" or preset.kind,
        damage = damage,
    })
    state.lightEffects = state.lightEffects or {}
    table.insert(state.lightEffects, entity)
end


---@param projectile ProjectileComponent
---@param health HealthComponent
---@return boolean
---Apply damage to health. `amount` overrides the projectile's own damage
---(used when a shield absorbed part of the hit).
function ProjectileSystem:applyDamage(projectile, health, amount)
    if not projectile or not health or health:isDestroyed() then
        return false
    end
    local damage = amount or projectile:getDamage()
    if damage <= 0 then
        return true
    end
    health:setCurrentHealth(health:getCurrentHealth() - damage)
    require("Shared.Helpers.DamageEvents"):report(health:getEntityId(), projectile:getSource(), damage)
    return true
end

return ProjectileSystem()
