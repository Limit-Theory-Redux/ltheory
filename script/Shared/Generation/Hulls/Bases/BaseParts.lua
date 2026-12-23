-- What the modules and entrances of an asteroid base are built with, beside what a station's body is
-- (`Bodies/BodyParts`): tiers standing on a plan, pads for guns, legs that grip the rock, lamps, freight containers.
-- Built z up from the ground, in kit units.
-- Design: doc/script/asteroid-bases.md

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local X, Y, Z, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.row, Parts.plates
local cos, sin, pi = math.cos, math.sin, math.pi
local sub, cross, unit = HullSkin.sub, HullSkin.cross, HullSkin.unit

---@class BaseParts
local BaseParts = {}

-- The plan each form stands its works on, in -1..1, anticlockwise: a chamfered box, a stretched hexagon, a round
-- (none), a square.
local PLANS = {
    industrial = { { 1, -0.6 }, { 1, 0.6 }, { 0.6, 1 }, { -0.6, 1 }, { -1, 0.6 }, { -1, -0.6 }, { -0.6, -1 },
        { 0.6, -1 } },
    crystalline = { { 1.12, 0 }, { 0.5, 0.95 }, { -0.5, 0.95 }, { -1.12, 0 }, { -0.5, -0.95 }, { 0.5, -0.95 } },
    ancient = { { 0.92, -0.92 }, { 0.92, 0.92 }, { -0.92, 0.92 }, { -0.92, -0.92 } },
}

---What a base's parts are built with: a station body's (`StationBody`) and the base's own.
---@class BaseBody: StationBody
---@field form string The style's form
---@field rng RNG Its own stream, for what no rule names
---@field lamp number Its lamps' pattern (`HullBuilder.Light`)
---@field rough number How rough its base is, 0..1
---@field slots table[] Its weapon sockets {at, normal, radius}

---The plan `form` builds on (`PLANS`); nil for a round one.
---@param form string
function BaseParts.planOf(form) return PLANS[form] or form ~= "organic" and PLANS.industrial or nil end

---Closed bands round z, one for each two of `n` profile points: `at(j, x, y)` is the profile's point j over the
---plan's point (x, y). The profile runs with its outside on its right as seen with z up and out to the right: up a
---wall, in over a roof, down a shaft. `faces[j]` are the rows across the band between its points j and j + 1.
---@param body BaseBody
---@param plan number[][]|nil Round without one
---@param n integer
---@param at fun(j: integer, x: number, y: number): number[]
---@param faces HullSkinRow[][]
---@param k integer|nil Steps round a round one (56), or along each side (6)
function BaseParts.bands(body, plan, n, at, faces, k)
    local skin = body.skin
    local sides = plan and #plan or 1
    for i = 1, sides do
        local a, b = plan and plan[i], plan and plan[i % sides + 1]
        local function on(t)
            if not a then return cos(t * 2 * pi), sin(t * 2 * pi) end
            return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
        end
        for j = 1, n - 1 do
            local function section(t)
                local x, y = on(t)
                return { at(j, x, y), at(j + 1, x, y) }
            end
            local rows = faces[(j - 1) % #faces + 1]
            local function middle(t)
                local s, e = section(t), section(t + 0.01)
                local mid = HullSkin.lerp(s[1], s[2], 0.5)
                local out = cross(sub(HullSkin.lerp(e[1], e[2], 0.5), mid), sub(s[2], s[1]))
                return sub(mid, unit(out))
            end
            local s = section(0.5)
            if HullSkin.length(sub(s[2], s[1])) > skin.m then
                skin:sweep(section, 0, 1, { rows }, { k = k or (a and 6 or 56), open = true, straight = true,
                    about = middle })
            end
        end
    end
end

---A block of tiers: the profile `points` ({half width, z}, from its foot up and in over its roof) round the form's
---plan, `aspect` as long (x) as wide.
---@param o table|nil {x, y, aspect, plan (false: round), k}
function BaseParts.stack(body, points, faces, o)
    o = o or {}
    local cx, cy, aspect, plan = o.x or 0, o.y or 0, o.aspect or 1, o.plan
    if plan == nil then plan = BaseParts.planOf(body.form) end
    BaseParts.bands(body, plan or nil, #points, function(j, x, y)
        local p = points[j]
        -- As far past its width along its length on every tier, so its walls stand parallel.
        local long = p[1] > 0 and points[1][1] * (aspect - 1) or 0
        return { cx + x * p[1] + (x > 0 and 1 or x < 0 and -1 or 0) * long * math.min(1, math.abs(x)),
            cy + y * p[1], p[2] }
    end, faces, o.k)
end

---A wall's rows, by how high it is: a deck of windows over plates.
function BaseParts.decks(body, across, lit)
    return { row(0.5, "plate", { tone = body.main, length = 34 }), row(1, "windows", { across = across or 1,
        lit = lit }), row(0.22, "line", { tone = Fitted.Accent }) }
end

---A roof's rows, from its edge in: a parapet, plates, a trench of machinery.
function BaseParts.roof(body)
    return { row(0.4, "plate", { tone = body.main, length = 30 }), row(0.5, "trench", { depth = 4 }),
        row(1, "plate", { length = 30 }) }
end

---A gun's plinth at (x, y), its flat top at `z`, `r` half wide: a socket on it.
function BaseParts.pad(body, x, y, z0, z, r)
    local skin = body.skin
    skin:beam(function(t) return { o = { x, y, z0 + (z - z0) * t }, x = X, y = Y, w = r * (1.45 - 0.3 * t),
        h = r * (1.45 - 0.3 * t) } end, 0, 1, Parts.BLOCK, { plates(body, 24, Fitted.Hull), { row(1, "ribs",
        { pitch = 9, depth = 2 }) } }, { k = 3, cap = true, straight = true, capTone = Fitted.Hull })
    body.slots[#body.slots + 1] = { at = { x, y, z }, normal = { 0, 0, 1 }, radius = r }
end

---A leg from `a` on a hull to `b` in the rock, `w` half thick, a claw broadening at its foot.
function BaseParts.leg(body, a, b, w)
    local skin = body.skin
    local d = unit(sub(b, a))
    local x = unit(cross(d, math.abs(d[3]) > 0.9 and X or Z))
    local y = cross(x, d)
    local long = HullSkin.length(sub(b, a))
    skin:beam(function(t)
        local foot = 1 - 0.35 * t + 0.95 * Parts.smooth((t - 0.72) / 0.28)
        return { o = HullSkin.lerp(a, b, t), x = x, y = y, w = w * foot, h = w * (1.15 - 0.3 * t) }
    end, 0, 1, Parts.SLAB, { plates(body, 26, Fitted.Hull), { row(1, "plate", { tone = body.main, length = 34 }),
        row(0.5, "ribs", { pitch = 10, depth = 3 }), row(1, "plate", { tone = body.main, length = 34 }) } },
        { k = math.max(5, math.min(12, math.floor(long / w))), cap = true, capTone = Fitted.Hull })
end

---A lamp in the base's pattern at `o`, in a hood facing `d`, `r` half as wide as it is.
function BaseParts.lamp(body, o, d, r, light)
    local builder = body.skin.builder
    d = unit(d)
    body.skin:bar(HullSkin.sub(o, { d[1] * r, d[2] * r, d[3] * r }), o, r * 1.3, r * 1.3, Fitted.Dark)
    builder:tagged(builder.Tag.Light + (light or body.lamp), function()
        local e = { o[1] + d[1] * r * 0.35, o[2] + d[2] * r * 0.35, o[3] + d[3] * r * 0.35 }
        builder:panel({ o[1], o[2], o[3], r, r, r }, { e[1], e[2], e[3], r * 0.8, r * 0.8, r * 0.8 })
    end)
end

---A freight container about `c`, half sizes `l` along `u`, `w` across: ribbed sides, a frame at its ends.
function BaseParts.container(body, c, u, l, w, tone)
    local skin = body.skin
    local v = unit(cross(Z, u))
    skin:beam(function(t)
        local s = l * (2 * t - 1)
        return { o = { c[1] + u[1] * s, c[2] + u[2] * s, c[3] + u[3] * s }, x = v, y = unit(cross(u, v)), w = w, h = w }
    end, 0, 1, Parts.BOX, { { row(0.08, "plain", { tone = tone }), row(1, "ribs", { pitch = 5, depth = 1.6,
        height = 0.2, tone = tone }), row(0.08, "plain", { tone = tone }) } }, { k = 1, cap = true, straight = true,
        capTone = tone })
    for _, q in ipairs({ -1, 1 }) do
        local s = l * q * 0.97
        skin:beam(function(t)
            local a = s + l * 0.05 * (t - 0.5)
            return { o = { c[1] + u[1] * a, c[2] + u[2] * a, c[3] + u[3] * a }, x = v, y = unit(cross(u, v)),
                w = w * 1.05, h = w * 1.05 }
        end, 0, 1, Parts.BOX, { { row(1, "plain", { tone = Fitted.Hull }) } }, { k = 1, cap = true, straight = true,
            capTone = Fitted.Hull })
    end
end

---What a module stands on: a stepped foot from `z0`, sunk in the rock, to `z1`, `r` half wide, claws round it.
function BaseParts.foundation(body, z0, z1, r, legs)
    local up = z1 - z0
    BaseParts.stack(body, { { r * 1.12, z0 }, { r * 1.12, z0 + up * 0.62 }, { r, z0 + up * 0.7 }, { r, z1 },
        { 0, z1 } },
        { plates(body, 40, Fitted.Hull), plates(body, 24, Fitted.Dark), { row(1, "ribs", { pitch = 12, depth = 3 }) },
            { row(1, "plain") } }, { plan = false, k = 32 })
    local turn = body.rng:getUniformRange(0, 2 * pi)
    for i = 0, legs - 1 do
        local a = turn + i * 2 * pi / legs
        local c, s = cos(a), sin(a)
        BaseParts.leg(body, { c * r * 0.8, s * r * 0.8, z1 + r * 0.14 }, { c * r * 1.7, s * r * 1.7, z0 }, r * 0.16)
    end
end

BaseParts.X, BaseParts.Y, BaseParts.Z = X, Y, Z

return BaseParts
