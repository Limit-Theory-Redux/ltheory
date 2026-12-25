-- Detail at three scales for generated hulls, as the references build it: a part's mass (chamfered slabs,
-- long and rectilinear), its plates and frames (raised plates with seams between, a rib now and then), and
-- greebles (small machinery: vents, tanks, pipes, antennas). Greebles gather where parts join and work (a
-- node, a dock, the hub: `greebles` with `cluster`) and leave quiet runs between; detail repeated evenly
-- reads as made by a pattern, not built. Everything is lofted with its faces outward as built (`loft`
-- without turning), so a flat piece (a plate, a deck ring) keeps them so.
-- Sizes are in the builder's units (a station's metres). Frames are {o, x, y, z}, unit axes, x cross y = z,
-- in the builder's current frame (`HullBuilder:framed`).
-- Design: doc/script/hull-grammars.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")

local HullDetail = {}

local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

local function unit(a)
    local l = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end

---A frame at `o`, its z along `z` and its y as near `up` (default +y) as it can be.
---@return table frame {o, x, y, z}
function HullDetail.frame(o, z, up)
    z = unit(z)
    up = up or { 0, 1, 0 }
    if math.abs(z[1] * up[1] + z[2] * up[2] + z[3] * up[3]) > 0.98 then
        up = math.abs(z[1]) < 0.9 and { 1, 0, 0 } or { 0, 0, 1 }
    end
    local x = unit(cross(up, z))
    return { o = o, x = x, y = cross(z, x), z = z }
end

-- An eight-point section, a rectangle `ax` by `ay` (half sizes) with its corners cut by `c`, round
-- counterclockwise: lofted along z rising, its faces turn outward.
local function section(ax, ay, c, z)
    c = math.max(c, math.min(ax, ay) * 0.02)
    return { z = z, points = {
        { ax, -ay + c, z }, { ax, ay - c, z }, { ax - c, ay, z }, { -ax + c, ay, z },
        { -ax, ay - c, z }, { -ax, -ay + c, z }, { -ax + c, -ay, z }, { ax - c, -ay, z },
    } }
end

---A slab: a box `hx`, `hy`, `hz` (half sizes) in frame `f`, its long edges and its ends chamfered by `ch`.
---The mass of a module, a tower, a plate.
function HullDetail.slab(builder, f, hx, hy, hz, ch)
    ch = math.max(0, math.min(ch or 0, hx * 0.45, hy * 0.45, hz * 0.45))
    builder:framed(f, function()
        local e = ch * 0.6
        builder:loft({ section(hx - e, hy - e, ch * 0.4, -hz), section(hx, hy, ch, -hz + e),
            section(hx, hy, ch, hz - e), section(hx - e, hy - e, ch * 0.4, hz) })
    end)
end

---A cylinder of radius `r` round frame `f`'s z, from -`hz` to `hz`, `sides` sides: a tank, a pipe, a vent.
function HullDetail.cylinder(builder, f, r, hz, sides)
    sides = sides or 8
    builder:framed(f, function()
        local rings = {}
        for k, z in ipairs({ -hz, hz }) do
            local points = {}
            for i = 0, sides - 1 do
                local a = (i + 0.5) / sides * math.pi * 2
                points[#points + 1] = { math.cos(a) * r, math.sin(a) * r, z }
            end
            rings[k] = { z = z, points = points }
        end
        builder:loft(rings)
    end)
end

---A prism or a pod round frame `f`'s z, `sides` sides, `ax` by `ay` across (half sizes): its girth along z
---as `girth`, {z, scale} pairs with z rising; `flute` scallops its section into `lobes` lobes (0: none). A
---faceted crystal (few sides, pointed ends), a grown pod (many sides, swelling and narrowing), a spire.
function HullDetail.prism(builder, f, ax, ay, girth, sides, turn, flute, lobes)
    turn, flute, lobes = turn or 0, flute or 0, lobes or 6
    builder:framed(f, function()
        local rings = {}
        for k, q in ipairs(girth) do
            local points = {}
            for i = 0, sides - 1 do
                local a = turn + i / sides * math.pi * 2
                local r = q[2] * (1 + flute * math.cos(lobes * a))
                points[#points + 1] = { math.cos(a) * ax * r, math.sin(a) * ay * r, q[1] }
            end
            rings[k] = { z = q[1], points = points }
        end
        builder:loft(rings)
    end)
end

---A flat ring round frame `f`'s z: its section `prof`, {r, z} pairs round clockwise as seen with r to the
---right and z up (top lip, outer edge, underside, inner edge), turned round in `sides` steps. A deck ring
---with stepped lips, a landing ring.
function HullDetail.annulus(builder, f, prof, sides)
    builder:framed(f, function()
        local rings = {}
        for k = 0, sides do
            local a = k / sides * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local points = {}
            for i, q in ipairs(prof) do points[i] = { c * q[1], s * q[1], q[2] } end
            rings[#rings + 1] = { z = 0, points = points }
        end
        builder:loft(rings)
    end)
end

---Plates on a face: `f` the face's frame (its y out of the face, its z along it), the face `hw` wide and
---`hl` long (half sizes), the plates `t` thick. Plates of their own lengths with seams between, some split
---in two across; now and then a rib (a raised band across, grimed) or a bare stretch (a recess).
---@param opts table|nil { ribs = share of ribs (0.12), bare = share left bare (0.1) }
function HullDetail.plates(builder, rng, f, hw, hl, t, opts)
    opts = opts or {}
    local gap = t * 1.5
    local ribs, bare = opts.ribs or 0.12, opts.bare or 0.1
    builder:framed(f, function()
        local z = -hl
        while z < hl - gap * 2 do
            local len = math.min(hl - z, hw * 2 * rng:getUniformRange(0.5, 1.8))
            if hl - z - len < hw * 0.6 then len = hl - z end
            local zc = z + len / 2
            local k = rng:getUniform()
            if k < ribs then
                local half = math.min(len * 0.5, t * 4)
                builder:tagged(HullBuilder.grimed(0.6), function()
                    HullDetail.slab(builder, { o = { 0, t * 1.2, zc }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                        z = { 0, 0, 1 } }, hw + t, t * 1.2, half, t * 0.6)
                end)
            elseif k > 1 - bare then
                -- A recess: left bare.
            else
                local split = hw > t * 12 and rng:getUniform() < 0.35
                local cols = split and { { -hw / 2, hw / 2 - gap / 2 }, { hw / 2, hw / 2 - gap / 2 } }
                    or { { 0, hw - gap / 2 } }
                for _, q in ipairs(cols) do
                    HullDetail.slab(builder, { o = { q[1], t * 0.5, zc }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                        z = { 0, 0, 1 } }, q[2], t * 0.5, len / 2 - gap / 2, t * 0.5)
                end
            end
            z = z + len
        end
    end)
end

---Greebles on a face: `n` pieces of small machinery `size` across or less, on the face of frame `f` (its y
---out of the face) `hw` by `hl` (half sizes). With `cluster` they gather toward its middle (where parts
---join), else spread over it. Vent units, tanks lying along it, vent stacks, pipe runs and antennas.
function HullDetail.greebles(builder, rng, f, hw, hl, n, size, cluster)
    local function along() return { 0, 0, 1 } end
    builder:framed(f, function()
        for _ = 1, n do
            local x, z
            if cluster then
                x = (rng:getUniform() + rng:getUniform() - 1) * hw
                z = (rng:getUniform() + rng:getUniform() - 1) * hl
            else
                x, z = rng:getUniformRange(-hw, hw), rng:getUniformRange(-hl, hl)
            end
            local s = size * rng:getUniformRange(0.35, 1)
            local k = rng:getUniform()
            local turned = rng:getUniform() < 0.5
            local ax, az = turned and { 0, 0, 1 } or { 1, 0, 0 }, turned and { -1, 0, 0 } or along()
            if k < 0.45 then
                local hx, hy, hz = s * rng:getUniformRange(0.25, 0.5), s * rng:getUniformRange(0.15, 0.35),
                    s * rng:getUniformRange(0.3, 0.8)
                HullDetail.slab(builder, { o = { x, hy, z }, x = ax, y = { 0, 1, 0 }, z = az }, hx, hy, hz,
                    math.min(hx, hy) * 0.25)
            elseif k < 0.62 then
                local r = s * 0.22
                HullDetail.cylinder(builder, { o = { x, r, z }, x = ax, y = { 0, 1, 0 }, z = az }, r, s * 0.55, 10)
            elseif k < 0.78 then
                local r, h = s * 0.14, s * rng:getUniformRange(0.4, 0.9)
                HullDetail.cylinder(builder, { o = { x, h / 2, z }, x = { 1, 0, 0 }, y = { 0, 0, -1 },
                    z = { 0, 1, 0 } }, r, h / 2, 8)
                HullDetail.cylinder(builder, { o = { x, h, z }, x = { 1, 0, 0 }, y = { 0, 0, -1 },
                    z = { 0, 1, 0 } }, r * 1.4, s * 0.04, 8)
            elseif k < 0.92 then
                local r = s * 0.06
                HullDetail.cylinder(builder, { o = { x, r * 1.5, z }, x = ax, y = { 0, 1, 0 }, z = az }, r,
                    s * 1.6, 6)
            else
                local h = s * rng:getUniformRange(1.2, 2.4)
                HullDetail.slab(builder, { o = { x, s * 0.08, z }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                    z = { 0, 0, 1 } }, s * 0.12, s * 0.08, s * 0.12, s * 0.03)
                HullDetail.cylinder(builder, { o = { x, h / 2, z }, x = { 1, 0, 0 }, y = { 0, 0, -1 },
                    z = { 0, 1, 0 } }, s * 0.02, h / 2, 4)
            end
        end
    end)
end

---A node where modules or spars join, in frame `f` (z along the run through it): a chamfered block `s`
---across, collars on its two ends, greebles gathered on its top. The detail of a run sits here.
function HullDetail.node(builder, rng, f, s, ch)
    HullDetail.slab(builder, f, s * 0.5, s * 0.5, s * 0.5, ch or s * 0.12)
    builder:framed(f, function()
        for _, sd in ipairs({ -1, 1 }) do
            HullDetail.slab(builder, { o = { 0, 0, sd * s * 0.5 }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                z = { 0, 0, 1 } }, s * 0.36, s * 0.36, s * 0.06, s * 0.08)
        end
        HullDetail.greebles(builder, rng, { o = { 0, s * 0.5, 0 }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
            z = { 0, 0, 1 } }, s * 0.4, s * 0.4, 3, s * 0.35, true)
    end)
end

---A module: a long slab in frame `f` (z along its run), `hx` wide and `hy` high, `hz` long (half sizes).
---Its sides (x) stay bare for the hull's windows; plates on its top and underside (y), a rib now and then.
function HullDetail.module(builder, rng, f, hx, hy, hz, ch, bodyTag)
    builder:tagged(bodyTag or HullBuilder.Tag.Body, function()
        HullDetail.slab(builder, f, hx, hy, hz, ch)
    end)
    local t = math.min(hx, hy) * 0.06
    builder:framed(f, function()
        for _, sd in ipairs({ 1, -1 }) do
            HullDetail.plates(builder, rng, { o = { 0, sd * hy, 0 }, x = { sd, 0, 0 }, y = { 0, sd, 0 },
                z = { 0, 0, 1 } }, hx - ch * 1.2, hz - ch * 1.2, t)
        end
    end)
end

return HullDetail
