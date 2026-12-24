-- A great dome over a stack of dishes on one stem, its hangars round the rim.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local Z, row, plates, dock, mounts, tower = Parts.Z, Parts.row, Parts.plates, Parts.dock, Parts.mounts, Parts.tower
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    -- With arms off its rim the dome is the smaller for them, and higher: a hub, not a saucer.
    local by = d.arms > 0 and 1 / (1 + d.armLong * 0.62) or 1
    local R, H, U = d.cap * by, d.dome * by, d.under * by
    if d.arms > 0 then H, U = max(H, R * 0.55), max(U, R * 0.45) end
    local decks = { row(1, "windows", { across = 3 }) }
    local bay = body.bays[1] or { kind = "glass" }
    -- The dome, its rim and its underside in one turned body.
    skin:turn({ { 0, H }, { R * 0.2, H * 0.97 }, { R * 0.42, H * 0.84 }, { R * 0.45, H * 0.76 }, { R * 0.72, H * 0.52 },
        { R * 0.92, H * 0.2 }, { R, 0 }, { R, -0.045 }, { R * 0.93, -0.045 - U * 0.3 }, { R * 0.55, -0.045 - U * 0.75 },
        { R * 0.5, -0.045 - U * 0.68 }, { R * 0.2, -0.045 - U * 0.97 }, { 0, -0.045 - U } },
            { plates(body, 60), plates(body, 90), decks,
        { row(1.2, "step", { tone = main, length = 120, height = 8, run = 330 }), row(0.35, bay.kind, bay),
            row(1, "plate", { tone = main, length = 120, across = 1 }) },
        { row(1, "plate", { tone = main, length = 130, across = 2 }), row(0.22, "line", { tone = Fitted.Window }) },
        { row(1, "plate", { length = 120, across = 1 }) }, Parts.side(body, 3), plates(body, 110),
        { row(1, "plate", { length = 120, across = 2 }), row(0.5, "trench", { depth = 12 }) }, decks,
        plates(body, 100, Fitted.Hull), plates(body, 60, Fitted.Hull) }, { open = true, solid = true, k = 120 })
    local r, z = d.stem * by, -0.02 - U * 0.8
    -- Where quarters turn round the stem: under its head and clear of the dome's underside, lowest over their inner
    -- edge.
    local under = 0.045 + U * (0.97 - 0.29 * max(0, min(1, ((r + 0.044 * by) / R - 0.2) / 0.3)))
    local apart = Movers.apart(body, 0.02)
    local turning = min(z - d.drop * 0.1, -under - apart)
    -- The dishes down the stem, each smaller than the last, all of them lower where the first would be in the way of
    -- what turns, and the stem longer by as much.
    local first = d.dishes > 0 and z - d.drop * (0.22 + 0.31 / d.dishes) + R * d.dish * 0.13 or -math.huge
    local down = max(0, first - (turning - apart), z - d.drop + 0.1 - (turning - apart))
    local foot = z - d.drop - down
    skin:turn({ { r, z }, { r * 0.72, z - d.drop * 0.3 }, { r * 0.72, foot + 0.1 }, { r * 0.3, foot } }, {
        { row(1, "step", { tone = main, length = 90, run = 200, height = 6 }) },
        { row(1, "plate", { tone = main, length = 80, across = 1 }), row(0.6, "windows", { across = 3 }),
            row(1, "trench", { depth = 9 }), row(0.6, "windows", { across = 3 }) }, plates(body, 60) },
        { open = true, solid = true, k = 48 })
    local size = R * d.dish
    for i = 1, d.dishes do
        local h = size * 0.13
        local at = z - d.drop * (0.22 + 0.62 * (i - 0.5) / d.dishes) - down
        skin:turn({ { r * 0.6, at + h }, { size * 0.6, at + h * 0.8 }, { size * 0.95, at + h * 0.25 }, { size, at },
            { size * 0.95, at - h * 0.25 }, { size * 0.4, at - h * 1.1 }, { r * 0.6, at - h * 1.4 } },
                { plates(body, 90),
            { row(1, "plate", { tone = main, length = 100, across = 1 }), row(0.3, "line", { tone = Fitted.Window }) },
            decks, decks, { row(1, "plate", { length = 100 }), row(0.4, "trench", { depth = 8 }) },
            plates(body, 80, Fitted.Hull) }, { open = true, solid = true, k = 80 })
        size = size * d.dish
    end
    -- Quarters turning round the stem's head, close under the dome.
    local wide = 0.026 * by
    Movers.collar(body, { 0, 0, turning }, Z, r + max(0.07 * by, wide + Movers.beside(body)), wide, 0.02, 5, r * 0.8)
    for i = 1, body.move.dishes do
        local a = 2.2 + i * 1.9
        Movers.dish(body, { R * 0.56 * cos(a), R * 0.56 * sin(a), H * 0.64 }, Z, { cos(a), sin(a), 0 }, i % 2 * 2 - 1)
    end
    skin:needle({ 0, 0, foot + 0.02 }, { 0, 0, foot - 0.2 }, 0.005)
    -- Towers over the dome, the tallest in its middle.
    for i = 0, d.towers - 1 do
        local a, q = i * 2.4, i == 0 and 0 or R * 0.24
        local high = d.tower * (i == 0 and 1 or 0.4 + 0.3 / i)
        tower(body, q * cos(a), q * sin(a), H * 0.8, H + high, 0.05 / (1 + 0.4 * i), 0.035 / (1 + 0.4 * i), 0.4)
        if i == 0 then skin:needle({ 0, 0, H + high - 0.01 }, { 0, 0, H + high + 0.22 }, 0.004) end
        if i == 1 then Movers.sensor(body, { q * cos(a), q * sin(a), H + high - 0.005 }, Z, 0.02) end
    end
    -- A halo off its rim, on struts.
    if d.halo > 0 and d.arms == 0 then
        local h = R * d.halo
        skin:turn({ { h + 0.03, -0.022 }, { h, -0.008 }, { h - 0.022, -0.022 }, { h, -0.036 } }, { plates(body, 110),
            plates(body, 110), { row(1, "windows", { across = 1 }) }, plates(body, 110, Fitted.Hull) }, { k = 112 })
        for i = 0, 5 do
            local a = (i + 0.25) * pi / 3
            skin:bar({ R * 0.98 * cos(a), R * 0.98 * sin(a), -0.022 }, { h * cos(a), h * sin(a), -0.022 }, 0.009)
        end
        R = h + 0.03
    end
    -- Its plant may lie behind it, off the rim, its berths round the rest of it.
    local behind = d.beside and body.plant
    if behind then body.plantAt = { o = { 0, 0.03 - R, -0.022 }, d = { 0, -1, 0 } } end
    local gap = behind and 0.85 or 0
    for i = 0, d.berths - 1 do
        local a = gap - pi / 2 + (i + 0.5) * 2 * (pi - gap) / d.berths
        dock(body, { (R + 0.012) * cos(a), (R + 0.012) * sin(a), -0.022 }, { cos(a), sin(a), 0 }, 0.05, 0.02)
    end
    -- Its arms, out between its berths: slender, a collar where each leaves the rim, a clasp at its end.
    for i = 0, min(d.arms, d.berths - 1) - 1 do
        local step = 2 * (pi - gap) / d.berths
        local a = gap - pi / 2 + step * (1 + math.floor(i * (d.berths - 1) / min(d.arms, d.berths - 1)))
        local c, s, z = cos(a), sin(a), -0.022
        local long, w = d.cap * by * d.armLong * (i % 2 == 0 and 1 or d.armOther), d.armSlim
        local side = { -s, c, 0 }
        local function out(q) return { c * q, s * q, z } end
        skin:beam(function(t)
            return { o = out(R * 0.9 + (R * 0.1 + 0.05) * t), x = side, y = Z, w = w * (2.3 - 0.7 * t),
                h = w * (1.2 - 0.25 * t) }
        end, 0, 1, Parts.SLAB, { plates(body, 60) }, { k = 5, cap = true })
        skin:beam(function(t)
            return { o = out(R + long * t), x = side, y = Z, w = w * (1 - 0.35 * t), h = w * (0.72 - 0.25 * t) }
        end, 0, 1, Parts.SLAB, { plates(body, 90), { row(1, "plate", { tone = main, length = 100, across = 1 }),
            row(0.7, "trench", { depth = 6 }), row(1, "plate", { tone = main, length = 100, across = 1 }) },
            plates(body, 90), { row(1, "windows", { across = 1, lit = 0.4 }) }, plates(body, 90, Fitted.Hull),
            plates(body, 90, Fitted.Hull), plates(body, 90, Fitted.Hull),
            { row(1, "windows", { across = 1, lit = 0.4 }) } }, { k = 24, cap = true })
        Parts.prongs(body, out(R + long * 0.97), { c, s, 0 }, w * 1.5, w * 4, w * 0.8)
        skin:beam(function(t)
            return { o = out(R + long * (0.9 + 0.09 * t)), x = side, y = Z, w = w * 1.9, h = w * 0.9 }
        end, 0, 1, Parts.SLAB, { plates(body, 50) }, { k = 2, cap = true })
        dock(body, out(R + long * 0.995), { c, s, 0 }, w * 1.05, w * 0.7)
    end
    R = d.cap * by
    for _, at in ipairs({ { "line", 0.5 }, { "pdUp", 1.1 }, { "heavyTop", -0.5 } }) do
        local a = at[2]
        mounts(body, at[1], { R * 0.8 * cos(a), R * 0.8 * sin(a), H * 0.33 }, Z, H * 0.12 + 0.025)
    end
    for _, at in ipairs({ { "pdDown", 0.8 }, { "heavyBottom", -0.8 } }) do
        local a = at[2]
        mounts(body, at[1], { R * 0.75 * cos(a), R * 0.75 * sin(a), -0.045 - U * 0.4 }, { 0, 0, -1 }, U * 0.14 + 0.028)
    end
end
