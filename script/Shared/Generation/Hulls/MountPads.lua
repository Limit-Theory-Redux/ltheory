-- The mounts modelled on a hull, each in the hull style's form (`HullShapes:formSection`):
-- - Its pad, built into the hull's mesh where its socket ended up (`HullBuilder:finish`, `add`). A
--   gun's socket: a barbette sunk into the hull and standing a little proud of it, its deck closed.
--   A launcher's (`MountRole.Missile`): a square plate with four closed hatches. Its turret stands
--   on the pad's centre.
-- - An empty mount (`addEmpty`), on a gun's pad that has nothing fitted: a bearing ring, a bolt circle,
--   a cable port and a capped centre in the accent colour. It is no part of the hull: a ship's empty
--   mounts are a mesh of their own drawn with its hull (`TurretLoadoutGenerator:showEmpty`), so what
--   is fitted changes what shows, with no hull rebuilt. A pad is as large as its socket's footprint,
--   whatever turret it carries (one design flies at several sizes, its turrets sized in metres), so
--   the empty look is not left for a small turret to hide.
-- Design: doc/script/ship-generators.md

local HullShapes = require("Shared.Generation.Hulls.HullShapes")

---@class MountPads
---@overload fun(self: MountPads): MountPads class internal
---@overload fun(): MountPads class external
local MountPads = Class("MountPads", function() end)

-- In the pad's radius: how far its deck stands proud of the hull.
local DECK = 0.12
-- An empty mount, in the pad's radius: its bearing ring's outer and inner edge and height, its cap's
-- radius and height, its bolt circle's radius, a bolt's half size and height, its cable port's place.
local BEARING, BEARING_IN, BEARING_HEIGHT = 0.8, 0.72, 0.025
local CAP, CAP_HEIGHT = 0.36, 0.05
local BOLTS, BOLT_AT, BOLT, BOLT_HEIGHT = 8, 0.58, 0.035, 0.04
local PORT_AT = -0.9
-- How deep a pad is sunk into the hull, in its radius, and at most this share of the hull's thickness
-- under it (a pad on a thin wing must not show through its far side); at least `SUNK_LEAST`.
local SUNK, SUNK_SHARE, SUNK_LEAST = 0.6, 0.45, 0.05
-- A launcher's hatches: each one's half size and height, in the plate's half size, and how far from
-- the centre each hatch's middle is.
local HATCH, HATCH_HEIGHT, HATCH_AT = 0.42, 0.035, 0.48
-- The hull material's part tags (`HullBuilder.Tag`): a fitting, and an inlay in the accent colour.
local TAG_FITTING, TAG_INLAY = 3, 4
local SQUARE = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }

---The pieces a mount is built of, appended to `mesh` in the frame of a socket at `at` facing `normal`
---(unit), its forward `MountPads:forwardOf` it, `radius` its pad's: points `x` right, `y` forward, `z`
---up its normal, in the pad's radius. Each face its own vertices (flat).
local function frame(mesh, at, normal, radius)
    local nx, ny, nz = normal[1], normal[2], normal[3]
    local forward = MountPads:forwardOf(normal)
    local fx, fy, fz = forward[1], forward[2], forward[3]
    local rx, ry, rz = fy * nz - fz * ny, fz * nx - fx * nz, fx * ny - fy * nx
    local px, py, pz = at[1], at[2], at[3]
    local R = radius
    local F = {}
    local up = { nx, ny, nz }

    function F.point(x, y, z)
        x, y, z = x * R, y * R, z * R
        return { px + rx * x + fx * y + nx * z, py + ry * x + fy * y + ny * z, pz + rz * x + fz * y + nz * z }
    end
    local function way(x, y, z)
        return { rx * x + fx * y + nx * z, ry * x + fy * y + ny * z, rz * x + fz * y + nz * z }
    end
    ---A face, turned to face along `hint`'s way.
    function F.tri(a, b, c, hint, tag)
        local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
        local cx, cy, cz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local l = math.sqrt(cx * cx + cy * cy + cz * cz)
        if l < 1e-14 then return end
        cx, cy, cz = cx / l, cy / l, cz / l
        if cx * hint[1] + cy * hint[2] + cz * hint[3] < 0 then
            b, c = c, b
            cx, cy, cz = -cx, -cy, -cz
        end
        local n = mesh:getVertexCount()
        tag = tag or TAG_FITTING
        mesh:addVertex(a[1], a[2], a[3], cx, cy, cz, 0, tag)
        mesh:addVertex(b[1], b[2], b[3], cx, cy, cz, 0, tag)
        mesh:addVertex(c[1], c[2], c[3], cx, cy, cz, 0, tag)
        mesh:addTri(n, n + 1, n + 2)
    end
    function F.quad(a, b, c, d, hint, tag)
        F.tri(a, b, c, hint, tag)
        F.tri(a, c, d, hint, tag)
    end
    ---A wall round `section` (unit points {x, y}) at `scale`, from height `z0` to `z1`, facing out
    ---(`inward`: in), its middle at `ox, oy`.
    function F.wall(section, scale, z0, z1, inward, ox, oy)
        ox, oy = ox or 0, oy or 0
        local count = #section
        for i = 1, count do
            local s0, s1 = section[i], section[i % count + 1]
            local mx, my = (s0[1] + s1[1]) / 2, (s0[2] + s1[2]) / 2
            local hint = inward and way(-mx, -my, 0) or way(mx, my, 0)
            F.quad(F.point(ox + s0[1] * scale, oy + s0[2] * scale, z0), F.point(ox + s1[1] * scale, oy + s1[2] * scale, z0),
                F.point(ox + s1[1] * scale, oy + s1[2] * scale, z1), F.point(ox + s0[1] * scale, oy + s0[2] * scale, z1),
                hint)
        end
    end
    ---A flat ring between `inner` and `outer` (0: a fan from the middle) at height `z`, facing up.
    function F.ring(section, inner, outer, z, tag)
        local count = #section
        for i = 1, count do
            local s0, s1 = section[i], section[i % count + 1]
            local a, b = F.point(s0[1] * outer, s0[2] * outer, z), F.point(s1[1] * outer, s1[2] * outer, z)
            if inner <= 0 then
                F.tri(F.point(0, 0, z), a, b, up, tag)
            else
                F.quad(a, b, F.point(s1[1] * inner, s1[2] * inner, z), F.point(s0[1] * inner, s0[2] * inner, z), up, tag)
            end
        end
    end
    ---A block standing on height `z`, `hx` by `hy` round `ox, oy`, `h` high.
    function F.block(ox, oy, hx, hy, z, h, tag)
        F.wall({ { hx, hy }, { -hx, hy }, { -hx, -hy }, { hx, -hy } }, 1, z, z + h, false, ox, oy)
        F.quad(F.point(ox + hx, oy + hy, z + h), F.point(ox - hx, oy + hy, z + h), F.point(ox - hx, oy - hy, z + h),
            F.point(ox + hx, oy - hy, z + h), up, tag)
    end
    return F
end

---Appends a socket's pad to `mesh` (the hull's, in its finished coordinates) at `at` facing `normal`
---(unit), `radius` across, sunk `sunk` into the hull. Returns where its turret stands: the middle of
---its deck.
---@param mesh Mesh
---@param form string|nil The hull style's form (`HullShapes:formSection`)
---@param launcher boolean Hatches, not a barbette
---@param at number[] {x, y, z}
---@param normal number[] {x, y, z}
---@param radius number
---@param sunk number
---@return number[] top {x, y, z}
function MountPads:add(mesh, form, launcher, at, normal, radius, sunk)
    local F = frame(mesh, at, normal, radius)
    local deep = -sunk / radius
    if launcher then
        F.wall(SQUARE, 1, deep, DECK)
        F.ring(SQUARE, 0, 1, DECK)
        for _, c in ipairs(SQUARE) do
            F.block(c[1] * HATCH_AT, c[2] * HATCH_AT, HATCH, HATCH, DECK, HATCH_HEIGHT)
        end
    else
        local section = HullShapes:formSection(form)
        F.wall(section, 1, deep, DECK)
        F.ring(section, 0, 1, DECK)
    end
    return F.point(0, 0, DECK)
end

---Appends an empty mount to `mesh` on a gun's pad whose deck's middle is `top` (`add`'s), facing
---`normal`, `radius` across: a bearing ring, a bolt circle, a cable port aft and a capped centre in the
---accent colour, in the hull style's form. Its occlusion (`uvx`) is the caller's to set.
---@param mesh Mesh
---@param form string|nil
---@param top number[] {x, y, z}
---@param normal number[] {x, y, z}
---@param radius number
function MountPads:addEmpty(mesh, form, top, normal, radius)
    local F = frame(mesh, top, normal, radius)
    local section = HullShapes:formSection(form)
    F.wall(section, BEARING, 0, BEARING_HEIGHT)
    F.wall(section, BEARING_IN, 0, BEARING_HEIGHT, true)
    F.ring(section, BEARING_IN, BEARING, BEARING_HEIGHT)
    F.wall(section, CAP, 0, CAP_HEIGHT)
    F.ring(section, 0, CAP, CAP_HEIGHT, TAG_INLAY)
    for i = 0, BOLTS - 1 do
        local a = (i + 0.5) / BOLTS * math.pi * 2
        F.block(math.cos(a) * BOLT_AT, math.sin(a) * BOLT_AT, BOLT, BOLT, 0, BOLT_HEIGHT)
    end
    F.block(0, PORT_AT * BEARING_IN, 0.08, 0.05, 0, 0.035)
end

---How deep a pad of `radius` at `at` facing `normal` may be sunk: `SUNK` of its radius, at most
---`SUNK_SHARE` of the hull's thickness under it (along the normal, `rays`: the hull's trimesh, in its
---coordinates), at least `SUNK_LEAST` of its radius.
---@param rays RigidBody|nil
---@param at number[]
---@param normal number[]
---@param radius number
---@return number
function MountPads:sunk(rays, at, normal, radius)
    local depth = SUNK * radius
    if rays then
        local inset, reach = radius * 0.002, 2 * radius
        local origin = Vec3f(at[1] - normal[1] * inset, at[2] - normal[2] * inset, at[3] - normal[3] * inset)
        local t = rays:castLocalRay(origin, Vec3f(-normal[1] * reach, -normal[2] * reach, -normal[3] * reach), 1)
        if t >= 0 then depth = math.min(depth, (t * reach + inset) * SUNK_SHARE) end
    end
    return math.max(depth, SUNK_LEAST * radius)
end

---A pad's forward: the hull's nose (-z) across `normal`, else up, else right; the same for the pad and
---its empty mount.
---@param normal number[]
---@return number[]
function MountPads:forwardOf(normal)
    local nx, ny, nz = normal[1], normal[2], normal[3]
    for _, d in ipairs({ { 0, 0, -1 }, { 0, 1, 0 }, { 1, 0, 0 } }) do
        local dot = d[1] * nx + d[2] * ny + d[3] * nz
        local x, y, z = d[1] - nx * dot, d[2] - ny * dot, d[3] - nz * dot
        local l = math.sqrt(x * x + y * y + z * z)
        if l > 0.2 then return { x / l, y / l, z / l } end
    end
    return { 1, 0, 0 }
end

return MountPads()
