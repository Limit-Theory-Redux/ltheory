-- The cross-sections a hull is lofted from, and the modifiers that reshape a hull along its length
-- (from the prototypes: prism sides and chamfer steps, the bevelled slab of an extrusion, the wedge
-- taper, armour ribs, the flat belly and dorsal ridge, the thickening). Points are {x, y}, anticlockwise
-- seen from +z; `t` is a point's place along the hull, -1 at the nose to 1 at the tail.
-- Design: doc/script/ship-generators.md

---@class HullShapes
---@overload fun(self: HullShapes): HullShapes class internal
---@overload fun(): HullShapes class external
local HullShapes = Class("HullShapes", function() end)

---A circle of `count` points of radius `r` (x) and `r * aspect` (y), turned by `phase`: with few
---points, a prism (3 a triangle, 4 a box, 6 a hexagon).
---@return number[][]
function HullShapes:circle(count, r, aspect, phase)
    local points = {}
    for i = 0, count - 1 do
        local a = (phase or 0) + 2 * math.pi * i / count
        points[#points + 1] = { r * math.cos(a), r * (aspect or 1) * math.sin(a) }
    end
    return points
end

---A slab `halfWidth` by `halfHeight` with its edges rounded by `bevel` (0 square, 1 an ellipse): the
---cross-section of a flat extrusion, as a superellipse of `count` points.
---@return number[][]
function HullShapes:slab(count, halfWidth, halfHeight, bevel)
    local p = 2 + (1 - math.max(0, math.min(1, bevel or 0.4))) * 8
    local points = {}
    for i = 0, count - 1 do
        local a = 2 * math.pi * i / count
        local c, s = math.cos(a), math.sin(a)
        local x = halfWidth * (c >= 0 and 1 or -1) * math.abs(c) ^ (2 / p)
        local y = halfHeight * (s >= 0 and 1 or -1) * math.abs(s) ^ (2 / p)
        points[#points + 1] = { x, y }
    end
    return points
end

---An outline (from `FractalOutline`) scaled to `halfWidth` and `halfHeight`.
---@return number[][]
function HullShapes:outline(points, halfWidth, halfHeight)
    local out = {}
    for i, q in ipairs(points) do out[i] = { q[1] * 2 * halfWidth, q[2] * 2 * halfHeight } end
    return out
end

---A radius rounded to `steps` per unit: the chamfer steps of an industrial hull.
function HullShapes:chamfer(r, steps)
    if not steps or steps <= 0 then return r end
    return math.max(1 / steps, math.floor(r * steps + 0.5) / steps)
end

---The modifier stack, applied to a ring's points at `t`. Each is on when its option is set:
---`wedge` (the nose's share of the tail's width), `ribs` (rib divisions along the length), `dorsal`
---(the height of the top over the bottom, the belly flattened), `thicken` (true), `cut` (degrees: the
---cross-section leans along the length).
---@param points number[][]
---@param t number
---@param z number The ring's z, for the cut
---@param options table
---@return number[][]
function HullShapes:modify(points, t, z, options)
    local wedge = options.wedge and (options.wedge + (1 - options.wedge) * (t + 1) / 2) or 1
    local rib = 1
    if options.ribs then
        rib = (math.floor((t + 1) * options.ribs) % 2 == 0) and 1.08 or 0.94
    end
    local cut = options.cut and math.tan(math.rad(options.cut)) or 0
    for _, p in ipairs(points) do
        local x, y = p[1] * wedge * rib, p[2] * wedge * rib
        if options.dorsal then y = y > 0 and y * options.dorsal or y * 0.65 end
        if options.thicken then
            local f = (1 + math.sqrt(x * x + y * y) * 0.1) ^ 1.2
            x, y = x * f, y * f
        end
        p[1], p[2] = x, y - z * cut
    end
    return points
end

return HullShapes()
