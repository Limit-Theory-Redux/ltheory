---Armament pipeline for a constructed ship: discover mounts, plan the
---loadout, install turrets.
---discoverMounts runs HullMountDiscovery over the handle's generated mesh
---(using its structural sockets when present), planLoadout runs
---LoadoutGenerator with a WeaponResolver, and installLoadout lifts the mounts
---off the surface by a hull-relative clearance, stamps weapon/tracking data
---onto them, then spawns the turret entities.
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local HullMountDiscovery = require("Modules.Constructs.Managers.Generators.HullMountDiscovery")
local LoadoutGenerator = require("Modules.Constructs.Managers.Generators.LoadoutGenerator")
local TurretLoadoutGenerator = require("Modules.Constructs.Managers.Generators.TurretLoadoutGenerator")
local WeaponResolver = require("Shared.Content.WeaponResolver")

---An installed turret as the weapon systems drive it: its mount on the hull and its turret entity.
---@class (exact) WeaponMount
---@field mountId string
---@field entity Entity the turret
---@field component TurretComponent
---@field body RigidBody kept out of the physics world (WeaponBattery:syncTurretTransforms moves it)
---@field localPosition Position|Vec3f where the mount sits on the mesh
---@field bodyLocalPosition Position|Vec3f|nil where the turret sits in the ship body's frame
---@field localRotation Quat
---@field surfaceNormal Vec3f
---@field pairId string|nil a Weapon.MountPairId
---@field mountSizeClass string|nil
---@field mountRole string|nil
---@field surfaceBand string|nil
---@field parentBody RigidBody|nil
---@field zoneMatch boolean|nil
---@field sideMatch boolean|nil
---@field weaponId integer|nil
---@field weaponRef ProceduralContentRef|nil
---@field minimumTurretScale? number

---@class (exact) ShipArmamentManager
---@field mountDiscovery HullMountDiscovery
---@field loadoutGenerator LoadoutGenerator
---@field turretGenerator TurretLoadoutGenerator
---@overload fun(): ShipArmamentManager
local ShipArmamentManager = Class("ShipArmamentManager", function(self)
    self.mountDiscovery = HullMountDiscovery
    self.loadoutGenerator = LoadoutGenerator
    self.turretGenerator = TurretLoadoutGenerator
end)

---@class (exact) WeaponTrackingComponentConfig
---@field moduleRef? ProceduralContentRef
---@field moduleStats? table<string, number>

---@class (exact) WeaponControlArgs
---@field mode? integer
---@field sequence? string[]
---@field active? boolean

---@class (exact) WeaponTargetingArgs
---@field range? number
---@field autoAcquireEnabled? boolean

---@class (exact) ArmamentHandle
---@field mounts DiscoveredHullMount[]
---@field mountIds string[]
---@field loadout ResolvedLoadoutEntry[]
---@field loadoutByMount table<string, ResolvedLoadoutEntry>
---@field rawLoadoutByMount table<string, LoadoutEntry>
---@field turrets WeaponMount[]
---@field turretsById table<string, WeaponMount>
---@field control WeaponControlComponent
---@field capacitor WeaponCapacitorComponent|nil
---@field weaponTrackingComponent WeaponTrackingComponent|nil
---@field targeting TargetingComponent|nil
---@field defaultWeapon WeaponDefinition
---@field defaultIdentity WeaponIdentity|nil
---@field beamMountCount integer
---@field projectileMountCount integer

---@param shipHandle ConstructHandle
---@param args { seed: GameSeed, specifications?: HullMountSpec[], options?: HullMountDiscoveryOptions }
---@return DiscoveredHullMount[] mounts, { fallbackUsed: boolean } discovery
function ShipArmamentManager:discoverMounts(shipHandle, args)
    assert(type(shipHandle) == "table" and shipHandle.generatedMesh,
        "armament discovery requires a generated ship handle")
    assert(type(args) == "table" and args.seed ~= nil,
        "armament discovery requires a seed")
    local options = args.options or {}
    if options.structuralSockets == nil then
        options.structuralSockets = shipHandle.structuralSockets
    end
    local mounts = self.mountDiscovery:discover(
        shipHandle.generatedMesh,
        args.seed,
        args.specifications,
        options)
    return mounts, { fallbackUsed = false }
end

---@param mounts DiscoveredHullMount[]
---@param args { explicitLoadout?: LoadoutEntry[], explicitByMount?: LoadoutEntry[], policy?: LoadoutPolicy, resolver?: fun(entry: LoadoutEntry): (WeaponDefinition, WeaponIdentity), requireAll?: boolean }
---@return LoadoutPlan
function ShipArmamentManager:planLoadout(mounts, args)
    assert(type(args) == "table", "armament loadout planning requires options")
    local resolver = args.resolver or function(entry)
        local identity = WeaponResolver:normalize(entry)
        local weapon = WeaponResolver:resolve(identity)
        return weapon, identity
    end
    local explicitLoadout = args.explicitLoadout or args.explicitByMount
    local result = self.loadoutGenerator:build(
        mounts,
        explicitLoadout,
        args.policy,
        resolver,
        { requireAll = args.requireAll ~= false })
    return result
end

---@param resolved LoadoutEntry
---@return { weaponId: integer|nil, weaponRef: ProceduralContentRef|nil }
local function identityForResolved(resolved)
    return {
        weaponId = resolved.weaponId,
        weaponRef = resolved.weaponRef,
    }
end

---@param shipHandle ConstructHandle
---@param mounts DiscoveredHullMount[]
---@param plan LoadoutPlan
---@param args { mountPlacement?: { clearanceMultiplier?: number, minimumClearanceFraction?: number }, trackingModule?: { ref: ProceduralContentRef, stats?: table<string, number> }, trackingComponent?: WeaponTrackingComponentConfig|false, control?: WeaponControlArgs, capacitors?: ArmedShipCapacitorsConfig|false, targeting?: WeaponTargetingArgs|false, defaultWeapon?: WeaponDefinition }|nil
---@return ArmamentHandle
function ShipArmamentManager:installLoadout(shipHandle, mounts, plan, args)
    assert(type(shipHandle) == "table" and shipHandle.root,
        "armament installation requires a ship handle")
    assert(type(mounts) == "table" and type(plan) == "table",
        "armament installation requires mounts and a loadout plan")
    args = args or {}
    local bodyComponent = shipHandle.bodyComponent
        or shipHandle.root:get(PhysicsComponents.RigidBody)
    local parentBody = shipHandle.rigidBody
        or (bodyComponent and bodyComponent:getRigidBody())
    assert(bodyComponent and parentBody,
        "armament installation requires a ship rigid body")

    local placement = args.mountPlacement or {}
    -- Clearance scales with hull size; the floor is a fraction of hull
    -- radius (not an absolute unit value) so it stays proportional across
    -- ship scales.
    local clearance = math.max(
        bodyComponent:getRadius() * (placement.clearanceMultiplier or 0.04),
        bodyComponent:getRadius() * (placement.minimumClearanceFraction or 0.02))
    local hullScale = math.max(bodyComponent:getScale(), 0.0001)
    ---@type DiscoveredHullMount[]
    local installedMounts = {}
    local beamMountCount = 0
    local projectileMountCount = 0
    for _, mount in ipairs(mounts) do
        local resolved = plan.loadoutByMount[mount.mountId]
        if resolved then
            assert(resolved.weapon and resolved.weapon.effect,
                "loadout mount has no resolved effect: " .. mount.mountId)
            mount.weaponId = resolved.weaponId
            mount.weaponRef = resolved.weaponRef
            if args.trackingModule then
                mount.trackingModuleRef = args.trackingModule.ref
                mount.trackingModuleStats = args.trackingModule.stats
            end
            if resolved.weapon.effect.kind == Enums.Weapon.Effect.Beam then
                beamMountCount = beamMountCount + 1
            elseif resolved.weapon.effect.kind == Enums.Weapon.Effect.Projectile then
                projectileMountCount = projectileMountCount + 1
            else
                error("loadout mount has an unsupported effect kind: " .. mount.mountId)
            end
            -- A structural pad has a usable footprint in mesh units. Keep the
            -- swivel seated even on long ships where radius-based clearance
            -- alone would lift small guns several turret heights off the deck.
            local localClearance = clearance / hullScale
            if mount.footprintRadius and mount.footprintRadius > 0 then
                local seatRadius = mount.footprintRadius * 0.78
                mount.minimumTurretScale = seatRadius * hullScale
                -- The shallowest WeaponModels base reaches 0.54 below its pivot.
                localClearance = math.min(localClearance, seatRadius * 0.45)
            end
            -- The mount is found on the mesh, where forward is -Z; the body's
            -- frame (RigidBodyComponent:toWorldScaled) has it +Z
            mount.bodyLocalPosition = Position(
                mount.localPosition.x + mount.surfaceNormal.x * localClearance,
                mount.localPosition.y + mount.surfaceNormal.y * localClearance,
                -(mount.localPosition.z + mount.surfaceNormal.z * localClearance))
            mount.position = bodyComponent:toWorldScaled(mount.bodyLocalPosition)
            table.insert(installedMounts, mount)
        end
    end

    local firstLoadout = plan.loadout[1]
    local defaultWeapon = args.defaultWeapon or (firstLoadout and firstLoadout.weapon)
    assert(defaultWeapon, "armament installation requires a default weapon")
    local controlArgs = args.control or {}
    local controlMode = controlArgs.mode
        or (defaultWeapon.firePolicy and defaultWeapon.firePolicy.defaultMode)
    assert(controlMode, "armament default weapon has no fire mode")
    ---@type string[]
    local mountIds = {}
    ---@type table<string, boolean>
    local installedById = {}
    for _, mount in ipairs(installedMounts) do
        table.insert(mountIds, mount.mountId)
        installedById[mount.mountId] = true
    end
    ---@type string[]
    local sequence = controlArgs.sequence or mountIds
    for index, mountId in ipairs(sequence) do
        assert(installedById[mountId],
            "weapon control sequence references an uninstalled mount at index "
            .. tostring(index) .. ": " .. tostring(mountId))
    end
    assert(#sequence > 0, "weapon control requires at least one installed mount")
    local control = shipHandle.root:add(ConstructComponents.WeaponControl(
        controlMode, sequence))
    assert(control, "failed to add WeaponControl component")
    if controlArgs.active ~= nil then
        control:setActive(controlArgs.active == true)
    end

    ---@type WeaponCapacitorComponent|nil
    local capacitor
    if args.capacitors ~= false then
        capacitor = shipHandle.root:add(ConstructComponents.WeaponCapacitor(args.capacitors or {}))
    end
    ---@type WeaponTrackingComponent|nil
    local weaponTrackingComponent
    if args.trackingComponent ~= false then
        weaponTrackingComponent = shipHandle.root:add(ConstructComponents.WeaponTracking(
            args.trackingComponent or {}))
    end
    ---@type TargetingComponent|nil
    local targeting
    if args.targeting ~= false then
        local targetingArgs = args.targeting or {}
        targeting = shipHandle.root:add(ConstructComponents.Targeting(
            targetingArgs.range or defaultWeapon.range))
        assert(targeting, "failed to add Targeting component")
        targeting:setAutoAcquireEnabled(targetingArgs.autoAcquireEnabled == nil
            and control:isActive()
            or targetingArgs.autoAcquireEnabled == true)
    end

    local generatedTurrets = self.turretGenerator:create(shipHandle.root, installedMounts)
    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    for index, generatedTurret in ipairs(generatedTurrets) do
        local mount = installedMounts[index]
        local turretComponent = assert(
            generatedTurret.component,
            "turret generator produced an incomplete turret")
        local turretBodyComponent = generatedTurret.entity:get(PhysicsComponents.RigidBody)
        local turretBody = assert(
            turretBodyComponent and turretBodyComponent:getRigidBody(),
            "turret generator produced an incomplete turret")
        shipHandle.scope:trackEntity(generatedTurret.entity)
        -- Turret bodies are kinematic and non-collidable; they must stay OUT
        -- of the physics world or they pollute weapon raycasts. Track them for
        -- ownership/cleanup only (matches pre-refactor world composition).
        shipHandle.scope:trackRigidBody(turretBody)
        ---@type WeaponMount
        local record = {
            mountId = generatedTurret.mountId,
            entity = generatedTurret.entity,
            component = turretComponent,
            body = turretBody,
            minimumTurretScale = mount.minimumTurretScale,
            localPosition = generatedTurret.localPosition,
            bodyLocalPosition = generatedTurret.bodyLocalPosition,
            localRotation = generatedTurret.localRotation
                or turretComponent:getLocalRotation(),
            surfaceNormal = generatedTurret.surfaceNormal,
            pairId = generatedTurret.pairId,
            mountSizeClass = generatedTurret.mountSizeClass,
            mountRole = generatedTurret.mountRole,
            surfaceBand = generatedTurret.surfaceBand,
            parentBody = parentBody,
            zoneMatch = generatedTurret.zoneMatch,
            sideMatch = generatedTurret.sideMatch,
            weaponId = mount.weaponId,
            weaponRef = mount.weaponRef,
        }
        turrets[index] = record
        turretsById[record.mountId] = record
    end

    ---@type ArmamentHandle
    local handle = {
        mounts = installedMounts,
        mountIds = mountIds,
        loadout = plan.loadout,
        loadoutByMount = plan.loadoutByMount,
        rawLoadoutByMount = plan.rawLoadoutByMount,
        turrets = turrets,
        turretsById = turretsById,
        control = control,
        capacitor = capacitor,
        weaponTrackingComponent = weaponTrackingComponent,
        targeting = targeting,
        defaultWeapon = defaultWeapon,
        defaultIdentity = firstLoadout and identityForResolved(firstLoadout),
        beamMountCount = beamMountCount,
        projectileMountCount = projectileMountCount,
    }
    return handle
end

return ShipArmamentManager
