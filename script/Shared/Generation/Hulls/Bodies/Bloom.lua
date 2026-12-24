-- Petals opening round a heart on a long root, its berths on a dish round the root.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local FLAT, X, Y, Z, row, plates, dock, mounts = Parts.FLAT, Parts.X, Parts.Y, Parts.Z, Parts.row, Parts.plates,
    Parts.dock, Parts.mounts
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

-- The petals a bloom has before each of them carries larger plates.
local MANY = 7.5

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local bay = body.bays[1] or { kind = "glass" }
    local h = d.heart
    -- What turns round its root, clear of the heavy guns' pads there, the docks' dish under that and the root's end
    -- each clear of the last.
    local apart = Movers.apart(body, 0.018)
    local turning = min(-h * 1.55, -h * 0.95 - body.pad * 1.4 - apart)
    local low = min(-d.root * 0.66, turning - max(0.11, 0.055 + apart))
    local root = max(d.root, 0.16 - low)
    -- Built up its own z and laid down along y, facing where it goes: standing, it would be a flower in a pot.
    skin.builder:framed({ o = { 0, 0, 0 }, x = X, y = { 0, 0, -1 }, z = Y }, function()
        -- The heart and its root.
        skin:turn({ { 0, h * 1.5 }, { h * 0.6, h * 1.25 }, { h, h * 0.5 }, { h * 0.95, -h * 0.4 },
            { h * 0.45, -h * 1.3 },
            { h * 0.25, -root * 0.6 }, { 0.008, -root } },
                { plates(body, 60), { row(1, "plate", { tone = main, length = 80 }),
            row(0.6, "windows", { across = 3 }) }, { row(1, bay.kind, bay) }, plates(body, 90),
                { row(1, "step", { tone = main, length = 90,
                run = 160 }), row(0.5, "trench", { depth = 10 }) }, plates(body, 60) },
                    { open = true, solid = true, k = 64 })
        -- Its docks' own dish, still and low on the root, clear of the petals.
        local wideness = h * 1.25
        skin:turn({ { h * 0.2, low + 0.07 }, { wideness * 0.8, low + 0.035 }, { wideness, low + 0.02 },
            { wideness, low - 0.02 },
            { wideness * 0.7, low - 0.045 }, { h * 0.15, low - 0.11 } }, { plates(body, 80), plates(body, 80),
            { row(1, "windows", { across = 1 }) }, plates(body, 80, Fitted.Hull), { row(1, "plate", { length = 80 }),
                row(0.5, "trench", { depth = 9 }) } }, { open = true, solid = true, k = 64 })
        -- Berths down either side of it, all looking out level: enough of them, since petals may close some.
        for i = 0, math.max(d.berths, 6) - 1 do
            local q, a = i % 2 == 0 and -1 or 1, (math.floor(i / 2) - 1) * 0.5
            dock(body, { q * (wideness * cos(a) + 0.01), wideness * sin(a), low }, { q, 0, 0 }, 0.04, 0.018)
        end
        skin:needle({ 0, 0, h * 1.48 }, { 0, 0, h * 1.5 + d.stamen }, 0.005)
        -- Glands turning round the root between it and the heart.
        Movers.collar(body, { 0, 0, turning }, Z, h * 0.72, 0.022, 0.018, 5, h * 0.2)
        -- Its stamens sway, in two crowns.
        for crown = 0, 1 do
            Movers.moving(body, { 0, 0, h * 1.1 }, crown == 0 and X or Y, { kind = "stamen", rate = 0.22 + 0.07 * crown,
                swing = 0.16 }, function()
                for i = 0, d.petals - 1 do
                    local a = (i + crown * 0.5) * 2 * pi / d.petals
                    local long = d.stamen * (crown == 0 and 0.95 or 0.65)
                    local function at(t)
                        local q = h * 0.35 + long * 0.55 * t ^ 1.7
                        return { q * cos(a + 0.5 * t), q * sin(a + 0.5 * t), h * 1.12 + long * sin(t * pi / 2) }
                    end
                    skin:beam(function(t)
                        local v = HullSkin.unit(HullSkin.sub(at(min(t + 0.01, 1)), at(max(t - 0.01, 0))))
                        local x = HullSkin.unit({ -v[2], v[1], 0 })
                        local w = 0.007 * (1 - 0.6 * t) + 0.009 * max(0, 1 - math.abs(t - 0.93) / 0.07)
                        return { o = at(t), x = x, y = HullSkin.cross(x, v), w = w, h = w }
                    end, 0, 1, Parts.ROUND, { { row(1, "scales", { length = 110, width = 90 }) },
                        { row(1, "scales", { length = 110, width = 90 }) }, { row(1, "line",
                        { tone = Fitted.Window }) } }, { k = 14, cap = true, capTone = Fitted.Window })
                end
            end)
        end
        ---A ring of petals: out from the heart and curling up by `lift`.
        local function petals(n, reach, wide, lift, from)
            for i = 0, n - 1 do
                local a = from + i * 2 * pi / n
                local function at(t)
                    local q, b = h * 0.7 + (reach - h * 0.7) * sin(t * pi / 2 * 0.96), a + d.curl * t * t
                    return { q * cos(b), q * sin(b), lift * (1 - cos(t * pi / 2)) - 0.02 }
                end
                skin:beam(function(t)
                    local v = HullSkin.unit(HullSkin.sub(at(min(t + 0.01, 1)), at(max(t - 0.01, 0))))
                    local x = HullSkin.unit({ -v[2], v[1], 0 })
                    local w = wide * (0.25 + 0.75 * sin(pi * min(1, 0.08 + 0.88 * t)) ^ 0.8)
                    return { o = at(t), x = x, y = HullSkin.cross(x, v), w = w, h = 0.03 * (1 - 0.55 * t) }
                end, 0, 1, FLAT, { plates(body, 130), { row(1, "plate", { tone = main, length = 110, across = 1 }),
                    row(0.5, "windows", { across = 2 }), row(0.7, bay.kind, bay), row(0.5, "windows", { across = 2 }),
                    row(1, "plate", { tone = main, length = 110, across = 1 }) }, plates(body, 130),
                        plates(body, 130, Fitted.Hull),
                    { row(1, "plate", { length = 110, across = 1 }), row(0.8, "trench", { depth = 10 }),
                        row(1, "plate", { length = 110, across = 1 }) }, plates(body, 130, Fitted.Hull) },
                            { k = 32, cap = true, capTone = Fitted.Void })
                local tip = at(1)
                local l = math.sqrt(tip[1] ^ 2 + tip[2] ^ 2)
                local c, s = tip[1] / l, tip[2] / l
                dock(body, { tip[1] + c * 0.015, tip[2] + s * 0.015, tip[3] }, { c, s, 0 }, wide * 0.3, 0.016)
            end
        end
        -- Many petals: less on each.
        local all = d.petals * (1 + (d.inner and 1 or 0) + (d.under and 1 or 0))
        skin:larger(max(1, min(1.9, all / MANY)), function()
            petals(d.petals, d.reach, d.wide, d.lift, pi / 2)
            if d.inner then petals(d.petals, d.reach * 0.6, d.wide * 0.7, d.lift * 1.3 + 0.12,
                pi / 2 + pi / d.petals) end
            if d.under then petals(d.petals, d.reach * 0.5, d.wide * 0.6, -d.lift - 0.15, pi / 2 + pi / d.petals) end
        end)
    end)
    -- Guns on its face, over and under, a pair out to the sides of it; the heavy ones on its root.
    for _, at in ipairs({ { "pdUp", 0.36, 0.9, 1 }, { "heavyTop", 0.3, -0.95, 1 }, { "pdDown", 0.36, 0.9, -1 },
        { "heavyBottom", 0.3, -0.95, -1 } }) do
        mounts(body, at[1], { h * at[2], h * at[3], at[4] * h * 0.3 }, { 0, 0, at[4] }, h * 0.5 + 0.02)
    end
    mounts(body, "line", { h * 0.4, h * 0.9, 0 }, X, h * 0.45 + 0.02)
    body.plantAt = { o = { 0, -root + 0.05, 0 }, d = { 0, -1, 0 } }
end
