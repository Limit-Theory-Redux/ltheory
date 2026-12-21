-- Builds a laid-out station (`StationLayout`) of stand-in blocks: each module, store, dock and radiator a
-- plain shape of its size in its place, on spines in the style's build, so a layout can be judged by its
-- silhouette before its parts are designed. Every block stands on a strut from its spine, so nothing
-- floats. Lengths are in metres, the station's z up.
-- Design: doc/script/station-layouts.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullDetail = require("Shared.Generation.Hulls.HullDetail")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullGrammar = require("Shared.Generation.Hulls.StationParts")
local StationKit = require("Shared.Generation.Hulls.StationKit")

local Tag, Light = HullBuilder.Tag, HullBuilder.Light

---@class StationBlocks
---@overload fun(self: StationBlocks): StationBlocks class internal
---@overload fun(): StationBlocks class external
local StationBlocks = Class("StationBlocks", function(self) end)

local function at(o, d, t) return { o[1] + d[1] * t, o[2] + d[2] * t, o[3] + d[3] * t } end

local function neg(a) return { -a[1], -a[2], -a[3] } end

---A box's frame, its z along `box.z`.
local function frameOf(box) return { o = box.o, x = box.x, y = box.y, z = box.z } end

local AXES = { o = { 0, 0, 0 }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }

---A round hull along the frame's z, its ends drawn in: a tank or a pressurised module.
local function capsule(builder, f, rx, ry, hz, sides)
    HullDetail.prism(builder, f, rx, ry, { { -hz, 0.45 }, { -hz * 0.92, 0.8 }, { -hz * 0.8, 1 }, { hz * 0.8, 1 },
        { hz * 0.92, 0.8 }, { hz, 0.45 } }, sides or 16)
end

-- What each shape is built as in its box: x out from the spine, y across, z along it.
local Shape = {}

function Shape.works(ctx, f, h)
    HullDetail.module(ctx.builder, ctx.rng, f, h[1], h[2], h[3], math.min(h[1], h[2]) * 0.14)
end

function Shape.container(ctx, f, h)
    -- Stacked in threes along its bay, a seam between them.
    local n = 3
    ctx.builder:framed(f, function()
        for i = 1, n do
            local z = -h[3] + (i - 0.5) / n * 2 * h[3]
            ctx.builder:tagged(i == 2 and Tag.Inlay or Tag.Hull, function()
                HullDetail.slab(ctx.builder, { o = { 0, 0, z }, x = AXES.x, y = AXES.y, z = AXES.z }, h[1], h[2],
                    h[3] / n * 0.94, h[1] * 0.04)
            end)
        end
    end)
end

function Shape.tank(ctx, f, h) capsule(ctx.builder, f, h[1], h[2], h[3], 20) end

function Shape.drum(ctx, f, h)
    ctx.builder:tagged(Tag.Body, function() capsule(ctx.builder, f, h[1], h[2], h[3], 24) end)
end

function Shape.farm(ctx, f, h)
    HullDetail.slab(ctx.builder, f, h[1], h[2] * 0.6, h[3], h[2] * 0.3)
    ctx.builder:framed(f, function()
        ctx.builder:tagged(Tag.Body, function()
            HullDetail.slab(ctx.builder, { o = { 0, h[2] * 0.5, 0 }, x = AXES.x, y = AXES.y, z = AXES.z }, h[1] * 0.9,
                h[2] * 0.5, h[3] * 0.94, h[2] * 0.3)
        end)
    end)
end

function Shape.reactor(ctx, f, h)
    capsule(ctx.builder, f, h[1] * 0.8, h[2] * 0.8, h[3], 24)
    ctx.builder:tagged(Tag.Inlay, function()
        HullDetail.prism(ctx.builder, f, h[1], h[2], { { -h[3] * 0.18, 0.9 }, { -h[3] * 0.1, 1 }, { h[3] * 0.1, 1 },
            { h[3] * 0.18, 0.9 } }, 24)
    end)
end

function Shape.radiator(ctx, f, h)
    HullDetail.slab(ctx.builder, f, h[1], h[2], h[3], 0)
end

---A solar array: a panel thin along its spine however much room it is kept to turn in.
function Shape.array(ctx, f, h, def, unit)
    HullDetail.slab(ctx.builder, f, h[1], h[2], def.size[3] * unit, 0)
end

---A drydock: an open frame of ribs round the room a hull is built in, open away from its spine.
function Shape.frame(ctx, f, h)
    local builder = ctx.builder
    local r = math.min(h[1], h[2]) * 0.07
    local ribs = 6
    builder:framed(f, function()
        for i = 1, ribs do
            local z = -h[3] + r + (i - 1) / (ribs - 1) * 2 * (h[3] - r)
            StationKit:bar(builder, { -h[1] + r, -h[2] + r, z }, { -h[1] + r, h[2] - r, z }, r)
            for _, side in ipairs({ -1, 1 }) do
                StationKit:bar(builder, { -h[1] + r, side * (h[2] - r), z }, { h[1] - r, side * (h[2] - r), z }, r)
                builder:tagged(Tag.Light + Light.Work, function()
                    StationKit:cube(builder, h[1] - r, side * (h[2] - r) * 0.86, z, r * 0.5)
                end)
            end
        end
        for _, side in ipairs({ -1, 1 }) do
            for _, x in ipairs({ -h[1] + r, h[1] - r }) do
                StationKit:bar(builder, { x, side * (h[2] - r), -h[3] + r }, { x, side * (h[2] - r), h[3] - r }, r)
            end
        end
        -- Its keel, on its strut.
        StationKit:bar(builder, { -h[1] + r, 0, -h[3] + r }, { -h[1] + r, 0, h[3] - r }, r)
    end)
end

---A spine, in its style's build: a lattice girder, or a straight or tapering spar.
local function spineOf(ctx, a, b, w)
    if ctx.form == "industrial" then
        StationKit:lattice(ctx, a, b, w, w * 0.16)
    elseif ctx.form == "organic" then
        HullForms.sweep(ctx.builder, HullForms.path(a, b, 8), w * 1.1, 12)
    elseif ctx.form == "crystalline" then
        HullForms.sweep(ctx.builder, HullForms.path(a, b, 4), w * 1.15, 6)
    else
        HullForms.beam(ctx.builder, a, b, w * 1.25, w * 1.1)
    end
end

---A core, a second core or a hall round the station's up, in its style's section.
local function massOf(ctx, node)
    local r, h = node.r, node.h
    local function tube(profile) HullForms.tube(ctx.builder, ctx.form, profile) end
    ctx.builder:framed({ o = node.o, x = AXES.x, y = AXES.y, z = AXES.z }, function()
        ctx.builder:tagged(Tag.Body, function()
            if node.kind == "hall" then
                HullDetail.slab(ctx.builder, AXES, r, r, h, r * 0.12)
            elseif ctx.form == "ancient" then
                tube({ { -h, r * 0.7 }, { -h * 0.55, r * 0.7 }, { -h * 0.5, r }, { h * 0.35, r }, { h * 0.4, r * 0.78 },
                    { h * 0.7, r * 0.78 }, { h * 0.75, r * 0.55 }, { h, r * 0.55 } })
            elseif ctx.form == "crystalline" then
                tube({ { -h, r * 0.35 }, { -h * 0.2, r }, { h * 0.2, r }, { h, r * 0.35 } })
            else
                tube({ { -h, r * 0.6 }, { -h * 0.6, r }, { h * 0.6, r }, { h, r * 0.6 } })
            end
        end)
    end)
end

---Builds `layout` with the context's builder (in metres), marking its docks' ports.
---@param ctx table a kit context (`StationKit:context`) with `unit`, `mouth`, `finish`
---@param layout table `StationLayout:lay`'s
function StationBlocks:build(ctx, layout)
    local builder, w = ctx.builder, layout.spine
    for _, node in ipairs(layout.nodes) do
        if node.kind == "core" or node.kind == "hall" then
            massOf(ctx, node)
        elseif node.kind == "knuckle" then
            HullDetail.node(builder, ctx.rng, { o = node.o, x = AXES.x, y = AXES.y, z = AXES.z }, node.r * 2)
        end
    end
    for _, s in ipairs(layout.spines) do
        -- Its root buried in what it grows from.
        spineOf(ctx, at(s.o, s.d, s.from * 0.8), at(s.o, s.d, s.length), w)
        if s.tip == "cap" then
            HullDetail.slab(builder, { o = at(s.o, s.d, s.length), x = s.s, y = neg(s.u), z = s.d }, w * 1.5,
                w * 1.5, w * 0.8, w * 0.3)
        end
    end
    if layout.ring then
        local ring, style = layout.ring, ctx.style
        builder:tagged(Tag.Body, function()
            HullForms.ring(builder, 0, ring.radius, ring.tube, ring.height, style.ringSides, style.lumpy,
                style.ringBevel)
        end)
    end
    -- The docks: an arm's strut and cradle, its mouth a port and the way out of it clear.
    ctx.reserve = HullGrammar.reserve
    for _, d in ipairs(layout.docks) do
        builder:framed({ o = d.o, x = neg(layout.spines[d.spine].s), y = d.u, z = d.d }, function()
            HullGrammar.parts.arm(ctx, { length = layout.dock.strut / ctx.unit }, 1)
            local hw, hh, z = ctx.mouth.w / 2, ctx.mouth.h / 2, layout.dock.length
            builder:tagged(Tag.Light + Light.Green, function()
                for _, side in ipairs({ -1, 1 }) do
                    StationKit:cube(builder, side * hw * 1.04, -hh, z, hh * 0.07)
                end
            end)
        end)
    end
    for _, b in ipairs(layout.blocks) do
        for i, box in ipairs(b.place.solids) do
            local shape = assert(Shape[b.def.shape], "StationBlocks: no shape " .. tostring(b.def.shape))
            shape(ctx, frameOf(box), box.h, b.def, layout.size * ctx.unit)
            if b.def.on ~= "tip" then
                -- The strut it stands on, from its spine's line to its inner face.
                local spine = layout.spines[b.place.spine]
                StationKit:bar(builder, at(spine.o, spine.d, b.place.t), at(box.o, b.place.outs[i], -box.h[1] * 0.9),
                    w * 0.35)
            end
        end
    end
end

return StationBlocks()
