-- What the gate families (`GateBodies`, the files beside this one) build with: rings that may stand broken, beams from
-- place to place, clamps. A gate is built round its axis, z, its front toward -z; its mouth is `R` across its radius.
-- Design: doc/script/gate-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local Fitted = HullBuilder.Fitted
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi
local SLAB, Z, row, plates = BodyParts.SLAB, BodyParts.Z, BodyParts.row, BodyParts.plates

---What a gate's build works with.
---@class GateBody
---@field skin HullSkin
---@field d table<string, any> The family's settings and those every gate has, drawn
---@field R number The mouth's radius
---@field main integer Its broad plating's tone
---@field gone table<integer, boolean> Which of the `ARCS` arcs round it are not there
---@field state string
---@field rng RNG

---@class GateParts
local GateParts = {}

-- The arcs a gate's circle is broken by.
local ARCS = 16
GateParts.ARCS = ARCS

---Whether the gate stands at angle `a`.
function GateParts.stands(body, a)
    return not body.gone[math.floor((a % (2 * pi)) / (2 * pi) * ARCS) + 1]
end

---The parts of the arc from `a0` to `a1` that stand, {from, to} each; the whole of it where all does.
function GateParts.spans(body, a0, a1)
    local spans, step, from = {}, 2 * pi / ARCS, nil
    if not next(body.gone) then return { { a0, a1 } } end
    local a = a0
    while a < a1 - 1e-6 do
        local b = min(a1, (math.floor(a / step + 1e-6) + 1) * step)
        if GateParts.stands(body, (a + b) / 2) then
            from = from or a
        elseif from then
            spans[#spans + 1] = { from, a }
            from = nil
        end
        a = b
    end
    if from then spans[#spans + 1] = { from, a1 } end
    return spans
end

---A ring round the axis, `k` steps round (half of them from afar): the section `points` ({radius, z}), where the
---gate stands.
function GateParts.ring(body, k, points, faces)
    if body.skin.plainOnly then k = k / 2 end
    for _, s in ipairs(GateParts.spans(body, 0, 2 * pi)) do
        local whole = s[2] - s[1] > 2 * pi - 1e-6
        body.skin:turn(points, faces, { a0 = s[1], a1 = s[2], cap = not whole, capTone = Fitted.Dark,
            k = math.ceil(k * (s[2] - s[1]) / (2 * pi)) })
    end
end

---The section of a ring from `r0` out to `r1`, `z0` to `z1`, its inner face sunk between two lips, and its faces:
---armour outside, decks at the sides, machinery and a line of light within.
---@return number[][] points, HullSkinRow[][] faces
function GateParts.section(body, r0, r1, z0, z1)
    local t, d, zm = r1 - r0, z1 - z0, (z0 + z1) / 2
    local main = body.main
    local armour = row(1, "step", { tone = main, length = 90, height = 7, run = 240 })
    local points = { { r0, z0 + d * 0.3 }, { r0 + t * 0.3, z0 }, { r1 - t * 0.25, z0 }, { r1, z0 + d * 0.28 },
        { r1, z1 - d * 0.28 }, { r1 - t * 0.25, z1 }, { r0 + t * 0.3, z1 }, { r0, z1 - d * 0.3 },
        { r0 + t * 0.12, zm } }
    return points, { plates(body, 70), { armour, row(0.45, "windows", { across = 2 }), armour }, plates(body, 90),
        { row(1, "plate", { tone = main, length = 100, across = 1 }), row(0.7, "trench", { depth = 8, pitch = 60 }),
            row(1, "plate", { tone = main, length = 100, across = 1 }) }, plates(body, 90),
        { row(1, "plate", { length = 80, across = 1 }), row(0.8, "fins", { pitch = 12 }),
            row(1, "plate", { length = 80, across = 1 }) }, plates(body, 70, Fitted.Hull),
        { row(1, "trench", { depth = 5, pitch = 40 }), row(0.3, "plain", { tone = Fitted.Window }) },
        { row(0.3, "plain", { tone = Fitted.Window }), row(1, "trench", { depth = 5, pitch = 40 }) } }
end

---The point at angle `a`, `r` out, at `z`.
function GateParts.at(a, r, z) return { cos(a) * r, sin(a) * r, z } end

---A beam whose middle runs along `path(t)`, its side `side(t)` (made square to it), half sizes `w(t)`, `h(t)`.
---@param o table|nil {section, faces, k, t0, t1}
function GateParts.beam(body, path, side, w, h, o)
    o = o or {}
    body.skin:beam(function(t)
        local d = HullSkin.unit(HullSkin.sub(path(min(t + 0.01, 1)), path(max(t - 0.01, 0))))
        local s = side(t)
        local q = s[1] * d[1] + s[2] * d[2] + s[3] * d[3]
        s = HullSkin.unit({ s[1] - d[1] * q, s[2] - d[2] * q, s[3] - d[3] * q })
        local y = { d[2] * s[3] - d[3] * s[2], d[3] * s[1] - d[1] * s[3], d[1] * s[2] - d[2] * s[1] }
        return { o = path(t), x = s, y = y, w = w(t), h = h(t) }
    end, o.t0 or 0, o.t1 or 1, o.section or SLAB, o.faces or GateParts.armoured(body), { k = o.k or 12, cap = true,
        capTone = o.capTone or Fitted.Dark })
end

---A beam's faces: armour above and below, decks along its flanks.
---@return HullSkinRow[][]
function GateParts.armoured(body)
    local main = body.main
    local armour = { row(1, "step", { tone = main, length = 80, height = 6, run = 220 }),
        row(0.4, "trench", { depth = 6, pitch = 60 }), row(1, "step", { tone = main, length = 80, height = 6,
            run = 220 }) }
    local flank = { row(1, "plate", { tone = main, length = 70, across = 1 }), row(0.7, "windows", { across = 2 }),
        row(1, "plate", { tone = main, length = 70, across = 1 }) }
    return { plates(body, 80), armour, plates(body, 80), flank }
end

---A housing clamped over the ring at angle `a`: from `r0` out to `r1`, `z0` to `z1`, half width `w`.
function GateParts.clamp(body, a, r0, r1, z0, z1, w)
    if not GateParts.stands(body, a) then return end
    local c, s, rm = cos(a), sin(a), (r0 + r1) / 2
    body.skin:beam(function(t)
        local e = 0.58 + 0.42 * BodyParts.smooth(4 * min(t, 1 - t))
        return { o = { c * rm, s * rm, z0 + (z1 - z0) * t }, x = { -s, c, 0 }, y = { c, s, 0 }, w = w * e,
            h = (r1 - r0) / 2 * (0.8 + 0.2 * e) }
    end, 0, 1, SLAB, GateParts.armoured(body), { k = 10, cap = true, capTone = Fitted.Hull })
    -- A lit head on either end, drawn in.
    local head = { plates(body, 40), { row(1, "plate", { tone = body.main, length = 40, across = 1 }) },
        plates(body, 40), { row(1, "windows", { across = 1 }) } }
    for _, q in ipairs({ { z0, -1 }, { z1, 1 } }) do
        body.skin:beam(function(t)
            return { o = { c * rm, s * rm, q[1] + q[2] * body.R * (0.055 * t - 0.01) }, x = { -s, c, 0 },
                y = { c, s, 0 },
                w = w * (0.46 - 0.1 * t), h = (r1 - r0) / 2 * (0.62 - 0.12 * t) }
        end, 0, 1, SLAB, head, { k = 3, cap = true })
    end
end

---Vanes that shed heat, standing out from the ring at angle `a`: thin panels side by side.
function GateParts.vanes(body, a, r0, long, z, n)
    if not GateParts.stands(body, a) then return end
    for i = 1, n do
        local zi = z + (i - 1) * body.R * 0.075
        GateParts.beam(body, function(t) return GateParts.at(a, r0 + long * t, zi) end,
            function() return { -sin(a), cos(a), 0 } end, function(t) return body.R * 0.13 * (1 - 0.35 * t) end,
            function() return body.R * 0.006 end,
            { k = 3, faces = { { row(1, "plain", { tone = Fitted.Panel }) }, { row(1, "fins", { pitch = 14,
                depth = 2 }) } }, section = BodyParts.BOX, capTone = Fitted.Panel })
    end
end

---A lattice in the arcs that are still open, `r` out: what a gate is built in.
function GateParts.scaffold(body, r, w)
    for i = 1, ARCS do
        if body.gone[i] then
            local a0, a1 = (i - 1) / ARCS * 2 * pi, i / ARCS * 2 * pi
            body.skin:lattice(GateParts.at(a0, r, 0), GateParts.at(a1, r, 0), w, w * 0.09)
        end
    end
end

---Struts left bare where the ring is broken off.
function GateParts.stumps(body, r, reach)
    local R, rng = body.R, body.rng
    for i = 1, ARCS do
        for _, q in ipairs({ -1, 1 }) do
            if body.gone[i] and not body.gone[(i - 1 + q) % ARCS + 1] then
                local a = (i - 1 + (q > 0 and 1 or 0)) / ARCS * 2 * pi
                for _ = 1, 5 do
                    local at, z = r + rng:getUniformRange(-1, 1) * reach, rng:getUniformRange(-1, 1) * reach
                    local out = -q * rng:getUniformRange(0.05, 0.22)
                    body.skin:bar(GateParts.at(a - out * -0.1, at, z), GateParts.at(a + out, at
                        + rng:getUniformRange(-0.04, 0.04) * R, z + rng:getUniformRange(-0.05, 0.05) * R), R * 0.006,
                        nil, Fitted.Dark)
                end
            end
        end
    end
end

GateParts.Z = Z
return GateParts
