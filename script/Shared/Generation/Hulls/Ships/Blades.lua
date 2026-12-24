-- Long blades set round one axis, a drive at the root of each.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, X, Y, smooth, row, plates = Parts.HEX, Parts.X, Parts.Y, Parts.smooth, Parts.row, Parts.plates
local cos, sin, max = math.cos, math.sin, math.max

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local function s(z)
        return z < d.waist and max(0.04,
            smooth((z + 1) / (d.waist + 1)) ^ 0.8) or 1 - 0.55 * smooth((z - d.waist) / (0.9 - d.waist))
    end
    local function w(z) return d.width * s(z) end
    local function h(z) return d.height * s(z) end
    ShipParts.fuselage(body, -1, 0.82, w, h, nil,
        { section = HEX, k = 26, faces = { { row(1, "step", { tone = main, length = 120,
        height = 5, run = 420, inset = 0.2 }) }, { row(1, "plate", { tone = main, length = 120, across = 1 }),
            row(0.3, "line"),
        row(1, "plate", { tone = main, length = 120, across = 1 }) },
            { row(1, "step", { tone = main, length = 120, height = 5, run = 420,
            inset = 0.2 }) }, { row(1, "plate", { tone = main, length = 110, across = 1 }),
                ShipParts.decks(body, 0.6) },
        { row(1, "plate", { length = 110 }), row(0.4, "trench", { depth = 6 }) },
            { row(1, "plate", { tone = main, length = 110,
            across = 1 }), ShipParts.decks(body, 0.6) } } })
    local top
    for i, deg in ipairs(d.angles) do
        local a = math.rad(deg)
        local k = i == 1 and 1 or d.lesser
        local at = { x = d.width * 0.55 * cos(a), y = d.height * 0.6 * sin(a), z = d.bladeAt + 0.08 * (i - 1),
            span = d.span * k,
            root = d.root, tip = d.root * d.tip, sweep = d.sweep * d.span * k, rise = 0, from = a,
                thick = d.height * 0.26, curve = d.curve }
        local on = ShipParts.wings(body, at)
        if i == 1 then top = on end
        if d.spikes > 0 then
            -- A spike along each blade's tip.
            local x, y, z = at.x + at.span * cos(a), at.y + at.span * sin(a), at.z + at.sweep
            for _, q in ipairs({ -1, 1 }) do
                body.skin:beam(function(t)
                    local e = max(0.05, sin(math.pi * (0.04 + 0.9 * t)))
                    return { o = { q * x, y, z + d.spikes * (t - 0.62) }, x = X, y = Y, w = 0.022 * e, h = 0.022 * e }
                end, 0, 1, HEX, { plates(body, 70) }, { k = 10, cap = true })
            end
        end
    end
    ShipParts.drives(body, body.engines, 0, 0.88, w(0.82) * 1.05, h(0.82) * 1.05, 0.82)
    if body.canopy then ShipParts.canopy(body, function(z) return h(z) * 0.94 end, -0.5, 0.42, d.width * 0.36) end
    return { top = function(z, u) return w(z) * u, h(z), w(z) end,
        wing = top and top[2] < d.height * 1.6 and top or nil }
end
