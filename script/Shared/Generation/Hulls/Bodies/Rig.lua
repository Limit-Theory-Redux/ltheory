-- A rig: one broad deck, blunt at both ends, its work in blocks on both faces, a command tower that stands through one
-- end of it, piers off its edges.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local BLOCK, SLAB, BOX, X, Y, Z, row, plates = Parts.BLOCK, Parts.SLAB, Parts.BOX, Parts.X, Parts.Y, Parts.Z,
    Parts.row, Parts.plates
local dock, mounts, max = Parts.dock, Parts.mounts, math.max

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local W, L, T = d.wide, d.wide * d.long, d.thick
    local bay = body.bays[1] or { kind = "trench", depth = 16, pitch = 60 }
    local second = body.bays[2] or { kind = "ribs", pitch = 34, depth = 9 }
    local armour = { row(1, "step", { tone = main, length = 110, height = 8, run = 330 }) }
    -- The deck: a broad slab, a narrower one on either face of it.
    local rim = bay.kind == "doors" and Parts.side(body, 1) or { row(1, "windows", { across = 2 }),
        row(0.7, bay.kind, bay), row(1, "plate", { length = 80 }) }
    local top = { row(1, "plate", { tone = main, length = 80 }), row(0.35, "trench", { depth = 14, pitch = 70 }),
        row(1.4, "plate", { length = 70 }), row(0.35, "trench", { depth = 14, pitch = 70 }),
        row(1, "plate", { tone = main, length = 80 }) }
    local function deck(y0, y1, w, z, h)
        skin:beam(function(t)
            local e = 1 - d.chamfer * max(0, math.abs(2 * t - 1) - 0.72) / 0.28
            return { o = { 0, y0 + (y1 - y0) * t, z }, x = X, y = Z, w = w * e, h = h }
        end, 0, 1, BLOCK, { plates(body, 90), top, plates(body, 90), rim, plates(body, 90, Fitted.Hull),
            { row(1, "plate", { length = 90 }), row(0.6, second.kind, second), row(1, "plate", { length = 90 }) },
            plates(body, 90, Fitted.Hull), rim }, { k = 30, cap = true })
    end
    deck(-L, L, W, 0, T)
    for _, q in ipairs({ -1, 1 }) do deck(-L * 0.76, L * 0.76, W * 0.72, q * T * 1.5, T) end
    -- Blocks of works on both faces, the tall ones on opposite sides: nothing in orbit has a ground side. A street
    -- between them down its middle.
    local n = d.blocks
    for i = 0, n - 1 do
        for k = 0, 3 do
            local q, face = k % 2 == 0 and -1 or 1, k < 2 and 1 or -1
            local y = -L * 0.72 + 1.44 * L * (i + 0.5) / n
            local far = math.abs(2 * (i + 0.5) / n - 1)
            local high = d.high * (0.35 + 0.65 * (1 - far * far)) * (q * face == d.side and 1 or 0.4)
            local w, h = W * 0.27, 0.6 * L / n
            skin:beam(function(t)
                local s = t < 0.62 and 1 or 0.78
                return { o = { q * W * 0.46, y, face * (T * 1.6 + high * t) }, x = X, y = Y, w = w * s, h = h * s }
            end, 0, 1, i % 2 == 0 and SLAB or BLOCK,
                { plates(body, 70), { row(1, "plate", { tone = main, length = 60 }),
                row(0.6, bay.kind, bay) }, plates(body, 70), { row(1, "windows", { across = 3 }), row(0.4, "ribs",
                    { pitch = 22 }), row(1, "windows", { across = 3 }) } }, { k = 14, cap = true })
        end
    end
    -- A crane on the tallest block of each face, slewing over its side of the deck.
    local mid = math.floor(n / 2)
    local far = math.abs(2 * (mid + 0.5) / n - 1)
    for _, face in ipairs({ 1, -1 }) do
        local top = T * 1.6 + d.high * (0.35 + 0.65 * (1 - far * far))
        local q = d.side * face
        Movers.crane(body, { q * W * 0.46, -L * 0.72 + 1.44 * L * (mid + 0.5) / n, face * top }, { 0, 0, face },
            { q, 0, 0 }, 0.045, face)
    end
    -- Its command tower through one end of the deck, across it both ways: a prow there would make a ship of it.
    local foot, up, down = T * 0.6, T * 1.6 + d.tower, -T * 1.6 - d.tower * d.under
    for _, z in ipairs({ up, down }) do
        Parts.tower(body, 0, L * 0.88, z > 0 and foot or -foot, z, W * 0.17, 0.055, 0.6, SLAB)
    end
    skin:needle({ 0, L * 0.88, up - 0.01 }, { 0, L * 0.88, up + 0.22 }, 0.004)
    Movers.sensor(body, { 0, L * 0.88, down + 0.005 }, { 0, 0, -1 }, 0.045)
    for i = 1, body.move.dishes do
        local q = i % 2 * 2 - 1
        Movers.dish(body, { q * W * 0.12, -L * 0.8 + 0.09 * i, -T * 1.4 }, { 0, 0, -1 }, { 0, -1, 0 }, q)
    end
    -- Piers off its edges, docks at them; radiators off its ends.
    for _, q in ipairs({ -1, 1 }) do
        for i = 0, d.piers - 1 do
            local y = d.piers == 1 and 0 or -L * 0.55 + 1.1 * L * i / (d.piers - 1)
            local out = W + d.pier * ((i + (q > 0 and 1 or 0)) % 2 == 0 and 1 or 0.6)
            skin:beam(function(t) return { o = { q * (W * 0.9 + (out - W * 0.9) * t), y, 0 }, x = Y, y = Z,
                w = 0.036 * (1 - 0.25 * t), h = T * 0.5 } end, 0, 1, BLOCK, { plates(body, 60), armour,
                plates(body, 60), { row(1, "windows", { across = 1 }) } }, { k = 8, cap = true })
            dock(body, { q * (out + 0.006), y, 0 }, { q, 0, 0 }, 0.036, T * 0.4)
            dock(body, { q * (out - 0.05), y + 0.044, 0 }, { 0, 1, 0 }, 0.036, T * 0.4)
        end
        dock(body, { q * W * 0.55, L + 0.004, 0 }, { 0, 1, 0 }, 0.04, T * 0.5)
    end
    -- Radiators out of the street, both ways.
    for i = 0, d.wings - 1 do
        local y = d.wings == 1 and 0 or (i == 0 and -1 or 1) * L * 0.36
        for _, q in ipairs({ -1, 1 }) do
            skin:bar({ 0, y, 0 }, { 0, y, q * (T * 3 + d.high) }, 0.016, nil, Fitted.Dark)
            skin:beam(function(t) return { o = { 0, y, q * (T * 2.8 + d.span * t) }, x = Y, y = X, w = L * 0.2,
                h = 0.007 } end, 0, 1, BOX, { { row(0.08, "plain"), row(1, "fins", { pitch = 18, height = 2 }),
                    row(0.1, "plain"), row(1, "fins", { pitch = 18, height = 2 }), row(0.08, "plain") },
                    { row(1, "plain") } }, { k = 8, cap = true, straight = true })
        end
    end
    body.plantAt = { o = { 0, -L + 0.02, 0 }, d = { 0, -1, 0 } }
    for _, at in ipairs({ { "line", 0.93, 1 }, { "pdUp", -0.88, 1 }, { "heavyTop", -0.94, 1 }, { "pdDown", 0.86, -1 },
        { "heavyBottom", -0.84, -1 } }) do
        mounts(body, at[1], { W * (at[1]:find("heavy") and 0.2 or 0.44), L * at[2], at[3] * T * 0.7 }, { 0, 0, at[3] },
            T * 0.3 + 0.02)
    end
end
