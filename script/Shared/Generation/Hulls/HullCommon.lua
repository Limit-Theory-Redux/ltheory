-- What the hull generators share: picking a preset from the seed when the params name none, a
-- generator record for the ship data, and mount sockets from descriptors.
-- Design: doc/script/ship-generators.md

local FlameProfile = require("Shared.Generation.Hulls.FlameProfile")

---@class HullCommon
---@overload fun(self: HullCommon): HullCommon class internal
---@overload fun(): HullCommon class external
local HullCommon = Class("HullCommon", function() end)

---The params' flame preset, or one drawn from the seed's RNG.
---@param rng RNG
---@param params table
---@return string
function HullCommon:preset(rng, params)
    if params.preset then return params.preset end
    local names = FlameProfile.presetNames
    return names[math.floor(rng:getUniform() * #names) + 1]
end

---@param id string
---@param seed integer
---@param params table
---@param sockets table[]
---@return table
function HullCommon:record(id, seed, params, sockets)
    -- `normals`: the builder set the mesh's normals (faceted or auto-smoothed); keep them.
    -- `albedo`: how bright the hull's metal is (the occlusion channel is scaled by it; clean, open
    -- generated surfaces are barely occluded and would glare).
    return { id = id, version = 1, seed = seed, preset = params.preset, socketCount = #sockets, normals = true,
        albedo = params.albedo or 0.15 }
end

---A pair of sockets (port and starboard) from a descriptor, at `x` either side, `y` up, `z` along, its
---surface facing `normal` (mirrored in x for the port side).
---@param builder HullBuilder
---@param descriptor table {pairId, zone, surfaceBand, mountSizeClass, mountRole}
---@param x number The starboard side's x (positive)
---@param y number
---@param z number
---@param normal number[]|nil {x, y, z}, up by default
---@param footprint number The pad's radius
function HullCommon:socketPair(builder, descriptor, x, y, z, normal, footprint)
    local Weapon = Enums.Weapon
    normal = normal or { 0, 1, 0 }
    for _, side in ipairs({ Weapon.MountSide.Port, Weapon.MountSide.Starboard }) do
        local sign = side == Weapon.MountSide.Port and -1 or 1
        builder:socket({
            socketId = (descriptor.pairId or "hardpoint") .. "_" .. side,
            pairId = descriptor.pairId,
            zone = descriptor.zone or Weapon.MountZone.Fore,
            side = side,
            surfaceBand = descriptor.surfaceBand or Weapon.MountSurfaceBand.Top,
            mountSizeClass = descriptor.mountSizeClass or Weapon.MountSizeClass.M,
            mountRole = descriptor.mountRole or Weapon.MountRole.Line,
            localPosition = { sign * x, y, z },
            surfaceNormal = { sign * normal[1], normal[2], normal[3] },
            footprintRadius = footprint,
            forwardClearance = footprint * 4,
            clearanceHeight = footprint * 0.5,
        })
    end
end

return HullCommon()
