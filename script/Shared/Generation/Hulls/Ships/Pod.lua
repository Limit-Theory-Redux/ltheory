-- A round core with little more than its drives and its arms: work drones and small miners.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, X, Y, smooth, row, plates = Parts.SLAB, Parts.X, Parts.Y, Parts.smooth, Parts.row, Parts.plates
local pi, cos, sin = math.pi, math.cos, math.sin

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local function s(z) return math.max(0.3, 1 - math.abs(z / 0.72) ^ d.blunt) ^ 0.5 end
    local function w(z) return d.width * s(z) end
    local function h(z) return d.height * s(z) end
    ShipParts.fuselage(body, -0.7, 0.7, w, h, nil,
        { k = 20, faces = { plates(body, 50), { row(1, "step", { tone = main, length = 50,
        height = 5, run = 110 }) }, plates(body, 50), { row(1, "plate", { tone = main, length = 50, across = 1 }),
        row(0.6, "trench", { depth = 6, pitch = 40 }), row(1, "plate", { tone = main, length = 50, across = 1 }) },
        plates(body, 50, Fitted.Hull), { row(1, "fins", { pitch = 9 }) }, plates(body, 50, Fitted.Hull) } })
    -- Its eye.
    body.skin:turn({ { d.height * 0.46, 0.08 }, { d.height * 0.5, -0.05 }, { d.height * 0.36, -0.07 },
        { d.height * 0.3, -0.02 }, { 0, -0.05 } },
        { plates(body, 30), { row(1, "plain", { tone = Fitted.Dark }) }, { row(1, "plain", { tone = Fitted.Dark }) },
            { row(1, "plain", { tone = Fitted.Line }) } }, { open = true, solid = true, c = { 0, 0, -0.68 }, k = 24 })
    -- Arms round it, each with what it is for at its end: a drive, or a blade.
    for i = 0, d.arms - 1 do
        local a = (d.arms == 2 and 0 or pi / 4) + i * 2 * pi / d.arms
        local x, y = cos(a) * d.reach, sin(a) * d.reach * 0.8
        if x > 1e-6 then
            for _, q in ipairs({ -1, 1 }) do
                body.skin:beam(function(t)
                    local e = 0.4 + 0.6 * t
                    return { o = { q * x * e, y * e, 0.1 + d.armSweep * t }, x = Parts.Z, y = Y, w = 0.13 - 0.05 * t,
                        h = 0.045 - 0.015 * t }
                end, 0, 1, SLAB, { plates(body, 40), { row(1, "plate", { tone = main, length = 30, across = 1 }) } },
                    { k = 4, cap = true })
            end
            if d.podded then ShipParts.engine(body, x, y, 0.32 + d.armSweep, d.podR, 0.42, { open = true })
            else
                ShipParts.fins(body, { x = x, y = y - d.blade / 2, z = 0.1 + d.armSweep, high = d.blade, root = 0.42,
                    tip = 0.2, sweep = 0.12,
                    thick = 0.022, cant = 0 })
            end
        end
    end
    ShipParts.drives(body, body.engines, 0, 0.77, w(0.68) * 0.95, h(0.68) * 0.95, 0.68)
    if body.canopy then ShipParts.canopy(body, function(z) return h(z) * 0.92 end, -0.52, 0.42, d.width * 0.4) end
    return { top = function(z, u)
        z = math.max(-0.5, math.min(0.5, z))
        return w(z) * u, h(z), w(z)
    end }
end
