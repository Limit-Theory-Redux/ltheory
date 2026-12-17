-- The modules an asteroid base places on its rock (doc/script/asteroid-bases.md), each composed of
-- `StationKit` pieces in a builder of its own, in the station's style, about its own axis. Station
-- modules: a habitat block, a sensor tower with a turning radar, a tank cluster, a smelter with radiator
-- fins, a reactor, an antenna mast, a gun emplacement and a docking pier. Rough ones, for a hideout: a
-- half-sunk bunker, an antenna cluster, a scrap heap, a salvaged hull section half buried, armour plates
-- bolted to the rock, camouflage netting over crates, container stacks. A mine's works: a conveyor
-- gallery and a pipe run diving into the rock, an ore hopper, a floodlight mast. Sizes are in kit units
-- (a station's girth scale, `R` = 1). Each says which way is up from the ground it stands on (`up`, in its
-- builder's frame), how deep it is sunk into the ground (`sink`, from its lowest point; none when nil) and
-- where its weapon sockets go (`slots`); a pier marks its berth as a port. The base's look (`look`: its
-- lamps' pattern and how rough it is) picks its lamps and how battered its guns' emplacements are.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local StationKit = require("Shared.Generation.Hulls.StationKit")

---@class BaseModuleInfo
---@field up number[] {x, y, z}: the way up from the ground, in the builder's frame (+z, -z or +x)
---@field slots table[] Weapon sockets: each {at = {x, y, z}, normal = {x, y, z}, radius}
---@field sink number|nil How far from its lowest point (along `up`) the ground is: what is under it is buried

---@class BaseModules
---@field KINDS string[] Every module kind
---@overload fun(self: BaseModules): BaseModules class internal
---@overload fun(): BaseModules class external
local BaseModules = Class("BaseModules", function() end)

local UP, DOWN, OUT = { 0, 0, 1 }, { 0, 0, -1 }, { 1, 0, 0 }

local function steady(r) return function() return r end end

---The pattern of the base's lamps (its look's), steady in the hull's glow when it has none.
local function lampOf(ctx) return ctx.look.lamp or HullBuilder.Light.Steady end

---A unit {x, y, z} drawn over the sphere.
local function dirOf(rng)
    local d = rng:getDir3()
    return { d.x, d.y, d.z }
end

local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function norm(a)
    local l = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
    if l < 1e-9 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end

local builders = {}

-- A habitat block: a short spire with one or two lit decks round it, machinery on their faces, an
-- antenna needle with a strobe on top; a socket on the top deck's face.
function builders.hab(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(4.5, 6.5)
    local core = rng:getUniformRange(0.75, 0.95)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, 0, H, core) end)
    local decks = { { z = H * rng:getUniformRange(0.4, 0.5), h = 0.45, r = rng:getUniformRange(1.8, 2.4) } }
    if rng:getUniform() < 0.6 then
        decks[2] = { z = H * rng:getUniformRange(0.75, 0.82), h = 0.35, r = decks[1].r * rng:getUniformRange(0.6, 0.75) }
    end
    for _, d in ipairs(decks) do StationKit:deck(ctx, d.z, d.h, d.r) end
    for _, d in ipairs(decks) do StationKit:deckDetail(ctx, d, core * 1.1) end
    local len = rng:getUniformRange(1.5, 2.6)
    StationKit:needle(ctx, { 0, 0, H }, { 0, 0, 1 }, len, 0.16)
    StationKit:strobe(ctx, H + len * 0.97)
    local top = decks[#decks]
    return { up = UP, slots = { { at = { top.r * 0.62, 0, top.z + top.h }, normal = UP, radius = 0.45 } } }
end

-- A sensor tower: a slim mast, a small deck near its top and a radar on the deck's face (its bar turns:
-- a moving part), short needles round the mast's foot. Built down -z (the radar's up).
function builders.tower(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(5, 7.5)
    local girth = rng:getUniformRange(0.4, 0.55)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -H, 0, girth) end)
    local deck = { z = -H * 0.88, h = 0.28, r = rng:getUniformRange(1.1, 1.4) }
    StationKit:deck(ctx, deck.z, deck.h, deck.r)
    StationKit:radar(ctx, { deck }, steady(girth))
    for i = 1, 3 do
        local a = (i - 0.5) / 3 * math.pi * 2
        StationKit:needle(ctx, { math.cos(a) * girth * 1.4, math.sin(a) * girth * 1.4, -0.2 }, { 0, 0, -1 },
            H * rng:getUniformRange(0.15, 0.3), 0.09)
    end
    return { up = DOWN, slots = {} }
end

-- A tank cluster: tanks round a core on a plate; a point-defence socket on the core's top.
function builders.tanks(ctx, rng)
    local builder = ctx.builder
    ctx.H = rng:getUniformRange(14, 18)
    local core = 0.7
    local z0 = ctx.H * 0.18
    StationKit:tanks(ctx, steady(core))
    local z1 = ctx.H * 0.36
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, z0 - 0.6, z1, core) end)
    StationKit:footing(ctx, z0 - 0.85, z0 - 0.45, core + 1.45)
    return { up = UP, slots = { { at = { 0, 0, z1 }, normal = UP, radius = 0.35 } } }
end

-- A smelter: its block round a core, long radiator fins above it. Built down -z (as on a spire's upper
-- half), on a footing.
function builders.smelter(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(14, 17)
    ctx.H = H
    local core = 0.8
    local zs = -H * 0.24
    local function girthAt(z)
        if math.abs(z - zs) <= H * 0.04 then return core + 0.9 end
        return core
    end
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -H * 0.38, -H * 0.1, core) end)
    StationKit:smelter(ctx, steady(core), girthAt)
    StationKit:footing(ctx, -H * 0.1 - 0.2, -H * 0.1 + 0.3, core + 0.7)
    return { up = DOWN, slots = {} }
end

-- A reactor: a sphere in containment rings on a short core, radiator fins round it.
function builders.reactor(ctx, rng)
    local builder = ctx.builder
    ctx.H = 10
    local core = 0.7
    local zEnd = rng:getUniformRange(1.4, 1.8)
    builder:tagged(builder.Tag.Body, function() StationKit:segment(ctx, -0.3, zEnd, core) end)
    StationKit:reactor(ctx, 1, zEnd, steady(core))
    StationKit:footing(ctx, -0.6, 0.1, core + 0.6)
    return { up = UP, slots = {} }
end

-- An antenna mast: a long needle with a strobe, short ones round its foot, on a footing.
function builders.antenna(ctx, rng)
    local len = rng:getUniformRange(4, 7)
    StationKit:footing(ctx, -0.3, 0.3, 0.55)
    StationKit:needle(ctx, { 0, 0, 0.2 }, { 0, 0, 1 }, len, 0.22)
    StationKit:strobe(ctx, 0.2 + len * 0.97)
    local small = rng:getInt(2, 3)
    for i = 1, small do
        local a = (i - 1) / small * math.pi * 2 + 0.4
        StationKit:needle(ctx, { math.cos(a) * 0.42, math.sin(a) * 0.42, 0.2 }, { 0, 0, 1 },
            len * rng:getUniformRange(0.25, 0.45), 0.1)
    end
    return { up = UP, slots = {} }
end

-- A gun emplacement: a low drum, a socket on its face, lights round its rim. On a rough base, blast walls
-- round it with gaps between them, and one lamp.
function builders.battery(ctx, rng)
    local builder = ctx.builder
    local r = rng:getUniformRange(0.9, 1.15)
    local h = rng:getUniformRange(0.6, 0.8)
    builder:tagged(builder.Tag.Body, function() StationKit:footing(ctx, 0, h, r) end)
    StationKit:footing(ctx, h - 0.05, h + 0.12, r * 0.72)
    if (ctx.look.rough or 0) > 0.3 then
        local n = rng:getInt(3, 4)
        local turn = rng:getUniformRange(0, math.pi * 2)
        builder:tagged(builder.Tag.Hull, function()
            for i = 1, n do
                local a0 = turn + (i - 1) / n * math.pi * 2 + 0.22
                local a1 = turn + i / n * math.pi * 2 - 0.22
                local wh = h * rng:getUniformRange(0.75, 1.05)
                local function p(a, rr, z) return { math.cos(a) * rr, math.sin(a) * rr, z } end
                local r0, r1 = r * 1.3, r * 1.58
                StationKit:block(builder, { p(a0, r0, wh), p(a1, r0, wh), p(a1, r1, wh * 0.8), p(a0, r1, wh * 0.8),
                    p(a0, r0, -0.1), p(a1, r0, -0.1), p(a1, r1, -0.1), p(a0, r1, -0.1) })
            end
        end)
        local a = rng:getUniformRange(0, math.pi * 2)
        builder:tagged(builder.Tag.Light + lampOf(ctx), function()
            StationKit:cube(builder, math.cos(a) * r, math.sin(a) * r, h * 0.6, 0.06)
        end)
    else
        for i = 1, 4 do
            local a = (i - 0.5) / 4 * math.pi * 2
            builder:tagged(builder.Tag.Light + StationKit:lightPattern(i, 2), function()
                StationKit:cube(builder, math.cos(a) * r * 1.0, math.sin(a) * r * 1.0, h * 0.6, 0.05)
            end)
        end
    end
    return { up = UP, slots = { { at = { 0, 0, h + 0.12 }, normal = UP, radius = r * 0.55 } } }
end

-- A docking pier: a block on the ground and the style's pier out from it along +x to its berth (a
-- port), green guides round the berth.
function builders.pier(ctx, rng)
    local builder = ctx.builder
    builder:tagged(builder.Tag.Body, function() StationKit:box(builder, 0.6, 0, 0, 0.6, 1.0, 1.0) end)
    StationKit:pier(ctx, 1.1, 0, 0, rng:getUniformRange(5, 8))
    StationKit:bayLights(ctx)
    return { up = OUT, slots = {} }
end

-- A bunker: a low blockhouse half sunk into the rock, its walls leaning in, a band of slit windows on its
-- front, armour plates leant on its walls, a cupola in the style's section on its roof (a socket on it),
-- a short antenna and a lamp by its door.
function builders.bunker(ctx, rng)
    local builder = ctx.builder
    local hx, hy = rng:getUniformRange(1.6, 2.3), rng:getUniformRange(1.1, 1.6)
    local h = rng:getUniformRange(1.1, 1.5)
    local sink = h * rng:getUniformRange(0.35, 0.5)
    local inset = rng:getUniformRange(0.15, 0.3)
    builder:tagged(builder.Tag.Hull, function()
        StationKit:block(builder, {
            { -hx + inset, -hy + inset, h }, { hx - inset, -hy + inset, h }, { hx - inset, hy - inset, h }, { -hx + inset, hy - inset, h },
            { -hx, -hy, 0 }, { hx, -hy, 0 }, { hx, hy, 0 }, { -hx, hy, 0 },
        })
    end)
    local zw = sink + (h - sink) * 0.45
    local wallY = -hy + inset * zw / h
    builder:tagged(builder.Tag.Body, function()
        StationKit:box(builder, 0, wallY - 0.02, zw, hx * rng:getUniformRange(0.5, 0.75), 0.06, 0.08)
    end)
    -- Plates leant on its walls, here and there.
    builder:tagged(builder.Tag.Hull, function()
        for _ = 1, rng:getInt(2, 4) do
            local side = rng:getInt(1, 4)
            local along = rng:getUniformRange(-0.6, 0.6)
            local w = rng:getUniformRange(0.35, 0.6)
            local top = sink + (h - sink) * rng:getUniformRange(0.6, 0.95)
            local half = side < 3 and hx or hy
            local t0, t1 = along - w / half, along + w / half
            -- On side `side`: `t` along it (a share of its half length), `out` off its wall's foot.
            local function p(t, out, z)
                if side == 1 then return { t * hx, -hy - out, z } end
                if side == 2 then return { t * hx, hy + out, z } end
                if side == 3 then return { -hx - out, t * hy, z } end
                return { hx + out, t * hy, z }
            end
            local foot, head, thick = 0.35, 0.02 - inset * top / h, 0.09
            StationKit:block(builder, { p(t0, foot, sink), p(t1, foot, sink), p(t1, head, top), p(t0, head, top),
                p(t0, foot + thick, sink), p(t1, foot + thick, sink), p(t1, head + thick, top), p(t0, head + thick, top) })
        end
    end)
    -- The cupola, off its middle, in the style's section: its socket stands on it.
    local cx, cy = rng:getUniformRange(-0.4, 0.4) * hx, rng:getUniformRange(-0.3, 0.3) * hy
    local cr = rng:getUniformRange(0.45, 0.6)
    builder:tagged(builder.Tag.Hull, function()
        HullForms.drum(builder, ctx.form, h - 0.05, h + 0.4, cr, cr, cx, cy)
    end)
    StationKit:needle(ctx, { hx * 0.6 - inset, -cy * 0.5, h }, { 0, 0, 1 }, rng:getUniformRange(1.2, 2.2), 0.07)
    builder:tagged(builder.Tag.Light + lampOf(ctx), function()
        StationKit:cube(builder, rng:getUniformRange(-0.5, 0.5) * hx, wallY - 0.05, zw + 0.2, 0.06)
    end)
    return { up = UP, sink = sink,
        slots = { { at = { cx, cy, h + 0.4 }, normal = UP, radius = 0.4 } } }
end

-- An antenna cluster: needles of drawn heights and lean on a footing, a small dish tilted on a post, a
-- lamp on the tallest.
function builders.antennas(ctx, rng)
    local builder = ctx.builder
    StationKit:footing(ctx, -0.3, 0.25, 0.7)
    local tallest, tip = 0, { 0, 0, 1 }
    for _ = 1, rng:getInt(3, 5) do
        local a, d = rng:getUniformRange(0, math.pi * 2), rng:getUniformRange(0, 0.5)
        local len = rng:getUniformRange(1.5, 5)
        local dir = norm({ rng:getUniformRange(-0.15, 0.15), rng:getUniformRange(-0.15, 0.15), 1 })
        local at = { math.cos(a) * d, math.sin(a) * d, 0.2 }
        StationKit:needle(ctx, at, dir, len, rng:getUniformRange(0.07, 0.14))
        if len > tallest then
            tallest = len
            tip = { at[1] + dir[1] * len, at[2] + dir[2] * len, at[3] + dir[3] * len }
        end
    end
    local a = rng:getUniformRange(0, math.pi * 2)
    local post = { math.cos(a) * 0.55, math.sin(a) * 0.55, 0.9 }
    StationKit:bar(builder, { post[1], post[2], 0.2 }, post, 0.06)
    local face = norm({ math.cos(a) * 0.8, math.sin(a) * 0.8, rng:getUniformRange(0.3, 1) })
    HullForms.sweep(builder, { post, { post[1] + face[1] * 0.12, post[2] + face[2] * 0.12, post[3] + face[3] * 0.12 },
        { post[1] + face[1] * 0.2, post[2] + face[2] * 0.2, post[3] + face[3] * 0.2 } }, { 0.06, 0.5, 0.56 }, 12)
    builder:tagged(builder.Tag.Light + lampOf(ctx), function()
        StationKit:cube(builder, tip[1], tip[2], tip[3], 0.07)
    end)
    return { up = UP, slots = {} }
end

-- A scrap heap: boxes, girders and broken tube sections of the style's, tumbled into a mound, its foot
-- buried.
function builders.scrap(ctx, rng)
    local builder = ctx.builder
    local R = rng:getUniformRange(1.3, 2.0)
    local H = R * rng:getUniformRange(0.45, 0.7)
    for _ = 1, rng:getInt(9, 15) do
        local a = rng:getUniformRange(0, math.pi * 2)
        local d = R * math.sqrt(rng:getUniform()) * 0.85
        local c = { math.cos(a) * d, math.sin(a) * d, H * (1 - d / R) * rng:getUniformRange(0.3, 1) }
        local u = dirOf(rng)
        local v = norm(cross(u, dirOf(rng)))
        local w = cross(u, v)
        local kind = rng:getUniform()
        local tag = rng:getUniform() < 0.3 and builder.Tag.Inlay or builder.Tag.Hull
        builder:tagged(tag, function()
            if kind < 0.55 then
                StationKit:orientedBox(builder, c, u, v, w, rng:getUniformRange(0.2, 0.7), rng:getUniformRange(0.1, 0.4),
                    rng:getUniformRange(0.05, 0.25))
            elseif kind < 0.8 then
                local l = rng:getUniformRange(0.6, 1.4)
                StationKit:bar(builder, { c[1] - u[1] * l, c[2] - u[2] * l, c[3] - u[3] * l },
                    { c[1] + u[1] * l, c[2] + u[2] * l, c[3] + u[3] * l }, 0.07)
            else
                local l = rng:getUniformRange(0.3, 0.7)
                HullForms.sweep(builder, { { c[1] - u[1] * l, c[2] - u[2] * l, c[3] - u[3] * l },
                    { c[1] + u[1] * l, c[2] + u[2] * l, c[3] + u[3] * l } }, rng:getUniformRange(0.2, 0.4), ctx.style.needles)
            end
        end)
    end
    return { up = UP, slots = {}, sink = H * 0.3 }
end

-- A salvaged hull section: a length of a ship's hull in the style's section lying on its side, half
-- buried, its nose tapering at one end and torn open at the other, frames standing out of the break and
-- its canopy dark.
function builders.hullChunk(ctx, rng)
    local builder = ctx.builder
    local r = rng:getUniformRange(0.9, 1.4)
    local L = rng:getUniformRange(2.6, 4)
    builder:tagged(builder.Tag.Hull, function()
        HullForms.tube(builder, ctx.form, { { 0, r * 0.88 }, { L * 0.1, r }, { L * 0.65, r * 0.95 }, { L, r * 0.3 } })
    end)
    -- Frames out of the break (z = 0): arcs of its ribs, broken off.
    for _ = 1, rng:getInt(3, 5) do
        local a0, span = rng:getUniformRange(-1.2, 1.2), rng:getUniformRange(0.5, 1.3)
        local z = -rng:getUniformRange(0.15, 0.7)
        local pts = {}
        for k = 0, 4 do
            local a = a0 + span * k / 4
            pts[#pts + 1] = { math.cos(a) * r * 0.93, math.sin(a) * r * 0.93, z * (0.4 + 0.6 * k / 4) }
        end
        HullForms.sweep(builder, pts, 0.06, 4)
    end
    -- Plates peeled back from the break.
    for _ = 1, rng:getInt(1, 3) do
        local a = rng:getUniformRange(-1.4, 1.4)
        local out = { math.cos(a), math.sin(a), 0 }
        local c = { out[1] * r * 1.05, out[2] * r * 1.05, -0.15 }
        local v = norm({ out[1] * 0.6, out[2] * 0.6, -1 })
        StationKit:orientedBox(builder, c, { -out[2], out[1], 0 }, v, cross({ -out[2], out[1], 0 }, v),
            rng:getUniformRange(0.25, 0.45), rng:getUniformRange(0.2, 0.4), 0.04)
    end
    -- Its canopy, on its upper side (+x: its up) near the nose.
    builder:tagged(builder.Tag.Canopy, function()
        StationKit:box(builder, r * 0.78, 0, L * 0.72, r * 0.25, r * 0.3, L * 0.1)
    end)
    return { up = OUT, slots = {}, sink = r * rng:getUniformRange(0.85, 1.1) }
end

-- Armour plates bolted to the rock: slabs laid over each other, turned every way, some in the accent
-- (patches), bolt heads along their edges.
function builders.plating(ctx, rng)
    local builder = ctx.builder
    for i = 1, rng:getInt(2, 4) do
        local c = { rng:getUniformRange(-0.8, 0.8), rng:getUniformRange(-0.8, 0.8), 0 }
        local w, d = rng:getUniformRange(0.7, 1.4), rng:getUniformRange(0.5, 1.0)
        local t = rng:getUniformRange(0.08, 0.14)
        local a = rng:getUniformRange(0, math.pi * 2)
        local u, v = { math.cos(a), math.sin(a), 0 }, { -math.sin(a), math.cos(a), 0 }
        c[3] = t + (i - 1) * 0.06
        builder:tagged(rng:getUniform() < 0.3 and builder.Tag.Inlay or builder.Tag.Hull, function()
            StationKit:orientedBox(builder, c, u, v, UP, w, d, t)
        end)
        builder:tagged(builder.Tag.Hull, function()
            for _ = 1, rng:getInt(3, 6) do
                local side = rng:getUniform() < 0.5 and -1 or 1
                local along = rng:getUniformRange(-0.85, 0.85)
                StationKit:cube(builder, c[1] + u[1] * side * w * 0.85 + v[1] * along * d,
                    c[2] + u[2] * side * w * 0.85 + v[2] * along * d, c[3] + t + 0.03, 0.05)
            end
        end)
    end
    return { up = UP, slots = {}, sink = 0.05 }
end

-- Camouflage netting: a crumpled sheet draped over poles and down to the ground at its edges, crates
-- under it.
function builders.camo(ctx, rng)
    local builder = ctx.builder
    local hx, hy = rng:getUniformRange(1.4, 2.1), rng:getUniformRange(1.2, 1.8)
    local H = rng:getUniformRange(0.6, 1.0)
    local poles = {}
    for i = 1, rng:getInt(2, 3) do
        poles[i] = { rng:getUniformRange(-0.5, 0.5) * hx, rng:getUniformRange(-0.5, 0.5) * hy, H * rng:getUniformRange(0.75, 1) }
    end
    builder:tagged(builder.Tag.Hull, function()
        for _ = 1, rng:getInt(2, 4) do
            local s = rng:getUniformRange(0.2, 0.35)
            StationKit:box(builder, rng:getUniformRange(-0.5, 0.5) * hx, rng:getUniformRange(-0.5, 0.5) * hy, s, s * 1.4, s, s)
        end
        for _, p in ipairs(poles) do StationKit:bar(builder, { p[1], p[2], 0 }, { p[1], p[2], p[3] - 0.04 }, 0.04) end
    end)
    local N, t = 10, 0.03
    local reach = math.max(hx, hy) * 0.95
    local function height(x, y)
        local edge = math.min(1 - math.abs(x) / hx, 1 - math.abs(y) / hy)
        local top = 0
        for _, p in ipairs(poles) do
            local d = math.sqrt((x - p[1]) ^ 2 + (y - p[2]) ^ 2) / reach
            top = math.max(top, p[3] * math.max(0, 1 - d * d))
        end
        return math.max(0, math.min(top, edge * H * 2.5))
    end
    local top, bottom = {}, {}
    builder:tagged(builder.Tag.Hull, function()
        for j = 0, N do
            for i = 0, N do
                local x, y = (i / N * 2 - 1) * hx, (j / N * 2 - 1) * hy
                local inner = i > 0 and i < N and j > 0 and j < N
                local z = height(x, y) + (inner and rng:getUniformRange(-0.05, 0.05) or 0)
                top[j * (N + 1) + i] = builder:vertex(x, y, z + t)
                bottom[j * (N + 1) + i] = builder:vertex(x, y, z)
            end
        end
    end)
    for j = 0, N - 1 do
        for i = 0, N - 1 do
            local a, b, c, d = j * (N + 1) + i, j * (N + 1) + i + 1, (j + 1) * (N + 1) + i + 1, (j + 1) * (N + 1) + i
            builder:tri(top[a], top[b], top[c])
            builder:tri(top[a], top[c], top[d])
            builder:tri(bottom[a], bottom[c], bottom[b])
            builder:tri(bottom[a], bottom[d], bottom[c])
        end
    end
    return { up = UP, slots = {}, sink = 0.02 }
end

-- Container stacks: rows of freight containers one to three high, a few gone from the top, each a
-- little askew, in the hull's colour or the accent; a girder walkway across the top and a lamp.
function builders.containers(ctx, rng)
    local builder = ctx.builder
    local cl = rng:getUniformRange(0.9, 1.2)
    local ch = cl * 0.38
    local cols, rows = rng:getInt(2, 3), rng:getInt(1, 2)
    local highest = ch * 2
    for i = 1, cols do
        for j = 1, rows do
            local layers = rng:getInt(1, 3)
            for k = 1, layers do
                local skew = rng:getUniformRange(-0.06, 0.06)
                local tag = rng:getUniform() < 0.45 and builder.Tag.Inlay or builder.Tag.Hull
                local c = { (i - (cols + 1) / 2) * ch * 2.15, (j - (rows + 1) / 2) * cl * 2.1 + rng:getUniformRange(-0.1, 0.1) * cl,
                    ch * (2 * k - 1) }
                builder:tagged(tag, function()
                    StationKit:orientedBox(builder, c, { math.cos(skew), math.sin(skew), 0 }, { -math.sin(skew), math.cos(skew), 0 },
                        UP, ch * 0.95, cl * 0.97, ch * 0.95)
                end)
                highest = math.max(highest, ch * 2 * k)
            end
        end
    end
    local x = (cols + 1) / 2 * ch * 2.15
    StationKit:bar(builder, { -x, 0, highest + 0.05 }, { x, 0, highest + 0.05 }, 0.05)
    StationKit:bar(builder, { x, 0, 0 }, { x, 0, highest + 0.05 }, 0.05)
    builder:tagged(builder.Tag.Light + lampOf(ctx), function()
        StationKit:cube(builder, x, 0, highest + 0.15, 0.06)
    end)
    return { up = UP, slots = {} }
end

-- A conveyor gallery: an enclosed belt from its head house high on trestles down into the rock, stripes
-- at its head, a work lamp on the house.
function builders.conveyor(ctx, rng)
    local builder = ctx.builder
    local L = rng:getUniformRange(4, 6)
    local h0 = rng:getUniformRange(0.9, 1.4)
    local d = rng:getUniformRange(0.5, 0.8)
    local w, hh = 0.3, 0.24
    local a, b = { -L / 2, 0, h0 }, { L / 2, 0, -d }
    builder:tagged(builder.Tag.Hull, function()
        HullForms.beam(builder, a, b, w, hh)
        StationKit:box(builder, -L / 2 - 0.35, 0, h0 + 0.1, 0.5, 0.5, 0.55)
    end)
    for k = 1, 3 do
        local t = k / 4.5
        local x, z = a[1] + (b[1] - a[1]) * t, a[3] + (b[3] - a[3]) * t
        if z > 0.35 then
            for _, side in ipairs({ -1, 1 }) do
                StationKit:bar(builder, { x, side * w * 0.9, z - hh }, { x, side * w * 1.7, 0 }, 0.05)
            end
        end
    end
    StationKit:stripes(builder, { -L / 2 - 0.85, -0.52, 0.05 }, { -L / 2 - 0.85, 0.52, 0.05 }, { 0, 0, 1 }, { -1, 0, 0 },
        0.9, 0.04, 6)
    builder:tagged(builder.Tag.Light + lampOf(ctx), function()
        StationKit:cube(builder, -L / 2 - 0.35, 0, h0 + 0.75, 0.09)
    end)
    return { up = UP, slots = {}, sink = d + hh }
end

-- A pipe run: two or three pipes arching over the rock on bents, diving into it at both ends.
function builders.pipes(ctx, rng)
    local builder = ctx.builder
    local L = rng:getUniformRange(3.5, 5.5)
    local n = rng:getInt(2, 3)
    local arch = rng:getUniformRange(0.5, 0.9)
    local d = 0.45
    local function z(t) return -d + (arch + d) * math.sin(math.pi * t) ^ 0.35 end
    for i = 1, n do
        local y = (i - (n + 1) / 2) * 0.34
        local pts = {}
        for k = 0, 10 do pts[#pts + 1] = { -L / 2 + L * k / 10, y, z(k / 10) } end
        builder:tagged(i == 1 and builder.Tag.Inlay or builder.Tag.Hull, function()
            HullForms.sweep(builder, pts, rng:getUniformRange(0.08, 0.12), 8)
        end)
    end
    local span = (n + 1) / 2 * 0.34
    for _, t in ipairs({ 0.3, 0.7 }) do
        local x, top = -L / 2 + L * t, z(t) - 0.12
        StationKit:bar(builder, { x, -span, 0 }, { x, -span, top }, 0.05)
        StationKit:bar(builder, { x, span, 0 }, { x, span, top }, 0.05)
        StationKit:bar(builder, { x, -span, top }, { x, span, top }, 0.05)
    end
    return { up = UP, slots = {}, sink = d + 0.12 }
end

-- An ore hopper: a bin in the style's section, wide at its top and narrowing to its chute, on four legs,
-- a band in the accent round its rim, a work lamp on a post.
function builders.hopper(ctx, rng)
    local builder = ctx.builder
    local top = rng:getUniformRange(1.0, 1.35)
    local zLeg = rng:getUniformRange(1.0, 1.4)
    local depth = rng:getUniformRange(1.0, 1.4)
    builder:tagged(builder.Tag.Hull, function()
        HullForms.tube(builder, ctx.form, { { zLeg, 0.28 }, { zLeg + depth * 0.7, top }, { zLeg + depth, top } })
    end)
    builder:tagged(builder.Tag.Inlay, function()
        HullForms.tube(builder, ctx.form, { { zLeg + depth * 0.8, top * 1.03 }, { zLeg + depth * 0.94, top * 1.03 } })
    end)
    for i = 1, 4 do
        local a = (i - 0.5) / 4 * math.pi * 2
        StationKit:bar(builder, { math.cos(a) * top * 0.7, math.sin(a) * top * 0.7, zLeg + depth * 0.7 },
            { math.cos(a) * top * 0.95, math.sin(a) * top * 0.95, 0 }, 0.07)
    end
    local a = rng:getUniformRange(0, math.pi * 2)
    StationKit:bar(builder, { 0, 0, zLeg }, { math.cos(a) * top * 1.3, math.sin(a) * top * 1.3, zLeg * 0.35 }, 0.12)
    local post = { -math.sin(a) * top * 1.1, math.cos(a) * top * 1.1 }
    StationKit:bar(builder, { post[1], post[2], 0 }, { post[1], post[2], zLeg + depth + 0.5 }, 0.05)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Work, function()
        StationKit:cube(builder, post[1], post[2], zLeg + depth + 0.6, 0.1)
    end)
    return { up = UP, slots = {} }
end

-- A floodlight mast: a lattice mast on a footing, a bar across its top with work lights facing one way.
function builders.floodMast(ctx, rng)
    local builder = ctx.builder
    local H = rng:getUniformRange(3.5, 5.5)
    StationKit:footing(ctx, -0.3, 0.2, 0.5)
    StationKit:lattice(ctx, { 0, 0, 0.1 }, { 0, 0, H }, 0.18, 0.035)
    local a = rng:getUniformRange(0, math.pi * 2)
    local u, v = { math.cos(a), math.sin(a), 0 }, { -math.sin(a), math.cos(a), 0 }
    builder:tagged(builder.Tag.Hull, function()
        StationKit:orientedBox(builder, { 0, 0, H + 0.1 }, u, v, UP, 0.6, 0.15, 0.12)
    end)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Work, function()
        for k = -1, 1 do
            StationKit:cube(builder, u[1] * k * 0.4 - v[1] * 0.18, u[2] * k * 0.4 - v[2] * 0.18, H + 0.1, 0.11)
        end
    end)
    return { up = UP, slots = {} }
end

BaseModules.KINDS = { "hab", "tower", "tanks", "smelter", "reactor", "antenna", "battery", "pier", "bunker",
    "antennas", "scrap", "hullChunk", "plating", "camo", "containers", "conveyor", "pipes", "hopper", "floodMast" }

---Builds a module of `kind` into `builder` (empty, its own) from `rng`, in the style's `form`, in the
---base's `look` ({lamp, rough}: its lamps' `HullBuilder.Light` pattern, how rough it is 0..1).
---@param kind string One of `KINDS`
---@param builder HullBuilder
---@param rng RNG
---@param form string A `StationKit.STYLES` key
---@param look table|nil
---@return BaseModuleInfo|nil info Nil for a kind there is none of
function BaseModules:build(kind, builder, rng, form, look)
    local build = builders[kind]
    if not build then return nil end
    local ctx = StationKit:context(builder, rng, form, 10, 1)
    ctx.look = look or {}
    return build(ctx, rng)
end

---A fresh builder for a module in the style's `form`: its sockets' pads in that form.
---@param form string
---@return HullBuilder
function BaseModules:builder(form)
    local builder = HullBuilder()
    builder.mountForm = form
    return builder
end

return BaseModules()
