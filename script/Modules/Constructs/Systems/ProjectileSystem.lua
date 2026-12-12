---Projectiles: every battery's shots in flight stepped as one batch in a `ShotField` (movement,
---guidance, the sweep against the contacts, lifetimes), then what the hits do here (shields, damage,
---impact effects) and the shots' bodies and fades.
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

local Components = {
    Core = require("Modules.Core.Components"),
    Constructs = require("Modules.Constructs.Components"),
    Rendering = require("Modules.Rendering.Components"),
}

local SHOT_HIT, SHOT_EXPIRED = 1, 2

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
---@param battery WeaponBattery
---@param record table its `entity`, `body` and `component`
function ProjectileSystem:launch(battery, record)
    local field = self:field()
    local c = record.component
    local p, v = record.body:getPos(), c.velocity
    local guidance = c.guidance
    local target = c.targetEntity
    local slot = field:add(p.x, p.y, p.z, v.x, v.y, v.z, c.remainingLifetime,
        c.source and c.source.id or 0, c.sourceShip and c.sourceShip.id or 0,
        guidance and target and target.id or 0, guidance and guidance.proximityRadius or 0)
    if guidance then
        field:setGuidance(slot, guidance.maximumTurnRate or math.rad(45),
            guidance.maximumAcceleration or guidance.thrust or 0, guidance.maximumSpeed or 0,
            guidance.seekerLeadTime or 0.35, c.guidanceFuel or -1)
    end
    record.slot, record.battery = slot, battery
    c.slot = slot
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
    if record.component then record.component.slot = nil end
end

---How far a shot in flight has flown (nil once it has stopped).
---@param component ProjectileComponent
---@return number|nil
function ProjectileSystem:flown(component)
    return component.slot and self.shotField and self.shotField:getFlown(component.slot)
end

---Gathers the live Targetable contacts shots and beams can hit this frame: each one's position,
---radius and health, read once a frame after the physics step, and hands them to the shot field.
---@return table[] contacts
function ProjectileSystem:refreshContacts()
    local Registry = require("Core.ECS.Registry")
    local field = self:field()
    field:clearContacts()
    local contacts, byId = {}, {}
    for entity, targetable in Registry:iterEntities(Components.Constructs.Targetable) do
        if targetable:isEnabled() then
            local rbComponent = entity:get(PhysicsComponents.RigidBody)
            local body = rbComponent and rbComponent:getRigidBody()
            if body then
                local position = body:getPos()
                local v = body:getVelocity()
                local health = entity:get(Components.Core.Health)
                local contact = {
                    entity = entity, position = position, x = position.x, y = position.y, z = position.z,
                    vx = v.x, vy = v.y, vz = v.z,
                    radius = rbComponent:getRadius() or 0, health = health,
                }
                contacts[#contacts + 1] = contact
                byId[entity.id] = contact
                field:addContact(entity.id, position.x, position.y, position.z, v.x, v.y, v.z, contact.radius,
                    not (health and health:isDestroyed()))
            end
        end
    end
    self.contacts, self.contactById = contacts, byId
    return contacts
end

---A shot stopped (it struck, or ran out): it fades where it is, or is gone.
---@param record table
local function stop(self, record)
    if record.slot then self.shotField:placeBody(record.slot, record.body) end
    self:release(record)
    if not self:beginDissipation(record) then
        record.battery:removeProjectileRecord(record)
    end
end

---What a shot that reached `entity` does: a shield up stops it at its bubble, wherever in the step it
---crosses it, else the shot flies on till its hull (its contact's sphere, round the hull's farthest
---reach, is wider than the bubble in places). Damage goes to the shield first, the hull takes what
---got through. Returns whether the shot struck, and whether that destroyed its contact.
local function strike(self, field, i, record, entity)
    local component = record.component
    -- Destroyed by an earlier shot this step: it is passed by.
    local impactHealth = entity:get(Components.Core.Health)
    if impactHealth and impactHealth:isDestroyed() then return false, false end
    local from, to, at = Position(), Position(), Position()
    field:getEventFrom(i, from)
    field:getEventTo(i, to)
    field:getEventAt(i, at)
    local Shields = require("Modules.Constructs.Systems.ShieldSystem")
    local onShield = Shields:surface(entity.id, from, to, component.origin)
    if not onShield and Shields:guards(entity.id, component.origin) then return false, false end
    local hitPosition = onShield or at
    field:setPos(record.slot, hitPosition.x, hitPosition.y, hitPosition.z)
    field:placeBody(record.slot, record.body)
    if not impactHealth then return true, false end
    local defense = entity:get(Components.Constructs.Defense)
    -- A shot may hit shields harder or softer than hulls (`shieldMultiplier`, `hullMultiplier`).
    local totalDamage = component:getDamage()
    local shieldMultiplier = component.shieldMultiplier or 1
    local absorbed = 0
    if defense and onShield then
        absorbed = math.min(defense:getCurrentShield(), totalDamage * shieldMultiplier)
        defense:setCurrentShield(defense:getCurrentShield() - absorbed)
        if absorbed > 0 then Shields:absorbed(entity.id) end
    end
    local remaining = (totalDamage - absorbed / shieldMultiplier) * (component.hullMultiplier or 1)
    if remaining > 0 then self:applyDamage(component, impactHealth, remaining) end
    -- Impact effect: shield shimmer or hull strike, from the projectile visual's impact def.
    local battery = record.battery
    self:spawnImpactEffect(battery, component.visual, hitPosition, defense and absorbed > 0, entity.id, totalDamage)
    battery.lastImpact = { shotSerial = record.shotSerial, mountId = record.mountId, position = hitPosition }
    if impactHealth:isDestroyed() then
        Log.Info("WeaponSystem projectile destroyed target entity " .. tostring(entity.id))
    end
    return true, impactHealth:isDestroyed()
end

---Steps every shot in flight `dt` seconds as one batch, after the physics step (`refreshContacts`
---first): hits and expiries come back as events. A shot that struck stops where it struck; a battery
---whose shot destroyed a contact hears of it (`onTargetDestroyed`) once.
---@param dt number
function ProjectileSystem:step(dt)
    local field = self:field()
    local n = field:step(dt)
    if n == 0 then return end
    local destroyedBy, shotOf, byId = nil, self.shotOf, self.contactById or {}
    for i = 0, n - 1 do
        local record = shotOf[field:getEventSlot(i)]
        if record then
            if field:getEventKind(i) == SHOT_HIT then
                local contact = byId[tonumber(field:getEventContact(i))]
                local struck, destroyed = false, false
                if contact then struck, destroyed = strike(self, field, i, record, contact.entity) end
                if destroyed then
                    destroyedBy = destroyedBy or {}
                    destroyedBy[record.battery] = true
                end
                -- Else it passed a shield it left from, and flies on.
                if struck then stop(self, record) end
            else
                stop(self, record)
            end
        end
    end
    if destroyedBy then
        for battery in pairs(destroyedBy) do
            if battery.onTargetDestroyed then battery:onTargetDestroyed() end
        end
    end
end

---A battery's shots after the batch step: those in flight move their body to where they are (a
---guided one its velocity too, for its streak); those fading dim and are gone when done.
---@param state WeaponBattery
---@param dt number
function ProjectileSystem:update(state, dt)
    local field = self.shotField
    local projectiles = state.projectiles
    for index = #projectiles, 1, -1 do
        local projectile = projectiles[index]
        local component = projectile.component
        if projectile.dissipating then
            projectile.dissipationRemaining = projectile.dissipationRemaining - dt
            local fraction = math.max(0, projectile.dissipationRemaining / projectile.dissipationDuration)
            -- Its head fades with it (`ProjectileRenderSystem`).
            if component then component.fade = fraction end
            local pointLight = projectile.entity and projectile.entity:get(Components.Rendering.PointLight)
            if pointLight then pointLight:setIntensity((projectile.lightBaseIntensity or 0) * fraction) end
            if projectile.dissipationRemaining <= 0 then state:removeProjectile(index) end
        elseif projectile.slot and field then
            field:placeBody(projectile.slot, projectile.body)
            if component.guidance then field:getVelocity(projectile.slot, component.velocity) end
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
            and projectile.entity:get(require("Modules.Rendering.Components").PointLight)
            and projectile.entity:get(require("Modules.Rendering.Components").PointLight):getIntensity())
        or projectile.lightIntensity

    return true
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
