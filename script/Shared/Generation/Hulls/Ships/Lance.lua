-- A long wedge of a hull under terraced decks, its drives in one broad stern: the line of battle.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, X, Y, smooth, row, plates = Parts.SLAB, Parts.X, Parts.Y, Parts.smooth, Parts.row, Parts.plates
local max, min = math.max, math.min

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local function part(z) return min(1, max(0, (z + 1) / 1.86)) end
    -- From a narrow bow to its full beam at `full`, then steady, drawn in a little at the stern.
    local function w(z)
        local t = part(z)
        return d.width * (d.bow + (1 - d.bow) * smooth(min(1,
            t / d.full)) ^ d.flare) * (1 - 0.16 * smooth((t - 0.9) / 0.1))
    end
    local function h(z) return d.height * (0.35 + 0.65 * smooth(min(1, part(z) / d.full))) end
    ShipParts.fuselage(body, -1, 0.86, w, h, nil, { k = 34, faces = { plates(body, 130),
        { row(1, "step", { tone = main, length = 110, height = 7, run = 340 }),
            row(0.6, "trench", { depth = 9, pitch = 90 }),
            row(1, "step", { tone = main, length = 110, height = 7, run = 340 }) }, plates(body, 130),
        { row(1, "plate", { tone = main, length = 110, across = 1 }), ShipParts.decks(body, 0.9, 2),
            row(1, "trench", { depth = 10, pitch = 70 }), ShipParts.decks(body, 0.6, 1),
            row(1, "plate", { tone = main, length = 110, across = 1 }) }, plates(body, 130, Fitted.Hull),
        { row(1, "plate", { length = 110 }), row(0.7, "trench", { depth = 10 }), row(1, "plate", { length = 110 }) },
        plates(body, 130, Fitted.Hull), { row(1, "plate", { tone = main, length = 110, across = 1 }),
            ShipParts.decks(body, 0.9, 2),
            row(1, "trench", { depth = 10, pitch = 70 }), ShipParts.decks(body, 0.6, 1),
            row(1, "plate", { tone = main, length = 110, across = 1 }) } } })
    -- Its decks, each shorter and narrower than the one below.
    local base, from = 0, d.decksFrom
    local roof = 0
    for i = 1, d.decks do
        local s, a, b = d.deckIn ^ i, from, 0.8 - 0.06 * i
        local high, under = d.height * d.deckHigh * 0.85 ^ (i - 1), base
        body.skin:beam(function(t)
            local z = a + (b - a) * t
            local e = 0.35 + 0.65 * smooth(t / 0.3)
            return { o = { 0, h(z) * 0.94 + under + high * 0.5 * e, z }, x = X, y = Y, w = w(z) * s * (0.5 + 0.5 * e),
                h = high * 0.55 * e }
        end, 0, 1, SLAB, { plates(body, 90), { row(1, "plate", { tone = main, length = 100, across = 2 }),
            row(0.4, "trench", { depth = 6 }), row(1, "plate", { tone = main, length = 100, across = 2 }) },
                plates(body, 90),
            { row(1, "plate", { tone = main, length = 90, across = 1 }), ShipParts.decks(body, 1, 2) } },
                { k = 16, cap = true })
        base, from, roof = base + high * 0.95, from + d.deckStep, i
    end
    local at = d.bridgeAt
    ShipParts.bridge(body, h(at) * 0.94 + base, at, d.height * d.bridgeHigh, w(at) * d.deckIn ^ max(roof, 1) * 0.55,
        0.075, d.lean)
    -- The bow, forked round a gun or a dock where it is open.
    if d.fork > 0 then
        for _, s in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                return { o = { s * w(-1) * 0.8, 0, -0.98 - d.fork * t }, x = X, y = Y, w = w(-1) * 0.34 * (1 - 0.5 * t),
                    h = h(-1) * 0.7 * (1 - 0.5 * t) }
            end, 0, 1, SLAB, { plates(body, 70), { row(1, "plate", { tone = main, length = 60, across = 1 }) } },
                { k = 6, cap = true })
        end
    end
    -- What it hauls: a row of holds down each flank, where a warship has its sponsons.
    if body.cargo then
        local r = d.height * 0.95
        ShipParts.holds(body, body.cargo.hold, body.cargo.rows, -0.35, 0.78, r,
            function(z) return w(z) + r * 0.84, -h(z) * 0.1 end, function(z) return w(z) * 0.6, -h(z) * 0.1 end)
    -- Sponsons amidships, their own armour and drives.
    elseif d.sponson > 0 then
        local long = 0.42
        ShipParts.fuselage(body, d.sponsonAt - long, d.sponsonAt + long, function(z)
            return d.width * d.sponson * (0.35 + 0.65 * smooth((z - d.sponsonAt + long) / 0.4))
        end, function(z) return d.height * 0.6 * (0.4 + 0.6 * smooth((z - d.sponsonAt + long) / 0.4)) end, nil,
            { x = d.width * (1 + d.sponson * 0.75), mirror = true, k = 16 })
        ShipParts.engine(body, d.width * (1 + d.sponson * 0.75), 0, d.sponsonAt + long + 0.05,
            d.width * d.sponson * 0.72, 0)
    end
    if d.keel > 0 then
        ShipParts.fins(body, { x = 0, y = -h(0.3) * 0.7, z = 0.25, high = -d.keel, root = 0.5, tip = 0.22,
            sweep = 0.12, thick = 0.02 })
    end
    ShipParts.drives(body, body.engines, 0, 0.92, w(0.86) * 0.92, h(0.86) * 0.92, 0.86)
    return { top = function(z, u) return w(z) * u, h(z), w(z) end }
end
