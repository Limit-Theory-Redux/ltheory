-- Terraced masses joined foot to foot, one or some side by side, a platform open round their waist on bridges, obelisks
-- out on causeways.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, SLAB, BLOCK, X, Y, Z, smooth, row, plates = Parts.HEX, Parts.SLAB, Parts.BLOCK, Parts.X, Parts.Y, Parts.Z,
    Parts.smooth, Parts.row, Parts.plates
local dock, mounts = Parts.dock, Parts.mounts
local max, min, abs, cos, sin, pi = math.max, math.min, math.abs, math.cos, math.sin, math.pi

-- Half the thickness of the platform; a frame's and a wharf's half width; how near a causeway a berth may be.
local THICK, BEAM, CLEAR = 0.026, 0.065, 0.12

---A platform round the masses' waist, level at z = 0 and the same either side of x = 0.
---@class MonolithWaist
---@field inside fun(x: number, y: number): boolean Whether a point is within it, short of its inner edge
---@field gate fun(i: integer, n: integer): number[], number[] Where the i-th of `n` causeways leaves it, and which way
---@field berths number[][][] Where a dock may be on its edge: {o, d} each
---@field rest fun(a: number): number, number A point on its top, about `a` round it

---A level beam from `p` to `q` (x, y), `w` and `h` its half sizes, windows down its sides.
local function deck(body, p, q, w, h, k)
    local dx, dy = q[1] - p[1], q[2] - p[2]
    local l = math.sqrt(dx * dx + dy * dy)
    local main = body.main
    body.skin:beam(function(t)
        return { o = { p[1] + dx * t, p[2] + dy * t, 0 }, x = { -dy / l, dx / l, 0 }, y = Z, w = w, h = h }
    end, 0, 1, SLAB, { plates(body, 100), { row(1, "plate", { tone = main, length = 110, across = 1 }),
        row(0.4, "line"), row(1, "plate", { tone = main, length = 110, across = 1 }) }, plates(body, 100),
        { row(1, "windows", { across = 1 }) } }, { k = k, cap = true, capTone = Fitted.Hull })
end

local WAISTS = {}

---A ring, or most of one, open aft by `gap` either way.
local function ringed(body, foot, gap)
    local P = max(body.d.platform, foot * 1.25)
    local court = max(P * 0.72, foot + 0.02)
    local a0, a1 = -pi / 2 + gap, 3 * pi / 2 - gap
    local main = body.main
    body.skin:turn({ { P, -0.01 }, { P, 0.01 }, { P * 0.95, THICK }, { court + 0.015, THICK }, { court, 0.012 },
        { court, -0.012 }, { court + 0.015, -THICK }, { P * 0.95, -THICK } },
        { { row(1, "windows", { across = 1 }) }, plates(body, 120),
            { row(1.5, "plate", { tone = main, length = 130, across = 2 }),
                row(0.3, "line", { tone = Fitted.Window }) },
            plates(body, 120), { row(1, "windows", { across = 1 }) }, plates(body, 120, Fitted.Hull),
            { row(1, "plate", { length = 120 }), row(0.5, "trench", { depth = 9 }) }, plates(body, 120) },
        { a0 = a0, a1 = a1, k = 96, cap = gap > 0, capTone = Fitted.Hull })
    local berths = {}
    for i = 0, 13 do
        local a = a0 + (a1 - a0) * (i + 0.5) / 14
        berths[i + 1] = { { cos(a) * (P + 0.008), sin(a) * (P + 0.008), 0 }, { cos(a), sin(a), 0 } }
    end
    return { berths = berths, inside = function(x, y)
        return x * x + y * y < (court + 0.01) ^ 2 and not (gap > 0 and y < 0 and abs(x) < -y * math.tan(gap + 0.08))
    end, gate = function(i, n)
        local a = a0 + (a1 - a0) * (i + 0.5) / n
        return { cos(a) * P * 0.97, sin(a) * P * 0.97 }, { cos(a), sin(a), 0 }
    end, rest = function(a) return (P + court) / 2 * cos(a), (P + court) / 2 * sin(a) end }
end

function WAISTS.ring(body, foot) return ringed(body, foot, 0) end

function WAISTS.arc(body, foot) return ringed(body, foot, body.d.gap) end

---Four beams, a square.
function WAISTS.frame(body, foot, wide, deep)
    local s = max(body.d.platform * 0.86, max(wide, deep) + BEAM + 0.05)
    for _, q in ipairs({ -1, 1 }) do
        deck(body, { -s - BEAM, q * s }, { s + BEAM, q * s }, BEAM, THICK, 12)
        deck(body, { q * s, -s + BEAM * 0.9 }, { q * s, s - BEAM * 0.9 }, BEAM, THICK, 10)
    end
    local edge, berths = s + BEAM, {}
    for _, q in ipairs({ -1, 1 }) do
        for _, u in ipairs({ -0.75, -0.3, 0.3, 0.75 }) do
            berths[#berths + 1] = { { q * (edge + 0.004), u * s, 0 }, { q, 0, 0 } }
            berths[#berths + 1] = { { u * s, q * (edge + 0.004), 0 }, { 0, q, 0 } }
        end
    end
    return { berths = berths, inside = function(x, y) return max(abs(x), abs(y)) < s - BEAM + 0.01 end,
        gate = function(i, n)
            local a = (i + (n == 8 and 0.5 or 0)) * 2 * pi / n
            local c, v = cos(a), sin(a)
            local by = edge * 0.98 / max(abs(c), abs(v))
            local d = abs(c) > abs(v) and { c > 0 and 1 or -1, 0, 0 } or { 0, v > 0 and 1 or -1, 0 }
            return { c * by, v * by }, d
        end, rest = function(a) return s, sin(a) * s * 0.8 end }
end

---Two long wharves, one either side.
function WAISTS.wharves(body, _, wide, deep)
    local long, y = max(body.d.platform * 1.15, wide * 1.1), deep + BEAM + 0.07
    local berths = {}
    for _, q in ipairs({ -1, 1 }) do
        deck(body, { -long, q * y }, { long, q * y }, BEAM, THICK, 16)
        for i = 0, 5 do
            berths[#berths + 1] = { { ((i + 0.5) / 3 - 1) * long * 0.94, q * (y + BEAM + 0.004), 0 }, { 0, q, 0 } }
        end
        for _, e in ipairs({ -1, 1 }) do berths[#berths + 1] = { { e * (long + 0.004), q * y, 0 }, { e, 0, 0 } } end
    end
    return { berths = berths, inside = function(_, at) return abs(at) < y - BEAM + 0.01 end,
        gate = function(i, n)
            local q, each = i % 2 == 0 and 1 or -1, math.ceil(n / 2)
            return { ((math.floor(i / 2) + 0.5) / each * 2 - 1) * long * 0.8, q * (y + BEAM * 0.95) }, { 0, q, 0 }
        end, rest = function(a) return cos(a) * long * 0.85, sin(a) > 0 and y or -y end }
end

---Terraces of a mass at `x` from `from` to `reach` (downward where negative), each drawn in from the last: `w`, `h`
---the half sizes of its foot.
local function terraces(body, x, from, reach, n, slim, w, h)
    local d, main = body.d, body.main
    local wall = { row(1, "step", { tone = main, length = 120, height = 8, run = 260 }),
        row(0.5, "windows", { across = 2 }), row(1, "plate", { tone = main, length = 130, across = 1 }) }
    local bay = body.bays[1] or { kind = "trench", depth = 12 }
    local plate = row(1, "plate", { tone = main, length = 120, across = 1 })
    for i = 0, n - 1 do
        local s0, s1 = (1 - (1 - slim) * (i / n) ^ d.bow), (1 - (1 - slim) * ((i + 0.72) / n) ^ d.bow)
        local z0, z1 = from + (reach - from) * i / n, from + (reach - from) * (i + 1) / n
        body.skin:beam(function(t)
            local s = s0 + (s1 - s0) * t
            return { o = { x, 0, z0 + (z1 - z0) * t }, x = X, y = Y, w = s * w, h = s * h }
        end, 0, 1, d.sides == 4 and SLAB or HEX,
            { wall, i % 2 == 0 and { plate, row(0.6, bay.kind, bay), plate } or wall },
            { k = 6, cap = true, capTone = Fitted.Hull })
    end
end

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    -- The masses: one alone, two of unlike height, or one between two lesser. More than one stand face to face.
    local B, n = d.base * 0.82, d.masses
    local broad = d.broad ^ 0.5
    local masses = n == 1 and { { x = 0, size = 1, high = 1 } }
        or n == 2 and { { x = d.base * d.apart, size = 0.72, high = 1 },
            { x = -d.base * d.apart, size = 0.72, high = d.lesser } }
        or { { x = 0, size = 0.76, high = 1 }, { x = d.base * d.apart * 1.25, size = 0.5, high = d.lesser },
            { x = -d.base * d.apart * 1.25, size = 0.5, high = d.lesser } }
    local wide, deep, foot = 0, 0, 0
    for _, m in ipairs(masses) do
        m.w, m.h = B * m.size * (n == 1 and broad or 1 / broad), B * m.size * (n == 1 and 1 / broad or broad)
        wide, deep = max(wide, abs(m.x) + m.w), max(deep, m.h)
        foot = max(foot, ((abs(m.x) + m.w * 0.9) ^ 2 + (m.h * 0.9) ^ 2) ^ 0.5)
        terraces(body, m.x, d.cleft, d.top * m.high, d.steps, d.peak, m.w, m.h)
        terraces(body, m.x, -d.cleft, -d.bottom * m.high, max(2, d.steps - 1), d.peak * 0.7, m.w, m.h)
        -- Cleft at the waist, it shows its core there.
        if d.cleft > 0 then
            skin:beam(function(t)
                return { o = { m.x, 0, (2 * t - 1) * (d.cleft + 0.01) }, x = X, y = Y, w = m.w * 0.62, h = m.h * 0.62 }
            end, 0, 1, HEX, { { row(1, "windows", { across = 3 }), row(0.3, "line", { tone = Fitted.Window }),
                row(1, "windows", { across = 3 }) } }, { k = 6 })
        end
        if m.high == 1 then
            skin:needle({ m.x, 0, d.top - 0.02 }, { m.x, 0, d.top + 0.25 * m.size }, 0.006)
        end
    end
    -- Galleries from mass to mass, at the waist and up their faces.
    if n > 1 then
        deck(body, { -abs(masses[2].x), 0 }, { abs(masses[2].x), 0 }, deep * 0.4, 0.03, 10)
        for _, z in ipairs({ d.top * d.lesser * 0.45, -d.bottom * d.lesser * 0.4 }) do
            skin:beam(function(t)
                return { o = { abs(masses[2].x) * (2 * t - 1), 0, z }, x = Y, y = Z, w = 0.03, h = 0.018 }
            end, 0, 1, SLAB, { plates(body, 90), { row(1, "windows", { across = 1 }) } }, { k = 8 })
        end
    end
    -- Rings hung in the air round a mass alone, over and under, turning against each other.
    for i, to in ipairs({ d.top, -d.bottom }) do
        if i <= d.hoops and n == 1 and d.broad < 1.3 then
            local slim = 1 - (1 - (to > 0 and d.peak or d.peak * 0.7)) * d.hoopAt ^ d.bow
            Movers.collar(body, { 0, 0, to * (d.hoopAt + 0.1) }, Z, B * slim * 1.42 + 0.05, 0.016, 0.014, 0, 0,
                to > 0 and 1 or -1)
        end
    end
    -- The platform round their waist, open to the lower terraces inside, so nothing stands on a ground; bridges to it
    -- from each mass, whichever way it is met.
    local waist = WAISTS[d.waist](body, foot, wide, deep)
    for _, m in ipairs(masses) do
        local from = d.waist == "wharves" and { -0.6, 0.6 } or { 0 }
        for _, u in ipairs(from) do
            for _, to in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local x, q = m.x + u * m.w, 0
                while q < 1 and waist.inside(x + to[1] * q, to[2] * q) do q = q + 0.005 end
                -- Not into the next mass, nor out through an opening.
                local past = to[1] ~= 0 and to[1] * m.x < 0
                local ax, ay = x + to[1] * q, to[2] * q
                local meets = q < 1 and not waist.inside(ax * 0.99, ay * 0.99 - 1e-4) or d.waist ~= "arc" and q < 1
                if meets and not past then deck(body, { x, 0 }, { ax, ay }, 0.03, 0.017, 6) end
            end
        end
    end
    -- Obelisks out on causeways, a berth at the foot of each.
    -- The station's plant may stand at the end of one in place of its obelisk, lying outward.
    local behind = body.plant and (d.beside or n > 1)
    local count = max(d.obelisks, behind and 1 or 0)
    local gates = {}
    for i = 0, count - 1 do
        local o, q = waist.gate(i, count)
        local c, s = q[1], q[2]
        local long = max(0.14, d.reach - (o[1] * o[1] + o[2] * o[2]) ^ 0.5)
        local ox, oy = o[1] + c * long, o[2] + s * long
        local carries = behind and i == 0
        gates[#gates + 1] = o
        if carries then body.plantAt = { o = { ox - c * 0.02, oy - s * 0.02, 0 }, d = q } end
        deck(body, o, { ox, oy }, 0.035, 0.018, 12)
        local size = i % 2 == 1 and count % 2 == 0 and d.stagger or 1
        for _, up in ipairs(carries and {} or { -1, 1 }) do
            local high = d.obelisk * size * (up == 1 and 1 or d.hang)
            skin:beam(function(t)
                local e = 0.05 * (1 - 0.72 * smooth(t) ^ 1.5)
                return { o = { ox, oy, up * high * t }, x = { -s, c, 0 }, y = { c, s, 0 }, w = e, h = e * 0.8 }
            end, 0, 1, BLOCK, { plates(body, 130), { row(1, "plate", { tone = main, length = 130, across = 1 }),
                row(0.5, "windows", { across = 1 }), row(1, "plate", { tone = main, length = 130, across = 1 }) } },
                { k = 10, cap = true })
        end
        if not carries then dock(body, { ox + c * 0.052, oy + s * 0.052, 0 }, { c, s, 0 }, 0.045, 0.024) end
    end
    -- Berths along the platform's edge, clear of the causeways.
    for _, berth in ipairs(waist.berths) do
        local near = math.huge
        for _, o in ipairs(gates) do
            near = min(near, ((o[1] - berth[1][1]) ^ 2 + (o[2] - berth[1][2]) ^ 2) ^ 0.5)
        end
        if near > CLEAR then dock(body, berth[1], berth[2], 0.04, 0.014) end
    end
    -- A sensor turning on the platform, clear of its guns.
    local sx, sy = waist.rest(d.waist == "frame" and 0 or pi / 2)
    Movers.sensor(body, { sx, sy, THICK - 0.005 }, Z, 0.05)
    for _, at in ipairs({ { "line", 0.3, 1 }, { "pdUp", 1, 1 }, { "heavyTop", -0.5, 1 }, { "pdDown", 0.5, -1 },
        { "heavyBottom", -0.8, -1 } }) do
        local x, y = waist.rest(at[2])
        mounts(body, at[1], { x, y, at[3] * 0.024 }, { 0, 0, at[3] }, 0.04)
    end
end
