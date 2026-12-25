-- A ring round a base's rock (`AsteroidBaseHulls`): a fixed wheel stands off the rock on struts that are rooted in it,
-- with pads for ships on its rim and works on one side; on the other a round ring turns beside it for its crew's
-- weight, sometimes with a slimmer one beyond that turns the other way. Built in kit units about the wheel's middle, z
-- along its axis.
-- Design: doc/script/asteroid-bases.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Clasp = require("Shared.Generation.Hulls.Bases.Clasp")
local Crowns = require("Shared.Generation.Hulls.Bases.Crowns")
local Fitted = HullBuilder.Fitted

local Z, row, plates = Parts.Z, Parts.row, Parts.plates
local cos, sin, pi, max = math.cos, math.sin, math.pi, math.max

local Halo = {}

-- The gap between the wheel and a ring that turns beside it, kit units.
local GAP = 0.45

-- The wheel's section by form, from its rim's foot up, in over its top and down its inner side: {out, up} in its half
-- width and half height.
local SECTIONS = {
    industrial = { { 1, -0.6 }, { 1, 0.6 }, { 0.74, 1 }, { -0.74, 1 }, { -1, 0.6 }, { -1, -0.6 }, { -0.74, -1 },
        { 0.74, -1 } },
    crystalline = { { 1.25, 0 }, { 0.5, 1 }, { -0.7, 0.8 }, { -1, 0 }, { -0.7, -0.8 }, { 0.5, -1 } },
    organic = { { 1, 0 }, { 0.82, 0.62 }, { 0.3, 0.98 }, { -0.36, 0.95 }, { -0.86, 0.55 }, { -1, 0 },
        { -0.86, -0.55 }, { -0.36, -0.95 }, { 0.3, -0.98 }, { 0.82, -0.62 } },
    ancient = { { 1.1, -0.35 }, { 1.1, 0.35 }, { 0.86, 0.42 }, { 0.8, 1 }, { -0.8, 1 }, { -0.86, 0.42 },
        { -1.05, 0.35 }, { -1.05, -0.35 }, { -0.86, -0.42 }, { -0.8, -1 }, { 0.8, -1 }, { 0.86, -0.42 } },
}

---The rows of a face of a section between its points a and b: windows and machinery on what looks out or in, decks
---above and below.
local function faceOf(body, a, b)
    local main = body.main
    local dx, dz = math.abs(b[1] - a[1]), math.abs(b[2] - a[2])
    if dx + dz < 0.45 then return { row(1, "plate", { tone = main, length = 80 }) } end
    if dz > dx then
        if (a[1] + b[1]) / 2 < 0 then
            return { row(0.8, "plate", { length = 90 }), row(0.7, "trench", { depth = 8, pitch = 170 }),
                row(0.8, "plate", { length = 90 }) }
        end
        return { row(0.5, "ribs", { pitch = 95, depth = 6 }), row(1, "windows", { pitch = 22, across = 2 }),
            row(0.16, "line", { tone = Fitted.Accent }), row(0.6, "plate", { tone = main, length = 80 }) }
    end
    return { row(0.8, "plate", { tone = main, length = 120 }), row(0.3, "trench", { depth = 7, pitch = 170 }),
        row(1.1, "step", { tone = main, length = 110, height = 6, run = 330 }), row(0.3, "trench",
        { depth = 7, pitch = 170 }), row(0.8, "plate", { tone = main, length = 120 }) }
end

---A ring of the section `points` about z.
local function round(body, points, k)
    local faces = {}
    for i, a in ipairs(points) do faces[i] = faceOf(body, a, points[i % #points + 1]) end
    return faces, { k = k }
end

local function scaled(points, r, w, h, z)
    local q = {}
    for i, p in ipairs(points) do q[i] = { r + p[1] * w, z + p[2] * h } end
    return q
end

---@class HaloSpec
---@field r number The wheel's radius, to its middle; `w` and `h` its half width and half height
---@field side integer The side its turning ring is on (-1, 1)
---@field turning number[] The half heights of the rings that turn there, the nearest first
---@field pods integer The quarters on each, `gravity` the weight at their rim (g)
---@field struts table[] {a, root}: where one stands and how far from the middle it is rooted in the rock
---@field pads number[] Where its pads are (angles), `pad` their radius
---@field works table[] {a, half (half its length), zone}

---How far from the wheel's middle plane a ring of the half height `h` turns, after what is before it.
local function beside(body, from, h)
    return from + GAP + Movers.tall(body, h)
end

---How far along its axis a halo reaches, on its turning side.
---@param body BaseBody
---@param spec HaloSpec
---@return number
function Halo.reach(body, spec)
    local z = spec.h
    for _, h in ipairs(spec.turning) do z = beside(body, z, h) + Movers.tall(body, h) end
    return z
end

---How high a pad's deck stands over the wheel's middle radius.
function Halo.padHeight(spec) return spec.w + 0.75 end

---A ring that turns about z at the height `z`: a round floor for its crew all the way, quarters standing out of it.
local function turning(body, spec, w, h, z, sign)
    local skin, r = body.skin, spec.r
    Movers.moving(body, { 0, 0, z }, Z, { kind = "ring", gravity = spec.gravity, sign = sign }, function()
        skin:turn({ { r + w, z - h * 0.55 }, { r + w, z + h * 0.55 }, { r + w * 0.5, z + h },
            { r - w * 0.8, z + h * 0.8 }, { r - w, z + h * 0.4 }, { r - w, z - h * 0.4 }, { r - w * 0.8, z - h * 0.8 },
            { r + w * 0.5, z - h } }, {
            { row(0.3, "plate", { tone = body.main, length = 70 }), row(1, "windows", { across = 2, pitch = 14 }),
                row(0.3, "plate", { tone = body.main, length = 70 }) }, plates(body, 70),
            { row(1, "plate", { tone = body.main, length = 80 }), row(0.35, "line", { tone = Fitted.Window }),
                row(0.8, "trench", { depth = 6, pitch = 60 }) }, plates(body, 80, Fitted.Hull),
            { row(1, "ribs", { pitch = 80, depth = 5 }) }, plates(body, 80, Fitted.Hull),
            { row(0.8, "trench", { depth = 6, pitch = 60 }), row(0.35, "line", { tone = Fitted.Window }),
                row(1, "plate", { tone = body.main, length = 80 }) }, plates(body, 70) }, { k = 120 })
        local n = spec.pods
        for i = 0, n - 1 do
            local a = i * 2 * pi / n
            local c, s = cos(a), sin(a)
            local out = { c, s, 0 }
            local x = { -s, c, 0 }
            local deep = h * 1.3
            -- Its floors look out, its roof carries its machinery.
            skin.builder:framed({ o = { c * (r + w * 0.5), s * (r + w * 0.5), z }, x = x, y = Base.cross(out, x),
                z = out }, function()
                Base.stack(body, { { deep * 0.86, 0 }, { deep, w * 0.3 }, { deep, w * 0.85 }, { deep * 0.86, w * 1.05 },
                    { deep * 0.5, w * 1.05 }, { deep * 0.45, w * 1.18 }, { 0, w * 1.18 } }, { plates(body, 50),
                    { row(0.3, "plate", { tone = body.main, length = 50 }), row(1, "windows", { across = 2 }) },
                    plates(body, 50), { row(1, "plate", { tone = body.main, length = 44 }), row(0.7, "trench",
                    { depth = 6 }) }, { row(1, "line", { tone = Fitted.Accent }) }, plates(body, 40, Fitted.Hull) },
                    { aspect = max(1, pi * r / n * 0.4 / deep) })
            end)
        end
    end)
end

---A strut from the wheel at the angle `a` down into the rock at `root`, broad at both ends, with two that lean against
---it from the wheel on either side.
local function strut(body, spec, a, root)
    local skin = body.skin
    local inner = spec.r - spec.w * 0.7
    local c, s = cos(a), sin(a)
    local long = inner - root
    local section = body.form == "crystalline" and Parts.HEX or body.form == "organic" and Parts.ROUND or Parts.BLOCK
    skin:beam(function(t)
        local q = root + long * t
        local swell = 1 + 0.55 * (2 * t - 1) ^ 4
        return { o = { c * q, s * q, 0 }, x = { -s, c, 0 }, y = Z, w = spec.w * 0.42 * swell, h = spec.h * 0.5 * swell }
    end, 0, 1, section, { { row(0.6, "plate", { tone = body.main, length = 80 }), row(0.4, "trench", { depth = 6,
        pitch = 60 }), row(0.6, "plate", { tone = body.main, length = 80 }) }, plates(body, 80),
        { row(0.5, "plate", { length = 80 }), row(0.3, "windows", { pitch = 18 }), row(0.5, "plate",
        { length = 80 }) }, plates(body, 80) }, { k = 14, cap = true, capTone = Fitted.Dark })
    -- Short ones are stiff enough.
    if long < spec.w * 3.5 then return end
    local spread = math.min(long * 0.42, spec.r * 0.24) / inner
    for _, q in ipairs({ -1, 1 }) do
        local from = { c * (root + long * 0.34), s * (root + long * 0.34), 0 }
        local b = a + q * spread
        local to = { cos(b) * inner, sin(b) * inner, 0 }
        local d = Base.unit({ to[1] - from[1], to[2] - from[2], 0 })
        skin:beam(function(t)
            return { o = { from[1] + (to[1] - from[1]) * t, from[2] + (to[2] - from[2]) * t, 0 },
                x = { -d[2], d[1], 0 }, y = Z, w = spec.w * 0.17, h = spec.h * 0.24 }
        end, 0, 1, section, { plates(body, 90), { row(1, "ribs", { pitch = 40, depth = 4 }) } }, { k = 6, cap = true,
            capTone = Fitted.Hull })
    end
end

---A halo into `body`.
---@param body BaseBody
---@param spec HaloSpec
---@param draw fun(): table<string, any> The settings of one works
function Halo.build(body, spec, draw)
    local skin, builder = body.skin, body.skin.builder
    local r, w, h, side = spec.r, spec.w, spec.h, spec.side
    local section = SECTIONS[body.form] or SECTIONS.industrial
    local faces, how = round(body, section, 132)
    skin:turn(scaled(section, r, w, h, 0), faces, how)
    for _, q in ipairs(spec.struts) do strut(body, spec, q.a, q.root) end

    -- The bearing race the first ring turns beside, then the rings, each the other way round from the last.
    skin:turn(scaled({ { 0.45, -1 }, { 0.45, 1 }, { -0.45, 1 }, { -0.45, -1 } }, r, w, GAP * 0.4,
        side * (h + GAP * 0.2)),
        { { row(1, "ribs", { pitch = 80, depth = 5 }) }, plates(body, 150, Fitted.Dark) }, { k = 96 })
    local z = h
    for i, tall in ipairs(spec.turning) do
        z = beside(body, z, tall)
        turning(body, spec, w * (i == 1 and 0.95 or 0.7), tall, side * z, i % 2 == 1 and 1 or -1)
        z = z + Movers.tall(body, tall)
    end

    -- Works on its other side, each its own.
    local up = { 0, 0, -side }
    for _, q in ipairs(spec.works) do
        local c, s = cos(q.a), sin(q.a)
        local along = { -s, c, 0 }
        local y = Base.cross(up, along)
        body.d = draw()
        builder:framed({ o = { c * r, s * r, -side * h * 0.97 }, x = along, y = y, z = up }, function()
            Base.stack(body, { { w * 0.66, -0.4 }, { w * 0.66, 0.16 }, { w * 0.6, 0.28 }, { 0, 0.28 } },
                { plates(body, 34), { row(1, "line", { tone = Fitted.Accent }) }, Base.roof(body) },
                { aspect = max(1, q.half / (w * 0.66)) })
        end)
        builder:framed({ o = { c * r, s * r, -side * (h * 0.97 + 0.27) }, x = along, y = y, z = up }, function()
            Crowns.build(body, { zone = q.zone }, { long = max(q.half - 0.3, 0.8), wide = w * 0.5, high = h * 1.4,
                deep = 3 })
        end)
    end

    -- Pads for ships on its rim, looking out.
    for _, a in ipairs(spec.pads) do
        local c, s = cos(a), sin(a)
        local along = { -s, c, 0 }
        local out = { c, s, 0 }
        builder:framed({ o = { c * (r + w * 0.85), s * (r + w * 0.85), 0 }, x = along, y = Base.cross(out, along),
            z = out }, function() Clasp.pad(body, spec.pad, Halo.padHeight(spec) - w * 0.85) end)
    end
end

return Halo
