---Creates one TurretEntity per installed mount.
---Resolves the mount's weapon identity through WeaponRegistry, builds the
---turret mesh/presentation for it, attaches the entity to the parent ship
---and returns the mount/turret records (position, arc, tracking refs) that
---the weapon systems tick each frame. A mount is a point on the hull's
---surface; its turret is seated on it, its base ring half sunk in the hull.
---Its mesh is its weapon type's look in its hull style's form (`TurretLooks`).
local Registry = require("Core.ECS.Registry")
local Materials = require("Shared.Registries.Materials")
local Rendering = require("Modules.Rendering.Components")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ConstructEntities = require("Modules.Constructs.Entities")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local TurretLooks = require("Shared.Generation.Hulls.TurretLooks")

-- The turret's base ring, its widest part: its half-width in the mesh's space.
local RING = TurretLooks.RING
-- A turret's ring's half-width by its mount's size class, in metres: a fighter's few metres of gun, a
-- frigate's heavy mount twice and four times that. A station's are scaled up as its recipe asks.
local CLASS_M = { sm = 0.5, m = 0.9, l = 1.8, xl = 3.6 }
-- At most this share of its hull's radius: a fitting on the hull, not one of its shapes.
local HULL_SHARE = 0.05
-- How far past its mount's pad a turret's ring may reach, in pad radii: never larger than the hull
-- has room for.
local PAD_REACH = 1.5
-- The base ring's middle, below the turret's origin in the mesh's space: seated there on the hull, the
-- ring is half sunk in it and no curve of the hull shows a gap under it.
local SEAT = TurretLooks.SEAT

---@class TurretLoadoutGenerator
---@overload fun(): TurretLoadoutGenerator
local TurretLoadoutGenerator = Class("TurretLoadoutGenerator", function() end)

-- A look's mesh in a form at each hull albedo (`meshAt`).
local turretMeshes = {}

---How far ahead of its middle a weapon's turret's muzzles are, in the turret's scale: where its
---shots' flashes burst.
---@param weapon WeaponDefinition|nil
---@return number
function TurretLoadoutGenerator:muzzleReachOf(weapon)
    return TurretLooks:muzzleReach(TurretLooks:lookOf(weapon))
end

---A look's turret mesh in a form, darkened as its hull is (`HullMaterials.scaleAlbedo`: the metal
---shader reads the albedo with the occlusion), so a turret shades as the hull round it. One a look,
---form and hull albedo, shared.
---@param look string
---@param form string
---@param albedo number
---@return Mesh
function TurretLoadoutGenerator:meshAt(look, form, albedo)
    local mesh = TurretLooks:mesh(look, form)
    if albedo == 1 then return mesh end
    local key = string.format("%s/%s/%.4f", look, form, albedo)
    local darkened = turretMeshes[key]
    if darkened then return darkened end
    -- A copy of its own (`Mesh:clone` shares the mesh's data: darkening it would darken every turret).
    darkened = Mesh.Create()
    darkened:addMesh(mesh)
    HullMaterials.scaleAlbedo(darkened, albedo)
    turretMeshes[key] = darkened
    return darkened
end

---A turret's scale on a mount of `sizeClass` (an `Enums.Weapon.MountSizeClass`; medium when
---unknown), before its recipe's `turretScale` and its hull's and pad's limits.
---@param sizeClass string|nil
---@return number
function TurretLoadoutGenerator:classScale(sizeClass)
    local metres = CLASS_M[sizeClass] or CLASS_M.m
    return ScaleConfig:toGameUnits(metres, "starSystem") / RING
end

---@param parent Entity
---@param mounts table[]
---@param options { style: string|nil }|nil `style`: the hull's style (a `HullStyleDefs` style's name),
---whose form its turrets are built in
---@return table[]
function TurretLoadoutGenerator:create(parent, mounts, options)
    assert(parent and mounts)
    local form = TurretLooks:formOf(options and options.style)

    local parentBody = parent:get(PhysicsComponents.RigidBody)
    local hullBody = parentBody and parentBody:getRigidBody()
    local parentScale = hullBody and hullBody:getScale()
    local hullRadius = hullBody and hullBody:getBoundingRadius()
    -- The hull's material (its render's first mesh's), which its turrets share.
    local render = parent:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local hullMaterial = type(meshes) == "table" and meshes[1] and meshes[1].material or nil
    local hullAlbedo = type(meshes) == "table" and meshes[1] and meshes[1].mesh
        and HullMaterials.albedoOf(meshes[1].mesh) or 1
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
        -- Lit like the hull it sits on: its hull's own material (its style's metal and colours).
        local mesh = self:meshAt(TurretLooks:lookOf(mountWeapon), form, hullAlbedo)
        local material = hullMaterial or Materials.Metal:instance()
        -- Its mount's size class's turret, scaled as its recipe asks (a station's are larger), no
        -- larger than its share of the hull nor than its pad.
        local scale = self:classScale(mount.mountSizeClass or mountWeapon.mountSizeClass)
            * (mount.turretScale or 1)
        if hullRadius then scale = math.min(scale, hullRadius * HULL_SHARE / RING) end
        if mount.footprintRadius and parentScale then
            scale = math.min(scale, mount.footprintRadius * parentScale * PAD_REACH / RING)
        end
        -- Seated on the hull: lifted off its surface point along its normal by its base's depth (in the
        -- hull's own space, before its scale).
        local bodyLocalPosition, position = mount.localPosition, mount.position
        local n = mount.surfaceNormal
        if n and parentScale and parentScale > 0 then
            local lift = SEAT * scale / parentScale
            local at = mount.localPosition
            bodyLocalPosition = Position(at.x + n.x * lift, at.y + n.y * lift, at.z + n.z * lift)
            position = parentBody:toWorldScaled(bodyLocalPosition)
        end
        local turret = ConstructEntities.Turret(
            mount.mountId,
            bodyLocalPosition,
            { { mesh = mesh, material = material } },
            {
                bodyMesh = mesh,
                position = position,
                localRotation = mount.localRotation,
                scale = scale,
                weaponId = mount.weaponId,
                weaponRef = mount.weaponRef or mountWeapon.weaponRef,
                pairId = mount.pairId,
                mountSizeClass = mount.mountSizeClass,
                mountRole = mount.mountRole,
                surfaceBand = mount.surfaceBand,
                arc = mount.arc,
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
            localPosition = mount.localPosition,
            bodyLocalPosition = bodyLocalPosition,
            localRotation = mount.localRotation,
            surfaceNormal = mount.surfaceNormal,
            pairId = mount.pairId,
            mountSizeClass = mount.mountSizeClass,
            mountRole = mount.mountRole,
            surfaceBand = mount.surfaceBand,
            arc = mount.arc,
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
