-- An ancient, monumental hull: long and built of modules. A spine of chamfered blocks one behind the
-- other, each a little different in width and height, with narrower deck blocks terraced on top of
-- some (straddling the joints), pods along the flanks, often a narrow waist module between a fore and
-- an aft section; an angular prow block, broader than the
-- neck behind it, with an inlaid face; swept fins at the tail, with inlays. Its surfaces carry dense
-- detail grouped by function: vent banks, grids of housings, tank pairs, sensor towers, ribbed
-- flanks, and bare stretches between them, so the detail reads as machinery, not noise. All mirrored,
-- shaded flat with crisp edges. The seed varies every proportion within the params' ranges.
-- Inlays and the main body are tagged for the hull material (`HullBuilder.Tag`).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class AncientHull
---@overload fun(self: AncientHull): AncientHull class internal
---@overload fun(): AncientHull class external
local AncientHull = Class("AncientHull", function(self)
    self.id = "ancient"
end)

local function pick(rng, range)
    if type(range) == "number" then return range end
    return rng:getUniformRange(range[1], range[2])
end

---A chamfered rectangle's section (counter-clockwise from the top right), centred on (cx, cy).
local function section(cx, cy, w, h, c)
    local hw, hh = w / 2, h / 2
    c = math.min(c, hw * 0.9, hh * 0.9)
    return {
        { cx + hw - c, cy + hh }, { cx - hw + c, cy + hh }, { cx - hw, cy + hh - c }, { cx - hw, cy - hh + c },
        { cx - hw + c, cy - hh }, { cx + hw - c, cy - hh }, { cx + hw, cy - hh + c }, { cx + hw, cy + hh - c },
    }
end

---A block from z0 to z1 with chamfered sides and ends (`front`, `back`: how far the end faces are
---drawn in, as a share of the chamfer). Returns its full-size rings (for the hull's outline).
local function block(builder, cx, cy, z0, z1, w, h, c, front, back)
    local e = math.min(c, (z1 - z0) * 0.3)
    local inF, inB = e * (front or 1), e * (back or 1)
    local full0 = { z = z0 + inF, points = section(cx, cy, w, h, c) }
    local full1 = { z = z1 - inB, points = section(cx, cy, w, h, c) }
    builder:loft({
        { z = z0, points = section(cx, cy, w - 2 * inF, h - 2 * inF, math.max(c - inF, c * 0.3)) },
        full0, full1,
        { z = z1, points = section(cx, cy, w - 2 * inB, h - 2 * inB, math.max(c - inB, c * 0.3)) },
    })
    return full0, full1
end

---A box (centre, half sizes), and its mirror when `mirrored` and off the centre line.
local function box(builder, x, y, z, hx, hy, hz, mirrored)
    builder:panel({ x - hx, y, z, 0, hy, hz }, { x + hx, y, z, 0, hy, hz })
    if mirrored and math.abs(x) > hx then
        builder:panel({ -x - hx, y, z, 0, hy, hz }, { -x + hx, y, z, 0, hy, hz })
    end
end

---A cylinder along z (a tank, a conduit), and its mirror.
local function tank(builder, x, y, z0, z1, r)
    for _, sx in ipairs({ -1, 1 }) do
        local rings = {}
        for k, z in ipairs({ z0, z0 + r * 0.4, z1 - r * 0.4, z1 }) do
            local s = (k == 1 or k == 4) and 0.6 or 1
            local points = {}
            for i = 0, 7 do
                local a = math.pi / 2 + i / 8 * math.pi * 2
                points[#points + 1] = { sx * x + math.cos(a) * r * s, y + math.sin(a) * r * s }
            end
            rings[#rings + 1] = { z = z, points = points }
        end
        builder:loft(rings)
    end
end

-- The kinds of detail a surface carries, and how often each is picked.
local CLUSTERS = { { "vents", 3 }, { "grid", 3 }, { "tanks", 2 }, { "towers", 1 }, { "bare", 2 } }

local function pickCluster(rng)
    local total = 0
    for _, c in ipairs(CLUSTERS) do total = total + c[2] end
    local r = rng:getUniformRange(0, total)
    for _, c in ipairs(CLUSTERS) do
        r = r - c[2]
        if r <= 0 then return c[1] end
    end
    return "bare"
end

---Detail on a top surface: x within ±halfX, at height `top`, from z0 to z1. `unit` is the detail's
---size (the hull's length over a hundred or so).
local function cluster(builder, rng, kind, halfX, top, z0, z1, unit)
    local span = z1 - z0
    if kind == "vents" then
        -- A bank of low slats across the surface.
        local n = math.max(2, math.floor(span / (unit * 2.2)))
        local hx = halfX * rng:getUniformRange(0.4, 0.8)
        for k = 0, n - 1 do
            local z = z0 + (k + 0.5) / n * span
            box(builder, 0, top + unit * 0.25, z, hx, unit * 0.25, unit * 0.45)
        end
    elseif kind == "grid" then
        -- Housings in rows and columns, of a few heights.
        local cols = math.max(1, math.floor(halfX / (unit * 1.8)))
        local rows = math.max(1, math.floor(span / (unit * 2.0)))
        for i = 1, cols do
            local x = (i - 0.5) / cols * halfX
            for k = 0, rows - 1 do
                if rng:getUniform() < 0.8 then
                    local hy = unit * rng:getUniformRange(0.3, 1.1)
                    box(builder, x, top + hy, z0 + (k + 0.5) / rows * span, unit * 0.65, hy, unit * 0.75, true)
                end
            end
        end
    elseif kind == "tanks" then
        local r = math.min(halfX * 0.25, unit * rng:getUniformRange(0.8, 1.3))
        tank(builder, halfX * 0.5, top + r * 0.8, z0 + span * 0.1, z1 - span * 0.1, r)
    elseif kind == "towers" then
        -- Sensor towers: a base and a thin mast with a cap.
        for _ = 1, rng:getInt(1, 2) do
            local x = halfX * rng:getUniformRange(0, 0.6)
            local z = z0 + span * rng:getUniformRange(0.2, 0.8)
            local h = unit * rng:getUniformRange(2, 4)
            box(builder, x, top + unit * 0.4, z, unit * 0.9, unit * 0.4, unit * 0.9, true)
            box(builder, x, top + h * 0.5, z, unit * 0.15, h * 0.5, unit * 0.15, true)
            box(builder, x, top + h, z, unit * 0.5, unit * 0.12, unit * 0.3, true)
        end
    else
        -- Bare, but for a flush plate.
        box(builder, 0, top + unit * 0.05, z0 + span * 0.5, halfX * 0.6, unit * 0.05, span * 0.3)
    end
end

---@param seed integer
---@param params table {length, width, height, segments, decks (share of segments with a deck block),
---pods (share with flank pods), shoulders (share with shoulder blocks), prow {length, scale}, fins {count 2|4,
---span, chord, dihedral, sweep, thickness (share of the chord)},
---ribs (share of flanks ribbed), engines {columns, rows} (a bank of nozzles at the tail), engineLength,
---waist (chance of a narrow module between a fore and an aft section),
---parts, hardpoints, albedo, smoothAngle} (number ranges as {lo, hi})
---@return table {mesh, sockets, generator}
function AncientHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local L = pick(rng, params.length or { 12, 15 })
    local W = pick(rng, params.width or { 1.4, 1.7 })
    local H = pick(rng, params.height or { 0.8, 1.0 })
    local n = math.floor(pick(rng, params.segments or { 4, 6.99 }))
    local unit = L / 110
    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.mountForm or "ancient"

    -- The prow: an angular block, broader and taller than the neck behind it.
    local prow = params.prow or {}
    local prowLen = L * pick(rng, prow.length or { 0.12, 0.16 })
    local prowScale = pick(rng, prow.scale or { 1.0, 1.15 })
    local zNose = -L / 2
    local pw, ph = W * prowScale, H * prowScale
    local pc = math.min(pw, ph) * 0.32
    local outline = {}
    builder:tagged(builder.Tag.Body, function()
        local a, b = block(builder, 0, 0, zNose, zNose + prowLen, pw, ph, pc, 1.6, 0.6)
        outline[#outline + 1], outline[#outline + 1] = a, b
    end)
    -- Its face: an inlaid plate, and inlays down its flanks.
    builder:tagged(builder.Tag.Inlay, function()
        box(builder, 0, 0, zNose + pc * 0.05, pw * 0.22, ph * 0.22, unit * 0.3)
        box(builder, pw / 2 + unit * 0.1, ph * 0.12, zNose + prowLen * 0.6, unit * 0.12, ph * 0.07, prowLen * 0.18, true)
    end)

    -- The spine: blocks nose to tail, overlapping a little at their joints.
    local zStart, zEnd = zNose + prowLen * 0.92, L / 2
    local segLen = (zEnd - zStart) / n
    local segments = {}
    -- A waist: one module narrow and low, joining a fore section to a longer aft one.
    local waist = n >= 4 and rng:getUniform() < (params.waist or 0.5) and math.floor(n * rng:getUniformRange(0.3, 0.45)) + 1
    for i = 1, n do
        local z0 = zStart + (i - 1) * segLen - unit * 0.5
        local z1 = zStart + i * segLen + unit * 0.5
        local w = W * rng:getUniformRange(0.78, 1.0) * (i == 1 and 0.85 or 1)
        local h = H * rng:getUniformRange(0.75, 1.0)
        if i == waist then w, h = w * rng:getUniformRange(0.45, 0.6), h * rng:getUniformRange(0.55, 0.7) end
        local c = math.min(w, h) * rng:getUniformRange(0.18, 0.3)
        builder:tagged(builder.Tag.Body, function()
            local a, b = block(builder, 0, 0, z0, z1, w, h, c, 0.5, 0.5)
            outline[#outline + 1], outline[#outline + 1] = a, b
        end)
        segments[i] = { z0 = z0, z1 = z1, w = w, h = h, c = c, top = h / 2 }
    end

    -- Deck blocks on top, terraced, each straddling a joint; flank pods; ribbed flanks.
    local deckShare = pick(rng, params.decks or { 0.4, 0.7 })
    local podShare = pick(rng, params.pods or { 0.2, 0.5 })
    local ribShare = pick(rng, params.ribs or { 0.3, 0.6 })
    for i, s in ipairs(segments) do
        if i < n and rng:getUniform() < deckShare then
            local nextS = segments[i + 1]
            local dw = math.min(s.w, nextS.w) * rng:getUniformRange(0.45, 0.65)
            local dh = H * rng:getUniformRange(0.2, 0.32)
            local top = math.min(s.top, nextS.top)
            local z0 = s.z0 + (s.z1 - s.z0) * rng:getUniformRange(0.3, 0.6)
            local z1 = nextS.z0 + (nextS.z1 - nextS.z0) * rng:getUniformRange(0.3, 0.7)
            block(builder, 0, top + dh / 2 - unit * 0.3, z0, z1, dw, dh, dh * 0.35, 1, 1)
            s.deck = { halfX = dw / 2, top = top + dh - unit * 0.3, z0 = z0, z1 = z1 }
            -- A second, smaller level on some.
            if rng:getUniform() < 0.45 then
                local d2w, d2h = dw * rng:getUniformRange(0.45, 0.7), dh * rng:getUniformRange(0.5, 0.8)
                local m0 = z0 + (z1 - z0) * rng:getUniformRange(0.1, 0.35)
                local m1 = z1 - (z1 - z0) * rng:getUniformRange(0.1, 0.35)
                block(builder, 0, s.deck.top + d2h / 2 - unit * 0.3, m0, m1, d2w, d2h, d2h * 0.35, 1, 1)
                s.deck2 = { halfX = d2w / 2, top = s.deck.top + d2h - unit * 0.3, z0 = m0, z1 = m1 }
            end
        end
        if rng:getUniform() < (params.shoulders or 0.5) then
            -- Shoulder blocks: a pair along the top's edges, lower than a deck, stepping the outline.
            local sw, sh = s.w * rng:getUniformRange(0.16, 0.24), H * rng:getUniformRange(0.1, 0.18)
            local x = s.w / 2 - s.c - sw * 0.45
            local m0 = s.z0 + (s.z1 - s.z0) * rng:getUniformRange(0.05, 0.25)
            local m1 = s.z1 - (s.z1 - s.z0) * rng:getUniformRange(0.05, 0.25)
            for _, sx in ipairs({ -1, 1 }) do
                block(builder, sx * x, s.top + sh / 2 - unit * 0.3, m0, m1, sw, sh, sh * 0.4, 1, 1)
            end
            s.shoulders = { x = x, halfW = sw / 2, top = s.top + sh - unit * 0.3, z0 = m0, z1 = m1 }
        end
        if i > 1 and i < n and rng:getUniform() < podShare then
            local podW, podH = s.w * 0.22, s.h * rng:getUniformRange(0.4, 0.6)
            local x = s.w / 2 + podW * 0.35
            for _, sx in ipairs({ -1, 1 }) do
                block(builder, sx * x, -s.h * 0.15, s.z0 + segLen * 0.1, s.z1 - segLen * 0.1, podW, podH, podW * 0.3, 1.4, 1.4)
            end
        end
        if rng:getUniform() < ribShare then
            -- Ribs down the flanks: vertical strakes, evenly spaced.
            local count = math.max(2, math.floor((s.z1 - s.z0) / (unit * 3)))
            for k = 1, count do
                local z = s.z0 + (k - 0.5) / count * (s.z1 - s.z0)
                box(builder, s.w / 2 + unit * 0.15, 0, z, unit * 0.2, s.h / 2 - s.c, unit * 0.35, true)
            end
        end
    end

    -- Fins at the tail, swept back and out, with inlays along them.
    local fins = params.fins
    if fins then
        local last = segments[n]
        local count = fins.count or 2
        local span = L * pick(rng, fins.span or { 0.12, 0.2 })
        local chord = L * pick(rng, fins.chord or { 0.08, 0.12 })
        local dihedral = math.rad(pick(rng, fins.dihedral or { 25, 45 }))
        local sweep = L * pick(rng, fins.sweep or { 0.04, 0.09 })
        -- As thick as a share of its chord (a slab, not a card), at least a hull unit and a half.
        local thick = math.max(unit * 1.4, chord * pick(rng, fins.thickness or 0.08))
        local rootZ = last.z1 - chord * 0.7
        for f = 1, count do
            local up = f <= 2 and 1 or -1
            local rootX, rootY = last.w / 2 - last.c, up * last.top * 0.8
            -- The fins' root pylons.
            for _, sx in ipairs({ -1, 1 }) do
                block(builder, sx * rootX, rootY, rootZ - chord * 0.55, rootZ + chord * 0.55, unit * 5, unit * 4, unit * 1.5, 1, 1)
            end
            for _, sx in ipairs({ -1, 1 }) do
                local tipX = sx * (rootX + span * math.cos(dihedral))
                local tipY = rootY + up * span * math.sin(dihedral)
                builder:panel({ sx * rootX, rootY, rootZ, 0, thick, chord / 2 },
                    { tipX, tipY, rootZ + sweep, 0, thick * 0.6, chord * 0.3 })
                builder:tagged(builder.Tag.Inlay, function()
                    local t0, t1 = 0.25, 0.85
                    local function at(t)
                        return sx * rootX + (tipX - sx * rootX) * t, rootY + (tipY - rootY) * t, rootZ + sweep * t
                    end
                    local x0, y0, z0 = at(t0)
                    local x1, y1, z1 = at(t1)
                    builder:panel({ x0, y0 + up * thick * 0.9, z0, 0, thick * 0.3, chord * 0.32 },
                        { x1, y1 + up * thick * 0.7, z1, 0, thick * 0.25, chord * 0.2 })
                end)
            end
        end
    end

    -- The engine bank: rectangular nozzles in a grid out of the tail block, each set in a housing.
    local engines = params.engines
    if engines then
        local last = segments[n]
        local cols, rows = engines[1] or 2, engines[2] or 1
        local cellW = (last.w - 2 * last.c) / cols
        local cellH = (last.h - 2 * last.c) / rows
        local len = unit * pick(rng, params.engineLength or { 3, 5 })
        for i = 1, cols do
            for k = 1, rows do
                local x = -last.w / 2 + last.c + (i - 0.5) * cellW
                local y = -last.h / 2 + last.c + (k - 0.5) * cellH
                block(builder, x, y, last.z1 - unit, last.z1 + len, cellW * 0.9, cellH * 0.9, unit * 0.6, 0.4, 0.4)
                builder:tagged(builder.Tag.Engine, function()
                    block(builder, x, y, last.z1 + len - unit * 0.4, last.z1 + len + unit * 0.3, cellW * 0.7, cellH * 0.7,
                        unit * 0.4, 0.2, 0.2)
                end)
                builder:exhaust(x, y, last.z1 + len + unit * 0.3, math.min(cellW, cellH) * 0.35)
            end
        end
    end

    -- Engines and the like on the spine's outline.
    table.sort(outline, function(a, b) return a.z < b.z end)
    HullParts:add(builder, outline, seed, params.parts)

    -- Hardpoints: on a spine block's top (at `at` along the hull, `xFactor` of its half width), clear
    -- of its deck block; else on the fore block's top.
    local reserved = {}
    for _, descriptor in ipairs(params.hardpoints or {}) do
        local at = descriptor.at or 0.25
        local z = zNose + at * L
        local s = segments[1]
        for _, seg in ipairs(segments) do
            if z >= seg.z0 and z <= seg.z1 then s = seg end
        end
        z = math.max(s.z0 + s.c, math.min(s.z1 - s.c, z))
        local footprint = math.min(s.w * 0.12, unit * 3)
        local flat = s.w / 2 - s.c - footprint
        local x = s.w / 2 * (descriptor.xFactor or 0.55)
        if s.deck then x = math.max(x, s.deck.halfX + footprint * 1.5) end
        x = math.min(x, flat)
        HullCommon:socketPair(builder, descriptor, x, s.top, z, nil, footprint, builder.Tag.Body)
        reserved[s] = true
    end

    -- The detail clusters: on the blocks' tops (between the hardpoints on an armed block) and the
    -- decks' tops.
    for _, s in ipairs(segments) do
        local halfX = s.w / 2 - s.c
        if s.deck then halfX = math.min(halfX, s.deck.halfX * 0.6) end
        if reserved[s] then halfX = math.min(halfX, s.w * 0.15) end
        local parts = rng:getInt(2, 4)
        for k = 1, parts do
            local z0 = s.z0 + s.c + (k - 1) / parts * (s.z1 - s.z0 - 2 * s.c)
            local z1 = s.z0 + s.c + k / parts * (s.z1 - s.z0 - 2 * s.c)
            local kind = pickCluster(rng)
            if not s.deck or kind ~= "towers" then cluster(builder, rng, kind, halfX, s.top, z0, z1, unit) end
        end
        if s.deck then
            cluster(builder, rng, pickCluster(rng), s.deck.halfX * 0.8, s.deck.top, s.deck.z0 + unit, s.deck.z1 - unit, unit)
        end
        if s.deck2 then
            cluster(builder, rng, pickCluster(rng), s.deck2.halfX * 0.8, s.deck2.top, s.deck2.z0 + unit, s.deck2.z1 - unit, unit)
        end
        if s.shoulders and not reserved[s] then
            -- Housings along each shoulder.
            local sh = s.shoulders
            local count = math.max(2, math.floor((sh.z1 - sh.z0) / (unit * 2.2)))
            for k = 1, count do
                if rng:getUniform() < 0.75 then
                    local hy = unit * rng:getUniformRange(0.25, 0.8)
                    box(builder, sh.x, sh.top + hy, sh.z0 + (k - 0.5) / count * (sh.z1 - sh.z0), sh.halfW * 0.6, hy, unit * 0.7, true)
                end
            end
        end
        -- Flank housings: rows of boxes standing out of the sides, with gaps.
        if rng:getUniform() < 0.7 then
            local y = s.h * rng:getUniformRange(-0.2, 0.25)
            local count = math.max(3, math.floor((s.z1 - s.z0) / (unit * 2.4)))
            for k = 1, count do
                if rng:getUniform() < 0.7 then
                    local hx = unit * rng:getUniformRange(0.3, 0.7)
                    box(builder, s.w / 2 + hx * 0.8, y, s.z0 + (k - 0.5) / count * (s.z1 - s.z0), hx, unit * rng:getUniformRange(0.4, 1.0), unit * 0.8, true)
                end
            end
        end
    end

    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 25)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(),
        generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets) }
end

return AncientHull()
