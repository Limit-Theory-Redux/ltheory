-- The working parts a station's grammar grows (`HullGrammar`; doc/script/hull-grammars.md), beside the
-- simple ones (`HullGrammarParts`): a core along the station's axis, a habitat wheel that turns on it, a
-- docking pylon, a radiator and the stores the station's kind keeps. Each has a job, and each is built
-- in its style's finish (`ctx.finish`, 0 rough .. 1 elegant): below `ROUGH` it is bolted together
-- (lattice, straight modules, panels on booms, strapped tanks, add-ons with hazard stripes); above,
-- designed whole in the form's sections (a spindle, a continuous torus, swept spokes, blades). An
-- Ancient form's smooth build is monumental: terraces and square sections, straight and heavy.
-- Lengths in a part's settings are shares of the station's radius (`ctx.unit`, in metres).
-- Design: doc/script/station-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullGrammar = require("Shared.Generation.Hulls.HullGrammarParts")
local StationKit = require("Shared.Generation.Hulls.StationKit")

local tube, beam, sweep, path, ring = HullForms.tube, HullForms.beam, HullForms.sweep, HullForms.path,
    HullForms.ring
local Tag, Light = HullBuilder.Tag, HullBuilder.Light
local HullDetail = require("Shared.Generation.Hulls.HullDetail")

-- How far a style's slabs are chamfered, as a share of their girth: Ancient square and heavy, Crystalline
-- faceted, Organic near round.
local CHAMFER = { ancient = 0.06, industrial = 0.12, crystalline = 0.28, organic = 0.42 }

-- Below this finish a part is built rough; above `ELEGANT`, its core may carry helical vanes.
local ROUGH, ELEGANT = 0.4, 0.65

local function isRough(ctx) return (ctx.finish or 0.5) < ROUGH end

local function light(builder, x, y, z, h, pattern)
    builder:tagged(Tag.Light + (pattern or Light.Steady), function()
        StationKit:cube(builder, x, y, z, h)
    end)
end

local function taper(n, r0, r1)
    local list = {}
    for k = 1, n do list[k] = r0 + (r1 - r0) * (k - 1) / math.max(n - 1, 1) end
    return list
end

local function norm(a)
    local l = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end

---A sphere of radius `r` round `c`, its poles along the unit `v`: a tank.
local function sphere(builder, c, v, r, sides)
    local list, radii = {}, {}
    for k = 0, 8 do
        local t = 0.1 + k / 8 * (math.pi - 0.2)
        local d = -math.cos(t) * r
        list[#list + 1] = { c[1] + v[1] * d, c[2] + v[2] * d, c[3] + v[3] * d }
        radii[#radii + 1] = math.sin(t) * r
    end
    sweep(builder, list, radii, sides or 12)
end

---A capsule of radius `r` from `a` to `b`: a tank laid along the core.
local function capsule(builder, a, b, r, sides)
    local d = { b[1] - a[1], b[2] - a[2], b[3] - a[3] }
    local list, radii = {}, {}
    local caps = { { 0, 0.3 }, { 0.04, 0.75 }, { 0.12, 1 }, { 0.88, 1 }, { 0.96, 0.75 }, { 1, 0.3 } }
    for _, q in ipairs(caps) do
        list[#list + 1] = { a[1] + d[1] * q[1], a[2] + d[2] * q[1], a[3] + d[3] * q[1] }
        radii[#radii + 1] = r * q[2]
    end
    sweep(builder, list, radii, sides or 12)
end

---A solid turned round an axis along z through `cx`, `cy`: `prof` its (z, radius) pairs, z rising, `sides`
---sides turned `turn`. Lofted with its faces outward as built, so a flat one (a saucer, a deck plate, a
---band) keeps them so: `sweep` turns a tube's faces by where they point, which a flat one fools.
local function lathe(builder, prof, sides, turn, cx, cy)
    cx, cy, turn = cx or 0, cy or 0, turn or 0
    local rings = {}
    for k, q in ipairs(prof) do
        local points = {}
        for i = 0, sides - 1 do
            local a = turn + i / sides * math.pi * 2
            points[#points + 1] = { cx + math.cos(a) * q[2], cy + math.sin(a) * q[2], q[1] }
        end
        rings[k] = { z = q[1], points = points }
    end
    builder:loft(rings)
end

-- Each style's shape language for the masses of a run (its modules, the joints between them, its spar):
-- Ancient square-cut, its modules stepped at their ends; Crystalline faceted prisms pointed at their ends,
-- joined at crystals; Organic grown pods, fluted along their length, swelling and narrowing from one into
-- the next with no joint between, on a tapering tendon. Any other style: plated chamfered slabs at nodes.
local Shape = {}

---A module in frame `f` (z along its run), `hx` wide, `hy` high, `hz` long (half sizes), windowed along its
---sides.
function Shape.module(ctx, f, hx, hy, hz, ch)
    local b, rng, form = ctx.builder, ctx.rng, ctx.form
    if form == "crystalline" then
        local e = math.min(hx, hy, hz * 0.4)
        b:tagged(Tag.Body, function()
            HullDetail.prism(b, f, hx * 1.12, hy * 1.12, { { -hz, 0.42 }, { -hz + e, 1 }, { hz - e, 1 }, { hz, 0.42 } },
                6, 0)
        end)
    elseif form == "organic" then
        local girth = {}
        for i = 0, 8 do
            local v = -1 + i / 4
            girth[#girth + 1] = { v * hz, 0.7 + 0.3 * math.sqrt(math.max(0, 1 - v * v)) }
        end
        b:tagged(Tag.Body, function() HullDetail.prism(b, f, hx * 1.1, hy * 1.1, girth, 24, 0, 0.045, 6) end)
    elseif form == "ancient" then
        HullDetail.module(b, rng, f, hx, hy, hz * 0.86, ch)
        b:framed(f, function()
            for _, sd in ipairs({ -1, 1 }) do
                HullDetail.slab(b, { o = { 0, 0, sd * hz * 0.93 }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } },
                    hx * 0.82, hy * 0.82, hz * 0.07, ch * 0.5)
            end
        end)
    else
        HullDetail.module(b, rng, f, hx, hy, hz, ch)
    end
end

---A joint `s` across in frame `f` (z along the run through it).
function Shape.joint(ctx, f, s, ch)
    local b, form = ctx.builder, ctx.form
    if form == "crystalline" then
        HullDetail.prism(b, f, s * 0.62, s * 0.62, { { -s * 0.5, 0.45 }, { 0, 1 }, { s * 0.5, 0.45 } }, 6, math.pi / 6)
    elseif form == "organic" then
        HullDetail.prism(b, f, s * 0.5, s * 0.5, { { -s * 0.5, 0.5 }, { -s * 0.28, 0.9 }, { 0, 1 }, { s * 0.28, 0.9 },
            { s * 0.5, 0.5 } }, 20, 0, 0.05, 5)
    else
        HullDetail.node(b, ctx.rng, f, s, ch)
    end
end

---A spar `r` across in frame `f`, from -`hz` to `hz` along its z.
function Shape.spar(ctx, f, r, hz)
    local b, form = ctx.builder, ctx.form
    if form == "crystalline" then
        HullDetail.prism(b, f, r * 1.15, r * 1.15, { { -hz, 1 }, { hz, 1 } }, 6, math.pi / 6)
    elseif form == "organic" then
        HullDetail.prism(b, f, r * 1.3, r * 1.3, { { -hz, 1 }, { 0, 0.72 }, { hz, 0.5 } }, 12, 0)
    else
        HullDetail.slab(b, f, r, r, hz, r * 0.5)
    end
end

---Hazard stripes on the outward face of a box: centred `c`, facing the unit `out`, `len` long along the
---unit `along`, `w` wide.
local function hazard(builder, c, out, along, len, w)
    local side = { out[2] * along[3] - out[3] * along[2], out[3] * along[1] - out[1] * along[3],
        out[1] * along[2] - out[2] * along[1] }
    local a = { c[1] - along[1] * len / 2, c[2] - along[2] * len / 2, c[3] - along[3] * len / 2 }
    local b = { c[1] + along[1] * len / 2, c[2] + along[2] * len / 2, c[3] + along[3] * len / 2 }
    StationKit:stripes(builder, a, b, side, out, w, w * 0.08, 7)
end

---Helical vanes round the core from `za` to `zb`, as on a spiral wind turbine but close together, rooted
---on the hull (`girth`) with little air between them: `blades` of them, each turning `turns` times round,
---`depth` out at their widest and tapering to the ends, a running light on every few steps of their edge.
---They shed the station's heat: radiators, designed in.
local function vanes(ctx, girth, za, zb, blades, turns, depth, thick, turn0)
    local builder = ctx.builder
    local n = 56
    local tag = ctx.form == "organic" and Tag.Hull or Tag.Inlay
    for b = 1, blades do
        local rings, edge = {}, {}
        for k = 0, n do
            local t = k / n
            local z = za + (zb - za) * t
            local a = turn0 + (b - 1) / blades * math.pi * 2 + turns * math.pi * 2 * t
            local env = math.sin(math.pi * t) ^ 0.5
            local r0 = girth(z) * 0.97
            local r1 = r0 + depth * (0.12 + 0.88 * env)
            local c, sn = math.cos(a), math.sin(a)
            local h = thick * (0.45 + 0.55 * env)
            rings[#rings + 1] = { z = z, points = {
                { c * r0 + sn * h, sn * r0 - c * h, z }, { c * r1 + sn * h * 0.4, sn * r1 - c * h * 0.4, z },
                { c * r1 - sn * h * 0.4, sn * r1 + c * h * 0.4, z }, { c * r0 - sn * h, sn * r0 + c * h, z } } }
            if k % 4 == 2 then edge[#edge + 1] = { c * r1 * 1.01, sn * r1 * 1.01, z } end
        end
        builder:tagged(tag, function() builder:loft(rings, true) end)
        for i, p in ipairs(edge) do light(builder, p[1], p[2], p[3], thick * 0.5, StationKit:lightPattern(i, 6)) end
    end
end

---The smooth core's profile {z, r} from `z0` to `z1`, girth `r`: a spindle, a lens for crystal, terraces
---for an Ancient form.
local function coreProfile(form, z0, z1, r)
    local L, profile = z1 - z0, {}
    if form == "ancient" then
        local steps = { { 0, 0.4 }, { 0.1, 0.62 }, { 0.24, 0.85 }, { 0.38, 1 }, { 0.72, 1 }, { 0.82, 0.78 },
            { 0.92, 0.55 }, { 1, 0.4 } }
        for i, q in ipairs(steps) do
            if i > 1 then profile[#profile + 1] = { z0 + L * q[1] - L * 0.004, r * steps[i - 1][2] } end
            profile[#profile + 1] = { z0 + L * q[1], r * q[2] }
        end
        return profile
    end
    local n = form == "crystalline" and 6 or 16
    for k = 0, n do
        local t = k / n
        profile[#profile + 1] = { z0 + L * t, r * (0.16 + 0.84 * math.sin(math.pi * t) ^ 0.6) }
    end
    return profile
end

-- The core: the station's still spine along its axis, where the docks and the wheels' hubs are. Smooth:
-- a spindle (terraced for Ancient) banded with seams and a light line down two sides, a lit collar at its
-- foot. Rough: a lattice tower carrying stacked habitation blocks round its waist, end modules, and
-- modules bolted on later with hazard stripes. Sites: `crown`, `keel` (its ends, outward), `waist`,
-- `high`, `low` (points on the axis, for wheels), `upper`, `girdle`, `lower`, `dock` (rings round it).
HullGrammar:register("core", function(ctx, s)
    local builder, form, u, rng = ctx.builder, ctx.form, ctx.unit, ctx.rng
    local L, r = s.length * u, s.radius * u
    local z0, z1 = -L * 0.45, L * 0.55
    local function at(f) return z0 + L * f end
    local zw = at(s.waist or 0.58)
    local girth
    if isRough(ctx) then
        local w = r * 0.42
        StationKit:lattice(ctx, { 0, 0, z0 }, { 0, 0, z1 }, w, w * 0.09)
        -- Inside it, the pressurised run: modules end to end, collared at their joints.
        local runs = rng:getInt(5, 7)
        for i = 1, runs do
            local za, zb = z0 + L * (i - 1) / runs, z0 + L * i / runs
            local m = (zb - za) / 2 * 0.94
            builder:tagged(Tag.Body, function()
                local zm = (za + zb) / 2
                sweep(builder, { { 0, 0, zm - m }, { 0, 0, zm - m * 0.9 }, { 0, 0, zm + m * 0.9 }, { 0, 0, zm + m } },
                    { w * 0.62, w * 0.8, w * 0.8, w * 0.62 }, 8, math.pi / 8)
            end)
            if i < runs then
                sweep(builder, { { 0, 0, zb - L * 0.006 }, { 0, 0, zb + L * 0.006 } }, w * 0.9, 8, math.pi / 8)
            end
        end
        -- Habitation stacked round the waist, of drawn widths and heights.
        local blocks, total = {}, 0
        for i = 1, rng:getInt(3, 5) do
            local b = { h = r * rng:getUniformRange(0.16, 0.3), sx = r * rng:getUniformRange(0.6, 1.0),
                sy = r * rng:getUniformRange(0.6, 1.0) }
            blocks[i], total = b, total + b.h * 2
        end
        local z = zw - total / 2
        builder:tagged(Tag.Body, function()
            for _, b in ipairs(blocks) do
                StationKit:box(builder, 0, 0, z + b.h, b.sx, b.sy, b.h * 0.94)
                z = z + b.h * 2
            end
        end)
        local bodyLo, bodyHi = zw - total / 2, zw + total / 2
        -- End modules: a top block and a dock base.
        StationKit:box(builder, 0, 0, z1 - r * 0.18, r * 0.55, r * 0.55, r * 0.18)
        StationKit:box(builder, 0, 0, z0 + r * 0.22, r * 0.7, r * 0.7, r * 0.22)
        -- Added later: modules bolted onto the lattice, out of line, striped.
        local addOns = math.floor((ROUGH - (ctx.finish or 0)) / ROUGH * 4 + rng:getUniform())
        for _ = 1, addOns do
            local a = rng:getInt(0, 3) * math.pi / 2
            local out = { math.cos(a), math.sin(a), 0 }
            local zc = rng:getUniformRange(at(0.25), at(0.9))
            if zc < bodyLo - r * 0.3 or zc > bodyHi + r * 0.3 then
                local sx, sz = r * rng:getUniformRange(0.25, 0.4), r * rng:getUniformRange(0.15, 0.28)
                local c = { out[1] * (w + sx), out[2] * (w + sx), zc }
                StationKit:orientedBox(builder, c, out, { -out[2], out[1], 0 }, { 0, 0, 1 }, sx, sx * 0.8, sz)
                hazard(builder, { c[1] + out[1] * sx, c[2] + out[2] * sx, zc }, out, { 0, 0, 1 }, sz * 1.6,
                    sx * 0.9)
            end
        end
        -- Work lights up the tower's corners.
        for k = 1, math.floor(L / (r * 0.8)) do
            local zl = z0 + k * r * 0.8
            if zl < bodyLo or zl > bodyHi then
                light(builder, w * 1.15, w * 1.15, zl, w * 0.08, StationKit:lightPattern(k, 5))
                light(builder, -w * 1.15, -w * 1.15, zl, w * 0.08, Light.Steady)
            end
        end
        girth = function(z) return (z >= bodyLo and z <= bodyHi) and r * 0.8 or w end
    else
        local profile = coreProfile(form, z0, z1, r)
        builder:tagged(Tag.Body, function() tube(builder, form, profile) end)
        girth = HullForms.girthOf(profile)
        -- Seams, a few: they give its size, not clutter.
        local seams = form == "ancient" and { 0.24, 0.38, 0.72 } or { 0.3, 0.5, 0.7 }
        builder:tagged(Tag.Inlay, function()
            for _, f in ipairs(seams) do
                local z, g = at(f), girth(at(f))
                tube(builder, form, { { z - L * 0.006, g * 1.02 }, { z + L * 0.006, g * 1.02 } })
            end
        end)
        -- A light line down two sides, in a steady rhythm.
        local n = 18
        for k = 1, n - 1 do
            local z = z0 + L * k / n
            local g = girth(z) * 1.01
            local pattern = k % 6 == 0 and Light.Red or Light.Steady
            light(builder, g, 0, z, r * 0.025, pattern)
            light(builder, -g, 0, z, r * 0.025, pattern)
        end
        -- The collar at its foot, its mouth lit.
        local zc = z0 + L * 0.02
        builder:tagged(Tag.Inlay, function()
            ring(builder, zc, girth(zc) * 1.15, r * 0.05, r * 0.035, ctx.style.ringSides, false,
                ctx.style.ringBevel, ctx.style.squareRing)
        end)
        for i = 1, 8 do
            local a = (i - 0.5) / 8 * math.pi * 2
            light(builder, math.cos(a) * girth(zc) * 0.6, math.sin(a) * girth(zc) * 0.6, z0 - r * 0.01,
                r * 0.03, Light.Work)
        end
    end
    -- An elegant core may wear helical vanes over its upper reach (its radiators: what would stand on the
    -- sites that yield to them, `yieldsToVanes`, is left off).
    if (ctx.finish or 0) > ELEGANT and (s.vanes or 0) > 0 then
        vanes(ctx, girth, at(s.vaneFrom or 0.66), at(s.vaneTo or 0.97), s.vanes, s.vaneTurns or 0.8,
            r * (s.vaneDepth or 0.9), r * 0.07, rng:getUniformRange(0, math.pi * 2))
        ctx.vanes = true
    end
    local function point(f, up)
        return { kind = "point", o = { 0, 0, at(f) }, z = { 0, 0, up or 1 }, y = { 0, 1, 0 } }
    end
    local function round(f)
        return { kind = "ring", o = { 0, 0, at(f) }, z = { 0, 0, 1 }, radius = girth(at(f)) * 0.9 }
    end
    return {
        crown = point(1), keel = point(0, -1),
        waist = point(s.waist or 0.58), high = point(s.high or 0.8), low = point(s.low or 0.34),
        upper = round(s.upper or 0.84), girdle = round(s.waist or 0.58), lower = round(s.lower or 0.32),
        dock = round(s.dock or 0.14),
    }
end)

-- A habitat wheel round the axis at its site: crews live in it, so a round one turns (a moving part, its
-- pull at the rim from the station's seed, as `StationKit:habitatPart`); a square one stands still.
-- Smooth: a continuous torus in the style's section, an accent band, running lights round its rim, swept
-- spokes. Rough: a round torus with clamp bands, a pipe run and pods bolted on (`round`), or octagonal
-- modules chord to chord with flanges at the joints, now and then a pod on top; lattice spokes either way.
HullGrammar:register("wheel", function(ctx, s)
    local builder, form, u, rng, style = ctx.builder, ctx.form, ctx.unit, ctx.rng, ctx.style
    local rr, tr = s.radius * u, s.tube * u
    local th = tr * (s.flat or 0.8)
    local spokes, inner = s.spokes or 4, (s.hub or 0.1) * u
    local turn = s.spokeTurn or 0
    ctx.wheels = (ctx.wheels or 0) + 1
    local h = RNG.Create((ctx.seed or 0) + 7919 * ctx.wheels):getUniform()
    -- Only a round ring turns: spin gravity needs a floor that stays level as it turns. A square one stands
    -- still.
    local part
    if not style.squareRing then
        local px, py, pz = builder:toWorld(0, 0, 0)
        part = builder:part({ px, py, pz }, norm(builder:dirToWorld({ 0, 0, 1 })),
            { kind = "ring", gravity = 0.3 + 0.7 * h, sign = h < 0.5 and 1 or -1 })
    end
    builder:inPart(part, function()
        if isRough(ctx) and (s.round or 0) > 0 then
            -- A round torus, rough in its fittings: clamp bands at a steady pitch, a pipe run along its top,
            -- pods bolted on here and there, running lights.
            builder:tagged(Tag.Body, function()
                ring(builder, 0, rr, tr, th, style.ringSides, false, style.ringBevel, false)
            end)
            ring(builder, th * 1.05, rr - tr * 0.45, tr * 0.12, tr * 0.12, 6, false, 1, false)
            local bands = rng:getInt(14, 20)
            for i = 1, bands do
                local a = (i - 0.5) / bands * math.pi * 2
                local c, sn = math.cos(a), math.sin(a)
                local f = tr * 0.12
                sweep(builder, { { c * rr + sn * f, sn * rr - c * f, 0 }, { c * rr - sn * f, sn * rr + c * f, 0 } },
                    (tr + th) * 0.6, 8, math.pi / 8)
                if rng:getUniform() < 0.25 then
                    local b = a + math.pi / bands
                    StationKit:orientedBox(builder, { math.cos(b) * rr, math.sin(b) * rr, th * 1.25 },
                        { -math.sin(b), math.cos(b), 0 }, { math.cos(b), math.sin(b), 0 }, { 0, 0, 1 },
                        rr * math.pi / bands * 0.35, tr * 0.5, th * 0.3)
                end
                light(builder, c * (rr + tr * 1.02), sn * (rr + tr * 1.02), 0, tr * 0.08,
                    StationKit:lightPattern(i, 5))
            end
            ring(builder, 0, inner * 1.25, inner * 0.4, th * 0.9, 8, false, 0.5)
            for i = 1, spokes do
                local a = turn + (i - 1) / spokes * math.pi * 2
                local c, sn = math.cos(a), math.sin(a)
                StationKit:lattice(ctx, { c * inner * 1.5, sn * inner * 1.5, 0 },
                    { c * (rr - tr * 0.9), sn * (rr - tr * 0.9), 0 }, tr * 0.38, tr * 0.05)
            end
        elseif isRough(ctx) then
            -- Straight modules chord to chord, enough of them that the ring still reads round, joined by
            -- slim flanges; now and then a pod on top.
            local n = rng:getInt(18, 22)
            for i = 1, n do
                local a0, a1 = (i - 1) / n * math.pi * 2, i / n * math.pi * 2
                local p0 = { math.cos(a0) * rr, math.sin(a0) * rr, 0 }
                local p1 = { math.cos(a1) * rr, math.sin(a1) * rr, 0 }
                local d = norm({ p1[1] - p0[1], p1[2] - p0[2], 0 })
                local mid = { (p0[1] + p1[1]) / 2, (p0[2] + p1[2]) / 2, 0 }
                local out = norm(mid)
                local half = math.sqrt((p1[1] - p0[1]) ^ 2 + (p1[2] - p0[2]) ^ 2) / 2
                -- Octagonal modules and flanges: the ring reads as a wheel that rolls, not stacked crates.
                local ra = (tr + th) * 0.55
                local e = half * 0.985
                builder:tagged(Tag.Body, function()
                    sweep(builder, { { mid[1] - d[1] * e, mid[2] - d[2] * e, 0 }, { mid[1], mid[2], 0 },
                        { mid[1] + d[1] * e, mid[2] + d[2] * e, 0 } }, ra, 8, math.pi / 8)
                end)
                local o0 = norm(p0)
                local t0 = { -o0[2], o0[1], 0 }
                local f = tr * 0.16
                sweep(builder, { { p0[1] - t0[1] * f, p0[2] - t0[2] * f, 0 },
                    { p0[1] + t0[1] * f, p0[2] + t0[2] * f, 0 } }, ra * 1.12, 8, math.pi / 8)
                if rng:getUniform() < 0.2 then
                    StationKit:orientedBox(builder, { mid[1], mid[2], th * 1.3 }, d, out, { 0, 0, 1 }, half * 0.4,
                        tr * 0.55, th * 0.3)
                end
                light(builder, out[1] * (rr + tr * 1.02), out[2] * (rr + tr * 1.02), 0, tr * 0.08,
                    StationKit:lightPattern(i, 5))
            end
            -- The hub collar the spokes meet, turning with them.
            ring(builder, 0, inner * 1.25, inner * 0.4, th * 0.9, 8, false, 0.5)
            for i = 1, spokes do
                local a = turn + (i - 1) / spokes * math.pi * 2
                local c, sn = math.cos(a), math.sin(a)
                StationKit:lattice(ctx, { c * inner * 1.5, sn * inner * 1.5, 0 },
                    { c * (rr - tr * 0.9), sn * (rr - tr * 0.9), 0 }, tr * 0.38, tr * 0.05)
            end
        else
            builder:tagged(Tag.Body, function()
                ring(builder, 0, rr, tr, th, style.ringSides, style.lumpy, style.ringBevel, style.squareRing)
            end)
            if form ~= "ancient" then
                builder:tagged(Tag.Inlay, function()
                    ring(builder, -th * 0.96, rr, tr * 0.8, tr * 0.06, style.ringSides, style.lumpy,
                        style.ringBevel, style.squareRing)
                end)
            end
            local lights = 48
            for i = 1, lights do
                local a = (i - 0.5) / lights * math.pi * 2
                light(builder, math.cos(a) * (rr + tr * 1.01), math.sin(a) * (rr + tr * 1.01), 0, tr * 0.07,
                    StationKit:lightPattern(i, 8))
            end
            for i = 1, spokes do
                local a = turn + (i - 1) / spokes * math.pi * 2
                local c, sn = math.cos(a), math.sin(a)
                local a0, a1 = { c * inner, sn * inner, 0 }, { c * (rr - tr * 0.8), sn * (rr - tr * 0.8), 0 }
                if form == "ancient" then
                    beam(builder, a0, a1, tr * 0.32, tr * 0.32)
                else
                    local bow = { -sn * rr * 0.08, c * rr * 0.08, 0 }
                    sweep(builder, path(a0, a1, 8, bow), taper(9, tr * 0.42, tr * 0.24),
                        form == "crystalline" and 6 or 10)
                end
            end
        end
    end)
end)

-- A docking pylon out from the core, carrying cradles (`arm` on its `along` site) and ending in a cap
-- (`tip`). Smooth: a tapered pylon, its light line along the top. Rough: a lattice girder with floodlights.
HullGrammar:register("pylon", function(ctx, s)
    local builder, form, u = ctx.builder, ctx.form, ctx.unit
    local L, w = s.length * u, s.width * u
    if isRough(ctx) then
        StationKit:lattice(ctx, { 0, 0, 0 }, { 0, 0, L }, w, w * 0.1)
        local n = math.max(2, math.floor(L / (w * 6)))
        for k = 1, n do
            light(builder, 0, w * 1.2, L * k / (n + 1), w * 0.12, k % 3 == 0 and Light.Amber or Light.Work)
        end
    else
        if form == "ancient" then
            -- Square-cut, stepped in as it rises: each stage narrower than the one below it.
            for k, q in ipairs({ { 0, 0.42, 1.4 }, { 0.42, 0.74, 1.15 }, { 0.74, 1, 0.85 } }) do
                local za, zb = L * q[1], L * q[2]
                HullDetail.slab(builder, { o = { 0, 0, (za + zb) / 2 }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                    z = { 0, 0, 1 } }, w * q[3] * 1.1, w * q[3] * 0.9, (zb - za) / 2, w * q[3] * 0.08)
                if k < 3 then
                    builder:tagged(HullBuilder.grimed(0.5), function()
                        HullDetail.slab(builder, { o = { 0, 0, zb }, x = { 1, 0, 0 }, y = { 0, 1, 0 },
                            z = { 0, 0, 1 } }, w * q[3] * 1.15, w * q[3] * 0.95, w * 0.12, w * 0.05)
                    end)
                end
            end
        elseif form == "crystalline" then
            sweep(builder, { { 0, 0, 0 }, { 0, 0, L * 0.5 }, { 0, 0, L } }, { w * 1.3, w * 0.95, w * 0.55 }, 6)
        else
            sweep(builder, path({ 0, 0, 0 }, { 0, 0, L }, 10), taper(11, w * 1.35, w * 0.6), 12)
        end
        local n = 12
        for k = 1, n - 1 do
            local z = L * k / n
            local g = w * (1.35 - 0.75 * z / L) * 1.02
            light(builder, 0, g, z, w * 0.08, StationKit:lightPattern(k, 4))
        end
    end
    return {
        along = { kind = "line", o = { 0, 0, 0 }, z = { 0, 0, 1 }, y = { 0, 1, 0 }, from = L * 0.35, to = L * 0.85 },
        tip = { kind = "point", o = { 0, 0, L }, z = { 0, 0, 1 }, y = { 0, 1, 0 } },
    }
end)

-- A radiator: heat shed as flat fins in the plane of its site and the station's axis. Smooth: one blade
-- tapering out and swept back along the axis (straight slabs for Ancient). Rough: panels on a boom, one
-- now and then skewed on its hinge, ribbed.
HullGrammar:register("radiator", function(ctx, s)
    if s.yieldsToVanes and ctx.vanes then return end
    local builder, form, u, rng = ctx.builder, ctx.form, ctx.unit, ctx.rng
    local L, span = s.length * u, s.span * u
    local back = s.sweep or -1
    if isRough(ctx) then
        local n = s.panels or 3
        beam(builder, { 0, 0, 0 }, { 0, 0, L }, span * 0.035, span * 0.035)
        local z0 = L * 0.22
        local seg = (L - z0) / n
        for i = 1, n do
            local zc = z0 + seg * (i - 0.5)
            local skew = rng:getUniform() < 0.3 and rng:getUniformRange(-0.35, 0.35) or 0
            local c, sk = math.cos(skew), math.sin(skew)
            StationKit:orientedBox(builder, { 0, 0, zc }, { c, sk, 0 }, { -sk, c, 0 }, { 0, 0, 1 }, span * 0.012,
                span / 2, seg * 0.46)
            builder:tagged(Tag.Inlay, function()
                for _, f in ipairs({ -0.33, 0, 0.33 }) do
                    StationKit:orientedBox(builder, { -sk * span * f, c * span * f, zc }, { c, sk, 0 }, { -sk, c, 0 },
                        { 0, 0, 1 }, span * 0.018, span * 0.012, seg * 0.46)
                end
            end)
        end
        light(builder, 0, 0, L * 1.01, span * 0.03, Light.Red)
    else
        local rings = {}
        local sides = form == "crystalline" and 4 or (form == "ancient" and 4 or 10)
        for k = 0, 8 do
            local t = k / 8
            local z = L * t
            local hh = span / 2 * (form == "ancient" and 1 or (1 - 0.65 * t))
            local yoff = form == "ancient" and 0 or back * span * 0.45 * t ^ 1.6
            local thick = span * 0.03 * (1 - 0.5 * t)
            local points = {}
            for i = 0, sides - 1 do
                local a = (i + 0.5) / sides * math.pi * 2
                local cx, cy = math.cos(a), math.sin(a)
                if sides == 4 then cx, cy = cx * math.sqrt(2), cy * math.sqrt(2) end
                points[#points + 1] = { cx * thick, yoff + cy * hh, z }
            end
            rings[#rings + 1] = { z = z, points = points }
        end
        builder:tagged(HullBuilder.grimed(0.35), function() builder:loft(rings, true) end)
        local tipY = form == "ancient" and 0 or back * span * 0.45
        light(builder, 0, tipY, L * 1.01, span * 0.025, Light.Steady)
    end
end)

-- The stores of the station's kind round the core (`ctx.stores`, from the station ruleset): a
-- refinery's tanks, an ore works' hoppers, a foundry's smelters, or containers. Smooth: capsules laid
-- along the core, pods, a smelter drum with a glowing band. Rough: strapped spheres on a frame, hoppers
-- with funnels on conveyor girders, smelter blocks with stacks, a rack of containers.
HullGrammar:register("stores", function(ctx, s)
    if s.yieldsToVanes and ctx.vanes then return end
    local builder, form, u, rng = ctx.builder, ctx.form, ctx.unit, ctx.rng
    local size = s.size * u
    local kind = ctx.stores or "containers"
    local rough = isRough(ctx)
    local zc = size * 1.1
    if kind == "tanks" then
        if rough then
            beam(builder, { 0, 0, 0 }, { 0, 0, zc }, size * 0.12, size * 0.5)
            for _, q in ipairs({ { 0, 0.62 }, { 0.75, -0.3 }, { -0.75, -0.3 } }) do
                local c = { q[1] * size * 0.62, q[2] * size * 0.9, zc }
                sphere(builder, c, { 0, 1, 0 }, size * 0.58)
                builder:tagged(Tag.Inlay, function()
                    beam(builder, { c[1] - size * 0.6, c[2], c[3] }, { c[1] + size * 0.6, c[2], c[3] }, size * 0.04,
                        size * 0.05)
                end)
            end
        else
            for _, x in ipairs({ -0.5, 0.5 }) do
                capsule(builder, { x * size, -size * 1.5, zc * 0.9 }, { x * size, size * 1.5, zc * 0.9 }, size * 0.48,
                    form == "crystalline" and 6 or 14)
            end
            builder:tagged(Tag.Inlay, function()
                beam(builder, { 0, -size * 0.6, 0 }, { 0, -size * 0.6, zc * 0.9 }, size * 0.15, size * 0.08)
                beam(builder, { 0, size * 0.6, 0 }, { 0, size * 0.6, zc * 0.9 }, size * 0.15, size * 0.08)
            end)
        end
    elseif kind == "hoppers" then
        if rough then
            StationKit:lattice(ctx, { 0, 0, 0 }, { 0, 0, zc }, size * 0.18, size * 0.02)
            StationKit:box(builder, 0, size * 0.35, zc, size * 0.6, size * 0.45, size * 0.55)
            sweep(builder, { { 0, -size * 0.1, zc }, { 0, -size * 0.6, zc }, { 0, -size * 0.85, zc } },
                { size * 0.55, size * 0.25, size * 0.12 }, 4, math.pi / 4)
            hazard(builder, { 0, size * 0.35, zc + size * 0.55 }, { 0, 0, 1 }, { 0, 1, 0 }, size * 0.8, size * 0.5)
            light(builder, size * 0.62, size * 0.8, zc, size * 0.05, Light.Work)
        else
            sweep(builder, path({ 0, 0, 0 }, { 0, 0, zc * 0.6 }, 2), { size * 0.2, size * 0.16, size * 0.2 }, 8)
            capsule(builder, { 0, -size * 0.9, zc }, { 0, size * 0.9, zc }, size * 0.42,
                form == "crystalline" and 6 or 12)
        end
    elseif kind == "smelter" then
        if rough then
            beam(builder, { 0, 0, 0 }, { 0, 0, zc }, size * 0.2, size * 0.2)
            builder:tagged(Tag.Body, function()
                StationKit:box(builder, 0, 0, zc, size * 0.55, size * 0.6, size * 0.45)
            end)
            for i = 1, rng:getInt(2, 3) do
                local x = (i - 1.5) * size * 0.4
                sweep(builder, { { x, size * 0.55, zc }, { x, size * 1.3, zc } }, { size * 0.12, size * 0.1 }, 8)
                light(builder, x, size * 1.32, zc, size * 0.07, Light.DimAmber)
            end
        else
            tube(builder, form, { { 0, size * 0.18 }, { zc * 0.5, size * 0.18 } })
            builder:tagged(Tag.Body, function()
                capsule(builder, { 0, -size * 0.7, zc }, { 0, size * 0.7, zc }, size * 0.5,
                    form == "crystalline" and 6 or 14)
            end)
            for i = 1, 10 do
                local a = (i - 0.5) / 10 * math.pi * 2
                light(builder, math.cos(a) * size * 0.52, 0, zc + math.sin(a) * size * 0.52, size * 0.04,
                    Light.DimAmber)
            end
        end
    else
        if rough then
            StationKit:lattice(ctx, { 0, 0, 0 }, { 0, 0, zc + size * 0.4 }, size * 0.15, size * 0.02)
            for ix = -1, 1 do
                for iy = 0, 2 do
                    if rng:getUniform() < 0.8 then
                        local tag = rng:getUniform() < 0.35 and Tag.Inlay or Tag.Hull
                        builder:tagged(tag, function()
                            StationKit:box(builder, ix * size * 0.36, (iy - 1) * size * 0.4, zc, size * 0.17,
                                size * 0.19, size * 0.3)
                        end)
                    end
                end
            end
        else
            sweep(builder, path({ 0, 0, 0 }, { 0, 0, zc * 0.6 }, 2), { size * 0.18, size * 0.14, size * 0.18 }, 8)
            builder:tagged(Tag.Body, function()
                tube(builder, form, { { zc * 0.55, size * 0.3 }, { zc * 0.7, size * 0.55 }, { zc * 1.3, size * 0.55 },
                    { zc * 1.45, size * 0.3 } })
            end)
        end
    end
end)

-- A reactor out on a boom along its site, as far from the crew as the station reaches: a sphere in
-- containment rings with a glowing band, its radiators along the boom (`along`, mirrored). Rough: a
-- lattice boom and a cage of bars round the sphere. Smooth: a tapered boom, the sphere in the form's
-- section, rings banded in the accent colour.
HullGrammar:register("reactor", function(ctx, s)
    local builder, form, u = ctx.builder, ctx.form, ctx.unit
    local L, rr, w = s.length * u, s.radius * u, s.width * u
    local zc = L + rr * 0.9
    if isRough(ctx) then
        StationKit:lattice(ctx, { 0, 0, 0 }, { 0, 0, L }, w, w * 0.1)
        sphere(builder, { 0, 0, zc }, { 0, 0, 1 }, rr, 16)
        for i = 1, 6 do
            local a = (i - 0.5) / 6 * math.pi * 2
            local c, sn = math.cos(a), math.sin(a)
            StationKit:bar(builder, { c * rr * 1.08, sn * rr * 1.08, zc - rr * 0.8 },
                { c * rr * 1.08, sn * rr * 1.08, zc + rr * 0.8 }, rr * 0.035)
        end
        for _, f in ipairs({ -0.55, 0, 0.55 }) do
            local rz = math.sqrt(1 - f * f) * rr * 1.1
            builder:tagged(Tag.Inlay, function() ring(builder, zc + f * rr, rz, rr * 0.05, rr * 0.05, 8, false, 1) end)
        end
    else
        if form == "ancient" then
            beam(builder, { 0, 0, 0 }, { 0, 0, L }, w * 1.2, w * 1.2)
        else
            sweep(builder, path({ 0, 0, 0 }, { 0, 0, L }, 8), taper(9, w * 1.5, w * 0.9),
                form == "crystalline" and 6 or 12)
        end
        local profile = {}
        for k = 0, 12 do
            local t = 0.08 + k / 12 * (math.pi - 0.16)
            profile[#profile + 1] = { zc - rr * math.cos(t), rr * math.sin(t) }
        end
        builder:tagged(Tag.Body, function() tube(builder, form, profile) end)
        builder:tagged(Tag.Inlay, function()
            ring(builder, zc, rr * 1.3, rr * 0.08, rr * 0.1, ctx.style.ringSides, ctx.style.lumpy,
                ctx.style.ringBevel, ctx.style.squareRing)
            ring(builder, zc - rr * 0.55, rr * 1.0, rr * 0.05, rr * 0.06, ctx.style.ringSides, false,
                ctx.style.ringBevel, ctx.style.squareRing)
        end)
        for i = 1, 4 do
            local a = (i - 0.5) / 4 * math.pi * 2
            local c, sn = math.cos(a), math.sin(a)
            beam(builder, { c * rr * 0.7, sn * rr * 0.7, zc }, { c * rr * 1.25, sn * rr * 1.25, zc }, rr * 0.05,
                rr * 0.05)
        end
    end
    -- Its glow: a band of lamps round its equator.
    for i = 1, 24 do
        local a = (i - 0.5) / 24 * math.pi * 2
        light(builder, math.cos(a) * rr * 1.01, math.sin(a) * rr * 1.01, zc, rr * 0.035, Light.DimAmber)
    end
    light(builder, 0, 0, zc + rr * 1.02, rr * 0.05, Light.Red)
    return {
        along = { kind = "line", o = { 0, 0, 0 }, z = { 0, 0, 1 }, y = { 0, 1, 0 }, from = L * 0.25, to = L * 0.8 },
    }
end)

-- A flight deck's hub: flat across the axis, its booms (`boom`) reaching far out from its rim, the docks
-- at their tips. Smooth: a core in tiers, open round it to a flat deck ring (plated, stepped lips at its
-- edges; Organic: rounded, bare), bridges across the gap, a raised arc on pylons over one side, a tower
-- (`tower` tall) rising from the core, machinery gathered at the core and the bridges' ends; the bridges,
-- arc and tower in the style's shape language (`Shape`: Ancient stepped slabs, Crystalline faceted
-- prisms and a pointed spire, Organic grown pods and a swelling spire). Rough: an
-- octagonal deck plate in a truss frame, girders under it, container stacks and landing pads on top, a tower
-- of stacked blocks at its middle and a lattice tower off it. Its grammar marks it `flat`: the station is
-- laid in its system's plane (`StationGenerator`). Sites: `crown` and `keel` (its middle, up and down) and
-- `rim` (a ring at its edge, for the booms).
HullGrammar:register("deck", function(ctx, s)
    local builder, form, u, rng = ctx.builder, ctx.form, ctx.unit, ctx.rng
    local R, t = s.radius * u, s.thickness * u / 2
    local ribs = s.ribs or 12
    local top
    if isRough(ctx) then
        local vr = R / math.cos(math.pi / 8)
        builder:tagged(Tag.Body, function()
            lathe(builder, { { -t * 0.5, vr * 0.95 }, { -t * 0.35, vr }, { t * 0.35, vr }, { t * 0.5, vr * 0.95 } }, 8,
                math.pi / 8)
        end)
        -- The truss frame round the plate's edge and the girders under it.
        local function corner(k, r, z)
            local a = math.pi / 8 + k * math.pi / 4
            return { math.cos(a) * r, math.sin(a) * r, z }
        end
        for k = 0, 7 do
            StationKit:lattice(ctx, corner(k, vr * 1.03, 0), corner(k + 1, vr * 1.03, 0), t * 0.45, t * 0.05)
            local a = k * math.pi / 4
            StationKit:lattice(ctx, { math.cos(a) * R * 0.15, math.sin(a) * R * 0.15, -t * 0.9 },
                { math.cos(a) * R * 0.95, math.sin(a) * R * 0.95, -t * 0.9 }, t * 0.35, t * 0.04)
            light(builder, corner(k, vr * 1.06, 0)[1], corner(k, vr * 1.06, 0)[2], 0, t * 0.12,
                k % 2 == 0 and Light.Red or Light.Amber)
        end
        -- Landing pads and container stacks by turns round the deck.
        for k = 0, 7 do
            local a = math.pi / 8 + k * math.pi / 4
            local d, e = { math.cos(a), math.sin(a), 0 }, { -math.sin(a), math.cos(a), 0 }
            if k % 2 == 0 then
                local c, pr = { d[1] * R * 0.6, d[2] * R * 0.6 }, R * 0.17
                lathe(builder, { { t * 0.5, pr }, { t * 0.58, pr } }, 8, math.pi / 8, c[1], c[2])
                for j = 1, 8 do
                    local b = (j - 0.5) / 8 * math.pi * 2
                    light(builder, c[1] + math.cos(b) * pr * 0.85, c[2] + math.sin(b) * pr * 0.85, t * 0.6,
                        t * 0.06, Light.Green)
                end
                light(builder, c[1], c[2], t * 0.6, t * 0.1, Light.Amber)
            else
                local cs = R * 0.055
                for i = -1, 1 do
                    for j = -1, 1, 2 do
                        local h = cs * 0.6 * rng:getInt(1, 3)
                        local c = { d[1] * R * (0.6 + i * 0.13) + e[1] * j * cs * 1.2,
                            d[2] * R * (0.6 + i * 0.13) + e[2] * j * cs * 1.2, t * 0.5 + h }
                        builder:tagged(rng:getUniform() < 0.3 and Tag.Body or Tag.Hull, function()
                            StationKit:orientedBox(builder, c, e, { 0, 0, 1 }, d, cs, h, cs * 1.9)
                        end)
                    end
                end
            end
        end
        -- The tower at its middle.
        local z = t * 0.5
        for _ = 1, rng:getInt(3, 4) do
            local h = t * rng:getUniformRange(0.4, 0.7)
            local w = R * rng:getUniformRange(0.07, 0.11)
            builder:tagged(Tag.Body, function() StationKit:box(builder, 0, 0, z + h, w, w * 0.8, h) end)
            light(builder, w * 1.02, 0, z + h, t * 0.06, Light.Work)
            z = z + h * 2
        end
        top = z
        -- Machinery gathered round the tower's foot.
        HullDetail.greebles(builder, rng, { o = { 0, 0, t * 0.5 }, x = { 1, 0, 0 }, y = { 0, 0, 1 }, z = { 0, -1, 0 } },
            R * 0.22, R * 0.22, 10, R * 0.03, true)
        -- A lattice tower off its middle, its cab on top (between the booms whatever their count).
        local ta = math.pi / 6
        local tc = { math.cos(ta) * R * 0.45, math.sin(ta) * R * 0.45 }
        local H = (s.tower or 0.24) * u
        StationKit:lattice(ctx, { tc[1], tc[2], t * 0.5 }, { tc[1], tc[2], t * 0.5 + H }, R * 0.035, R * 0.004)
        builder:tagged(Tag.Body, function()
            StationKit:box(builder, tc[1], tc[2], t * 0.5 + H + R * 0.05, R * 0.07, R * 0.05, R * 0.05)
        end)
        for _, sd in ipairs({ -1, 1 }) do
            light(builder, tc[1] + sd * R * 0.071, tc[2], t * 0.5 + H + R * 0.05, R * 0.008, Light.Work)
        end
        light(builder, tc[1], tc[2], t * 0.5 + H + R * 0.11, R * 0.012, Light.Red)
    else
        local ch = CHAMFER[form] or 0.15
        local sides = form == "ancient" and 8 or form == "crystalline" and 12 or 64
        local Rc, r0 = R * 0.42, R * 0.7
        -- The core: a lens in tiers, open round it to the deck ring.
        local core = form == "ancient" and {
            { -0.9, 0.5 }, { -0.5, 0.95 }, { 0.3, 0.95 }, { 0.32, 0.75 }, { 0.8, 0.75 }, { 0.82, 0.5 }, { 1.2, 0.5 },
        } or {
            { -0.95, 0.3 }, { -0.6, 0.8 }, { -0.25, 1 }, { 0.2, 1 }, { 0.32, 0.86 }, { 0.62, 0.84 }, { 0.72, 0.62 },
            { 1.0, 0.58 }, { 1.1, 0.4 }, { 1.2, 0.36 },
        }
        local turned = {}
        for k, q in ipairs(core) do turned[k] = { q[1] * t, q[2] * Rc } end
        builder:tagged(Tag.Body, function() lathe(builder, turned, sides, math.pi / sides) end)
        local zc = core[#core][1] * t
        -- The deck ring: flat, with stepped lips at its inner and outer edges.
        local up = { o = { 0, 0, 0 }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }
        local lip, ringTop = R * 0.03, t * 0.3
        local deckProf = {
            { r0, t * 0.6 }, { r0 + lip, t * 0.6 }, { r0 + lip * 1.3, ringTop }, { R - lip, ringTop },
            { R - lip * 0.8, t * 0.48 }, { R, t * 0.48 }, { R, -t * 0.3 }, { R - lip * 1.5, -t * 0.5 },
            { r0 + lip * 1.5, -t * 0.5 }, { r0, -t * 0.3 },
        }
        if form == "organic" then
            -- Grown: a rounded section, thickest at its outer edge, no lips.
            deckProf = {}
            for i = 0, 23 do
                local th = math.pi - i / 24 * math.pi * 2
                local c, sn = math.cos(th), math.sin(th)
                local sc = (c < 0 and -1 or 1) * math.abs(c) ^ 0.6
                local ss = (sn < 0 and -1 or 1) * math.abs(sn) ^ 0.6
                local swell = 0.75 + 0.25 * (sc + 1) / 2
                deckProf[#deckProf + 1] = { (r0 + R) / 2 + (R - r0) / 2 * sc, t * 0.42 * ss * swell }
            end
        end
        HullDetail.annulus(builder, up, deckProf, sides)
        -- Plates round its top, of their own lengths, seams between; a rib now and then.
        local a = 0
        local pr0, pr1 = r0 + lip * 1.6, R - lip * 1.2
        while form ~= "organic" and a < math.pi * 2 - 0.05 do
            local da = math.min(math.pi * 2 - a, rng:getUniformRange(0.09, 0.22))
            local am = a + da / 2
            local rows = rng:getUniform() < 0.4 and 2 or 1
            for row = 1, rows do
                local q0 = pr0 + (pr1 - pr0) * (row - 1) / rows
                local q1 = pr0 + (pr1 - pr0) * row / rows
                local rm = (q0 + q1) / 2
                local f = { o = { math.cos(am) * rm, math.sin(am) * rm, ringTop },
                    x = { math.cos(am), math.sin(am), 0 },
                    y = { 0, 0, 1 }, z = { math.sin(am), -math.cos(am), 0 } }
                local hz = rm * da / 2 - t * 0.04
                if rng:getUniform() < 0.1 then
                    builder:tagged(HullBuilder.grimed(0.6), function()
                        HullDetail.slab(builder, f, (q1 - q0) / 2, t * 0.07, math.min(hz, t * 0.25), t * 0.03)
                    end)
                elseif rng:getUniform() < 0.9 then
                    f.o[3] = ringTop + t * 0.025
                    HullDetail.slab(builder, f, (q1 - q0) / 2 - t * 0.04, t * 0.025, hz, t * 0.02)
                end
            end
            a = a + da
        end
        -- Bridges across the gap from the core to the ring: windowed along their sides, plated on top,
        -- machinery gathered where they meet the core.
        for k = 0, 2 do
            local ab = math.pi / 6 + k * math.pi * 2 / 3
            local d, e = { math.cos(ab), math.sin(ab), 0 }, { -math.sin(ab), math.cos(ab), 0 }
            local b0, b1 = Rc * 0.9, r0 + lip
            local f = { o = { d[1] * (b0 + b1) / 2, d[2] * (b0 + b1) / 2, 0 }, x = e, y = { 0, 0, 1 }, z = d }
            Shape.module(ctx, f, R * 0.045, t * 0.32, (b1 - b0) / 2, R * 0.045 * ch)
            HullDetail.greebles(builder, rng, { o = { d[1] * Rc * 0.98, d[2] * Rc * 0.98, t * 0.35 }, x = e,
                y = { 0, 0, 1 }, z = d }, R * 0.05, R * 0.04, 5, R * 0.03, true)
        end
        -- A raised arc standing free over one side of the ring, on pylons, windowed along its sides.
        local aArc, span, segs = math.pi / 6, rng:getUniformRange(1.3, 1.8), 14
        local rA, zA = (r0 + R) / 2, t * 1.7
        local ah, av = R * 0.032, t * 0.42
        for k = 1, segs do
            local a0 = aArc - span / 2 + span * (k - 1) / segs
            local a1 = a0 + span / segs
            local am = (a0 + a1) / 2
            local endStep = (k == 1 or k == segs) and 0.7 or 1
            local f = { o = { math.cos(am) * rA, math.sin(am) * rA, zA }, x = { math.cos(am), math.sin(am), 0 },
                y = { 0, 0, 1 }, z = { math.sin(am), -math.cos(am), 0 } }
            local hl = rA * span / segs / 2
            local first, last = k == 1, k == segs
            builder:tagged(Tag.Body, function()
                if form == "crystalline" or form == "organic" then
                    -- Faceted, or grown round; pointed or tapered at its two ends.
                    local tipS = form == "crystalline" and 0.3 or 0.45
                    HullDetail.prism(builder, f, ah * 1.1, av * 1.1, { { -hl * 1.06, first and tipS or 1 },
                        { hl * 1.06, last and tipS or 1 } }, form == "crystalline" and 6 or 16, 0)
                else
                    HullDetail.slab(builder, f, ah * endStep, av * endStep, hl * 1.04, ah * ch)
                end
            end)
            if form ~= "crystalline" and form ~= "organic" then
                HullDetail.plates(builder, rng, { o = { f.o[1], f.o[2], zA + av * endStep }, x = f.x, y = f.y,
                    z = f.z }, ah * endStep * 0.8, hl * 0.95, av * 0.08, { ribs = 0, bare = 0.2 })
            end
        end
        for k = 0, 2 do
            local ap = aArc - span * 0.36 + span * 0.36 * k
            local f = { o = { math.cos(ap) * rA, math.sin(ap) * rA, (ringTop + zA) / 2 },
                x = { math.cos(ap), math.sin(ap), 0 }, y = { -math.sin(ap), math.cos(ap), 0 }, z = { 0, 0, 1 } }
            HullDetail.slab(builder, f, ah * 0.55, ah * 0.4, (zA - ringTop) / 2, ah * 0.1)
        end
        -- The tower: a slab with setbacks rising from the core, its bridge block near the top cantilevered
        -- outward, windowed on every side, machinery on its roofs, a mast above.
        local H = (s.tower or 0.24) * u
        local aT = math.pi / 6 + math.pi * 2 / 3 * 2
        local tc = { math.cos(aT) * Rc * 0.45, math.sin(aT) * Rc * 0.45 }
        local rad, tan = { math.cos(aT), math.sin(aT), 0 }, { -math.sin(aT), math.cos(aT), 0 }
        local stages = {
            { 0, 0.55, 0.045, 0.085, 0 }, { 0.55, 0.8, 0.036, 0.068, 0 }, { 0.8, 0.88, 0.06, 0.1, 0.012 },
            { 0.88, 1, 0.026, 0.042, 0 },
        }
        if form == "organic" then
            -- Grown: a spire swelling into its bridge near the top, fluted, tapering to its mast.
            local prof = {}
            for _, q in ipairs({ { 0, 1.3 }, { 0.08, 1 }, { 0.45, 0.62 }, { 0.68, 0.6 }, { 0.78, 1.15 }, { 0.86, 1.2 },
                { 0.92, 0.7 }, { 1, 0.35 } }) do
                prof[#prof + 1] = { H * q[1], q[2] }
            end
            builder:tagged(Tag.Body, function()
                HullDetail.prism(builder, { o = { tc[1], tc[2], zc }, x = rad, y = tan, z = { 0, 0, 1 } }, R * 0.05,
                    R * 0.06, prof, 24, 0, 0.04, 6)
            end)
            stages = {}
        elseif form == "crystalline" then
            -- Faceted: prisms narrowing stage on stage, the bridge a wider crystal, a point on top.
            local f0 = { o = { tc[1], tc[2], zc }, x = rad, y = tan, z = { 0, 0, 1 } }
            builder:tagged(Tag.Body, function()
                HullDetail.prism(builder, f0, R * 0.05, R * 0.085, { { 0, 1 }, { H * 0.55, 0.8 } }, 6, 0)
                HullDetail.prism(builder, f0, R * 0.05, R * 0.085, { { H * 0.55, 0.78 }, { H * 0.78, 0.6 } }, 6, 0)
                HullDetail.prism(builder, f0, R * 0.05, R * 0.085, { { H * 0.76, 0.6 }, { H * 0.82, 1.15 },
                    { H * 0.88, 1.15 }, { H * 0.92, 0.5 }, { H * 1.12, 0.06 } }, 6, 0)
            end)
            stages = {}
        end
        for _, q in ipairs(stages) do
            local za, zb = zc + H * q[1], zc + H * q[2]
            local o = { tc[1] + rad[1] * R * q[5], tc[2] + rad[2] * R * q[5], (za + zb) / 2 }
            local f = { o = o, x = rad, y = tan, z = { 0, 0, 1 } }
            builder:tagged(Tag.Body, function()
                HullDetail.slab(builder, f, R * q[3], R * q[4], (zb - za) / 2, R * q[3] * ch)
            end)
            HullDetail.greebles(builder, rng, { o = { o[1], o[2], zb }, x = rad, y = { 0, 0, 1 },
                z = { -tan[1], -tan[2], 0 } }, R * q[3] * 0.7, R * q[4] * 0.7, 3, R * 0.012, true)
        end
        sweep(builder, { { tc[1], tc[2], zc + H }, { tc[1], tc[2], zc + H * 1.3 } }, R * 0.003, 6)
        light(builder, tc[1], tc[2], zc + H * 1.31, R * 0.004, Light.Red)
        -- Machinery round the mast's foot at the core's top: its working heart.
        HullDetail.greebles(builder, rng, { o = { 0, 0, zc }, x = { 1, 0, 0 }, y = { 0, 0, 1 }, z = { 0, -1, 0 } },
            Rc * 0.3, Rc * 0.3, 8, R * 0.025, true)
        -- Beacons round the ring's edge.
        for k = 1, 8 do
            local ab = (k - 0.5) / 8 * math.pi * 2
            light(builder, math.cos(ab) * R * 1.004, math.sin(ab) * R * 1.004, 0, t * 0.06,
                k % 2 == 0 and Light.Red or Light.Amber)
        end
        top = zc
    end
    return {
        crown = { kind = "point", o = { 0, 0, top }, z = { 0, 0, 1 }, y = { 0, 1, 0 } },
        keel = { kind = "point", o = { 0, 0, -t * (isRough(ctx) and 0.9 or 0.7) }, z = { 0, 0, -1 }, y = { 0, 1, 0 } },
        rim = { kind = "ring", o = { 0, 0, 0 }, z = { 0, 0, 1 }, radius = R * 0.9 },
    }
end)

-- A flight deck's boom: a long needle spar out from its hub on its own heading (`pitch` lifts or dips it,
-- `yaw` swings it aside), modules along it, and at its tip a hangar to fly into (`tip` "hangar"), a landing
-- ring (smooth: a thin flat ring round the tip with stepped lips; rough: a pad) or a sensor array ("array").
-- A hangar is open at its far end and parallel-sided, so a ship fits to its back: lit inside, its back wall
-- glowing, its mouth a port framed (rough: hazard stripes), its way in kept clear (`reserve`). Smooth: the
-- modules run in trains of chamfered slabs joined at nodes, windowed along their sides and plated on top,
-- the spar bare between the trains; a `heavy` boom has two spars braced across and its modules two
-- abreast. Rough: a lattice with a pipe run, boxy modules bolted on round it, a box collar.
HullGrammar:register("boom", function(ctx, s)
    local builder, form, u, m, rng = ctx.builder, ctx.form, ctx.unit, ctx.mouth, ctx.rng
    local rough = isRough(ctx)
    local L, w = s.length * u, s.width * u
    local tip, heavy = s.tip or "hangar", s.heavy
    if rough and tip == "ring" then tip = "pad" end
    local n = s.modules or 3
    local ch = CHAMFER[form] or 0.12
    local X, Y, Z = { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }
    local function at(x, y, z) return { o = { x, y, z }, x = X, y = Y, z = Z } end
    -- Its own heading: lifted or dipped (`pitch`) and swung aside (`yaw`) off its site's line.
    local p, yaw = s.pitch or 0, s.yaw or 0
    local dir = { math.sin(yaw) * math.cos(p), math.sin(p), math.cos(yaw) * math.cos(p) }
    builder:framed(HullDetail.frame({ 0, 0, 0 }, dir, Y), function()
        if rough then
            StationKit:lattice(ctx, { 0, 0, -w * 4 }, { 0, 0, L }, w * 1.1, w * 0.12)
            builder:tagged(Tag.Body, function() StationKit:box(builder, 0, 0, w * 2, w * 2, w * 2, w * 5) end)
            -- Boxes bolted on all round, a heavy boom's in a dense block of them; a pipe run along one side.
            sweep(builder, { { w * 1.5, w * 1.2, 0 }, { w * 1.5, w * 1.2, L * 0.95 } }, w * 0.22, 6)
            local from, to = heavy and 0.2 or 0.28, heavy and 0.8 or 0.88
            for k = 1, n do
                local z = L * (from + (to - from) * (k - 1) / math.max(n - 1, 1))
                local hl = L * (heavy and 0.045 or rng:getUniformRange(0.03, 0.06))
                for _, q in ipairs(heavy and { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } or { k % 2 == 0 and { 1, 0 }
                    or { 0, rng:getUniform() < 0.5 and 1 or -1 } }) do
                    local sz = w * rng:getUniformRange(1.3, 2.0)
                    local c = { q[1] * (w * 1.2 + sz), q[2] * (w * 1.2 + sz), z }
                    HullDetail.module(builder, rng, at(c[1], c[2], c[3]), q[1] ~= 0 and sz or w * 1.6,
                        q[2] ~= 0 and sz or w * 1.6, hl, w * 0.15, rng:getUniform() < 0.5 and Tag.Body or Tag.Hull)
                    if rng:getUniform() < 0.35 then
                        local o = { q[1], q[2], 0 }
                        hazard(builder, { c[1] + o[1] * sz * 1.01, c[2] + o[2] * sz * 1.01, c[3] }, o, { 0, 0, 1 },
                            hl * 1.6, w * 0.6)
                    end
                    light(builder, c[1] + q[1] * sz * 1.05, c[2] + q[2] * sz * 1.05, c[3] + hl * 0.8, w * 0.15,
                        Light.Work)
                end
            end
        else
            -- The spar: a needle (a heavy boom two, braced across), a node at its root.
            local sp = w * 0.55
            local spars = heavy and { -w * 1.9, w * 1.9 } or { 0 }
            for _, x in ipairs(spars) do Shape.spar(ctx, at(x, 0, L / 2), sp, L / 2) end
            if heavy then
                for k = 1, 6 do HullDetail.slab(builder, at(0, 0, L * k / 7), w * 1.9, sp * 0.5, sp * 0.5, sp * 0.2) end
            end
            Shape.joint(ctx, at(0, 0, w * 2.5), w * (heavy and 6.5 or 4.2), w * 0.5)
            -- Modules in trains joined at nodes (Organic: pods grown one into the next), the spar bare between
            -- the trains, windowed along their sides. A heavy boom's run two abreast.
            local trains = n >= 4 and { { 0.16, math.ceil(n / 2) }, { 0.56, n - math.ceil(n / 2) } }
                or { { 0.3, n } }
            -- Clear of a landing ring round the tip.
            local stop = tip == "ring" and L - (s.ring or 0.08) * u * 1.25 or L * 0.9
            for _, tr in ipairs(trains) do
                local z = L * tr[1]
                local grown = form == "organic"
                local ns = w * (heavy and 5.6 or 3.4)
                local hx = w * (heavy and 2.2 or rng:getUniformRange(1.8, 2.4))
                local hy = w * (heavy and 1.9 or rng:getUniformRange(1.4, 1.9))
                local joint = function(zj)
                    if heavy and form ~= "ancient" and form ~= "industrial" then
                        Shape.joint(ctx, at(0, 0, zj), ns * 1.4, w * 0.4)
                    elseif heavy then
                        HullDetail.slab(builder, at(0, 0, zj), hx * 2.3, hy * 1.15, ns / 2, w * 0.4)
                        HullDetail.greebles(builder, rng, { o = { 0, hy * 1.15, zj }, x = X, y = Y, z = Z }, hx * 2,
                            ns * 0.4, 5, w * 1.4, true)
                    else
                        Shape.joint(ctx, at(0, 0, zj), ns, w * 0.4)
                    end
                end
                joint(z)
                z = z + ns / 2
                local gap = grown and -ns * 0.6 or ns
                for _ = 1, tr[2] do
                    local lm = L * (grown and rng:getUniformRange(0.1, 0.16) or
                        heavy and 0.075 or rng:getUniformRange(0.06, 0.1))
                    if z + lm * 2 + gap > stop then break end
                    local xs = heavy and { -(hx + w * 0.25), hx + w * 0.25 } or { 0 }
                    for _, x in ipairs(xs) do
                        Shape.module(ctx, at(x, 0, z + lm), hx, hy, lm, math.min(hx, hy) * ch)
                    end
                    z = z + lm * 2
                    if not grown then joint(z + ns / 2) end
                    z = z + gap
                end
            end
            -- Running lights along the spar, a beacon every few.
            for k = 1, 11 do light(builder, 0, sp * 1.05, L * k / 12, w * 0.1, StationKit:lightPattern(k, 4)) end
        end
        -- The tip.
        if tip == "hangar" then
            local hw, hh, d = m.w / 2 * 1.15, m.h / 2 * 1.15, m.d * 1.1
            local wall = m.h * 0.2
            local z0, z1 = L, L + wall + d
            local c = wall * (rough and 0.15 or 0.5)
            builder:tagged(Tag.Body, function()
                HullDetail.slab(builder, at(0, 0, z0 + wall / 2), hw + wall, hh + wall, wall / 2, c)
                for _, sd in ipairs({ -1, 1 }) do
                    HullDetail.slab(builder, at(0, sd * (hh + wall / 2), (z0 + wall + z1) / 2), hw + wall, wall / 2,
                        (z1 - z0 - wall) / 2, c)
                    HullDetail.slab(builder, at(sd * (hw + wall / 2), 0, (z0 + wall + z1) / 2), wall / 2, hh,
                        (z1 - z0 - wall) / 2, c * 0.5)
                end
            end)
            HullDetail.plates(builder, rng, at(0, hh + wall, (z0 + z1) / 2), hw + wall * 0.6, (z1 - z0) / 2 * 0.95,
                wall * 0.12)
            if not rough then
                -- A service block from the spar to the hangar's back, windowed, machinery on its roof.
                local sb = d * 0.45
                builder:tagged(Tag.Body, function()
                    HullDetail.slab(builder, at(0, 0, z0 - sb / 2), (hw + wall) * 0.6, (hh + wall) * 0.7, sb / 2,
                        (hw + wall) * 0.6 * ch)
                end)
                HullDetail.greebles(builder, rng, at(0, (hh + wall) * 0.7, z0 - sb / 2), (hw + wall) * 0.5, sb * 0.4,
                    5, wall * 1.2, true)
            end
            -- Lit inside: work lights down its ceiling, its back wall glowing.
            for j = 1, 5 do
                for _, x in ipairs({ -0.6, 0, 0.6 }) do
                    light(builder, hw * x, hh * 0.97, z0 + wall + d * (j - 0.5) / 5, wall * 0.08, Light.Work)
                end
            end
            builder:tagged(Tag.Light + Light.Steady, function()
                StationKit:orientedBox(builder, { 0, 0, z0 + wall * 1.01 }, X, Y, Z, hw * 0.8, hh * 0.7, wall * 0.02)
            end)
            -- Its mouth's frame.
            local f = wall * 0.4
            builder:tagged(HullBuilder.grimed(0.5), function()
                for _, sd in ipairs({ -1, 1 }) do
                    HullDetail.slab(builder, at(0, sd * (hh + wall - f), z1 + f), hw + wall * 1.1, f, f, f * 0.3)
                    HullDetail.slab(builder, at(sd * (hw + wall - f), 0, z1 + f), f, hh + wall, f, f * 0.3)
                end
            end)
            if rough then
                hazard(builder, { 0, hh + wall, z1 + f }, Y, X, (hw + wall) * 2, f * 1.5)
            end
            for _, sd in ipairs({ -1, 1 }) do
                for j = -2, 2 do
                    light(builder, sd * (hw + wall * 1.12), hh * j / 2.5, z1 + f * 2, wall * 0.1, Light.Green)
                end
            end
            local port = builder:port(0, 0, z1, 0, 0, 1)
            port.hw, port.hh = hw, hh
            local run = d * 3
            ctx:reserve({ o = { 0, 0, z0 + wall + (z1 - z0 - wall + run) / 2 }, x = X, y = Y, z = Z,
                hx = hw * 0.95, hy = hh * 0.95, hz = (z1 - z0 - wall + run) / 2 })
        elseif tip == "ring" then
            -- A landing ring lying flat in the hub's plane round the boom's tip: a thin band with stepped lips,
            -- windowed round its edges, held by spokes from the tip's joint, green guides round its inner lip.
            local rr = (s.ring or 0.08) * u
            local tr, th = rr * 0.12, rr * 0.022
            local ringIn, ringOut = rr - tr, rr + tr
            local c = L
            local flat = { o = { 0, 0, c }, x = Z, y = X, z = Y }
            Shape.joint(ctx, at(0, 0, c), w * 3.2, w * 0.4)
            builder:tagged(Tag.Body, function()
                HullDetail.annulus(builder, flat, {
                    { ringIn, th * 1.5 }, { ringIn + tr * 0.14, th * 1.5 }, { ringIn + tr * 0.2, th },
                    { ringOut - tr * 0.2, th }, { ringOut - tr * 0.14, th * 1.3 }, { ringOut, th * 1.3 },
                    { ringOut, -th * 1.3 }, { ringOut - tr * 0.14, -th * 1.3 }, { ringOut - tr * 0.2, -th },
                    { ringIn + tr * 0.2, -th }, { ringIn + tr * 0.14, -th * 1.5 }, { ringIn, -th * 1.5 },
                }, form == "crystalline" and 12 or form == "ancient" and 8 or 64)
            end)
            -- Spokes from the joint out to the band, clear of the spar coming in.
            for k = 0, 3 do
                local a = math.pi / 4 + k * math.pi / 2
                local d = { math.sin(a), 0, math.cos(a) }
                local mid = (w * 1.6 + ringIn) / 2
                Shape.spar(ctx, { o = { d[1] * mid, 0, c + d[3] * mid }, x = { d[3], 0, -d[1] }, y = Y, z = d },
                    th * 0.9, (ringIn - w * 1.6) / 2 + tr * 0.1)
            end
            builder:framed(flat, function()
                for i = 1, 16 do
                    local a = (i - 0.5) / 16 * math.pi * 2
                    for _, sd in ipairs({ -1, 1 }) do
                        light(builder, math.cos(a) * (ringIn + tr * 0.07), math.sin(a) * (ringIn + tr * 0.07),
                            th * 1.55 * sd, th * 0.4, Light.Green)
                    end
                end
            end)
        elseif tip == "pad" then
            local pr = (s.ring or 0.12) * u * 0.8
            local c = L + pr * 0.9
            builder:framed({ o = { 0, 0, c }, x = X, y = { 0, 0, -1 }, z = Y }, function()
                builder:tagged(Tag.Body, function()
                    lathe(builder, { { -w * 0.8, pr }, { w * 0.8, pr } }, 8, math.pi / 8)
                end)
            end)
            for j = 1, 8 do
                local b = (j - 0.5) / 8 * math.pi * 2
                light(builder, math.cos(b) * pr * 0.85, w * 0.85, c + math.sin(b) * pr * 0.85, w * 0.25, Light.Green)
            end
            hazard(builder, { 0, w * 0.82, c - pr * 0.75 }, Y, X, pr * 0.9, pr * 0.08)
        else
            -- A sensor array: a node, a dish facing out along the boom, antennas.
            local ns = w * 4
            HullDetail.node(builder, rng, at(0, 0, L), ns, w * 0.4)
            local dr = w * 5
            local zd = L + ns * 0.5
            lathe(builder, { { zd, dr * 0.12 }, { zd + dr * 0.35, dr }, { zd + dr * 0.38, dr } },
                form == "crystalline" and 12 or 24)
            for k = 1, 3 do
                local a = k / 3 * math.pi * 2
                sweep(builder, { { math.cos(a) * ns * 0.3, math.sin(a) * ns * 0.3, L }, { math.cos(a) * ns * 0.3,
                    math.sin(a) * ns * 0.3 + ns * (1 + k * 0.4), L } }, w * 0.05, 4)
            end
            light(builder, 0, 0, L + ns * 0.5 + dr * 0.4, w * 0.25, Light.Red)
        end
    end)
end)

return HullGrammar
