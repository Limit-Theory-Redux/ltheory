local Colors = require("Shared.Generation.Emblems.EmblemColors")
local Parts = require("Shared.Generation.Emblems.EmblemParts")
local Recipes = require("Shared.Generation.Emblems.EmblemRecipe")
local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local disc, ring, box, poly = Shapes.disc, Shapes.ring, Shapes.box, Shapes.poly
local union, both, cut, grow, move = Shapes.union, Shapes.both, Shapes.cut, Shapes.grow, Shapes.move
local around, mirror = Shapes.around, Shapes.mirror
local sin, cos, abs, min, max, sqrt, pi = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt, math.pi
local TAU = Shapes.TAU

-- Design: doc/script/emblems.md

---An emblem's recipe as shapes in colours, one over the other (`EmblemRaster` makes pixels of them).
---@class EmblemLayers
local Layers = {}

---@class EmblemLayer
---@field shape EmblemShape
---@field color number[] linear
---@field other number[]|nil its colour on the other side of `by`
---@field by EmblemShape|nil
---@field alpha number|nil 0: it takes away what is under it

-- Up to so many pixels an emblem is drawn simpler: its lines heavier; and up to so many only its field and sign.
Layers.SMALL, Layers.TINY = 40, 20

---@return EmblemShape shape, number middle the height its sign stands at, number size how large it is
local function outline(o)
    if o.form == "spear" then
        local w = o.width
        return poly({ { 0, 1 }, { w, o.shoulder }, { w, -o.foot }, { 0, -1 }, { -w, -o.foot }, { -w, o.shoulder } }),
            0.02, 0.86
    elseif o.form == "shield" then
        local w, y0 = o.width, o.straight
        local h = 0.98 + y0
        local k = (h * h - w * w) / (2 * w)
        local rise = o.top == "peak" and -0.16 or o.top == "dip" and 0.16 or 0
        local top, from = o.top == "peak" and 0.96 or 0.88, rise < 0 and 0 or w
        return function(x, y)
            local a = abs(x)
            local side = y > y0 and a - w or sqrt((a + k) ^ 2 + (y - y0) ^ 2) - (w + k)
            return max((y - top - rise * (a - from)) * 0.98, side)
        end, 0.1, 0.88
    elseif o.form == "round" then
        return o.sides > 0 and grow(Shapes.ngon(o.sides, 0.95, pi / o.sides), 0.02) or disc(0.94), 0, 1
    elseif o.form == "square" then
        local c = o.corner
        if not o.cut then return grow(box(0.85 - c, 0.85 - c), c), 0, 1.02 end
        return both(box(0.85, 0.85), function(x, y) return (abs(x) + abs(y) - 1.7 + c * 1.2) * 0.7071 end), 0, 1.02
    elseif o.form == "hexagon" then
        return grow(Shapes.ngon(6, 0.97 - o.corner, o.flat and pi / 6 or 0), o.corner), 0, 0.95
    elseif o.form == "drop" then
        local b = o.body
        local y = b - 0.96
        local s = b / (1 - y)
        local px, py = b * sqrt(1 - s * s), y + b * s
        return union({ disc(b, 0, y), poly({ { 0, 1 }, { px, py }, { 0, y }, { -px, py } }) }), -0.17, 0.8
    end
    return disc(0.86), 0, 0.95
end

---The ground under a sign, of the second shape `piece`.
---@param g table
---@param piece EmblemShape
---@return EmblemShape
local function ground(g, piece)
    local list, kind = {}, g.kind
    if kind == "pieces" then
        for i = -1, 1 do
            list[#list + 1] = move(piece, i * 0.42, -0.9 + abs(i) * 0.03, g.size * (1 - abs(i) * 0.22))
        end
        if g.many == 3 then list[#list + 1] = mirror(move(piece, 0.78, -0.78, g.size * 0.5)) end
    elseif kind == "fan" then
        for i = 0, g.many - (g.even and 1 or 0) do
            list[#list + 1] = mirror(move(piece, 0.02, -0.92, g.size * (1.12 - i * 0.1),
                -(i + (g.even and 0.5 or 0)) * g.lean))
        end
    elseif kind == "angles" then
        local c = 1 / sqrt(1 + g.steep * g.steep)
        for i = 0, max(2, g.many) - 1 do
            local y = g.high - i * g.thick * 1.75 / c - g.thick / 2
            list[#list + 1] = function(px, py) return (abs(py - y + abs(px) * g.steep) - g.thick / 2) * c end
        end
    elseif kind == "peaks" then
        local points = { { -1.2, -1.3 } }
        for i = 0, 4 do
            local x = (i - 2) * 0.46
            local top = g.high - 0.05 - g.tops[(g.even and abs(i - 2) or i) + 1] * 0.38 + (i == 2 and 0.1 or 0)
            points[#points + 1] = { x - 0.23, top - 0.2 - 0.12 * g.steep }
            points[#points + 1] = { x, top }
        end
        points[#points + 1], points[#points + 2] = { 1.15, -0.8 }, { 1.2, -1.3 }
        list[1] = poly(points)
    elseif kind == "rows" then
        for i = 0, 3 do list[#list + 1] = box(1.3, g.thick * 0.32 * (1 + i * 0.25), 0, g.high - i * g.thick * 1.25) end
    elseif kind == "seams" then
        for i = 0, 3 do
            local y = g.high - i * g.thick * 1.3
            list[#list + 1] = function(px, py)
                return (abs(py - y - 0.1 * sin(px * 4 + g.at * 4)) - g.thick * 0.3) * 0.9
            end
        end
    elseif kind == "arcs" then
        local r, a = 1 + g.steep * 0.4, g.at * 0.5
        for i = 0, g.many - 1 do list[#list + 1] = ring(r - i * 0.2, 0.09, 0, g.high - r) end
        list[#list + 1] = disc(0.11, r * sin(a), g.high - r + r * cos(a))
    elseif kind == "road" then
        for i = -g.many, g.many do
            if g.many > 1 or i ~= 0 then
                list[#list + 1] = poly({ { i * 0.4 - 0.13, -1.2 }, { i * 0.4 + 0.13, -1.2 }, { i * 0.08 + 0.02,
                    g.high },
                    { i * 0.08 - 0.02, g.high } })
            end
        end
    elseif kind == "wheel" then
        local teeth = around(poly({ { -0.12, 0.3 }, { 0.12, 0.3 }, { 0.09, 0.76 }, { -0.09, 0.76 } }), g.teeth)
        list[1] = move(cut(union({ disc(0.6), teeth }), disc(0.6 - g.thick * 1.3)), 0, g.high - 0.72)
    end
    return union(list)
end

-- The angle a sign is broken at.
local BREAK = -0.62

---A pirate's: a plate torn from a hull, the sign painted over what was there.
local function torn(q, c, small)
    local p, much, seed = q.pirate, small and 0.008 or 0.022, q.seed % 97
    local field, main = c[q.scheme[1]], c[q.scheme[2]]
    local corners = {}
    for i = 1, p.sides do
        local a = TAU * (i - 1 + p.plate[i].turn) / p.sides
        corners[i] = { p.plate[i].out * cos(a), p.plate[i].out * sin(a) }
    end
    local plate = Shapes.rough(poly(corners), much, seed)
    local inside, list = grow(plate, -0.04), { { shape = plate, color = field } }
    local function paint(f, color) list[#list + 1] = { shape = both(inside, Shapes.rough(f, much, seed)),
        color = color } end
    local sign = Recipes.sign(q)
    if p.mark == "slashes" then
        paint(move(sign, 0, 0, 0.76), main)
        local slashes = {}
        for i = 1, p.cuts do
            local x = (i - (p.cuts + 1) / 2) * 0.34
            slashes[i] = poly({ { x - p.lean - 0.08, 0.9 }, { x - p.lean + 0.08, 0.92 }, { x + p.lean + 0.04, -0.92 },
                { x + p.lean - 0.05, -0.88 } })
        end
        paint(union(slashes), field)
    elseif p.mark == "shot" then
        paint(move(sign, 0, 0, 0.8), main)
        local holes = {}
        for i = 1, p.cuts + 1 do
            local shot = p.shots[i]
            local a = (i - 1 + shot.turn) * TAU / (p.cuts + 1)
            holes[i] = disc(shot.size, shot.out * cos(a), shot.out * sin(a))
        end
        holes = union(holes)
        paint(grow(holes, 0.05), field)
        list[#list + 1] = { shape = Shapes.rough(holes, much, seed), color = field, alpha = 0 }
    else
        paint(Shapes.sunder(move(sign, 0, 0, 0.8), p.slip, p.turn), main)
    end
    return list
end

---An emblem as it is drawn `pixels` high.
---@param q EmblemRecipe
---@param pixels number
---@param lord EmblemRecipe|nil whom they are sworn to: their field and sign in a band across the top
---@return EmblemLayer[]
function Layers.of(q, pixels, lord)
    local small, tiny = pixels <= Layers.SMALL, pixels <= Layers.TINY
    local c = Colors.shades(q.hue, q.other)
    if q.pirate then return torn(q, c, small) end
    local fieldColor, main, rest = c[q.scheme[1]], c[q.scheme[2]], c[q.scheme[3]]
    local quiet = c[q.scheme[1] .. "2"]
    local whole, middle, size = outline(q.outline)
    local list = { { shape = whole, color = fieldColor } }
    local function add(shape, color) list[#list + 1] = { shape = shape, color = color } end
    -- What lies on the field stays inside its rim and under the lord's band.
    local inner, room = grow(whole, q.border and -0.15 or q.rim > 0 and not tiny and -0.1 or 0), whole
    local top, k, down = lord and (tiny and 0.42 or 0.47), lord and 0.74 or 1, lord and -0.22 or 0
    if lord then
        local function under(_, y) return y - top + 0.04 end
        inner, room = both(inner, under), both(whole, under)
    end
    local split = q.layout == "split"
    local turnX, turnY, fold = cos(q.cut.turn), sin(q.cut.turn), q.cut.fold
    local long = sqrt(1 + fold * fold)
    local function side(x, y)
        if q.cut.kind == "angle" then return (y - middle - 0.25 + abs(x) * fold) / long end
        return x * turnX + (y - middle) * turnY
    end
    if q.field == "bar" then add(both(room, function(x, y) return abs(side(x, y)) - 0.3 end), quiet) end
    if q.field == "half" and (split or not small) then add(both(room, side), split and main or quiet) end

    local sign, piece = Recipes.sign(q, small and 1.35 or nil), Parts.piece(q.piece)
    if q.sundered then sign = Shapes.sunder(sign, 0.11, BREAK) end
    local function place(f, color, scale, rise)
        add(both(inner, move(f, 0, (middle + (rise or 0)) * k + down, size * (scale or 1) * k)), color)
    end
    if q.layout == "alone" then
        place(sign, main, q.border and 0.74 or small and 0.92 or 0.87)
    elseif split then
        list[#list + 1] = { shape = both(inner, move(sign, 0, middle * k + down, size * 0.84 * k)), color = main,
            other = fieldColor, by = side }
    elseif q.layout == "crown" then
        local n, narrow = q.around.many, Recipes.measured(q)
        local len = narrow and min(0.37, q.around.size) or q.around.size
        local wide = min(1.3, 8 / n) * min(1, 0.2 / q.piece.wide + 0.25)
        local from = narrow and 0.6 or min(q.around.at, 0.97 - len)
        if not tiny then
            place(around(function(x, y)
                return piece(x / (len * wide), (y - from) / len) * len * min(wide, 1)
            end, n), rest)
        end
        place(sign, main, tiny and 0.86 or from - 0.03)
    elseif q.layout == "ground" then
        if not tiny then
            local clear = move(disc(0.62), 0, (middle + 0.3 * size) * k + down, size * k)
            add(both(inner, cut(move(ground(q.ground, piece), 0, middle * k + down, size * k), clear)), rest)
        end
        place(move(sign, 0, tiny and 0 or 0.3, tiny and 0.86 or 0.6), main)
    elseif q.layout == "wreath" then
        if not tiny then
            local n, leaves = q.around.side, {}
            local step = 2.1 / n
            local len = min(0.42, step * 0.62)
            for i = 1, n do
                local a = 0.62 + (i - 0.6) * step
                leaves[i] = move(piece, 0.77 * sin(a), 0.77 * cos(a) - len * 0.45, len,
                    -(q.around.lean + (1.6 - a) * 0.45))
            end
            place(mirror(union(leaves)), rest)
        end
        place(sign, main, tiny and 0.86 or 0.57, tiny and 0 or 0.04)
    end

    if lord then
        local shades = Colors.shades(lord.hue, lord.other)
        add(both(whole, function(_, y) return top - 0.045 - y end), fieldColor)
        add(both(whole, function(_, y) return top - y end), shades[lord.scheme[1]])
        if not tiny then
            local mark = Recipes.sign(lord, 1.4)
            local broad = q.outline.form == "shield" or q.outline.form == "square"
            for x = broad and -1 or 0, broad and 1 or 0 do
                add(both(whole, move(mark, x * 0.42, top + 0.2, 0.175)), shades[lord.scheme[2]])
            end
        end
    end
    local function rim(width, color) add(both(whole, function(x, y) return -whole(x, y) - width end), color) end
    if q.border then rim(0.15, Colors.shades(q.border, q.border).other) end
    if q.rim > 0 and not tiny then
        rim(0.055, rest)
        if q.rim > 1 and not small then add(function(x, y) return abs(whole(x, y) + 0.1) - 0.012 end, rest) end
    elseif q.rim > 0 and (q.scheme[1] == "deep" or q.scheme[1] == "ink") then
        rim(0.13, rest)
    end
    return list
end

return Layers
