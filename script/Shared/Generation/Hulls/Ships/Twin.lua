-- Two long hulls joined by one wing, a cabin between or before them.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local smooth, row, plates = Parts.smooth, Parts.row, Parts.plates
local max, min = math.max, math.min

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    -- Its hulls hang under the wing or stand over it by `hang` of their height.
    local y0 = d.hang * d.height
    local function taper(z)
        return (d.snout + (1 - d.snout) * smooth(min(1, (z - d.fore) / d.nose))) * (1 - 0.25 * smooth((z - 0.5) / 0.4))
    end
    local function w(z) return d.width * taper(z) end
    local function h(z) return d.height * taper(z) end
    ShipParts.fuselage(body, d.fore, 0.86, w, h, function() return y0 end,
        { x = d.apart, mirror = true, k = 24 })
    if d.snout > 0.3 then ShipParts.brow(body, d.apart, y0, d.fore, w(d.fore), h(d.fore)) end
    ShipParts.engine(body, d.apart, y0, 0.93, min(d.width, d.height) * 0.86, 0)
    -- The wing between them, and beyond where it reaches on.
    body.skin:beam(function(t)
        return { o = { d.apart * (2 * t - 1), 0, d.joinAt + d.bow * (1 - (2 * t - 1) ^ 2) }, x = Parts.Z, y = Parts.Y,
            w = d.join,
            h = d.height * 0.34 }
    end, 0, 1, Parts.SLAB, { plates(body, 70), { row(1, "step", { tone = main, length = 80, height = 5, run = 200 }),
        row(0.6, "trench", { depth = 6 }), row(1, "step", { tone = main, length = 80, height = 5, run = 200 }) },
            plates(body, 70),
        { row(1, "plate", { length = 70 }) } }, { k = 14 })
    local top
    if d.span > 0 then
        top = ShipParts.wings(body, { x = d.apart + d.width * 0.6, y = 0, z = d.joinAt + 0.1, span = d.span,
            root = d.join * 1.7,
            tip = d.join * 0.5, sweep = d.span * d.sweep, rise = d.rise * d.span, thick = d.height * 0.24 })
    end
    -- The cabin: on the keel, forward of the wing or over it.
    local a, b = d.cabinAt - d.cabin, max(d.cabinAt + d.cabin, d.joinAt + d.bow)
    local function cw(z)
        local bow, stern = smooth((z - a) / (d.cabin * 1.1)), smooth((z - b + 0.2) / 0.2)
        return d.width * 0.95 * (0.25 + 0.75 * bow) * (1 - 0.4 * stern)
    end
    local function ch(z) return cw(z) * 0.72 end
    ShipParts.fuselage(body, a, b, cw, ch, nil, { k = 18 })
    if body.engines > 2 then ShipParts.engine(body, 0, 0, b + 0.05, cw(b) * 0.8, 0) end
    if body.canopy then
        ShipParts.canopy(body, function(z) return ch(z) * 0.92 end, a + d.cabin * 0.25, d.cabin * 1.0, d.width * 0.5)
    end
    -- What it hauls: holds between the hulls, over the wing and under it, aft of the cabin.
    if body.cargo then
        local r = min(d.apart - d.width * 0.95, 0.15)
        local z0, off = d.cabinAt + d.cabin * 0.1, d.width * 0.68 + r * 0.66
        for _, s in ipairs({ -1, 1 }) do
            ShipParts.holds(body, body.cargo.hold, body.cargo.rows, z0, 0.8, r,
                function() return 0, s * off end, function() return 0, 0 end)
        end
        body.skin:bar({ 0, 0, z0 }, { 0, 0, 0.8 }, 0.045, 0.045, Fitted.Dark)
    end
    if d.fins > 0 then
        ShipParts.fins(body, { x = d.apart, y = y0 + h(0.6) * 0.6, z = 0.6, high = d.fins, root = 0.28, tip = 0.12,
            sweep = d.fins * 0.8,
            thick = 0.012, cant = d.cant })
    end
    -- A tail plane from hull to hull.
    if d.tail then
        body.skin:beam(function(t)
            return { o = { d.apart * (2 * t - 1), y0 + h(0.72) * 0.35, 0.72 }, x = Parts.Z, y = Parts.Y, w = 0.085,
                h = d.height * 0.13 }
        end, 0, 1, Parts.HEX, { plates(body, 70) }, { k = 10 })
    end
    return { top = function(z, u)
        z = max(d.fore + 0.05, min(0.8, z))
        return d.apart + w(z) * (u - 0.5) * 0.5, y0 + h(z), w(z)
    end, wing = top }
end
