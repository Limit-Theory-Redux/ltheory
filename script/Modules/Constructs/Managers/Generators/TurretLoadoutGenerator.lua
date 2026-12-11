---Creates one TurretEntity per installed mount.
---Resolves the mount's weapon identity through WeaponRegistry, builds the
---turret mesh/presentation for it, attaches the entity to the parent ship
---and returns the mount/turret records (position, arc, tracking refs) that
---the weapon systems tick each frame. A mount is a point on the hull's
---surface; its turret is seated on it, its base ring half sunk in the hull.
local Registry = require("Core.ECS.Registry")
local Materials = require("Shared.Registries.Materials")
local Rendering = require("Modules.Rendering.Components")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ConstructEntities = require("Modules.Constructs.Entities")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- The turret's base ring, its widest part: its half-width in the mesh's space.
local RING = 0.95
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
local SEAT = 0.62

---@class TurretLoadoutGenerator
---@overload fun(): TurretLoadoutGenerator
local TurretLoadoutGenerator = Class("TurretLoadoutGenerator", function() end)

---A box of half-extents (x, y, z) centred at (cx, cy, cz): a quad a face (`Mesh.Box(1)` has a lone
---vertex a face, no triangles at all).
---@return Mesh
local function block(x, y, z, cx, cy, cz)
    local mesh = Mesh.Box(2)
    mesh:scale(x, y, z)
    mesh:translate(cx, cy, cz)
    return mesh
end

local turretMesh = nil
-- The turret mesh at each hull albedo (`turretMeshAt`).
local turretMeshes = {}

-- How far ahead of its middle its barrels' muzzles are, in the turret's scale (`getTurretMesh`): where
-- its shots' flashes burst.
TurretLoadoutGenerator.MUZZLE_REACH = 2.3

---The turret's body, in the space the mount scales (about -1 to 1, forward -Z, up +Y): a ring that
---sits on the hull, a housing and twin barrels reaching forward, so where a turret aims shows. One
---mesh, shared by every turret.
---@return Mesh
local function getTurretMesh()
    if turretMesh then return turretMesh end
    local mesh = block(RING, 0.18, RING, 0, -SEAT, 0)
    mesh:addMesh(block(0.6, 0.38, 0.7, 0, -0.06, 0.08))
    for _, side in ipairs({ -1, 1 }) do
        mesh:addMesh(block(0.09, 0.09, 0.85, side * 0.27, 0.02, -1.35))
        mesh:addMesh(block(0.14, 0.14, 0.12, side * 0.27, 0.02, -2.18))
    end
    -- Its occlusion, which the metal shades it by (`uv.x`): unbaked, it is black.
    GenUtil.ComputeAO(mesh, 0.5 * mesh:getRadius())
    -- Plain plating to its hull's material (`shiphull.glsl` reads a part's tag from `uv.y`: 0 is none of
    -- its windows, canopies or inlays).
    for i = 0, mesh:getVertexCount() - 1 do mesh:getVertex(i).uvy = 0 end
    turretMesh = mesh
    return mesh
end

---The turret mesh darkened as its hull is (`HullMaterials.scaleAlbedo`: the metal shader reads the
---albedo with the occlusion), so a turret shades as the hull round it. One a hull albedo, shared.
---@param albedo number
---@return Mesh
local function turretMeshAt(albedo)
    if albedo == 1 then return getTurretMesh() end
    local key = string.format("%.4f", albedo)
    local mesh = turretMeshes[key]
    if mesh then return mesh end
    mesh = getTurretMesh():clone()
    HullMaterials.scaleAlbedo(mesh, albedo)
    turretMeshes[key] = mesh
    return mesh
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
---@return table[]
function TurretLoadoutGenerator:create(parent, mounts)
    assert(parent and mounts)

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
        local mesh = turretMeshAt(hullAlbedo)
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
