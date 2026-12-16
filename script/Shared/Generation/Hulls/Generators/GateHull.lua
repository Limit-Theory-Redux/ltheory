-- A jump gate, built as the ships and stations of its style are (ai/inter-system-travel.md, section
-- 2.6): a massive ring round the mouth a ship flies through, emitters in housings round the mouth's
-- inner edge and a lit field rim inside them, a control station on the ring, machinery behind it
-- (capacitor banks, conduits and radiator arrays), and beacons out in front: pairs of arcs curving
-- round the approach on either side, outside the way through, lit at their ends and middle (the
-- approach's holographic guide, GateGuideSystem, runs through them). Each style builds these of its own shapes, so a faction's gates read as one
-- with its ships and stations:
--   industrial  a box truss of chords and cross bracing round an octagon, clad on its outside, drums with
--               flanges at its joints and a coolant line round it; a stacked control block with a dish and
--               a docking arm; beacon arcs of twin lattice rails, braced, with a collar at the middle;
--   crystalline a ring of diamond segments with a second, offset crown behind it and shards at its
--               joints, blades of light round the mouth, a shard for its hub, beacon arcs of crystal chains;
--   organic     a grown, lobed torus banded with ribs, budding pods and trailing roots, glowing pores,
--               a pod on a stalk, curved stalks along the approach;
--   ancient     a massive square arch stepped back in two frames, carved on its face, towers with caps at
--               its corners and buttresses behind them, beacon arcs of stone blocks with an inlay.
--
-- Its axis is z: the front (-z, the engine's forward) faces the system; a ship leaving flies through the
-- mouth toward +z, one arriving comes out of it toward -z. Nothing of it is nearer the axis than the
-- mouth's radius but the emitters' tips. `size` (1..3) scales the mouth against the rest (a trunk
-- route's gate takes capitals); `state` changes the same design: "building" leaves part of the ring
-- open in scaffolding, "damaged" breaks a few segments, "derelict" more and dark, "closed" shutters the
-- mouth.
--
-- The generator marks the mouth as the hull's first port (its centre, and the axis out of the front)
-- and the rim of the mouth as the second (the mouth's radius is their distance), then the queue's
-- slots along the approach. Emitters, the field rim and beacon lights are tagged `Engine`, so they
-- glow; the control station, the joints and the towers are tagged `Body`, so they have windows.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")

---@class GateHull
---@overload fun(self: GateHull): GateHull class internal
---@overload fun(): GateHull class external
local GateHull = Class("GateHull", function(self)
    self.id = "gate"
end)

-- What each style builds its gate of: the ring's segments and section, the hub, the beacons.
local STYLES = {
    industrial = { segments = 8, ring = "truss", hub = "block", pylon = "lattice" },
    crystalline = { segments = 12, ring = "crystal", hub = "shard", pylon = "crystal" },
    organic = { segments = 0, ring = "grown", hub = "pod", pylon = "stalk" },
    ancient = { segments = 4, ring = "arch", hub = "tower", pylon = "monolith" },
}

-- The mouth's radius by size, and the ring's thickness against it.
local MOUTH = { 10, 14, 20 }
local RING_SHARE = 0.16
-- How far out from the axis the beacons stand, in mouth radii: clear of the way through.
local BEACON_OUT = 1.3

---A point at angle `a` round the axis, `r` out, at `z`.
local function at(a, r, z)
    return { math.cos(a) * r, math.sin(a) * r, z }
end

---The point a share `s` of the way from `p` to `q`.
local function lerp(p, q, s)
    return { p[1] + (q[1] - p[1]) * s, p[2] + (q[2] - p[2]) * s, p[3] + (q[3] - p[3]) * s }
end

---A thin round tube from `a` to `b`: a pipe, a cable, a strut.
local function pipe(b, p, q, r, sides)
    HullForms.sweep(b, { p, lerp(p, q, 0.5), q }, r, sides or 6)
end

---A pointed crystal from `p` to `q`, `r` across at a third of its length.
local function shard(b, p, q, r)
    HullForms.sweep(b, { p, lerp(p, q, 0.3), lerp(p, q, 0.75), q }, { r * 0.5, r, r * 0.55, r * 0.02 }, 5)
end

---A small glowing bead at `p`: a light.
local function bead(b, p, r)
    b:tagged(b.Tag.Engine, function()
        HullForms.beam(b, { p[1], p[2], p[3] - r }, { p[1], p[2], p[3] + r }, r, r)
    end)
end

---Which of `count` ring segments the state breaks: a set of indices.
local function broken(rng, count, state)
    local gone = {}
    if count <= 0 then return gone end
    local n = 0
    if state == "building" then
        -- A run of the ring is not closed yet.
        local first, run = rng:getInt(1, count), math.max(1, math.floor(count * 0.35))
        for k = 0, run - 1 do gone[(first + k - 1) % count + 1] = true end
        return gone
    elseif state == "damaged" then
        n = math.max(1, math.floor(count / 6))
    elseif state == "derelict" then
        n = math.max(1, math.floor(count / 3))
    end
    for _ = 1, n do gone[rng:getInt(1, count)] = true end
    return gone
end

---The angle of corner `k` (1-based) of a ring of `count` segments.
local function cornerAngle(k, count)
    return (k - 0.5) / count * math.pi * 2
end

---Corner `k` of the ring's outline whose sides lie `r` from the axis (a polygon's corners lie farther
---out than its sides; an arch's outline is a square), at `z`.
local function corner(ctx, k, r, z)
    return at(cornerAngle(k, ctx.count), r / math.cos(math.pi / ctx.count), z)
end

---Scaffolding where the ring is still open: a light lattice between two corners.
local function scaffold(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local q = k % ctx.count + 1
    local rails = {}
    for _, rz in ipairs({ { R + t * 0.4, -t * 0.5 }, { R + t * 1.6, -t * 0.5 }, { R + t * 0.4, t * 0.5 }, { R + t * 1.6, t * 0.5 } }) do
        local p0, p1 = corner(ctx, k, rz[1], rz[2]), corner(ctx, q, rz[1], rz[2])
        HullForms.beam(b, p0, p1, t * 0.05, t * 0.05)
        rails[#rails + 1] = { p0, p1 }
    end
    for j = 0, 4 do
        local s = j / 4
        HullForms.beam(b, lerp(rails[1][1], rails[1][2], s), lerp(rails[2][1], rails[2][2], s), t * 0.04, t * 0.04)
        HullForms.beam(b, lerp(rails[3][1], rails[3][2], s), lerp(rails[4][1], rails[4][2], s), t * 0.04, t * 0.04)
        HullForms.beam(b, lerp(rails[1][1], rails[1][2], s), lerp(rails[3][1], rails[3][2], s), t * 0.04, t * 0.04)
    end
end

---An industrial segment: a box truss of four chords, braced across each face, clad on its outside,
---with a coolant line along its back.
local function trussSegment(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local q = k % ctx.count + 1
    local rIn, rOut, zF, zB = R + t * 0.3, R + t * 1.7, -t * 0.7, t * 0.7
    local function P(s, r, z) return lerp(corner(ctx, k, r, z), corner(ctx, q, r, z), s) end
    for _, rz in ipairs({ { rIn, zF }, { rOut, zF }, { rIn, zB }, { rOut, zB } }) do
        HullForms.beam(b, P(0, rz[1], rz[2]), P(1, rz[1], rz[2]), t * 0.14, t * 0.14)
    end
    local bays = 4
    for j = 0, bays - 1 do
        local s0, s1 = j / bays, (j + 1) / bays
        if j % 2 == 1 then s0, s1 = s1, s0 end
        -- Diagonals across the front, the back, the inside and the outside.
        HullForms.beam(b, P(s0, rIn, zF), P(s1, rOut, zF), t * 0.06, t * 0.06)
        HullForms.beam(b, P(s0, rIn, zB), P(s1, rOut, zB), t * 0.06, t * 0.06)
        HullForms.beam(b, P(s0, rIn, zF), P(s1, rIn, zB), t * 0.06, t * 0.06)
        -- Posts between the chords.
        local s = j / bays
        HullForms.beam(b, P(s, rIn, zF), P(s, rOut, zF), t * 0.07, t * 0.07)
        HullForms.beam(b, P(s, rIn, zB), P(s, rOut, zB), t * 0.07, t * 0.07)
    end
    -- Cladding on the outside: plates between the posts, a hand's breadth proud of the chords.
    for j = 0, bays - 1 do
        local s0, s1 = (j + 0.08) / bays, (j + 0.92) / bays
        HullForms.beam(b, P(s0, rOut + t * 0.2, 0), P(s1, rOut + t * 0.2, 0), t * 0.06, t * 0.82)
    end
    -- The coolant line behind the truss, on stand-offs.
    local l0, l1 = P(0.04, R + t * 1.2, t * 1.15), P(0.96, R + t * 1.2, t * 1.15)
    pipe(b, l0, l1, t * 0.13, 8)
    for _, s in ipairs({ 0.3, 0.7 }) do
        HullForms.beam(b, P(s, R + t * 1.2, zB), P(s, R + t * 1.2, t * 1.15), t * 0.05, t * 0.05)
    end
end

---An industrial joint: a drum through the truss, flanged, capped at both ends.
local function trussJoint(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local c = corner(ctx, k, R + t, 0)
    b:tagged(b.Tag.Body, function()
        HullForms.drum(b, "industrial", -t * 1.15, t * 1.15, t * 0.78, t * 0.78, c[1], c[2])
        HullForms.drum(b, "industrial", -t * 0.18, t * 0.18, t * 1.0, t * 1.0, c[1], c[2])
    end)
    HullForms.drum(b, "industrial", -t * 1.45, -t * 1.1, t * 0.45, t * 0.45, c[1], c[2])
    HullForms.drum(b, "industrial", t * 1.1, t * 1.45, t * 0.45, t * 0.45, c[1], c[2])
end

---A crystalline segment: a diamond between two corners, and a thinner one of the crown behind it,
---turned half a segment.
local function crystalSegment(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local q = k % ctx.count + 1
    local p, r = corner(ctx, k, R + t, 0), corner(ctx, q, R + t, 0)
    HullForms.sweep(b, { p, lerp(p, r, 0.5), r }, { t * 0.25, t * 1.1, t * 0.25 }, 6)
    local a0 = (k - 0.5 + 0.5) / ctx.count * math.pi * 2
    local a1 = (k + 0.5 + 0.5) / ctx.count * math.pi * 2
    local c0, c1 = at(a0, R + t * 1.55, t * 1.0), at(a1, R + t * 1.55, t * 1.0)
    HullForms.sweep(b, { c0, lerp(c0, c1, 0.5), c1 }, { t * 0.12, t * 0.6, t * 0.12 }, 6)
end

---A crystalline joint: shards growing out of it, fanned.
local function crystalJoint(ctx, k)
    local b, R, t, rng = ctx.builder, ctx.R, ctx.t, ctx.rng
    local a = cornerAngle(k, ctx.count)
    for i = 1, rng:getInt(1, 3) do
        local spread = rng:getUniformRange(-0.07, 0.07)
        local len = t * rng:getUniformRange(1.6, 3.0)
        local z = rng:getUniformRange(-0.6, 0.9) * t
        shard(b, at(a, R + t * 1.3, z * 0.3), at(a + spread, R + t * 1.3 + len, z), t * rng:getUniformRange(0.22, 0.34))
        if i == 1 and ctx.lit then bead(b, at(a + spread, R + t * 1.3 + len, z), t * 0.07) end
    end
end

---An arch's side: a massive block, a stepped frame behind it, its face carved in ribs and banded.
local function archSegment(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local q = k % ctx.count + 1
    local p, r = corner(ctx, k, R + t, 0), corner(ctx, q, R + t, 0)
    HullForms.beam(b, p, r, t * 0.9, t * 1.2)
    -- The second frame, stepped back and out.
    HullForms.beam(b, corner(ctx, k, R + t * 1.55, t * 1.55), corner(ctx, q, R + t * 1.55, t * 1.55), t * 0.75, t * 0.55)
    b:tagged(b.Tag.Inlay, function()
        HullForms.beam(b, corner(ctx, k, R + t, -t * 1.25), corner(ctx, q, R + t, -t * 1.25), t * 0.92, t * 0.08)
    end)
    -- Carved ribs across its face, between the corner towers.
    local n = 7
    for j = 1, n do
        local s = 0.12 + 0.76 * (j - 0.5) / n
        local i0 = lerp(corner(ctx, k, R + t * 0.3, -t * 1.32), corner(ctx, q, R + t * 0.3, -t * 1.32), s)
        local i1 = lerp(corner(ctx, k, R + t * 1.7, -t * 1.32), corner(ctx, q, R + t * 1.7, -t * 1.32), s)
        HullForms.beam(b, i0, i1, t * 0.06, t * 0.06)
    end
end

---An arch's corner: a tower through it, capped front and back, a buttress behind it.
local function archJoint(ctx, k)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local c = corner(ctx, k, R + t, 0)
    b:tagged(b.Tag.Body, function()
        HullForms.drum(b, "ancient", -t * 1.6, t * 1.6, t * 1.3, t * 1.3, c[1], c[2])
    end)
    HullForms.drum(b, "ancient", -t * 2.2, -t * 1.55, t * 0.95, t * 0.95, c[1], c[2])
    HullForms.drum(b, "ancient", t * 1.55, t * 2.4, t * 1.05, t * 1.05, c[1], c[2])
    local out = corner(ctx, k, R + t * 2.6, t * 4.2)
    HullForms.beam(b, corner(ctx, k, R + t * 1.4, t * 1.6), out, t * 0.45, t * 0.45)
    HullForms.drum(b, "ancient", out[3] - t * 0.5, out[3] + t * 0.5, t * 0.7, t * 0.7, out[1], out[2])
end

---The grown ring's swell at angle `phi` (as `HullForms.ring` lumps it): its radius and section scale.
local function grownAt(R, t, phi)
    return (R + t) * (1 + 0.04 * math.sin(5 * phi)), 1 + 0.35 * math.sin(7 * phi + 1.3) ^ 2
end

---The grown ring's details: ribs banding it, pods budding from its outside, pores glowing on its
---inside, roots trailing behind. `gone` marks the arcs (of `arcs`) that are not there.
local function grownDetails(ctx, arcs, gone)
    local b, R, t, rng = ctx.builder, ctx.R, ctx.t, ctx.rng
    local function present(phi)
        local k = math.floor(phi / (math.pi * 2) * arcs) % arcs + 1
        return not gone[k]
    end
    for i = 0, 23 do
        local phi = (i + 0.5) / 24 * math.pi * 2
        if present(phi) then
            local rr, swell = grownAt(R, t, phi)
            local d = { math.cos(phi), math.sin(phi) }
            local loop = {}
            for j = 0, 12 do
                local th = j / 12 * math.pi * 2
                local rad = rr + math.cos(th) * t * swell * 1.06
                loop[#loop + 1] = { d[1] * rad, d[2] * rad, math.sin(th) * t * 1.3 * swell * 1.06 }
            end
            HullForms.sweep(b, loop, t * 0.09, 5)
        end
    end
    for _ = 1, 6 do
        local phi = rng:getUniform() * math.pi * 2
        if present(phi) then
            local rr, swell = grownAt(R, t, phi)
            local base = at(phi, rr + t * swell * 0.7, rng:getUniformRange(-0.4, 0.4) * t)
            local tip = at(phi + rng:getUniformRange(-0.05, 0.05), rr + t * swell * 0.7 + t * rng:getUniformRange(1.0, 1.8), base[3] + t * 0.4)
            HullForms.sweep(b, { base, lerp(base, tip, 0.35), lerp(base, tip, 0.75), tip }, { t * 0.45, t * 0.7, t * 0.5, t * 0.05 }, 8)
            if ctx.lit then bead(b, tip, t * 0.1) end
        end
    end
    for i = 1, 7 do
        local phi = (i + rng:getUniform() * 0.6) / 7 * math.pi * 2
        if present(phi) then
            local rr = grownAt(R, t, phi)
            local root = HullForms.path(at(phi, rr, t * 0.8), at(phi + rng:getUniformRange(-0.3, 0.3), rr + t * rng:getUniformRange(1, 3), R * rng:getUniformRange(0.6, 1.0)), 6,
                { 0, 0, -t * 1.5 })
            local radii = {}
            for j = 1, #root do radii[j] = t * 0.4 * (1 - (j - 1) / #root) + t * 0.03 end
            HullForms.sweep(b, root, radii, 6)
        end
    end
end

---The ring: segments round the mouth (or a whole torus), at z = 0, mouth radius `R`.
local function buildRing(ctx)
    local b, rng, R, t, style = ctx.builder, ctx.rng, ctx.R, ctx.t, ctx.style
    if style.ring == "grown" then
        local arcs = 16
        -- A grown ring is one torus; a broken one is never grown whole.
        if ctx.state == "building" or ctx.state == "derelict" then
            local gone = broken(rng, arcs, ctx.state)
            for k = 1, arcs do
                if not gone[k] then
                    local a0, a1 = (k - 1) / arcs * math.pi * 2, k / arcs * math.pi * 2
                    local pts = {}
                    for j = 0, 4 do
                        local a = a0 + (a1 - a0) * j / 4
                        local rr = R + t * (1 + 0.05 * math.sin(5 * a))
                        pts[#pts + 1] = { math.cos(a) * rr, math.sin(a) * rr, 0.15 * t * math.sin(7 * a) }
                    end
                    HullForms.sweep(b, pts, t * (0.9 + 0.3 * rng:getUniform()), 12)
                end
            end
            grownDetails(ctx, arcs, gone)
        else
            b:tagged(b.Tag.Body, function() HullForms.ring(b, 0, R + t, t, t * 1.3, 16, true, 1) end)
            grownDetails(ctx, arcs, {})
        end
        return
    end
    local gone = broken(rng, ctx.count, ctx.state)
    ctx.gone = gone
    for k = 1, ctx.count do
        if not gone[k] then
            if style.ring == "truss" then
                trussSegment(ctx, k)
            elseif style.ring == "crystal" then
                crystalSegment(ctx, k)
            else
                archSegment(ctx, k)
            end
        elseif ctx.state == "building" then
            scaffold(ctx, k)
        end
        -- The joints: every corner keeps its own, whole or broken on either side.
        if style.ring == "truss" then
            trussJoint(ctx, k)
        elseif style.ring == "crystal" then
            crystalJoint(ctx, k)
        else
            archJoint(ctx, k)
        end
    end
end

---Whether a point at angle `a` round the axis lies on a segment that is there (segment `k` is centred
---on `k` segments' angle).
local function onRing(ctx, a)
    if not ctx.gone or ctx.count <= 0 then return true end
    local k = math.floor(a / (math.pi * 2) * ctx.count + 0.5) % ctx.count
    return not ctx.gone[k == 0 and ctx.count or k]
end

---How far from the axis, at angle `a`, the ring's outline lies whose sides are `r` from it: farther
---toward a polygon's corners (an arch's outline is a square); `r` round a grown ring.
local function innerAt(ctx, a, r)
    if ctx.count > 0 then
        local seg = math.pi * 2 / ctx.count
        local off = ((a + seg / 2) % seg) - seg / 2
        return r / math.cos(off)
    end
    return r
end

---Emitters round the mouth's inner edge, in housings, their tips glowing; and the field rim, a lit
---line round the mouth just outside the way through, on a working gate.
local function buildEmitters(ctx)
    local b, R, t, style = ctx.builder, ctx.R, ctx.t, ctx.style
    if ctx.state == "derelict" then return end
    local rows, n
    if style.ring == "truss" then
        rows, n = { -t * 0.45, t * 0.45 }, ctx.count * 3
    elseif style.ring == "crystal" then
        rows, n = { 0 }, ctx.count * 2
    elseif style.ring == "grown" then
        rows, n = { -t * 0.55, t * 0.55 }, 18
    else
        rows, n = { -t * 0.6, t * 0.6 }, 16
    end
    for _, z in ipairs(rows) do
        for k = 0, n - 1 do
            local a = (k + 0.5) / n * math.pi * 2
            if onRing(ctx, a) then
                local face = innerAt(ctx, a, R + t * 0.3)
                if style.ring == "crystal" then
                    b:tagged(b.Tag.Engine, function()
                        HullForms.sweep(b, { at(a, R + t * 0.6, z), at(a, R + t * 0.1, z), at(a, R - t * 0.2, z) },
                            { t * 0.14, t * 0.09, t * 0.01 }, 4)
                    end)
                elseif style.ring == "grown" then
                    bead(b, at(a, R + t * 0.05, z), t * 0.12)
                else
                    -- A housing on the ring's inner face, its lens toward the axis.
                    b:tagged(b.Tag.Body, function()
                        HullForms.beam(b, at(a, face + t * 0.25, z), at(a, face - t * 0.04, z), t * 0.22, t * 0.2)
                    end)
                    b:tagged(b.Tag.Engine, function()
                        HullForms.beam(b, at(a, face - t * 0.02, z), at(a, face - t * 0.3, z), t * 0.11, t * 0.11)
                    end)
                end
            end
        end
    end
    -- The field rim, whole only round a whole ring.
    if ctx.state == "active" or ctx.state == "closed" then
        b:tagged(b.Tag.Engine, function()
            if style.ring == "arch" then
                HullForms.ring(b, 0, R + t * 0.04, t * 0.04, t * 0.04, 6, false, 1, true)
            else
                HullForms.ring(b, 0, R + t * 0.04, t * 0.04, t * 0.04, 6)
            end
        end)
    end
end

---The control station on top of the ring: modules, windows, a dish, masts, a docking arm.
local function buildHub(ctx)
    local b, rng, R, t, hub = ctx.builder, ctx.rng, ctx.R, ctx.t, ctx.style.hub
    local base = ctx.style.ring == "arch" and R + t * 2.1 or R + t * 1.8
    local top = base
    b:tagged(b.Tag.Body, function()
        if hub == "block" then
            HullForms.beam(b, { 0, base, -t * 1.6 }, { 0, base, t * 1.6 }, t * 1.5, t * 0.9)
            HullForms.beam(b, { -t * 0.4, base + t * 1.3, -t * 1.0 }, { -t * 0.4, base + t * 1.3, t * 0.8 }, t * 0.9, t * 0.5)
            HullForms.beam(b, { t * 0.6, base + t * 2.1, -t * 0.6 }, { t * 0.6, base + t * 2.1, t * 0.2 }, t * 0.45, t * 0.35)
            top = base + t * 2.4
        elseif hub == "shard" then
            HullForms.sweep(b, { { 0, base - t, 0 }, { 0, base + t * 1.5, 0 }, { 0, base + t * 4, 0 } }, { t * 0.9, t * 0.7, t * 0.05 }, 6)
            top = base + t * 1.5
        elseif hub == "pod" then
            HullForms.sweep(b, HullForms.path({ 0, R + t, 0 }, { 0, base + t * 1.5, -t }, 4, { t * 0.6, 0, 0 }), t * 0.35, 10)
            HullForms.tube(b, "organic", { { -t * 2.4, t * 0.2 }, { -t * 1.8, t * 1.2 }, { -t * 0.2, t * 1.4 }, { t * 0.6, t * 0.4 } }, 0, base + t * 1.5)
            top = base + t * 2.6
        else
            HullForms.drum(b, "ancient", -t * 1.2, t * 1.2, t * 1.6, t * 1.6, 0, base + t * 0.4)
            HullForms.drum(b, "ancient", -t * 0.8, t * 0.8, t * 1.1, t * 1.1, 0, base + t * 2.2)
            top = base + t * 3.0
        end
    end)
    if hub == "shard" then
        for _, side in ipairs({ -1, 1 }) do
            shard(b, { side * t * 0.5, base, 0 }, { side * t * 1.9, base + t * 2.4, t * 0.4 }, t * 0.4)
        end
    elseif hub == "pod" then
        if ctx.lit then bead(b, { 0, base + t * 1.5, -t * 2.6 }, t * 0.18) end
    else
        -- A dish turned toward the system, on a short mast.
        local dx = hub == "block" and -t * 1.2 or t * 1.4
        local foot = { dx, top - t * 0.2, t * 0.3 }
        local face = { dx, top + t * 0.9, -t * 0.7 }
        pipe(b, foot, face, t * 0.08)
        HullForms.sweep(b, { face, lerp(face, { dx, top + t * 1.15, -t * 1.05 }, 1) }, { t * 0.12, t * 0.95 }, 12)
    end
    -- Masts, their tips lit.
    for _ = 1, rng:getInt(2, 4) do
        local x = rng:getUniformRange(-t, t)
        local h = t * rng:getUniformRange(2.5, 4.5)
        HullForms.beam(b, { x, top, rng:getUniformRange(-t, t) * 0.5 }, { x, top + h, 0 }, t * 0.05, t * 0.05)
        if ctx.lit then bead(b, { x, top + h, 0 }, t * 0.08) end
    end
    -- A docking arm out toward the system, a pad at its end.
    if hub == "block" or hub == "tower" then
        local y = base + t * 0.2
        HullForms.beam(b, { 0, y, -t * 1.6 }, { 0, y, -t * 4.2 }, t * 0.28, t * 0.22)
        HullForms.beam(b, { 0, y + t * 0.2, -t * 4.2 }, { 0, y + t * 0.2, -t * 5.0 }, t * 1.0, t * 0.1)
        if ctx.lit then
            for _, side in ipairs({ -1, 1 }) do bead(b, { side * t * 0.95, y + t * 0.35, -t * 5.0 }, t * 0.07) end
        end
    end
end

---Machinery behind the ring: capacitor banks on struts, conduits back to the ring, radiator arrays.
local function buildMachinery(ctx)
    local b, rng, R, t, form = ctx.builder, ctx.rng, ctx.R, ctx.t, ctx.form
    local n = rng:getInt(3, 4)
    local turn = rng:getUniform() * math.pi * 2
    for k = 1, n do
        local a = turn + k / n * math.pi * 2
        -- Not where the hub stands.
        if math.abs(((a - math.pi / 2 + math.pi) % (math.pi * 2)) - math.pi) < 0.45 then a = a + 0.6 end
        local r = innerAt(ctx, a, R + t)
        local back = t * rng:getUniformRange(2.5, 3.5)
        local c = at(a, r, 0)
        HullForms.beam(b, { c[1], c[2], t }, { c[1], c[2], back }, t * 0.2, t * 0.2)
        if form == "organic" then
            HullForms.sweep(b, { { c[1], c[2], back - t * 0.3 }, { c[1], c[2], back + t * 0.8 }, { c[1], c[2], back + t * 2.2 }, { c[1], c[2], back + t * 2.8 } },
                { t * 0.4, t * 1.0, t * 0.8, t * 0.1 }, 10)
        else
            -- A bank of three capacitors round the strut's end.
            local tang = { -math.sin(a), math.cos(a) }
            b:tagged(b.Tag.Body, function()
                HullForms.drum(b, form, back, back + t * 2.4, t * 0.75, t * 0.75, c[1], c[2])
            end)
            for _, side in ipairs({ -1, 1 }) do
                local x, y = c[1] + tang[1] * side * t * 1.25, c[2] + tang[2] * side * t * 1.25
                HullForms.drum(b, form, back + t * 0.3, back + t * 2.0, t * 0.5, t * 0.5, x, y)
                pipe(b, { x, y, back + t * 2.0 }, { c[1] + tang[1] * side * t * 0.6, c[2] + tang[2] * side * t * 0.6, t * 0.75 }, t * 0.07)
            end
            -- A radiator array out from the bank: parallel fins on a spine.
            local out = { math.cos(a), math.sin(a) }
            local s0 = { c[1] + out[1] * t * 0.7, c[2] + out[2] * t * 0.7, back + t * 1.2 }
            local s1 = { c[1] + out[1] * t * 4.0, c[2] + out[2] * t * 4.0, back + t * 1.2 }
            HullForms.beam(b, s0, s1, t * 0.08, t * 0.08)
            for j = 0, 2 do
                local zf = back + t * (0.5 + j * 0.7)
                HullForms.beam(b, { s0[1] + out[1] * t * 0.4, s0[2] + out[2] * t * 0.4, zf },
                    { s1[1], s1[2], zf }, t * 0.03, t * 0.95)
            end
        end
    end
end

---The beacons out in front, in pairs, outside the way through, their lights lit: curved arcs round
---the approach at either side, so a pair frames the lane a ship flies. Returns the z of each pair
---(the queue's slots lie between them, on the axis).
local function buildPylons(ctx)
    local b, rng, R, t, pylon = ctx.builder, ctx.rng, ctx.R, ctx.t, ctx.style.pylon
    local count, zs = rng:getInt(2, 3), {}
    local lit = ctx.lit
    local r = R * BEACON_OUT
    local span = 0.5 -- each arc's half angle, radians
    for k = 1, count do
        local z = -R * (0.9 + 0.8 * k)
        zs[k] = z
        for _, mid in ipairs({ 0, math.pi }) do
            local a0, a1 = mid - span, mid + span
            local function A(s, rr, dz) return at(a0 + (a1 - a0) * s, rr or r, z + (dz or 0)) end
            if pylon == "lattice" then
                -- A girder arc: two curved rails, braced between, a housing at its middle.
                local inner, outer = {}, {}
                for j = 0, 12 do
                    inner[#inner + 1] = A(j / 12, r - t * 0.25)
                    outer[#outer + 1] = A(j / 12, r + t * 0.25)
                end
                HullForms.sweep(b, inner, t * 0.07, 6)
                HullForms.sweep(b, outer, t * 0.07, 6)
                for j = 0, 11 do
                    HullForms.beam(b, A(j / 12, r - t * 0.25), A((j + 1) / 12, r + t * 0.25), t * 0.03, t * 0.03)
                end
                -- A collar at its middle, round both rails.
                HullForms.beam(b, A(0.48, r - t * 0.35), A(0.52, r + t * 0.35), t * 0.2, t * 0.2)
            elseif pylon == "crystal" then
                -- A chain of crystals along the arc, apart, as if held in place.
                for j = 0, 4 do
                    local p, q = A((j + 0.1) / 5, r, 0), A((j + 0.9) / 5, r, 0)
                    HullForms.sweep(b, { p, lerp(p, q, 0.5), q }, { t * 0.04, t * 0.32, t * 0.04 }, 6)
                end
            elseif pylon == "stalk" then
                local x = math.cos(mid) * r
                local top, bottom = R * 0.5, -R * 0.5
                local side = mid == 0 and 1 or -1
                HullForms.sweep(b, HullForms.path({ x, bottom, z }, { x, top * 0.9, z }, 6, { side * t, 0, 0 }), t * 0.2, 8)
                HullForms.sweep(b, { { x, top * 0.9, z }, { x, top * 0.9 + t * 0.5, z }, { x, top * 0.9 + t * 1.1, z } }, { t * 0.3, t * 0.45, t * 0.1 }, 8)
            else
                -- An arc of dressed stone blocks, banded with inlay along its face.
                local n = 5
                for j = 0, n - 1 do
                    HullForms.beam(b, A((j + 0.04) / n), A((j + 0.96) / n), t * 0.45, t * 0.55)
                end
                b:tagged(b.Tag.Inlay, function()
                    for j = 0, n - 1 do
                        HullForms.beam(b, A((j + 0.1) / n, r, -t * 0.57), A((j + 0.9) / n, r, -t * 0.57), t * 0.2, t * 0.03)
                    end
                end)
            end
            if lit then
                if pylon == "stalk" then
                    bead(b, { math.cos(mid) * r, R * 0.45 + t * 1.2, z }, t * 0.16)
                else
                    -- Lights at both ends and the middle of the arc.
                    bead(b, A(0, r, -t * 0.2), t * 0.15)
                    bead(b, A(1, r, -t * 0.2), t * 0.15)
                    bead(b, A(0.5, r - t * 0.35, -t * 0.2), t * 0.1)
                end
            end
        end
    end
    return zs
end

---The shutters across a closed gate's mouth: petals of an iris (or blast doors, on an arch).
local function buildShutters(ctx)
    local b, R, t = ctx.builder, ctx.R, ctx.t
    local n = ctx.style.ring == "arch" and 2 or 8
    for k = 0, n - 1 do
        local a0 = k / n * math.pi * 2
        local a1 = (k + 1) / n * math.pi * 2
        local mid = (a0 + a1) / 2
        HullForms.beam(b, { 0, 0, t * 0.3 }, { math.cos(mid) * R, math.sin(mid) * R, t * 0.3 }, R * math.sin(math.pi / n), t * 0.1)
    end
end

---@param seed integer
---@param params table {form, size, state, radius, albedo, smoothAngle}
---@return table {mesh, sockets, ports, mouth, slots, generator}
function GateHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local form = params.form or "industrial"
    local size = math.max(1, math.min(3, params.size or 1))
    local state = params.state or "active"
    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.form
    local style = STYLES[form] or STYLES.industrial
    local ctx = { builder = builder, rng = rng, form = form, style = style, count = style.segments,
        R = MOUTH[size], t = MOUTH[size] * RING_SHARE, state = state, lit = state ~= "derelict" and state ~= "closed" }
    buildRing(ctx)
    buildEmitters(ctx)
    buildHub(ctx)
    buildMachinery(ctx)
    local zs = buildPylons(ctx)
    if state == "closed" then buildShutters(ctx) end

    -- The mouth (centre, the way out of the front), its rim, then the slots between the pylons.
    builder:port(0, 0, 0, 0, 0, -1)
    builder:port(ctx.R, 0, 0, 0, 0, -1)
    for _, z in ipairs(zs) do builder:port(0, 0, z, 0, 0, -1) end

    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 30)
    local ports = builder:getPorts()
    local m, rim = ports[1], ports[2]
    local radius = math.sqrt((rim.x - m.x) ^ 2 + (rim.y - m.y) ^ 2 + (rim.z - m.z) ^ 2)
    -- `radius` the clear way through (the ring's inner edge), `ring` the middle of the ring round it:
    -- what a wormhole's rim, opened in the mouth, lies on.
    local mouth = { x = m.x, y = m.y, z = m.z, radius = radius, ring = radius * (1 + RING_SHARE) }
    local slots = {}
    for k = 3, #ports do slots[#slots + 1] = { x = ports[k].x, y = ports[k].y, z = ports[k].z } end
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets)
    generator.aoReach = 0.025
    return { mesh = mesh, sockets = sockets, ports = {}, mouth = mouth, slots = slots, generator = generator }
end

return GateHull()
