-- Broad arms out of one disc, flat in the system's plane, a thin ring behind them.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local BLADE, SLAB, X, Y, Z, smooth, row, along, plates = Parts.BLADE, Parts.SLAB, Parts.X, Parts.Y, Parts.Z,
    Parts.smooth, Parts.row, Parts.along, Parts.plates
local dock, mounts, tower, prongs = Parts.dock, Parts.mounts, Parts.tower, Parts.prongs
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local H = d.hub
    -- The disc: a sunk court under glass, a rim of decks, a belly.
    skin:turn({ { 0, 0.075 }, { H * 0.22, 0.074 }, { H * 0.26, 0.055 }, { H * 0.44, 0.052 }, { H * 0.5, 0.066 },
        { H * 0.83, 0.058 }, { H * 0.98, 0.03 }, { H, 0 }, { H * 0.98, -0.03 }, { H * 0.74, -0.06 }, { H * 0.26,
            -0.085 },
        { 0, -0.09 } }, { { row(1, "glass", { pitch = 14, tone = Fitted.Window }) }, { row(1, "windows",
            { across = 1 }) },
        { row(1, "trench", { depth = 8, pitch = 40 }) }, { row(1, "windows", { across = 1 }) },
        { row(1.4, "plate", { tone = main, length = 100, across = 2 }), row(0.25, "line", { tone = Fitted.Window }) },
        plates(body, 100), { row(1, "windows", { across = 3 }) }, Parts.side(body, 3),
        plates(body, 100, Fitted.Hull), { row(1, "plate", { length = 90 }), row(0.5, "trench", { depth = 8 }) },
        plates(body, 60, Fitted.Hull) }, { open = true, solid = true })
    local lightLine = row(0.22, "line", { tone = Fitted.Window })
    -- Round the whole turn, or fanned over part of it; two arms stand at a corner.
    local full = d.arms > 2 and d.spread > 6
    local spread = d.arms == 2 and d.corner or min(d.spread, 0.95 * d.arms)
    local step = full and 2 * pi / d.arms or spread / (d.arms - 1)
    for i = 0, d.arms - 1 do
        local a = i * step
        local L = d.reach * (i == 0 and d.longer or i % 2 == 1 and d.other or 1)
        local r0, W = H * 0.75, d.width
        -- Along the arm, which may sweep round as it goes out.
        local function at(t)
            local q, b = r0 + (L - r0) * t, a + d.curve * max(t, 0) ^ 1.6
            return { q * cos(b), q * sin(b), 0 }
        end
        local function wide(t)
            return W * (1 - (1 - d.waist) * smooth(t / 0.45) + (d.head - d.waist) * smooth((t - 0.72) / 0.12))
        end
        local function off(t, ahead, across)
            local o, e, x = along(at, t)
            return { o[1] + e[1] * ahead + x[1] * across, o[2] + e[2] * ahead + x[2] * across, 0 }, e, x
        end
        local bay = body.bays[i % max(#body.bays, 1) + 1] or { kind = "trench", depth = 12, pitch = 70 }
        local armour = row(1.1, "step", { tone = main, length = 100, height = 8, run = 230 })
        local edge = row(0.9, "plate", { length = 110, across = 1 })
        local flank = Parts.side(body, 2)
        skin:beam(function(t)
            local o, _, x = along(at, t)
            return { o = o, x = x, y = Z, w = wide(t), h = 0.05 - 0.021 * smooth(t / 0.6) }
        end, 0, 1, SLAB, { plates(body, 110), { edge, lightLine, armour, row(0.8, bay.kind, bay), armour, lightLine,
            edge },
            plates(body, 110), flank, plates(body, 110, Fitted.Hull), { row(1, "plate", { length = 90 }),
            row(0.8, "trench", { depth = 12 }), row(1, "plate", { length = 90 }) }, plates(body, 110, Fitted.Hull),
                flank },
            { k = 36, cap = true })
        -- The last arm may carry the station's plant at its end, in place of its berths there.
        local carries = d.beside and body.plant and i == d.arms - 1
        if carries then
            -- Away from the disc, however the arm sweeps: a long slip would lie back across it.
            local o, e = off(1, -0.02, 0)
            local far = math.sqrt(o[1] * o[1] + o[2] * o[2])
            local x, y = o[1] / far + 0.4 * e[1], o[2] / far + 0.4 * e[2]
            local l = math.sqrt(x * x + y * y)
            body.plantAt = { o = o, d = { x / l, y / l, 0 } }
        end
        -- Two prongs round the berth at its end.
        local headW = wide(1)
        for _, q in ipairs(carries and {} or { -1, 1 }) do
            skin:beam(function(t)
                local o, _, x = off(1, -0.02 + d.prong * t, q * headW * 0.8)
                return { o = o, x = x, y = Z, w = headW * 0.22 * (1 - 0.45 * t), h = 0.021 * (1 - 0.4 * t) }
            end, 0, 1, SLAB, { plates(body, 70), { row(1, "plate", { tone = main, length = 60, across = 1 }),
                row(0.35, "line", { tone = Fitted.Window }),
                    row(1, "plate", { tone = main, length = 60, across = 1 }) },
                plates(body, 70), { row(1, "windows", { across = 1 }) } }, { k = 8, cap = true })
        end
        local o, e = off(1, 0.008, 0)
        if not carries then dock(body, o, e, headW * 0.5, 0.026) end
        -- And on its sides: half way out, and past any ring on its head.
        for _, t in ipairs(carries and { 0.55 } or { 0.55, 0.86 }) do
            for _, q in ipairs({ -1, 1 }) do
                local p, _, x = off(t, 0, q * (wide(t) + 0.006))
                dock(body, p, { x[1] * q, x[2] * q, 0 }, 0.03, 0.014)
            end
        end
    end
    if d.ring then
        local r = d.ringAt
        -- Where the arms do not go all the way round, only the arc between them.
        local arc = not full
        local a0 = d.curve * max((r - H * 0.75) / (d.reach - H * 0.75), 0) ^ 1.6
        -- Under the ways in to the berths on the arms' sides.
        skin:turn({ { r + 0.02, -0.035 }, { r + 0.02, -0.023 }, { r - 0.012, -0.019 }, { r - 0.02, -0.027 },
            { r - 0.012, -0.039 } },
            { { row(1, "windows", { across = 1 }) }, { row(1.4, "plate", { length = 90 }), row(0.5, "line",
                { tone = Fitted.Window }) },
                plates(body, 60, Fitted.Hull), plates(body, 60, Fitted.Hull), plates(body, 90, Fitted.Hull) },
            { k = 128, a0 = a0, a1 = a0 + (arc and spread or 2 * pi), cap = arc })
    end
    for _, at in ipairs({ { "line", 0.2 }, { "pdUp", 1 }, { "heavyTop", -0.7 } }) do
        local what, a = at[1], at[2]
        mounts(body, what, { H * 0.66 * cos(a), H * 0.66 * sin(a), 0.05 }, Z, 0.026)
    end
    -- The belly's four stand square, their pads clear of each other and of the quarters turning round them, under the
    -- arms.
    local at, wide = max(H * 0.5, body.pad * 1.95), H * 0.13
    for _, q in ipairs({ { "pdDown", 1 }, { "heavyBottom", -1 } }) do
        mounts(body, q[1], { at * 0.71, q[2] * at * 0.71, -0.055 }, { 0, 0, -1 }, 0.03)
    end
    -- Under the disc, whose underside is at -0.06 where they turn.
    local turning = -0.06 - Movers.apart(body, 0.018)
    Movers.collar(body, { 0, 0, turning }, Z, max(H * 0.88, at + body.pad * 1.4 + wide), wide, 0.018)
    body.plantUnder = turning - Movers.apart(body, 0.018)
    Movers.sensor(body, { 0, -H * 0.8, 0.05 }, Z, 0.05)
    local mast = 0.07
    if d.tower > 0 then
        -- A tower of decks out of its court.
        mast = d.tower
        skin:beam(function(t)
            local w = H * (0.3 - 0.17 * smooth(t))
            return { o = { 0, 0, 0.04 + (d.tower - 0.04) * t }, x = X, y = Y, w = w, h = w * 0.7 }
        end, 0, 1, BLADE, { plates(body, 90), { row(1, "plate", { tone = main, length = 80, across = 1 }),
            row(0.7, "windows", { across = 2 }) }, { row(1, "windows", { across = 3 }), row(0.3, "line"),
            row(1, "windows", { across = 3 }) } }, { k = 12, cap = true })
    end
    skin:needle({ 0, 0, mast - 0.01 }, { 0, 0, mast - 0.07 + d.crown }, 0.005)
    skin:needle({ 0.022, 0, mast - 0.02 }, { 0.022, 0, mast - 0.07 + d.crown * 0.55 }, 0.0025)
    skin:needle({ 0, 0, -0.08 }, { 0, 0, -d.crown * 1.15 }, 0.006)
end
