-- One wing for a hull, its body swelling out of the middle of it.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, smooth, row, plates = Parts.HEX, Parts.smooth, Parts.row, Parts.plates
local Y, Z = Parts.Y, Parts.Z
local min, max = math.min, math.max

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    -- Along the span, -1 to 1: the chord, how far back its middle lies, how high.
    local function at(s)
        local q = math.abs(s)
        local chord = d.chord * (1 - (1 - d.tip) * q ^ d.fall)
        return chord, d.sweep * q ^ d.curve - d.chord * 0.25, d.rise * q ^ 1.6
    end
    local function thick(s)
        local q = math.abs(s)
        return d.height * (0.16 + 0.84 * (1 - smooth(q / d.hump)) + 0.12 * (1 - q))
    end
    local flap = { row(1, "plate", { tone = main, length = 60, across = 1 }),
        row(0.35, "trench", { depth = 4, pitch = 50 }) }
    body.skin:beam(function(t)
        local s = 2 * t - 1
        local chord, back, up = at(s)
        return { o = { d.span * s, up, back }, x = Z, y = Y, w = chord / 2, h = thick(s) }
    end, 0, 1, HEX, { flap, { row(1, "step", { tone = main, length = 80, height = 4, run = 220 }), row(0.4, "line"),
        row(1, "step", { tone = main, length = 80, height = 4, run = 220 }) }, plates(body, 90),
            plates(body, 90, Fitted.Hull),
        { row(1, "plate", { length = 90 }), row(0.5, "trench", { depth = 6 }), row(1, "plate", { length = 90 }) },
        { row(1, "plate", { length = 60, across = 1 }) } }, { k = 40, cap = true, capTone = Fitted.Hull })
    -- The body along the keel.
    local chord, back = at(0)
    local z0, z1 = back - chord / 2 - d.beak, back + chord / 2
    local function w(z) return d.hump * d.span * 0.5 * (0.14 + 0.86 * smooth((z - z0) / (d.beak + chord * 0.45))) end
    local function h(z) return d.height * 1.12 * (0.2 + 0.8 * smooth((z - z0) / (d.beak + chord * 0.4)))
        * (1 - 0.35 * smooth((z - z1 + 0.3) / 0.3)) end
    ShipParts.fuselage(body, z0, z1, w, h, nil, { k = 20 })
    ShipParts.drives(body, body.engines, 0, z1 + 0.04, w(z1) * 1.05, h(z1) * 0.9, z1)
    if body.canopy then
        ShipParts.canopy(body, function(z) return h(z) * 0.94 end, z0 + d.beak * 0.6 + 0.05, 0.36, d.height * 0.72)
    end
    -- Booms run back from the wing, a fin on each, and drives may hang out on it.
    if d.booms > 0 then
        local x = d.span * d.booms
        local c, b, up = at(d.booms)
        local from, to = b - c * 0.42, max(b + c / 2, z1) + 0.24
        ShipParts.fuselage(body, from, to, function(z) return 0.055 * (1 - 0.45 * smooth((z - from) / (to - from))) end,
            function(z) return d.height * 0.62 * (0.5 + 0.5 * smooth((z - from) / 0.15))
                * (1 - 0.5 * smooth((z - from) / (to - from))) end,
            function() return up end, { x = x, mirror = true, k = 14 })
        ShipParts.fins(body, { x = x, y = up, z = to - 0.13, high = 0.2, root = 0.22, tip = 0.12, sweep = 0.1,
            thick = 0.012, cant = d.cant })
    end
    if d.pods > 0 then
        local c, b, up = at(d.pods)
        ShipParts.engine(body, d.span * d.pods, up - thick(d.pods) * 0.7, b + c * 0.5, d.height * 0.55, 0.36,
            { open = true })
    end
    if d.fins > 0 and d.booms == 0 then
        local s = d.finAt
        local c, b, up = at(s)
        ShipParts.fins(body, { x = d.span * s, y = up, z = b + c * 0.2, high = d.fins, root = min(0.3, c), tip = 0.1,
            sweep = d.fins * 0.8,
            thick = 0.011, cant = d.cant })
    end
    local c, b, up = at(0.5)
    return { top = function(z, u)
        z = math.max(z0 + 0.1, min(z1 - 0.05, z))
        return w(z) * u, h(z), w(z)
    end, wing = { d.span * 0.5, up + thick(0.5) * 0.9, b - c * 0.05 } }
end
