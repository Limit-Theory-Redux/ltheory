-- The mounts modelled on a hull, each in the hull style's form (`HullShapes:formSection`):
-- - Its pad, built into the hull's mesh where its socket ended up (`HullBuilder:finish`, `add`). A
--   gun's socket: a barbette sunk into the hull and standing a little proud of it, its deck closed;
--   on a flank (its normal across the hull's axis: a ship's up, a station's spire), a cradle: the
--   barbette standing further out, braced back to the hull along the axis on either side. A
--   launcher's (`MountRole.Missile`): a square plate with four closed hatches. Its turret stands on
--   the pad's centre.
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
-- A cradle, in the pad's radius: on a flank when its normal is no nearer the hull's axis than this
-- (the cosine); its deck's height; its braces' half thickness, how far across from the middle each
-- pair stands, where they leave the barbette and how far along the axis they reach at most (shorter
-- where the hull falls away), and how deep their feet sink into the hull.
local FLANK = 0.5
local CRADLE_DECK = 0.32
local BRACE, BRACE_ACROSS, BRACE_FROM, BRACE_FOOT_SINK = 0.05, 0.45, 0.85, 0.06
local BRACE_REACH = { 1.75, 1.45, 1.15 }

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
    F.way = way
    ---A direction `v` {x, y, z} across the pad, in its frame: its `x` and `y` (the part along the
    ---normal dropped), unit, or nil when it runs along the normal.
    function F.across(v)
        local x, y = v[1] * rx + v[2] * ry + v[3] * rz, v[1] * fx + v[2] * fy + v[3] * fz
        local l = math.sqrt(x * x + y * y)
        if l < 1e-6 then return nil end
        return x / l, y / l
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

---Whether a socket facing `normal` is on a flank of a hull whose axis is `axis` (both unit): its
---normal across the axis, not along it.
---@param normal number[]
---@param axis number[]|nil {x, y, z}; up (+y) when nil
---@return boolean
function MountPads:onFlank(normal, axis)
    axis = axis or { 0, 1, 0 }
    return math.abs(normal[1] * axis[1] + normal[2] * axis[2] + normal[3] * axis[3]) < FLANK
end

---A cradle's braces: on either side of its barbette along `axis`, two plates each from the
---barbette's edge back to the hull, as far out as the hull is there under them (`rays`).
local function braces(F, rays, normal, radius, axis)
    local ax, ay = F.across(axis)
    if not ax or not rays then return end
    local ex, ey = -ay, ax
    local reachLength = (CRADLE_DECK + 2) * radius
    local down = Vec3f(-normal[1] * reachLength, -normal[2] * reachLength, -normal[3] * reachLength)
    for _, s in ipairs({ 1, -1 }) do
        local ux, uy = ax * s, ay * s
        -- How far out it reaches: the furthest place along the axis where the hull is under it.
        local reach, foot
        for _, r in ipairs(BRACE_REACH) do
            local top = F.point(ux * r, uy * r, CRADLE_DECK)
            local t = rays:castLocalRay(Vec3f(top[1], top[2], top[3]), down, 1)
            if t >= 0 then
                reach, foot = r, CRADLE_DECK - t * reachLength / radius - BRACE_FOOT_SINK
                break
            end
        end
        if reach then
            for _, o in ipairs({ -BRACE_ACROSS, BRACE_ACROSS }) do
                -- Its profile: from the barbette's edge (its top just under the deck, its foot in the
                -- hull) out to its foot on the hull, a plate `BRACE` thick either side of `o` across.
                local function at(u, z, side)
                    local w = o + side * BRACE
                    return F.point(ux * u + ex * w, uy * u + ey * w, z)
                end
                local top, low = CRADLE_DECK - 0.04, math.min(foot, 0)
                for _, side in ipairs({ -1, 1 }) do
                    F.tri(at(BRACE_FROM, top, side), at(BRACE_FROM, low, side), at(reach, foot, side),
                        F.way(ex * side, ey * side, 0))
                end
                -- Its sloping back, and its underside (seen where the hull falls away under it).
                local du, dz = reach - BRACE_FROM, foot - top
                F.quad(at(BRACE_FROM, top, -1), at(BRACE_FROM, top, 1), at(reach, foot, 1), at(reach, foot, -1),
                    F.way(-ux * dz, -uy * dz, du))
                du, dz = reach - BRACE_FROM, foot - low
                F.quad(at(BRACE_FROM, low, -1), at(BRACE_FROM, low, 1), at(reach, foot, 1), at(reach, foot, -1),
                    F.way(ux * dz, uy * dz, -du))
            end
        end
    end
end

---Appends a socket's pad to `mesh` (the hull's, in its finished coordinates) at `at` facing `normal`
---(unit), `radius` across, sunk `sunk` into the hull: a launcher's hatch plate, else a gun's barbette,
---a cradle on a flank (`onFlank`). Returns where its turret stands: the middle of its deck.
---@param mesh Mesh
---@param form string|nil The hull style's form (`HullShapes:formSection`)
---@param launcher boolean Hatches, not a barbette
---@param at number[] {x, y, z}
---@param normal number[] {x, y, z}
---@param radius number
---@param sunk number
---@param rays RigidBody|nil The hull's trimesh before its pads (`HullRays`), where a cradle's braces
---land
---@param axis number[]|nil The hull's axis (`onFlank`)
---@return number[] top {x, y, z}
function MountPads:add(mesh, form, launcher, at, normal, radius, sunk, rays, axis)
    local F = frame(mesh, at, normal, radius)
    local deep = -sunk / radius
    if launcher then
        F.wall(SQUARE, 1, deep, DECK)
        F.ring(SQUARE, 0, 1, DECK)
        for _, c in ipairs(SQUARE) do
            F.block(c[1] * HATCH_AT, c[2] * HATCH_AT, HATCH, HATCH, DECK, HATCH_HEIGHT)
        end
        return F.point(0, 0, DECK)
    end
    local section = HullShapes:formSection(form)
    local deck = DECK
    if self:onFlank(normal, axis) then
        deck = CRADLE_DECK
        braces(F, rays, normal, radius, axis or { 0, 1, 0 })
    end
    F.wall(section, 1, deep, deck)
    F.ring(section, 0, 1, deck)
    return F.point(0, 0, deck)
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
