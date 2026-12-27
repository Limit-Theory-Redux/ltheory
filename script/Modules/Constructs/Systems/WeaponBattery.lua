---One armed ship's weapons at run time.
---
---The weapon systems (AIWeaponSystem, WeaponTrackingSystem, WeaponSystem,
---ProjectileSystem, BeamSystem) keep no state of their own: they are called
---with a duck-typed `state` that they read and write. A WeaponBattery is that
---state for one ship: its weapon control, targeting, tracking and capacitor
---components, its turrets, the line-of-sight obstacles, the live beams and
---projectiles, the target candidates and the per-mount target assignment;
---plus the callbacks the systems call (spawnBeam, spawnProjectile, removeBeam,
---removeProjectile, onTargetDestroyed).
---
---A battery is built from an ArmedShipBuilder construction and run by a
---WeaponCombatSystem, which feeds it target candidates and calls the systems
---in order each frame. The battery never destroys its ship: the ship is a
---ConstructManager handle owned by whoever built it.
local Registry = require("Core.ECS.Registry")
local FieldMark = require("Shared.Helpers.FieldMark")
local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ConstructEntities = require("Modules.Constructs.Entities")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local CombatPower = require("Shared.Combat.CombatPower")
local LightGuns = require("Shared.Combat.LightGuns")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CombatEvents = require("Shared.Helpers.CombatEvents")
local Rendering = require("Modules.Rendering.Components")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local clearTable = require("table.clear")

-- Values a call works with and nobody keeps.
local scratchPos, scratchRot, scratchLocal, scratchOffset = Position(), Quat(), Vec3f(), Vec3f()
local scratchBase, scratchAim, scratchTurned = Quat(), Quat(), Quat()

-- Ships at least this big (bounding radius, metres) test their own hull in their batteries' line of
-- sight; smaller ones leave it out and rely on their turrets' arcs.
local SELF_OCCLUSION_MIN_RADIUS_M = 400

-- Where surface target points wander and how far they may face away from the
-- shooter (see AimField).
local DEFAULT_TARGET_POINT = {
    motionAmplitude = 0.08,
    motionFrequency = 0.60,
}

-- The engagement range is this many times the longest weapon range: contacts
-- further out are not tracked at all.
local ENGAGEMENT_RANGE_FACTOR = 2.0

---@class WeaponBatteryOptions
---@field name string|nil shown in logs and overlays (default: "battery")
---@field team string|nil contacts of this Targetable team are not engaged
---@field aiActive boolean|nil the weapon AI picks targets and fires (default: the control's own setting)
---@field targetPoint table|nil {motionAmplitude, motionFrequency, minFacingDot} for surface target points
---@field engagementRange number|nil contacts further away are ignored (default: twice the longest weapon range)
---@field aiConfig table|nil AIWeaponSystem config override {targetRange, defaultMode, modeBySizeClass}
---@field aiTargetRotationInterval number|nil seconds between AI focus target rotations (default 8)

---@class WeaponBattery
---@field name string
---@field construction ArmedShipConstruction
---@field ship Entity
---@field shipBody RigidBody
---@field world Physics|nil set by WeaponCombatSystem:addBattery
---@field capacitorOwnerKey string|nil unique per battery, set by WeaponCombatSystem:addBattery
---@field projectiles table[]
---@field beams table[]
---@field lightEffects Entity[]
---@field targetCandidates table[]
---@overload fun(construction: ArmedShipConstruction, options: WeaponBatteryOptions|nil): WeaponBattery
local WeaponBattery = Class("WeaponBattery", function(self, construction, options)
    assert(type(construction) == "table" and construction.shipHandle,
        "a weapon battery needs an armed ship construction (ArmedShipBuilder:build)")
    options = options or {}

    self.name = options.name or "battery"
    self.construction = construction
    self.team = options.team
    self.ship = construction.ship
    self.shipHandle = construction.shipHandle
    self.shipBody = construction.shipBody
    self.shipBodyComponent = construction.shipHandle.bodyComponent
    self.radius = math.max(construction.shipRadius or 0, 0.0001)
    -- Its hull as drawn (its render's first mesh, which its body is built from): what its mounts'
    -- lines of fire must not cross (`WeaponSystem:lineOfFireBlock`).
    local render = construction.ship and construction.ship:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    self.hullMesh = type(meshes) == "table" and meshes[1] and meshes[1].mesh or nil

    -- The state the weapon systems read
    self.capitalBody = construction.shipBody
    self.control = construction.control
    self.targeting = construction.targeting
    self.weaponTrackingComponent = construction.weaponTrackingComponent
    self.weaponCapacitor = construction.capacitor
    self.turrets = construction.turrets
    self.turretsById = construction.turretsById
    self.mountIds = construction.mountIds
    self.mountCount = #construction.mountIds
    self.weapon = construction.defaultWeapon
    self.aiWeaponCombatRole = construction.defaultWeapon and construction.defaultWeapon.combatRole
    self.aiConfig = options.aiConfig
    self.aiTargetRotationInterval = options.aiTargetRotationInterval
    self.targetPointOptions = options.targetPoint or DEFAULT_TARGET_POINT
    -- A large ship's own hull can stand between a battery and its target (a superstructure, a
    -- turret on the far side), so its line of sight tests the hull. A small ship's can't, past what
    -- its turrets' arcs already forbid: its line of sight leaves the ship out, one ray in the engine.
    if self.radius >= ScaleConfig:toGameUnits(SELF_OCCLUSION_MIN_RADIUS_M, "starSystem") then
        self.losObstacles = {
            -- No fixed position: the hull test follows the ship's body.
            { body = construction.shipBody, kind = "hull", radius = self.radius },
        }
    else
        self.losObstacles = {}
        self.losIgnoreBody = construction.shipBody
    end
    self.projectiles = {}
    self.beams = {}
    self.lightEffects = {}
    self.lastShotOrder = {}
    self.targetCandidates = {}

    -- Per-mount combat role, for spreading the mounts over the contacts
    self.weaponRoleByMount = {}
    for _, loadout in ipairs(construction.loadout or {}) do
        if loadout.mountId and loadout.weapon then
            self.weaponRoleByMount[loadout.mountId] = loadout.weapon.combatRole
        end
    end

    -- Its light guns (`LightGuns`) by mount, those of one weapon together: `gun`, and `pool`, the candidates it takes
    -- on (`findLightTargets`).
    self.lightGuns, self.lightGroups = {}, {}
    local groupOf = {}
    for _, turret in ipairs(self.turrets) do
        local weapon = WeaponSystem:resolveWeapon(turret.component)
        local gun = weapon and LightGuns.gunOf(weapon, turret.mountRole)
        if gun then
            local group = groupOf[weapon]
            if not group then
                group = { gun = gun, pool = {} }
                groupOf[weapon] = group
                self.lightGroups[#self.lightGroups + 1] = group
            end
            self.lightGuns[turret.mountId] = group
        end
    end

    local longestRange = self.weapon and self.weapon.range or 0
    for _, turret in ipairs(self.turrets) do
        local weapon = WeaponSystem:resolveWeapon(turret.component)
        longestRange = math.max(longestRange, weapon and weapon.range or 0)
    end
    self.longestRange = longestRange
    self.engagementRange = options.engagementRange or longestRange * ENGAGEMENT_RANGE_FACTOR

    self.manualTrigger = false
    if options.aiActive ~= nil then
        self:setAIActive(options.aiActive)
    end
end)

---False once the ship is gone (its construct was destroyed).
---@return boolean
function WeaponBattery:isValid()
    return self.ship ~= nil and self.ship:isValid()
end

---@return boolean
function WeaponBattery:isAIActive()
    return self.control:isActive()
end

---Turn the weapon AI on (it picks the focus target, the fire mode and holds
---the trigger) or off (the turrets keep tracking; `setTriggerHeld` fires).
---@param active boolean
function WeaponBattery:setAIActive(active)
    active = active == true
    self.control:setActive(active)
    if self.targeting then
        self.targeting:setAutoAcquireEnabled(active)
    end
    self.control:setSequenceIndex(1)
    self.manualTrigger = false
    self.control:setTriggerHeld(false)
    -- No stale focus from the other mode
    self.weaponTargetEntity = nil
    self.weaponTargetBody = nil
end

---The fire mode while the AI is off (the AI picks its own).
---@param mode integer Enums.Weapon.FireMode
function WeaponBattery:setFireMode(mode)
    if self.control:isActive() then
        return
    end
    self.control:setMode(mode)
    self.control:setSequenceIndex(1)
end

---Hold or release the trigger while the AI is off. Releasing it starts the
---firing sequence over.
---@param held boolean
function WeaponBattery:setTriggerHeld(held)
    held = held == true
    if self.manualTrigger and not held then
        self.control:setSequenceIndex(1)
    end
    self.manualTrigger = held
    -- Aimed by hand, the trigger fires at once, with or without a target.
    if self.manualAim then self.control:setTriggerHeld(held) end
end

---Aims the battery by hand (the player's: `PlayerAim`), or gives it back to its own targeting (nil).
---Aimed by hand, its mounts take the aim's target (or none) instead of choosing contacts, its turrets
---point where the aim asks (`WeaponTrackingSystem:updateManual`), it fires whenever the trigger is
---held, and it thinks every frame (`everyFrame`). `aim` is read every frame; its fields:
---`origin`, `dir` (the aim ray), `depth` (how far along it the guns converge without a target),
---`target` ({ entity, body, id } or nil), `track` (the target's motion track), `leads`, `strength`,
---`cone`, `lock` ({ locked }: missiles home only on a locked target) and `firing` (the mounts that
---fire, by name; nil: every mount).
---@param aim table|nil
function WeaponBattery:setManualAim(aim)
    self.manualAim = aim
    self.everyFrame = aim ~= nil
    if not aim then return end
    local target = aim.target
    local entity, body = target and target.entity, target and target.body
    if body ~= self.weaponTargetBody then
        self.weaponTargetEntity, self.weaponTargetBody = entity, body
        local records = {}
        if body then records[body] = { entity = entity, body = body, id = target.id } end
        self.mountTargetEntities, self.contactRecords = records, records
        local byMount = {}
        if body then
            for _, mountId in ipairs(self.mountIds) do byMount[mountId] = body end
        end
        self.mountTargetByMount = byMount
        self.mountSurfaces, self.mountTargetPointSeeds = nil, nil
    end
    self.control:setTriggerHeld(self.manualTrigger)
end

---Start the firing sequence over and forget the last impacts.
function WeaponBattery:resetSequence()
    self.control:setSequenceIndex(1)
    self.lastImpact = nil
    self.lastBeamImpact = nil
end

---Charge and capacity of all capacitor banks, and of the first bank of each
---group (laser, plasma).
---@return { charge: number, maxCharge: number, laser: table|nil, plasma: table|nil }
function WeaponBattery:getCapacitorSummary()
    local summary = { charge = 0, maxCharge = 0 }
    local capacitor = self.weaponCapacitor
    if not capacitor then
        return summary
    end
    for _, bank in ipairs(capacitor:getBanks()) do
        summary.charge = summary.charge + bank.charge
        summary.maxCharge = summary.maxCharge + bank.maxCharge
    end
    summary.laser = capacitor:getBanks(Enums.Weapon.CapacitorGroup.Laser)[1]
    summary.plasma = capacitor:getBanks(Enums.Weapon.CapacitorGroup.Plasma)[1]
    return summary
end

---@return boolean Whether its capacitor has charge to regain
function WeaponBattery:isRecharging()
    for _, bank in ipairs(self.weaponCapacitor and self.weaponCapacitor:getBanks() or {}) do
        if bank.charge < bank.maxCharge then return true end
    end
    return false
end

---The target surface and target-point seed of a contact: weapons aim at points on a ship's hull
---rather than at its centre (`WeaponSystem:targetSurfaceOf`); at a contact without a generated mesh,
---at its centre.
---@param candidate table a target candidate record (cached by WeaponCombatSystem)
local function resolveTargetShape(candidate)
    if candidate.shapeResolved then
        return
    end
    local entity = candidate.entity
    if not candidate.targetPointSeed then
        -- Same seed TargetGenerator gives its targets
        local seedComponent = entity:get(CoreComponents.Seed)
        local pointRng = RNG.Create(seedComponent and seedComponent:getSeed() or candidate.id)
        candidate.targetPointSeed = pointRng:getInt(0, 2147483646)
    end
    local shipData = entity:get(ConstructComponents.ShipData)
    local mesh = shipData and shipData:getGeneratedMesh()
    if mesh then
        candidate.surface = WeaponSystem:targetSurfaceOf(mesh)
    end
    candidate.shapeResolved = true
end

---Finds what each of the battery's light guns takes on: the candidates it can bring down in reasonable time
---(`CombatPower.canKill`), judged once for all mounts with the same weapon.
function WeaponBattery:findLightTargets()
    for _, group in ipairs(self.lightGroups) do
        local pool, n = group.pool, 0
        for _, candidate in ipairs(self.targetCandidates) do
            local health = candidate.health
            local defense = candidate.entity:get(ConstructComponents.Defense)
            local hull = (health and health:getCurrentHealth() or 0) + (defense and defense:getArmor() or 0)
            if CombatPower.canKill(group.gun, candidate.sizeClass, hull, defense and defense:getCurrentShield()) then
                n = n + 1
                pool[n] = candidate
            end
        end
        for i = #pool, n + 1, -1 do pool[i] = nil end
    end
end

---Spread the mounts over the contacts (each mount picks the best contact for
---its role, in range, else the nearest one; under AI a light gun picks from
---what it can bring down, not the commander's choice), and choose the focus target
---while the AI is off. Runs before the physics step; the AI picks its own
---focus after it.
---
---The tables it fills are the battery's own (`assignStore`), filled anew each time.
function WeaponBattery:assignTargets()
    -- Aimed by hand: the aim chooses (`setManualAim`); the candidates are for its assist.
    if self.manualAim then return end
    local candidates = self.targetCandidates
    local aiActive = self.control:isActive()
    -- The commander's choice (a fighting job's target), which the mounts take while it is in reach.
    local focusId = self.control:getFocusTarget()
    self.focusTargetEntity = focusId and Entity(focusId) or nil

    if #candidates == 0 then
        self.mountTargetByMount = nil
        self.mountTargetEntities = nil
        self.contactRecords = nil
        self.contactTrackKeys = nil
        self.mountSurfaces = nil
        self.mountTargetPointSeeds = nil
        self.contactTracks = nil
        if not aiActive then
            self.weaponTargetEntity = nil
            self.weaponTargetBody = nil
        end
        self.control:setTriggerHeld(false)
        return
    end

    -- body -> candidate record, read by AIWeaponSystem and the tracking
    local store = self.assignStore
    if not store then
        store = { records = {}, trackKeys = {}, live = {}, targets = {}, surfaces = {}, seeds = {} }
        self.assignStore = store
    end
    local mountTargetEntities, contactTrackKeys, liveTrackKeys = store.records, store.trackKeys, store.live
    clearTable(mountTargetEntities)
    clearTable(contactTrackKeys)
    clearTable(liveTrackKeys)
    for _, candidate in ipairs(candidates) do
        local key = candidate.trackKey
        if not key then
            key = tostring(candidate.id)
            candidate.trackKey = key
        end
        contactTrackKeys[candidate.body] = key
        liveTrackKeys[key] = true
        mountTargetEntities[candidate.body] = candidate
    end
    self.mountTargetEntities = mountTargetEntities
    self.contactRecords = mountTargetEntities
    self.contactTrackKeys = contactTrackKeys
    -- Drop the motion tracks of contacts that are gone
    if self.contactTracks then
        for key in pairs(self.contactTracks) do
            if not liveTrackKeys[key] then
                self.contactTracks[key] = nil
            end
        end
    end

    local mountTargetByMount, mountSurfaces, mountTargetPointSeeds = store.targets, store.surfaces, store.seeds
    clearTable(mountTargetByMount)
    clearTable(mountSurfaces)
    clearTable(mountTargetPointSeeds)
    local range = (self.weapon and self.weapon.range or self.longestRange) * 0.9
    if aiActive then self:findLightTargets() end
    for _, mountId in ipairs(self.mountIds) do
        local mount = self.turretsById[mountId]
        if mount and mount.body then
            local origin = mount.body:getPos(scratchPos)
            local light = aiActive and self.lightGuns[mountId]
            local pool = light and light.pool or candidates
            local chosen = WeaponSystem:chooseBestTarget(
                mount,
                pool,
                origin,
                range,
                self.weaponRoleByMount[mountId],
                not light and self.focusTargetEntity or nil)
                -- Nothing in range: track the nearest so the turret stays ready (of the contacts
                -- its role engages)
                or WeaponSystem:selectNearestTarget(origin, pool, math.huge, self.weaponRoleByMount[mountId])
            if chosen then
                resolveTargetShape(chosen)
                mountTargetByMount[mountId] = chosen.body
                mountSurfaces[mountId] = chosen.surface
                mountTargetPointSeeds[mountId] = chosen.targetPointSeed
            end
        end
    end
    self.mountTargetByMount = mountTargetByMount
    self.mountSurfaces = mountSurfaces
    self.mountTargetPointSeeds = mountTargetPointSeeds

    if aiActive then
        -- AIWeaponSystem holds the trigger again when it has a target
        self.control:setTriggerHeld(false)
        return
    end

    -- AI off: the focus is the best contact in range (kept unless another
    -- is decisively better); the player holds the trigger.
    local origin = self.shipBody:getPos(scratchPos)
    local focusRange = self.targeting and self.targeting:getRange() or range
    local focus = WeaponSystem:selectPriorityTarget(
        origin, candidates, focusRange, self.aiWeaponCombatRole, self.weaponTargetEntity)
    self.weaponTargetEntity = focus and focus.entity or nil
    self.weaponTargetBody = focus and focus.body or nil
    self.control:setTriggerHeld(self.manualTrigger and focus ~= nil)
end

---Move the turret bodies with the ship (they are kept out of the physics
---world, so nothing else does), each still aimed where its tracking last
---turned it (its component's yaw and pitch): every frame, while its aim is
---turned only on the battery's turns.
function WeaponBattery:syncTurretTransforms()
    local ship = self.shipBodyComponent:getRigidBody()
    local shipRotation = ship:getRot(scratchRot)
    local scale = ship:getScale()
    local at, base = scratchPos, scratchLocal
    for _, turret in ipairs(self.turrets) do
        -- Its place on the hull in the world (as `RigidBodyComponent:toWorldScaled`).
        local place = turret.bodyLocalPosition or turret.localPosition
        base.x, base.y, base.z = scale * place.x, scale * place.y, scale * place.z
        local offset = shipRotation:mulV(base, scratchOffset)
        ship:getPos(at)
        at.x, at.y, at.z = at.x + offset.x, at.y + offset.y, at.z + offset.z
        turret.body:setPos(at)
        local rotation = shipRotation:mul(turret.localRotation, scratchBase)
        local aim = turret.component
        if aim and (aim.yaw ~= 0 or aim.pitch ~= 0) then
            rotation = rotation:mul(Quat.FromEuler(aim.yaw, aim.pitch, 0, scratchAim), scratchTurned)
        end
        turret.body:setRot(rotation)
    end
end

---The contact a mount engages, else the battery's focus.
---@return Entity|nil entity, RigidBody|nil body
function WeaponBattery:getMountTarget(mountId)
    local body = self.mountTargetByMount and self.mountTargetByMount[mountId]
    local record = body and self.mountTargetEntities and self.mountTargetEntities[body]
    if record then
        return record.entity, record.body
    end
    -- Aimed by hand, a mount without a target fires at nothing (a free beam).
    if self.manualAim then return nil, nil end
    return self.weaponTargetEntity, self.weaponTargetBody
end

---WeaponSystem callback: a beam weapon fired. The solution is the mount's, refilled at its next turn
---(`WeaponTrackingSystem`): the beam takes copies of what it keeps.
---@param mount table
---@param solution table
---@param weapon table
---@param shotSerial integer
function WeaponBattery:spawnBeam(mount, solution, weapon, shotSerial)
    assert(weapon.effect.kind == Enums.Weapon.Effect.Beam,
        "projectile weapons cannot spawn beams")
    local presentation = WeaponRegistry:getPresentation(weapon)
    local point = solution.targetPoint or solution.position
    local beamTargetPoint = Position(point.x, point.y, point.z)
    local onHull, angles = solution.targetPointLocal, solution.aimAngles
    local targetPointLocal = onHull and Vec3f(onHull.x, onHull.y, onHull.z) or nil
    local target, targetBody = self:getMountTarget(mount.mountId)
    local entity = ConstructEntities.Beam(shotSerial, {}, {
        source = mount.entity,
        target = target,
        effect = weapon.effect,
        visual = presentation,
        damagePerSecond = WeaponRegistry:getDamagePerSecond(weapon),
        duration = weapon.effect.duration or weapon.cooldown,
        targetPoint = beamTargetPoint,
        targetPointLocal = targetPointLocal,
        aimAngles = angles and Vec3f(angles.x, angles.y, angles.z) or nil,
        swayPhase = solution.swayPhase,
        swayTime = solution.swayTime,
        swayBasis = BeamAimHelper.copyBasis(solution.swayBasis),
        gunScale = mount.body:getScale(),
    })
    local beam = {
        entity = entity,
        component = entity:get(ConstructComponents.Beam),
        sourceBody = mount.body,
        targetPoint = beamTargetPoint,
        targetPointLocal = targetPointLocal,
        mountId = mount.mountId,
        mountRole = mount.mountRole,
        shotSerial = shotSerial,
        lightColor = presentation.lightColor,
        lightRadius = presentation.lightRadius,
        lightIntensity = presentation.lightIntensity,
        -- A missile in flight has no body of its own: the beam follows its mark (`FieldMark`).
        targetBody = FieldMark.is(targetBody) and targetBody or nil,
    }
    -- Fired at nothing (aimed by hand): a free beam along where the mount points (`BeamSystem`).
    if not target and solution.fireDirection then
        beam.free = true
        beam.freeDirLocal = mount.body:getRot():inverse():mulV(solution.fireDirection)
        beam.freeReach = weapon.range
        beam.sourceShip = self.ship
    end
    table.insert(self.beams, beam)
    CombatEvents:shot(self.ship, weapon)
end

---WeaponSystem callback: a projectile weapon fired.
---@param mount table
---@param solution table
---@param weapon table
---@param shotSerial integer
function WeaponBattery:spawnProjectile(mount, solution, weapon, shotSerial)
    local sourcePosition = mount.body:getPos()
    local sourceVelocity = mount.body:getVelocity()
    local dx = solution.position.x - sourcePosition.x
    local dy = solution.position.y - sourcePosition.y
    local dz = solution.position.z - sourcePosition.z
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length < 0.000001 then
        return
    end

    local projectile = weapon.effect
    assert(projectile.kind == Enums.Weapon.Effect.Projectile, "beam weapons cannot spawn projectiles")
    local visual = projectile.visual
    local scale = projectile.speed / length
    -- A hand-aimed shot takes what its aim says of the ship's velocity (the mount's body has none of its own).
    local carry = solution.carry or sourceVelocity
    local velocity = Vec3f(
        dx * scale + carry.x,
        dy * scale + carry.y,
        dz * scale + carry.z)

    local targetEntity, targetBody = self:getMountTarget(mount.mountId)
    -- Aimed by hand, a guided shot homes only on a locked target; else it flies where it was aimed.
    if self.manualAim and projectile.guidance and not (self.manualAim.lock and self.manualAim.lock.locked) then
        targetEntity, targetBody = nil, nil
    end
    CombatEvents:shot(self.ship, weapon, sourcePosition)
    -- A shot is no entity: the shot field flies it, the renderer draws it from its record.
    local record = ProjectileSystem:newShot({
        source = mount.entity,
        -- The ship that fired it: its own hull is never hit (the mount sits inside its bounds).
        sourceShip = self.ship,
        position = sourcePosition,
        velocity = velocity,
        damage = weapon.damage,
        lifetime = projectile.lifetime,
        guidance = projectile.guidance,
        targetBody = targetBody,
        targetEntity = targetEntity,
        visual = visual,
        -- Each shot's own phase for its look's noise (`ProjectileRenderSystem`).
        seed = (shotSerial * 0.618034) % 1 * 97,
        gunScale = mount.body:getScale(),
        -- How hard it hits shields and hulls, against its damage (an ion bolt strips shields).
        shieldMultiplier = projectile.shieldMultiplier,
        hullMultiplier = projectile.hullMultiplier,
        mountRole = mount.mountRole,
        mountId = mount.mountId,
        shotSerial = shotSerial,
    })
    table.insert(self.projectiles, record)
    ProjectileSystem:launch(self, record)
end

---BeamSystem callback: a beam ended.
---@param index integer
function WeaponBattery:removeBeam(index)
    local beam = table.remove(self.beams, index)
    if beam and beam.entity:isValid() then
        Registry:destroyEntity(beam.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

---ProjectileSystem callback: a projectile hit something or ran out.
---@param index integer
function WeaponBattery:removeProjectile(index)
    local projectile = table.remove(self.projectiles, index)
    if not projectile then
        return
    end
    ProjectileSystem:forget(projectile)
end

---ProjectileSystem callback: the shot `record` hit something or ran out.
---@param record table
function WeaponBattery:removeProjectileRecord(record)
    local projectiles = self.projectiles
    for index = #projectiles, 1, -1 do
        if projectiles[index] == record then
            self:removeProjectile(index)
            return
        end
    end
end

function WeaponBattery:clearBeams()
    for index = #self.beams, 1, -1 do
        self:removeBeam(index)
    end
end

function WeaponBattery:clearProjectiles()
    for index = #self.projectiles, 1, -1 do
        self:removeProjectile(index)
    end
end

---ProjectileSystem/BeamSystem callback: a contact was destroyed (BeamSystem
---passes it, ProjectileSystem does not). Whoever owns the contact removes it;
---the battery stops tracking it.
---@param entity Entity|nil
function WeaponBattery:onTargetDestroyed(entity)
    if entity and self.contactTracks then
        self.contactTracks[tostring(entity.id)] = nil
    end
    if entity then
        require("Modules.Constructs.Systems.WeaponTrackingSystem"):forgetContact(tostring(entity.id))
    end
end

---Forget the effect lights that have expired.
function WeaponBattery:pruneLightEffects()
    local effects = self.lightEffects
    for index = #effects, 1, -1 do
        local effect = effects[index]
        if not effect or not effect:isValid() then
            table.remove(effects, index)
        end
    end
end

---Remove everything the battery spawned (beams, projectiles, effect lights)
---and release its capacitor reservation. The ship stays.
function WeaponBattery:destroy()
    self:clearBeams()
    self:clearProjectiles()
    for _, effect in ipairs(self.lightEffects) do
        if effect and effect:isValid() then
            Registry:destroyEntity(effect, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
    self.lightEffects = {}
    WeaponSystem:releaseStateCapacitorReservation(self)
    self.control:setTriggerHeld(false)
    self.targetCandidates = {}
    self.mountTargetByMount = nil
    self.mountTargetEntities = nil
    self.contactRecords = nil
    self.contactTracks = nil
    self.weaponTargetEntity = nil
    self.weaponTargetBody = nil
end

return WeaponBattery
