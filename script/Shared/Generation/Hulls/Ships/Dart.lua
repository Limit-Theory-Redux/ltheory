-- A slender fuselage between swept wings, its nose long: fighters, and longer ships of their line.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, smooth, row, plates = Parts.SLAB, Parts.smooth, Parts.row, Parts.plates
local X, Y = Parts.X, Parts.Y
local max, min = math.max, math.min

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    -- The nose draws out over `nose` of the length; the tail narrows a little to its drives.
    local function taper(z)
        local fore = min(1, (z + 1) / (2 * d.nose))
        return (0.1 + 0.9 * smooth(fore) ^ 0.75) * (1 - 0.3 * smooth((z - 0.45) / 0.5))
    end
    local function w(z) return d.width * taper(z) end
    local function h(z) return d.height * taper(z) ^ 0.85 end
    local function lift(z) return -d.droop * max(0, -z) ^ 2 + d.arch * (1 - z * z) end
    ShipParts.fuselage(body, -1, d.tail, w, h, lift, { k = 28 })
    -- A strake down each side, from the nose out into the wings' roots.
    local x = d.width * 0.7
    if d.strake > 0 then
        for _, s in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                local z = -0.62 + (d.wingAt + 0.62 + d.root * 0.45) * t
                return { o = { s * w(z) * 0.8, lift(z), z }, x = X, y = Y, w = 0.012 + d.strake * smooth(t) ^ 1.4,
                    h = 0.008 + d.height * 0.28 * smooth(t) }
            end, 0, 1, SLAB, { plates(body, 80) }, { k = 14, cap = true })
        end
    end
    local wing = { x = x, y = lift(d.wingAt) + d.height * d.wingY, z = d.wingAt, span = d.span, root = d.root,
        tip = d.root * d.tip,
        sweep = d.sweep * d.span, rise = d.rise * d.span, thick = d.height * 0.3, curve = d.curve }
    local top = ShipParts.wings(body, wing)
    if d.winglets > 0 then ShipParts.winglets(body, wing, d.winglets) end
    if d.canards > 0 then
        ShipParts.wings(body, { x = w(-0.5) * 0.7, y = lift(-0.5), z = -0.5, span = d.canards, root = 0.17, tip = 0.07,
            sweep = d.canards * 0.6, rise = 0.01, thick = d.height * 0.1 })
    end
    if d.fins > 0 then
        ShipParts.fins(body, { x = d.fins == 1 and 0 or d.width * 0.62, y = lift(0.6) + h(0.6) * 0.6, z = 0.55,
            high = d.finHigh,
            root = 0.3, tip = 0.12, sweep = d.finHigh * 0.9, thick = 0.012, cant = d.fins == 1 and 0 or d.cant })
    end
    -- Intakes on its cheeks, their ducts running back to the drives.
    if d.intakes then
        for _, s in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                local z = -0.24 + 0.9 * t
                local e = 1 - 0.55 * smooth((t - 0.5) / 0.5)
                return { o = { s * (d.width * 0.98), lift(z) - d.height * 0.15, z }, x = X, y = Y,
                    w = d.width * 0.42 * e,
                    h = d.height * 0.72 * e }
            end, 0, 1, Parts.BLOCK, { { row(1, "plate", { tone = main, length = 70, across = 1 }) } },
                { k = 10, cap = true,
                capTone = Fitted.Void })
        end
    end
    if d.pods > 0 then
        ShipParts.engine(body, d.width * 0.7 + d.span * d.pods, wing.y + d.rise * d.span * d.pods,
            d.wingAt + d.sweep * d.span * d.pods
            + d.root * 0.55, d.width * 0.34, 0.34, { open = true })
    end
    ShipParts.drives(body, body.engines, lift(d.tail), d.tail + 0.035, w(d.tail) * 0.92, h(d.tail) * 0.95, d.tail)
    if body.canopy then
        ShipParts.canopy(body, function(z) return lift(z) + h(z) * 0.94 end, -0.6, 0.42, d.width * 0.42)
    end
    return { top = function(z, u) return w(z) * u, lift(z) + h(z), w(z) end, wing = top }
end
