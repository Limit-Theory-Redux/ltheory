-- The pieces a station is built of (`StationHull`; doc/script/station-generators.md): a spire segment, a
-- deck, a needle, a docking pier, a habitat ring, a hanging pod, a reactor, radiator fins, a tank
-- cluster, a smelter block, a radar, machinery and lights, the weapon hardpoints on the decks, and the
-- pieces a base on a rock adds (a footing, a strut, blocks, lattices, hazard stripes, and the entrances
-- cut into a cave's throat: a blast door, a hangar slot, a mine's headframe). Each
-- builds on its own in its local frame through a `HullBuilder` (`part`, `socket`, `port`), in the shape
-- of the context's style, and returns the footprint of what it added: {min, max, center, radius}, the
-- box of its vertices and the sphere about it (nil when it added none). A piece draws from the
-- context's random stream in the order of its code; a station composed of them in one order draws the
-- same as one built in one piece.
--
-- A context (`StationKit:context`) holds what the pieces share: the builder, the random stream, the
-- form and its style, the station's height `H` and the spire's girth scale `R`.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local tube, beam, drum, sweep, path, ring =
    HullForms.tube, HullForms.beam, HullForms.drum, HullForms.sweep, HullForms.path, HullForms.ring

---@class StationKit
---@field STYLES table<string, table> What each form builds its station of
---@field PIER_REACH table<string, number[]> How far a pier's end reaches along the spire, in R
---@overload fun(self: StationKit): StationKit class internal
---@overload fun(): StationKit class external
local StationKit = Class("StationKit", function() end)

-- What each style builds its station of.
local STYLES = {
    industrial = { segment = "drum", deck = "drum", ringSides = 16, ringBevel = 0.5, pier = "truss", needles = 8,
        ringNeedles = true },
    crystalline = { segment = "crystal", deck = "lens", ringSides = 6, ringBevel = 1, pier = "shard", needles = 6,
        ringNeedles = true },
    organic = { segment = "lobe", deck = "dome", ringSides = 16, ringBevel = 1, pier = "stalk", needles = 10,
        lumpy = true },
    ancient = { segment = "terrace", deck = "terrace", ringSides = 4, ringBevel = 0.2, pier = "bridge", needles = 8,
        squareRing = true },
}
-- How far a pier's end reaches along the spire, in R: toward -z, toward +z, and to either side of it.
local PIER_REACH = { truss = { 0.7, 0.7, 1.6 }, shard = { 1.7, 1.7, 1.0 }, stalk = { 1.3, 1.3, 1.1 },
    bridge = { 3.8, 1.4, 1.3 } }
StationKit.STYLES, StationKit.PIER_REACH = STYLES, PIER_REACH

---The box of the vertices the builder has past `first` and the sphere about it.
---@param builder HullBuilder
---@param first integer How many vertices it had before
---@return table|nil footprint {min = {x, y, z}, max = {x, y, z}, center = {x, y, z}, radius}
local function footprintSince(builder, first)
    local vs = builder.vertices
    if #vs <= first then return nil end
    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for i = first + 1, #vs do
        local v = vs[i]
        minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
        minY, maxY = math.min(minY, v[2]), math.max(maxY, v[2])
        minZ, maxZ = math.min(minZ, v[3]), math.max(maxZ, v[3])
    end
    local dx, dy, dz = maxX - minX, maxY - minY, maxZ - minZ
    return { min = { minX, minY, minZ }, max = { maxX, maxY, maxZ },
        center = { (minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2 },
        radius = math.sqrt(dx * dx + dy * dy + dz * dz) / 2 }
end

-- Other kits (`CargoKit`) report their pieces' footprints the same way.
StationKit.footprintSince = footprintSince

---The context the pieces share.
---@param builder HullBuilder
---@param rng RNG
---@param form string A key of `STYLES` (industrial when unknown)
---@param H number The station's height
---@param R number The spire's girth scale
---@return table ctx {builder, rng, form, style, H, R}, and `skin` once its user sets it: the surface
---(`HullSkin`) its segments, decks and footings are then plated with
function StationKit:context(builder, rng, form, H, R)
    return { builder = builder, rng = rng, form = form, style = STYLES[form] or STYLES.industrial, H = H, R = R }
end

-- The faces of what a kit with a skin plates: a segment's decks between armour and machinery, a deck's rim of
-- windows, a footing's ribs.
local function row(w, kind, o)
    o = o or {}
    o.w, o.kind = w, kind
    return o
end
local FACES = {
    segment = {
        { row(1, "plate", { length = 26, across = 1 }), row(0.8, "windows", { across = 2 }),
            row(1, "plate", { length = 26, across = 1 }) },
        { row(1, "step", { length = 30, height = 2.5, run = 60 }), row(0.5, "trench", { depth = 3, pitch = 24 }) },
    },
    deck = { { row(1, "plate", { length = 24, across = 1 }), row(0.7, "windows", { across = 2, lit = 0.75 }) } },
    footing = { { row(1, "ribs", { pitch = 9, depth = 2, height = 1 }) },
        { row(1, "plate", { length = 22, across = 1 }) } },
}

---Whether the kit plates its round parts (`ctx.skin`): `what` (a key of `FACES`) through `profile` ({z, r} each).
local function plated(ctx, what, profile, cx, cy)
    if not ctx.skin then return false end
    ctx.skin:drum(profile, HullShapes:formSection(ctx.form), FACES[what],
        { x = cx, y = cy, k = what == "segment" and 14 or 6 })
    return true
end

---A spire segment from `z0` to `z1`, radius `r`, in the style's shape, on the axis or round `cx`, `cy` (a
---module beside the spire).
---@return table profile {z, r} points
---@return table|nil footprint
function StationKit:segment(ctx, z0, z1, r, cx, cy)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    local first = #builder.vertices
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
        profile = { { z0 + L * 0.03, r * 0.8 }, { z0 + L * 0.03 + c, r }, { z1 - L * 0.03 - c, r },
            { z1 - L * 0.03, r * 0.8 } }
    end
    if plated(ctx, "segment", profile, cx, cy) then return profile, footprintSince(builder, first) end
    tube(builder, form, profile, cx, cy)
    if style.segment == "terrace" then
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { z0 + L * 0.15, r * 1.04 }, { z0 + L * 0.22, r * 1.04 } }, cx, cy)
        end)
    end
    return profile, footprintSince(builder, first)
end

---A deck round the spire at `zc`: radius `r`, half height `h`, in the style's shape (lit decks).
---@return table|nil footprint
function StationKit:deck(ctx, zc, h, r)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    local first = #builder.vertices
    if plated(ctx, "deck", { { zc - h, r * 0.62 }, { zc - h * 0.45, r }, { zc + h * 0.45, r },
        { zc + h, r * 0.7 } }) then
        return footprintSince(builder, first)
    end
    builder:tagged(builder.Tag.Body, function()
        if style.deck == "lens" then
            tube(builder, form,
                { { zc - h, r * 0.45 }, { zc - h * 0.2, r }, { zc + h * 0.2, r }, { zc + h, r * 0.45 } })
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
    return footprintSince(builder, first)
end

---A needle from `a` along `dir` (unit), `len` long, base radius `r`, in the style's sides.
---@return table|nil footprint
function StationKit:needle(ctx, a, dir, len, r)
    local first = #ctx.builder.vertices
    local b = { a[1] + dir[1] * len, a[2] + dir[2] * len, a[3] + dir[3] * len }
    local m = { a[1] + dir[1] * len * 0.3, a[2] + dir[2] * len * 0.3, a[3] + dir[3] * len * 0.3 }
    local sides = ctx.style.needles
    if ctx.form == "crystalline" then
        ctx.builder:tagged(ctx.builder.Tag.Canopy, function()
            sweep(ctx.builder, { a, m, b }, { r, r * 0.6, r * 0.04 }, sides)
        end)
    else
        sweep(ctx.builder, { a, m, b }, { r, r * 0.55, r * 0.15 }, sides)
    end
    return footprintSince(ctx.builder, first)
end

---A cube of half-size `h` round x, y, z (a light).
function StationKit:cube(builder, x, y, z, h)
    builder:panel({ x - h, y, z, 0, h, h }, { x + h, y, z, 0, h, h })
end

---A box of half sizes `sx`, `sy`, `sz` round x, y, z (machinery, a light).
function StationKit:box(builder, x, y, z, sx, sy, sz)
    builder:panel({ x - sx, y, z, 0, sy, sz }, { x + sx, y, z, 0, sy, sz })
end

---The pattern of the `i`th of a row of lights: every `every`th a beacon, red and amber by turns.
function StationKit:lightPattern(i, every)
    if i % every ~= 0 then return HullBuilder.Light.Steady end
    return (i / every) % 2 == 1 and HullBuilder.Light.Red or HullBuilder.Light.Amber
end

---`n` boxes of machinery: each at the angle drawn and the place `place` gives for it (x, y, z and which way
---up from there), of drawn sizes.
function StationKit:scatter(ctx, n, place)
    local rng, R, builder = ctx.rng, ctx.R, ctx.builder
    local first = #builder.vertices
    for _ = 1, n do
        local a = rng:getUniformRange(0, math.pi * 2)
        local x, y, z, up = place(a)
        local w, d = R * rng:getUniformRange(0.08, 0.28), R * rng:getUniformRange(0.08, 0.28)
        local h = R * rng:getUniformRange(0.06, 0.3)
        self:box(builder, x, y, z + up * h, w, d, h)
    end
    return footprintSince(builder, first)
end

---A docking pier from `root` out along angle `a` at height `z`, `len` long; marks its port. With `mouth`
---{w, h, d} it ends in a hangar (`hangar`) `d` deep whose mouth, `w` across and `h` high, is the port, and
---the pier is the connector to it, in the style's shape: an enclosed corridor braced by booms, a shard, a
---curving stalk, a massive bridge. The port records its mouth's half sizes (`hw`, `hh`).
---@param rootR number The radius it starts at
---@param mouth table|nil {w, h, d}
---@return table|nil footprint
function StationKit:pier(ctx, rootR, a, z, len, mouth)
    local builder, form, style, R, rng = ctx.builder, ctx.form, ctx.style, ctx.R, ctx.rng
    local first = #builder.vertices
    local c, s = math.cos(a), math.sin(a)
    local root, tipR = { c * rootR, s * rootR, z }, rootR + len
    local tip = { c * tipR, s * tipR, z }
    if mouth then
        local back = tipR - mouth.d
        local to = { c * back, s * back, z }
        if style.pier == "truss" then
            builder:tagged(builder.Tag.Body, function()
                beam(builder, root, to, R * 0.32, mouth.h * 0.3)
            end)
            for _, side in ipairs({ -1, 1 }) do
                local dz = side * mouth.h * 0.42
                beam(builder, { root[1], root[2], z + dz }, { to[1], to[2], z + dz }, R * 0.07, R * 0.07)
            end
        elseif style.pier == "shard" then
            sweep(builder, path(root, to, 4), { R * 0.5, R * 0.46, R * 0.42, R * 0.4, R * 0.42 }, 6)
        elseif style.pier == "stalk" then
            local L = back - rootR
            local bow = { -s * L * 0.1, c * L * 0.1, (rng:getUniform() < 0.5 and -1 or 1) * L * 0.08 }
            sweep(builder, path(root, to, 8, bow),
                { R * 0.5, R * 0.42, R * 0.36, R * 0.32, R * 0.3, R * 0.3, R * 0.32, R * 0.36, R * 0.42 }, 10)
        else
            beam(builder, root, to, R * 0.5, R * 0.35)
        end
        self:hangar(ctx, a, z, back, tipR, mouth.w, mouth.h)
        builder:port(c * tipR, s * tipR, z, c, s, 0)
        local port = builder.ports[#builder.ports]
        port.hw, port.hh = mouth.w / 2, mouth.h / 2
        return footprintSince(builder, first)
    end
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
            beam(builder, { tip[1] + px * w, tip[2] + py * w, z }, { tip[1] - px * w, tip[2] - py * w, z },
                R * 0.3, R * 0.5)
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
            tube(builder, form,
                { { z - pr * 1.8, pr * 0.12 }, { z - pr * 0.4, pr }, { z + pr * 0.4, pr },
                    { z + pr * 1.8, pr * 0.12 } },
                tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    elseif style.pier == "stalk" then
        local bow = { -s * len * 0.15, c * len * 0.15, (rng:getUniform() < 0.5 and -1 or 1) * len * 0.12 }
        sweep(builder, path(root, tip, 8, bow),
            { R * 0.5, R * 0.4, R * 0.33, R * 0.28, R * 0.26, R * 0.26, R * 0.28, R * 0.32, R * 0.36 }, 10)
        local pr = R * 1.0
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { z - pr * 1.2, pr * 0.2 }, { z - pr * 0.7, pr * 0.9 }, { z, pr },
                { z + pr * 0.7, pr * 0.9 }, { z + pr * 1.2, pr * 0.2 } }, tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    else
        -- A massive bridge to a block, towers on the block.
        beam(builder, root, tip, R * 0.5, R * 0.35)
        local br = R * 1.1
        builder:tagged(builder.Tag.Body, function()
            drum(builder, form, z - br * 1.2, z + br * 1.2, br, br, tip[1], tip[2])
        end)
        for _, side in ipairs({ -1, 1 }) do
            local e = { tip[1] + -s * br * 0.55 * side, tip[2] + c * br * 0.55 * side, z - br * 1.2 }
            beam(builder, e, { e[1], e[2], e[3] - R * rng:getUniformRange(1.2, 2.4) }, R * 0.2, R * 0.2)
        end
        mouth = tipR + br * 1.2
    end
    builder:port(c * mouth, s * mouth, z, c, s, 0)
    return footprintSince(builder, first)
end

---The moving part of a habitat ring `hab` {z, r, tr, th}, number `k`: it turns on its spokes about the spire
---(a moving part: `StationMotionSystem` spins it), how hard it pulls at its rim (g) and which way from the
---station's seed (no draw of the generator's own). Sets `hab.part`; none for a square ring, which stands still.
function StationKit:habitatPart(ctx, seed, k, hab)
    local h = RNG.Create(seed + 7919 * k):getUniform()
    -- Only a round ring turns: spin gravity needs a floor that stays level as it turns. A square one
    -- stands still (no part: it is built into the hull).
    if ctx.style.squareRing then
        hab.part = nil
        return nil
    end
    hab.part = ctx.builder:part({ 0, 0, hab.z }, { 0, 0, 1 },
        { kind = "ring", gravity = 0.3 + 0.7 * h, sign = h < 0.5 and 1 or -1 })
    return hab.part
end

---A habitat ring `hab` {z, r, tr, th, part, bare} in its moving part: the ring, `spokes` spokes rooted at
---radius `inner` from the angle `turn`, and the needles on the ring's faces where the style has them and
---the ring is not `bare`.
---@return table|nil footprint
function StationKit:habitat(ctx, hab, spokes, turn, inner)
    local builder, style, R, rng = ctx.builder, ctx.style, ctx.R, ctx.rng
    local first = #builder.vertices
    builder:inPart(hab.part, function()
        builder:tagged(builder.Tag.Body, function()
            ring(builder, hab.z, hab.r, hab.tr, hab.th, style.ringSides, style.lumpy, style.ringBevel,
                style.squareRing)
        end)
        -- Rooted well inside the hub, so a spoke turning past a deck's flat side never shows its end.
        for i = 1, spokes do
            local a = turn + (i - 1) / spokes * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local out = hab.r - hab.tr * 0.8
            local a0, a1 = { c * inner, s * inner, hab.z }, { c * out, s * out, hab.z }
            if style.lumpy then
                sweep(builder, path(a0, a1, 6, { 0, 0, (i % 2 == 0 and 1 or -1) * hab.r * 0.12 }), R * 0.16, 8)
            else
                beam(builder, a0, a1, R * 0.12, R * 0.12)
            end
        end
        if style.ringNeedles and not hab.bare then
            local n = spokes * rng:getInt(2, 4)
            for i = 1, n do
                local a = turn + (i - 0.5) / n * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                for _, side in ipairs({ -1, 1 }) do
                    if rng:getUniform() < 0.7 then
                        self:needle(ctx, { c * hab.r, s * hab.r, hab.z + side * hab.th * 0.8 }, { 0, 0, side },
                            R * rng:getUniformRange(1.2, 3.0), R * 0.07)
                    end
                end
            end
        end
    end)
    return footprintSince(builder, first)
end

---Machinery, lights and an accent band on a habitat ring `hab`, in its moving part. The lights are
---engine-tagged: they glow.
---@return table|nil footprint
function StationKit:habitatDetail(ctx, hab)
    local builder, style, R, rng = ctx.builder, ctx.style, ctx.R, ctx.rng
    local first = #builder.vertices
    builder:inPart(hab.part, function()
        for _, side in ipairs({ -1, 1 }) do
            self:scatter(ctx, math.floor(hab.r / R * 3), function(a)
                local rr = hab.r + rng:getUniformRange(-0.5, 0.5) * hab.tr
                return math.cos(a) * rr, math.sin(a) * rr, hab.z + side * hab.th * 0.9, side
            end)
        end
        local lights = math.floor(hab.r / R * 3)
        for i = 1, lights do
            local a = (i - 0.5) / lights * math.pi * 2
            local rr = hab.r + hab.tr * 0.95
            builder:tagged(builder.Tag.Light + self:lightPattern(i, 3), function()
                self:box(builder, math.cos(a) * rr, math.sin(a) * rr, hab.z, R * 0.04, R * 0.04, R * 0.04)
            end)
        end
        if style.segment ~= "terrace" then
            builder:tagged(builder.Tag.Inlay, function()
                ring(builder, hab.z - hab.th * 0.95, hab.r, hab.tr * 0.85, R * 0.03, style.ringSides, style.lumpy,
                    style.ringBevel, style.squareRing)
            end)
        end
    end)
    return footprintSince(builder, first)
end

---Machinery on both faces of a deck `d` {z, r, h} and a row of lights round its rim: steady, every fourth a
---red or amber beacon (they blink: the hull shader's `navLight`). `inner` is the spire's girth there.
---@return table|nil footprint
function StationKit:deckDetail(ctx, d, inner)
    local builder, R, rng = ctx.builder, ctx.R, ctx.rng
    local first = #builder.vertices
    for _, side in ipairs({ -1, 1 }) do
        self:scatter(ctx, math.floor(d.r / R * 5), function(a)
            local rr = rng:getUniformRange(inner, d.r * 0.85)
            return math.cos(a) * rr, math.sin(a) * rr, d.z + side * d.h * 0.95, side
        end)
    end
    local lights = math.floor(d.r / R * 4)
    for i = 1, lights do
        local a = (i - 0.5) / lights * math.pi * 2
        local rr = d.r * 0.88
        builder:tagged(builder.Tag.Light + self:lightPattern(i, 4), function()
            self:box(builder, math.cos(a) * rr, math.sin(a) * rr, d.z + d.h * 1.0, R * 0.045, R * 0.045, R * 0.035)
        end)
    end
    return footprintSince(builder, first)
end

---A strobe on a needle's tip at `z` (cube light).
---@return table|nil footprint
function StationKit:strobe(ctx, z)
    local builder = ctx.builder
    local first = #builder.vertices
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Strobe, function()
        self:cube(builder, 0, 0, z, ctx.R * 0.06)
    end)
    return footprintSince(builder, first)
end

---Green guides round every bay's mouth the builder has marked, on the structure just inside it: a bay
---that records its mouth's half sizes (`hw` across, `hh` along z) has them round its rim, at its corners
---and the middles of its sides, sized to it.
---@return table|nil footprint
function StationKit:bayLights(ctx)
    local builder, R = ctx.builder, ctx.R
    local first = #builder.vertices
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Green, function()
        for _, p in ipairs(builder.ports) do
            local px, py = -p[5], p[4]
            if p.hw then
                local size = math.max(R * 0.03, math.min(p.hw, p.hh) * 0.06)
                local x, y, z = p[1] - p[4] * size * 2, p[2] - p[5] * size * 2, p[3] - p[6] * size * 2
                for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { 1, -1 }, { -1, 1 },
                    { -1, -1 } }) do
                    local across, up = o[1] * (p.hw - size), o[2] * (p.hh - size)
                    self:cube(builder, x + px * across, y + py * across, z + up, size)
                end
            else
                local x, y, z = p[1] - p[4] * R * 0.8, p[2] - p[5] * R * 0.8, p[3] - p[6] * R * 0.8
                for _, o in ipairs({ { px, py, 0 }, { -px, -py, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
                    self:cube(builder, x + o[1] * R * 0.55, y + o[2] * R * 0.55, z + o[3] * R * 0.55, R * 0.04)
                end
            end
        end
    end)
    return footprintSince(builder, first)
end

---A structure hanging from `a0` down `len`, radius `r0`: a tapering pod.
---@return table|nil footprint
function StationKit:pod(ctx, a0, len, r0)
    local first = #ctx.builder.vertices
    sweep(ctx.builder, path(a0, { a0[1], a0[2], a0[3] + len }, 4), { r0, r0 * 0.9, r0 * 0.8, r0 * 0.5, r0 * 0.08 },
        ctx.style.needles)
    return footprintSince(ctx.builder, first)
end

---The radiator fins round the spire: `fins` of them from `fturn` at `zf`, `reach` long, the tag of the
---style's. `girthAt` is the girth of the spire and its decks.
local function finRing(ctx, zf, reach, fturn, fins, girthAt)
    local builder, R = ctx.builder, ctx.R
    local finTag = ctx.form == "organic" and builder.Tag.Hull or builder.Tag.Inlay
    builder:tagged(finTag, function()
        for i = 1, fins do
            local a = fturn + (i - 0.5) / fins * math.pi * 2
            local c, s = math.cos(a), math.sin(a)
            local inner = girthAt(zf) * 0.9
            beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf },
                R * 0.1, R * 1.2)
        end
    end)
end

---A power plant's reactor at the end of the spire on `side` (-1 top, 1 bottom): a sphere in containment
---rings on struts, radiator fins out from the spire.
---@param zEnd number The spire's end on that side
---@param girthAt fun(z: number): number
---@return table|nil footprint
function StationKit:reactor(ctx, side, zEnd, girthAt)
    local builder, form, R, H, rng = ctx.builder, ctx.form, ctx.R, ctx.H, ctx.rng
    local first = #builder.vertices
    local rr = R * rng:getUniformRange(1.4, 1.9)
    local zc = zEnd + side * rr * 0.9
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
    finRing(ctx, zf, reach, fturn, fins, girthAt)
    return footprintSince(builder, first)
end

---A refinery's tank clusters round the lower spire.
---@param girthAt fun(z: number): number
---@return table|nil footprint
function StationKit:tanks(ctx, girthAt)
    local builder, R, H, rng = ctx.builder, ctx.R, ctx.H, ctx.rng
    local first = #builder.vertices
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
    return footprintSince(builder, first)
end

---A foundry's smelter block on the upper spire, and long radiator fins above it.
---@param spireGirth fun(z: number): number
---@param girthAt fun(z: number): number
---@return table|nil footprint
function StationKit:smelter(ctx, spireGirth, girthAt)
    local builder, form, R, H, rng = ctx.builder, ctx.form, ctx.R, ctx.H, ctx.rng
    local first = #builder.vertices
    local zs = -H * 0.24
    builder:tagged(builder.Tag.Body, function()
        local g = spireGirth(zs)
        drum(builder, form, zs - H * 0.04, zs + H * 0.04, g + R * 0.9, g + R * 0.9)
    end)
    local fins = rng:getInt(4, 6)
    local zf = -H * 0.32
    local reach = H * rng:getUniformRange(0.15, 0.22)
    local fturn = rng:getUniformRange(0, math.pi * 2)
    finRing(ctx, zf, reach, fturn, fins, girthAt)
    return footprintSince(builder, first)
end

---A radar on the top deck's face: a mast, and on it a bar that turns (a moving part at a steady rate).
---On x = 0, where no pair of mounts stands (they're mirrored across it, kept apart from it).
---@param decks table[] {z, r, h}
---@param spireGirth fun(z: number): number
---@return table|nil footprint
function StationKit:radar(ctx, decks, spireGirth)
    local builder, R = ctx.builder, ctx.R
    local first = #builder.vertices
    local top = decks[1]
    for _, d in ipairs(decks) do if d.z < top.z then top = d end end
    local z0 = top.z - top.h
    local y = (spireGirth(z0) + top.r * 0.85) * 0.5
    local z1 = z0 - R * 1.1
    beam(builder, { 0, y, z0 }, { 0, y, z1 }, R * 0.08, R * 0.08)
    builder:part({ 0, y, z1 }, { 0, 0, 1 }, { kind = "radar", rate = 0.6 }, function()
        beam(builder, { -R * 0.7, y, z1 - R * 0.08 }, { R * 0.7, y, z1 - R * 0.08 }, R * 0.1, R * 0.32)
        builder:tagged(builder.Tag.Light + HullBuilder.Light.Red, function()
            self:cube(builder, 0, y, z1 - R * 0.3, R * 0.05)
        end)
    end)
    return footprintSince(builder, first)
end

---A footing: a short plain drum along z from `z0` to `z1`, radius `r`, in the style's section (what a
---module stands on, sunk into the ground under it).
---@return table|nil footprint
function StationKit:footing(ctx, z0, z1, r)
    local first = #ctx.builder.vertices
    if not plated(ctx, "footing", { { z0, r }, { z1, r } }) then drum(ctx.builder, ctx.form, z0, z1, r, r) end
    return footprintSince(ctx.builder, first)
end

---A strut from `a` to `b` (any direction), `r` thick: a square beam, a grown stalk on an organic
---station, a six-sided shard on a crystalline one.
---@return table|nil footprint
function StationKit:strut(ctx, a, b, r)
    local builder = ctx.builder
    local first = #builder.vertices
    if ctx.form == "organic" then
        sweep(builder, path(a, b, 4), { r * 1.3, r, r * 0.85, r, r * 1.3 }, 8)
    elseif ctx.form == "crystalline" then
        sweep(builder, path(a, b, 2), { r * 1.1, r * 0.8, r * 1.1 }, 6)
    else
        beam(builder, a, b, r, r)
    end
    return footprintSince(builder, first)
end

-- Pieces of a base on a rock: blocks, lattices and stripes, and the entrances cut into a cave's throat --

local function vsub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function vmadd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end
local function vcross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function vlen(a) return math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
local function vnorm(a)
    local l = vlen(a)
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end

---A block of eight corners: its front face `c[1..4]` and its back face `c[5..8]`, each in turn round it
---(the same way round); every face turned outward from the block's middle. A plate, a slab askew, a box
---turned any way.
---@param builder HullBuilder
---@param c number[][] Eight {x, y, z}
---@return table|nil footprint
function StationKit:block(builder, c)
    local first = #builder.vertices
    local mx, my, mz = 0, 0, 0
    for i = 1, 8 do mx, my, mz = mx + c[i][1] / 8, my + c[i][2] / 8, mz + c[i][3] / 8 end
    local id = {}
    for i = 1, 8 do id[i] = builder:vertex(c[i][1], c[i][2], c[i][3]) end
    local function tri(i, j, k)
        local a, b, d = c[i], c[j], c[k]
        local n = vcross(vsub(b, a), vsub(d, a))
        local o = { (a[1] + b[1] + d[1]) / 3 - mx, (a[2] + b[2] + d[2]) / 3 - my, (a[3] + b[3] + d[3]) / 3 - mz }
        if n[1] * o[1] + n[2] * o[2] + n[3] * o[3] < 0 then builder:tri(id[i], id[k], id[j]) else builder:tri(id[i],
            id[j], id[k]) end
    end
    for _, q in ipairs({ { 1, 2, 3, 4 }, { 5, 6, 7, 8 }, { 1, 2, 6, 5 }, { 2, 3, 7, 6 }, { 3, 4, 8, 7 },
        { 4, 1, 5, 8 } }) do
        tri(q[1], q[2], q[3])
        tri(q[1], q[3], q[4])
    end
    return footprintSince(builder, first)
end

---A box round `c` with its half sizes `hx`, `hy`, `hz` along the unit axes `u`, `v`, `w` (any three across
---each other): a container, a bar, a plate turned askew.
---@return table|nil footprint
function StationKit:orientedBox(builder, c, u, v, w, hx, hy, hz)
    local corners = {}
    for _, sz in ipairs({ 1, -1 }) do
        for _, q in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
            corners[#corners + 1] = vmadd(vmadd(vmadd(c, u, q[1] * hx), v, q[2] * hy), w, sz * hz)
        end
    end
    return self:block(builder, corners)
end

---Two unit axes across the unit `d`.
local function acrossOf(d)
    local ref = math.abs(d[3]) < 0.9 and { 0, 0, 1 } or { 0, 1, 0 }
    local u = vnorm(vcross(d, ref))
    return u, vcross(u, d)
end

---A square bar from `a` to `b`, `r` thick (a box: a lattice's member, a rail).
---@return table|nil footprint
function StationKit:bar(builder, a, b, r)
    local d = vsub(b, a)
    local l = vlen(d)
    if l < 1e-9 then return nil end
    d = { d[1] / l, d[2] / l, d[3] / l }
    local u, v = acrossOf(d)
    return self:orientedBox(builder, vmadd(a, d, l * 0.5), u, v, d, r, r, l * 0.5 + r)
end

---A lattice girder from `a` to `b`: four chords `w` from its line and zigzag bracing on its four faces,
---its members `r` thick (a headframe's legs, a gantry's beam, a mast).
---@return table|nil footprint
function StationKit:lattice(ctx, a, b, w, r)
    local builder = ctx.builder
    local first = #builder.vertices
    local d = vsub(b, a)
    local L = vlen(d)
    if L < 1e-9 then return nil end
    d = { d[1] / L, d[2] / L, d[3] / L }
    local u, v = acrossOf(d)
    local corners = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }
    local function at(t, k)
        local q = corners[(k - 1) % 4 + 1]
        return vmadd(vmadd(vmadd(a, d, t), u, q[1] * w), v, q[2] * w)
    end
    for k = 1, 4 do self:bar(builder, at(0, k), at(L, k), r) end
    local bays = math.max(1, math.floor(L / (w * 3) + 0.5))
    for i = 0, bays - 1 do
        local t0, t1 = L * i / bays, L * (i + 1) / bays
        for k = 1, 4 do
            if (i + k) % 2 == 0 then
                self:bar(builder, at(t0, k), at(t1, k + 1), r * 0.6)
            else
                self:bar(builder, at(t1, k), at(t0, k + 1), r * 0.6)
            end
        end
    end
    return footprintSince(builder, first)
end

---Hazard stripes from `a` to `b`: `n` blocks by turns in the accent (`Inlay`) and the hull, `w` wide
---across the unit `side` and `h` proud along the unit `out`.
---@return table|nil footprint
function StationKit:stripes(builder, a, b, side, out, w, h, n)
    local first = #builder.vertices
    local d = vsub(b, a)
    local l = vlen(d)
    if l < 1e-9 then return nil end
    d = { d[1] / l, d[2] / l, d[3] / l }
    local seg = l / n
    for i = 1, n do
        builder:tagged(i % 2 == 0 and builder.Tag.Inlay or builder.Tag.Hull, function()
            self:orientedBox(builder, vmadd(vmadd(a, d, seg * (i - 0.5)), out, h * 0.5), d, side, out, seg * 0.5,
                w * 0.5, h * 0.5)
        end)
    end
    return footprintSince(builder, first)
end

-- Where round the spire its rim hardpoints may stand, degrees from the side, in turn: its line guns
-- and its point defence (each pair of them apart from the others), off the corners of a deck's sides
-- (8, 16 or 24 of them: at a corner a mount would rest on either side, and its twin on the other).
local LINE_DEG, PD_UP_DEG, PD_DOWN_DEG = { 20, 40, -20, -40 }, { 52, 64 }, { -52, -64 }
-- Where round a deck's face they may stand instead, any of them.
local FACE_DEG = { 20, 40, 52, 64, -20, -40, -52, -64 }
-- Its heavy mounts' places round the spire, degrees (near the side, its pair apart), the first how
-- it rests; and how far out across a deck's face, from the spire to the face's edge.
local HEAVY_DEG, HEAVY_ALT_DEG, HEAVY_SHARE = 10, { 10, -10, 25, -25 }, { 0.5, 0.75, 0.3, 0.9 }
-- How far out a deck's face its heavy mounts may stand, in its radius, where its flat face is smaller.
local HEAVY_SLOPE = 0.8
-- Where round a deck's rim its heavy mounts may stand instead, degrees from the side (between the line
-- guns'), and how far toward its face, in its half height.
local HEAVY_RIM_DEG, HEAVY_RIM_UP = { 0, 8, -8 }, 0.5
-- How far up a deck's rim its rim hardpoints stand, in its half height (clear of a terrace's band).
local RIM_UP = 0.25
-- How far out across a deck's face they stand when no rim will do, in its face's radius.
local RIM_FACE_SHARE = { 0.85, 0.65, 0.45 }
-- The flat face at each end of a deck of each shape (`deck`), in its radius: a drum's end ring, a lens's
-- and a dome's caps.
local DECK_FACE = { drum = 0.8, terrace = 0.8, lens = 0.45, dome = math.sqrt(0.15) }

---The station's weapon hardpoints (`ArmamentRecipes.Station`), in mirrored pairs on its decks:
---  line guns and point defence on a deck's rim, facing out: the hub deck's where its view is open,
---  else the nearest deck's whose is (a habitat ring round the hub, at its height, faces its rim),
---  else out on a deck's face on their side;
---  heavy mounts on the outer faces of the end decks (the hub deck's own faces on a one-deck
---  outpost), facing along the spire, between the spire and the face's edge, else on the faces of
---  the decks nearer the hub on that side, else on those decks' rims, facing out. The builder takes
---  the first place whose view is open enough, else the most open, and drops a pair that is walled
---  in wherever it stands (`HullBuilder`, `HullRays.openness`).
---They are placed from the decks alone, drawing nothing from the random stream: a station of a seed
---keeps the shape it had before it had hardpoints. They are set at angles inside a face of every
---style's deck section (6, 24, 32 or 48 sides, from 0 or 90 degrees), never on an edge between two: a
---socket on an edge snaps to either face, and its twin's to the other's mirror.
---@param builder HullBuilder
---@param decks table[] {z, r, h}, the hub deck first
---@param spireGirth fun(z: number): number
---@param R number The spire's girth scale
---@param deckShape string The style's deck (`DECK_FACE`)
function StationKit:hardpoints(builder, decks, spireGirth, R, deckShape)
    local Weapon = Enums.Weapon
    local MountRole, MountSizeClass, Band = Weapon.MountRole, Weapon.MountSizeClass, Weapon.MountSurfaceBand
    local hub = decks[1]
    local pad = R * 0.35
    -- The decks from the hub out along the spire.
    local byReach = {}
    for _, d in ipairs(decks) do byReach[#byReach + 1] = d end
    table.sort(byReach, function(a, b) return math.abs(a.z - hub.z) < math.abs(b.z - hub.z) end)
    for _, mount in ipairs({
        { id = "station_line", degrees = LINE_DEG, size = MountSizeClass.M, role = MountRole.Line,
            band = Band.Top, side = -1 },
        { id = "station_pd_up", degrees = PD_UP_DEG, size = MountSizeClass.SM, role = MountRole.PointDefense,
            band = Band.Top, side = -1 },
        { id = "station_pd_down", degrees = PD_DOWN_DEG, size = MountSizeClass.SM, role = MountRole.PointDefense,
            band = Band.Bottom, side = 1 } }) do
        -- Every deck's rim at each of its angles, the hub's first.
        local places = {}
        for _, d in ipairs(byReach) do
            for _, deg in ipairs(mount.degrees) do
                local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                places[#places + 1] = { localPosition = { d.r * c, d.r * s, d.z - d.h * RIM_UP },
                    surfaceNormal = { c, s, 0 } }
            end
        end
        -- Last, should a habitat ring close round every rim (an outpost's one deck): the decks' faces
        -- on its side, out toward their edges, facing along the spire.
        for _, d in ipairs(byReach) do
            local outer = d.r * math.max(DECK_FACE[deckShape] or DECK_FACE.drum, HEAVY_SLOPE)
            for _, share in ipairs(RIM_FACE_SHARE) do
                for _, deg in ipairs(FACE_DEG) do
                    local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                    places[#places + 1] = {
                        localPosition = { outer * share * c, outer * share * s, d.z + mount.side * d.h },
                        surfaceNormal = { 0, 0, mount.side } }
                end
            end
        end
        local first = table.remove(places, 1)
        HullCommon:socketPair(builder, { pairId = mount.id, surfaceBand = mount.band, mountSizeClass = mount.size,
                mountRole = mount.role, alternatives = places },
            first.localPosition[1], first.localPosition[2], first.localPosition[3], first.surfaceNormal, pad,
            builder.Tag.Body)
    end
    -- The end decks' outer faces, the highest (least z) and the lowest; should those be hidden, the
    -- faces of the decks nearer the hub on that side, each round the spire and out across it.
    local hc, hs = math.cos(math.rad(HEAVY_DEG)), math.sin(math.rad(HEAVY_DEG))
    for _, face in ipairs({ { side = -1, id = "station_heavy_top" }, { side = 1, id = "station_heavy_bottom" } }) do
        local onSide = {}
        for _, d in ipairs(decks) do
            if (d.z - hub.z) * face.side >= 0 then onSide[#onSide + 1] = d end
        end
        table.sort(onSide, function(a, b) return (a.z - b.z) * face.side > 0 end)
        local places = {}
        for k, d in ipairs(onSide) do
            local z = d.z + face.side * d.h
            -- Its face where it lies open: past the spire, and past the next deck out along it (its
            -- face's middle under that deck).
            local outward = onSide[k - 1]
            local inner = math.max(spireGirth(z), outward and outward.r * 1.05 or 0)
            -- Out to its flat face's edge, or on a dome's or a lens's slope round its small cap (a
            -- socket snaps onto the surface there, its normal tilted out).
            local outer = d.r * math.max(DECK_FACE[deckShape] or DECK_FACE.drum, HEAVY_SLOPE)
            -- A deck whose face is no wider than the spire has none to stand on.
            if outer > inner * 1.4 or (outward and outer > inner + pad * 2) then
                for _, share in ipairs(HEAVY_SHARE) do
                    for _, deg in ipairs(HEAVY_ALT_DEG) do
                        local r = inner + (outer - inner) * share
                        local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                        places[#places + 1] = { localPosition = { r * c, r * s, z },
                            surfaceNormal = { 0, 0, face.side } }
                    end
                end
            end
        end
        -- Last, should fittings stand over every face (a foundry's fins, a refinery's tanks): the decks'
        -- rims on that side, facing out.
        for _, d in ipairs(onSide) do
            for _, deg in ipairs(HEAVY_RIM_DEG) do
                local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                places[#places + 1] = { localPosition = { d.r * c, d.r * s, d.z + face.side * d.h * HEAVY_RIM_UP },
                    surfaceNormal = { c, s, 0 } }
            end
        end
        local first = table.remove(places, 1)
        if first then
            -- Resting outward from the spire: its normal is along it, where a turret rests by default.
            HullCommon:socketPair(builder, { pairId = face.id, surfaceBand = Band.Top,
                    mountSizeClass = MountSizeClass.L, mountRole = MountRole.Heavy, facing = { hc, hs, 0 },
                    alternatives = places },
                first.localPosition[1], first.localPosition[2], first.localPosition[3], first.surfaceNormal, pad,
                builder.Tag.Body)
        end
    end
end

---A hangar at angle `a` and height `z`, from radius `back` out to `front`: a deck and a roof on four
---pillars and a back wall, open to the front (its port) and to both sides (the bays beside a pier dock
---there), its mouth `w` across and `h` high. Sooted inside by the ships' engines; landing lights down
---its deck.
---@return table|nil footprint
function StationKit:hangar(ctx, a, z, back, front, w, h)
    local builder = ctx.builder
    local first = #builder.vertices
    local c, s = math.cos(a), math.sin(a)
    local u, v, along = { c, s, 0 }, { -s, c, 0 }, { 0, 0, 1 }
    local t = math.min(w, h) * 0.12
    local half, depth, mid = w / 2 + t, (front - back) / 2, (front + back) / 2
    local function at(r, across, dz) return { c * r - s * across, s * r + c * across, z + dz } end
    builder:tagged(HullBuilder.grimed(0.35), function()
        for _, side in ipairs({ -1, 1 }) do
            self:orientedBox(builder, at(mid, 0, side * (h + t) / 2), u, v, along, depth, half, t / 2)
            for _, r in ipairs({ front - t / 2, back + t * 1.5 }) do
                self:orientedBox(builder, at(r, side * (half - t / 2), 0), u, v, along, t / 2, t / 2, h / 2)
            end
        end
        self:orientedBox(builder, at(back + t / 2, 0, 0), u, v, along, t / 2, half, h / 2)
    end)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Steady, function()
        local n = 5
        for k = 1, n do
            local p = at(back + t + (front - back - 2 * t) * (k - 0.5) / n, 0, h / 2 - t * 0.1)
            self:cube(builder, p[1], p[2], p[3], t * 0.12)
        end
    end)
    return footprintSince(builder, first)
end

---Bulk round the spire: module columns at `n` angles from `turn`, along z through each of `spans` ({z0, z1,
---inner, outer}: from radius `inner` out to about `outer` there), each column split into pieces with gaps
---between them. A piece is left out where `blocked(a, z0, z1)` says (a pier's way out). What a column is
---follows its look (`looks[i]`), built in the style's shapes (`module`). Machinery and lights on each
---piece's outer face.
---@param spans table[] {z0, z1, inner, outer}
---@param looks string[] Each column's: "habitat", "works", "tanks" or "power"
---@param blocked fun(a: number, z0: number, z1: number): boolean
---@return table pieces {a, z0, z1, d, r, look}: each piece's angle, ends, distance from the axis, half size
---@return table|nil footprint
function StationKit:bulk(ctx, spans, turn, n, looks, blocked)
    local builder, R, rng = ctx.builder, ctx.R, ctx.rng
    local first = #builder.vertices
    local pieces = {}
    for i = 1, n do
        local a = turn + (i - 1) / n * math.pi * 2
        local c, s = math.cos(a), math.sin(a)
        local u, v, along = { c, s, 0 }, { -s, c, 0 }, { 0, 0, 1 }
        for _, span in ipairs(spans) do
            local L, inner = span[2] - span[1], span[3]
            local reach = (span[4] - inner) / 2
            local count = math.max(1, math.min(rng:getInt(1, 3), math.floor(L / (R * 1.5))))
            local gap = R * 0.25
            local step = (L - gap * (count - 1)) / count
            for k = 1, count do
                local z0 = span[1] + (k - 1) * (step + gap)
                local z1 = z0 + step
                local r = reach * rng:getUniformRange(0.8, 1.0)
                if not blocked(a, z0, z1) then
                    local d = inner + r
                    -- No wider round the spire than the room between its neighbours
                    local across = math.min(r, d * math.sin(math.pi / n) * 1.1)
                    local face = self:module(ctx, looks[i], a, z0, z1, d, r, across)
                    pieces[#pieces + 1] = { a = a, z0 = z0, z1 = z1, d = d, r = r, look = looks[i] }
                    -- Machinery on its outer face, and a light at each end of it
                    for _ = 1, math.floor(step / R * 1.2) do
                        local zz = rng:getUniformRange(z0 + R * 0.2, z1 - R * 0.2)
                        local off = rng:getUniformRange(-0.5, 0.5) * across
                        local bh = R * rng:getUniformRange(0.05, 0.22)
                        local p = { c * (face + bh) - s * off, s * (face + bh) + c * off, zz }
                        self:orientedBox(builder, p, u, v, along, bh, R * rng:getUniformRange(0.08, 0.3),
                            R * rng:getUniformRange(0.08, 0.3))
                    end
                    builder:tagged(builder.Tag.Light + self:lightPattern(i + k, 3), function()
                        for _, zz in ipairs({ z0 + R * 0.1, z1 - R * 0.1 }) do
                            self:cube(builder, c * face, s * face, zz, R * 0.04)
                        end
                    end)
                end
            end
        end
    end
    return pieces, footprintSince(builder, first)
end

---A module of the bulk at angle `a`, from `z0` to `z1`, its middle `d` from the axis, reaching `r` either
---way out from it and `across` either way round, in its look and the style's shapes:
---  habitat  a drum of the style's segments, its decks lit (windows);
---  works    a hall: a box (industrial), a diamond prism (crystalline), a cluster of domes (organic), a
---           box banded with inlay (ancient);
---  tanks    a row of round tanks in the style's section;
---  power    a mast with panels out from it: plain (industrial), glass (crystalline), grown fins (organic),
---           slabs edged with inlay (ancient).
---@return number face How far from the axis its outer face is
function StationKit:module(ctx, look, a, z0, z1, d, r, across)
    local builder, form, style, R = ctx.builder, ctx.form, ctx.style, ctx.R
    local c, s = math.cos(a), math.sin(a)
    local u, v, along = { c, s, 0 }, { -s, c, 0 }, { 0, 0, 1 }
    local L, zc = z1 - z0, (z0 + z1) / 2
    local center = { c * d, s * d, zc }
    if look == "works" then
        if style.segment == "crystal" then
            local k = math.sqrt(0.5)
            local du, dv = { (c - s) * k, (s + c) * k, 0 }, { (-s - c) * k, (c - s) * k, 0 }
            local h = math.min(r, across) * k
            self:orientedBox(builder, center, du, dv, along, h, h, L / 2)
            return d + h / k
        elseif style.segment == "lobe" then
            local domes = math.max(1, math.floor(L / (across * 1.6)))
            local dl = L / domes
            for j = 1, domes do
                local dz = z0 + (j - 0.5) * dl
                local profile = {}
                for q = 0, 8 do
                    local t = -1 + q / 4
                    profile[#profile + 1] = { dz + t * dl * 0.48, across * math.max(math.sqrt(1 - t * t * 0.85), 0.2) }
                end
                tube(builder, form, profile, center[1], center[2])
            end
            return d + across
        end
        self:orientedBox(builder, center, u, v, along, r, across * 0.9, L / 2)
        if style.segment == "terrace" then
            builder:tagged(builder.Tag.Inlay, function()
                for _, f in ipairs({ 0.2, 0.8 }) do
                    self:orientedBox(builder, { c * d, s * d, z0 + L * f }, u, v, along, r * 1.03, across * 0.93,
                        R * 0.08)
                end
            end)
        end
        return d + r
    elseif look == "tanks" then
        local tanks = math.max(1, math.floor(L / (across * 2.2)))
        local tl = L / tanks
        for j = 1, tanks do
            local t0 = z0 + (j - 1) * tl
            local profile = {}
            for q = 0, 6 do
                local t = -1 + q / 3
                profile[#profile + 1] = { t0 + tl * (0.5 + 0.46 * t),
                    across * 0.95 * math.max(math.sqrt(1 - t * t * 0.9), 0.3) }
            end
            tube(builder, form, profile, center[1], center[2])
        end
        return d + across
    elseif look == "power" then
        -- A converter drum along the column, and panels out from it either way round, a panel's gap apart
        self:orientedBox(builder, center, u, v, along, r * 0.45, across * 0.45, L / 2)
        local tag = form == "crystalline" and builder.Tag.Canopy or form == "organic" and builder.Tag.Hull
            or form == "ancient" and builder.Tag.Inlay or nil
        local panels = math.max(2, math.floor(L / (R * 0.5)))
        local build = function()
            for j = 1, panels do
                local pz = z0 + (j - 0.5) * L / panels
                if form == "organic" then
                    local w = across * (0.75 + 0.25 * math.sin(j * 1.7))
                    beam(builder, { c * (d - r), s * (d - r), pz }, { c * (d + r), s * (d + r), pz }, w, R * 0.06)
                else
                    local taper = form == "crystalline" and (0.6 + 0.4 * ((j % 2 == 0) and 1 or 0.7)) or 1
                    self:orientedBox(builder, { c * d, s * d, pz }, u, v, along, r * taper, across * taper,
                        R * (form == "ancient" and 0.14 or 0.08))
                end
            end
        end
        if tag then builder:tagged(tag, build) else build() end
        return d + r
    end
    builder:tagged(builder.Tag.Body, function()
        self:segment(ctx, z0, z1, across, center[1], center[2])
    end)
    return d + across
end

---A shipyard's build frame at angle `a`, from `z0` to `z1`: an open lattice slip as long as a capital
---hull, its middle `d` from the axis and `w` from its line to its chords, on struts to the spire (its
---girth `inner`), with work lights down it.
---@return table|nil footprint
function StationKit:buildFrame(ctx, a, z0, z1, d, w, inner)
    local builder, R = ctx.builder, ctx.R
    local first = #builder.vertices
    local c, s = math.cos(a), math.sin(a)
    local r = math.max(R * 0.04, w * 0.06)
    self:lattice(ctx, { c * d, s * d, z0 }, { c * d, s * d, z1 }, w, r)
    local struts = math.max(2, math.floor((z1 - z0) / (w * 2.5)))
    for k = 0, struts - 1 do
        local zz = z0 + (z1 - z0) * (k + 0.5) / struts
        self:bar(builder, { c * inner, s * inner, zz }, { c * (d - w), s * (d - w), zz }, r * 1.6)
    end
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Work, function()
        for k = 0, struts do
            local zz = z0 + (z1 - z0) * k / struts
            self:cube(builder, c * (d + w), s * (d + w), zz, r * 1.2)
        end
    end)
    return footprintSince(builder, first)
end

return StationKit()
