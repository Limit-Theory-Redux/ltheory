---Creates one TurretEntity per installed mount.
---Resolves the mount's weapon identity through WeaponRegistry, builds the
---turret mesh/presentation for it, attaches the entity to the parent ship
---and returns the mount/turret records (position, tracking refs) that
---the weapon systems tick each frame. Mounts are lifted off the hull surface
---by ShipArmamentManager before this runs.
local Registry = require("Core.ECS.Registry")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ConstructEntities = require("Modules.Constructs.Entities")
local WeaponModels = require("Shared.Gen.Models.WeaponModels")

---@class (exact) TurretLoadoutGenerator
---@overload fun(): TurretLoadoutGenerator
local TurretLoadoutGenerator = Class("TurretLoadoutGenerator", function() end)

---@class (exact) GeneratedTurretMount
---@field mountId string
---@field entity Entity
---@field component TurretComponent
---@field localPosition Position|Vec3f
---@field bodyLocalPosition Position|Vec3f
---@field localRotation? Quat
---@field surfaceNormal? Vec3f
---@field pairId? string
---@field mountSizeClass? string
---@field mountRole? string
---@field surfaceBand? string
---@field zoneMatch? boolean
---@field sideMatch? boolean
---@field weaponRef? ProceduralContentRef
---@field weaponId? integer
---@field trackingModuleRef? ProceduralContentRef
---@field trackingModuleStats? table<string, number>

---@param parent Entity
---@param mounts DiscoveredHullMount[]
---@return GeneratedTurretMount[]
function TurretLoadoutGenerator:create(parent, mounts)
    assert(parent and mounts)

    ---@type GeneratedTurretMount[]
    local turrets = {}
    for index, mount in ipairs(mounts) do
        assert(type(mount.mountId) == "string")
        assert(type(mount.weaponId) == "number"
            or (type(mount.weaponRef) == "table" and mount.weaponRef.canonicalKey),
            "mount has no explicit weapon ID or procedural weapon ref: " .. mount.mountId)
        local mountWeapon = WeaponRegistry:resolveIdentity(
            mount.weaponId,
            mount.weaponRef)
        assert(mountWeapon, "missing weapon definition for mount " .. mount.mountId)
        local meshes, mesh = WeaponModels.getTurretMeshes(mountWeapon, mount.toolKind)
        local bodyLocalPosition = mount.bodyLocalPosition or mount.localPosition
        assert(bodyLocalPosition, "missing local position for mount " .. mount.mountId)
        local turret, turretComponent = ConstructEntities.Turret(
            mount.mountId,
            bodyLocalPosition,
            meshes,
            {
                bodyMesh = mesh,
                position = mount.position,
                localRotation = mount.localRotation,
                scale = math.max(mountWeapon.turretScale or 1, mount.minimumTurretScale or 0),
                weaponId = mount.weaponId,
                weaponRef = mount.weaponRef or mountWeapon.weaponRef,
                pairId = mount.pairId,
                mountSizeClass = mount.mountSizeClass,
                mountRole = mount.mountRole,
                surfaceBand = mount.surfaceBand,
                yawMin = mount.yawMin,
                yawMax = mount.yawMax,
                pitchMin = mount.pitchMin,
                pitchMax = mount.pitchMax,
                traverseRate = mountWeapon.tracking.traverseRate,
                trackingModuleRef = mount.trackingModuleRef,
                trackingModuleStats = mount.trackingModuleStats,
            })

        Registry:attachEntity(parent, turret)
        turrets[index] = {
            mountId = mount.mountId,
            entity = turret,
            component = turretComponent,
            localPosition = mount.localPosition,
            bodyLocalPosition = bodyLocalPosition,
            localRotation = mount.localRotation,
            surfaceNormal = mount.surfaceNormal,
            pairId = mount.pairId,
            mountSizeClass = mount.mountSizeClass,
            mountRole = mount.mountRole,
            surfaceBand = mount.surfaceBand,
            zoneMatch = mount.zoneMatch,
            sideMatch = mount.sideMatch,
            weaponRef = mount.weaponRef,
            weaponId = mount.weaponId,
            trackingModuleRef = mount.trackingModuleRef,
        }
    end

    return turrets
end

return TurretLoadoutGenerator()
