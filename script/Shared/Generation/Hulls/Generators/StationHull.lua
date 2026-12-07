-- A station, built as the ships of its style are (doc/script/station-generators.md): a tall stacked
-- spire ending in antenna needles, decks stacked round its hub like a wedding cake, a broad thin
-- habitat ring on spokes round the hub (a second smaller one on some), long docking piers reaching
-- out, and structures hanging under the lowest deck. The ring is at the hub, toward one end of the
-- spire (a hammerhead) or wider on six spokes (a wheel). Each style builds these of its own shapes, so
-- a faction's stations read as one with its ships:
--   industrial  octagonal drums, a boxy ring with needles, truss piers ending in docking frames;
--   crystalline diamond segments, a faceted lens of decks, a hexagonal ring, shard piers, glass tips;
--   organic     lobes and domes, a lumpy grown ring on curving spokes, pods on curving stalks;
--   ancient     terraces banded with inlay, a square ring, massive bridges with towers at their ends.
-- Docking bays are marked as ports (a mouth and the way out): the piers' ends and the ring's rim.
-- Modules by the station's job:
--   PowerPlant  a reactor sphere in containment rings in place of one end's needles, radiator fins;
--   Refinery    tank clusters round the lower spire (ore works as well);
--   Foundry     a smelter block and long radiator fins on the upper spire (fabricators, parts
--               factories and shipyards as well);
--   Outpost     a shorter spire, one deck, one pier;
--   Colony      a second habitat ring and more decks.
-- Greebles and plates come from `HullParts`; decks and rings are tagged for windows, as on ships.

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
    -- Fine sections: a station is seen far larger than a ship, its outlines must stay smooth.
    local points
    if form == "crystalline" then
        points = HullShapes:slab(6, rx, ry, 1)
    elseif form == "ancient" then
        points = HullShapes:slab(32, rx, ry, 0.15)
    elseif form == "organic" then
        points = {}
        for i = 0, 47 do
            local a = math.pi / 2 + i / 48 * math.pi * 2
            local lobe = 1 + 0.08 * math.cos(5 * (a - math.pi / 2))
            points[#points + 1] = { math.cos(a) * rx * lobe, math.sin(a) * ry * lobe }
        end
    else
        points = HullShapes:slab(24, rx, ry, 1)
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

---A torus round the z axis at height `z`, radius `r`: its section `tr` across (radial) and `th` along z,
---with `sides` sides. With `lumpy`, its radius and section swell and shrink round it (grown).
local function ring(builder, z, r, tr, th, sides, lumpy, bevel, square)
    sides = sides or 8
    local shape = HullShapes:slab(sides, 1, 1, bevel or 1)
    local rings = {}
    for k = 0, 96 do
        local phi = k / 96 * math.pi * 2
        local cphi, sphi = math.cos(phi), math.sin(phi)
        local rr, swell = r, 1
        -- A square ring: its outline a rounded square (a superellipse) of half width `r`.
        if square then rr = r / (math.abs(cphi) ^ 8 + math.abs(sphi) ^ 8) ^ (1 / 8) end
        if lumpy then
            rr = r * (1 + 0.04 * math.sin(5 * phi))
            swell = 1 + 0.35 * math.sin(7 * phi + 1.3) ^ 2
        end
        local points = {}
        for i = 1, sides do
            local q = shape[i]
            local d = rr + q[1] * tr * swell
            points[#points + 1] = { cphi * d, sphi * d, z + q[2] * th * swell }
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

-- What each style builds its station of.
local STYLES = {
    industrial = { segment = "drum", deck = "drum", ringSides = 16, ringBevel = 0.5, pier = "truss", needles = 8, ringNeedles = true },
    crystalline = { segment = "crystal", deck = "lens", ringSides = 6, ringBevel = 1, pier = "shard", needles = 6, ringNeedles = true },
    organic = { segment = "lobe", deck = "dome", ringSides = 16, ringBevel = 1, pier = "stalk", needles = 10, lumpy = true },
    ancient = { segment = "terrace", deck = "terrace", ringSides = 4, ringBevel = 0.2, pier = "bridge", needles = 8, squareRing = true },
}

---A spire segment from `z0` to `z1`, radius `r`, in the style's shape; returns its profile points.
local function segment(ctx, z0, z1, r)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    local L = z1 - z0
    local profile
    if style.segment == "crystal" then
        profile = { { z0, r * 0.35 }, { z0 + L * 0.3, r }, { z1 - L * 0.3, r }, { z1, r * 0.35 } }
    elseif style.segment == "lobe" then
        profile = {}
        for k = 0, 12 do
            local t = k / 12
            profile[#profile + 1] = { z0 + L * t, r * (0.45 + 0.55 * math.sin(math.pi * t) ^ 0.6) }
        end
    else
        local c = math.min(L * 0.15, r * 0.3)
        profile = { { z0 + L * 0.03, r * 0.8 }, { z0 + L * 0.03 + c, r }, { z1 - L * 0.03 - c, r }, { z1 - L * 0.03, r * 0.8 } }
    end
    tube(builder, form, profile)
    if style.segment == "terrace" then
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { z0 + L * 0.15, r * 1.04 }, { z0 + L * 0.22, r * 1.04 } })
        end)
    end
    return profile
end

---A deck round the spire at `zc`: radius `r`, half height `h`, in the style's shape (lit decks).
local function deck(ctx, zc, h, r)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    builder:tagged(builder.Tag.Body, function()
        if style.deck == "lens" then
            tube(builder, form, { { zc - h, r * 0.45 }, { zc - h * 0.2, r }, { zc + h * 0.2, r }, { zc + h, r * 0.45 } })
        elseif style.deck == "dome" then
            local profile = {}
            for k = 0, 12 do
                local t = -1 + k / 6
                profile[#profile + 1] = { zc + t * h, r * math.max(math.sqrt(1 - t * t * 0.85), 0.2) }
            end
            tube(builder, form, profile)
        else
            drum(builder, form, zc - h, zc + h, r, r)
        end
    end)
    if style.deck == "terrace" then
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { zc - h * 0.15, r * 1.03 }, { zc + h * 0.15, r * 1.03 } })
        end)
    end
end

---A needle from `a` along `dir` (unit), `len` long, base radius `r`, in the style's sides.
local function needle(ctx, a, dir, len, r)
    local b = { a[1] + dir[1] * len, a[2] + dir[2] * len, a[3] + dir[3] * len }
    local m = { a[1] + dir[1] * len * 0.3, a[2] + dir[2] * len * 0.3, a[3] + dir[3] * len * 0.3 }
    local sides = ctx.style.needles
    if ctx.form == "crystalline" then
        ctx.builder:tagged(ctx.builder.Tag.Canopy, function() sweep(ctx.builder, { a, m, b }, { r, r * 0.6, r * 0.04 }, sides) end)
    else
        sweep(ctx.builder, { a, m, b }, { r, r * 0.55, r * 0.15 }, sides)
    end
end

---A docking pier from `root` out along angle `a` at height `z`, `len` long; marks its port.
local function pier(ctx, rootR, a, z, len)
    local builder, form, style, R, rng = ctx.builder, ctx.form, ctx.style, ctx.R, ctx.rng
    local c, s = math.cos(a), math.sin(a)
    local root, tipR = { c * rootR, s * rootR, z }, rootR + len
    local tip = { c * tipR, s * tipR, z }
    local mouth
    if style.pier == "truss" then
        -- Two booms with crossbars, a box frame at the end round the berth.
        local gap = R * 0.4
        for _, dz in ipairs({ -gap, gap }) do
            beam(builder, { root[1], root[2], z + dz }, { tip[1], tip[2], z + dz }, R * 0.12, R * 0.12)
        end
        local bars = math.floor(len / (R * 1.6))
        for k = 1, bars do
            local d = rootR + len * k / (bars + 1)
            beam(builder, { c * d, s * d, z - gap }, { c * d, s * d, z + gap }, R * 0.08, R * 0.08)
        end
        local w = R * 1.1
        local px, py = -s, c
        builder:tagged(builder.Tag.Body, function()
            beam(builder, { tip[1] + px * w, tip[2] + py * w, z }, { tip[1] - px * w, tip[2] - py * w, z }, R * 0.3, R * 0.5)
            for _, side in ipairs({ -1, 1 }) do
                local e = { tip[1] + px * w * side, tip[2] + py * w * side, z }
                beam(builder, e, { e[1] + c * R * 1.6, e[2] + s * R * 1.6, z }, R * 0.22, R * 0.45)
            end
        end)
        mouth = tipR + R * 1.0
    elseif style.pier == "shard" then
        sweep(builder, path(root, tip, 4), { R * 0.5, R * 0.42, R * 0.36, R * 0.3, R * 0.26 }, 6)
        local pr = R * 0.9
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { z - pr * 1.8, pr * 0.12 }, { z - pr * 0.4, pr }, { z + pr * 0.4, pr }, { z + pr * 1.8, pr * 0.12 } }, tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    elseif style.pier == "stalk" then
        local bow = { -s * len * 0.15, c * len * 0.15, (rng:getUniform() < 0.5 and -1 or 1) * len * 0.12 }
        sweep(builder, path(root, tip, 8, bow), { R * 0.5, R * 0.4, R * 0.33, R * 0.28, R * 0.26, R * 0.26, R * 0.28, R * 0.32, R * 0.36 }, 10)
        local pr = R * 1.0
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { z - pr * 1.2, pr * 0.2 }, { z - pr * 0.7, pr * 0.9 }, { z, pr }, { z + pr * 0.7, pr * 0.9 }, { z + pr * 1.2, pr * 0.2 } },
                tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    else
        -- A massive bridge to a block, towers on the block.
        beam(builder, root, tip, R * 0.5, R * 0.35)
        local br = R * 1.1
        builder:tagged(builder.Tag.Body, function() drum(builder, form, z - br * 1.2, z + br * 1.2, br, br, tip[1], tip[2]) end)
        for _, side in ipairs({ -1, 1 }) do
            local e = { tip[1] + -s * br * 0.55 * side, tip[2] + c * br * 0.55 * side, z - br * 1.2 }
            beam(builder, e, { e[1], e[2], e[3] - R * rng:getUniformRange(1.2, 2.4) }, R * 0.2, R * 0.2)
        end
        mouth = tipR + br * 1.2
    end
    builder:port(c * mouth, s * mouth, z, c, s, 0)
end

---@param seed integer
---@param params table {form, kind, height, girth, parts, albedo, smoothAngle} (ranges {lo, hi})
---@return table {mesh, sockets, ports, generator}
function StationHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local form, kind = params.form or "industrial", params.kind or "Outpost"
    local style = STYLES[form] or STYLES.industrial
    local outpost, colony = kind == "Outpost", kind == "Colony"
    local H = pick(rng, params.height or { 26, 34 }) * (outpost and 0.55 or 1)
    local R = pick(rng, params.girth or { 0.9, 1.15 })
    local builder = HullBuilder()
    local ctx = { builder = builder, rng = rng, form = form, style = style, H = H, R = R }
    local hubZ = rng:getUniformRange(-0.06, 0.06) * H
    local zTop, zBot = -H * 0.45, H * 0.45

    -- Reactor ends (a power plant's): no needles there.
    local reactorEnds = {}
    if kind == "PowerPlant" then
        if rng:getUniform() < 0.3 then reactorEnds[-1], reactorEnds[1] = true, true
        else reactorEnds[rng:getUniform() < 0.5 and -1 or 1] = true end
    end

    -- The spire: segments of varied length and girth, fattest at the hub, tapering to its ends.
    local count = rng:getInt(outpost and 5 or 9, outpost and 8 or 14)
    local weights, total = {}, 0
    for k = 1, count do weights[k] = rng:getUniformRange(0.6, 1.4); total = total + weights[k] end
    local profile = {}
    local z = zTop
    builder:tagged(builder.Tag.Body, function()
        for k = 1, count do
            local L = (zBot - zTop) * weights[k] / total
            local zc = z + L / 2
            local t = (zc - hubZ) / (H * 0.4)
            local taper = math.max(1 - 0.6 * math.abs(t) ^ 1.2, 0.3)
            local r = R * (0.5 + 0.6 * math.sqrt(rng:getUniform())) * taper
            for _, p in ipairs(segment(ctx, z, z + L, r)) do profile[#profile + 1] = p end
            z = z + L
        end
        tube(builder, form, { { zTop - H * 0.01, R * 0.2 }, { hubZ, R * 0.45 }, { zBot + H * 0.01, R * 0.2 } })
    end)
    table.sort(profile, function(a, b) return a[1] < b[1] end)
    local spireGirth = girthOf(profile)

    -- Needles off the ends: a long one on the axis, short ones round it.
    for _, side in ipairs({ -1, 1 }) do
        if not reactorEnds[side] then
            local e = side < 0 and zTop or zBot
            needle(ctx, { 0, 0, e }, { 0, 0, side }, H * rng:getUniformRange(0.08, 0.12), R * 0.2)
            local small = rng:getInt(2, 4)
            local er = spireGirth(e) * 0.6
            for i = 1, small do
                local a = (i - 1) / small * math.pi * 2
                needle(ctx, { math.cos(a) * er, math.sin(a) * er, e }, { 0, 0, side }, H * rng:getUniformRange(0.025, 0.05), R * 0.08)
            end
        end
    end

    -- Decks round the hub, stepping in above and below it.
    local hubR = R * rng:getUniformRange(3.2, 4.0) * (outpost and 0.7 or 1)
    local hubH = R * 0.55
    deck(ctx, hubZ, hubH, hubR)
    local decks = { { z = hubZ, r = hubR, h = hubH } }
    local above = outpost and 0 or rng:getInt(1, 3) + (colony and 1 or 0)
    local below = outpost and 0 or rng:getInt(1, 2)
    local lowest = decks[1]
    for _, spec in ipairs({ { -1, above }, { 1, below } }) do
        local side, n = spec[1], spec[2]
        local zc, r, h = hubZ, hubR, hubH
        for _ = 1, n do
            local nr = r * rng:getUniformRange(0.6, 0.8)
            local nh = h * rng:getUniformRange(0.7, 1.0)
            zc = zc + side * (h + nh + R * rng:getUniformRange(0.1, 0.6))
            r, h = nr, nh
            deck(ctx, zc, h, r)
            decks[#decks + 1] = { z = zc, r = r, h = h }
            if side > 0 then lowest = decks[#decks] end
        end
    end
    local function girthAt(zq)
        local g = spireGirth(zq)
        for _, d in ipairs(decks) do
            if math.abs(zq - d.z) <= d.h then g = math.max(g, d.r) end
        end
        return g
    end

    -- The habitat ring round the hub on spokes (a second, smaller one on a colony or by chance).
    -- Layouts beside the ring at the hub: a hammerhead (the ring moved toward one end of the spire)
    -- and a wheel (a wider ring on six spokes).
    local layout = "hub"
    if not outpost then
        local roll = rng:getUniform()
        layout = roll < 0.2 and "hammerhead" or roll < 0.4 and "wheel" or "hub"
    end
    local ringR = H * rng:getUniformRange(0.17, 0.24) * (outpost and 0.75 or 1)
    if layout == "wheel" then ringR = H * rng:getUniformRange(0.3, 0.36) end
    local tr, th = R * rng:getUniformRange(0.8, 1.1), R * rng:getUniformRange(0.45, 0.65)
    local spokes = layout == "wheel" and 6 or ({ 3, 4, 6 })[rng:getInt(1, 3)]
    local turn = rng:getUniformRange(0, math.pi)
    local shift = rng:getUniform() < 0.5 and -1 or 1
    local ringZ = layout == "hammerhead" and hubZ + shift * H * rng:getUniformRange(0.18, 0.22) or hubZ
    local habitats = { { z = ringZ, r = ringR, tr = tr, th = th } }
    if not outpost and (colony or rng:getUniform() < 0.45) then
        -- A hammerhead's second ring goes the other way from the hub, clear of the first.
        local side = layout == "hammerhead" and -shift or (rng:getUniform() < 0.5 and -1 or 1)
        local from = layout == "hammerhead" and hubZ or ringZ
        habitats[2] = { z = from + side * H * rng:getUniformRange(0.1, 0.16), r = ringR * rng:getUniformRange(0.55, 0.75),
            tr = tr * 0.8, th = th * 0.8 }
    end
    for _, hab in ipairs(habitats) do
        builder:tagged(builder.Tag.Body, function() ring(builder, hab.z, hab.r, hab.tr, hab.th, style.ringSides, style.lumpy, style.ringBevel, style.squareRing) end)
        local inner = girthAt(hab.z) * 0.9
        for i = 1, spokes do
            local a = turn + (i - 1) / spokes * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local a0, a1 = { c * inner, s * inner, hab.z }, { c * (hab.r - hab.tr * 0.8), s * (hab.r - hab.tr * 0.8), hab.z }
            if style.lumpy then
                sweep(builder, path(a0, a1, 6, { 0, 0, (i % 2 == 0 and 1 or -1) * hab.r * 0.12 }), R * 0.16, 8)
            else
                beam(builder, a0, a1, R * 0.12, R * 0.12)
            end
        end
        if style.ringNeedles then
            local n = spokes * rng:getInt(2, 4)
            for i = 1, n do
                local a = turn + (i - 0.5) / n * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                for _, side in ipairs({ -1, 1 }) do
                    if rng:getUniform() < 0.7 then
                        needle(ctx, { c * hab.r, s * hab.r, hab.z + side * hab.th * 0.8 }, { 0, 0, side },
                            R * rng:getUniformRange(1.2, 3.0), R * 0.07)
                    end
                end
            end
        end
    end
    -- Two bays on the main ring's rim.
    for _, a in ipairs({ turn + math.pi / spokes, turn + math.pi / spokes + math.pi }) do
        local c, s = math.cos(a), math.sin(a)
        local d = ringR + tr + R * 0.4
        builder:port(c * d, s * d, ringZ, c, s, 0)
    end

    -- Docking piers between the spokes, out past the ring.
    local piers = outpost and 1 or rng:getInt(1, 3)
    for i = 1, piers do
        local a = turn + math.pi / spokes * (i % 2 == 0 and 1 or 0) + (i - 1) / piers * math.pi * 2 + math.pi / (spokes * 2)
        local zp = hubZ + (i % 2 == 0 and 1 or -1) * hubH * 0.3
        pier(ctx, hubR * 0.9, a, zp, H * rng:getUniformRange(0.3, 0.42))
    end

    -- Structures hanging under the lowest deck.
    local hangers = outpost and 0 or rng:getInt(0, 3)
    for i = 1, hangers do
        local a = turn + (i - 0.5) / math.max(hangers, 1) * math.pi * 2
        local d = lowest.r * rng:getUniformRange(0.45, 0.7)
        local z0 = lowest.z + lowest.h * 0.8
        local len = H * rng:getUniformRange(0.08, 0.2)
        local r0 = R * rng:getUniformRange(0.3, 0.45)
        local a0 = { math.cos(a) * d, math.sin(a) * d, z0 }
        sweep(builder, path(a0, { a0[1], a0[2], z0 + len }, 4), { r0, r0 * 0.9, r0 * 0.8, r0 * 0.5, r0 * 0.08 }, style.needles)
    end

    -- Detail, as on ships: machinery on the decks' faces, the ring and the spire; lights round the
    -- decks' undersides and the ring's rim (engine-tagged: they glow); an accent band round the ring.
    local function box(x, y, z, sx, sy, sz)
        builder:panel({ x - sx, y, z, 0, sy, sz }, { x + sx, y, z, 0, sy, sz })
    end
    local function scatter(n, place)
        for _ = 1, n do
            local a = rng:getUniformRange(0, math.pi * 2)
            local x, y, z, up = place(a)
            local w, d, h = R * rng:getUniformRange(0.08, 0.28), R * rng:getUniformRange(0.08, 0.28), R * rng:getUniformRange(0.06, 0.3)
            box(x, y, z + up * h, w, d, h)
        end
    end
    for _, d in ipairs(decks) do
        local inner = spireGirth(d.z) * 1.1
        for _, side in ipairs({ -1, 1 }) do
            scatter(math.floor(d.r / R * 5), function(a)
                local rr = rng:getUniformRange(inner, d.r * 0.85)
                return math.cos(a) * rr, math.sin(a) * rr, d.z + side * d.h * 0.95, side
            end)
        end
        local lights = math.floor(d.r / R * 4)
        builder:tagged(builder.Tag.Engine, function()
            for i = 1, lights do
                local a = (i - 0.5) / lights * math.pi * 2
                local rr = d.r * 0.88
                box(math.cos(a) * rr, math.sin(a) * rr, d.z + d.h * 1.0, R * 0.045, R * 0.045, R * 0.035)
            end
        end)
    end
    for _, hab in ipairs(habitats) do
        for _, side in ipairs({ -1, 1 }) do
            scatter(math.floor(hab.r / R * 3), function(a)
                local rr = hab.r + rng:getUniformRange(-0.5, 0.5) * hab.tr
                return math.cos(a) * rr, math.sin(a) * rr, hab.z + side * hab.th * 0.9, side
            end)
        end
        local lights = math.floor(hab.r / R * 3)
        builder:tagged(builder.Tag.Engine, function()
            for i = 1, lights do
                local a = (i - 0.5) / lights * math.pi * 2
                local rr = hab.r + hab.tr * 0.95
                box(math.cos(a) * rr, math.sin(a) * rr, hab.z, R * 0.04, R * 0.04, R * 0.04)
            end
        end)
        if style.segment ~= "terrace" then
            builder:tagged(builder.Tag.Inlay, function()
                ring(builder, hab.z - hab.th * 0.95, hab.r, hab.tr * 0.85, R * 0.03, style.ringSides, style.lumpy, style.ringBevel, style.squareRing)
            end)
        end
    end
    scatter(math.floor(H / R * 3), function(a)
        local zz = rng:getUniformRange(zTop, zBot)
        local g = spireGirth(zz)
        return math.cos(a) * g, math.sin(a) * g, zz, 0
    end)

    -- Modules by job.
    local finTag = form == "organic" and builder.Tag.Hull or builder.Tag.Inlay
    if kind == "PowerPlant" then
        for side in pairs(reactorEnds) do
            local e = side < 0 and zTop or zBot
            local rr = R * rng:getUniformRange(1.4, 1.9)
            local zc = e + side * rr * 0.9
            local sphere = {}
            for k = 0, 8 do
                local t = 0.12 + k / 8 * (math.pi - 0.24)
                sphere[#sphere + 1] = { zc - rr * math.cos(t), rr * math.sin(t) }
            end
            tube(builder, form, sphere)
            builder:tagged(builder.Tag.Inlay, function()
                ring(builder, zc, rr * 1.35, rr * 0.1, rr * 0.14)
                ring(builder, zc - side * rr * 0.55, rr * 1.05, rr * 0.07, rr * 0.08)
            end)
            for i = 1, 4 do
                local a = (i - 0.5) / 4 * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                beam(builder, { c * rr * 0.6, s * rr * 0.6, zc }, { c * rr * 1.3, s * rr * 1.3, zc }, rr * 0.06, rr * 0.06)
            end
            local fins = rng:getInt(3, 6)
            local zf = side * H * rng:getUniformRange(0.28, 0.34)
            local reach = H * rng:getUniformRange(0.14, 0.2)
            local fturn = rng:getUniformRange(0, math.pi * 2)
            builder:tagged(finTag, function()
                for i = 1, fins do
                    local a = fturn + (i - 0.5) / fins * math.pi * 2
                    local c, s = math.cos(a), math.sin(a)
                    local inner = girthAt(zf) * 0.9
                    beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf }, R * 0.1, R * 1.2)
                end
            end)
        end
    elseif kind == "Refinery" or kind == "OreWorks" then
        local trk = R * rng:getUniformRange(0.4, 0.55)
        local n = rng:getInt(4, 6)
        local z0, z1 = H * 0.18, H * rng:getUniformRange(0.28, 0.34)
        local d = math.max(girthAt(z0), girthAt(z1)) + trk * 1.05
        for i = 1, n do
            local a = (i - 1) / n * math.pi * 2
            local cx, cy = math.cos(a) * d, math.sin(a) * d
            local tank = {}
            for k, zz in ipairs({ z0, z0 + trk * 0.5, z1 - trk * 0.5, z1 }) do
                local sc = (k == 1 or k == 4) and 0.55 or 1
                local points = {}
                for j = 0, 11 do
                    local b = j / 12 * math.pi * 2
                    points[#points + 1] = { cx + math.cos(b) * trk * sc, cy + math.sin(b) * trk * sc }
                end
                tank[#tank + 1] = { z = zz, points = points }
            end
            builder:loft(tank)
        end
    elseif kind == "Foundry" or kind == "Fabricator" or kind == "PartsFactory" or kind == "Shipyard" then
        local zs = -H * 0.24
        builder:tagged(builder.Tag.Body, function()
            local g = spireGirth(zs)
            drum(builder, form, zs - H * 0.04, zs + H * 0.04, g + R * 0.9, g + R * 0.9)
        end)
        local fins = rng:getInt(4, 6)
        local zf = -H * 0.32
        local reach = H * rng:getUniformRange(0.15, 0.22)
        local fturn = rng:getUniformRange(0, math.pi * 2)
        builder:tagged(finTag, function()
            for i = 1, fins do
                local a = fturn + (i - 0.5) / fins * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                local inner = girthAt(zf) * 0.9
                beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf }, R * 0.1, R * 1.2)
            end
        end)
    end

    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    HullParts:add(builder, spine, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 30)
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets)
    -- Occlusion over a short reach only: a station sprawls, and a long one would darken its core.
    generator.aoReach = 0.025
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        generator = generator }
end

return StationHull()
