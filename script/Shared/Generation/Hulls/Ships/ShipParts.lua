-- What the ship families (`ShipBodies`, the files beside this one) build with: fuselages, wings, engines, canopies,
-- towers. A ship is built nose at z = -1, tail at z = 1, y up, mirrored in x.
-- Design: doc/script/ship-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local Fitted = HullBuilder.Fitted
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi
local SLAB, X, Y, Z = BodyParts.SLAB, BodyParts.X, BodyParts.Y, BodyParts.Z
local row, plates, smooth = BodyParts.row, BodyParts.plates, BodyParts.smooth

---What a ship's build works with.
---@class ShipBody
---@field skin HullSkin
---@field rng RNG For what its shape has by chance: the same draws with or without its detail
---@field d table<string, any> The family's settings, drawn
---@field m number A metre of its detail in the ship's units (`HullSkin`)
---@field main integer Its broad plating's tone
---@field crewed boolean Large enough to have decks of windows
---@field engines integer How many drives
---@field canopy boolean
---@field cargo table|nil What a kind that hauls has its cargo in: {rows, hold} (`ShipParts.holds`)
---@field bow number[]|nil {y, z} of its foremost nose on the axis

---What the parts laid on a finished family need of it.
---@class ShipShape
---@field top fun(z: number, x: number): number, number, number The hull's top at `z`, `x` of its half width out: x, y
---and its half width there
---@field wing number[]|nil {x, y, z} on the starboard wing's top, where a gun may stand
---@field fore number|nil How far forward its back reaches (its nose without it)
---@field guns table<string, ShipGunSite[]>|nil Where a capital ship's guns may stand, by their mounts' role, fore to
---aft

---@class ShipParts
local ShipParts = {}

-- A wing's section, its trailing edge at +1.
local AERO = { { 1, 0 }, { 0.45, 0.8 }, { -0.35, 1 }, { -1, 0 }, { -0.35, -1 }, { 0.45, -0.8 } }
local ROUND = BodyParts.ROUND

---Decks of windows on a ship large enough to have any, a band of machinery on a small craft.
---@return HullSkinRow
function ShipParts.decks(body, w, across)
    if body.crewed then return row(w, "windows", { across = across or 2 }) end
    return row(w, "trench", { depth = 5, pitch = 60, each = 1400 })
end

---A fuselage's faces: armour over its back and flanks, a line or a trench down each.
---@return HullSkinRow[][]
function ShipParts.fuselageFaces(body)
    local main = body.main
    local armour = row(1, "step", { tone = main, length = 80, height = 5, run = 260 })
    local flank = { row(1, "plate", { tone = main, length = 70, across = 1 }), ShipParts.decks(body, 0.7),
        row(1, "plate", { tone = main, length = 70, across = 1 }) }
    return { plates(body, 90), { armour, row(0.35, "trench", { depth = 7, pitch = 70 }), armour }, plates(body, 90),
        flank,
        plates(body, 90, Fitted.Hull), { row(1, "plate", { length = 80, across = 1 }),
            row(0.6, "trench", { depth = 7, pitch = 80 }), row(1, "plate", { length = 80, across = 1 }) },
        plates(body, 90, Fitted.Hull), flank }
end

---A body along z from `z0` to `z1`: half width `w(z)`, half height `h(z)`, its middle at height `y(z)`, `x` to the
---side.
---@param o table|nil {k, section, faces, x, mirror: on both sides}
function ShipParts.fuselage(body, z0, z1, w, h, y, o)
    o = o or {}
    if not o.x and z0 < (body.bow and body.bow[2] or 1) then body.bow = { y and y(z0) or 0, z0 } end
    for _, s in ipairs(o.mirror and { -1, 1 } or { 1 }) do
        body.skin:beam(function(t)
            local z = z0 + (z1 - z0) * t
            return { o = { s * (o.x or 0), y and y(z) or 0, z }, x = X, y = Y, w = w(z), h = h(z) }
        end, 0, 1, o.section or SLAB, o.faces or ShipParts.fuselageFaces(body), { k = o.k or 24, cap = true,
            capTone = Fitted.Dark })
    end
end

---What a blunt bow shows ahead: a dark well in a raised rim, slats across it, a sensor block among them. About `x`
---(both sides where it is off the axis), `y`, its face at `z`, `w` and `h` the bow's half sizes there.
function ShipParts.brow(body, x, y, z, w, h)
    local skin = body.skin
    if skin.plainOnly then return end
    local deep = min(w, h) * 0.16
    local wall = { { row(1, "plate", { tone = body.main, length = 40, across = 1 }) } }
    ---A short beam from `p` to `q`, `w1` and `h1` its half sizes along `u` and `v`.
    local function block(p, q, u, v, w1, h1, faces, tone)
        skin:beam(function(t)
            return { o = { p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t, p[3] + (q[3] - p[3]) * t }, x = u, y = v,
                w = w1, h = h1 }
        end, 0, 1, SLAB, faces, { k = 2, cap = true, capTone = tone })
    end
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        local c = s * x
        block({ c, y, z + deep * 0.5 }, { c, y, z - deep * 0.1 }, X, Y, w * 0.8, h * 0.72,
            { { row(1, "plain", { tone = Fitted.Dark }) } }, Fitted.Void)
        -- Its rim, a bar along each edge, and running lights on its brow.
        local rim = z - deep * 0.5
        for _, q in ipairs({ -1, 1 }) do
            block({ c - w * 0.7, y + q * h * 0.7, rim }, { c + w * 0.7, y + q * h * 0.7, rim }, Z, Y, deep, h * 0.09,
                wall)
            block({ c + q * w * 0.78, y - h * 0.6, rim }, { c + q * w * 0.78, y + h * 0.6, rim }, Z, X, deep, w * 0.07,
                wall)
            skin:bar({ c + q * w * 0.5, y + h * 0.69, z - deep * 1.5 }, { c + q * w * 0.34, y + h * 0.69,
                z - deep * 1.5 }, h * 0.03, deep * 0.15, Fitted.Window)
        end
        local n = max(3, min(7, math.floor(h / (14 * body.m))))
        for i = 1, n do
            local at, face = y + h * 0.62 * (2 * i / (n + 1) - 1), z - deep * 0.35
            skin:bar({ c - w * 0.74, at, face }, { c + w * 0.74, at, face }, h * 0.35 / n, deep * 0.4,
                i == math.ceil(n / 2) and Fitted.Accent or Fitted.Hull)
        end
        block({ c, y, z + deep * 0.2 }, { c, y, z - deep * 0.9 }, X, Y, w * 0.2, h * 0.4, wall, Fitted.Dark)
    end
end

---@class ShipWing
---@field x number Where its root is
---@field y number
---@field z number The root chord's middle
---@field span number
---@field root number Chords
---@field tip number
---@field sweep number How far back the tip's middle is
---@field rise number|nil How far up the tip is
---@field thick number Its half thickness at the root
---@field curve number|nil How much its sweep and rise gather toward the tip (1: straight)
---@field from number|nil The angle its span leaves at, radians up from level (its rise then goes across that)

---A pair of wings, mirrored in x.
---@param o ShipWing
---@return number[] top A point on the starboard one's top, some way out
function ShipParts.wings(body, o)
    local main, curve, a = body.main, o.curve or 1, o.from or 0
    local dx, dy = cos(a), sin(a)
    local rise = o.rise or 0
    local function at(t)
        local c = t ^ curve
        local along, up = o.span * t, rise * c
        return { o.x + dx * along - dy * up, o.y + dy * along + dx * up, o.z + o.sweep * c },
            o.root + (o.tip - o.root) * t ^ 0.85, o.thick * (1 - 0.72 * t)
    end
    local skinned = { { row(1, "plate", { tone = main, length = 60, across = 1 }),
        row(0.3, "trench", { depth = 3, pitch = 50 }) },
        { row(1, "step", { tone = main, length = 90, height = 3, run = 240 }) }, plates(body, 90),
        plates(body, 90, Fitted.Hull), { row(1, "plate", { length = 80, across = 1 }), row(0.35, "line"),
            row(1, "plate", { length = 80, across = 1 }) }, plates(body, 60, Fitted.Hull) }
    for _, s in ipairs({ -1, 1 }) do
        body.skin:beam(function(t)
            local p, chord, h = at(t)
            local q = at(min(t + 0.02, 1))
            local r = at(max(t - 0.02, 0))
            local d = HullSkin.unit({ q[1] - r[1], q[2] - r[2], 0 })
            return { o = { s * p[1], p[2], p[3] }, x = Z, y = { -s * d[2], d[1], 0 }, w = chord / 2, h = h }
        end, 0, 1, AERO, skinned, { k = curve == 1 and 5 or 12, cap = true, capTone = Fitted.Hull })
    end
    local p, _, h = at(0.55)
    return { p[1], p[2] + h * 0.7, p[3] }
end

---Blades standing at the tips of wings `o`, `high` up and down.
function ShipParts.winglets(body, o, high)
    local chord, x, y = o.tip * 1.15, o.x + o.span * cos(o.from or 0), o.y + (o.rise or 0) + o.span * sin(o.from or 0)
    ShipParts.fins(body, { x = x, y = y, z = o.z + o.sweep, high = high, root = max(chord, 0.1),
        tip = max(chord, 0.1) * 0.4,
        sweep = high * 0.7, thick = o.thick * 0.35, cant = 0.12 })
end

---Fins: a pair at `x` either side, or one on the keel at x = 0.
---@param o table {x, y, z, high, root, tip, sweep, thick, cant}
function ShipParts.fins(body, o)
    local main = body.main
    for _, s in ipairs(o.x == 0 and { 1 } or { -1, 1 }) do
        local d = HullSkin.unit({ s * (o.cant or 0), 1, 0 })
        body.skin:beam(function(t)
            return { o = { s * o.x + d[1] * o.high * t, o.y + d[2] * o.high * t, o.z + o.sweep * t }, x = Z,
                y = { -d[2], d[1], 0 }, w = (o.root + (o.tip - o.root) * t) / 2, h = o.thick * (1 - 0.6 * t) }
        end, 0, 1, AERO, { { row(1, "plate", { tone = main, length = 60, across = 1 }) } }, { k = 4, cap = true,
            capTone = Fitted.Accent })
    end
end

---A drive at `x`, `y`, its nozzle's mouth at `z`, `r` across, `long` forward of it (0: only the nozzle): a cowling
---with an intake at its front, a bell behind. Mirrored where `x` is not 0.
---@param o table|nil {open: an intake at its front}
function ShipParts.engine(body, x, y, z, r, long, o)
    local builder, skin, main = body.skin.builder, body.skin, body.main
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        local c = { s * x, y, z }
        if long > 0 then
            local front = o and o.open and { { r * 0.55, -long * 0.9 }, { r * 0.82, -long } }
                or { { 0, -long * 1.12 }, { r * 0.6, -long } }
            skin:turn({ front[1], front[2], { r, -long * 0.82 }, { r * 1.04, -long * 0.3 }, { r * 0.94, -r * 0.35 },
                { r * 0.94, -r * 0.1 }, { r * 0.8, -r * 0.1 } }, { { row(1, "plain", { tone = Fitted.Dark }) },
                    plates(body, 60),
                { row(1, "step", { tone = main, length = 45, height = 4, run = 90, inset = 0.1 }), row(0.35, "fins",
                    { pitch = 9, height = 2 }) }, plates(body, 45, Fitted.Hull),
                        { row(1, "plain", { tone = Fitted.Dark }) } },
                { open = true, solid = true, c = c, k = body.crewed and 32 or 24 })
        else
            skin:turn({ { r * 1.15, -r * 0.9 }, { r * 1.12, -r * 0.1 }, { r * 0.85, -r * 0.1 } },
                { plates(body, 40, Fitted.Hull),
                { row(1, "plain", { tone = Fitted.Dark }) } }, { open = true, solid = true, c = c, k = 24 })
        end
        builder:tagged(builder.Tag.Engine, function()
            local rings = {}
            for i, q in ipairs({ { -0.5, 0.55 }, { -0.1, 0.72 }, { 0.3, 0.84 }, { 0.32, 0.76 }, { -0.05, 0.5 } }) do
                local points = {}
                for k = 0, 15 do
                    local a = pi / 2 + k / 8 * pi
                    points[k + 1] = { c[1] + cos(a) * r * q[2], y + sin(a) * r * q[2], z + r * q[1] }
                end
                rings[i] = { z = z + r * q[1], points = points }
            end
            builder:loft(rings)
        end)
        builder[skin.plainOnly and "nozzle" or "exhaust"](builder, c[1], y, z + r * 0.32, r * 0.82)
    end
end

---`n` drives side by side (or in two rows) filling a tail `w` by `h` (half sizes), their mouths at `z`, on a thrust
---frame that carries them back from the hull's end at `root`.
function ShipParts.drives(body, n, y, z, w, h, root)
    local rows = (n >= 4 and h > w * 0.55 or n == 3 and h > w * 0.8) and 2 or 1
    local most = math.ceil(n / rows)
    local r = min(w / most * 0.92, h / rows * 0.95)
    -- Well into the hull and into the drives, so neither shows an end of it.
    local z0, z1 = root - r * 0.5, z - r * 0.4
    if z1 > root then
        body.skin:beam(function(t)
            local s = 1 - 0.12 * t
            return { o = { 0, y, z0 + (z1 - z0) * t }, x = X, y = Y, w = w * 0.86 * s,
                h = min(h * 0.86, rows == 2 and h or r * 0.9) * s }
        end, 0, 1, SLAB, { { row(1, "ribs", { tone = Fitted.Dark, pitch = 8, depth = 2 }) } },
            { k = 6, cap = true, capTone = Fitted.Dark })
    end
    for j = 1, rows do
        local yj = y + (rows == 1 and 0 or (j - 1.5) * h * 0.98)
        local per = j == 1 and most or n - most
        for i = 1, per do
            local x = (i - (per + 1) / 2) * 2 * w / most
            if x > -1e-6 then ShipParts.engine(body, x < 1e-6 and 0 or x, yj, z, r, 0) end
        end
    end
end

---A canopy on the hull's top, from `z` back `long`, `w` its half width, over a dark coaming with frames across it.
function ShipParts.canopy(body, y, z, long, w)
    local builder, skin = body.skin.builder, body.skin
    local function at(t)
        local s = sin(pi * (0.06 + 0.86 * t ^ 0.8)) ^ 0.7
        return w * s, w * 0.95 * s, y(z + long * t)
    end
    builder:tagged(builder.Tag.Canopy, function()
        local rings = {}
        for k = 0, 10 do
            local rx, ry, top = at(k / 10)
            local points = {}
            for i = 0, 15 do
                local a = pi / 2 + i / 8 * pi
                points[i + 1] = { cos(a) * rx, top - ry * 0.35 + sin(a) * ry }
            end
            rings[k + 1] = { z = z + long * k / 10, points = points }
        end
        builder:loft(rings)
    end)
    if skin.plainOnly then return end
    skin:beam(function(t)
        local rx, _, top = at(t)
        return { o = { 0, top, z + long * t }, x = X, y = Y, w = rx * 1.18, h = w * 0.2 }
    end, 0, 1, SLAB, { { row(1, "plain", { tone = Fitted.Dark }) } }, { k = 10, cap = true })
    for _, t in ipairs({ 0.3, 0.55 }) do
        local rx, ry, top = at(t)
        for i = 0, 7 do
            local a, b = pi * i / 8, pi * (i + 1) / 8
            local r = 1.02
            skin:bar({ cos(a) * rx * r, top - ry * 0.35 + sin(a) * ry * r, z + long * t },
                { cos(b) * rx * r, top - ry * 0.35 + sin(b) * ry * r, z + long * t }, w * 0.035)
        end
    end
end

---A bridge tower standing on the hull at `y`, `z`: `high`, half sizes `w` and `l` at its foot.
function ShipParts.bridge(body, y, z, high, w, l, lean)
    local main = body.main
    body.skin:beam(function(t)
        local s = 1 - 0.45 * smooth(t)
        return { o = { 0, y - high * 0.15 + high * 1.15 * t, z + (lean or 0) * high * t }, x = X, y = Z, w = w * s,
            h = l * s }
    end, 0, 1, SLAB, { plates(body, 40), { row(1.2, "plate", { tone = main, length = 40, across = 1 }),
        row(0.8, "windows", { across = 2 }) } }, { k = 5, cap = true, capTone = Fitted.Hull })
    -- The bridge itself, a glazed bar across the tower's head.
    body.skin:beam(function(t)
        return { o = { w * 1.05 * (2 * t - 1), y + high * 0.94, z + (lean or 0) * high - l * 0.1 }, x = Z, y = Y,
            w = l * 0.5,
            h = high * 0.1 }
    end, 0, 1, SLAB, { plates(body, 40), { row(1, "plate", { tone = main, length = 40, across = 1 }) },
        plates(body, 40),
        { row(1, "windows", { across = 1, lit = 0.9 }) } }, { k = 4, cap = true })
    body.skin:needle({ w * 0.3, y + high, z + (lean or 0) * high },
        { w * 0.3, y + high * 1.7, z + (lean or 0) * high }, 0.004)
end

---A pod or tank along z, centred, its ends plain domes.
function ShipParts.pod(body, x, y, z, long, r, faces, section)
    local dome = { { row(1, "plain", { tone = Fitted.Hull }) } }
    local wall = faces or { plates(body, 70) }
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        local function at(t)
            local e = max(0.02, 1 - math.abs(2 * t - 1) ^ 6) ^ 0.5
            return { o = { s * x, y, z - long / 2 + long * t }, x = X, y = Y, w = r * e, h = r * e }
        end
        local k = body.skin.plainOnly and 1 or 6
        local around = body.skin.plainOnly and BodyParts.HEX or section or ROUND
        body.skin:beam(at, 0, 0.16, around, dome, { k = k, cap = true, capTone = Fitted.Hull })
        body.skin:beam(at, 0.16, 0.84, around, wall, { k = k == 1 and 1 or 8 })
        body.skin:beam(at, 0.84, 1, around, dome, { k = k, cap = true, capTone = Fitted.Hull })
    end
end

---A hold at `x` (both sides where it is off the axis), `y`, about `z`: a box, a drum or a tank, `long` along z, `r`
---its half size.
---@param kind string "box", "drum" or "tank"
function ShipParts.hold(body, kind, x, y, z, long, r)
    -- A grown hull's many holds have broad scales and few sides, or they would be most of its triangles.
    local function shell(long, across)
        if body.skin.language.round then
            return row(1, "scales", { tone = body.main, length = long * 2.4, width = 95, height = 7 })
        end
        return row(1, "plate", { tone = body.main, length = long, across = across })
    end
    if kind == "tank" then
        ShipParts.pod(body, x, y, z, long, r * 0.96, { { shell(75, 1), row(0.12, "line") } },
            body.skin.language.round and BodyParts.HEX or ROUND)
        return
    elseif kind == "drum" then
        ShipParts.pod(body, x, y, z, long, r, { { shell(50, 1), row(0.4, "ribs", { pitch = 14 }) } },
            BodyParts.HEX)
        return
    end
    local boxed = { { shell(85, 1) }, { shell(60, 2) }, { shell(85, 1) },
        { shell(75, 1), row(0.35, "fins", { pitch = 12 }), shell(75, 1) } }
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        body.skin:beam(function(t)
            return { o = { s * x, y, z - long * 0.48 + long * 0.96 * t }, x = X, y = Y, w = r * 0.9, h = r * 0.78 }
        end, 0, 1, SLAB, boxed, { k = 2, cap = true, straight = true, capTone = Fitted.Dark })
        -- Its doors: a leaf either side of the middle, in the frame of each end.
        for _, q in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                return { o = { s * x + q * r * 0.34, y, z - long * 0.492 + long * 0.984 * t }, x = X, y = Y,
                    w = r * 0.3, h = r * 0.56 }
            end, 0, 1, BodyParts.BOX, { { row(1, "plain") } }, { k = 1, cap = true, straight = true,
                capTone = Fitted.Hull })
        end
    end
end

---A row of `n` holds from `z0` to `z1`, at `at(z)` = x, y, a cradle between each two that reaches back to
---`root(z)` = x, y.
function ShipParts.holds(body, kind, n, z0, z1, r, at, root)
    local long = (z1 - z0) / n
    for i = 0, n - 1 do
        local z = z0 + long * (i + 0.5)
        local x, y = at(z)
        ShipParts.hold(body, kind, x, y, z, long * 0.9, r)
    end
    for i = 1, n - 1 do
        local z = z0 + long * i
        local x, y = at(z)
        local fx, fy = root(z)
        for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
            body.skin:bar({ s * fx, fy, z }, { s * x, y, z }, r * 0.5, 0.012, Fitted.Dark)
        end
    end
end

return ShipParts
