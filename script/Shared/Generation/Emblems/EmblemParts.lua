local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local disc, ring, box, bar, poly = Shapes.disc, Shapes.ring, Shapes.box, Shapes.bar, Shapes.poly
local union, cut, move, mirror, grow = Shapes.union, Shapes.cut, Shapes.move, Shapes.mirror, Shapes.grow
local sin, cos, max, min, pi = math.sin, math.cos, math.max, math.min, math.pi

---The small forms the signs of an emblem share (`EmblemSigns`).
---@class EmblemParts
local Parts = {}

---@class EmblemHand How a people draws
---@field fold integer the parts of a ring
---@field tip string "flat", "round" or "pointed"
---@field weight number how heavy its lines are, 1 as drawn

---A sign's middle, `scale` times its size: a disc, a ring, a diamond, a drop, a disc cut in two, or nothing.
---@param eye { kind: string, size: number }
---@return EmblemShape
function Parts.eye(eye, x, y, scale)
    local s = eye.size * (scale or 1)
    x, y = x or 0, y or 0
    if eye.kind == "none" then return Shapes.nothing end
    if eye.kind == "ring" then return ring(s * 0.8, s * 0.55, x, y) end
    if eye.kind == "diamond" then return Shapes.diamond(s * 0.85, s * 1.35, x, y) end
    if eye.kind == "drop" then return move(Shapes.leaf(s * 2.8, s * 0.75), x, y - s * 1.4) end
    if eye.kind == "split" then return cut(disc(s, x, y), box(s * 0.14, 9, x, y)) end
    return disc(s, x, y)
end

---A star or a planet: full, a ring, a ring round a dot, or banded.
---@param kind string
---@param r number
---@param hand EmblemHand
---@return EmblemShape
function Parts.body(kind, r, hand)
    if kind == "ring" then return cut(disc(r), disc(r * 0.5)) end
    if kind == "dot" then return union({ cut(disc(r), disc(r * 0.68)), disc(r * 0.32) }) end
    if kind == "bands" then
        local w = hand.weight
        return cut(disc(r), union({ box(1, r * 0.07 * w, 0, r * 0.1), box(1, r * 0.1 * w, 0, -r * 0.38) }))
    end
    return disc(r)
end

---An angle open downward, its point at `top`, its arms out to `reach` with a slit of `slit` in the middle.
---@return EmblemShape
function Parts.chevron(top, slope, thick, reach, slit)
    local k = math.sqrt(1 + slope * slope)
    return function(x, y)
        local a = math.abs(x)
        return max(math.abs(y - top + slope * a) / k - thick / 2, a - reach, slit - a)
    end
end

---How wide a piece is at an end.
local function endWidth(kind, wide)
    return kind == "pointed" and 0 or kind == "flat" and wide * 0.62 or wide * 0.5
end

---An outline standing on (0, 0) and reaching (0, 1): rays, leaves, blades and crystals are all pieces.
---@class EmblemPiece
---@field belly number where it is widest
---@field wide number its half width there
---@field curved boolean
---@field bend number how full its curve is
---@field tip string
---@field foot string
---@field inner string what it holds: "none", "facet", "vein", "hole", "step", "chain" or "leaflets"
---@field many integer the parts of a chain, the pairs of leaflets
---@field lean number how far leaflets stand off

---@param p EmblemPiece
---@return EmblemShape
function Parts.piece(p)
    local points, n = {}, (p.curved or p.tip == "round") and 7 or 1
    local w0, w1, b = endWidth(p.foot, p.wide), endWidth(p.tip, p.wide), max(0.02, min(0.98, p.belly))
    for i = 0, n do
        local t = i / n
        local s = p.curved and sin(t * pi / 2) ^ p.bend or t
        points[#points + 1] = { w0 + (p.wide - w0) * s, b * t }
    end
    for i = 1, n do
        local t = i / n
        local s = p.curved and max(0, cos(t * pi / 2)) ^ p.bend or 1 - t
        points[#points + 1] = { w1 + (p.wide - w1) * s, b + (1 - b) * t }
    end
    for i = #points, 1, -1 do points[#points + 1] = { -points[i][1], points[i][2] } end
    local f, w = poly(points), p.wide
    if p.tip == "round" then f = grow(move(f, 0, 0.06, 0.88), 0.05) end
    if p.inner == "facet" then return cut(f, poly({ { 0, 0.06 }, { w * 0.16, b }, { 0, 0.94 }, { -w * 0.16, b } })) end
    if p.inner == "vein" then return cut(f, bar(0, 0.18, 0, 0.8, 0.055)) end
    if p.inner == "hole" then return cut(f, disc(w * 0.45, 0, b)) end
    if p.inner == "step" then return union({ f, box(w * 1.35, 0.1, 0, 0.1) }) end
    if p.inner == "chain" then
        local list, y = {}, 0
        for i = 0, p.many - 1 do
            local r = 0.2 - i * 0.035
            list[#list + 1] = disc(r, 0, y + r)
            y = y + 2 * r + 0.05
        end
        return union(list)
    end
    if p.inner == "leaflets" then
        local list = { move(f, 0, 0.5, 0.5) }
        for i = 0, p.many - 1 do list[#list + 1] = mirror(move(f, 0.02, i * 0.26, 0.5, -p.lean)) end
        return union(list)
    end
    return f
end

return Parts
