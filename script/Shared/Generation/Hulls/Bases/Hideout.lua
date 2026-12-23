-- The modules of an asteroid base that hides (`BaseModules`): low, half sunk, put together from what was at hand.
-- Each is built z up from the ground at z = 0 (or sunk by the `sink` it says), in kit units, from its settings
-- `body.d` (`Rulesets.Bases.Modules`).

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Fitted = HullBuilder.Fitted

local X, Y, Z, SLAB, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.SLAB, Parts.row, Parts.plates
local cos, sin, pi = math.cos, math.sin, math.pi

---@type table<string, fun(body: BaseBody): table|nil> Each kind's build; it may say how deep it is sunk ({sink})
local Hideout = {}

---A unit {x, y, z} drawn over the sphere.
local function dirOf(rng)
    local z, a = rng:getUniformRange(-1, 1), rng:getUniformRange(0, 2 * pi)
    local r = math.sqrt(1 - z * z)
    return { cos(a) * r, sin(a) * r, z }
end

-- A bunker: walls leaning in, a band of slits, armour stepped up it, a gun's cupola on its roof.
function Hideout.bunker(body)
    local d, skin = body.d, body.skin
    local w, h = d.wide, d.rise
    local sink = h * d.sunk
    local zw = sink + (h - sink) * 0.4
    Base.stack(body, { { w * 1.16, 0 }, { w * 1.08, sink }, { w * 1.0, zw }, { w * 0.96, zw + 0.2 }, { w * 0.88, h },
        { w * 0.8, h + 0.08 }, { 0, h + 0.08 } }, { plates(body, 34, Fitted.Hull), { row(1, "step",
            { tone = body.main, length = 34, height = 4, run = 90 }) }, { row(1, "windows", { across = 1,
            lit = 0.3 }) }, { row(1, "step", { tone = body.main, length = 30, height = 4, run = 90 }) },
            plates(body, 26, Fitted.Hull), Base.roof(body) }, { aspect = d.aspect })
    -- Buttresses down its long sides.
    local long = w * d.aspect
    for i = -1, 1 do
        for _, q in ipairs({ -1, 1 }) do
            Base.leg(body, { i * long * 0.5, q * w * 0.8, h * 0.98 }, { i * long * 0.55, q * w * 1.3, sink - 0.25 },
                0.11)
        end
    end
    -- The way in: a hooded door at its end.
    skin.builder:framed({ o = { long * 1.02, 0, sink + 0.34 }, x = Y, y = Z, z = X }, function()
        skin:beam(function(t) return { o = { 0, 0, -0.35 + 0.75 * t }, x = X, y = Y, w = 0.42, h = 0.36 } end, 0, 1,
            SLAB,
            { plates(body, 20) }, { k = 3, cap = true, capTone = Fitted.Hull })
        skin:bar({ 0, -0.03, 0.4 }, { 0, -0.03, 0.42 }, 0.26, 0.24, Fitted.Void)
        skin:bar({ -0.24, 0.27, 0.41 }, { 0.24, 0.27, 0.41 }, 0.025, nil, Fitted.Window)
    end)
    local cx, r = d.at * long, d.cupola
    Base.stack(body, { { r * 1.2, h }, { r * 1.15, h + 0.26 }, { r * 0.9, h + 0.42 }, { 0, h + 0.42 } },
        { { row(1, "ribs", { pitch = 11, depth = 3 }) }, plates(body, 22), plates(body, 22) }, { x = cx })
    Base.pad(body, cx, 0, h + 0.38, h + 0.54, r * 0.66)
    local side = cx > 0 and -1 or 1
    skin:needle({ side * long * 0.6, w * 0.3, h }, { side * long * 0.62, w * 0.34, h + 1.9 }, 0.05)
    skin:needle({ side * long * 0.52, w * 0.4, h }, { side * long * 0.5, w * 0.42, h + 1.1 }, 0.035)
    Base.lamp(body, { long * 1.02 + 0.44, 0, sink + 0.78 }, X, 0.045)
    return { sink = sink }
end

-- An antenna cluster: needles leaning out of a drum, a dish that sweeps, cables down to the rock.
function Hideout.antennas(body)
    local d, skin, rng = body.d, body.skin, body.rng
    Base.stack(body, { { 0.85, 0 }, { 0.82, 0.3 }, { 0.62, 0.42 }, { 0.6, 0.7 }, { 0.48, 0.8 }, { 0, 0.8 } },
        { plates(body, 26, Fitted.Hull), plates(body, 22), { row(1, "trench", { depth = 4 }) }, plates(body, 22),
            plates(body, 22) })
    local tall, tip = 0, nil
    for i = 1, d.needles do
        local a = i * 2.39996 + rng:getUniformRange(-0.3, 0.3)
        local out, high = 0.38 * math.sqrt(i / d.needles), d.high * rng:getUniformRange(0.4, 1)
        local lean = rng:getUniformRange(0.02, 0.14)
        local at = { cos(a) * out, sin(a) * out, 0.75 }
        local b = { at[1] + cos(a) * lean * high, at[2] + sin(a) * lean * high, high }
        skin:needle(at, b, rng:getUniformRange(0.04, 0.075))
        if high > tall then tall, tip = high, b end
        if i % 2 == 0 then
            skin:bar(HullSkin.lerp(at, b, 0.6), { cos(a) * 1.3, sin(a) * 1.3, -0.05 }, 0.012, nil, Fitted.Dark)
        end
    end
    local a = rng:getUniformRange(0, 2 * pi)
    Movers.dish(body, { cos(a) * 0.62, sin(a) * 0.62, 0.42 }, Z, { cos(a), sin(a), 0 }, 1)
    Base.lamp(body, tip, Z, 0.05)
end

-- A scrap heap: lengths of hull and girder, plates and broken rings tumbled into a mound, its foot buried.
function Hideout.scrap(body)
    local d, skin, rng = body.d, body.skin, body.rng
    local R, H = d.wide, d.wide * d.rise
    local tones = { Fitted.Hull, Fitted.Hull, body.main, Fitted.Dark, Fitted.Accent }
    for i = 1, d.count do
        local a, out = rng:getUniformRange(0, 2 * pi), R * math.sqrt(rng:getUniform()) * 0.85
        local c = { cos(a) * out, sin(a) * out, H * (1 - out / R) * rng:getUniformRange(0.25, 1) }
        local u = dirOf(rng)
        u[3] = u[3] * 0.6
        u = HullSkin.unit(u)
        local x = HullSkin.unit(HullSkin.cross(u, dirOf(rng)))
        local y, tone, what = HullSkin.cross(x, u), tones[rng:getInt(1, #tones)], i % 4
        local function piece(long, w, h, section, faces, bend)
            skin:beam(function(t)
                local s = long * (2 * t - 1)
                local lift = bend and bend * (1 - (2 * t - 1) ^ 2) or 0
                return { o = { c[1] + u[1] * s + y[1] * lift, c[2] + u[2] * s + y[2] * lift, c[3] + u[3] * s
                    + y[3] * lift }, x = x, y = y, w = w, h = h }
            end, 0, 1, section, faces, { k = 6, cap = true })
        end
        if what == 0 then
            -- A length of hull, its frames bare at one end.
            local w = rng:getUniformRange(0.24, 0.44)
            piece(rng:getUniformRange(0.5, 0.9), w, w * rng:getUniformRange(0.6, 1), SLAB, { plates(body, 24, tone),
                { row(1, "plate", { tone = tone, length = 26 }), row(0.7, "ribs", { pitch = 12, depth = 6 }) },
                plates(body, 24, tone), { row(1, "trench", { depth = 5 }) } })
        elseif what == 1 then
            piece(rng:getUniformRange(0.4, 0.8), rng:getUniformRange(0.3, 0.6), 0.05, Parts.BOX,
                { plates(body, 20, tone),
                { row(1, "ribs", { pitch = 14, depth = 2 }) } }, rng:getUniformRange(-0.1, 0.2))
        elseif what == 2 then
            local l = rng:getUniformRange(0.6, 1.2)
            skin:lattice({ c[1] - u[1] * l, c[2] - u[2] * l, c[3] - u[3] * l }, { c[1] + u[1] * l, c[2] + u[2] * l,
                c[3] + u[3] * l }, 0.11, 0.024)
        else
            -- A broken ring.
            local r, from = rng:getUniformRange(0.45, 0.85), rng:getUniformRange(0, 2 * pi)
            skin.builder:framed({ o = c, x = x, y = y, z = HullSkin.cross(x, y) }, function()
                skin:turn({ { r, -0.07 }, { r + 0.1, 0 }, { r, 0.07 }, { r - 0.08, 0 } }, { plates(body, 24, tone),
                    plates(body, 24, tone), { row(1, "trench", { depth = 3 }) } }, { a0 = from,
                    a1 = from + rng:getUniformRange(1.4, 3.2), k = 14, cap = true })
            end)
        end
    end
    return { sink = H * 0.3 }
end

-- A salvaged hull: a ship's bow half lying half buried on its side, its back broken, frames standing out of the break.
function Hideout.hullChunk(body)
    local d, skin = body.d, body.skin
    local r, L = d.girth, d.long
    skin.builder:framed({ o = { -L * 0.5, 0, r * 0.15 }, x = { 0, 1, 0 }, y = { 0, 0, 1 }, z = { 1, 0, 0 } }, function()
        skin:drum({ { 0, r * 0.9 }, { L * 0.12, r }, { L * 0.55, r * 0.94 }, { L * 0.85, r * 0.5 }, { L, r * 0.16 } },
            body.form == "organic" and Parts.ROUND or body.form == "crystalline" and Parts.HEX or Parts.SLAB,
            { plates(body, 40), { row(1, "plate", { tone = body.main, length = 44 }), row(0.35, "windows",
                { across = 1, lit = 0 }), row(1, "plate", { tone = body.main, length = 44 }) },
                { row(1, "step", { tone = body.main, length = 44, height = 4, run = 120 }) },
                { row(1, "trench", { depth = 5 }) } }, { k = 14, high = d.flat, capTone = Fitted.Void })
        -- Its frames past the break, each broken off further round.
        for i = 1, d.ribs do
            local z, a0 = -0.16 * i, body.rng:getUniformRange(0.1, 0.6)
            skin.builder:framed({ o = { 0, 0, z }, x = X, y = { 0, d.flat, 0 }, z = Z }, function()
                skin:turn({ { r * 0.92, -0.025 }, { r * 0.98, -0.025 }, { r * 0.98, 0.025 }, { r * 0.92, 0.025 } },
                    { { row(1, "plain", { tone = Fitted.Hull }) } },
                        { a0 = a0, a1 = a0 + pi * (1 - 0.85 * i / (d.ribs + 1)),
                        k = 12, cap = true, capTone = Fitted.Hull })
            end)
        end
        -- Stringers out of the break, bent.
        for i = 0, 4 do
            local a = 0.4 + i * 0.55
            local c, s = cos(a) * r * 0.95, sin(a) * r * 0.95 * d.flat
            local long = 0.16 * d.ribs * body.rng:getUniformRange(0.5, 1.1)
            skin:bar({ c, s, 0.05 }, { c * 1.04, s * 1.05, -long }, 0.026, nil, Fitted.Hull)
        end
        -- Its canopy, dark.
        skin:beam(function(t) return { o = { 0, r * d.flat * (0.86 - 0.42 * t), L * (0.58 + 0.24 * t) }, x = X, y = Y,
            w = r * (0.34 - 0.14 * t), h = r * 0.2 } end, 0, 1, SLAB, { plates(body, 20, Fitted.Panel) },
            { k = 4, cap = true })
    end)
    return { sink = r * d.flat * 0.7 }
end

-- Armour plates bolted down over the rock, each lapping the last.
function Hideout.plating(body)
    local d, skin, rng = body.d, body.skin, body.rng
    for i = 1, d.count do
        local a = i * 2.39996 + rng:getUniformRange(-0.4, 0.4)
        local out = i > 1 and rng:getUniformRange(0.5, 0.95) or 0
        local c = { cos(a) * out, sin(a) * out, 0.06 + i * 0.05 }
        local turn = rng:getUniformRange(0, pi)
        local u, v = { cos(turn), sin(turn), rng:getUniformRange(-0.05, 0.05) }, { -sin(turn), cos(turn), 0 }
        local l, w = rng:getUniformRange(0.7, 1.15), rng:getUniformRange(0.45, 0.8)
        skin:beam(function(t)
            local s = l * (2 * t - 1)
            return { o = { c[1] + u[1] * s, c[2] + u[2] * s, c[3] + u[3] * s }, x = v, y = Z, w = w, h = 0.11 }
        end, 0, 1, SLAB, { plates(body, 26), { row(0.35, "ribs", { pitch = 10, depth = 2 }), row(1, "step",
            { tone = i % 3 == 0 and Fitted.Accent or body.main, length = 30, height = 3, run = 80 }), row(0.35, "ribs",
            { pitch = 10, depth = 2 }) } }, { k = 4, cap = true, capTone = Fitted.Hull })
        for _, q in ipairs({ -1, 1 }) do
            local at = { c[1] + u[1] * l * 0.85 * q + v[1] * w * 0.7 * q,
                c[2] + u[2] * l * 0.85 * q + v[2] * w * 0.7 * q }
            skin:beam(function(t) return { o = { at[1], at[2], c[3] - 0.2 + 0.42 * t }, x = X, y = Y, w = 0.075,
                h = 0.075 } end, 0, 1, Parts.ROUND, { { row(1, "plain", { tone = Fitted.Hull }) } },
                    { k = 1, cap = true,
                straight = true, capTone = Fitted.Hull })
        end
    end
    return { sink = 0.05 }
end

-- Camouflage netting: a crumpled sheet over poles, down to the ground at its edges, containers under it.
function Hideout.camo(body)
    local d, skin, rng = body.d, body.skin, body.rng
    local hx, hy, H = d.wide, d.deep, d.rise
    local poles = {}
    for i = 1, d.poles do
        local a = i * 2 * pi / d.poles + rng:getUniformRange(-0.4, 0.4)
        poles[i] = { cos(a) * hx * 0.42, sin(a) * hy * 0.42, H * rng:getUniformRange(0.8, 1.1) }
        skin:bar({ poles[i][1], poles[i][2], 0 }, { poles[i][1], poles[i][2], poles[i][3] + 0.12 }, 0.035)
    end
    for i = 1, 3 do
        local a = rng:getUniformRange(0, pi)
        Base.container(body, { rng:getUniformRange(-0.4, 0.4) * hx, (i - 2) * hy * 0.36, 0.22 }, { cos(a), sin(a), 0 },
            0.42, 0.2, i == 2 and Fitted.Accent or body.main)
    end
    -- The net: a grid of cords between knots drawn a little off, a cell gone here and there.
    local N, knots = 11, {}
    local reach = math.max(hx, hy) * 0.95
    for j = 0, N do
        for i = 0, N do
            local x, y = (i / N * 2 - 1) * hx, (j / N * 2 - 1) * hy
            local top = 0
            for _, p in ipairs(poles) do
                local far = math.sqrt((x - p[1]) ^ 2 + (y - p[2]) ^ 2) / reach
                top = math.max(top, p[3] * math.max(0, 1 - far * far))
            end
            local edge = math.min(1 - math.abs(x) / hx, 1 - math.abs(y) / hy)
            local inner = edge > 0.01
            knots[j * (N + 1) + i] = { x, y, 0.02 + math.min(top, edge * H * 2.6)
                + (inner and rng:getUniformRange(-0.05, 0.05) or 0) }
        end
    end
    local function knot(i, j) return knots[j * (N + 1) + i] end
    for j = 0, N - 1 do
        for i = 0, N - 1 do
            if rng:getUniform() < 0.86 then
                local tone = rng:getUniform() < 0.3 and Fitted.Dark or Fitted.Hull
                local a, b, c, e = knot(i, j), knot(i + 1, j), knot(i + 1, j + 1), knot(i, j + 1)
                skin:quad(a, b, c, e, tone)
                -- Seen from under as well.
                local function low(p) return { p[1], p[2], p[3] - 0.02 } end
                skin:quad(low(a), low(e), low(c), low(b), Fitted.Dark)
            end
        end
    end
    return { sink = 0.03 }
end

-- Container stacks: columns of them, a few askew, some gone from the top, a crane over them on rails.
function Hideout.containers(body)
    local d, skin, rng = body.d, body.skin, body.rng
    local l = d.long
    local w = l * 0.4
    local top = 0
    for i = 1, d.columns do
        for j = 1, d.rows do
            for k = 1, rng:getInt(1, d.layers) do
                local a = rng:getUniformRange(-0.05, 0.05)
                local tone = ({ body.main, Fitted.Hull, Fitted.Accent, body.main })[rng:getInt(1, 4)]
                Base.container(body, { (i - (d.columns + 1) / 2) * w * 2.2, (j - (d.rows + 1) / 2) * l * 2.12
                    + rng:getUniformRange(-0.06, 0.06), w * (2 * k - 1) * 1.02 + 0.06 }, { sin(a), cos(a), 0 },
                        l * 0.97,
                    w * 0.96, tone)
                top = math.max(top, w * 2.05 * k + 0.06)
            end
        end
    end
    -- Its crane: rails either side, a portal that runs along them.
    local wide, deep, high = (d.columns * w * 1.1) + 0.25, d.rows * l * 1.06, top + 0.55
    for _, q in ipairs({ -1, 1 }) do
        skin:beam(function(t) return { o = { q * wide, deep * 1.1 * (2 * t - 1), 0.07 }, x = X, y = Z, w = 0.13,
            h = 0.09 } end, 0, 1, SLAB, { plates(body, 26, Fitted.Hull) }, { k = 5, cap = true })
    end
    Movers.moving(body, { 0, 0, high }, Y, { kind = "crane", rate = body.move.craneRate, slide = deep * 0.7 },
        function()
        for _, q in ipairs({ -1, 1 }) do
            skin:lattice({ q * wide, 0, 0.18 }, { q * wide, 0, high }, 0.09, 0.02)
        end
        skin:beam(function(t) return { o = { wide * 1.12 * (2 * t - 1), 0, high }, x = Y, y = Z, w = 0.16,
            h = 0.13 } end,
            0, 1, SLAB, { plates(body, 26), { row(1, "plate", { tone = Fitted.Accent, length = 26 }) } }, { k = 8,
            cap = true })
        skin:beam(function(t) return { o = { wide * 0.3, 0, high - 0.08 - 0.28 * t }, x = X, y = Y, w = 0.17,
            h = 0.2 } end,
            0, 1, SLAB, { plates(body, 18) }, { k = 2, cap = true })
    end)
    Base.lamp(body, { -wide * 1.02, -deep * 1.12, 0.3 }, { -1, 0, 0.3 }, 0.055)
    return { sink = 0.02 }
end

return Hideout
