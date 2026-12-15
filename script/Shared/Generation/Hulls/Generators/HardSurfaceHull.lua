-- A designed hard-surface hull: a fuselage with an ogive nose, a body with panel steps (small drops in
-- the section that read as plating seams) and a tapered engine section, in a chamfered rounded-box
-- section; tapered, swept wings with dihedral and thickness; jet-fighter features (canards, a single or
-- canted twin tail fins, cheek intakes, a dorsal spine); engine nacelles with an intake lip and a nozzle;
-- and the parts (`HullParts`). The seed varies the proportions within ranges, so a style's ships
-- are one family and each its own. Shaded auto-smooth: shallow curves smooth, edges sharp.
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")
local FlameProfile = require("Shared.Generation.Hulls.FlameProfile")

---@class HardSurfaceHull
---@overload fun(self: HardSurfaceHull): HardSurfaceHull class internal
---@overload fun(): HardSurfaceHull class external
local HardSurfaceHull = Class("HardSurfaceHull", function(self)
    self.id = "hard-surface"
end)

---@class HardSurfaceWings
---@field span number Out from the body, in body half-widths
---@field rootChord number A share of the length
---@field tipChord number A share of the root chord
---@field sweepDeg number
---@field dihedralDeg number|nil
---@field thickness number A share of the body's half-height
---@field at number Where the root's middle is, 0 nose to 1 tail

---@class HardSurfaceBlend A blended wing-body: the wings grown out of the body's own sections
---@field span number[] How far the wings reach out past the body at their widest, in body half-widths
---@field from number[] Where the wings start along the body, 0 nose to 1 tail
---@field to number[] Where they end
---@field tip number|nil The wing's thickness at its tip, a share of the body's (0.12 by default)
---@field preset string|nil The flame preset of the planform (one drawn from the seed when not given)

---@class HardSurfaceNacelles
---@field pairs integer
---@field radius number A share of the body's half-width
---@field length number A share of the hull's length
---@field at number Where the nacelle's middle is, 0 nose to 1 tail
---@field out number Its centre's offset to the side, in body half-widths
---@field up number|nil Its centre's height, in body half-heights

---@param rng RNG
---@param range number[]|number {lo, hi}, or a fixed value
---@return number
---@param t number
---@return number t clamped to 0..1 and eased at both ends
local function smooth01(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function pick(rng, range)
    if type(range) == "number" then return range end
    return rng:getUniformRange(range[1], range[2])
end

---@param seed integer
---@param params table {length, width, height, bevel, nose, tail, tailScale, steps, wings, blended, nacelles, canards,
---tailFins, intakes, spine, parts, hardpoints, smoothAngle, albedo, variants} (number ranges as {lo, hi})
---@return table {mesh, sockets, generator}
function HardSurfaceHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local L = pick(rng, params.length or { 9, 11 })
    local w = pick(rng, params.width or { 0.9, 1.1 })
    local h = pick(rng, params.height or { 0.55, 0.75 })
    local nose = pick(rng, params.nose or { 0.18, 0.3 })
    local tail = pick(rng, params.tail or { 0.12, 0.2 })
    local tailScale = pick(rng, params.tailScale or { 0.65, 0.85 })
    local bevel = params.bevel or 0.55
    local count = params.sides or 32
    -- Panel steps: places along the body where the section drops a little, a seam.
    local steps = {}
    for i = 1, params.steps or 2 do steps[i] = rng:getUniformRange(nose + 0.05, 1 - tail - 0.05) end

    ---The section's scale at `u` (0 nose, 1 tail).
    local function scaleAt(u)
        local s = 1
        if u < nose then
            local k = u / nose
            s = math.sqrt(math.max(0, 1 - (1 - k) * (1 - k)))
        elseif u > 1 - tail then
            local k = (u - (1 - tail)) / tail
            s = 1 - (1 - tailScale) * k
        end
        for _, at in ipairs(steps) do
            if u > at then s = s * 0.965 end
        end
        return math.max(s, 0.06)
    end

    -- A blended wing-body: the sections themselves widen into the wings, by a planform from a fractal
    -- flame (wide toward its tail, like a delta), thinning out toward the tips, so the roots are smooth.
    local blend = params.blended
    local stations = params.stations or 40
    local extentAt = nil
    if blend then
        count = math.max(count, 48)
        local preset = blend.preset or FlameProfile.presetNames[rng:getInt(1, #FlameProfile.presetNames)]
        local radii = FlameProfile:radii(FlameProfile:sample(rng, { preset = preset, noise = 0.02 }), stations + 1, 0.15, 0)
        -- Smoothed further: the flame's character in the wing's edge, not lumps along it.
        for _ = 1, 4 do
            local smoothed = {}
            for k = 1, #radii do
                smoothed[k] = 0.25 * radii[math.max(1, k - 1)] + 0.5 * radii[k] + 0.25 * radii[math.min(#radii, k + 1)]
            end
            radii = smoothed
        end
        local largest = 0
        for _, r in ipairs(radii) do largest = math.max(largest, r) end
        local span = pick(rng, blend.span) * w
        local from, to = pick(rng, blend.from), pick(rng, blend.to)
        local function smooth(a, b, x)
            local t = math.max(0, math.min(1, (x - a) / (b - a)))
            return t * t * (3 - 2 * t)
        end
        extentAt = function(u)
            local k = math.max(1, math.min(#radii, math.floor(u * stations + 0.5) + 1))
            -- A long swept leading edge and a tapered trailing one: no wall where the wing ends.
            local window = smooth(from, from + (to - from) * 0.6, u) * (1 - smooth(to - (to - from) * 0.3, to, u))
            -- A full wing with the flame's shape on it: never under 40% of the span inside the window.
            return span * (0.4 + 0.6 * (radii[k] / largest) ^ 0.7) * window
        end
    end
    local tip = blend and (blend.tip or 0.12) or 1

    ---The section at `u`: the chamfered box, or with a blend a superellipse lens that reaches out into
    ---the wings and thins toward their tips.
    local function section(u)
        local s = scaleAt(u)
        if not blend then return HullShapes:slab(count, w * s, h * s, bevel) end
        local halfW, halfH, extent = w * s, h * s, extentAt(u)
        local reach = halfW + extent
        local points = {}
        local e = 2 / 2.6
        for i = 0, count - 1 do
            local a = i / count * math.pi * 2
            local c, sn = math.cos(a), math.sin(a)
            local x = (c < 0 and -1 or 1) * math.abs(c) ^ e * reach
            local y = (sn < 0 and -1 or 1) * math.abs(sn) ^ e * halfH
            local t = smooth01((math.abs(x) - halfW * 0.5) / math.max(reach - halfW * 0.5, 1e-6))
            points[#points + 1] = { x, y * (1 - (1 - tip) * t ^ 0.5) }
        end
        return points
    end

    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.mountForm or "industrial"
    local rings = {}
    for k = 0, stations do
        local u = k / stations
        -- Stations bunched at the nose, where the section changes most.
        local uu = u < 0.4 and (u / 0.4) ^ 1.4 * 0.4 or u
        local z = (uu - 0.5) * L
        -- A seam: two rings at a step, close together, so the drop is a sharp edge.
        rings[#rings + 1] = { z = z, points = section(uu) }
    end
    -- Seams: a ring just before each step at the unstepped scale.
    table.sort(steps)
    local seamed = {}
    for _, ring in ipairs(rings) do
        local u = ring.z / L + 0.5
        for _, at in ipairs(steps) do
            local du = 0.004
            if u > at and u < at + 2 / stations and not seamed[at] then
                seamed[at] = true
                seamed[#seamed + 1] = { z = (at - 0.5) * L, points = section(at - du) }
            end
        end
    end
    for _, ring in ipairs(seamed) do rings[#rings + 1] = ring end
    table.sort(rings, function(a, b) return a.z < b.z end)
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)

    -- Wings: tapered panels from the body's side, in two segments for a kink.
    local wingTop = nil
    if blend then
        -- The decks go where the wings reach out most, part way out along them.
        local bestU, best = 0.5, -1
        for k = 0, stations do
            local u = k / stations
            if extentAt(u) > best then bestU, best = u, extentAt(u) end
        end
        local s = scaleAt(bestU)
        local halfW, reach = w * s, w * s + best
        local x = halfW + best * 0.55
        -- The lens's top over x: the superellipse's height there, thinned like the section.
        local e = 2 / 2.6
        local c = (x / reach) ^ (1 / e)
        local top = math.sqrt(math.max(0, 1 - c * c)) ^ e * h * s
        local t = smooth01((x - halfW * 0.5) / math.max(reach - halfW * 0.5, 1e-6))
        wingTop = { x = x, y = top * (1 - (1 - tip) * t ^ 0.5), z = (bestU - 0.5) * L }
    end
    local wings = not blend and params.wings
    if wings then
        local span = pick(rng, wings.span) * w
        local rootChord, tipChord = pick(rng, wings.rootChord) * L, 0
        tipChord = pick(rng, wings.tipChord) * rootChord
        local sweep = math.tan(math.rad(pick(rng, wings.sweepDeg)))
        local dihedral = math.tan(math.rad(pick(rng, wings.dihedralDeg or 0)))
        local thick = pick(rng, wings.thickness) * h
        local atZ = (pick(rng, wings.at) - 0.5) * L
        local rootX = w * scaleAt(atZ / L + 0.5) * 0.85
        local mid = 0.45
        local midX, tipX = rootX + span * mid, rootX + span
        local midChord = rootChord + (tipChord - rootChord) * mid
        for _, sign in ipairs({ -1, 1 }) do
            builder:panel({ sign * rootX, 0, atZ, 0, thick, rootChord / 2 },
                { sign * midX, dihedral * span * mid, atZ + sweep * span * mid, 0, thick * 0.75, midChord / 2 })
            builder:panel({ sign * midX, dihedral * span * mid, atZ + sweep * span * mid, 0, thick * 0.75, midChord / 2 },
                { sign * tipX, dihedral * span, atZ + sweep * span, 0, thick * 0.45, tipChord / 2 })
        end
        wingTop = { x = rootX + span * 0.7, y = dihedral * span * 0.7 + thick * 0.6, z = atZ + sweep * span * 0.7 }
    end

    -- Canards: small foreplanes near the nose.
    local canards = params.canards
    if canards then
        local atZ = (pick(rng, canards.at) - 0.5) * L
        local rootX = w * scaleAt(atZ / L + 0.5) * 0.8
        local span, chord = pick(rng, canards.span) * w, pick(rng, canards.chord) * L
        local sweep = math.tan(math.rad(pick(rng, canards.sweepDeg or { 25, 45 })))
        local thick = 0.08 * h
        for _, sign in ipairs({ -1, 1 }) do
            builder:panel({ sign * rootX, 0, atZ, 0, thick, chord / 2 },
                { sign * (rootX + span), 0, atZ + sweep * span, 0, thick * 0.5, chord * 0.2 })
        end
    end

    -- Tail fins: a single one on the keel, or a canted pair; each a tapered blade up from the body,
    -- swept back.
    local fins = params.tailFins
    if fins then
        local count = fins.count or 1
        local atZ = (pick(rng, fins.at or { 0.82, 0.9 }) - 0.5) * L
        local s = scaleAt(atZ / L + 0.5)
        local height = pick(rng, fins.height) * h
        local chord = pick(rng, fins.chord) * L
        local sweep = math.tan(math.rad(pick(rng, fins.sweepDeg or { 30, 50 })))
        local cant = math.tan(math.rad(count == 2 and pick(rng, fins.cantDeg or { 15, 30 }) or 0))
        local baseX = count == 2 and w * s * 0.55 or 0
        local thick = 0.04 * h
        for _, sign in ipairs(count == 2 and { -1, 1 } or { 1 }) do
            local rings = {}
            for k, f in ipairs({ 0, 1 }) do
                local y = h * s * 0.85 + height * f
                local cz = atZ + sweep * height * f
                local c = chord * (1 - 0.6 * f) / 2
                local x = sign * (baseX + cant * height * f)
                local t = thick * (1 - 0.5 * f)
                rings[k] = { z = cz, points = {
                    { x, y, cz - c }, { x + t, y, cz - c * 0.3 }, { x + t, y, cz + c * 0.6 }, { x, y, cz + c },
                    { x - t, y, cz + c * 0.6 }, { x - t, y, cz - c * 0.3 },
                } }
            end
            builder:loft(rings, true)
        end
    end

    -- Cheek intakes: blocks beside the fore body, under the wings' leading edge.
    local intakes = params.intakes
    if intakes then
        local atZ = (pick(rng, intakes.at or { 0.32, 0.42 }) - 0.5) * L
        local s = scaleAt(atZ / L + 0.5)
        local len = pick(rng, intakes.length or { 0.18, 0.26 }) * L
        local r = w * s * 0.32
        for _, sign in ipairs({ -1, 1 }) do
            builder:panel({ sign * w * s * 0.75, -h * s * 0.2, atZ + len / 2, 0, r * 0.9, len / 2 },
                { sign * (w * s * 0.75 + r * 1.3), -h * s * 0.2, atZ + len / 2, 0, r * 0.9, len / 2 })
        end
    end

    -- A dorsal spine: a low ridge along the top of the body.
    if params.spine then
        local spineRings = {}
        local from, to = pick(rng, params.spine.from or { 0.3, 0.4 }), pick(rng, params.spine.to or { 0.8, 0.9 })
        local hh = pick(rng, params.spine.height or { 0.15, 0.25 }) * h
        for k = 0, 6 do
            local u = from + (to - from) * k / 6
            local s = scaleAt(u)
            local rise = hh * math.sin(math.pi * k / 6) + hh * 0.2
            local top, half = h * s * 0.92, w * s * 0.12
            spineRings[#spineRings + 1] = { z = (u - 0.5) * L, points = {
                { 0, top + rise }, { -half, top }, { -half * 0.6, top - hh * 0.3 }, { half * 0.6, top - hh * 0.3 }, { half, top },
            } }
        end
        builder:loft(spineRings, true)
    end

    -- Nacelles: tubes beside the body with an intake lip and a nozzle.
    local nacelles = params.nacelles
    if nacelles then
        local r = pick(rng, nacelles.radius) * w
        local len = pick(rng, nacelles.length) * L
        local cz = (pick(rng, nacelles.at) - 0.5) * L
        local out = pick(rng, nacelles.out) * w
        local up = pick(rng, nacelles.up or 0) * h
        for pairIndex = 1, nacelles.pairs or 1 do
            local x = out + (pairIndex - 1) * r * 2.4
            for _, sign in ipairs({ -1, 1 }) do
                local tube = {}
                for _, step in ipairs({ { -0.5, 0.75 }, { -0.46, 1.0 }, { 0.38, 1.0 }, { 0.46, 0.85 }, { 0.5, 1.05 } }) do
                    local points = {}
                    for i = 0, 13 do
                        local a = math.pi / 2 + i / 14 * math.pi * 2
                        points[#points + 1] = { sign * x + math.cos(a) * r * step[2], up + math.sin(a) * r * step[2] }
                    end
                    tube[#tube + 1] = { z = cz + len * step[1], points = points }
                end
                builder:loft(tube)
            end
        end
    end

    HullParts:add(builder, rings, seed, params.parts)

    -- Hardpoints: decks at a place along the body (`at`, `xFactor`), else on the wings' tops, else on
    -- the fore body's top.
    for i, descriptor in ipairs(params.hardpoints or {}) do
        if descriptor.at then
            local s = scaleAt(descriptor.at)
            local x, y = HullCommon:deckPoint(HullShapes:slab(count, w * s, h * s, bevel), w * s * (descriptor.xFactor or 0.5))
            HullCommon:socketPair(builder, descriptor, x, y, (descriptor.at - 0.5) * L, nil, w * s * 0.18, builder.Tag.Body)
        elseif wingTop then
            HullCommon:socketPair(builder, descriptor, wingTop.x * (1 - 0.12 * (i - 1)), wingTop.y, wingTop.z, nil, 0.4)
        else
            local z = (0.3 - 0.5) * L
            local s = scaleAt(0.3)
            HullCommon:socketPair(builder, descriptor, w * s * 0.45, h * s, z, nil, 0.3)
        end
    end
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 35)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), generator = HullCommon:record(self.id, seed, { albedo = params.albedo }, sockets) }
end

return HardSurfaceHull()
