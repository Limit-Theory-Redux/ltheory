---Projectile movement, guidance, collision, damage, lifetime.
---
---Runs after WeaponSystem:update in the tick order owned by the host
---state's Sim handler (see AIWeaponSystem.lua header).
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local ConstructComponents
local function getConstructComponents()
    if not ConstructComponents then
        ConstructComponents = require("Modules.Constructs.Components")
    end
    return ConstructComponents
end

---@class ProjectileSystem
---@overload fun(): ProjectileSystem
local ProjectileSystem = Class("ProjectileSystem", function() end)

local EPSILON = 0.000001

---@param startPosition Position|Vec3f
---@param endPosition Position|Vec3f
---@param center Position|Vec3f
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

local SHOT_HIT = 1
local scratchHitPos = Position(0, 0, 0)
local scratchVel = Vec3f(0, 0, 0)

---The shots in flight of every battery, stepped as one batch (`ShotField`: movement, guidance,
---the sweep against the contacts, lifetimes); each live shot's record by its slot there.
---@return ShotField
function ProjectileSystem:field()
    if not self.shotField then
        self.shotField = ShotField.Create()
        self.shotOf = {}
    end
    return self.shotField
end

---A battery's new shot (`WeaponBattery:spawnProjectile`'s record) flies from now on: into the field,
---with what it hits and how it homes.
---@param battery table
---@param record table its `entity`, `body` and `component`
function ProjectileSystem:launch(battery, record)
    local field = self:field()
    local c = record.component
    -- EVE-style RPG hit roll once per locked-target projectile: rolled hits
    -- track cleanly onto the target hull with quality-scaled damage; rolled
    -- misses streak visibly past.
    if c.targetEntity and c._rpgResolved == nil then
        local profile = WeaponClassData.forWeaponId(record.weaponId)
        local hit, mult = TurretHitModel.roll(c.sourceShip, c.targetEntity, c.range, 0.90, profile)
        c._rpgResolved = true
        c._rpgHit = hit
        c._rpgMult = mult
        require("HitProbe").roll(c, hit, TurretHitModel.hitChance(c.sourceShip, c.targetEntity, c.range, 0.90, profile))
    end

    local p = record.body:getPos()
    local v = c:getVelocity()
    local guidance = c.guidance
    local target = c.targetEntity
    local targetId = 0
    local proximity = 0
    if guidance and target then
        targetId = target.id
        proximity = guidance.proximityRadius or 0
    elseif c._rpgHit and target then
        targetId = target.id
        proximity = 0.24
    end

    local slot = field:add(
        p.x, p.y, p.z,
        v.x, v.y, v.z,
        c.remainingLifetime,
        c.source and c.source.id or 0,
        c.sourceShip and c.sourceShip.id or 0,
        targetId,
        proximity)
    if guidance then
        field:setGuidance(
            slot,
            guidance.maximumTurnRate or math.rad(45),
            guidance.maximumAcceleration or guidance.thrust or 0,
            guidance.maximumSpeed or 0,
            guidance.seekerLeadTime or 0.35,
            c.guidanceFuel or -1)
    elseif c._rpgHit and targetId ~= 0 then
        field:setGuidance(slot, 5.5, 0, 0, 0, -1)
    end
    record.slot = slot
    record.battery = battery
    self.shotOf[slot] = record
end

---A shot leaves the field (it is gone, or it fades where it stopped).
---@param record table
function ProjectileSystem:release(record)
    local slot = record.slot
    if slot and self.shotField then
        self.shotField:remove(slot)
        self.shotOf[slot] = nil
    end
    record.slot = nil
end

---How far a shot in flight has flown (nil once it has stopped).
---@param record table
---@return number|nil
function ProjectileSystem:flown(record)
    return record.slot and self.shotField and self.shotField:getFlown(record.slot)
end

---Gathers the live Targetable contacts shots can hit this frame: each one's position,
---velocity, radius and health, read once a frame after the physics step, and hands them
---to the Rust `ShotField`.
---@return table[] contacts
function ProjectileSystem:refreshContacts()
    local constructComps = getConstructComponents()
    local field = self:field()
    field:clearContacts()
    local contacts, byId = {}, {}
    for entity, targetable in Registry:view(constructComps.Targetable) do
        if targetable:isEnabled() then
            local rbComponent = entity:get(PhysicsComponents.RigidBody)
            local body = rbComponent and rbComponent:getRigidBody()
            if rbComponent and body then
                local position = body:getPos()
                local v = body.getVelocity and body:getVelocity() or Vec3f()
                local health = entity:get(CoreComponents.Health)
                local radius = rbComponent:getRadius() or 0
                local contact = {
                    entity = entity,
                    position = position,
                    radius = radius,
                    health = health,
                }
                contacts[#contacts + 1] = contact
                local numericId = tonumber(entity.id)
                if numericId then
                    byId[numericId] = contact
                end
                field:addContact(
                    entity.id,
                    position.x, position.y, position.z,
                    v.x, v.y, v.z,
                    radius,
                    not (health and health:isDestroyed()))
            end
        end
    end
    self.contacts = contacts
    self.contactById = byId
    return contacts
end

---A shot stopped (it struck, or ran out): it fades where it is, or is gone.
---@param self ProjectileSystem
---@param record table
local function stopShot(self, record)
    if record.slot then
        self.shotField:placeBody(record.slot, record.body)
    end
    self:release(record)
    if not self:beginDissipation(record) then
        record.battery:removeProjectileRecord(record)
    end
end

---Handles a `SHOT_HIT` event from `ShotField`. Returns `(struck, destroyed)`.
---@param self ProjectileSystem
---@param field ShotField
---@param eventIndex integer
---@param record table
---@param entity Entity
---@return boolean struck
---@return boolean destroyed
local function strikeContact(self, field, eventIndex, record, entity)
    local component = record.component
    local ownTargetId = component.targetEntity and component.targetEntity.id
    if ownTargetId ~= nil and entity.id == ownTargetId
        and component._rpgResolved and not component._rpgHit
    then
        -- Rolled miss on locked target: reject the contact so the shot streaks past.
        return false, false
    end

    field:getEventAt(eventIndex, scratchHitPos)
    local hitPosition = Position(scratchHitPos.x, scratchHitPos.y, scratchHitPos.z)
    field:setPos(record.slot, hitPosition.x, hitPosition.y, hitPosition.z)
    field:placeBody(record.slot, record.body)
    component.previousPosition = hitPosition

    local effect = record.effect
    if effect then
        local flown = field:getFlown(record.slot)
        record.pulseDistance = flown
        effect.pos = hitPosition
        effect.dist = flown
    end

    local constructComps = getConstructComponents()
    local impactHealth = entity:get(CoreComponents.Health)
    if impactHealth then
        ---@cast impactHealth HealthComponent
        local profile = WeaponClassData.forWeaponId(record.weaponId)
        local defense = entity:get(constructComps.Defense)
        local srcShip = component.sourceShip
        local srcLoadout = srcShip and srcShip.get and srcShip:get(constructComps.Loadout)
        local dmgScale = srcLoadout and srcLoadout:getStat("weaponDamage", 1.0) or 1.0
        local totalDamage = component:getDamage() * (component._rpgMult or 1.0) * dmgScale
        local hullDamage = totalDamage
        local absorbed = 0
        local wasAlive = not impactHealth:isDestroyed()
        if defense then
            hullDamage, absorbed = defense:applyDamage(totalDamage, profile)
        end
        if hullDamage > 0 then
            self:applyDamage(component, impactHealth, hullDamage)
        end
        require("HitProbe").damage(component, totalDamage, hullDamage, absorbed,
            defense and defense:getCurrentShield(), defense and defense:getShieldRegen(),
            impactHealth:getCurrentHealth())
        local battery = record.battery
        if wasAlive and battery.reportDamage then
            battery:reportDamage(entity, totalDamage, hullDamage, impactHealth:isDestroyed(),
                record.mountId)
        end
        self:spawnImpactEffect(battery, component.visual, hitPosition,
            defense and absorbed > 0, entity)
        battery.lastImpact = {
            shotSerial = record.shotSerial,
            mountId = record.mountId,
            position = hitPosition,
        }
        if impactHealth:isDestroyed() then
            Log.Info("WeaponSystem projectile destroyed target entity "
                .. tostring(entity.id))
        end
        require("HitProbe").done(component, "HIT", entity)
        return true, impactHealth:isDestroyed()
    end

    require("HitProbe").done(component, "HIT", entity)
    return true, false
end

---Steps every shot in flight `dt` seconds as one batch in Rust, after the physics step
---(`refreshContacts` first): hits and expiries come back as events.
---@param dt number
function ProjectileSystem:step(dt)
    local field = self:field()
    local n = field:step(dt)
    if n == 0 then
        return
    end
    local destroyedBy = nil
    local shotOf = self.shotOf
    local byId = self.contactById or {}
    for i = 0, n - 1 do
        local record = shotOf[field:getEventSlot(i)]
        if record then
            if field:getEventKind(i) == SHOT_HIT then
                local contact = byId[tonumber(field:getEventContact(i))]
                local struck, destroyed = false, false
                if contact then
                    struck, destroyed = strikeContact(self, field, i, record, contact.entity)
                end
                if destroyed then
                    destroyedBy = destroyedBy or {}
                    destroyedBy[record.battery] = true
                end
                if struck then
                    stopShot(self, record)
                end
            else
                require("HitProbe").done(record.component, "EXPIRED", nil)
                stopShot(self, record)
            end
        end
    end
    if destroyedBy then
        for battery in pairs(destroyedBy) do
            if battery.onTargetDestroyed then
                battery:onTargetDestroyed()
            end
        end
    end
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
            and projectile.entity:get(RenderingComponents.PointLight)
            and projectile.entity:get(RenderingComponents.PointLight):getIntensity())
        or projectile.lightIntensity

    if projectile.effect then
        projectile.effect.lifeMax = duration
        projectile.effect.life = duration
        projectile.effect.vel = Vec3f()
    end
    return true
end

---A battery's shots after the batch step: those in flight sync their body and pulse
---effect from `ShotField`; those fading dim and are removed when done.
---@param state table
---@param dt number
---@return boolean|nil false when there are no projectiles
function ProjectileSystem:update(state, dt)
    local projectileCount = #state.projectiles
    if projectileCount == 0 then return false end

    local field = self.shotField
    for index = projectileCount, 1, -1 do
        local projectile = state.projectiles[index]
        local component = projectile.component

        if projectile.dissipating then
            projectile.dissipationRemaining = projectile.dissipationRemaining - dt
            local fraction = math.max(0,
                projectile.dissipationRemaining / projectile.dissipationDuration)
            if projectile.effect then
                projectile.effect.life = math.max(0, projectile.dissipationRemaining)
                projectile.effect.vel = Vec3f()
            end
            if projectile.entity then
                local pointLight = projectile.entity:get(RenderingComponents.PointLight)
                if pointLight then
                    pointLight:setIntensity((projectile.lightBaseIntensity or 0) * fraction)
                end
            end
            if projectile.dissipationRemaining <= 0 then
                state:removeProjectile(index)
            end
        elseif projectile.slot and field then
            field:placeBody(projectile.slot, projectile.body)
            local pos = projectile.body:getPos()
            component.previousPosition = pos
            component.remainingLifetime = math.max(0, component.remainingLifetime - dt)

            field:getVelocity(projectile.slot, scratchVel)
            if component.guidance or component._rpgHit then
                component:setVelocity(Vec3f(scratchVel.x, scratchVel.y, scratchVel.z))
            end

            local effect = projectile.effect
            if effect then
                local flown = field:getFlown(projectile.slot)
                effect.pos = pos
                effect.vel = Vec3f(scratchVel.x, scratchVel.y, scratchVel.z)
                local speed = math.sqrt(
                    scratchVel.x * scratchVel.x
                    + scratchVel.y * scratchVel.y
                    + scratchVel.z * scratchVel.z)
                if speed > EPSILON then
                    effect.dir = Vec3f(
                        scratchVel.x / speed,
                        scratchVel.y / speed,
                        scratchVel.z / speed)
                end
                projectile.pulseDistance = flown
                effect.dist = flown
                effect.life = component.remainingLifetime
            end
        end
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
    local target = component.targetEntity
    local health = target
        and target.isValid
        and target:isValid()
        and target:get(CoreComponents.Health)
    if not health or health:isDestroyed() then
        return false
    end
    local totalDamage = component:getDamage()
    local hullDamage = totalDamage
    local defense = target:get(getConstructComponents().Defense)
    if defense then
        hullDamage = defense:applyDamage(totalDamage)
    end
    if hullDamage > 0 and not self:applyDamage(component, health, hullDamage) then
        return false
    end
    if state.reportDamage then
        state:reportDamage(target, totalDamage, hullDamage, health:isDestroyed(),
            projectile.mountId)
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
---@param visual table Projectile/beam effect definition (visual.impact)
---@param position Position|Vec3f Hit position
---@param shieldUp boolean|nil True when the target's shield absorbed the hit
---@param target Entity|nil what was hit (its shield ripples when `shieldUp`)
function ProjectileSystem:spawnImpactEffect(state, visual, position, shieldUp, target)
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


---@param projectile ProjectileComponent
---@param health HealthComponent
---@return boolean
---Apply damage to health. `amount` overrides the projectile's own damage
---(used when a shield absorbed part of the hit).
---@param amount number
function ProjectileSystem:applyDamage(projectile, health, amount)
    if not projectile or not health or health:isDestroyed() then
        return false
    end
    local damage = amount or projectile:getDamage()
    if damage <= 0 then
        return true
    end
    health:setCurrentHealth(health:getCurrentHealth() - damage)
    return true
end

return ProjectileSystem()
