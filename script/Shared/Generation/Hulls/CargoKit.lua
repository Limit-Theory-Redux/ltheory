-- The pieces a big working ship is built of (`FreighterHull`; doc/script/ship-generators.md): a spine
-- (box keel, open truss or lofted keel), a command block, a drive block, and the cargo sections laid
-- along it: hatch decks, container bays and the containers in them, tank rows, pipe racks, ore hoppers
-- and the ore heaped in them, process stacks, radiators, gantries, cranes, unloading booms and drill
-- heads, and running lights. The ship runs along z, its nose at -z, up is +y, as `HullBuilder` has it.
--
-- Each piece builds on its own through the context's `HullBuilder` in the context's style form and
-- returns the footprint of what it added (`StationKit.footprintSince`: {min, max, center, radius},
-- nil when it added none). Pieces that hold cargo also return where the cargo goes (a bay, a hopper),
-- so the cargo can be built on its own later in any amount. A piece draws from the context's random
-- stream in the order of its code: a ship composed of them in one order is the same every time.
--
-- A context (`CargoKit:context`) holds what the pieces share: the builder, the random stream, the
-- form and its style, and `W`, the scale of the small structure (beams, posts, lights), in the
-- builder's units. A context whose `movingParts` is false builds cranes, booms and drill heads into the
-- hull instead of as moving parts.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local StationKit = require("Shared.Generation.Hulls.StationKit")

local tube, beam, drum, sweep = HullForms.tube, HullForms.beam, HullForms.drum, HullForms.sweep
local footprintSince = StationKit.footprintSince

---@class CargoKit
---@field STYLES table<string, table> What each form builds its ships of
---@overload fun(self: CargoKit): CargoKit class internal
---@overload fun(): CargoKit class external
local CargoKit = Class("CargoKit", function() end)

-- What each form builds its ships of: the sides of its round parts (tanks, columns, nozzles), and
-- whether its blocks are bevelled boxes or the form's own drums.
local STYLES = {
    industrial = { sides = 8, blocks = "box", tankSides = 16 },
    crystalline = { sides = 6, blocks = "drum", tankSides = 6 },
    organic = { sides = 12, blocks = "drum", tankSides = 16, lumpy = true },
    ancient = { sides = 4, blocks = "box", tankSides = 24 },
}
CargoKit.STYLES = STYLES

---The context the pieces share.
---@param builder HullBuilder
---@param rng RNG
---@param form string A key of `STYLES` (industrial when unknown)
---@param W number The scale of the small structure
---@return table ctx {builder, rng, form, style, W}
function CargoKit:context(builder, rng, form, W)
    return { builder = builder, rng = rng, form = form, style = STYLES[form] or STYLES.industrial, W = W }
end

---What `build` adds as a moving part about `pivot` and `axis` (`HullBuilder:part`), or into the hull
---itself where the context's `movingParts` is false (a hull drawn as one mesh).
---@return integer|nil part
local function moving(ctx, pivot, axis, info, build)
    if ctx.movingParts == false then
        build()
        return nil
    end
    return ctx.builder:part(pivot, axis, info, build)
end

---A box centred at x, y, z, of half sizes hx, hy, hz.
local function box(builder, x, y, z, hx, hy, hz)
    builder:panel({ x - hx, y, z, 0, hy, hz }, { x + hx, y, z, 0, hy, hz })
end

---A block of the form centred at x, y, z with half sizes hx, hy, hz: a bevelled box, or the form's drum
---along z.
local function block(ctx, x, y, z, hx, hy, hz)
    if ctx.style.blocks == "drum" then
        drum(ctx.builder, ctx.form, z - hz, z + hz, hx, hy, x, y)
    else
        box(ctx.builder, x, y, z, hx, hy, hz)
    end
end
CargoKit.box = box

---A sphere of radius `r` at x, y, z, in the form's section.
local function sphere(ctx, x, y, z, r)
    local profile = {}
    for k = 0, 8 do
        local t = 0.12 + k / 8 * (math.pi - 0.24)
        profile[#profile + 1] = { z - r * math.cos(t), r * math.sin(t) }
    end
    tube(ctx.builder, ctx.form, profile, x, y)
end

---An upright round column from (x, y0, z) up to y1, radius `r`.
local function column(ctx, x, y0, z, y1, r)
    sweep(ctx.builder, { { x, y0, z }, { x, y1, z } }, r, ctx.style.sides)
end

---The spine from `z0` to `z1`, half width `hw` and half height `hh` about the axis: `kind` "box" (a
---keel in the form's section, chamfered at its ends), "truss" (four chords with frames and braces at
---a steady pitch) or "keel" (a lofted keel, swelling amidships).
---@return table|nil footprint
function CargoKit:spine(ctx, z0, z1, hw, hh, kind)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local L = z1 - z0
    if kind == "truss" then
        local chord = W * 0.5
        local cx, cy = hw - chord, hh - chord
        for _, c in ipairs({ { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }) do
            beam(builder, { c[1] * cx, c[2] * cy, z0 }, { c[1] * cx, c[2] * cy, z1 }, chord, chord)
        end
        -- Frames round the chords and a brace across each bay between them, its way turning bay to bay.
        local bays = math.max(1, math.floor(L / (hw * 1.6) + 0.5))
        local thin = chord * 0.55
        for k = 0, bays do
            local z = z0 + L * k / bays
            beam(builder, { -cx, cy, z }, { cx, cy, z }, thin, thin)
            beam(builder, { -cx, -cy, z }, { cx, -cy, z }, thin, thin)
            beam(builder, { cx, -cy, z }, { cx, cy, z }, thin, thin)
            beam(builder, { -cx, -cy, z }, { -cx, cy, z }, thin, thin)
            if k < bays then
                local za, zb = z, z0 + L * (k + 1) / bays
                if k % 2 == 1 then za, zb = zb, za end
                for _, side in ipairs({ -1, 1 }) do
                    beam(builder, { side * cx, -cy, za }, { side * cx, cy, zb }, thin * 0.8, thin * 0.8)
                end
            end
        end
    elseif kind == "keel" then
        local profile = {}
        for k = 0, 10 do
            local t = k / 10
            local swell = 0.7 + 0.3 * math.sin(math.pi * t) ^ 0.5
            profile[#profile + 1] = { z0 + L * t, hw * swell, hh * swell }
        end
        builder:tagged(builder.Tag.Hull, function() tube(builder, ctx.form, profile) end)
    else
        local c = math.min(L * 0.04, math.min(hw, hh) * 0.4)
        builder:tagged(builder.Tag.Hull, function()
            tube(builder, ctx.form, { { z0, hw * 0.8, hh * 0.8 }, { z0 + c, hw, hh }, { (z0 + z1) / 2, hw, hh },
                { z1 - c, hw, hh }, { z1, hw * 0.8, hh * 0.8 } })
        end)
    end
    return footprintSince(builder, first)
end

---The command block: `floors` storeys of a deckhouse standing at `y` over `z`, half width `hw` and half
---depth `hd`, each `floorH` tall and stepping in a little, lit and windowed (body); on top a bridge
---with wings out to either side and a glazed band (bridge), and a mast with a strobe.
---@return table|nil footprint
function CargoKit:commandBlock(ctx, z, y, hw, hd, floors, floorH)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local top = y
    builder:tagged(builder.Tag.Body, function()
        for f = 1, floors do
            local inset = 1 - 0.06 * (f - 1)
            block(ctx, 0, top + floorH / 2, z, hw * inset, floorH / 2, hd * inset)
            top = top + floorH
        end
    end)
    -- The bridge: a deck wider than the house, its wings reaching out past it, and the glazing round it.
    local bw, bh, bd = hw * 1.35, floorH * 0.45, hd * 0.45
    local bz = z - hd * 0.45
    box(builder, 0, top + bh, bz, bw, bh, bd)
    builder:tagged(builder.Tag.Bridge, function()
        box(builder, 0, top + bh * 1.05, bz, bw * 1.01, bh * 0.35, bd * 1.02)
    end)
    top = top + bh * 2
    local mastTop = top + floorH * 1.6
    beam(builder, { 0, top, z }, { 0, mastTop, z }, W * 0.12, W * 0.12)
    beam(builder, { -hw * 0.5, mastTop - floorH * 0.5, z }, { hw * 0.5, mastTop - floorH * 0.5, z }, W * 0.08, W * 0.08)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Strobe, function()
        box(builder, 0, mastTop, z, W * 0.15, W * 0.15, W * 0.15)
    end)
    return footprintSince(builder, first)
end

---The drive block from `z0` to `z1` about (0, cy), half sizes `rx`, `ry`: a drum of the form with
---`nozzles` engine bells behind it (1 to 6, laid out across it), each marked as an exhaust.
---@return table|nil footprint
function CargoKit:driveBlock(ctx, z0, z1, rx, ry, cy, nozzles)
    local builder = ctx.builder
    local first = #builder.vertices
    builder:tagged(builder.Tag.Hull, function() drum(builder, ctx.form, z0, z1, rx, ry, 0, cy) end)
    local places = ({
        { { 0, 0 } },
        { { -0.5, 0 }, { 0.5, 0 } },
        { { -0.6, 0 }, { 0, 0 }, { 0.6, 0 } },
        { { -0.5, -0.45 }, { 0.5, -0.45 }, { -0.5, 0.45 }, { 0.5, 0.45 } },
        { { -0.6, -0.45 }, { 0.6, -0.45 }, { 0, 0 }, { -0.6, 0.45 }, { 0.6, 0.45 } },
        { { -0.62, -0.45 }, { 0, -0.45 }, { 0.62, -0.45 }, { -0.62, 0.45 }, { 0, 0.45 }, { 0.62, 0.45 } },
    })[math.max(1, math.min(nozzles or 1, 6))]
    local across = #places == 1 and 1 or (#places <= 3 and #places or math.ceil(#places / 2))
    local r = math.min(rx * 1.6 / across, ry * (#places > 3 and 0.8 or 1.4)) * 0.5
    local depth = (z1 - z0) * 0.5
    builder:tagged(builder.Tag.Engine, function()
        for _, at in ipairs(places) do
            local x, y = at[1] * rx, cy + at[2] * ry
            local rings = {}
            for _, step in ipairs({ { -0.1, 0.8 }, { 0.05, 1.0 }, { 0.6, 1.35 }, { 0.75, 1.2 } }) do
                local points = {}
                for i = 0, 11 do
                    local a = math.pi / 2 + i / 12 * math.pi * 2
                    points[#points + 1] = { x + math.cos(a) * r * step[2], y + math.sin(a) * r * step[2] }
                end
                rings[#rings + 1] = { z = z1 + depth * step[1], points = points }
            end
            builder:loft(rings)
            builder:exhaust(x, y, z1 + depth * 0.75, r * 1.25)
        end
    end)
    return footprintSince(builder, first)
end

---A hatch deck on the spine's top at `y` from `z0` to `z1`, half width `hw`: `n` raised coamings, each
---with its cover crowned a little and a hinge beam across it, gaps between them.
---@return table|nil footprint
---@return table[] hatches {z, hw, hd, y}: each hatch's middle, half sizes and the top of its cover
function CargoKit:hatchDeck(ctx, z0, z1, hw, y, n)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local pitch = (z1 - z0) / n
    local hd = pitch * 0.4
    local h = math.max(W * 0.6, hw * 0.12)
    local hatches = {}
    for k = 1, n do
        local zc = z0 + pitch * (k - 0.5)
        box(builder, 0, y + h / 2, zc, hw * 0.82, h / 2, hd)
        builder:tagged(builder.Tag.Inlay, function()
            box(builder, 0, y + h + W * 0.15, zc, hw * 0.78, W * 0.15, hd * 0.95)
        end)
        box(builder, 0, y + h + W * 0.35, zc - hd * 0.9, hw * 0.8, W * 0.12, W * 0.2)
        hatches[#hatches + 1] = { z = zc, hw = hw * 0.78, hd = hd, y = y + h + W * 0.3 }
    end
    return footprintSince(builder, first), hatches
end

---A container bay on the spine at `y` from `z0` to `z1`, half width `hw`, `tiers` containers high:
---a floor, a lashing bridge (two posts and a beam) at each end, and rails along the floor. Its cells
---are containers `cell` = {length, width, height} in size.
---@return table|nil footprint
---@return table bay {z0, z1, y, cols, rows, tiers, cell}: where its containers go
function CargoKit:containerBay(ctx, z0, z1, hw, y, tiers, cell)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local post = W * 0.35
    local height = tiers * cell[3]
    local zc = (z0 + z1) / 2
    box(builder, 0, y + W * 0.2, zc, hw, W * 0.2, (z1 - z0) / 2)
    for _, z in ipairs({ z0 + post, z1 - post }) do
        for _, side in ipairs({ -1, 1 }) do
            box(builder, side * (hw - post), y + height / 2, z, post, height / 2, post)
        end
        box(builder, 0, y + height + post, z, hw, post, post)
    end
    for _, side in ipairs({ -1, 0.33, -0.33, 1 }) do
        box(builder, side * (hw - post) * 0.95, y + W * 0.5, zc, W * 0.15, W * 0.12, (z1 - z0) / 2 - post * 2)
    end
    local inner = (z1 - z0) - post * 4
    local bay = {
        z0 = z0 + post * 2, z1 = z1 - post * 2, y = y + W * 0.4,
        cols = math.max(1, math.floor((hw - post * 2) * 2 / cell[2])),
        rows = math.max(1, math.floor(inner / cell[1])),
        tiers = tiers, cell = cell,
    }
    return footprintSince(builder, first), bay
end

---The first `count` containers of a bay (`containerBay`), laid in from the bottom tier up and from the
---middle out, each row fore to aft; every container's colour (hull or accent) drawn from `seed`, so a
---bay shows the same containers at every fill.
---@param bay table
---@param count integer
---@param seed integer
---@return table|nil footprint
function CargoKit:containers(ctx, bay, count, seed)
    local builder = ctx.builder
    local first = #builder.vertices
    local cl, cw, ch = bay.cell[1], bay.cell[2], bay.cell[3]
    local gapZ, gap = cl * 0.04, cw * 0.03
    -- Columns from the middle out: 0, then right and left in turn.
    local order = {}
    for c = 1, bay.cols do order[c] = c end
    local mid = (bay.cols + 1) / 2
    table.sort(order, function(a, b)
        local da, db = math.abs(a - mid), math.abs(b - mid)
        if da ~= db then return da < db end
        return a < b
    end)
    local rng = RNG.Create(seed)
    local laid = 0
    for t = 1, bay.tiers do
        for _, c in ipairs(order) do
            for r = 1, bay.rows do
                if laid >= count then return footprintSince(builder, first) end
                laid = laid + 1
                local x = (c - mid) * cw
                local y = bay.y + (t - 0.5) * ch
                local z = bay.z0 + (r - 0.5) * cl
                local accent = rng:getUniform() < 0.35
                builder:tagged(accent and builder.Tag.Inlay or builder.Tag.Hull, function()
                    box(builder, x, y, z, cw / 2 - gap, ch / 2 - gap, cl / 2 - gapZ)
                end)
            end
        end
    end
    return footprintSince(builder, first)
end

---How many containers a bay holds.
---@param bay table
---@return integer
function CargoKit:capacityOf(bay)
    return bay.cols * bay.rows * bay.tiers
end

---A row of `n` tanks on the spine's top at `y` from `z0` to `z1`, of `shape` "sphere" (spheres on
---skirts, each with a dome hatch) or "cylinder" (cylinders lying along the ship, `abreast` side by
---side, domed at their ends), radius `r`.
---@return table|nil footprint
function CargoKit:tankRow(ctx, z0, z1, y, r, n, shape, abreast)
    local builder, W, form = ctx.builder, ctx.W, ctx.form
    local first = #builder.vertices
    local pitch = (z1 - z0) / n
    if shape == "cylinder" then
        abreast = abreast or 2
        local cr = math.min(r, pitch * 0.45)
        for k = 1, n do
            local zc = z0 + pitch * (k - 0.5)
            local half = pitch * 0.46
            for a = 1, abreast do
                local x = (a - (abreast + 1) / 2) * cr * 2.1
                local profile = { { zc - half, cr * 0.35 }, { zc - half + cr * 0.25, cr * 0.85 },
                    { zc - half + cr * 0.5, cr }, { zc + half - cr * 0.5, cr },
                    { zc + half - cr * 0.25, cr * 0.85 }, { zc + half, cr * 0.35 } }
                tube(builder, form, profile, x, y + cr)
                -- Saddles under it, fore and aft.
                for _, dz in ipairs({ -half * 0.6, half * 0.6 }) do
                    box(builder, x, y + cr * 0.2, zc + dz, cr * 0.7, cr * 0.2, W * 0.4)
                end
            end
        end
    else
        local sr = math.min(r, pitch * 0.47)
        for k = 1, n do
            local zc = z0 + pitch * (k - 0.5)
            local yc = y + sr * 0.85
            sphere(ctx, 0, yc, zc, sr)
            -- The skirt it stands on, and a ring round its middle.
            builder:tagged(builder.Tag.Inlay, function()
                sweep(builder, { { 0, y, zc }, { 0, yc, zc } }, sr * 0.72, ctx.style.tankSides)
                sweep(builder, { { 0, yc - W * 0.25, zc }, { 0, yc + W * 0.25, zc } }, sr * 1.02, ctx.style.tankSides)
            end)
            -- The dome hatch on its top.
            column(ctx, 0, yc + sr * 0.9, zc, yc + sr + W * 0.6, sr * 0.18)
        end
    end
    return footprintSince(builder, first)
end

---A pipe rack along the ship at `x`, `y` from `z0` to `z1`: `pipes` pipes side by side, radius `r`, on
---supports at a steady pitch, a manifold of valves across them amidships.
---@return table|nil footprint
function CargoKit:pipeRack(ctx, z0, z1, x, y, pipes, r)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local height = W * 1.2
    local width = pipes * r * 2.6
    for p = 1, pipes do
        local px = x + (p - (pipes + 1) / 2) * r * 2.6
        sweep(builder, { { px, y + height, z0 }, { px, y + height, z1 } }, r, ctx.style.sides)
    end
    local supports = math.max(2, math.floor((z1 - z0) / (W * 8)))
    for k = 0, supports do
        local z = z0 + (z1 - z0) * k / supports
        box(builder, x, y + height / 2, z, W * 0.12, height / 2, W * 0.12)
        box(builder, x, y + height - r * 1.2, z, width / 2, W * 0.1, W * 0.12)
    end
    builder:tagged(builder.Tag.Inlay, function()
        local zm = (z0 + z1) / 2
        for p = 1, pipes do
            local px = x + (p - (pipes + 1) / 2) * r * 2.6
            column(ctx, px, y + height, zm, y + height + r * 3, r * 0.7)
        end
        box(builder, x, y + height + r * 3, zm, width / 2, r * 0.5, r * 1.2)
    end)
    return footprintSince(builder, first)
end

---An open ore hopper on the spine's top at `y` from `z0` to `z1`: half width `hw`, `depth` deep, its
---walls ribbed outside.
---@return table|nil footprint
---@return table hopper {z0, z1, hw, y, depth}: where its ore heaps
function CargoKit:hopper(ctx, z0, z1, hw, y, depth)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local t = W * 0.3
    local zc, hd = (z0 + z1) / 2, (z1 - z0) / 2
    box(builder, 0, y + t, zc, hw, t, hd)
    for _, side in ipairs({ -1, 1 }) do
        -- A side wall.
        box(builder, side * hw, y + depth / 2, zc, t, depth / 2, hd)
        -- End walls fore and aft.
        box(builder, 0, y + depth / 2, zc + side * (hd - t), hw, depth / 2, t)
    end
    local ribs = math.max(2, math.floor((z1 - z0) / (W * 6)))
    for k = 0, ribs do
        local z = z0 + (z1 - z0) * k / ribs
        for _, side in ipairs({ -1, 1 }) do
            box(builder, side * (hw + t * 2), y + depth / 2, z, t, depth / 2, t * 1.5)
        end
    end
    return footprintSince(builder, first), { z0 = z0 + t * 2, z1 = z1 - t * 2, hw = hw - t * 2, y = y + t * 2,
        depth = depth }
end

---The ore heaped in a hopper (`hopper`) to `fill` (0..1) of its depth: a mound along it, highest
---amidships, its top lumpy by `seed`.
---@param hopper table
---@param fill number
---@param seed integer
---@return table|nil footprint
function CargoKit:oreHeap(ctx, hopper, fill, seed)
    local builder = ctx.builder
    local first = #builder.vertices
    if fill <= 0 then return nil end
    local rng = RNG.Create(seed)
    local rings = {}
    local n = 12
    local top = hopper.depth * math.min(fill, 1) * 0.95
    for k = 0, n do
        local t = k / n
        local z = hopper.z0 + (hopper.z1 - hopper.z0) * t
        local mound = math.sin(math.pi * (0.04 + 0.92 * t)) ^ 0.35
        local h = math.max(top * mound * (0.9 + 0.1 * rng:getUniform()), top * 0.05)
        local points = {}
        local across = 9
        -- Anticlockwise seen from +z: from the floor's right end over the heap's top right to left,
        -- then down to the floor's left end.
        points[#points + 1] = { hopper.hw, hopper.y }
        for i = 0, across - 1 do
            local u = i / (across - 1)
            local x = hopper.hw - 2 * hopper.hw * u
            local crest = math.sin(math.pi * (0.08 + 0.84 * u)) ^ 0.5
            points[#points + 1] = { x, hopper.y + h * (0.35 + 0.65 * crest) * (0.92 + 0.08 * rng:getUniform()) }
        end
        points[#points + 1] = { -hopper.hw, hopper.y }
        rings[#rings + 1] = { z = z, points = points }
    end
    builder:loft(rings)
    return footprintSince(builder, first)
end

---A process stack standing at x, y, z: `columns` distillation columns of the form round a block of
---plant, pipes joining them, and on some a flare boom out to the side.
---@return table|nil footprint
function CargoKit:processStack(ctx, x, y, z, w, h, columns, flare)
    local builder, W, rng = ctx.builder, ctx.W, ctx.rng
    local first = #builder.vertices
    builder:tagged(builder.Tag.Body, function()
        block(ctx, x, y + h * 0.18, z, w, h * 0.18, w * 0.8)
    end)
    for c = 1, columns do
        local a = (c - 0.5) / columns * math.pi * 2
        local cx, cz = x + math.cos(a) * w * 0.6, z + math.sin(a) * w * 0.5
        local ch = h * rng:getUniformRange(0.6, 1.0)
        local cr = w * rng:getUniformRange(0.14, 0.22)
        column(ctx, cx, y + h * 0.3, cz, y + ch, cr)
        builder:tagged(builder.Tag.Inlay, function()
            column(ctx, cx, y + ch * 0.55, cz, y + ch * 0.58, cr * 1.15)
        end)
        beam(builder, { cx, y + ch * 0.8, cz }, { x, y + h * 0.4, z }, W * 0.12, W * 0.12)
    end
    if flare then
        local side = rng:getUniform() < 0.5 and -1 or 1
        local tip = { x + side * (w + h * 0.8), y + h * 0.9, z }
        beam(builder, { x + side * w * 0.5, y + h * 0.3, z }, tip, W * 0.18, W * 0.18)
        builder:tagged(builder.Tag.Engine, function()
            column(ctx, tip[1], tip[2], tip[3], tip[2] + W * 0.8, W * 0.35)
        end)
    end
    return footprintSince(builder, first)
end

---A pair of radiator panels out to either side from x = ±`root` at `y`, `z`: `reach` out, `chord`
---along the ship, on a spar; accented (inlay) as the stations' fins are.
---@return table|nil footprint
function CargoKit:radiators(ctx, z, y, root, reach, chord)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local tag = ctx.form == "organic" and builder.Tag.Hull or builder.Tag.Inlay
    for _, side in ipairs({ -1, 1 }) do
        beam(builder, { side * root, y, z }, { side * (root + reach), y, z }, W * 0.2, W * 0.2)
        builder:tagged(tag, function()
            builder:panel({ side * (root + reach * 0.12), y, z, 0, W * 0.06, chord / 2 },
                { side * (root + reach), y, z, 0, W * 0.06, chord / 2 * 0.85 })
        end)
    end
    return footprintSince(builder, first)
end

---An open gantry frame on the spine at `y` from `z0` to `z1`, half width `hw`, `height` tall: portals of
---two posts and a beam at a steady pitch, rails along their tops and braces down the sides.
---@return table|nil footprint
---@return table bay {z0, z1, hw, y, height}: the space inside it
function CargoKit:gantry(ctx, z0, z1, hw, y, height)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local post = W * 0.4
    local portals = math.max(2, math.floor((z1 - z0) / (hw * 1.2)) + 1)
    for k = 0, portals - 1 do
        local z = z0 + (z1 - z0) * k / (portals - 1)
        for _, side in ipairs({ -1, 1 }) do
            box(builder, side * hw, y + height / 2, z, post, height / 2, post)
        end
        box(builder, 0, y + height, z, hw + post, post, post)
        if k < portals - 1 then
            local zn = z0 + (z1 - z0) * (k + 1) / (portals - 1)
            for _, side in ipairs({ -1, 1 }) do
                beam(builder, { side * hw, y, z }, { side * hw, y + height, zn }, post * 0.4, post * 0.4)
            end
        end
    end
    for _, side in ipairs({ -1, 1 }) do
        box(builder, side * hw, y + height + post * 2, (z0 + z1) / 2, post * 0.8, post * 0.6, (z1 - z0) / 2)
    end
    return footprintSince(builder, first), { z0 = z0, z1 = z1, hw = hw - post, y = y, height = height }
end

---What a constructor carries in a gantry's space (`gantry`) at `fill` (0..1): girders and plates in
---stacks along it, the stacks rising with the fill.
---@param bay table
---@param fill number
---@param seed integer
---@param most integer|nil The most stacks along it
---@return table|nil footprint
function CargoKit:girders(ctx, bay, fill, seed, most)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    if fill <= 0 then return nil end
    local rng = RNG.Create(seed)
    local stacks = math.max(1, math.min(most or math.huge, math.floor((bay.z1 - bay.z0) / (bay.hw * 1.5))))
    local pitch = (bay.z1 - bay.z0) / stacks
    for s = 1, stacks do
        local zc = bay.z0 + pitch * (s - 0.5)
        local layers = math.max(1, math.floor(fill * bay.height * 0.7 / (W * 0.8)))
        for l = 1, layers do
            local y = bay.y + (l - 0.5) * W * 0.8
            if (s + l) % 2 == 0 then
                -- Girders lying along the ship, side by side.
                for g = -2, 2 do
                    local gx = g * bay.hw * 0.3
                    beam(builder, { gx, y, zc - pitch * 0.42 }, { gx, y, zc + pitch * 0.42 }, W * 0.15, W * 0.3)
                end
            else
                builder:tagged(rng:getUniform() < 0.5 and builder.Tag.Inlay or builder.Tag.Hull, function()
                    box(builder, 0, y, zc, bay.hw * 0.8, W * 0.35, pitch * 0.4)
                end)
            end
        end
    end
    return footprintSince(builder, first)
end

---A crane on a pedestal at x, y, z: the pedestal, and on it a moving part turning about the upright
---(the jib, `reach` long, and its cab).
---@return table|nil footprint
---@return integer|nil part The jib's moving part
function CargoKit:crane(ctx, x, y, z, height, reach, info)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    column(ctx, x, y, z, y + height, W * 0.5)
    local top = y + height
    local part = moving(ctx, { x, top, z }, { 0, 1, 0 }, info or { kind = "crane" }, function()
        builder:tagged(builder.Tag.Body, function()
            box(builder, x, top + W * 0.6, z, W * 0.7, W * 0.6, W * 0.7)
        end)
        beam(builder, { x, top + W * 0.9, z + W * 0.4 }, { x, top + height * 0.6, z - reach }, W * 0.25, W * 0.25)
        beam(builder, { x, top + W * 1.2, z + W * 0.8 }, { x, top + W * 0.6, z + reach * 0.25 }, W * 0.3, W * 0.3)
    end)
    return footprintSince(builder, first), part
end

---A self-unloading boom hinged at x, y, z: a long conveyor along the ship toward -z, `length` long, a
---moving part that swings out about the upright.
---@return table|nil footprint
---@return integer|nil part
function CargoKit:boom(ctx, x, y, z, length, info)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    column(ctx, x, y - W * 1.2, z, y, W * 0.7)
    local part = moving(ctx, { x, y, z }, { 0, 1, 0 }, info or { kind = "boom" }, function()
        beam(builder, { x, y + W * 0.4, z }, { x, y + W * 0.4, z - length }, W * 0.45, W * 0.3)
        builder:tagged(builder.Tag.Inlay, function()
            beam(builder, { x, y + W * 0.75, z - W }, { x, y + W * 0.75, z - length + W }, W * 0.3, W * 0.06)
        end)
        local struts = math.max(2, math.floor(length / (W * 6)))
        for k = 1, struts do
            local zz = z - length * k / (struts + 1)
            box(builder, x, y + W * 0.05, zz, W * 0.5, W * 0.12, W * 0.12)
        end
    end)
    return footprintSince(builder, first), part
end

---A drill head on a boom out ahead of the bow at (0, y, z): the boom `length` long toward -z, and at its
---end a cutter (a moving part spinning about the boom) of radius `r`.
---@return table|nil footprint
---@return integer|nil part
function CargoKit:drillHead(ctx, z, y, length, r, info)
    local builder, W, form = ctx.builder, ctx.W, ctx.form
    local first = #builder.vertices
    local tip = z - length
    beam(builder, { 0, y, z }, { 0, y, tip + r }, W * 0.6, W * 0.6)
    for _, side in ipairs({ -1, 1 }) do
        beam(builder, { side * W * 2, y - W, z }, { 0, y, tip + r * 1.5 }, W * 0.25, W * 0.25)
    end
    local part = moving(ctx, { 0, y, tip }, { 0, 0, 1 }, info or { kind = "drill", rate = 0.8 }, function()
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { tip - r * 0.6, r * 0.2 }, { tip - r * 0.3, r * 0.8 }, { tip + r * 0.2, r },
                { tip + r * 0.6, r * 0.6 } }, 0, y)
        end)
        for k = 1, 6 do
            local a = k / 6 * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            beam(builder, { c * r * 0.6, y + s * r * 0.6, tip - r * 0.2 },
                { c * r * 1.1, y + s * r * 1.1, tip - r * 0.5 }, W * 0.15, W * 0.15)
        end
    end)
    return footprintSince(builder, first), part
end

---A row of running lights along the ship at x, y from `z0` to `z1`, one every `pitch`: steady, every
---`every`th a red or amber beacon.
---@return table|nil footprint
function CargoKit:runningLights(ctx, z0, z1, x, y, pitch, every)
    local builder, W = ctx.builder, ctx.W
    local first = #builder.vertices
    local n = math.max(1, math.floor((z1 - z0) / pitch))
    for i = 0, n do
        builder:tagged(builder.Tag.Light + StationKit:lightPattern(i, every or 4), function()
            box(builder, x, y, z0 + (z1 - z0) * i / n, W * 0.12, W * 0.12, W * 0.12)
        end)
    end
    return footprintSince(builder, first)
end

return CargoKit()
