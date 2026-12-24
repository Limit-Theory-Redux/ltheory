-- A rib cage round a slipway on one long keel, with a command tower.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, X, Y, Z, smooth, row, plates = Parts.SLAB, Parts.X, Parts.Y, Parts.Z,
    Parts.smooth, Parts.row, Parts.plates
local dock, mounts = Parts.dock, Parts.mounts
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local function cage(y) return d.cage * (1 - d.taper * ((max(-0.78, min(0.72, y)) + 0.15) / 0.87) ^ 2) end
    local n = d.ribs - 1
    for i = 0, n do
        local y = -0.78 + 1.5 * i / n
        local r, big = cage(y), i % 4 == 0
        local w, h = big and 0.012 or 0.007, big and 0.018 or 0.011
        for _, q in ipairs({ -1, 1 }) do
            skin:beam(function(t)
                local a = -pi / 2 + q * (0.12 + d.wrap * t)
                return { o = { r * d.squash * 1.12 * cos(a), y + d.lean * t, r * sin(a) }, x = Y,
                    y = { cos(a), 0, sin(a) },
                    w = w * (1 - 0.35 * t), h = h * (1 - 0.7 * t) }
            end, 0, 1, SLAB, { plates(body, 130, Fitted.Hull), { row(1, big and "step" or "plate",
                { tone = big and main or Fitted.Hull, length = 130, across = 1, run = 300, height = 8 }) },
                plates(body, 130, Fitted.Hull), plates(body, 130, Fitted.Hull), plates(body, 100, Fitted.Hull),
                { row(1, "line", { tone = Fitted.Window }) }, plates(body, 100, Fitted.Hull), plates(body, 130,
                    Fitted.Hull) },
                { k = 22, cap = true })
        end
    end
    -- The keel, long and unbroken.
    local decks = { row(1, "windows", { across = 2 }) }
    skin:beam(function(t)
        local y = -0.98 + 1.86 * t
        local fore = smooth((0.16 - t) / 0.16)
        return { o = { 0, y, -cage(y) - 0.03 }, x = X, y = Z,
            w = 0.052 * (1 - 0.55 * fore) * (1 - 0.3 * smooth((t - 0.8) / 0.2)),
            h = 0.03 * (1 - 0.4 * fore) }
    end, 0, 1, SLAB, { plates(body, 150), { row(1, "plate", { length = 130, across = 1 }), row(1, "trench",
        { depth = 14, pitch = 90 }),
        row(1, "plate", { length = 130, across = 1 }) }, plates(body, 150), decks, plates(body, 150, Fitted.Hull),
        { row(1, "plate", { length = 150 }), row(0.5, "fins"), row(1, "plate", { length = 150 }) }, plates(body, 150,
            Fitted.Hull),
        decks }, { k = 40, cap = true })
    for _, q in ipairs({ -1, 1 }) do
        skin:beam(function(t)
            local y = -0.8 + 1.54 * t
            return { o = { q * cage(y) * d.squash * 1.17, y, 0 }, x = X, y = Z, w = 0.014, h = 0.02 }
        end, 0, 1, SLAB, { plates(body, 170), plates(body, 170), plates(body, 170), decks }, { k = 36, cap = true })
        for _, y in ipairs({ -0.35, 0.05, 0.4 }) do
            dock(body, { q * (cage(y) * d.squash * 1.17 + 0.02), y, 0 }, { q, 0, 0 }, 0.03, 0.017)
        end
    end
    -- Its command block, decks reaching both ways from a landing: at the keel's head, or on a landing off its side, or
    -- one either side.
    local function command(x, y, reach)
        local foot, wide = x == 0 and -cage(y) - 0.05 or -0.05, x == 0 and 0.085 or 0.07
        skin:beam(function(t) return { o = { x, y, foot - 0.02 + 0.075 * t }, x = X, y = Y, w = wide * 1.45,
            h = wide * 1.7 } end, 0, 1, SLAB, { plates(body, 90), { row(1, "windows", { across = 1 }) } },
            { k = 3, cap = true })
        -- A slim blade of decks up from its landing, and one down from it by less.
        for _, to in ipairs({ reach, foot - (reach - foot) * d.under }) do
            Parts.tower(body, x, y - wide * 0.2, foot, to, d.slim, d.slim * 1.7, 0.45)
            local up = to > foot and 1 or -1
            skin:needle({ x, y - wide * 0.2, to - 0.01 * up }, { x, y - wide * 0.2, to + 0.2 * up }, 0.004)
        end
        if x ~= 0 then
            local rail = cage(y) * d.squash * 1.17
            for _, z in ipairs({ -0.012, 0.012 }) do
                skin:beam(function(t)
                    return { o = { (x > 0 and 1 or -1) * (rail + (math.abs(x) - rail) * t), y, z * 2 }, x = Y,
                        y = Z,
                        w = 0.022 - 0.006 * t, h = 0.009 }
                end, 0, 1, SLAB, { plates(body, 70) }, { k = 6 })
            end
        end
    end
    local beside = cage(d.bladeAt) * d.squash * 1.17 + 0.12
    if d.command == "head" then command(0, 0.8, d.blade) end
    if d.command == "side" or d.command == "twin" then command(beside, d.bladeAt, d.blade) end
    if d.command == "twin" then command(-beside, d.bladeAt, d.blade * 0.8) end
    for _, at in ipairs({ { "line", -0.52 }, { "pdUp", 0.22 }, { "heavyTop", -0.18 } }) do
        local what, y = at[1], at[2]
        mounts(body, what, { cage(y) * d.squash * 1.17, y, 0.012 }, Z, 0.024)
    end
    for _, at in ipairs({ { "pdDown", 0.12 }, { "heavyBottom", -0.44 } }) do
        local what, y = at[1], at[2]
        mounts(body, what, { cage(y) * d.squash * 1.17, y, -0.012 }, { 0, 0, -1 }, 0.024)
    end
    -- Stores nested under the keel.
    for i = 0, d.stores - 1 do
        for _, q in ipairs({ -1, 1 }) do
            local y = -0.45 + 0.24 * i
            skin:beam(function(t)
                local e = math.sqrt(max(0.05, 1 - (2 * t - 1) ^ 8))
                return { o = { q * 0.074, y - 0.085 + 0.17 * t, -cage(y) - 0.045 }, x = X, y = Z, w = 0.026 * e,
                    h = 0.026 * e }
            end, 0, 1, { { 1, 0.4 }, { 0.4, 1 }, { -0.4, 1 }, { -1, 0.4 }, { -1, -0.4 }, { -0.4, -1 }, { 0.4, -1 },
                { 1, -0.4 } },
                { plates(body, 90, Fitted.Hull), plates(body, 90, Fitted.Hull), { row(1, "fins", { pitch = 20 }) } },
                    { k = 16, cap = true })
        end
    end
    -- The slip itself stands empty, for the hull it builds: blocks down the keel to rest it on, work arms folded back
    -- along the rails, cranes that travel over it on them.
    for i = 0, d.blocks - 1 do
        local y = -0.56 + 0.96 * i / (d.blocks - 1)
        local z = -cage(y)
        skin:beam(function(t)
            return { o = { 0, y, z - 0.01 + 0.055 * t }, x = X, y = Y, w = 0.034 * (1 - 0.35 * t), h = 0.012 }
        end, 0, 1, SLAB, { plates(body, 60, Fitted.Hull) },
            { k = 2, cap = true, straight = true, capTone = Fitted.Accent })
        for _, q in ipairs({ -1, 1 }) do
            local x = cage(y) * d.squash * 1.15
            skin:bar({ q * x, y, 0.012 }, { q * x * 0.78, y + 0.05, 0.03 }, 0.005)
            skin:bar({ q * x * 0.78, y + 0.05, 0.03 }, { q * x * 0.7, y - 0.02, 0.012 }, 0.0035, nil, Fitted.Accent)
        end
    end
    for i = 0, d.cranes - 1 do
        local y = d.craneAt + 0.3 * i
        local x, high = cage(y) * d.squash * 1.17, cage(y) * 0.72
        Movers.moving(body, { 0, y, 0 }, Y, { kind = "crane", rate = body.move.craneRate, slide = 0.1,
            sign = i % 2 * 2 - 1 }, function()
            for _, q in ipairs({ -1, 1 }) do
                skin:beam(function(t)
                    return { o = { q * x * (1 - 0.18 * t), y, high * t }, x = Y, y = X, w = 0.03 - 0.012 * t,
                        h = 0.011 }
                end, 0, 1, SLAB, { plates(body, 90) }, { k = 5, cap = true })
            end
            skin:beam(function(t)
                return { o = { x * 0.92 * (2 * t - 1), y, high }, x = Y, y = Z, w = 0.02, h = 0.015 }
            end, 0, 1, SLAB, { plates(body, 90), { row(1, "plate", { tone = main, length = 90, across = 1 }) },
                plates(body, 90),
                { row(1, "line", { tone = Fitted.Window }) }, plates(body, 90, Fitted.Hull),
                { row(1, "trench", { depth = 8 }) } }, { k = 12, cap = true })
            -- Its trolley, and the hoist drawn up under it.
            local at = x * 0.5 * (i % 2 == 0 and 1 or -1)
            skin:beam(function(t)
                return { o = { at, y, high - 0.01 - 0.05 * t }, x = X, y = Y, w = 0.026 * (1 - 0.4 * t),
                    h = 0.022 * (1 - 0.4 * t) }
            end, 0, 1, SLAB, { plates(body, 40, Fitted.Accent) }, { k = 2, cap = true, straight = true })
        end)
    end
end
