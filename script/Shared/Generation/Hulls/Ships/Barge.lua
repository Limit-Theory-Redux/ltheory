-- A cab, a spine and its cargo held along it, the drives behind a shield.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, X, Y, smooth, row, plates = Parts.SLAB, Parts.X, Parts.Y, Parts.smooth, Parts.row, Parts.plates
local pi, cos, sin, max = math.pi, math.cos, math.sin, math.max

---How a cab is shaped, by its rule `head`: its half width and height (shares of its full ones) `t` of the way from its
---front to its back, how much of its length it stands back between two prongs, and
---whether its front is broad enough to show a face (`ShipParts.brow`).
---@type table<string, {wide: function, high: function, back: number, brow: boolean|nil}>
local HEADS = {
    -- Drawn to a snout.
    snout = { wide = function(t) return 0.34 + 0.66 * smooth(t / 0.75) end,
        high = function(t) return 0.3 + 0.7 * smooth(t / 0.65) end, back = 0 },
    -- A wall, its edges eased.
    blunt = { wide = function(t) return 0.84 + 0.16 * smooth(t / 0.2) end,
        high = function(t) return 0.78 + 0.22 * smooth(t / 0.25) end, back = 0, brow = true },
    -- Broad and low across the bow, a neck behind.
    hammer = { wide = function(t) return (1.25 + 0.2 * smooth(t / 0.15)) * (1 - 0.62 * smooth((t - 0.3) / 0.3)) end,
        high = function(t) return 0.42 + 0.4 * smooth((t - 0.35) / 0.4) end, back = 0, brow = true },
    -- A wedge, broad at once and deep only at its back.
    wedge = { wide = function(t) return 0.72 + 0.4 * smooth(t / 0.9) end,
        high = function(t) return 0.16 + 0.84 * t end, back = 0 },
    fork = { wide = function(t) return 0.4 + 0.35 * smooth(t / 0.6) end,
        high = function(t) return 0.4 + 0.5 * smooth(t / 0.6) end, back = 0.42 },
}
-- A hold's half size by the hull's half width, and where the first stands, by how many stand around the spine.
local HOLD = { 0.8, 0.58, 0.5, 0.44, 0.44, 0.38 }
local START = { -pi / 2, 0, pi / 2, 3 * pi / 4, pi / 2, 2 * pi / 3 }

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local R = d.width
    local a, b = -1 + d.cab, 0.62
    -- The spine, its machinery open between the holds.
    ShipParts.fuselage(body, a - 0.06, b + 0.05, function() return R * 0.3 end, function() return R * 0.26 end, nil,
        { k = 10,
        faces = { plates(body, 70, Fitted.Hull), { row(1, "trench", { depth = 6, pitch = 60 }) } } })
    -- The cab.
    local head = HEADS[d.head]
    local front = -1 + d.cab * head.back
    local function cw(z) return R * d.cabWide * head.wide(max(0, (z - front) / (a - front))) end
    local function ch(z) return R * d.cabHigh * head.high(max(0, (z - front) / (a - front))) end
    ShipParts.fuselage(body, front, a, cw, ch, nil, { k = 16 })
    if head.brow then ShipParts.brow(body, 0, 0, front, cw(front), ch(front)) end
    -- A forked one's prongs, its cab back between them.
    if head.back > 0 then
        ShipParts.fuselage(body, -1, a - 0.03, function(z) return R * 0.24 * (0.6 + 0.4 * smooth((z + 1) / 0.12)) end,
            function(z) return R * d.cabHigh * (0.45 + 0.35 * smooth((z + 1) / 0.2)) end, nil,
            { x = R * d.cabWide * 0.92, mirror = true, k = 14 })
        ShipParts.brow(body, R * d.cabWide * 0.92, 0, -1, R * 0.144, R * d.cabHigh * 0.45)
    end
    if body.canopy then ShipParts.canopy(body, function(z) return ch(z) * 0.9 end, -0.95, d.cab * 0.5,
        R * d.cabWide * 0.45)
    elseif d.bridge == "aft" then ShipParts.bridge(body, R * 0.55, 0.74, R * 0.85, R * 0.5, 0.06, 0)
    else ShipParts.bridge(body, ch(a) * 0.95, a - 0.09, R * 0.42, R * d.cabWide * 0.5, 0.055, 0.2) end
    -- Holds: rows along the spine, `around` it, each a box, a drum or a tank.
    local long = (b - a) / d.rows
    local r = R * (HOLD[d.around] or 0.44)
    local off = R * 0.3 + r * (d.around == 6 and 1.1 or 0.86)
    local kind = body.cargo and body.cargo.hold or d.hold
    for i = 0, d.rows - 1 do
        local z = a + long * (i + 0.5)
        if not (d.gap and i == math.floor(d.rows / 2)) then
            for k = 0, d.around - 1 do
                local t = START[d.around] + k * 2 * pi / d.around
                local x, y = cos(t) * off, sin(t) * off
                if x > -1e-6 then
                    x = x < 1e-6 and 0 or x
                    ShipParts.hold(body, kind, x, y, z, long * 0.94, r)
                end
            end
        end
        -- A frame round them at each joint.
        if d.frames and i > 0 and d.around > 1 then
            local zf = a + long * i
            local n = 8
            for k = 0, n - 1 do
                local t0, t1 = (k + 0.5) * 2 * pi / n, (k + 1.5) * 2 * pi / n
                local q = (off + r * (d.around == 2 and 1.05 or 0.98))
                body.skin:bar({ cos(t0) * q, sin(t0) * q * d.squash, zf }, { cos(t1) * q, sin(t1) * q * d.squash, zf },
                    0.011, 0.016)
            end
        end
    end
    -- The drive block.
    ShipParts.fuselage(body, b, 0.88, function(z) return R * 0.86 * (1 - 0.2 * smooth((z - b) / 0.26)) end, function(z)
        return R * 0.62 * (1 - 0.2 * smooth((z - b) / 0.26))
    end, nil, { k = 8 })
    -- Two of its drives may stand off its flanks, each in a cowling on a stub.
    local off2 = d.outboard and body.engines > 2
    ShipParts.drives(body, body.engines - (off2 and 2 or 0), 0, 0.95, R * 0.72, R * 0.5, 0.86)
    if off2 then
        body.skin:beam(function(t)
            return { o = { R * 1.25 * (2 * t - 1), 0, 0.72 }, x = Parts.Z, y = Y, w = 0.09, h = R * 0.13 }
        end, 0, 1, SLAB, { plates(body, 60) }, { k = 6 })
        ShipParts.engine(body, R * 1.25, 0, 0.93, R * 0.34, 0.4)
    end
    if d.wings > 0 and not off2 then
        ShipParts.wings(body, { x = R * 0.7, y = 0, z = 0.72, span = d.wings, root = 0.26, tip = 0.16, sweep = 0.06,
            rise = d.wings * d.wingRise,
            thick = 0.014 })
    end
    return { top = function(z, u)
        if z < a then
            z = max(z, front)
            return cw(z) * u, ch(z), cw(z)
        end
        z = math.min(z, 0.8)
        return R * 0.5 * u, z > b and R * 0.55 or R * 0.26, R * 0.5
    end }
end
