local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local Parts = require("Shared.Generation.Emblems.EmblemParts")
local disc, ring, bar, poly, leaf = Shapes.disc, Shapes.ring, Shapes.bar, Shapes.poly, Shapes.leaf
local union, both, cut, grow, move = Shapes.union, Shapes.both, Shapes.cut, Shapes.grow, Shapes.move
local around, mirror = Shapes.around, Shapes.mirror
local sin, cos, abs, min, max, sqrt, floor, pi = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt,
    math.floor, math.pi

-- Signs of a realm's home world and of what it lives from: each a way of building from the numbers its rules gave
-- (`EmblemSigns` ruleset), within about 0.95.

---@type table<string, fun(m: table, hand: EmblemHand): EmblemShape>
local Signs = {}

function Signs.tide(m, hand)
    local f = Shapes.nothing
    for i = 0, m.rows do
        -- Each row of scales lies over the one above it.
        local y = m.top - i * m.wide * 0.62
        for j = -3, 3 do
            local x, scale = (j + i % 2 / 2) * m.wide * 2, {}
            for k = 0, m.rings - 1 do
                local r = m.wide * (1 - (k + 0.5) / (m.rings + 0.4))
                scale[#scale + 1] = ring(r + 0.015, m.wide * 0.52 / m.rings * min(hand.weight, 1.15), x, y)
            end
            if abs(x) < 0.9 + m.wide then
                scale[#scale + 1] = cut(f, disc(m.wide, x, y))
                f = union(scale)
            end
        end
    end
    local shore = m.top + m.wide + 0.02
    local list = { both(f, disc(0.88), function(_, y) return y - shore end) }
    for i = 0, m.foam - 1 do
        list[#list + 1] = disc(0.075 - i * 0.012, m.at + (i - 1) * 0.28, 0.7 - abs(i - 1) * 0.1)
    end
    return union(list)
end

function Signs.frost(m, hand)
    local w = 0.085 * hand.weight
    local list = { bar(0, 0.05, 0, 0.82, w) }
    for i = 0, m.twigs - 1 do
        local y, l = m.first + i * 0.19, m.long * (1 - i * 0.22)
        list[#list + 1] = mirror(bar(0, y, l * sin(m.lean), y + l * cos(m.lean), w * 0.85))
    end
    if m.tip == "dot" then list[#list + 1] = disc(w * 0.95, 0, 0.84) end
    local heart = Shapes.ngon(m.arms, m.heart + 0.06, pi / m.arms)
    if m.hollow then heart = cut(heart, disc(m.heart * 0.5)) end
    return union({ around(union(list), m.arms), heart })
end

function Signs.flame(m)
    local function tongue(high, wide, side)
        local f = leaf(high, wide)
        return function(x, y)
            local k = (y + 0.8) / high
            return f(x - side * m.wave * sin(k * m.speed) * max(0, k), y + 0.8) * 0.85
        end
    end
    local side = m.left and 1 or -1
    local middle, list = tongue(1.66, m.wide + 0.06, side), {}
    for i = 1, m.tongues do
        local high, x = 1.66 * m.fall ^ i, 0.02 + i * 0.2
        list[#list + 1] = move(tongue(high, m.wide, 1), x, 0, 1, 0.16)
        list[#list + 1] = move(tongue(high, m.wide, -1), -x, 0, 1, -0.16)
    end
    local f = both(union({ cut(union(list), grow(middle, 0.055)), middle }), disc(0.95))
    if m.heart == "drop" then return cut(f, move(tongue(0.95, 0.13, side), 0, 0.02, 0.8)) end
    if m.heart == "eye" then return cut(f, disc(0.13, 0, -0.38)) end
    return f
end

function Signs.dunes(m, hand)
    local list = {}
    local function crest(i, x) return 0.1 - i * m.step + m.high * sin(x * m.waves + m.turn + i * 1.9) end
    for i = 0, m.many - 1 do
        local lowest = i == m.many - 1
        list[#list + 1] = function(x, y)
            return max(y - crest(i, x), lowest and -9 or crest(i + 1, x) + 0.07 - y) * 0.85
        end
    end
    local function sky(x, y) return crest(0, x) + 0.07 - y end
    list[#list + 1] = both(disc(m.sun, m.at, m.up), sky)
    if m.rays then list[#list + 1] = both(ring(m.sun + 0.13, 0.055 * hand.weight, m.at, m.up), sky) end
    return both(union(list), disc(0.88))
end

function Signs.bloom(m, hand)
    local n = m.many
    local petal = Parts.piece({ belly = 0.62, wide = min(m.wide, 1.9 / n), curved = true, bend = m.bend, tip = m.tip,
        foot = "pointed", inner = m.inner, many = 1, lean = 0 })
    local front = around(move(petal, 0, 0.2, 0.68), n)
    local list = { cut(front, disc(m.heart + 0.06)) }
    if m.double then list[2] = cut(around(move(petal, 0, 0.34, 0.56), n, pi / n), grow(front, 0.05)) end
    list[#list + 1] = m.ring and ring(m.heart * 0.75, 0.07 * hand.weight) or disc(m.heart)
    return union(list)
end

function Signs.crystals(m)
    local w, middle, f = m.wide, (m.many - 1) / 2, Shapes.nothing
    local whole = poly({ { -w * 0.6, 0 }, { w * 0.6, 0 }, { w, m.belly }, { 0, 1 }, { -w, m.belly } })
    local cutOne = cut(whole, poly({ { w * 0.1, 0.05 }, { w * 0.28, 0.05 }, { w * 0.3, m.belly }, { 0, 0.93 } }))
    -- From the outermost in: each lies over those already there.
    for step = m.many - 1, 0, -1 do
        local i = floor(middle) + (step % 2 == 1 and (step + 1) / 2 or -step / 2)
        local turn, size = -(i - middle) * m.spread, m.size[i + 1] * 1.36
        f = union({ cut(f, grow(move(whole, 0, -0.72, size, turn), 0.035)), move(cutOne, 0, -0.72, size, turn) })
    end
    if m.base then f = union({ f, disc(0.5, 0, -1.02) }) end
    return both(f, disc(0.93))
end

function Signs.shards(m)
    local outline, size, cuts = Shapes.ngon(m.sides, 0.95, pi), min(1, m.tall), {}
    for _, c in ipairs(m.cuts) do
        local x0, y0, off = cos(c.turn), sin(c.turn), c.off
        cuts[#cuts + 1] = function(x, y) return abs(abs(x) * x0 + y * y0 - off) - m.gap / 2 end
    end
    if m.hole == "disc" then
        cuts[#cuts + 1] = disc(m.size, 0, m.drop)
    elseif m.hole == "diamond" then
        cuts[#cuts + 1] = Shapes.diamond(m.size * 0.8, m.size * 1.3, 0, m.drop)
    end
    return cut(function(x, y) return outline(x / m.tall, y) * size end, union(cuts))
end

function Signs.frond(m)
    local one = m.round and move(Shapes.oval(m.wide, 0.5), 0, 0.5) or leaf(1, m.wide)
    if m.vein then one = cut(one, bar(0, 0.15, 0, 0.75, 0.05)) end
    local list = { move(one, 0, 0.15, m.top) }
    for i = 0, m.pairs - 1 do
        local y, s, a = 0.1 - i * m.step, m.long * m.fall ^ i, m.open + i * 0.1
        list[#list + 1] = mirror(move(one, 0.05, y, s, -a))
        if m.dots then list[#list + 1] = mirror(disc(0.05, 0.05 + (s + 0.12) * sin(a), y + (s + 0.12) * cos(a))) end
    end
    return union(list)
end

function Signs.spores(m, hand)
    local list, holes, kept = { disc(m.middle) }, {}, {}
    for _, p in ipairs(m.around) do
        local x, y, s = p.out * sin(p.turn), p.out * cos(p.turn), p.size
        local clear = sqrt(x * x + y * y) >= m.middle + s + 0.04 and x >= s + 0.03
        for _, k in ipairs(kept) do
            clear = clear and sqrt((k[1] - x) ^ 2 + (k[2] - y) ^ 2) >= k[3] + s + 0.04
        end
        if clear then
            kept[#kept + 1] = { x, y, s }
            list[#list + 1] = mirror(disc(s, x, y))
            if p.open and s > 0.09 then holes[#holes + 1] = mirror(disc(s * 0.5, x, y)) end
            if p.linked then list[#list + 1] = mirror(bar(0, 0, x, y, 0.06 * hand.weight)) end
        end
    end
    if m.hollow then holes[#holes + 1] = disc(m.middle * 0.55) end
    local f = cut(union(list), union(holes))
    return m.hollow and union({ f, disc(m.middle * 0.25) }) or f
end

return Signs
