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
local MountPads = require("Shared.Generation.Hulls.MountPads")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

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
-- An empty mount's occlusion (`showEmpty`).
local EMPTY_OCCLUSION = 0.8
-- How bright a laser turret's emitters glow in its beam's colour (`emitterTintOf`).
local EMITTER_GLOW = 2.5

---The colour a turret's emitters glow in (`RenderComponent.emitterTint`, {r, g, b, brightness}): a
---laser's beam's (its profile's firing light, else its beam's body), at its brightest channel 1; nil
---for a weapon with no laser profile (its emitters in its hull's accent).
---@param weapon WeaponDefinition
---@return number[]|nil
function TurretLoadoutGenerator:emitterTintOf(weapon)
    local profile = WeaponRegistry:getLaserProfile(weapon)
    local presentation = profile and profile.presentation
    local color = presentation and (presentation.firingLight and presentation.firingLight.color
        or presentation.bodyColor)
    if not color then return nil end
    local r, g, b = color.r or color.x, color.g or color.y, color.b or color.z
    local top = math.max(r, g, b)
    if not top or top <= 0 then return nil end
    return { r / top, g / top, b / top, EMITTER_GLOW }
end
-- A hull mesh's empty mounts, by which of its mounts are empty and their form (`showEmpty`): weak, so
-- a hull mesh that is gone takes them with it.
local emptyMeshes = setmetatable({}, { __mode = "k" })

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

---Shows `mounts` of `parent` empty: on each one's pad (`padded`, `MountPads`), an empty mount, in its
---hull style's form, drawn with its hull (a mesh of them all added to its render's, in its hull's
---coordinates: it moves with the hull and costs no entity), in place of those it showed before (none
---left when none of `mounts` shows). Mounts without a pad show nothing, nor do launchers (their pads'
---hatches are closed either way). The mesh is shared by the ships of a hull whose same mounts are empty.
---@param parent Entity
---@param mounts table[] Each {mountId, localPosition, surfaceNormal, footprintRadius, padded, mountRole}
---@param options { style: string|nil }|nil `style` as in `create`
---@return Mesh|nil mesh The empty mounts' mesh, nil when none shows
function TurretLoadoutGenerator:showEmpty(parent, mounts, options)
    local render = parent:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local hull = type(meshes) == "table" and meshes[1]
    if not hull or not hull.mesh then return nil end
    local form = TurretLooks:formOf(options and options.style)
    local shown = {}
    for _, mount in ipairs(mounts) do
        if mount.padded and mount.mountRole ~= Enums.Weapon.MountRole.Missile and mount.localPosition
            and mount.surfaceNormal and mount.footprintRadius then
            shown[#shown + 1] = mount
        end
    end
    -- The meshes it draws but the empty mounts shown before.
    local list = {}
    for _, entry in ipairs(meshes) do
        if not entry.emptyMounts then list[#list + 1] = entry end
    end
    if #shown == 0 then
        if #list ~= #meshes then render:setMeshes(list) end
        return nil
    end
    table.sort(shown, function(a, b) return a.mountId < b.mountId end)
    local ids = { form }
    for i, mount in ipairs(shown) do ids[i + 1] = mount.mountId end
    local key = table.concat(ids, "|")
    local byKey = emptyMeshes[hull.mesh]
    if not byKey then
        byKey = {}
        emptyMeshes[hull.mesh] = byKey
    end
    local mesh = byKey[key]
    if not mesh then
        mesh = Mesh.Create()
        for _, mount in ipairs(shown) do
            local p, n = mount.localPosition, mount.surfaceNormal
            MountPads:addEmpty(mesh, form, { p.x, p.y, p.z }, { n.x, n.y, n.z }, mount.footprintRadius)
        end
        -- Its occlusion (`uvx`, which the hull's metal shades it by): a little shaded, as the open deck
        -- round it is; darkened as its hull is.
        for i = 0, mesh:getVertexCount() - 1 do
            mesh:getVertex(i).uvx = EMPTY_OCCLUSION
        end
        HullMaterials.scaleAlbedo(mesh, HullMaterials.albedoOf(hull.mesh))
        byKey[key] = mesh
    end
    list[#list + 1] = { mesh = mesh, material = hull.material or Materials.Metal:instance(), emptyMounts = true }
    render:setMeshes(list)
    return mesh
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

        -- A laser's emitters glow in its beam's colour: one look for every laser, tinted per draw.
        local tint = self:emitterTintOf(mountWeapon)
        if tint then turret:get(Rendering.Render).emitterTint = tint end
        Registry:attachEntity(parent, turret)
        turrets[index] = {
            mountId = mount.mountId,
            entity = turret,
            localPosition = mount.localPosition,
            bodyLocalPosition = bodyLocalPosition,
            localRotation = mount.localRotation,
            surfaceNormal = mount.surfaceNormal,
            footprintRadius = mount.footprintRadius,
            padded = mount.padded,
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
        -- In a task (a station's spawn), the frames are drawn between its turrets, each whole.
        FrameScheduler:checkpoint()
    end

    return turrets
end

return TurretLoadoutGenerator()
