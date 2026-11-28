-- A station, built as the ships of its style are (doc/script/station-generators.md). A station reads
-- as one big primary form, a few secondary modules and small detail, and each style has its own
-- primary form, in the shapes its ships are built of:
--   industrial  a spindle with a hub, a broad habitat ring on spokes, cargo racks; docks at the ends;
--   crystalline a faceted shard (a long bipyramid) with crystal spires, glass at their tips;
--   organic     a chain of lobes with pods on curving stalks and blade vanes;
--   ancient     a stepped monolith, terraces banded with inlay, towers on its shoulders.
-- Docking bays are marked as ports (a mouth and the way out). Modules by the station's job:
--   PowerPlant  reactor spheres off the primary's end in containment rings, radiator fins;
--   Refinery    tank clusters round the primary;
--   Foundry     fat smelter sections and long radiator fins;
--   Outpost     a smaller primary, fewer bays, a mast;
--   Colony      a habitat torus and habitat drums (lit decks).
-- Greebles and plates come from `HullParts`; the main body is tagged for windows, as on ships.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")

---@class StationHull
---@overload fun(self: StationHull): StationHull class internal
---@overload fun(): StationHull class external
local StationHull = Class("StationHull", function(self)
    self.id = "station"
end)

local function pick(rng, range)
    if type(range) == "number" then return range end
    return rng:getUniformRange(range[1], range[2])
end

---A section of the style's form, radius `r` (half sizes `rx`, `ry`), centred on (cx, cy).
local function section(form, rx, ry, cx, cy)
    local points
    if form == "crystalline" then
        points = HullShapes:slab(6, rx, ry, 1)
    elseif form == "ancient" then
        points = HullShapes:slab(16, rx, ry, 0.12)
    elseif form == "organic" then
        points = {}
        for i = 0, 23 do
            local a = math.pi / 2 + i / 24 * math.pi * 2
            local lobe = 1 + 0.12 * math.cos(5 * (a - math.pi / 2))
            points[#points + 1] = { math.cos(a) * rx * lobe, math.sin(a) * ry * lobe }
        end
    else
        points = HullShapes:slab(8, rx, ry, 0.35)
    end
    if cx or cy then
        for _, p in ipairs(points) do p[1], p[2] = p[1] + (cx or 0), p[2] + (cy or 0) end
    end
    return points
end

---A tube along z through rings of the form's section: { {z, rx, ry}, ... }, centred on (cx, cy).
local function tube(builder, form, profile, cx, cy)
    local rings = {}
    for _, s in ipairs(profile) do
        rings[#rings + 1] = { z = s[1], points = section(form, s[2], s[3] or s[2], cx, cy) }
    end
    builder:loft(rings)
    return rings
end

---A square tube from `a` to `b` (any direction), half widths `hw` across, `hh` up: a bay, a spar, a mast.
local function beam(builder, a, b, hw, hh)
    local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local l = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    dx, dy, dz = dx / l, dy / l, dz / l
    -- Axes across: "up" toward +z unless along it.
    local ux, uy, uz = 0, 0, 1
    if math.abs(dz) > 0.9 then ux, uy, uz = 0, 1, 0 end
    local rx, ry, rz = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    ux, uy, uz = ry * dz - rz * dy, rz * dx - rx * dz, rx * dy - ry * dx
    -- Rings along its length, not only at its ends: occlusion is taken per vertex, and the ends are
    -- buried in what the beam joins.
    local rings = {}
    local steps = 6
    for k = 0, steps do
        local t = k / steps
        local p = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
        local points = {}
        for _, c in ipairs({ { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }) do
            points[#points + 1] = { p[1] + rx * hw * c[1] + ux * hh * c[2], p[2] + ry * hw * c[1] + uy * hh * c[2],
                p[3] + rz * hw * c[1] + uz * hh * c[2] }
        end
        rings[#rings + 1] = { z = p[3], points = points }
    end
    builder:loft(rings, true)
end

---A section of the column or a pod: a short drum along z from `z0` to `z1`, its ends chamfered.
local function drum(builder, form, z0, z1, rx, ry, cx, cy)
    local c = math.min((z1 - z0) * 0.2, math.min(rx, ry) * 0.3)
    local profile = { { z0, rx * 0.8, ry * 0.8 } }
    for k = 0, 4 do profile[#profile + 1] = { z0 + c + (z1 - z0 - 2 * c) * k / 4, rx, ry } end
    profile[#profile + 1] = { z1, rx * 0.8, ry * 0.8 }
    tube(builder, form, profile, cx, cy)
end

---A tube along a path of points (any direction): `radii` per point (or one for all), `sides` sides,
---turned `turn` round the path. Stalks, spires, spokes.
local function sweep(builder, path, radii, sides, turn)
    sides = sides or 8
    turn = turn or math.pi / sides
    local rings = {}
    for k, p in ipairs(path) do
        local q0, q1 = path[math.max(k - 1, 1)], path[math.min(k + 1, #path)]
        local tx, ty, tz = q1[1] - q0[1], q1[2] - q0[2], q1[3] - q0[3]
        local tl = math.max(math.sqrt(tx * tx + ty * ty + tz * tz), 1e-9)
        tx, ty, tz = tx / tl, ty / tl, tz / tl
        local ux, uy, uz = 0, 0, 1
        if math.abs(tz) > 0.9 then ux, uy, uz = 1, 0, 0 end
        local rx, ry, rz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
        local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
        rx, ry, rz = rx / rl, ry / rl, rz / rl
        ux, uy, uz = ry * tz - rz * ty, rz * tx - rx * tz, rx * ty - ry * tx
        local r = type(radii) == "table" and radii[k] or radii
        local points = {}
        for i = 0, sides - 1 do
            local a = turn + i / sides * math.pi * 2
            local c, s = math.cos(a) * r, math.sin(a) * r
            points[#points + 1] = { p[1] + rx * c + ux * s, p[2] + ry * c + uy * s, p[3] + rz * c + uz * s }
        end
        rings[#rings + 1] = { z = p[3], points = points }
    end
    builder:loft(rings, true)
end

---Points from `a` to `b` in `n` steps, bowed by `bow` (an offset {x, y, z} at the middle).
local function path(a, b, n, bow)
    local list = {}
    for k = 0, n do
        local t = k / n
        local w = 4 * t * (1 - t)
        list[#list + 1] = { a[1] + (b[1] - a[1]) * t + (bow and bow[1] * w or 0), a[2] + (b[2] - a[2]) * t + (bow and bow[2] * w or 0),
            a[3] + (b[3] - a[3]) * t + (bow and bow[3] * w or 0) }
    end
    return list
end

---A torus round the z axis at height `z`, radius `r`: its section `tr` across (radial) and `th` along z.
local function ring(builder, z, r, tr, th, sides)
    sides = sides or 8
    local rings = {}
    for k = 0, 40 do
        local phi = k / 40 * math.pi * 2
        local cphi, sphi = math.cos(phi), math.sin(phi)
        local points = {}
        for i = 0, sides - 1 do
            local a = math.pi / sides + i / sides * math.pi * 2
            local d = r + math.cos(a) * tr
            points[#points + 1] = { cphi * d, sphi * d, z + math.sin(a) * th }
        end
        rings[#rings + 1] = { z = z, points = points }
    end
    builder:loft(rings, true)
end

---A profile along z ({ {z, r}, ... }, z rising) as a girth function: the radius at any z.
local function girthOf(profile)
    return function(z)
        if z <= profile[1][1] then return profile[1][2] end
        for k = 2, #profile do
            local a, b = profile[k - 1], profile[k]
            if z <= b[1] then
                local t = (z - a[1]) / math.max(b[1] - a[1], 1e-9)
                return a[2] + (b[2] - a[2]) * t
            end
        end
        return profile[#profile][2]
    end
end

-- The primary forms, by style: each builds its primary and its docking bays, and returns
-- { girth = fn(z) -> radius, spine = rings for HullParts, dock = {z, reach} (where a habitat torus
-- would go), ends = {zMin, zMax} }. `ctx` = {builder, rng, form, kind, H, R, outpost, reactorEnds}.
local Primary = {}

function Primary.spindle(ctx)
    local builder, rng, form, H, R = ctx.builder, ctx.rng, ctx.form, ctx.H, ctx.R
    -- The spindle: docking ends, module drums along it, a broad hub at its middle.
    local hubR, hubH = R * rng:getUniformRange(1.5, 1.9), H * rng:getUniformRange(0.07, 0.1)
    local profile = {
        { -H / 2, R * 0.55 }, { -H / 2 + R * 0.5, R * 0.7 }, { -H * 0.3, R * 0.6 }, { -H * 0.3 + R * 0.2, R * 0.95 },
        { -H * 0.14, R * 0.95 }, { -H * 0.14 + R * 0.2, R * 0.6 }, { -hubH - R * 0.3, R * 0.6 }, { -hubH, hubR },
        { hubH, hubR }, { hubH + R * 0.3, R * 0.6 }, { H * 0.14 - R * 0.2, R * 0.6 }, { H * 0.14, R * 0.95 },
        { H * 0.3 - R * 0.2, R * 0.95 }, { H * 0.3, R * 0.6 }, { H / 2 - R * 0.5, R * 0.7 }, { H / 2, R * 0.55 },
    }
    builder:tagged(builder.Tag.Body, function() tube(builder, form, profile) end)
    -- The habitat ring (two on a colony) on spokes from the hub.
    local ringR = H * rng:getUniformRange(0.3, 0.38) * (ctx.outpost and 0.8 or 1)
    local spokes = ({ 3, 4, 6 })[rng:getInt(1, 3)]
    local turn = rng:getUniformRange(0, math.pi)
    local rings = ctx.kind == "Colony" and { -hubH * 3, hubH * 3 } or { 0 }
    if ctx.outpost then rings = {} end
    for _, z in ipairs(rings) do
        builder:tagged(builder.Tag.Body, function() ring(builder, z, ringR, R * 0.35, R * 0.55) end)
        for i = 1, spokes do
            local a = turn + (i - 1) / spokes * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            beam(builder, { c * hubR * 0.9, s * hubR * 0.9, z }, { c * (ringR - R * 0.3), s * (ringR - R * 0.3), z }, R * 0.16, R * 0.16)
        end
    end
    -- Cargo racks: rows of containers round a module drum.
    local rack = rng:getUniform() < 0.5 and -1 or 1
    local cz = rack * H * 0.22
    for i = 1, 6 do
        local a = (i - 0.5) / 6 * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        for k = -1, 1 do
            local d = R * 1.25
            beam(builder, { c * d, s * d, cz + k * R * 0.42 - R * 0.18 }, { c * d, s * d, cz + k * R * 0.42 + R * 0.18 }, R * 0.22, R * 0.28)
        end
    end
    -- Docking at the ends (those without a reactor), and bays on the hub on bigger stations.
    for _, side in ipairs({ -1, 1 }) do
        if not ctx.reactorEnds[side] then
            builder:port(0, 0, side * (H / 2 + R * 0.3), 0, 0, side)
        end
    end
    local bays = ctx.outpost and 2 or rng:getInt(2, 4)
    for i = 1, bays do
        local a = turn + math.pi / spokes + (i - 1) / bays * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        builder:tagged(builder.Tag.Body, function()
            beam(builder, { c * hubR * 0.8, s * hubR * 0.8, 0 }, { c * (hubR + R * 0.7), s * (hubR + R * 0.7), 0 }, R * 0.4, hubH * 0.8)
        end)
        builder:port(c * (hubR + R * 0.9), s * (hubR + R * 0.9), 0, c, s, 0)
    end
    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    return { girth = girthOf(profile), spine = spine, dock = { z = 0, reach = ringR }, ends = { -H / 2, H / 2 } }
end

function Primary.shard(ctx)
    local builder, rng, form, H, R = ctx.builder, ctx.rng, ctx.form, ctx.H, ctx.R
    -- A long bipyramid crystal, its waist belted.
    local W = R * rng:getUniformRange(2.0, 2.6)
    local profile = {}
    for k = 0, 12 do
        local t = -1 + k / 6
        profile[#profile + 1] = { t * H / 2, math.max(W * (1 - math.abs(t) ^ 1.15), R * 0.06) }
    end
    builder:tagged(builder.Tag.Body, function() tube(builder, form, profile) end)
    builder:tagged(builder.Tag.Inlay, function()
        tube(builder, form, { { -H * 0.025, W * 1.04 }, { H * 0.025, W * 1.04 } })
    end)
    local girth = girthOf(profile)
    -- Spires in two tiers, leaning out and away from the waist, glass at their tips.
    local count = ({ 3, 6 })[rng:getInt(1, 2)]
    local lean = rng:getUniformRange(0.25, 0.6)
    for _, side in ipairs({ -1, 1 }) do
        local z = side * H * rng:getUniformRange(0.12, 0.2)
        local len = H * rng:getUniformRange(0.25, 0.38)
        local turn = side > 0 and 0 or math.pi / count
        for i = 1, count do
            local a = turn + (i - 1) / count * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local r0 = girth(z) * 0.8
            local dx, dy, dz = c, s, side * lean
            local l = math.sqrt(1 + lean * lean)
            dx, dy, dz = dx / l, dy / l, dz / l
            local base = { c * r0, s * r0, z }
            local mid = { base[1] + dx * len * 0.65, base[2] + dy * len * 0.65, base[3] + dz * len * 0.65 }
            local tip = { base[1] + dx * len, base[2] + dy * len, base[3] + dz * len }
            local rr = R * rng:getUniformRange(0.28, 0.4)
            sweep(builder, path(base, mid, 3), { rr, rr * 0.9, rr * 0.8, rr * 0.7 }, 6)
            builder:tagged(builder.Tag.Canopy, function() sweep(builder, path(mid, tip, 2), { rr * 0.7, rr * 0.4, rr * 0.03 }, 6) end)
        end
    end
    -- Bays: crystal pods on short struts round the waist.
    local bays = ctx.outpost and 2 or 3
    local reach = W + R * 1.4
    for i = 1, bays do
        local a = math.pi / 6 + (i - 1) / bays * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        sweep(builder, path({ c * W * 0.9, s * W * 0.9, 0 }, { c * reach, s * reach, 0 }, 2), R * 0.22, 6)
        local pr = R * 0.6
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { -pr * 1.6, pr * 0.15 }, { -pr * 0.4, pr }, { pr * 0.4, pr }, { pr * 1.6, pr * 0.15 } }, c * reach, s * reach)
        end)
        builder:port(c * (reach + pr * 1.2), s * (reach + pr * 1.2), 0, c, s, 0)
    end
    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    return { girth = girth, spine = spine, dock = { z = 0, reach = reach + R }, ends = { -H / 2, H / 2 } }
end

function Primary.lobed(ctx)
    local builder, rng, form, H, R = ctx.builder, ctx.rng, ctx.form, ctx.H, ctx.R
    -- A chain of swelling lobes, the middle one broadest.
    local lobes = ctx.outpost and 2 or rng:getInt(3, 4)
    local profile = {}
    for k = 0, 8 * lobes do
        local t = k / (8 * lobes)
        local z = -H / 2 + t * H
        local swell = math.abs(math.sin(t * lobes * math.pi)) ^ 0.7
        local middle = 1 - 0.5 * math.abs(2 * t - 1)
        profile[#profile + 1] = { z, R * (0.35 + 1.7 * swell * middle) }
    end
    builder:tagged(builder.Tag.Body, function() tube(builder, form, profile) end)
    local girth = girthOf(profile)
    -- Pods on stalks curving out of the waists: the middle ones the bays, the others bent along z.
    local stalks = ctx.outpost and 3 or rng:getInt(5, 7)
    local turn = rng:getUniformRange(0, math.pi)
    local reach = H * rng:getUniformRange(0.32, 0.42)
    local bays = 0
    for i = 1, stalks do
        local a = turn + (i - 1) / stalks * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        local bay = i % 2 == 1 and bays < 3
        local z0 = bay and 0 or (i % 4 == 0 and -1 or 1) * H * 0.18
        local z1 = bay and 0 or z0 + (z0 > 0 and 1 or -1) * H * 0.15
        local r0 = girth(z0) * 0.85
        local tip = { c * reach, s * reach, z1 }
        sweep(builder, path({ c * r0, s * r0, z0 }, tip, 6, { -s * R * 0.6, c * R * 0.6, (bay and 0 or 1) * R * 0.5 }),
            { R * 0.32, R * 0.27, R * 0.23, R * 0.2, R * 0.2, R * 0.22, R * 0.25 }, 8)
        local pr = R * (bay and 0.75 or 0.5)
        builder:tagged(bay and builder.Tag.Body or builder.Tag.Hull, function()
            tube(builder, form, { { z1 - pr * 1.3, pr * 0.2 }, { z1 - pr * 0.8, pr * 0.85 }, { z1, pr }, { z1 + pr * 0.8, pr * 0.85 },
                { z1 + pr * 1.3, pr * 0.2 } }, tip[1], tip[2])
        end)
        if bay then
            bays = bays + 1
            builder:port(c * (reach + pr * 1.2), s * (reach + pr * 1.2), z1, c, s, 0)
        end
    end
    -- Blade vanes flaring from the upper lobe.
    local vanes = rng:getInt(3, 4)
    local zv = -H * 0.32
    for i = 1, vanes do
        local a = turn + (i - 0.5) / vanes * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        local r0 = girth(zv) * 0.8
        beam(builder, { c * r0, s * r0, zv }, { c * (r0 + H * 0.28), s * (r0 + H * 0.28), zv - H * 0.12 }, R * 0.12, R * 0.6)
    end
    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    return { girth = girth, spine = spine, dock = { z = 0, reach = reach + R }, ends = { -H / 2, H / 2 } }
end

function Primary.monolith(ctx)
    local builder, rng, form, H, R = ctx.builder, ctx.rng, ctx.form, ctx.H, ctx.R
    -- Terraces stepping in from a broad central block to both ends, each step's edge inlaid.
    local W = R * rng:getUniformRange(2.6, 3.2)
    local steps = ctx.outpost and 2 or rng:getInt(3, 4)
    local blockH = H * rng:getUniformRange(0.14, 0.2)
    local stepH = (H / 2 - blockH) / steps
    local profile = { { -blockH, W }, { blockH, W } }
    builder:tagged(builder.Tag.Body, function() drum(builder, form, -blockH, blockH, W, W) end)
    local top = {}
    for _, side in ipairs({ -1, 1 }) do
        for k = 1, steps do
            local r = W * (1 - k / (steps + 0.6))
            local z0, z1 = side * (blockH + (k - 1) * stepH), side * (blockH + k * stepH)
            local lo, hi = math.min(z0, z1), math.max(z0, z1)
            builder:tagged(builder.Tag.Body, function() drum(builder, form, lo, hi, r, r) end)
            builder:tagged(builder.Tag.Inlay, function()
                local e = side > 0 and lo or hi
                tube(builder, form, { { e - stepH * 0.06, r * 1.04 }, { e + stepH * 0.06, r * 1.04 } })
            end)
            profile[#profile + 1] = { lo, r }
            profile[#profile + 1] = { hi, r }
            if k == 1 then top[side] = { z = side > 0 and lo or hi, r = r } end
        end
    end
    table.sort(profile, function(a, b) return a[1] < b[1] end)
    -- Towers on the first terrace's shoulders.
    local towers = ctx.outpost and 0 or 4
    for _, side in ipairs({ -1, 1 }) do
        local t = top[side]
        local h = H * rng:getUniformRange(0.1, 0.16)
        for i = 1, towers do
            local a = math.pi / 4 + (i - 1) / towers * math.pi * 2
            local d = (W + t.r) * 0.5
            local z = side * blockH
            beam(builder, { math.cos(a) * d, math.sin(a) * d, z }, { math.cos(a) * d, math.sin(a) * d, z + side * h }, R * 0.22, R * 0.22)
        end
    end
    -- Bays: framed mouths standing out of the block's faces.
    local bays = ctx.outpost and 2 or 4
    for i = 1, bays do
        local a = (i - 1) / bays * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        builder:tagged(builder.Tag.Inlay, function()
            beam(builder, { c * W * 0.85, s * W * 0.85, 0 }, { c * (W + R * 0.5), s * (W + R * 0.5), 0 }, R * 0.9, blockH * 0.6)
        end)
        builder:port(c * (W + R * 0.8), s * (W + R * 0.8), 0, c, s, 0)
    end
    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    return { girth = girthOf(profile), spine = spine, dock = { z = 0, reach = W + R * 2 }, ends = { -H / 2, H / 2 } }
end

local PRIMARY_OF_FORM = { industrial = "spindle", crystalline = "shard", organic = "lobed", ancient = "monolith" }

---@param seed integer
---@param params table {form, primary, kind, height, girth, parts, albedo, smoothAngle} (ranges {lo, hi})
---@return table {mesh, sockets, ports, generator}
function StationHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local form, kind = params.form or "industrial", params.kind or "Outpost"
    local outpost = kind == "Outpost"
    local H = pick(rng, params.height or { 12, 16 }) * (outpost and 0.6 or 1)
    local R = pick(rng, params.girth or { 1.0, 1.3 })
    local builder = HullBuilder()
    local reactorEnds = {}
    if kind == "PowerPlant" then
        if rng:getUniform() < 0.35 then reactorEnds[-1], reactorEnds[1] = true, true
        else reactorEnds[rng:getUniform() < 0.5 and -1 or 1] = true end
    end
    local ctx = { builder = builder, rng = rng, form = form, kind = kind, H = H, R = R, outpost = outpost, reactorEnds = reactorEnds }
    local primary = Primary[params.primary or PRIMARY_OF_FORM[form] or "spindle"](ctx)
    local girthAt = primary.girth
    -- Radiator fins in the accent colour, but a grown station's are of its own hull.
    local finTag = form == "organic" and builder.Tag.Hull or builder.Tag.Inlay

    -- Modules by job.
    if kind == "PowerPlant" then
        -- Reactors off the primary's ends, each in containment rings, radiator fins fanned beside it.
        for side in pairs(reactorEnds) do
            local rr = R * rng:getUniformRange(1.3, 1.7)
            local zc = side * (H / 2 + rr * 0.8)
            local sphere = {}
            for k = 0, 8 do
                local t = 0.12 + k / 8 * (math.pi - 0.24)
                sphere[#sphere + 1] = { zc - rr * math.cos(t), rr * math.sin(t) }
            end
            builder:tagged(builder.Tag.Hull, function() tube(builder, form, sphere) end)
            builder:tagged(builder.Tag.Inlay, function()
                ring(builder, zc, rr * 1.35, rr * 0.1, rr * 0.14)
                ring(builder, zc - side * rr * 0.55, rr * 1.05, rr * 0.07, rr * 0.08)
            end)
            for i = 1, 4 do
                local a = (i - 0.5) / 4 * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                beam(builder, { c * rr * 0.6, s * rr * 0.6, zc }, { c * rr * 1.3, s * rr * 1.3, zc }, rr * 0.06, rr * 0.06)
            end
            beam(builder, { 0, 0, side * (H / 2 - R) }, { 0, 0, zc }, R * 0.3, R * 0.3)
            local fins = rng:getInt(3, 6)
            local zf = side * H * rng:getUniformRange(0.3, 0.4)
            local reach = H * rng:getUniformRange(0.25, 0.35)
            local turn = rng:getUniformRange(0, math.pi * 2)
            builder:tagged(finTag, function()
                for i = 1, fins do
                    local a = turn + (i - 0.5) / fins * math.pi * 2
                    local c, s = math.cos(a), math.sin(a)
                    local inner = girthAt(zf) * 0.9
                    beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf }, R * 0.1, R * 0.9)
                end
            end)
        end
    elseif kind == "Refinery" then
        -- Tank clusters round one end of the primary.
        local tr = R * rng:getUniformRange(0.35, 0.5)
        local count = rng:getInt(4, 6)
        local side = rng:getUniform() < 0.5 and -1 or 1
        local z0, z1 = side * H * 0.12, side * H * rng:getUniformRange(0.3, 0.4)
        if z0 > z1 then z0, z1 = z1, z0 end
        local d = math.max(girthAt(z0), girthAt(z1)) + tr * 1.05
        for i = 1, count do
            local a = (i - 1) / count * math.pi * 2
            local cx, cy = math.cos(a) * d, math.sin(a) * d
            local tank = {}
            for k, z in ipairs({ z0, z0 + tr * 0.5, z1 - tr * 0.5, z1 }) do
                local sc = (k == 1 or k == 4) and 0.55 or 1
                local points = {}
                for j = 0, 11 do
                    local b = j / 12 * math.pi * 2
                    points[#points + 1] = { cx + math.cos(b) * tr * sc, cy + math.sin(b) * tr * sc }
                end
                tank[#tank + 1] = { z = z, points = points }
            end
            builder:loft(tank)
        end
    elseif kind == "Foundry" then
        -- Smelter blocks round the primary and a fan of long radiator fins.
        local side = rng:getUniform() < 0.5 and -1 or 1
        local zs = side * H * 0.25
        builder:tagged(builder.Tag.Body, function()
            local g = girthAt(zs)
            drum(builder, form, zs - H * 0.07, zs + H * 0.07, g + R * 0.6, g + R * 0.6)
        end)
        local fins = rng:getInt(4, 6)
        local z = -side * H * rng:getUniformRange(0.25, 0.35)
        local reach = H * rng:getUniformRange(0.3, 0.4)
        local turn = rng:getUniformRange(0, math.pi * 2)
        builder:tagged(finTag, function()
            for i = 1, fins do
                local a = turn + (i - 0.5) / fins * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                local inner = girthAt(z) * 0.9
                beam(builder, { c * inner, s * inner, z }, { c * (inner + reach), s * (inner + reach), z }, R * 0.1, R * 1.0)
            end
        end)
    elseif kind == "Colony" and form ~= "industrial" then
        -- A habitat torus round the primary on spokes (the spindle has its own rings).
        local r = primary.dock.reach * 1.1
        builder:tagged(builder.Tag.Body, function() ring(builder, primary.dock.z + H * 0.2, r, R * 0.4, R * 0.5) end)
        for i = 1, 4 do
            local a = (i - 0.5) / 4 * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local z = primary.dock.z + H * 0.2
            local g = girthAt(z) * 0.9
            beam(builder, { c * g, s * g, z }, { c * (r - R * 0.3), s * (r - R * 0.3), z }, R * 0.12, R * 0.12)
        end
    elseif outpost then
        -- A mast off the top.
        local z = primary.ends[1]
        beam(builder, { 0, 0, z + R }, { 0, 0, z - H * 0.4 }, R * 0.06, R * 0.06)
    end

    HullParts:add(builder, primary.spine, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 30)
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets)
    -- Occlusion over a short reach only: a station sprawls, and a long one would darken its core.
    generator.aoReach = 0.025
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        generator = generator }
end

return StationHull()
