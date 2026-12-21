---Weapons in the game loop: runs every armed ship's WeaponBattery each frame.
---
---The game state owns one per game (`game.weaponCombat`) and calls it around
---the physics step:
---  preUpdate(dt)   before the physics step: refresh the target candidates
---                  (every live entity with a Targetable component and a rigid
---                  body), spread each battery's mounts over its contacts,
---                  move the turrets with their ships
---  update(dt)      right after the physics step, per battery:
---                  AIWeaponSystem -> WeaponTrackingSystem -> WeaponSystem
---  postUpdate(dt)  in the post-sim step, per battery:
---                  ProjectileSystem -> BeamSystem -> expired effect lights
---  clear()         when the scene goes: every battery's beams, projectiles
---                  and lights, the death explosions, and the projectile
---                  render entity
---
---A battery engages the Targetable contacts within its engagement range,
---except its own ship and contacts of its own team; a battery with
---`hostileTeams` (a faction's) engages only contacts of those teams. Ships
---without a Targetable component are never shot at.
---Batteries whose ship was destroyed are dropped on the next preUpdate.
---A contact that dies explodes where it was (Config.weapons.deathExplosion,
---by its size class); ExplosionEffectSystem ages the explosions and removes
---them when they are done, so the game loop must run it.
---Nothing runs while the game is paused (dt = 0).
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")
local AIWeaponSystem = require("Modules.Constructs.Systems.AIWeaponSystem")
local WeaponTrackingSystem = require("Modules.Constructs.Systems.WeaponTrackingSystem")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local BeamSystem = require("Modules.Constructs.Systems.BeamSystem")
local ExplosionEffectEntity = require("Modules.Constructs.Entities.ExplosionEffectEntity")
local Pulse = require("Modules.Constructs.Effects.Pulse")
local Sfx = require("Shared.Audio.Sfx")

---@class TurretRider
---@field shipBody RigidBody
---@field shipBodyComponent RigidBodyComponent
---@field root Entity
---@field turrets WeaponMount[]

---@class WeaponCombatSystem
---@field world Physics
---@field batteries WeaponBattery[]
---@field batteryCount integer
---@field riders TurretRider[]
---@field targets table<EntityId, WeaponContact> entity id -> its contact record
---@field activeTargets WeaponContact[] dense list of active contact records
---@field attackIdsScratch table<string, boolean>
---@field attackIdsKeys string[]
---@field liveScratch WeaponContact[]|nil
---@field frame integer
---@field renderEntity Entity|nil
---@field projectileScratch WeaponProjectile[]
---@field explosions Entity[]
---@field explosionCount integer
---@overload fun(world: Physics): WeaponCombatSystem
local WeaponCombatSystem = Class("WeaponCombatSystem", function(self, world)
    ---@cast self WeaponCombatSystem
    assert(world, "the weapon combat system needs the physics world")
    self.world = world
    self.batteries = {}
    self.batteryCount = 0 -- for unique capacitor owner keys
    -- Turrets that ride a ship without being in a battery (see addRiders)
    self.riders = {}
    -- Entity id -> target candidate record. Records (and their entity handles)
    -- live as long as their contact, so the weapon systems can compare them
    -- across frames.
    self.targets = {}
    self.activeTargets = {}
    self.attackIdsScratch = {}
    self.attackIdsKeys = {}
    self.frame = 0
    self.renderEntity = nil
    self.projectileScratch = {}
    -- Death explosions still burning (ExplosionEffectSystem removes them)
    self.explosions = {}
    self.explosionCount = 0 -- for each explosion's seed
end)

-- Module-local comparator so table.sort never allocates a closure per tick (FNEW).
---@param a WeaponContact
---@param b WeaponContact
---@return boolean
local function byRecordId(a, b)
    return a.id < b.id
end

---Run a battery from now on. Gives it the physics world and a capacitor
---owner key of its own.
---@param battery WeaponBattery
---@return WeaponBattery
function WeaponCombatSystem:addBattery(battery)
    self.batteryCount = self.batteryCount + 1
    battery.world = battery.world or self.world
    battery.capacitorOwnerKey = battery.capacitorOwnerKey
        or string.format("%s#%d", battery.name or "battery", self.batteryCount)
    table.insert(self.batteries, battery)
    self:ensureRenderEntity()
    return battery
end

---Stop running a battery and remove what it spawned (not its ship).
---@param battery WeaponBattery
function WeaponCombatSystem:removeBattery(battery)
    for index = #self.batteries, 1, -1 do
        if self.batteries[index] == battery then
            table.remove(self.batteries, index)
            battery:destroy()
            return
        end
    end
end

---Keep turrets that are in no battery on their ship: a tool's mount, an
---empty mount, or every mount of a ship flying unarmed. Turret bodies stay
---out of the physics world, so without this nothing moves them and they
---hang where the ship was when they were installed. `construction` is the
---ship's ArmedShipBuilder construction; mounts a battery already moves can
---be listed in `skipMountIds` (a set) and are left to it.
---@param construction ArmedShipConstruction
---@param skipMountIds table<string, boolean>|nil
---@return TurretRider|nil rider (pass to removeRiders), nil when nothing is left over
function WeaponCombatSystem:addRiders(construction, skipMountIds)
    local handle = construction and construction.shipHandle
    if not handle then return nil end
    ---@type WeaponMount[]
    local turrets = {}
    for _, turret in ipairs(construction.turrets or {}) do
        local mountId = turret.mountId
            or (turret.component and turret.component:getMountId())
        if turret.body and not (skipMountIds and mountId and skipMountIds[mountId]) then
            turrets[#turrets + 1] = turret
        end
    end
    if #turrets == 0 then return nil end
    ---@type TurretRider
    local rider = {
        shipBody = construction.shipBody,
        shipBodyComponent = handle.bodyComponent,
        root = construction.ship or handle.root,
        turrets = turrets,
    }
    self.riders[#self.riders + 1] = rider
    self:syncRider(rider)
    return rider
end

---@param rider TurretRider|nil from addRiders
function WeaponCombatSystem:removeRiders(rider)
    for index = #self.riders, 1, -1 do
        if self.riders[index] == rider then
            table.remove(self.riders, index)
        end
    end
end

---@private
---@return boolean alive false once the ship is gone
---@param rider TurretRider from addRiders
function WeaponCombatSystem:syncRider(rider)
    if not (rider.root and rider.root:isValid() and rider.shipBodyComponent and rider.shipBody) then
        return false
    end
    local parentRotation = rider.shipBody:getRot()
    for _, turret in ipairs(rider.turrets) do
        turret.body:setPos(rider.shipBodyComponent:toWorldScaled(
            turret.bodyLocalPosition or turret.localPosition))
        turret.body:setRot(parentRotation * turret.localRotation)
    end
    return true
end

---@private
function WeaponCombatSystem:syncAllRiders()
    for index = #self.riders, 1, -1 do
        if not self:syncRider(self.riders[index]) then
            table.remove(self.riders, index)
        end
    end
end

---@return WeaponBattery[]
function WeaponCombatSystem:getBatteries()
    return self.batteries
end

---Projectiles of all batteries, drawn by one render entity.
function WeaponCombatSystem:ensureRenderEntity()
    if self.renderEntity and self.renderEntity:isValid() then
        return
    end
    self.renderEntity = Entity.Create(
        "WeaponProjectileEffects",
        RenderingComponents.Render(function(_, blendMode)
            local projectiles = self:collectProjectiles()
            if #projectiles > 0 then
                Pulse.Render(projectiles, {
                    mode = blendMode,
                    eye = CameraManager:getEye(),
                })
            end
        end))
end

---@return WeaponProjectile[] the live projectiles of all batteries
function WeaponCombatSystem:collectProjectiles()
    local batteries = self.batteries
    if #batteries == 1 then
        return batteries[1].projectiles
    end
    local list = self.projectileScratch
    local count = 0
    for _, battery in ipairs(batteries) do
        for _, projectile in ipairs(battery.projectiles) do
            count = count + 1
            list[count] = projectile
        end
    end
    for index = #list, count + 1, -1 do
        list[index] = nil
    end
    return list
end

---The live contacts this frame, as stable candidate records.
---@param dt number
---@return WeaponContact[]
function WeaponCombatSystem:refreshTargets(dt)
    self.frame = self.frame + 1
    local frame = self.frame
    -- One list, refilled every frame (callers use it within the frame)
    local live = self.liveScratch
    if not live then
        live = {}
        self.liveScratch = live
    end
    local count = 0
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        local health = entity:get(CoreComponents.Health)
        local bodyComponent = entity:get(PhysicsComponents.RigidBody)
        local body = bodyComponent and bodyComponent:getRigidBody()
        if targetable:isEnabled() and body and not (health and health:isDestroyed()) then
            local record = self.targets[entity.id]
            if not record or record.body ~= body then
                record = {
                    id = entity.id,
                    trackKey = tostring(entity.id),
                    entity = entity,
                    body = body,
                    enabled = true,
                    team = targetable:getTeam(),
                    sizeClass = targetable:getSizeClass(),
                    label = targetable:getTeam() .. ":" .. targetable:getSizeClass(),
                    healthFraction = 1.0,
                    frame = frame,
                }
                self.targets[entity.id] = record
                self.activeTargets[#self.activeTargets + 1] = record
            end
            local position = body:getPos()
            local previous = record.position
            -- The record's own vector, updated in place: a new one per
            -- contact per frame was garbage for the collector
            local velocity = record.velocity
            if not velocity then
                velocity = Vec3f()
                record.velocity = velocity
            end
            if previous and dt > 0 then
                velocity.x = (position.x - previous.x) / dt
                velocity.y = (position.y - previous.y) / dt
                velocity.z = (position.z - previous.z) / dt
            else
                velocity.x, velocity.y, velocity.z = 0, 0, 0
            end
            record.position = position
            record.team = targetable:getTeam()
            record.sizeClass = targetable:getSizeClass()
            local maxHealth = health and health:getMaxHealth() or 0
            -- Weakened contacts are attractive finishes (WeaponSystem:chooseBestTarget)
            record.healthFraction = (health and maxHealth > 0) and health:getCurrentHealth() / maxHealth or 1.0
            record.frame = frame
            record.exploded = nil -- alive (again): it explodes when it dies
            count = count + 1
            live[count] = record
        end
    end
    for index = #live, count + 1, -1 do
        live[index] = nil
    end
    local active = self.activeTargets
    for index = #active, 1, -1 do
        local record = active[index]
        if record.frame ~= frame then
            if self.targets[record.id] == record then
                self.targets[record.id] = nil
            end
            local last = #active
            if index ~= last then
                active[index] = active[last]
            end
            active[last] = nil
        end
    end
    -- Registry iteration order is a hash order: sort for repeatable choices
    table.sort(live, byRecordId)
    return live
end

---The contacts one battery may engage.
---@param battery WeaponBattery
---@param live WeaponContact[]
---@param attackIdsScratch table<string, boolean>
---@param attackIdsKeys string[]
local function selectCandidates(battery, live, attackIdsScratch, attackIdsKeys)
    local candidates = battery.targetCandidates
    for index = #candidates, 1, -1 do
        candidates[index] = nil
    end
    local origin = battery.shipBody:getPos()
    local rangeSquared = battery.engagementRange * battery.engagementRange
    local shipId = battery.ship.id
    -- A contact the battery was told to attack whatever its team (the
    -- player attacking a ship that is not hostile: WeaponBattery.attackEntity)
    local attackId = battery.attackEntity and battery.attackEntity.id
    ---@type table<string, boolean>|nil
    local attackIds = nil
    local attackEntities = battery.attackEntities
    if attackEntities and #attackEntities > 0 then
        attackIds = attackIdsScratch
        for i = 1, #attackIdsKeys do
            attackIds[attackIdsKeys[i]] = nil
            attackIdsKeys[i] = nil
        end
        local keyCount = 0
        for i = 1, #attackEntities do
            local key = tostring(attackEntities[i].id)
            if not attackIds[key] then
                attackIds[key] = true
                keyCount = keyCount + 1
                attackIdsKeys[keyCount] = key
            end
        end
    end
    local hostileTeams = battery.hostileTeams
    local batteryTeam = battery.team
    local liveCount = #live
    local candCount = 0
    for i = 1, liveCount do
        local record = live[i]
        ---@type boolean
        local engages
        if hostileTeams then
            engages = hostileTeams[record.team] == true
        else
            engages = batteryTeam == nil or record.team ~= batteryTeam
        end
        if attackId and record.id == attackId then engages = true end
        if attackIds and attackIds[record.trackKey] then engages = true end
        if record.id ~= shipId and engages then
            local dx = record.position.x - origin.x
            local dy = record.position.y - origin.y
            local dz = record.position.z - origin.z
            if dx * dx + dy * dy + dz * dz <= rangeSquared then
                candCount = candCount + 1
                candidates[candCount] = record
            end
        end
    end
end

---Before the physics step: target candidates, per-mount targets, turrets.
---@param dt number
function WeaponCombatSystem:preUpdate(dt)
    self:syncAllRiders()
    if dt <= 0 or #self.batteries == 0 then
        return
    end
    for index = #self.batteries, 1, -1 do
        local battery = self.batteries[index]
        if not battery:isValid() then
            Log.Warn("WeaponCombatSystem: the ship of %s is gone, dropping its battery", battery.name)
            table.remove(self.batteries, index)
            battery:destroy()
        end
    end
    local live = self:refreshTargets(dt)
    local batteries = self.batteries
    local attackIdsScratch = self.attackIdsScratch
    local attackIdsKeys = self.attackIdsKeys
    for i = 1, #batteries do
        local battery = batteries[i]
        selectCandidates(battery, live, attackIdsScratch, attackIdsKeys)
        battery:assignTargets(dt)
        battery:syncTurretTransforms()
    end
end

---Right after the physics step, before `update`: put every battery's turrets
---back on their ships. preUpdate places them before the physics step, so a
---ship the physics moved (the player's) would otherwise carry its turrets one
---step behind, far behind under travel drive.
function WeaponCombatSystem:syncTurrets()
    for _, battery in ipairs(self.batteries) do
        if battery:isValid() then
            battery:syncTurretTransforms()
        end
    end
    self:syncAllRiders()
end

---Right after the physics step: target choice and trigger, aim, firing.
---@param dt number
function WeaponCombatSystem:update(dt)
    if dt <= 0 then
        return
    end
    WeaponTrackingSystem:advance(dt)
    for _, battery in ipairs(self.batteries) do
        AIWeaponSystem:update(battery, dt)
        WeaponTrackingSystem:update(battery, dt)
        WeaponSystem:update(battery, dt)
    end
    self:explodeDestroyedTargets()
end

---Post-sim step: shots in flight, beams, expired effect lights.
---@param dt number
function WeaponCombatSystem:postUpdate(dt)
    if dt <= 0 then
        return
    end
    ProjectileSystem:refreshContacts()
    ProjectileSystem:step(dt)
    for _, battery in ipairs(self.batteries) do
        ProjectileSystem:update(battery, dt)
        BeamSystem:update(battery, dt)
        battery:pruneLightEffects()
    end
    ProjectileSystem:publishLights()
    self:explodeDestroyedTargets()
    for index = #self.explosions, 1, -1 do
        if not self.explosions[index]:isValid() then
            table.remove(self.explosions, index)
        end
    end
end

---A death explosion for every contact that died since the last check, where
---it is now (its body is still there: whoever owns the contact removes it
---later). Each contact explodes once.
function WeaponCombatSystem:explodeDestroyedTargets()
    ---@type WeaponContact[]|nil
    local dead
    local active = self.activeTargets
    for i = 1, #active do
        local record = active[i]
        if not record.exploded and record.entity:isValid() then
            local health = record.entity:get(CoreComponents.Health)
            if health and health:isDestroyed() then
                record.exploded = true
                dead = dead or {}
                dead[#dead + 1] = record
            end
        end
    end
    if not dead then
        return
    end
    -- Same seeds in the same order on every run
    table.sort(dead, byRecordId)
    local presets = Config.weapons.deathExplosion
    for _, record in ipairs(dead) do
        local preset = presets[record.sizeClass]
        if preset then
            local pos = record.body:getPos()
            self.explosionCount = self.explosionCount + 1
            local baseSeed = self.explosionCount * 7919
            self.explosions[#self.explosions + 1] = ExplosionEffectEntity(baseSeed, {
                position = Position(pos.x, pos.y, pos.z),
                size = preset.size,
                duration = preset.duration,
                flare = true,
                lightIntensity = preset.lightIntensity,
                lightRadius = preset.lightRadius,
            })

            -- Offset secondary hull-breach detonations for medium+ hulls
            local secondaryCount = preset.secondary or 0
            for s = 1, secondaryCount do
                local sSeed = baseSeed + s * 3571
                local a1 = (sSeed % 360) * (math.pi / 180)
                local a2 = ((sSeed * 13) % 360) * (math.pi / 180)
                local off = preset.size * (0.28 + 0.14 * s)
                local ox = math.cos(a1) * math.cos(a2) * off
                local oy = math.sin(a2) * off
                local oz = math.sin(a1) * math.cos(a2) * off
                self.explosions[#self.explosions + 1] = ExplosionEffectEntity(sSeed, {
                    position = Position(pos.x + ox, pos.y + oy, pos.z + oz),
                    size = preset.size * (0.58 - 0.06 * s),
                    duration = preset.duration * (0.78 + 0.08 * s),
                    flare = false,
                    lightIntensity = preset.lightIntensity * 0.45,
                    lightRadius = preset.lightRadius * 0.65,
                })
            end

            Sfx.playExplosion(pos, record.sizeClass)
            CameraImpulse.emit("explosion", nil, pos, record.sizeClass)
        end
    end
end

---Remove every battery (with its beams, projectiles and lights, not its ship),
---the death explosions and the projectile render entity. The system can be
---used again afterwards.
function WeaponCombatSystem:clear()
    self.riders = {}
    for index = #self.batteries, 1, -1 do
        self.batteries[index]:destroy()
        self.batteries[index] = nil
    end
    for _, explosion in ipairs(self.explosions) do
        if explosion:isValid() then
            Registry:destroyEntity(explosion, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
    self.explosions = {}
    self.targets = {}
    self.activeTargets = {}
    self.attackIdsScratch = {}
    self.attackIdsKeys = {}
    self.projectileScratch = {}
    if self.renderEntity and self.renderEntity:isValid() then
        Registry:destroyEntity(self.renderEntity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
    self.renderEntity = nil
    ProjectileSystem:clear()
    WeaponTrackingSystem:clear()
end

return WeaponCombatSystem
