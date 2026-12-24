-- What holds a base's hulls to its rock (`AsteroidBaseHulls`): a band round the rock's waist with works let into it
-- and pads for ships, gripping the rock with claws on either side; and the braces round the foot of a hull that is
-- buried in the rock. Built in kit units.
-- Design: doc/script/asteroid-bases.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Crowns = require("Shared.Generation.Hulls.Bases.Crowns")
local Fitted, Light = HullBuilder.Fitted, HullBuilder.Light

local Z, row, plates = Parts.Z, Parts.row, Parts.plates
local cos, sin, pi, max, min = math.cos, math.sin, math.pi, math.max, math.min

local Clasp = {}

-- How deep in the rock a band's foundation stands, how far down it reaches at most, and how far along the ground is
-- asked (radians).
local FOOT_IN, FOOT_MOST, FOOT_STEP = 0.35, 9, 0.026

-- A band's section by form, from its top edge on one side round to the other: {across, up} in its half width and its
-- height. Its under side lies on the rock.
local SECTIONS = {
    industrial = { { -0.62, 1 }, { 0.62, 1 }, { 0.8, 0.84 }, { 1, 0.5 }, { 1, 0.05 }, { 0.8, -0.35 }, { -0.8, -0.35 },
        { -1, 0.05 }, { -1, 0.5 }, { -0.8, 0.84 } },
    crystalline = { { -0.5, 1 }, { 0.5, 1 }, { 1.05, 0.22 }, { 0.8, -0.35 }, { -0.8, -0.35 }, { -1.05, 0.22 } },
    organic = { { -0.5, 0.94 }, { 0, 1 }, { 0.5, 0.94 }, { 0.86, 0.66 }, { 1, 0.24 }, { 0.84, -0.35 }, { -0.84, -0.35 },
        { -1, 0.24 }, { -0.86, 0.66 } },
    ancient = { { -0.55, 1 }, { 0.55, 1 }, { 0.62, 0.66 }, { 0.84, 0.62 }, { 0.92, 0.2 }, { 1.1, 0.16 },
        { 1.14, -0.35 }, { -1.14, -0.35 }, { -1.1, 0.16 }, { -0.92, 0.2 }, { -0.84, 0.62 }, { -0.62, 0.66 } },
}

---Its faces' rows: a deck, sides of windows and machinery, an under side nobody sees.
local function facesOf(body, section)
    local main, faces = body.main, {}
    local n = #section
    for i = 1, n do
        local a, b = section[i], section[i % n + 1]
        local dx, dz = b[1] - a[1], b[2] - a[2]
        if a[2] < 0 and b[2] < 0 then
            faces[i] = { row(1, "plain", { tone = Fitted.Dark }) }
        elseif math.abs(dx) > math.abs(dz) * 2.5 and (a[2] + b[2]) / 2 > 0.8 then
            faces[i] = { row(0.8, "plate", { tone = main, length = 85 }),
                row(0.28, "trench", { depth = 6, pitch = 90 }),
                row(1.2, "step", { tone = main, length = 60, height = 6, run = 210 }),
                row(0.28, "trench", { depth = 6, pitch = 90 }), row(0.8, "plate", { tone = main, length = 85 }) }
        elseif math.abs(dz) > 0.3 then
            faces[i] = { row(0.5, "ribs", { pitch = 44, depth = 6 }), row(0.9, "windows", { pitch = 16 }),
                row(0.16, "line", { tone = Fitted.Accent }), row(0.6, "plate", { tone = main, length = 80 }) }
        else
            faces[i] = { row(1, "plate", { tone = main, length = 80 }) }
        end
    end
    return faces
end

---@class ClaspSpec
---@field at fun(a: number): number[], number[], number[] A band's under side at the angle `a`: its place, the way out
---there and the way along it
---@field side number[] Across it (unit)
---@field half number Half its width
---@field high number Its height
---@field ground fun(a: number, across: number): number How far the rock lies under the under side at `a`,
---that far across (< 0: over it)
---@field works table[] {a, half (its half length), zone}
---@field pads table[] {a, r}
---@field claws table[] {a, side (-1, 1), reach, broad}
---@field deep number How high its works are measured by

---The height a pad's deck lies at over a band's under side.
function Clasp.padHeight(spec) return spec.high + 0.35 end

---A claw: a broad finger from `hip` out over `knee` and down into the rock at `foot`, `x` across it, `w` half as broad
---at its hip.
---@param body BaseBody
local function claw(body, hip, knee, foot, x, w)
    local skin = body.skin
    local function at(t)
        local a, b, c = (1 - t) ^ 2, 2 * t * (1 - t), t * t
        return { hip[1] * a + knee[1] * b + foot[1] * c, hip[2] * a + knee[2] * b + foot[2] * c,
            hip[3] * a + knee[3] * b + foot[3] * c }
    end
    local section = body.form == "crystalline" and Parts.HEX or body.form == "organic" and Parts.ROUND or Parts.BLOCK
    skin:beam(function(t)
        local p, q = at(max(0, t - 0.02)), at(min(1, t + 0.02))
        local d = Base.unit({ q[1] - p[1], q[2] - p[2], q[3] - p[3] })
        local y = Base.cross(d, x)
        -- Broad where it leaves the hull and where it bites, waisted between.
        local broad = 1 - 0.42 * sin(pi * min(1, t * 1.15)) - (body.form == "crystalline" and 0.45 * t or 0)
        return { o = at(t), x = x, y = y, w = w * broad, h = w * (0.62 - 0.16 * t) }
    end, 0, 1, section, { { row(0.5, "plate", { tone = body.main, length = 80 }), row(0.35, "ribs", { pitch = 30,
        depth = 4 }), row(0.5, "plate", { tone = body.main, length = 80 }) }, plates(body, 80) },
        { k = 9, cap = true, capTone = Fitted.Dark })
end
Clasp.claw = claw

---A ship's pad about z, `r` in radius, its deck `top` high: lamps round it.
---@param body BaseBody
function Clasp.pad(body, r, top)
    body.skin:turn({ { r * 0.8, -0.3 }, { r, top * 0.45 }, { r, top * 0.9 }, { r * 0.93, top }, { r * 0.55, top },
        { r * 0.5, top * 0.8 }, { 0.02, top * 0.8 } }, { plates(body, 34),
        { row(1, "ribs", { pitch = 14, depth = 4 }) },
        plates(body, 30), { row(0.25, "line", { tone = Fitted.Accent }), row(1, "plate", { tone = Fitted.Dark,
        length = 26 }) }, plates(body, 30, Fitted.Dark), { row(1, "ribs", { pitch = 9, depth = 2,
        tone = Fitted.Dark }) } }, { open = true, solid = true, k = body.form == "ancient" and 8
        or body.form == "crystalline" and 6 or 40 })
    for i = 0, 5 do
        local a = i * pi / 3
        Base.lamp(body, { cos(a) * r * 0.96, sin(a) * r * 0.96, top + 0.06 }, Z, 0.07, Light.Green)
    end
end

---A band into `body`.
---@param body BaseBody
---@param spec ClaspSpec
---@param draw fun(): table<string, any> The settings of one works
function Clasp.band(body, spec, draw)
    local skin, builder, side = body.skin, body.skin.builder, spec.side
    local section = SECTIONS[body.form] or SECTIONS.industrial
    local half, high = spec.half, spec.high
    local function on(a, across, up)
        local p, out = spec.at(a)
        return { p[1] + out[1] * up + side[1] * across, p[2] + out[2] * up + side[2] * across,
            p[3] + out[3] * up + side[3] * across }
    end
    skin:sweep(function(t)
        local s = {}
        for i, q in ipairs(section) do s[i] = on(t * 2 * pi, q[1] * half, q[2] * high) end
        return s
    end, 0, 1, facesOf(body, section), { k = 120 })

    -- The foundation it stands on: its walls go down into the rock on both sides, wherever the ground lies.
    local function foot(a, across)
        local low = 0
        for i = -1, 1 do low = max(low, spec.ground(a + i * FOOT_STEP, across)) end
        return min(low, FOOT_MOST) + FOOT_IN
    end
    -- Few and long plates: it lies in the band's shadow.
    local wall = { row(1, "plate", { tone = Fitted.Dark, length = 150 }) }
    skin:sweep(function(t)
        local a = t * 2 * pi
        return { on(a, -0.9 * half, 0.12), on(a, 0.9 * half, 0.12), on(a, 0.84 * half, -foot(a, 0.86 * half)),
            on(a, -0.84 * half, -foot(a, -0.86 * half)) }
    end, 0, 1, { wall, wall, wall, wall }, { k = 60 })

    -- Its claws, over its edge and down into the rock.
    for _, c in ipairs(spec.claws) do
        local p, out, along = spec.at(c.a)
        local s = c.side
        local hip = on(c.a, s * half * 0.55, high * 0.55)
        local knee = on(c.a, s * (half + c.reach * 0.42),
            max(high * 0.95, 0.5 - spec.ground(c.a, s * (half + c.reach * 0.45))))
        local foot = on(c.a, s * (half + c.reach), -spec.ground(c.a, s * (half + c.reach)) - 0.7)
        claw(body, hip, knee, foot, along, c.broad)
    end

    -- Works on its deck, each its own.
    for _, w in ipairs(spec.works) do
        local p, out, along = spec.at(w.a)
        local o = { p[1] + out[1] * high * 0.98, p[2] + out[2] * high * 0.98, p[3] + out[3] * high * 0.98 }
        -- Right-handed: along x across = out.
        local y = Base.cross(out, along)
        body.d = draw()
        builder:framed({ o = o, x = along, y = y, z = out }, function()
            -- A plinth that its flat floor meets the curved band on.
            Base.stack(body, { { half * 0.66, -0.5 }, { half * 0.66, 0.16 }, { half * 0.6, 0.28 }, { 0, 0.28 } },
                { plates(body, 34), { row(1, "line", { tone = Fitted.Accent }) }, Base.roof(body) },
                { aspect = w.half / (half * 0.66) })
        end)
        local up = 0.27
        builder:framed({ o = { o[1] + out[1] * up, o[2] + out[2] * up, o[3] + out[3] * up }, x = along, y = y,
            z = out }, function()
                Crowns.build(body, { zone = w.zone }, { long = w.half - 0.3, wide = half * 0.5, high = high,
                    deep = spec.deep })
            end)
    end

    -- Pads: a round deck standing off the band's, lamps round it.
    for _, q in ipairs(spec.pads) do
        local p, out, along = spec.at(q.a)
        local y = Base.cross(out, along)
        builder:framed({ o = { p[1] + out[1] * high * 0.9, p[2] + out[2] * high * 0.9, p[3] + out[3] * high * 0.9 },
            x = along, y = y, z = out }, function()
            Clasp.pad(body, q.r, Clasp.padHeight(spec) - high * 0.9)
        end)
    end
end

---The braces round a buried hull's foot, into `body`: `claws` {hip, knee, foot, x, w}.
---@param body BaseBody
---@param claws table[]
function Clasp.foot(body, claws)
    for _, c in ipairs(claws) do claw(body, c.hip, c.knee, c.foot, c.x, c.w) end
end

return Clasp
