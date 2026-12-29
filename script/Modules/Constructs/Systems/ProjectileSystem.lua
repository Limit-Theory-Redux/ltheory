---Projectiles: every battery's shots in flight stepped as one batch in a `ShotField` (movement,
---guidance, the sweep against the contacts, lifetimes), then what the hits do here (shields, damage,
---impact effects) and the shots' bodies and fades.
---
---A guided shot (a missile) is a contact too: from launch it has a light entity of its own, a
---`Targetable` of the munition size class, a little `Health` and a `FieldBody` on its slot, but no
---physics body, render or light component (it is drawn and lit from its record). So other ships' shots
---and beams strike it, and one destroyed that way bursts where it is. Its entity goes when it leaves the
---field, and is never saved. One whose target hides from it under a cloak loses it (`loseCloaked`) and flies
---straight on.
---
---Runs after WeaponSystem:update in the tick order owned by the host
---state's Sim handler (see AIWeaponSystem.lua header).
---@class ProjectileSystem
local PhysicsComponents = require("Modules.Physics.Components")
local CloakedTargets = require("Modules.Constructs.Managers.CloakedTargets")
local Registry = require("Core.ECS.Registry")
local SizeDamage = require("Shared.Combat.SizeDamage")
local GunSize = require("Shared.Helpers.GunSize")
local HullSide = require("Shared.Helpers.HullSide")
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
}
local LightManager = require("Modules.Rendering.Managers.LightManager")
local CombatEvents = require("Shared.Helpers.CombatEvents")
local DamageChain = require("Shared.Helpers.DamageChain")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EMPTY = {}
local clearTable = require("table.clear")
-- Where a shot was at the start and the end of the step it struck in (read in `strike`, kept by nobody).
local scratchFrom, scratchTo = Position(), Position()

local SHOT_HIT = 1 -- A `ShotField` event's kind; any other is a shot that ran out.

---A shot: what it does and how it looks. It is no entity: while it flies, where it is and how it
---moves are the shot field's (`slot`); its record (`ProjectileSystem:newShot`) keeps where it is.
---@class Shot
---@field source Entity|nil the mount that fired it
---@field sourceShip Entity|nil that mount's ship: never hit
---@field velocity Vec3f its velocity (a guided shot's kept up to date while it steers)
---@field damage number
---@field lifetime number seconds it flies
---@field guidance table|nil the effect's guidance: it homes on `targetEntity`
---@field guidanceFuel number|nil seconds it steers
---@field targetBody RigidBody|nil
---@field targetEntity Entity|nil
---@field visual table the effect's visual
---@field dissipationDuration number seconds it fades where it stopped
---@field origin Position where it was fired: a shield it left from inside never stops it
---@field shieldMultiplier number|nil how hard it hits shields, against its damage
---@field hullMultiplier number|nil and hulls
---@field mountRole string|nil the role of the mount that fired it (`SizeDamage`)
---@field seed number its look's noise phase (`ProjectileRenderSystem`)
---@field glow number how large it is, against its visual's size: its gun's (`GunSize.shot`)
---@field gunScale number|nil the scale of the gun it left: its hits' size (`GunSize.hit`)
---@field slot integer|nil its slot in the shot field while it flies
---@field fade number|nil 1 to 0 as it fades
local Shot = {}
Shot.__index = Shot

function Shot:getDamage()
    return self.damage
end

function Shot:getSource()
    return self.source
end

---A shot's record: the shot (`component`), where it is (`pos`, updated from the field), its light
---(`light`), what it was fired from (`mountId`, `shotSerial`), and, once launched, its battery and
---slot, and for a guided shot its contact (`entity`). Every record is in `ProjectileSystem.shots` from
---`launch` until its battery removes it.
---@param config table source, sourceShip, position, velocity, damage, lifetime, guidance, targetBody,
---  targetEntity, visual, seed, shieldMultiplier, hullMultiplier, mountRole, mountId, shotSerial,
---  gunScale (the scale of the gun it leaves)
---@return table
function ProjectileSystem:newShot(config)
    local visual = config.visual or {}
    local p = config.position
    local guidance = config.guidance
    local shot = setmetatable({
        source = config.source,
        sourceShip = config.sourceShip,
        velocity = config.velocity,
        damage = config.damage or 0,
        lifetime = config.lifetime or 0,
        guidance = guidance,
        guidanceFuel = guidance and guidance.fuelLifetime or nil,
        targetBody = config.targetBody,
        targetEntity = config.targetEntity,
        visual = visual,
        dissipationDuration = math.max(0, visual.dissipationDuration or 0),
        origin = Position(p.x, p.y, p.z),
        shieldMultiplier = config.shieldMultiplier,
        hullMultiplier = config.hullMultiplier,
        mountRole = config.mountRole,
        seed = config.seed or 0,
        glow = GunSize.shot(config.gunScale, visual.grows),
        gunScale = config.gunScale,
    }, Shot)
    local pos = Position(p.x, p.y, p.z)
    return {
        component = shot,
        pos = pos,
        light = {
            color = visual.lightColor,
            radius = (visual.lightRadius or 0) * GunSize.glow(config.gunScale),
            intensity = visual.lightIntensity or 1,
            dim = 1,
        },
        mountId = config.mountId,
        shotSerial = config.shotSerial,
    }
end

---The shots in flight of every battery, stepped as one batch (`ShotField`: movement, guidance,
---the sweep against the contacts, lifetimes); each live shot's record by its slot there.
---@return ShotField
function ProjectileSystem:field()
    if not self.shotField then
        self.shotField = ShotField.Create()
        self.shotOf = {}
        self.recordOf = {}
        self.aimedAt = {}
        self.shots = {}
        LightManager:addLightSource(self)
    end
    return self.shotField
end

---Every shot, flying or fading, of every battery (records, see `newShot`): read it, don't keep it.
---@return table[]
function ProjectileSystem:allShots()
    return self.shots or EMPTY
end

---The guided shots in flight homing on the entity with `id`, as the keys of a set (records, see
---`newShot`): read it, don't keep it.
---@param id integer
---@return table<table, boolean>
function ProjectileSystem:homingOn(id)
    return self.aimedAt and self.aimedAt[id] or EMPTY
end

---Whether a guided shot in flight still steers: it has its target and fuel left.
---@param record table
---@return boolean
function ProjectileSystem:steers(record)
    return record.slot ~= nil and self.shotField ~= nil and self.shotField:isSteering(record.slot)
end

---@param self ProjectileSystem
---@param record table A guided shot's: it homes on its target no more
local function forgetTarget(self, record)
    local aimed = record.homesOn and self.aimedAt and self.aimedAt[record.homesOn]
    if aimed then
        aimed[record] = nil
        if next(aimed) == nil then self.aimedAt[record.homesOn] = nil end
    end
    record.homesOn = nil
end

---The guided shots in flight that can't find their target any more, for its cloak (`CloakedTargets`): they stop
---steering for good, and fly on as they fly now.
function ProjectileSystem:loseCloaked()
    for id, records in pairs(self.aimedAt) do
        local target = CloakedTargets.isCloaked(id) and self.contactById and self.contactById[id]
        for record in pairs(target and records or EMPTY) do
            local p = record.pos
            local dx, dy, dz = target.x - p.x, target.y - p.y, target.z - p.z
            if CloakedTargets.hides(id, record.entity.id, math.sqrt(dx * dx + dy * dy + dz * dz)) then
                self.shotField:setGuidance(record.slot, 0, 0, 0, 0, 0, 0)
                forgetTarget(self, record)
            end
        end
    end
end

---A battery's new shot (`newShot`'s record) flies from now on: into the field, with what it hits and
---how it homes.
---@param battery WeaponBattery
---@param record table
function ProjectileSystem:launch(battery, record)
    local field = self:field()
    local c = record.component
    local p, v = record.pos, c.velocity
    local guidance = c.guidance
    local target = c.targetEntity
    local slot = field:add(p.x, p.y, p.z, v.x, v.y, v.z, c.lifetime,
        c.source and c.source.id or 0, c.sourceShip and c.sourceShip.id or 0,
        guidance and target and target.id or 0, guidance and guidance.proximityRadius or 0)
    if guidance then
        field:setGuidance(slot, guidance.maximumTurnRate or math.rad(45),
            guidance.maximumAcceleration or guidance.thrust or 0, guidance.maximumSpeed or 0,
            guidance.seekerLeadTime or 0.35, guidance.leastLeadTime or Config.weapons.munition.leastLeadS,
            c.guidanceFuel or -1)
    end
    record.slot, record.battery = slot, battery
    c.slot = slot
    self.shotOf[slot] = record
    if guidance then
        record.entity = self:munitionContact(field, slot, c, guidance)
        self.recordOf[record.entity.id] = record
        if target then
            local aimed = self.aimedAt[target.id] or {}
            aimed[record] = true
            self.aimedAt[target.id], record.homesOn = aimed, target.id
        end
    end
    local shots = self.shots
    shots[#shots + 1] = record
    record.index = #shots
end

---The contact a guided shot is while it flies: an entity on its slot (`FieldBody`) on its launcher's
---team (`FactionManager:shotTeam`), in the munition size class, with a little health
---(`Config.weapons.munition`, or the guidance's own `hitPoints` and `contactRadius`, in metres).
---@param field ShotField
---@param slot integer
---@param shot Shot
---@param guidance table
---@return Entity
function ProjectileSystem:munitionContact(field, slot, shot, guidance)
    local munition = Config.weapons.munition
    local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
    local radius = ScaleConfig:toGameUnits(guidance.contactRadius or munition.radius, "starSystem")
    local launcher = shot.sourceShip or shot.source
    local targetable = launcher and launcher:isValid() and launcher:get(Components.Constructs.Targetable)
    local entity = Registry:createEntity()
    local team = require("Modules.Factions.Managers.FactionManager"):shotTeam(targetable and targetable:getTeam())
    Registry:add(entity, Components.Constructs.Targetable(team, munition.sizeClass))
    Registry:add(entity, Components.Core.Health(guidance.hitPoints or munition.hitPoints))
    Registry:add(entity, PhysicsComponents.FieldBody(field, slot, field:getGeneration(slot), radius))
    return entity
end

---A shot leaves the field (it is gone, or it fades where it stopped), and its contact with it.
---@param record table
function ProjectileSystem:release(record)
    local slot = record.slot
    if slot and self.shotField then
        self.shotField:remove(slot)
        self.shotOf[slot] = nil
    end
    local entity = record.entity
    if entity then
        record.entity = nil
        self.recordOf[entity.id] = nil
        if Registry:hasEntity(entity) then Registry:destroyEntity(entity) end
    end
    forgetTarget(self, record)
    record.slot = nil
    if record.component then record.component.slot = nil end
end

---A shot is gone (its battery removed it): out of the field and of `shots`.
---@param record table
function ProjectileSystem:forget(record)
    self:release(record)
    local shots, i = self.shots, record.index
    if shots and i and shots[i] == record then
        local last = shots[#shots]
        shots[i], last.index = last, i
        shots[#shots] = nil
    end
    record.index = nil
end

---Every shot gone at once (the system is left): each battery drops its own, and the field starts
---empty.
function ProjectileSystem:clear()
    local shots = self.shots
    if shots then
        for i = #shots, 1, -1 do
            local record = shots[i]
            if record and record.battery then record.battery:removeProjectileRecord(record) end
        end
    end
    self.shotField, self.shotOf, self.shots, self.contacts, self.contactById = nil, nil, nil, nil, nil
    self.aimedAt = nil
end

---The lights of the shots (`LightManager:addLightSource`): each at its shot, dimming as it fades.
---@param lights table[]
---@param append function
function ProjectileSystem:appendLights(lights, append)
    local shots = self.shots
    if not shots then return end
    for i = 1, #shots do
        local record = shots[i]
        local light = record.light
        if light.color then
            append(lights, record.shotSerial or 0, record.pos, light.color, light.radius, light.intensity, true,
                light.dim, 1, 1)
        end
    end
end

---How far a shot in flight has flown (nil once it has stopped).
---@param component Shot
---@return number|nil
function ProjectileSystem:flown(component)
    return component.slot and self.shotField and self.shotField:getFlown(component.slot)
end

---Gathers the contacts shots and beams can hit this frame, from the contact index (`ContactIndex`) read
---again after the physics step: the enabled ones with a body, and the missiles in flight (`source`
---"field"), each with its position, radius and health, and hands them to the shot field. A missile is
---handed over where it will be after the field's next step of `dt` seconds, as a body is after the
---physics step, and as its launcher's, whose shots pass it. A field with no shot in it gets none.
---@param dt number|nil the field's next step (0 if not given)
---@return ContactRow[] contacts
function ProjectileSystem:refreshContacts(dt)
    local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
    local field = self:field()
    field:clearContacts()
    local inFlight = next(self.shotOf) ~= nil
    local rows, count = ContactIndex:all()
    -- The frame's lists are the system's own, filled anew each time.
    local contacts, byId = self.contacts or {}, self.contactById or {}
    clearTable(contacts)
    clearTable(byId)
    for i = 1, count do
        local row = rows[i]
        local munition = row.source == "field" and self.recordOf[row.id]
        if row.enabled and (row.source == "body" or munition) then
            contacts[#contacts + 1] = row
            byId[row.id] = row
        end
        if inFlight and row.enabled and (row.source == "body" or munition) then
            -- Its hull read now: it may have been destroyed since the index read the contacts.
            local whole = not (row.health and row.health:isDestroyed())
            if munition then
                local launcher = munition.component.sourceShip or munition.component.source
                local ahead = dt or 0
                field:addContact(row.id, row.x + row.vx * ahead, row.y + row.vy * ahead, row.z + row.vz * ahead,
                    row.vx, row.vy, row.vz, row.radius, whole, launcher and launcher.id or 0)
            else
                field:addContact(row.id, row.x, row.y, row.z, row.vx, row.vy, row.vz, row.radius, whole, 0)
            end
        end
    end
    self.contacts, self.contactById = contacts, byId
    return contacts
end

---A shot stopped (it struck, or ran out): it fades where it is, or is gone.
---@param record table
local function stop(self, record)
    if record.slot then self.shotField:getPos(record.slot, record.pos) end
    self:release(record)
    if not self:beginDissipation(record) then
        record.battery:removeProjectileRecord(record)
    end
end

---Where a missile that reached `entity` at `at` strikes its hull: its fuse, and the sphere round a long hull, go off
---clear of the plates.
---@param record table
---@param entity Entity
---@param at Position
---@return Position
local function platesOf(record, entity, at)
    local world, rbc = record.battery.world, entity:get(PhysicsComponents.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not world or not body then return at end
    return HullSide.platesAt(world, body, rbc:getRadius(), at, record.component.velocity)
end

---What a shot that reached `entity` does: a shield up stops it at its bubble, wherever in the step it
---crosses it, else the shot flies on till its hull (its contact's sphere, round the hull's farthest
---reach, is wider than the bubble in places). Its damage goes down the `DamageChain`. The hit is reported
---(`DamageEvents`) with what the shield absorbed: a shot a shield stopped is a hit too, as a beam's is.
---Returns whether the shot struck, and whether that destroyed its contact.
local function strike(self, field, i, record, entity)
    local component = record.component
    -- Destroyed by an earlier shot this step: it is passed by.
    local impactHealth = entity:get(Components.Core.Health)
    if impactHealth and impactHealth:isDestroyed() then return false, false end
    local from, to, at = scratchFrom, scratchTo, Position()
    field:getEventFrom(i, from)
    field:getEventTo(i, to)
    field:getEventAt(i, at)
    local Shields = require("Modules.Constructs.Systems.ShieldSystem")
    local onShield = Shields:surface(entity.id, from, to, component.origin)
    if not onShield and Shields:guards(entity.id, component.origin) then return false, false end
    local hitPosition = onShield or component.guidance and platesOf(record, entity, at) or at
    field:setPos(record.slot, hitPosition.x, hitPosition.y, hitPosition.z)
    if not impactHealth then
        self:spawnImpactEffect(record.battery, component.visual, hitPosition, false, entity.id, component:getDamage(),
            component.gunScale)
        return true, false
    end
    -- Large ships take less from some mounts (`SizeDamage`), whatever the layer it hits.
    local totalDamage = component:getDamage() * SizeDamage.shareOn(component.mountRole, entity)
    local absorbed, armor, hull = DamageChain.deal(entity, totalDamage, not onShield, component.shieldMultiplier,
        component.hullMultiplier, hitPosition)
    DamageEvents:report(entity.id, component:getSource(), absorbed + armor + hull, absorbed)
    -- Impact effect: shield shimmer or hull strike, from the projectile visual's impact def.
    local battery = record.battery
    self:spawnImpactEffect(battery, component.visual, hitPosition, absorbed > 0, entity.id, totalDamage,
        component.gunScale)
    battery.lastImpact = { shotSerial = record.shotSerial, mountId = record.mountId, position = hitPosition }
    if impactHealth:isDestroyed() then
        Log.Info("WeaponSystem projectile destroyed target entity " .. tostring(entity.id))
    end
    return true, impactHealth:isDestroyed()
end

---Whether a missile's contact has been destroyed (struck by a shot or a beam).
---@param record table
---@return boolean
local function destroyedMunition(record)
    local entity = record.entity
    if not entity or not Registry:hasEntity(entity) then return false end
    local health = entity:get(Components.Core.Health)
    return health ~= nil and health:isDestroyed()
end

---Steps every shot in flight `dt` seconds as one batch, after the physics step (`refreshContacts`
---first): hits and expiries come back as events. A shot that struck stops where it struck; a battery
---whose shot destroyed a contact hears of it (`onTargetDestroyed`) once.
---@param dt number
function ProjectileSystem:step(dt)
    local field = self:field()
    self:loseCloaked()
    local n = field:step(dt)
    if n == 0 then return end
    local destroyedBy, shotOf, byId = nil, self.shotOf, self.contactById or {}
    for i = 0, n - 1 do
        local record = shotOf[field:getEventSlot(i)]
        if record and destroyedMunition(record) then
            -- A missile shot down earlier this step bursts where it is.
            stop(self, record)
        elseif record then
            if field:getEventKind(i) == SHOT_HIT then
                local contact = byId[tonumber(field:getEventContact(i))]
                local struck, destroyed = false, false
                if contact then struck, destroyed = strike(self, field, i, record, contact.entity) end
                -- A missile struck down on the way is its battery's news only if it was the target.
                local news = not self.recordOf[contact.id] or contact.entity == record.component.targetEntity
                if destroyed and news then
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

---A battery's shots after the batch step: those in flight take where they are from the field (a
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
            -- Its head and its light fade with it (`ProjectileRenderSystem`, `appendLights`).
            component.fade = fraction
            local light = projectile.light
            light.dim = fraction
            if projectile.dissipationRemaining <= 0 then state:removeProjectile(index) end
        elseif projectile.slot and field and destroyedMunition(projectile) then
            -- A missile shot down (a beam's, after the batch step) bursts where it is.
            stop(self, projectile)
        elseif projectile.slot and field then
            field:getPos(projectile.slot, projectile.pos)
            if component.guidance then field:getVelocity(projectile.slot, component.velocity) end
        end
    end
end

---A shot that stopped begins to fade where it is, if its look fades; false if it is simply gone.
---@param projectile table
---@return boolean
function ProjectileSystem:beginDissipation(projectile)
    if projectile.dissipating then
        return true
    end

    local duration = projectile.component.dissipationDuration
    if duration <= 0 then
        return false
    end

    projectile.dissipating = true
    projectile.dissipationDuration = duration
    projectile.dissipationRemaining = duration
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
---@param gunScale number|nil The scale of the gun it left, which the burst follows too (`GunSize`)
function ProjectileSystem:spawnImpactEffect(state, visual, position, shieldUp, targetId, damage, gunScale)
    CombatEvents:impact(targetId, position, shieldUp, damage, false)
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

return ProjectileSystem()
