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
local Units = require("Shared.Units")

-- Cell size matched to typical weapon engagement range (~352 km max for railguns)
-- so standard queries touch a 3x3x3 cell neighborhood (27 cells), while wider
-- radii automatically fall back inside Rust ContactIndex.
local CONTACT_CELL = Units.km(360)

---@param a WeaponContact
---@param b WeaponContact
---@return boolean
local function byRecordId(a, b)
    return a.id < b.id
end

---@class (exact) FallbackContactIndex
---@field count integer
---@field px number[]
---@field py number[]
---@field pz number[]
---@field ids integer[]
---@field foundIds integer[]
---@field foundDist number[]
---@field foundCount integer
---@field clear fun(self: FallbackContactIndex, cellSize: number)
---@field add fun(self: FallbackContactIndex, idx: integer, x: number, y: number, z: number)
---@field getCount fun(self: FallbackContactIndex): integer
---@field query fun(self: FallbackContactIndex, x: number, y: number, z: number, radius: number): integer
---@field getFound fun(self: FallbackContactIndex, k: integer): integer
---@field getFoundDistance fun(self: FallbackContactIndex, k: integer): number

---Minimal fallback implementing the ContactIndex API for headless Lua tests
---that do not load libphx or install a ContactIndex shim.
---@return FallbackContactIndex
local function createFallbackContactIndex()
    ---@type number[]
    local px = {}
    ---@type number[]
    local py = {}
    ---@type number[]
    local pz = {}
    ---@type integer[]
    local ids = {}
    ---@type integer[]
    local foundIds = {}
    ---@type number[]
    local foundDist = {}
    ---@type FallbackContactIndex
    local fallback = {
        count = 0,
        px = px,
        py = py,
        pz = pz,
        ids = ids,
        foundIds = foundIds,
        foundDist = foundDist,
        foundCount = 0,
        clear = function(self, _)
            self.count = 0
            self.foundCount = 0
        end,
        add = function(self, idx, x, y, z)
            local n = self.count + 1
            self.count = n
            self.ids[n] = idx
            self.px[n] = x
            self.py[n] = y
            self.pz[n] = z
        end,
        getCount = function(self)
            return self.count
        end,
        query = function(self, x, y, z, radius)
            local fCount = 0
            if radius and radius >= 0 and radius == radius then
                local r2 = radius * radius
                local cpx, cpy, cpz, cids = self.px, self.py, self.pz, self.ids
                local fIds, fDist = self.foundIds, self.foundDist
                for i = 1, self.count do
                    local dx = cpx[i] - x
                    local dy = cpy[i] - y
                    local dz = cpz[i] - z
                    local d2 = dx * dx + dy * dy + dz * dz
                    if d2 <= r2 then
                        fCount = fCount + 1
                        fIds[fCount] = cids[i]
                        fDist[fCount] = math.sqrt(d2)
                    end
                end
                for i = 2, fCount do
                    local d = fDist[i]
                    local id = fIds[i]
                    local j = i - 1
                    while j >= 1 and (fDist[j] > d or (fDist[j] == d and fIds[j] > id)) do
                        fDist[j + 1] = fDist[j]
                        fIds[j + 1] = fIds[j]
                        j = j - 1
                    end
                    fDist[j + 1] = d
                    fIds[j + 1] = id
                end
            end
            self.foundCount = fCount
            return fCount
        end,
        getFound = function(self, k)
            return self.foundIds[k + 1] or 0
        end,
        getFoundDistance = function(self, k)
            return self.foundDist[k + 1] or math.huge
        end,
    }
    return fallback
end

---@return ContactIndex|FallbackContactIndex
local function createContactIndex()
    if ContactIndex and ContactIndex.Create then
        return ContactIndex.Create()
    end
    return createFallbackContactIndex()
end

---@class (exact) TurretRider
---@field shipBody RigidBody
---@field shipBodyComponent RigidBodyComponent
---@field root Entity
---@field turrets WeaponMount[]

---@param self WeaponCombatSystem
---@param world Physics
local function initWeaponCombatSystem(self, world)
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
    self.targetList = {}
    self.contactIndex = createContactIndex()
    self.frame = 0
    self.renderEntity = nil
    self.projectileScratch = {}
    -- Death explosions still burning (ExplosionEffectSystem removes them)
    self.explosions = {}
    self.explosionCount = 0 -- for each explosion's seed
end

---@class (exact) WeaponCombatSystem
---@field world Physics
---@field batteries WeaponBattery[]
---@field batteryCount integer
---@field riders TurretRider[]
---@field targets table<EntityId, WeaponContact> entity id -> its contact record
---@field targetList WeaponContact[] dense list of active records in targets (avoids pairs())
---@field contactIndex ContactIndex|FallbackContactIndex spatial grid of live targets rebuilt once per tick
---@field liveScratch WeaponContact[]|nil
---@field frame integer
---@field renderEntity Entity|nil
---@field projectileScratch WeaponProjectile[]
---@field explosions Entity[]
---@field explosionCount integer
---@overload fun(world: Physics): WeaponCombatSystem
local WeaponCombatSystem = Class("WeaponCombatSystem", initWeaponCombatSystem)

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

---The live contacts this frame, as stable candidate records, indexed in ContactIndex.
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
    local contactIndex = self.contactIndex
    if not contactIndex then
        contactIndex = createContactIndex()
        self.contactIndex = contactIndex
    end
    contactIndex:clear(CONTACT_CELL)

    local targets = self.targets
    local targetList = self.targetList
    local count = 0
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        local health = entity:get(CoreComponents.Health)
        local bodyComponent = entity:get(PhysicsComponents.RigidBody)
        local body = bodyComponent and bodyComponent:getRigidBody()
        if targetable:isEnabled() and body and not (health and health:isDestroyed()) then
            local entityId = entity.id
            local record = targets[entityId]
            local position = body:getPos()
            if not record or record.body ~= body then
                local team = targetable:getTeam()
                local sizeClass = targetable:getSizeClass()
                record = {
                    id = entityId,
                    trackKey = tostring(entityId),
                    entity = entity,
                    body = body,
                    enabled = true,
                    team = team,
                    sizeClass = sizeClass,
                    label = team .. ":" .. sizeClass,
                    position = Position(position.x, position.y, position.z),
                    velocity = Vec3f(0, 0, 0),
                    hasPosition = true,
                    healthFraction = 1.0,
                    frame = frame,
                }
                if targets[entityId] == nil then
                    targetList[#targetList + 1] = record
                else
                    for idx = 1, #targetList do
                        if targetList[idx].id == entityId then
                            targetList[idx] = record
                            break
                        end
                    end
                end
                targets[entityId] = record
            else
                local prevPos = record.position
                local velocity = record.velocity
                if not velocity then
                    velocity = Vec3f(0, 0, 0)
                    record.velocity = velocity
                end
                if prevPos and record.hasPosition and dt > 0 then
                    velocity.x = (position.x - prevPos.x) / dt
                    velocity.y = (position.y - prevPos.y) / dt
                    velocity.z = (position.z - prevPos.z) / dt
                else
                    velocity.x, velocity.y, velocity.z = 0, 0, 0
                end
                if prevPos then
                    prevPos.x = position.x
                    prevPos.y = position.y
                    prevPos.z = position.z
                else
                    record.position = Position(position.x, position.y, position.z)
                end
                record.hasPosition = true
                record.team = targetable:getTeam()
                record.sizeClass = targetable:getSizeClass()
            end
            local maxHealth = health and health:getMaxHealth() or 0
            -- Weakened contacts are attractive finishes (WeaponSystem:chooseBestTarget)
            record.healthFraction = (health and maxHealth > 0) and health:getCurrentHealth() / maxHealth or 1.0
            record.frame = frame
            record.exploded = nil -- alive (again): it explodes when it dies
            count = count + 1
            live[count] = record
            contactIndex:add(count, position.x, position.y, position.z)
        end
    end
    for index = #live, count + 1, -1 do
        live[index] = nil
    end
    local listLen = #targetList
    for i = listLen, 1, -1 do
        local rec = targetList[i]
        if rec.frame ~= frame then
            targets[rec.id] = nil
            targetList[i] = targetList[listLen]
            targetList[listLen] = nil
            listLen = listLen - 1
        end
    end
    return live
end

---The contacts one battery may engage (queried from ContactIndex within engagementRange).
---@param contactIndex ContactIndex|FallbackContactIndex
---@param battery WeaponBattery
---@param live WeaponContact[]
local function selectCandidates(contactIndex, battery, live)
    local candidates = battery.targetCandidates
    for index = #candidates, 1, -1 do
        candidates[index] = nil
    end
    local origin = battery.shipBody:getPos()
    local shipId = battery.ship.id
    local hostileTeams = battery.hostileTeams
    local batteryTeam = battery.team
    -- A contact the battery was told to attack whatever its team (the
    -- player attacking a ship that is not hostile: WeaponBattery.attackEntity)
    local attackId = battery.attackEntity and battery.attackEntity.id
    local attackEntities = battery.attackEntities
    local attackCount = attackEntities and #attackEntities or 0

    local foundCount = contactIndex:query(origin.x, origin.y, origin.z, battery.engagementRange)
    local outCount = 0
    for k = 0, foundCount - 1 do
        local idx = contactIndex:getFound(k)
        local record = live[idx]
        if record and record.id ~= shipId then
            ---@type boolean
            local engages
            if hostileTeams then
                engages = hostileTeams[record.team] == true
            else
                engages = batteryTeam == nil or record.team ~= batteryTeam
            end
            if not engages then
                if attackId and record.id == attackId then
                    engages = true
                elseif attackCount > 0 then
                    for j = 1, attackCount do
                        local ae = attackEntities[j]
                        if ae and ae.id == record.id then
                            engages = true
                            break
                        end
                    end
                end
            end
            if engages then
                outCount = outCount + 1
                candidates[outCount] = record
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
    local contactIndex = self.contactIndex
    for i = 1, #self.batteries do
        local battery = self.batteries[i]
        selectCandidates(contactIndex, battery, live)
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
    ProjectileSystem:refreshContacts(self.batteries)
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
    local targetList = self.targetList
    for i = 1, #targetList do
        local record = targetList[i]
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
    self.targetList = {}
    if self.contactIndex then
        self.contactIndex:clear(CONTACT_CELL)
    end
    self.projectileScratch = {}
    if self.renderEntity and self.renderEntity:isValid() then
        Registry:destroyEntity(self.renderEntity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
    self.renderEntity = nil
    ProjectileSystem:clear()
    WeaponTrackingSystem:clear()
end

return WeaponCombatSystem
