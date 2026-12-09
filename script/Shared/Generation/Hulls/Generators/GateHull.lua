-- A jump gate, built as the ships and stations of its style are (ai/inter-system-travel.md, section
-- 2.6): a ring round the mouth a ship flies through, emitters round the mouth's inner edge, a control
-- block on the ring, machinery behind it (capacitors and radiators), and lit pylons out in front that
-- mark the approach. Each style builds these of its own shapes, so a faction's gates read as one with
-- its ships and stations:
--   industrial  a segmented octagonal frame of trusses and drums, a boxy control block, lattice pylons;
--   crystalline a ring of diamond segments, a shard for its hub, crystal markers along the approach;
--   organic     a grown, lobed torus, a pod on a stalk, glowing stalks along the approach;
--   ancient     a massive square arch banded with inlay, towers at its corners, monoliths in front.
--
-- Its axis is z: the front (-z, the engine's forward) faces the system; a ship leaving flies through the
-- mouth toward +z, one arriving comes out of it toward -z. `size` (1..3) scales the mouth against the
-- rest (a trunk route's gate takes capitals); `state` changes the same design: "building" leaves part
-- of the ring open in scaffolding, "damaged" breaks a few segments, "derelict" more and dark, "closed"
-- shutters the mouth.
--
-- The generator marks the mouth as the hull's first port (its centre, and the axis out of the front)
-- and the rim of the mouth as the second (the mouth's radius is their distance), then the queue's
-- slots along the approach. Emitters and pylon lights are tagged `Engine`, so they glow; the control
-- block and towers are tagged `Body`, so they have windows.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")

---@class GateHull
---@overload fun(self: GateHull): GateHull class internal
---@overload fun(): GateHull class external
local GateHull = Class("GateHull", function(self)
    self.id = "gate"
end)

-- What each style builds its gate of: the ring's segments and section, the hub, the pylons.
local STYLES = {
    industrial = { segments = 8, ring = "truss", hub = "block", pylon = "lattice" },
    crystalline = { segments = 12, ring = "crystal", hub = "shard", pylon = "crystal" },
    organic = { segments = 0, ring = "grown", hub = "pod", pylon = "stalk" },
    ancient = { segments = 4, ring = "arch", hub = "tower", pylon = "monolith" },
}

-- The mouth's radius by size, and the ring's thickness against it.
local MOUTH = { 10, 14, 20 }
local RING_SHARE = 0.16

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

---The ring: segments round the mouth (or a whole torus), at z = 0, mouth radius `R`.
local function buildRing(ctx)
    local b, rng, R, style = ctx.builder, ctx.rng, ctx.R, ctx.style
    local t = R * RING_SHARE
    if style.ring == "grown" then
        -- A grown ring is one torus; a broken one is never grown whole.
        if ctx.state == "building" or ctx.state == "derelict" then
            local arcs = 16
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
        else
            b:tagged(b.Tag.Body, function() HullForms.ring(b, 0, R + t, t, t * 1.3, 16, true, 1) end)
        end
        return
    end
    local count = style.segments
    local gone = broken(rng, count, ctx.state)
    local corners = {}
    for k = 0, count - 1 do
        local a = (k + 0.5) / count * math.pi * 2
        -- An arch's corners lie on a square: its sides are straight.
        local rr = (style.ring == "arch") and (R + t) * math.sqrt(2) or R + t
        corners[k + 1] = { math.cos(a) * rr, math.sin(a) * rr }
    end
    for k = 1, count do
        local p, q = corners[k], corners[k % count + 1]
        if not gone[k] then
            if style.ring == "truss" then
                -- Two beams, front and back, joined by struts: a truss.
                for _, z in ipairs({ -t * 0.6, t * 0.6 }) do
                    HullForms.beam(b, { p[1], p[2], z }, { q[1], q[2], z }, t * 0.35, t * 0.35)
                end
                for j = 0, 3 do
                    local s = j / 3
                    local x, y = p[1] + (q[1] - p[1]) * s, p[2] + (q[2] - p[2]) * s
                    HullForms.beam(b, { x, y, -t * 0.6 }, { x, y, t * 0.6 }, t * 0.15, t * 0.15)
                end
            elseif style.ring == "crystal" then
                -- A diamond segment between two corners: thick in the middle, pointed at its ends.
                local mx, my = (p[1] + q[1]) / 2, (p[2] + q[2]) / 2
                HullForms.sweep(b, { { p[1], p[2], 0 }, { mx, my, 0 }, { q[1], q[2], 0 } }, { t * 0.25, t * 1.1, t * 0.25 }, 6)
            else
                -- An arch's side: a massive block banded with inlay.
                HullForms.beam(b, { p[1], p[2], 0 }, { q[1], q[2], 0 }, t * 0.9, t * 1.2)
                b:tagged(b.Tag.Inlay, function()
                    HullForms.beam(b, { p[1], p[2], -t * 1.25 }, { q[1], q[2], -t * 1.25 }, t * 0.92, t * 0.08)
                end)
            end
        elseif ctx.state == "building" then
            -- Scaffolding where the ring is still open: a thin frame.
            HullForms.beam(b, { p[1], p[2], 0 }, { q[1], q[2], 0 }, t * 0.08, t * 0.08)
        end
        -- The joints: drums on a truss, towers on an arch, nothing on crystal (its points meet).
        if style.ring == "truss" then
            b:tagged(b.Tag.Body, function()
                HullForms.drum(b, "industrial", -t * 1.1, t * 1.1, t * 0.55, t * 0.55, p[1], p[2])
            end)
        elseif style.ring == "arch" then
            b:tagged(b.Tag.Body, function()
                HullForms.drum(b, "ancient", -t * 1.6, t * 1.6, t * 1.3, t * 1.3, p[1], p[2])
            end)
        end
    end
end

---Emitters round the mouth's inner edge, pointing in: they glow.
local function buildEmitters(ctx)
    local b, R, t = ctx.builder, ctx.R, ctx.R * RING_SHARE
    local n = ctx.style.segments > 0 and ctx.style.segments * 2 or 16
    if ctx.state == "derelict" then return end
    b:tagged(b.Tag.Engine, function()
        for k = 0, n - 1 do
            local a = k / n * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            HullForms.beam(b, { c * (R + t * 0.2), s * (R + t * 0.2), 0 }, { c * (R - t * 0.25), s * (R - t * 0.25), 0 },
                t * 0.12, t * 0.12)
        end
    end)
end

---The control block on top of the ring.
local function buildHub(ctx)
    local b, rng, R, t, hub = ctx.builder, ctx.rng, ctx.R, ctx.R * RING_SHARE, ctx.style.hub
    local top = R + t * 1.8
    b:tagged(b.Tag.Body, function()
        if hub == "block" then
            HullForms.beam(b, { 0, top, -t * 1.4 }, { 0, top, t * 1.4 }, t * 1.3, t * 0.9)
            HullForms.beam(b, { 0, top + t * 0.9, -t * 0.6 }, { 0, top + t * 1.9, -t * 0.6 }, t * 0.5, t * 0.5)
        elseif hub == "shard" then
            HullForms.sweep(b, { { 0, top - t, 0 }, { 0, top + t * 1.5, 0 }, { 0, top + t * 4, 0 } }, { t * 0.9, t * 0.7, t * 0.05 }, 6)
        elseif hub == "pod" then
            HullForms.sweep(b, HullForms.path({ 0, R + t, 0 }, { 0, top + t * 1.5, -t }, 4, { t * 0.6, 0, 0 }), t * 0.35, 10)
            HullForms.tube(b, "organic", { { -t * 2.4, t * 0.2 }, { -t * 1.8, t * 1.2 }, { -t * 0.2, t * 1.4 }, { t * 0.6, t * 0.4 } }, 0, top + t * 1.5)
        else
            HullForms.drum(b, "ancient", -t * 1.2, t * 1.2, t * 1.6, t * 1.6, 0, top + t * 0.4)
            HullForms.drum(b, "ancient", -t * 0.8, t * 0.8, t * 1.1, t * 1.1, 0, top + t * 2.2)
        end
    end)
    -- Antennas on the block.
    for _ = 1, rng:getInt(1, 3) do
        local x = rng:getUniformRange(-t, t)
        HullForms.beam(b, { x, top + t, 0 }, { x, top + t * rng:getUniformRange(3, 5), 0 }, t * 0.05, t * 0.05)
    end
end

---Machinery behind the ring: capacitors and radiators on short struts.
local function buildMachinery(ctx)
    local b, rng, R, t, form = ctx.builder, ctx.rng, ctx.R, ctx.R * RING_SHARE, ctx.form
    local n = rng:getInt(3, 4)
    local turn = rng:getUniform() * math.pi * 2
    for k = 1, n do
        local a = turn + k / n * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        local r = R + t
        local back = t * rng:getUniformRange(2.5, 4)
        HullForms.beam(b, { c * r, s * r, t }, { c * r, s * r, back }, t * 0.2, t * 0.2)
        b:tagged(b.Tag.Body, function()
            HullForms.drum(b, form, back, back + t * rng:getUniformRange(2, 3), t * 0.8, t * 0.8, c * r, s * r)
        end)
        -- A radiator fin out from the capacitor.
        if form ~= "organic" then
            HullForms.beam(b, { c * r, s * r, back + t }, { c * (r + t * 3), s * (r + t * 3), back + t }, t * 0.05, t * 1.2)
        end
    end
end

---The pylons out in front, in pairs, their tips lit: they mark the approach. Returns the z of each
---pair (the queue's slots lie between them, on the axis).
local function buildPylons(ctx)
    local b, rng, R, t, pylon = ctx.builder, ctx.rng, ctx.R, ctx.R * RING_SHARE, ctx.style.pylon
    local count, zs = rng:getInt(2, 3), {}
    local lit = ctx.state ~= "derelict" and ctx.state ~= "closed"
    for k = 1, count do
        local z = -R * (0.9 + 0.8 * k)
        zs[k] = z
        for _, side in ipairs({ -1, 1 }) do
            local x = side * R * 0.85
            if pylon == "lattice" then
                HullForms.beam(b, { x, -R * 0.4, z }, { x, R * 0.4, z }, t * 0.12, t * 0.12)
                HullForms.beam(b, { x - t * 0.4, 0, z }, { x + t * 0.4, 0, z }, t * 0.08, t * 0.08)
            elseif pylon == "crystal" then
                HullForms.sweep(b, { { x, -R * 0.45, z }, { x, 0, z }, { x, R * 0.45, z } }, { t * 0.05, t * 0.4, t * 0.05 }, 6)
            elseif pylon == "stalk" then
                HullForms.sweep(b, HullForms.path({ x, -R * 0.5, z }, { x, R * 0.4, z }, 5, { side * t, 0, 0 }), t * 0.18, 8)
            else
                HullForms.beam(b, { x, -R * 0.5, z }, { x, R * 0.3, z }, t * 0.45, t * 0.45)
            end
            if lit then
                b:tagged(b.Tag.Engine, function()
                    HullForms.beam(b, { x, R * 0.42, z - t * 0.15 }, { x, R * 0.42, z + t * 0.15 }, t * 0.18, t * 0.18)
                end)
            end
        end
    end
    return zs
end

---The shutters across a closed gate's mouth: petals of an iris (or blast doors, on an arch).
local function buildShutters(ctx)
    local b, R, t = ctx.builder, ctx.R, ctx.R * RING_SHARE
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
    local ctx = { builder = builder, rng = rng, form = form, style = STYLES[form] or STYLES.industrial,
        R = MOUTH[size], state = state }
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
