-- What the hull generators share: a generator record for the ship data, and mount sockets from
-- descriptors.
-- Design: doc/script/ship-generators.md

---@class HullCommon
---@overload fun(self: HullCommon): HullCommon class internal
---@overload fun(): HullCommon class external
local HullCommon = Class("HullCommon", function() end)

---What a kind and a style's form add to a seed: two kinds of one seed, or two factions', are two designs, not one at
---two sizes or in two coats.
---@param kind string|nil
---@param form string|nil
---@return integer
function HullCommon.saltOf(kind, form)
    local name, salt = (kind or "") .. (form or ""), 0
    for i = 1, #name do salt = (salt * 31 + name:byte(i)) % 1000003 end
    return salt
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

---Where along a section's top a deck socket can sit, near `x` (starboard, positive): within one face of
---the outline (`points`, {x, y} with y up), clear of its corners, where mirrored mounts find mirrored
---faces; on the flat top when the section has one and `x` would put it on a steep face beyond it.
---@param points number[][]
---@param x number
---@return number x, number y The point on the outline's top
function HullCommon:deckPoint(points, x)
    -- The upper outline, starboard half, by x.
    local upper = {}
    for _, p in ipairs(points) do
        if p[2] >= 0 and p[1] >= -1e-9 then upper[#upper + 1] = p end
    end
    table.sort(upper, function(a, b) return a[1] < b[1] end)
    if #upper < 2 then return x, 0 end
    local function faceAt(px)
        for i = 1, #upper - 1 do
            if px <= upper[i + 1][1] then return upper[i], upper[i + 1] end
        end
        return upper[#upper - 1], upper[#upper]
    end
    local function yOn(a, b, px)
        local t = (b[1] - a[1]) > 1e-9 and (px - a[1]) / (b[1] - a[1]) or 0
        return a[2] + (b[2] - a[2]) * t
    end
    local a, b = faceAt(x)
    local width = b[1] - a[1]
    local steep = width > 1e-9 and math.abs(b[2] - a[2]) / width > 0.6
    -- A flat top: the first face from the centre line, when it is nearly level and broad (not one
    -- facet of a rounded section).
    local flatA, flatB = upper[1], upper[2]
    local halfWidth = upper[#upper][1]
    local flat = (flatB[1] - flatA[1]) > halfWidth * 0.25
        and math.abs(flatB[2] - flatA[2]) / (flatB[1] - flatA[1]) < 0.2
    if steep and flat then
        x = math.min(x, flatB[1] * 0.75)
        return x, yOn(flatA, flatB, x)
    end
    -- Clear of the face's corners.
    local margin = width * 0.2
    x = math.max(a[1] + margin, math.min(b[1] - margin, x))
    return x, yOn(a, b, x)
end

---A pair of sockets (port and starboard) from a descriptor, at `x` either side, `y` up, `z` along, its
---surface facing `normal` (mirrored in x for the port side).
---@param builder HullBuilder
---@param descriptor table {pairId, zone, surfaceBand, mountSizeClass, mountRole, facing}: `facing` {x, y, z}
---(mirrored like `normal`) where its turret rests, at right angles to `normal`; `alternatives`
---{localPosition, surfaceNormal}[] (the starboard side's) its other places, should the hull stand in
---its way where it is
---@param x number The starboard side's x (positive)
---@param y number
---@param z number
---@param normal number[]|nil {x, y, z}, up by default
---@param footprint number The pad's radius
---@param onTag integer|nil The part (`HullBuilder.Tag`) the sockets are snapped onto; any by default
---@param plinth boolean|nil Whether the hull models what the guns stand on: no pad is built (`HullBuilder:finish`)
function HullCommon:socketPair(builder, descriptor, x, y, z, normal, footprint, onTag, plinth)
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
            -- Where its turret rests (discovery's default, +z, unless given): never along its normal.
            facing = descriptor.facing and Vec3f(sign * descriptor.facing[1], descriptor.facing[2], descriptor.facing[3]),
            footprintRadius = footprint,
            forwardClearance = footprint * 4,
            clearanceHeight = footprint * 0.5,
            onTag = onTag,
            plinth = plinth,
            -- Its other places, starboard (`HullBuilder:finish` takes the first in the open).
            alternatives = descriptor.alternatives,
        })
    end
end

return HullCommon()
