local sqrt, abs, max, min, sin, cos, floor = math.sqrt, math.abs, math.max, math.min, math.sin, math.cos, math.floor
local atan2, pi, huge = math.atan2, math.pi, math.huge
local TAU = 2 * pi

-- Design: doc/script/emblems.md

---Shapes as signed distances: each is a function of (x, y), below 0 inside, y up. What an emblem is built of
---(`EmblemSigns`): sharp at every size, and drawn the same from the same numbers.
---@class EmblemShapes
local Shapes = {}

---@alias EmblemShape fun(x: number, y: number): number

Shapes.TAU = TAU

---Nothing at all.
---@type EmblemShape
function Shapes.nothing() return 9 end

---@return EmblemShape
function Shapes.disc(r, cx, cy)
    cx, cy = cx or 0, cy or 0
    return function(x, y) return sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy)) - r end
end

---@return EmblemShape
function Shapes.ring(r, width, cx, cy)
    cx, cy = cx or 0, cy or 0
    local half = width * 0.5
    return function(x, y) return abs(sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy)) - r) - half end
end

---A box by its half width and half height.
---@return EmblemShape
function Shapes.box(w, h, cx, cy)
    cx, cy = cx or 0, cy or 0
    return function(x, y)
        local dx, dy = abs(x - cx) - w, abs(y - cy) - h
        local ox, oy = max(dx, 0), max(dy, 0)
        return sqrt(ox * ox + oy * oy) + min(max(dx, dy), 0)
    end
end

---A line with round ends.
---@return EmblemShape
function Shapes.bar(ax, ay, bx, by, width)
    local qx, qy, half = bx - ax, by - ay, width * 0.5
    local long = qx * qx + qy * qy
    if long == 0 then long = 1 end
    return function(x, y)
        local px, py = x - ax, y - ay
        local t = max(0, min(1, (px * qx + py * qy) / long))
        local dx, dy = px - qx * t, py - qy * t
        return sqrt(dx * dx + dy * dy) - half
    end
end

---A closed polygon through `points`, { x, y } each.
---@param points number[][]
---@return EmblemShape
function Shapes.poly(points)
    local n = #points
    local ax, ay, ex, ey, long = {}, {}, {}, {}, {}
    for i = 1, n do
        local p, q = points[i], points[i == 1 and n or i - 1]
        ax[i], ay[i], ex[i], ey[i] = p[1], p[2], q[1] - p[1], q[2] - p[2]
        long[i] = ex[i] * ex[i] + ey[i] * ey[i]
        if long[i] == 0 then long[i] = 1 end
    end
    return function(x, y)
        local best, inside = huge, false
        for i = 1, n do
            local wx, wy, dx, dy = x - ax[i], y - ay[i], ex[i], ey[i]
            local t = max(0, min(1, (wx * dx + wy * dy) / long[i]))
            local ox, oy = wx - dx * t, wy - dy * t
            best = min(best, ox * ox + oy * oy)
            if (wy < 0) ~= (wy < dy) and wx < dx * wy / dy then inside = not inside end
        end
        return inside and -sqrt(best) or sqrt(best)
    end
end

---@param n integer sides
---@param turn number|nil from a corner at the top
---@return EmblemShape
function Shapes.ngon(n, r, turn)
    local points = {}
    for i = 1, n do
        local a = pi / 2 + (turn or 0) + TAU * (i - 1) / n
        points[i] = { r * cos(a), r * sin(a) }
    end
    return Shapes.poly(points)
end

---An upright diamond by its half width and half height.
---@return EmblemShape
function Shapes.diamond(w, h, x, y)
    x, y = x or 0, y or 0
    return Shapes.poly({ { x - w, y }, { x, y - h }, { x + w, y }, { x, y + h } })
end

---An ellipse by its half axes; a distance near its edge.
---@return EmblemShape
function Shapes.oval(a, b)
    local aa, bb, low = a * a, b * b, -min(a, b)
    return function(x, y)
        local k0 = sqrt(x * x / aa + y * y / bb)
        local k1 = sqrt((x / aa) * (x / aa) + (y / bb) * (y / bb))
        return k1 < 1e-6 and low or k0 * (k0 - 1) / k1
    end
end

---Two arcs that meet in points at (0, 0) and (0, long).
---@return EmblemShape
function Shapes.leaf(long, wide)
    local h = long / 2
    local k = (h * h - wide * wide) / (2 * wide)
    local r = wide + k
    return function(x, y)
        local dx, dy = abs(x) + k, y - h
        return sqrt(dx * dx + dy * dy) - r
    end
end

---A piece of a ring with round ends, its angles from the top, clockwise.
---@return EmblemShape
function Shapes.arc(r, width, from, to)
    local middle, half, w = (from + to) / 2, (to - from) / 2, width * 0.5
    local ex, ey = r * sin(half), r * cos(half)
    return function(x, y)
        local d, a = sqrt(x * x + y * y), atan2(x, y) - middle
        a = abs(a - TAU * floor(a / TAU + 0.5))
        if a <= half then return abs(d - r) - w end
        local dx, dy = d * sin(a) - ex, d * cos(a) - ey
        return sqrt(dx * dx + dy * dy) - w
    end
end

-- Shapes made of others ------------------------------------------------------

---All of `list` together.
---@param list EmblemShape[]
---@return EmblemShape
function Shapes.union(list)
    local n = #list
    if n == 0 then return Shapes.nothing end
    if n == 1 then return list[1] end
    return function(x, y)
        local d = huge
        for i = 1, n do d = min(d, list[i](x, y)) end
        return d
    end
end

---Where all of the given shapes are.
---@return EmblemShape
function Shapes.both(a, b, c, d)
    if d then return Shapes.both(Shapes.both(a, b), Shapes.both(c, d)) end
    if c then return function(x, y) return max(a(x, y), b(x, y), c(x, y)) end end
    return function(x, y) return max(a(x, y), b(x, y)) end
end

---`a` without `b`.
---@return EmblemShape
function Shapes.cut(a, b)
    return function(x, y) return max(a(x, y), -b(x, y)) end
end

---`f` wider by `r` all round (narrower below 0).
---@return EmblemShape
function Shapes.grow(f, r)
    return function(x, y) return f(x, y) - r end
end

---The line along the edge of `f`.
---@return EmblemShape
function Shapes.line(f, width)
    local half = width * 0.5
    return function(x, y) return abs(f(x, y)) - half end
end

---`f` with its middle at (dx, dy), `size` times as large, turned by `turn`.
---@return EmblemShape
function Shapes.move(f, dx, dy, size, turn)
    size = size or 1
    if not turn or turn == 0 then
        return function(x, y) return f((x - dx) / size, (y - dy) / size) * size end
    end
    local c, s = cos(turn) / size, sin(turn) / size
    return function(x, y)
        local px, py = x - dx, y - dy
        return f(px * c + py * s, py * c - px * s) * size
    end
end

---The right half of `f` on both sides.
---@return EmblemShape
function Shapes.mirror(f)
    return function(x, y) return f(abs(x), y) end
end

---`f` upside down.
---@return EmblemShape
function Shapes.flip(f)
    return function(x, y) return f(x, -y) end
end

---`n` copies of `f` round the middle, the first at the top. `f` is given the copy's index as a third argument.
---@param f fun(x: number, y: number, i: integer): number
---@return EmblemShape
function Shapes.around(f, n, turn)
    local step = TAU / n
    turn = turn or 0
    return function(x, y)
        local a, r = atan2(x, y) - turn, sqrt(x * x + y * y)
        local near, d = floor(a / step + 0.5), huge
        for i = near - 1, near + 1 do
            local b = a - i * step
            d = min(d, f(r * sin(b), r * cos(b), i))
        end
        return d
    end
end

---A line through `points` whose width runs from `w0` to `w1`.
---@return EmblemShape
function Shapes.taper(points, w0, w1)
    local list, n = {}, #points - 1
    for i = 1, n do
        local p, q = points[i], points[i + 1]
        list[i] = Shapes.bar(p[1], p[2], q[1], q[2], w0 + (w1 - w0) * (i - 0.5) / n)
    end
    return Shapes.union(list)
end

---`f` cut along a slant through the middle, its halves slipped apart along it.
---@return EmblemShape
function Shapes.sunder(f, slip, angle)
    local c, s = cos(angle), sin(angle)
    return function(x, y)
        local side = y * c - x * s
        local by = side > 0 and slip or -slip
        return max(f(x - c * by, y - s * by), slip / 2 - abs(side))
    end
end

-- A number in 0..1 for a point of a grid: whole numbers below 2^31 only, exact in a double, so alike on every machine.
local function hash(x, y)
    local h = (x * 73856.0 + y * 19349.0 + 104729) % 2147483647
    h = (h * 48271) % 2147483647
    h = (h * 48271) % 2147483647
    return (h * 48271) % 2147483647 / 2147483647
end

local function noise(x, y)
    local ix, iy = floor(x), floor(y)
    local u, v = x - ix, y - iy
    u, v = u * u * (3 - 2 * u), v * v * (3 - 2 * v)
    local a, b, c, d = hash(ix, iy), hash(ix + 1, iy), hash(ix, iy + 1), hash(ix + 1, iy + 1)
    a, c = a + (b - a) * u, c + (d - c) * u
    return a + (c - a) * v
end

---`f` with a rough edge.
---@param seed integer
---@return EmblemShape
function Shapes.rough(f, much, seed)
    return function(x, y)
        local wx = (noise(x * 3 + seed, y * 3) - 0.5) * much * 2.2
        local wy = (noise(x * 3, y * 3 + seed + 9) - 0.5) * much * 2.2
        return f(x + wx, y + wy) + (noise(x * 15 + seed, y * 15) - 0.5) * much * 0.9
    end
end

return Shapes
