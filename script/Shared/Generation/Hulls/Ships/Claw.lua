-- A deep hull with arms reaching forward round what it takes hold of: a rock, a salvo, a prey.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, HEX, smooth, row, plates = Parts.SLAB, Parts.HEX, Parts.smooth, Parts.row, Parts.plates
local pi, cos, sin, min = math.pi, math.cos, math.sin, math.min

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local z0, z1 = d.jaw - 1, 0.84
    local function swell(z)
        local t = (z - z0) / (z1 - z0)
        return (0.62 + 0.38 * sin(pi * min(1, 0.15 + t * 0.7))) * (1 - 0.42 * smooth((t - 0.6) / 0.4))
    end
    local function w(z) return d.width * swell(z) end
    local function h(z) return d.height * swell(z) end
    local function lift(z) return d.arch * (1 - z * z) end
    ShipParts.fuselage(body, z0, z1, w, h, lift, { k = 24 })
    -- What it works with, in the root of its arms: a lit maw.
    body.skin:turn({ { d.height * 0.5, 0.02 }, { d.height * 0.72, 0.02 }, { d.height * 0.8, -0.05 },
        { d.height * 0.55, -0.075 },
        { d.height * 0.4, 0 }, { 0, 0.01 } }, { plates(body, 40), plates(body, 40), { row(1, "fins", { pitch = 9 }) },
        { row(1, "plain", { tone = Fitted.Dark }) }, { row(1, "plain", { tone = Fitted.Accent }) } },
        { open = true, solid = true, c = { 0, lift(z0), z0 }, k = 32 })
    -- The arms: out, forward and in again.
    for i = 0, d.arms - 1 do
        local a = d.arms == 2 and i * pi or pi / 2 + (d.arms == 3 and 0 or pi / 4) + i * 2 * pi / d.arms
        local c, s = cos(a), sin(a)
        local rx, ry = d.width * 0.9, d.height * 0.95
        body.skin:beam(function(t)
            local q = 0.72 + d.spread * sin(pi * min(1, t * 0.95)) * (1 - 0.35 * t) - 0.28 * t ^ 2
            return { o = { c * rx * q, lift(z0) + s * ry * q, z0 + 0.42 - (d.jaw + 0.4) * t }, x = { -s, c, 0 },
                y = { c, s, 0 },
                w = d.armWide * (1 - 0.72 * smooth(t)), h = d.armWide * 0.62 * (1 - 0.65 * smooth(t)) }
        end, 0, 1, d.arms == 2 and SLAB or HEX,
            { plates(body, 60), { row(1, "step", { tone = main, length = 60, height = 4,
            run = 150 }) }, plates(body, 60), plates(body, 60, Fitted.Hull),
                { row(1, "trench", { depth = 4, pitch = 40 }) },
            plates(body, 60, Fitted.Hull) }, { k = 18, cap = true, capTone = Fitted.Accent })
    end
    local top
    if d.span > 0 then
        top = ShipParts.wings(body, { x = d.width * 0.75, y = lift(0.3), z = 0.3, span = d.span, root = 0.42,
            tip = 0.16,
            sweep = d.span * d.sweep, rise = d.rise * d.span, thick = d.height * 0.2, curve = 1.6 })
    end
    if d.fins > 0 then
        ShipParts.fins(body, { x = 0, y = lift(0.5) + h(0.5) * 0.7, z = 0.45, high = d.fins, root = 0.34, tip = 0.12,
            sweep = d.fins,
            thick = 0.014 })
    end
    ShipParts.drives(body, body.engines, lift(z1), z1 + 0.05, w(z1) * 0.95, h(z1) * 0.95, z1)
    if body.canopy then
        ShipParts.canopy(body, function(z) return lift(z) + h(z) * 0.94 end, z0 + 0.12, 0.4, d.width * 0.42)
    end
    return { top = function(z, u)
        z = math.max(z, z0 + 0.1)
        return w(z) * u, lift(z) + h(z), w(z)
    end, wing = top, fore = z0 + 0.1 }
end
