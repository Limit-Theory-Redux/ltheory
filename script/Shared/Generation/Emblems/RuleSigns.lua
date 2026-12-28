local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local Parts = require("Shared.Generation.Emblems.EmblemParts")
local disc, ring, box, bar, poly = Shapes.disc, Shapes.ring, Shapes.box, Shapes.bar, Shapes.poly
local union, both, cut, grow, move = Shapes.union, Shapes.both, Shapes.cut, Shapes.grow, Shapes.move
local around, mirror, flip = Shapes.around, Shapes.mirror, Shapes.flip
local sin, cos, abs, min, max, sqrt, floor, pi = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt,
    math.floor, math.pi
local TAU = Shapes.TAU

-- Signs of how a realm is ruled: abstract, mirrored left to right or turned round a middle. Each is a way of building
-- from the numbers its rules gave (`EmblemSigns` ruleset), within about 0.95.

---@type table<string, fun(m: table, hand: EmblemHand): EmblemShape>
local Signs = {}

---A thin blade upward from an eye.
local function spike(from, to, foot, waist)
    return poly({ { -foot, from }, { foot, from }, { waist, to * 0.6 }, { 0, to }, { -waist, to * 0.6 } })
end

function Signs.wings(m, hand)
    local w = m.wide * min(1.2, hand.weight)
    local blade = poly({ { -w * 0.4, m.off }, { w * 0.5, m.off }, { w + m.kink, m.belly }, { m.kink * 1.6, 1 },
        { -w * 0.7 + m.kink * 0.4, m.belly } })
    local list, eye, clear = {}, Parts.eye(m.eye), m.eye.size + 0.08
    for i = 0, m.many - 1 do
        local turn = m.from + i * (m.to - m.from) / (m.many - 1)
        list[#list + 1] = mirror(move(blade, 0.05, 0.02, m.long * m.fall ^ i, -turn))
    end
    if m.up > 0.3 then list[#list + 1] = spike(clear, m.up, 0.05, 0.09) end
    if m.down > 0.3 then list[#list + 1] = poly({ { -0.05, -clear }, { 0.05, -clear }, { 0, -m.down } }) end
    return union({ cut(union(list), grow(eye, 0.055)), eye })
end

function Signs.chevrons(m, hand)
    local list, k, thick = {}, sqrt(1 + m.slope * m.slope), m.thick * min(hand.weight, 1.15)
    local y, reach = 0, m.wide
    for i = 1, m.many do
        list[i] = Parts.chevron(y, m.slope, thick, reach, m.slitted and m.slit or 0)
        y, reach = y + (thick + m.gap) * k, reach * m.fall
    end
    if m.top == "eye" then
        list[#list + 1] = Parts.eye(m.eye, 0, -m.slope * m.wide * 0.55 - m.eye.size * 0.6)
    elseif m.top == "wide" then
        list[#list + 1] = box(m.wide * 0.8, thick * 0.3, 0, -m.slope * m.wide - thick)
    end
    local f = union(list)
    return m.down and flip(f) or f
end

function Signs.scrolls(m, hand)
    local n, list, eye = m.many, {}, Parts.eye(m.eye)
    local thick = m.thick * min(hand.weight, 1.15) * min(1, 7 / n)
    for _, arm in ipairs(m.arms) do
        local x, y, a, curl = 0, arm.from, arm.turn, arm.inward and -arm.curl or arm.curl
        local points = { { x, y } }
        for i = 0, 11 do
            x, y = max(0, x + arm.long / 12 * sin(a)), y + arm.long / 12 * cos(a)
            local l = sqrt(x * x + y * y)
            if l > 0.9 then x, y = x * 0.9 / l, y * 0.9 / l end
            a = a + curl / 12 * (0.5 + i / 12)
            points[#points + 1] = { x, y }
        end
        list[#list + 1] = mirror(Shapes.taper(points, thick, 0.035))
        if arm.dot then list[#list + 1] = mirror(disc(thick * 0.7, x, y)) end
    end
    if m.spear > 0.5 then list[#list + 1] = spike(m.eye.size + 0.08, m.spear, 0.045, 0.07) end
    if m.pearl == "tip" then list[#list + 1] = disc(0.055, 0, 0.9) end
    if m.pearl == "between" then list[#list + 1] = mirror(disc(0.05, 0.82 * sin(pi / n), 0.82 * cos(pi / n))) end
    return union({ cut(around(union(list), n), disc(m.eye.size + 0.05)), eye })
end

function Signs.halo(m, hand)
    local list, n = { Parts.eye(m.eye) }, #m.rings
    for i, q in ipairs(m.rings) do
        local w = q.thick * min(hand.weight, 1.2)
        local r = 0.86 - (i - 1) * (0.76 - m.eye.size) / n - w / 2
        local band = ring(r, w)
        if q.at ~= "none" then
            -- Broken where it opens, a pearl in the gap.
            local c, s, side, sign = cos(q.gap), sin(q.gap), q.at == "side", q.at == "up" and 1 or -1
            band = cut(band, function(x, y)
                if side then return abs(y) * c - abs(x) * s end
                return abs(x) * c - sign * y * s
            end)
            if m.dots and q.gap > 0.3 then
                list[#list + 1] = side and mirror(disc(w * 0.75, r, 0)) or disc(w * 0.75, 0, sign * r)
            end
        end
        list[#list + 1] = band
    end
    local pin = poly({ { -0.05, m.eye.size + 0.06 }, { 0.05, m.eye.size + 0.06 }, { 0, 0.95 } })
    if m.pins == "up" or m.pins == "both" then list[#list + 1] = pin end
    if m.pins == "down" or m.pins == "both" then list[#list + 1] = flip(pin) end
    return union(list)
end

function Signs.plate(m)
    local n, w = m.sides, m.notch
    local function outline(s)
        if n ~= 4 or m.turned then return Shapes.ngon(n, s, m.turned and 0 or pi / n) end
        local a, c = s * 0.8, s * 0.8 * (1 - m.corner)
        return poly({ { -c, -a }, { a, -a }, { a, c }, { c, a }, { -a, a }, { -a, -c } })
    end
    local list = { Parts.eye(m.eye, 0, 0, 1.25) }
    for i = 0, m.nest - 1 do
        local s, step, gap = 0.95 - i * (m.thick + 0.12), i > 0 and -m.step or m.step, nil
        if m.at == "sides" then
            gap = box(9, w, 0, m.step)
        elseif m.at == "slant" then
            gap = function(x, y) return abs(x * 0.6 + y * 0.8 + step) - w * 0.7 end
        else
            gap = both(box(w, 9), m.at == "up" and function(_, y) return -y end or function(_, y) return y end)
        end
        list[#list + 1] = cut(cut(outline(s), outline(s - m.thick)), gap)
    end
    for i = 1, m.bars do list[#list + 1] = box(0.05, 0.11, (i == 1 and -1 or 1) * (m.eye.size * 1.25 + 0.14), 0) end
    return union(list)
end

function Signs.net(m, hand)
    local n, half = m.many, floor(m.many / 2) + 1
    -- Every node hangs on something: a round at least at one place, a spoke at least at one.
    local round, spoke, any = {}, {}, false
    for i = 1, half do
        round[i], spoke[i] = m.round[i], m.spoke[i]
        any = any or spoke[i]
    end
    if not any then spoke[m.joined % half + 1] = true end
    round[m.joined % (half - 1) + 1] = true
    round[half - 1] = round[half - 1] or not spoke[half]
    local big, thick = m.big % half + 1, m.thick * min(1.3, hand.weight)
    local lines, nodes, holes, eye = {}, {}, {}, Parts.eye(m.eye)
    local function rank(i) return min(i, n - i) + 1 end
    local function at(i) return m.at * sin(TAU * i / n), m.at * cos(TAU * i / n) end
    for i = 0, n - 1 do
        local x, y = at(i)
        local k, j = rank(i), (i + 1) % n
        if round[min(k, rank(j))] then
            local u, v = at(j)
            lines[#lines + 1] = bar(x, y, u, v, thick)
        end
        if spoke[k] then lines[#lines + 1] = bar(0, 0, x, y, thick) end
        nodes[#nodes + 1] = disc(m.node * (k == big and 1.45 or 1), x, y)
        holes[#holes + 1] = disc(m.node * (k == big and 0.75 or 0.45), x, y)
    end
    nodes[#nodes + 1], nodes[#nodes + 2] = eye, cut(union(lines), grow(eye, 0.05))
    local f = union(nodes)
    return m.hollow and cut(f, union(holes)) or f
end

function Signs.stack(m, hand)
    local list, y, thick, last = {}, 0, m.thick * min(1.2, hand.weight), nil
    for _, part in ipairs(m.parts) do
        local kind, s = part.kind, part.size
        -- No two alike. What opens downward only at the top, or it is a figure's legs or a frown; what opens upward not
        -- right under a round, or it is a head between raised arms.
        local legs = (kind == "up" or kind == "arch") and last ~= nil and last ~= "up"
        local arms = kind == "down" and (last == "disc" or last == "ring")
        if kind == last or legs or arms then kind = last == "bar" and "diamond" or "bar" end
        last = kind
        local h = kind == "disc" and s * 0.75 or kind == "ring" and s * 0.85 or kind == "bar" and thick
            or kind == "diamond" and s * 0.9 or s * 0.55 + thick
        local c = y - h / 2
        if kind == "disc" then
            list[#list + 1] = disc(h / 2, 0, c)
        elseif kind == "ring" then
            list[#list + 1] = ring(h / 2 - thick * 0.3, thick * 0.6, 0, c)
        elseif kind == "bar" then
            list[#list + 1] = box(s * 1.2, thick / 2, 0, c)
        elseif kind == "diamond" then
            list[#list + 1] = Shapes.diamond(s * 0.4, h / 2, 0, c)
        elseif kind == "arch" then
            local foot = c - h * 0.3
            list[#list + 1] = both(ring(s * 0.9, thick, 0, c - s * 0.62), function(_, v) return foot - v end)
        elseif kind == "up" then
            list[#list + 1] = Parts.chevron(c + h / 2 - thick * 0.6, 0.65, thick, s * 1.1, 0)
        else
            list[#list + 1] = move(flip(Parts.chevron(0, 0.65, thick, s * 1.1, 0)), 0, c - h / 2 + thick * 0.6)
        end
        y = y - h - m.gap
    end
    local half = -y / 2
    local f = move(union(list), 0, half)
    if m.side == "arc" then
        return union({ f, cut(ring(half + 0.02, thick * 0.7), function(x,
            v) return abs(x) * 0.75 - abs(v) * 0.66 end) })
    elseif m.side == "dots" then
        return union({ f, mirror(union({ disc(thick * 0.55, half * 0.85, 0), disc(thick * 0.4, half * 0.78, 0.26),
            disc(thick * 0.4, half * 0.78, -0.26) })) })
    end
    return f
end

function Signs.lens(m, hand)
    local w = m.fat
    local r = (0.86 * 0.86 + w * w) / (2 * w)
    local thick = m.thick * min(1.2, hand.weight)
    local body = both(disc(r, 0, w - r), disc(r, 0, r - w))
    local list, eye = { cut(body, grow(body, -thick)) }, Parts.eye(m.eye, 0, 0, w * 2)
    for i = 0, m.outer - 1 do
        local band = ring(r + (i + 1) * (thick + 0.05), thick * 0.6, 0, w - r)
        list[#list + 1] = function(x, y)
            local a = abs(x)
            y = abs(y)
            return max(band(a, y), 0.12 + i * 0.12 - a, a - 0.62 + i * 0.16, -y)
        end
    end
    for i = 0, m.rays - 1 do
        local a = (i - (m.rays - 1) / 2) * m.spread
        local ray = move(poly({ { -0.055, 0 }, { 0.055, 0 }, { 0, 0.3 } }), sin(a) * (w + 0.1 + m.outer * 0.16),
            cos(a) * (w + 0.08 + m.outer * 0.16), 1, -a)
        list[#list + 1], list[#list + 2] = ray, flip(ray)
    end
    -- Upright: lying down it would be an eye.
    local f = union(list)
    return union({ function(x, y) return f(y, x) end, eye })
end

function Signs.iris(m)
    local points = {}
    for i = 0, 26 do
        local k = i / 26
        local r, a = m.from + (m.out - m.from) * k, m.turn * k * k
        points[i + 1] = { r * sin(a), r * cos(a) }
    end
    local list = { around(Shapes.taper(points, m.wide * min(1, 7 / m.many), 0.04), m.many), Parts.eye(m.eye) }
    if m.rim then list[#list + 1] = ring(0.93, 0.05) end
    local f = union(list)
    return m.left and function(x, y) return f(-x, y) end or f
end

function Signs.links(m, hand)
    local n, w, r = m.many, m.wide * min(hand.weight, 1.2), m.size
    local xs, ys, rings = {}, {}, {}
    for i = 1, n do
        local a = TAU * (i - 1) / n + m.turn * pi / n
        xs[i], ys[i] = m.at * sin(a), m.at * cos(a)
        rings[i] = ring(r, w, xs[i], ys[i])
    end
    -- Where ring i crosses the next: the outer of the two crossings (`out` 1) or the inner one (-1).
    local function crossing(i, out)
        local j = i % n + 1
        local mx, my = (xs[i] + xs[j]) / 2, (ys[i] + ys[j]) / 2
        local half2 = ((xs[j] - xs[i]) ^ 2 + (ys[j] - ys[i]) ^ 2) / 4
        local h, l = out * sqrt(max(0, r * r - half2)), sqrt(mx * mx + my * my)
        return mx + mx / l * h, my + my / l * h
    end
    -- Each passes under the next outside and under the one before inside, so they hold one another.
    local list = {}
    for i = 1, n do
        local before = (i - 2) % n + 1
        local ox, oy = crossing(i, 1)
        local ix, iy = crossing(before, -1)
        list[i] = cut(rings[i], union({ both(grow(rings[i % n + 1], 0.035), disc(0.13, ox, oy)),
            both(grow(rings[before], 0.035), disc(0.13, ix, iy)) }))
    end
    if m.heart == "dot" then list[#list + 1] = disc(0.11) elseif m.heart == "ring" then list[#list + 1] = ring(0.11,
        0.06) end
    return union(list)
end

function Signs.bars(m)
    local n = m.many
    local w = (1.5 / (2 * n - 1) - m.gap) / 2
    local step, list = 2 * w + m.gap, {}
    for i = 1, n do
        local x, a, b = (i - 1) * step, -0.74 + m.feet[i] * 0.8, -0.2 + m.heights[i] * 0.95
        local s = m.slant * w * 2
        list[i] = poly({ { x - w, a }, { x + w, a + s }, { x + w, b + s }, { x - w, b } })
    end
    if m.join > 0 then list[#list + 1] = box(step * min(n - 1, m.join), 0.06, 0, -0.22) end
    local f = mirror(union(list))
    return both(m.round and grow(f, 0.02) or f, disc(0.93))
end

return Signs
