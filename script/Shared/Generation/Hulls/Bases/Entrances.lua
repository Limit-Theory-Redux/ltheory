-- The way into an asteroid base's cave (`EntranceSpec`): one collar grown into the throat's walls round the way
-- through, its lining lit, a crown of the form's own standing out of it, buttresses gripping the rock and arms out to
-- the berths outside; and what shuts or serves it by its kind: a den's blast door, a hideout's hangar slot, a mine's
-- headframe. Built about the frame's middle, z out of the cave, in kit units.
-- Design: doc/script/asteroid-bases.md

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Fitted = HullBuilder.Fitted

local X, Y, Z, SLAB, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.SLAB, Parts.row, Parts.plates
local cos, sin, pi, max, min = math.cos, math.sin, math.pi, math.max, math.min

---@class BaseEntrances
local Entrances = {}

---The shared inputs of an entrance, built about a cave's throat along z (out of the cave toward +z), the frame's
---middle at z = 0:
---@class EntranceSpec
---@field r number The radius the way through needs (nothing of it nearer the axis than `r - tr / 2`)
---@field tr number The frame's section across
---@field th number The frame's section along z
---@field walls (number|false)[] How far the throat's walls are along the frame's rays, evenly round from
---angle 0 (false where one met nothing); empty for a frame on no walls
---@field wallAt fun(a: number, z: number): number|nil How far the walls are along the angle `a` at `z`
---(nil where none is near); the collar reaches them. Optional: `walls` when nil
---@field struts table[] {angle, reach, z}: buttresses out to the walls
---@field arms table[] {angle, reach, out}: arms out to the berths outside it
---@field mouthZ number How far out along z the cave's mouth is
---@field lamps integer How many lamps round it
---@field sink number|nil How far back in the throat a cut-in entrance sits, in `r`s (0 by default), from
---the frame's middle or from the mouth where the frame stands out past it
---@field rim number|nil 0..1: how far a cut-in entrance's opening follows the throat's rim

-- Places round the collar its outer edge is measured at.
local ROUND = 72

---How far the walls are along `a` between the depths `zf` and `zb`; nil where none is near.
local function wallOf(m, a, zf, zb)
    if m.wallAt then return m.wallAt(a, zf) or m.wallAt(a, (zf + zb) / 2) or m.wallAt(a, zb) end
    local n = #(m.walls or {})
    if n == 0 then return nil end
    local u = (a / (2 * pi)) % 1 * n
    local i = math.floor(u)
    local w0, w1 = m.walls[i % n + 1], m.walls[(i + 1) % n + 1]
    return w0 and w1 and w0 + (w1 - w0) * (u - i) or w0 or w1 or nil
end

---Whether the angle `a` is within `near` of any of `list`'s ({angle, ...} each).
local function taken(list, a, near)
    for _, q in ipairs(list) do
        if math.abs(math.atan2(sin(a - q[1]), cos(a - q[1]))) < near then return true end
    end
    return false
end

---The opening: the form's plan `aspect` as long as wide, turned `turn`, no nearer the axis than `r` anywhere; `at(a)`
---how far out its edge is along an angle, `plan` its corners.
local function openingOf(body, r, aspect, turn)
    local plan = Base.planOf(body.form)
    local c, s = cos(turn), sin(turn)
    if not plan then
        plan = {}
        for i = 0, 23 do plan[i + 1] = { cos(i * pi / 12), sin(i * pi / 12) } end
    end
    -- Its nearest side touches the way through.
    local inner = math.huge
    for i = 1, #plan do
        local a, b = plan[i], plan[i % #plan + 1]
        local ax, ay, bx, by = a[1] * aspect, a[2], b[1] * aspect, b[2]
        inner = min(inner, math.abs(ax * by - ay * bx) / math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2))
    end
    local points = {}
    for i, p in ipairs(plan) do
        local x, y = p[1] * aspect * r / inner, p[2] * r / inner
        points[i] = { x * c - y * s, x * s + y * c }
    end
    return points
end

---What stands in the crown round the collar, by form: each a build at `o` with `out` its way from the axis, `side`
---round it, `h` high and `w` half wide.
local CROWNS = {}

-- Ribbed blocks, a light at each head.
function CROWNS.industrial(body, o, out, side, h, w)
    body.skin:beam(function(t) return { o = { o[1] + out[1] * h * 0.12 * t, o[2] + out[2] * h * 0.12 * t,
        o[3] + h * t },
        x = side, y = out, w = w * (1 - 0.25 * t), h = w * (0.8 - 0.25 * t) } end, 0, 1, Parts.BLOCK,
            { plates(body, 34),
        { row(1, "plate", { tone = body.main, length = 34 }), row(0.7, "ribs", { pitch = 13, depth = 4 }),
            row(1, "plate", { tone = body.main, length = 34 }) } }, { k = 6, cap = true, capTone = Fitted.Hull })
    Base.lamp(body, { o[1] + out[1] * h * 0.12, o[2] + out[2] * h * 0.12, o[3] + h }, Z, w * 0.16)
end

-- Cut shards leaning out, a line of light up each.
function CROWNS.crystalline(body, o, out, side, h, w)
    body.skin:beam(function(t)
        local lean = h * 0.5 * t
        return { o = { o[1] + out[1] * lean, o[2] + out[2] * lean, o[3] - h * 0.25 + h * 1.4 * t }, x = side, y = out,
            w = w * 0.85 * (1 - t) ^ 0.7 + 0.01, h = w * 0.6 * (1 - t) ^ 0.7 + 0.008 }
    end, 0, 1, Parts.HEX, { plates(body, 60), { row(1, "plate", { tone = body.main, length = 70 }), row(0.16, "line",
        { tone = Fitted.Window }), row(1, "plate", { tone = body.main, length = 70 }) } }, { k = 8, cap = true })
end

-- Claws grown out and curling back in, clear of the way through.
function CROWNS.organic(body, o, out, side, h, w)
    body.skin:beam(function(t)
        local lean = h * 0.42 * sin(pi * min(1, t * 0.95))
        return { o = { o[1] + out[1] * lean, o[2] + out[2] * lean, o[3] - h * 0.15 + h * 1.35 * t }, x = side, y = out,
            w = w * 0.8 * (1 - t) ^ 0.6 + 0.012, h = w * (1 - t) ^ 0.6 + 0.012 }
    end, 0, 1, Parts.ROUND, { plates(body, 40) }, { k = 12, cap = true })
end

-- Pylons, square and tall, a slit of light down their faces.
function CROWNS.ancient(body, o, out, side, h, w)
    body.skin:beam(function(t) return { o = { o[1], o[2], o[3] + h * 1.3 * t }, x = side, y = out,
        w = w * 1.5 * (1 - 0.22 * t), h = w * 1.2 * (1 - 0.22 * t) } end, 0, 1, Parts.SLAB, { plates(body, 70),
        { row(1, "step", { tone = body.main, length = 60, height = 5 }), row(0.3, "windows", { across = 1 }),
            row(1, "step", { tone = body.main, length = 60, height = 5 }) } }, { k = 6, cap = true,
            capTone = Fitted.Hull })
    body.skin:beam(function(t) return { o = { o[1], o[2], o[3] + h * (1.3 + 0.12 * t) }, x = side, y = out,
        w = w * 1.4 * (1 - 0.6 * t), h = w * 1.1 * (1 - 0.6 * t) } end, 0, 1, SLAB, { plates(body, 40, Fitted.Accent) },
        { k = 1, cap = true, capTone = Fitted.Hull })
end

---The collar: a lining through the rock, a lip round the way through, a stepped face out to the throat's walls and a
---little into them (no further out than `broad` where none is near). Returns {points, at(a) how far out its lip's
---crest is, zf its face's height}.
local function collar(body, m, aspect)
    local d, skin, tr, th = body.d, body.skin, m.tr, m.th
    local points = openingOf(body, m.r * 1.01, aspect, d.turn)
    local lip, zb, most = tr * d.lip, -th * 2.6, m.r * d.broad
    -- A cut-in one's opening follows the throat's rim, a share of the way.
    local rim = m.rim or 0
    if rim > 0 then
        for _, p in ipairs(points) do
            local l = math.sqrt(p[1] * p[1] + p[2] * p[2])
            local w = wallOf(m, math.atan2(p[2], p[1]), 0, zb)
            local want = w and w - lip * 1.5
            if want and want > l then
                local s = 1 + (min(want, l * 1.35) - l) * rim / l
                p[1], p[2] = p[1] * s, p[2] * s
            end
        end
    end
    -- How far its face reaches out round it, evened out from place to place.
    local reach, even = {}, {}
    for i = 0, ROUND - 1 do reach[i] = wallOf(m, i / ROUND * 2 * pi, 0, zb) or false end
    local function edgeOf(a)
        local u = (a / (2 * pi)) % 1 * ROUND
        local i = math.floor(u)
        local e0, e1 = even[i % ROUND], even[(i + 1) % ROUND]
        return e0 + (e1 - e0) * (u - i)
    end
    local function lipOf(a)
        local far = 0
        for i, p in ipairs(points) do
            local q = points[i % #points + 1]
            local ex, ey = q[1] - p[1], q[2] - p[2]
            local den = cos(a) * ey - sin(a) * ex
            if math.abs(den) > 1e-9 then
                local t = (p[1] * ey - p[2] * ex) / den
                local u = (p[1] * sin(a) - p[2] * cos(a)) / den
                if t > 0 and u >= -1e-6 and u <= 1 + 1e-6 then far = max(far, t) end
            end
        end
        return far
    end
    for i = 0, ROUND - 1 do
        local own = lipOf(i / ROUND * 2 * pi)
        even[i] = min(reach[i] and reach[i] + tr or own + lip + tr, own + most)
        even[i] = max(even[i], own + lip * 1.5)
    end
    local function at(j, x, y)
        local l = math.sqrt(x * x + y * y)
        local ux, uy = x / l, y / l
        local out = edgeOf(math.atan2(uy, ux))
        local q = ({ { out, zb }, { out, -th * 0.15 }, { l + lip + (out - l - lip) * 0.55, th * 0.3 },
            { l + lip + (out - l - lip) * 0.5, th * 0.62 }, { l + lip * 1.02, th * 0.75 }, { l + lip * 0.9, th * 1.35 },
            { l + lip * 0.22, th * 1.5 }, { l, th * 1.1 }, { l, zb } })[j]
        return { ux * q[1], uy * q[1], q[2] }
    end
    local shine = { row(1, "line", { tone = body.rough > 0.3 and Fitted.Accent or Fitted.Window }) }
    Base.bands(body, points, 9, at, {
        plates(body, 60, Fitted.Hull),
        { row(1, "step", { tone = Fitted.Hull, length = 46, height = 4, run = 130 }) },
        { row(1, "ribs", { pitch = 16, depth = 4 }) },
        { row(0.8, "plate", { tone = body.main, length = 50 }), row(0.45, "trench", { depth = 6 }),
            row(0.8, "plate", { tone = body.main, length = 42 }) },
        { row(1, "windows", { across = 1 }) },
        { row(1, "plate", { tone = body.main, length = 44, across = 1 }) },
        shine,
        { row(0.7, "plate", { length = 50 }), row(0.12, "line", { tone = Fitted.Window }), row(0.5, "trench",
            { depth = 6 }), row(0.12, "line", { tone = Fitted.Window }), row(1, "plate", { length = 50 }) },
    }, max(3, math.floor(60 / #points)))
    return { points = points, at = lipOf, lip = lip, edge = edgeOf, face = th * 0.6 }
end

---The crown, the buttresses, the arms and the lamps round a collar `c`.
local function dress(body, m, c, clear)
    local d, skin, tr, th = body.d, body.skin, m.tr, m.th
    -- Buttresses out to the rock, over the collar's face.
    for _, s in ipairs(m.struts or {}) do
        local x, y = cos(s[1]), sin(s[1])
        local r0 = c.at(s[1]) + c.lip * 0.7
        local far = s[2] + tr * 0.6
        if far > r0 then
            local a, b = { x * r0, y * r0, th * 0.9 }, { x * far, y * far, (s[3] or 0) - th * 0.3 }
            skin:beam(function(t)
                local foot = 1 - 0.3 * t + 0.8 * Parts.smooth((t - 0.7) / 0.3)
                return { o = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
                    + tr * 0.9 * sin(pi * t) }, x = { -y, x, 0 }, y = Z, w = tr * 0.95 * foot, h = tr * 0.8 * foot }
            end, 0, 1, SLAB, { plates(body, 34, Fitted.Hull), { row(1, "plate", { tone = body.main, length = 40 }),
                row(0.5, "trench", { depth = 5 }), row(1, "plate", { tone = body.main, length = 40 }) } }, { k = 10,
                    cap = true })
        end
    end
    -- Arms out to the berths outside, a landing at each one's end.
    for _, q in ipairs(m.arms or {}) do
        local x, y = cos(q[1]), sin(q[1])
        local r0 = c.at(q[1]) + c.lip * 0.4
        local a, b = { x * r0, y * r0, th * 0.4 }, { x * q[2], y * q[2], q[3] }
        local along = HullSkin.unit(HullSkin.sub(b, a))
        local side = { -y, x, 0 }
        local up = HullSkin.cross(side, along)
        skin:beam(function(t) return { o = HullSkin.lerp(a, b, t), x = side, y = up, w = tr * (1.25 - 0.55 * t),
            h = tr * (0.85 - 0.35 * t) } end, 0, 1, SLAB, { plates(body, 44), { row(1, "plate", { tone = body.main,
                length = 44 }), row(0.6, "trench", { depth = 5 }), row(1, "plate", { tone = body.main, length = 44 }) },
                plates(body, 44), { row(1, "windows", { across = 1 }) } }, { k = 18, cap = true })
        local w = tr * 1.7
        skin.builder:framed({ o = b, x = side, y = { x, y, 0 }, z = Z }, function()
            Base.stack(body, { { w * 0.5, -w * 0.9 }, { w * 0.9, -w * 0.25 }, { w, 0 }, { w * 0.86, w * 0.2 }, { 0,
                w * 0.2 } }, { { row(1, "ribs", { pitch = 13, depth = 3 }) }, { row(1, "windows", { across = 1 }) },
                plates(body, 26, Fitted.Accent), Base.roof(body) }, { aspect = 1.25 })
            for i = 0, 3 do
                local e = (i + 0.5) * pi / 2
                Base.lamp(body, { cos(e) * w * 0.8, sin(e) * w * 0.8, w * 0.26 }, Z, w * 0.06,
                    HullBuilder.Light.Green)
            end
        end)
    end
    -- The crown, clear of both.
    local n = d.crown
    for i = 0, n - 1 do
        local a = d.turn + (i + 0.5) * 2 * pi / n
        local x, y = cos(a), sin(a)
        local w = min(c.lip * 0.62, pi * m.r / n * 0.5)
        if not taken(m.arms or {}, a, 0.3) and not taken(m.struts or {}, a, 0.16) and not (clear and clear(a)) then
            local r = c.at(a) + c.lip * 0.62
            local h = m.r * d.crownHigh * body.rng:getUniformRange(0.8, 1.15)
            ;(CROWNS[body.form] or CROWNS.industrial)(body, { x * r, y * r, th * 0.9 }, { x, y, 0 }, { -y, x, 0 }, h, w)
        end
    end
    for i = 0, (m.lamps or 0) - 1 do
        local a = d.turn + (i + body.rng:getUniformRange(0.2, 0.8)) * 2 * pi / m.lamps
        local r = c.at(a) + c.lip * 0.5
        Base.lamp(body, { cos(a) * r, sin(a) * r, th * 1.62 }, { -cos(a) * 0.5, -sin(a) * 0.5, 1 }, tr * 0.16)
    end
end

---The frame an entrance's doors stand in: x along its opening's longer side, y across it.
local function doorway(body, build)
    local c, s = cos(body.d.turn), sin(body.d.turn)
    body.skin.builder:framed({ o = { 0, 0, 0 }, x = { c, s, 0 }, y = { -s, c, 0 }, z = Z }, build)
end

---A pirate den's blast door: two thick leaves run in from the collar's sides, one further shut than the other, the
---leading edge of each barred in the accent, a guardhouse over them.
function Entrances.blastDoor(body, m, aspect)
    local skin, r, th = body.skin, m.r, m.th
    local c = collar(body, m, aspect)
    local long, wide = r * aspect, r * 1.0
    doorway(body, function()
        for _, q in ipairs({ -1, 1 }) do
            local in0 = r * 1.03 + (q > 0 and 0.12 or 0.02) * long
            local out = max(long + c.lip * 0.9, in0 + r * 0.25)
            local z = -th * (q > 0 and 0.5 or 1.3)
            skin:beam(function(t) return { o = { q * (in0 + (out - in0) * t), 0, z }, x = Y, y = Z, w = wide * 0.98,
                h = th * 0.36 } end, 0, 1, SLAB, { plates(body, 40), { row(1, "step", { tone = body.main, length = 44,
                    height = 6, run = 110 }), row(0.5, "ribs", { pitch = 14, depth = 5 }), row(1, "step",
                    { tone = body.main, length = 44, height = 6, run = 110 }) } }, { k = 5, cap = true })
            skin:beam(function(t) return { o = { q * in0, wide * 0.94 * (2 * t - 1), z }, x = X, y = Z, w = m.tr * 0.3,
                h = th * 0.44 } end, 0, 1, SLAB,
                    { { row(1, "ribs", { pitch = 22, depth = 4, tone = Fitted.Accent }) } },
                { k = 6, cap = true })
        end
        local y = wide + c.lip * 0.9
        Base.stack(body, { { c.lip * 0.75, th * 0.8 }, { c.lip * 0.75, th * 1.9 }, { c.lip * 0.9, th * 2.1 },
            { c.lip * 0.9, th * 2.6 }, { c.lip * 0.7, th * 2.9 }, { 0, th * 2.9 } }, { plates(body, 34),
            plates(body, 26, Fitted.Hull), { row(1, "windows", { across = 1, lit = 0.6 }) }, plates(body, 28),
            Base.roof(body) }, { x = long * 0.15, y = y, aspect = 2.2 })
    end)
    dress(body, m, c, function(a) return math.abs(math.atan2(sin(a - body.d.turn - pi / 2),
        cos(a - body.d.turn - pi / 2))) < 0.5 end)
end

---A hideout's hangar slot: a long opening, its door hauled up over it in sections, one hanging lower than the rest,
---containers stacked at its foot.
function Entrances.hangarSlot(body, m, aspect)
    local skin, r, th, rng = body.skin, m.r, m.th, body.rng
    local c = collar(body, m, aspect)
    local long, wide = r * aspect, r
    doorway(body, function()
        local n = rng:getInt(4, 6)
        for i = 0, n - 1 do
            local x, w = long * 0.86 * ((2 * i + 1) / n - 1), long * 0.84 / n
            local y0 = wide + c.lip * (0.35 + 0.5 * body.rough * rng:getUniform())
            local high = wide * rng:getUniformRange(0.42, 0.55)
            local lean = body.rough * rng:getUniformRange(-0.06, 0.06)
            skin:beam(function(t) return { o = { x + lean * high * t, y0 + high * t, th * 1.75 + high * 0.16 * t },
                x = X, y = Z, w = w, h = th * 0.2 } end, 0, 1, SLAB, { plates(body, 26), { row(1, "ribs", { pitch = 13,
                    depth = 4, tone = i % 3 == 1 and Fitted.Accent or body.main }) } }, { k = 5, cap = true })
        end
        skin:beam(function(t) return { o = { long * 0.98 * (2 * t - 1), wide + c.lip * 0.75, th * 1.45 }, x = Y, y = Z,
            w = c.lip * 0.4, h = th * 0.32 } end, 0, 1, SLAB, { plates(body, 40), { row(1, "trench", { depth = 5 }) } },
            { k = 12, cap = true })
        local l = r * 0.15
        for i = 0, rng:getInt(4, 7) do
            local x = long * (-0.7 + 0.22 * i)
            for k = 1, rng:getInt(1, 3) do
                Base.container(body, { x, -wide - c.lip * 0.62, th * 1.4 + l * 0.42 * (2 * k - 1) }, X, l, l * 0.4,
                    ({ body.main, Fitted.Accent, Fitted.Hull })[rng:getInt(1, 3)])
            end
        end
    end)
    dress(body, m, c, function(a) return math.abs(sin(a - body.d.turn)) > 0.55 end)
end

---A mine's headframe: a gantry standing over the way in, its hoist running along the beam, a gallery from it back into
---the rock.
function Entrances.headframe(body, m, aspect, gantry)
    local skin, r, tr, th = body.skin, m.r, m.tr, m.th
    local c = collar(body, m, aspect)
    local long, wide = r * aspect, r
    local top = max(m.mouthZ or 0, 0) + r * gantry
    doorway(body, function()
        local y, x = wide + max(c.lip * 0.8, tr * 2.4), long * 0.62
        for _, q in ipairs({ -1, 1 }) do
            skin:lattice({ q * x, y, th * 0.5 }, { q * x * 0.86, y * 1.02, top }, tr * 0.7, tr * 0.12)
            -- Its back leg down to the collar's edge, a splayed foot under each.
            local back = y + max(tr * 3, r * 0.42)
            skin:lattice({ q * x * 1.1, back, 0 }, { q * x * 0.86, y * 1.05, top * 0.86 }, tr * 0.42, tr * 0.09)
            for _, f in ipairs({ { q * x, y }, { q * x * 1.1, back } }) do
                Base.stack(body, { { tr * 1.5, 0 }, { tr * 1.5, th * 0.8 }, { tr * 1.1, th * 1.1 }, { 0, th * 1.1 } },
                    { plates(body, 30), plates(body, 24), plates(body, 24) }, { x = f[1], y = f[2] })
            end
        end
        skin:beam(function(t) return { o = { x * 1.15 * (2 * t - 1), y * 1.02, top }, x = Y, y = Z, w = tr * 1.0,
            h = tr * 0.9 } end, 0, 1, SLAB, { plates(body, 40), { row(1, "plate", { tone = body.main, length = 40 }),
                row(0.6, "trench", { depth = 5 }) }, plates(body, 40), { row(1, "windows", { across = 2 }) } },
                { k = 14, cap = true })
        -- The hoist house running along it, its lights down into the mouth.
        Movers.moving(body, { 0, y, top }, X, { kind = "crane", rate = body.move.craneRate, slide = x * 0.62 },
            function()
                skin:beam(function(t) return { o = { 0, y * 1.02 - tr * (1.7 * t - 0.4), top + tr * 1.35 }, x = X,
                    y = Z,
                    w = tr * 1.5, h = tr * 0.9 } end, 0, 1, SLAB, { plates(body, 28, Fitted.Accent), { row(1, "plate",
                        { tone = Fitted.Accent, length = 30 }) }, plates(body, 28), { row(1, "windows",
                        { across = 1 }) } }, { k = 4, cap = true })
                skin:beam(function(t) return { o = { 0, y - tr * 1.7, top + tr * (0.9 - 2.4 * t) }, x = X, y = Y,
                    w = tr * 0.55, h = tr * 0.42 } end, 0, 1, SLAB, { plates(body, 24) }, { k = 3, cap = true })
                for k = -1, 1, 2 do
                    Base.lamp(body, { k * tr * 0.9, y - tr * 1.4, top - tr * 0.1 }, { 0, -0.6, -1 }, tr * 0.2,
                        HullBuilder.Light.Work)
                end
            end)
        -- A gallery down from the beam into the rock behind.
        local a, b = { x * 0.4, y * 1.1, top - tr * 0.4 }, { x * 0.55, y + top * 1.15, -th * 2 }
        local d = HullSkin.unit(HullSkin.sub(b, a))
        skin:beam(function(t) return { o = HullSkin.lerp(a, b, t), x = X, y = HullSkin.cross(X, d), w = tr * 0.8,
            h = tr * 0.55 } end, 0, 1, SLAB, { plates(body, 40), { row(1, "ribs", { pitch = 15, depth = 4 }) },
                plates(body, 40), { row(1, "windows", { across = 1 }) } }, { k = 16, cap = true })
    end)
    dress(body, m, c, function(a) return sin(a - body.d.turn) > 0.25 end)
end

---Builds the entrance `kind` into `body` for the throat `m`, set back in it by `m.sink`.
---@param body BaseBody
---@param kind string A key of `Entrances` (blastDoor, hangarSlot, headframe)
---@param m EntranceSpec
---@param own table<string, any> The kind's settings, drawn
function Entrances.build(body, kind, m, own)
    local sink = (m.sink or 0) > 0 and m.r * m.sink + max(0, -(m.mouthZ or 0)) or 0
    local spec = {}
    for k, v in pairs(m) do spec[k] = v end
    if sink > 0 then
        if m.wallAt then spec.wallAt = function(a, z) return m.wallAt(a, z - sink) end end
        spec.struts, spec.arms = {}, {}
        for i, s in ipairs(m.struts or {}) do spec.struts[i] = { s[1], s[2], (s[3] or 0) + sink } end
        for i, q in ipairs(m.arms or {}) do spec.arms[i] = { q[1], q[2], q[3] + sink } end
        spec.mouthZ = (m.mouthZ or 0) + sink
    end
    body.skin.builder:framed({ o = { 0, 0, -sink }, x = X, y = Y, z = Z }, function()
        (Entrances[kind] or Entrances.blastDoor)(body, spec, own.aspect, own.gantry)
    end)
end

return Entrances
