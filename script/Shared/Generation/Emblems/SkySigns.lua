local Shapes = require("Shared.Generation.Emblems.EmblemShapes")
local Parts = require("Shared.Generation.Emblems.EmblemParts")
local disc, ring, box, poly, oval, arc = Shapes.disc, Shapes.ring, Shapes.box, Shapes.poly, Shapes.oval, Shapes.arc
local union, both, cut, grow, move = Shapes.union, Shapes.both, Shapes.cut, Shapes.grow, Shapes.move
local around, mirror, diamond = Shapes.around, Shapes.mirror, Shapes.diamond
local sin, cos, abs, min, max, sqrt, pi = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt, math.pi
local TAU = Shapes.TAU

-- Signs of the sky: each a way of building from the numbers its rules gave (`EmblemSigns` ruleset), within about 0.95.

---@type table<string, fun(m: table, hand: EmblemHand): EmblemShape>
local Signs = {}

function Signs.sun(m, hand)
    local n, inner = hand.fold, m.core + m.gap
    local len = m.reach - inner
    local beat = n % 3 == 0 and m.thirds or n % 2 == 0 and m.halves or 1
    local ray = Parts.piece({ belly = m.belly, wide = min(0.4, pi * inner / n * m.wide * 1.2 / len),
        curved = hand.tip == "round",
        bend = 1, tip = hand.tip, foot = hand.tip == "pointed" and "flat" or hand.tip, inner = "none", many = 1,
            lean = 0 })
    return union({ Parts.body(m.eye, m.core, hand), around(function(x, y, i)
        local s = len * (i % beat ~= 0 and m.short or 1)
        return ray(x / s, (y - inner) / s) * s
    end, n) })
end

function Signs.redDwarf(m, hand)
    local list = { Parts.body(m.eye, m.core, hand) }
    for i = 0, m.rings - 1 do
        local r = m.first + i * 0.27
        local band = ring(r, m.thick * (i > 0 and 0.55 or 1) * hand.weight)
        if m.parts > 0 then
            band = cut(band, around(box(m.cut, 0.3, 0, r), m.parts, (i + m.turn) % 2 * pi / m.parts))
        end
        list[#list + 1] = band
    end
    return union(list)
end

function Signs.giant(m, hand)
    local bands, y, w = {}, m.from, 0.028 * hand.weight
    for i = 1, m.bands do
        local y0, w0 = y, w
        bands[i] = function(px, py) return (abs(py - y0 + m.curve * px * px) - w0) * 0.9 end
        y, w = y - 0.1 - w * 2.6, w * m.grow
    end
    local size = m.flaring and 0.84 or 1
    local f = move(cut(disc(m.size), union(bands)), 0, 0, size, m.lean * 0.5)
    if not m.flaring then return f end
    return union({ f, around(box(0.035 * hand.weight, 0.06, 0, m.size * size + 0.15), m.flares) })
end

function Signs.binary(m, hand)
    local b, c, s = m.a * m.ratio, cos(m.turn), sin(m.turn)
    local far = (m.a + b) * m.near
    -- Both stay within the ring round them.
    local size = min(1, 0.74 / max(m.a + far * b / (m.a + b), b + far * m.a / (m.a + b)))
    local xa, xb = far * b / (m.a + b) * size, -far * m.a / (m.a + b) * size
    local one = move(Parts.body(m.one, m.a, hand), xa * c, xa * s, size)
    local two = move(Parts.body(m.two, b, hand), xb * c, xb * s, size)
    local f = union({ cut(one, disc(b * size + 0.06, xb * c, xb * s)), two })
    if m.orbit <= 0.025 then return f end
    local path = ring(0.86, 0.06 * hand.weight)
    if m.breaks > 0 then path = cut(path, around(disc(0.13, 0, 0.86), m.breaks, m.turn)) end
    return union({ f, path })
end

function Signs.neutron(m, hand)
    local beam = poly({ { -0.02, m.core + 0.06 }, { 0.02, m.core + 0.06 }, { m.wide, 0.9 }, { 0, 0.97 }, { -m.wide,
        0.9 } })
    local beams = move(union({ beam, Shapes.flip(beam) }), 0, 0, 1, m.lean)
    local list = { beams, disc(m.core) }
    for i = 0, m.rings - 1 do
        local r = m.first + i * m.step
        if r > 0.92 then break end
        local w = 0.09 * hand.weight * (1 - i * 0.18)
        local band = m.open > 0.5 and move(around(arc(r, w, pi / 2 - m.open, pi / 2 + m.open), 2), 0, 0, 1,
            m.lean) or ring(r, w)
        list[#list + 1] = cut(band, grow(beams, 0.06))
    end
    return union(list)
end

function Signs.blackHole(m, hand)
    local lens = move(Shapes.leaf(2 * m.reach, m.disk), m.reach, 0, 1, pi / 2)
    local list = { cut(ring(m.hole, m.thick * hand.weight * 0.8), grow(lens, 0.055)), lens }
    for side = 0, 1 do
        for i = 0, (side == 0 and m.over or m.under) - 1 do
            local r, span = m.hole + 0.24 + i * 0.15, m.span * (1 - i * 0.25)
            if r < 0.93 then
                list[#list + 1] = cut(arc(r, 0.06 * hand.weight, side * pi - span, side * pi + span), grow(lens, 0.05))
            end
        end
    end
    return move(union(list), 0, 0, 1, m.lean)
end

local function below(_, y) return y end
local function above(_, y) return -y end

function Signs.gasGiant(m, hand)
    local w = 0.08 * hand.weight
    local rings = Shapes.line(oval(m.wide, m.flat), w)
    if m.rings > 1 then rings = union({ rings, Shapes.line(oval(m.wide * 0.78, m.flat * 0.72), w * 0.6) }) end
    local body, bands = disc(m.size), {}
    for i = 1, m.bands do bands[i] = box(1, 0.022 * hand.weight, 0, m.size * (0.55 - (i - 1) * 0.32)) end
    if m.bands > 0 then body = cut(body, union(bands)) end
    -- The rings pass before the planet below and behind it above.
    local front, back = both(rings, below), cut(both(rings, above), disc(m.size + 0.055))
    local list = { cut(body, grow(front, 0.05)), front, back }
    for i = 0, m.moons - 1 do
        local a = m.at + i * 2.1
        if abs(sin(a)) * 0.74 > m.flat + 0.16 then list[#list + 1] = disc(0.08 - i * 0.015, 0.74 * cos(a),
            0.74 * sin(a)) end
    end
    return move(union(list), 0, 0, 1, m.lean)
end

function Signs.belt(m, hand)
    local n = #m.rocks
    local step, list = m.full and TAU / n or 4.4 / n, { Parts.body(m.eye, m.core, hand) }
    for i, rock in ipairs(m.rocks) do
        local points, a = {}, m.from + (i - 1) * step
        for j, r in ipairs(rock.edge) do
            local b = TAU * (j - 1) / #rock.edge + i - 1
            points[j] = { r * cos(b), r * sin(b) }
        end
        local size = (0.075 + (1.25 / n - 0.035) * rock.size) * (hand.weight > 1.2 and 1.15 or 1)
        list[#list + 1] = move(poly(points), rock.out * sin(a), rock.out * cos(a), size)
    end
    return union(list)
end

function Signs.moon(m, hand)
    local craters, kept = {}, {}
    for _, c in ipairs(m.craters) do
        local x, y, clear = c.out * cos(c.turn), c.out * sin(c.turn), true
        for _, k in ipairs(kept) do
            if sqrt((k[1] - x) ^ 2 + (k[2] - y) ^ 2) <= k[3] + c.size + 0.1 then clear = false end
            -- Two side by side would be the eyes of a face.
            if abs(k[2] - y) < 0.35 and abs(k[3] - c.size) < 0.1 then clear = false end
        end
        if clear then
            kept[#kept + 1] = { x, y, c.size }
            craters[#craters + 1] = disc(c.size * m.size, x * m.size, y * m.size)
        end
    end
    local moon, w = disc(m.moon, m.orbit * sin(m.at), m.orbit * cos(m.at)), 0.07 * hand.weight
    local path = m.opened and arc(m.orbit, w, m.at - m.open, m.at + m.open) or ring(m.orbit, w)
    return union({ cut(disc(m.size), union(craters)), moon, cut(path, grow(moon, 0.06)) })
end

function Signs.haze(m, hand)
    local list, gap = {}, 1.15 / m.many
    for i = 0, m.many - 1 do
        local y0, phase = (i - (m.many - 1) / 2) * gap, i * m.turn
        list[#list + 1] = function(x, y)
            local s, thin = sin(x * m.waves + phase) * m.tall, max(0.25, 1 - x * x * 1.15)
            return (abs(y - y0 - s) - m.thick * hand.weight * thin) * 0.8
        end
    end
    local clouds = both(union(list), disc(0.84))
    local shown = { clouds }
    for i = 0, m.stars - 1 do
        local a, r = m.at + i * 2.4, 0.07 + 0.02 * i
        local x, y = 0.5 * cos(a), 0.55 * sin(a)
        -- Only well between the clouds: at the end of one it would be a head on a body.
        if clouds(x, y) > r + 0.08 then shown[#shown + 1] = disc(r, x, y) end
    end
    return move(union(shown), 0, 0, 1, m.lean)
end

-- The sky at large: signs of travel and of space ------------------------------

function Signs.orbits(m, hand)
    local paths, gaps, worlds = {}, {}, {}
    local half = m.thick * min(1.35, hand.weight) / 2
    for i = 1, m.many do
        local a = m.first + (i - 1) * (0.92 - m.first) / (m.many - 1)
        local b = a * m.flat
        local tilt = m.cross and i == m.many and -m.tilt or m.tilt
        local path, x, y = oval(a, b), a * cos(m.at[i]), b * sin(m.at[i])
        paths[i] = move(function(px, py) return abs(path(px, py)) - half end, 0, 0, 1, tilt)
        gaps[i], worlds[i] = move(disc(m.size[i] + 0.045, x, y), 0, 0, 1, tilt), move(disc(m.size[i], x, y), 0, 0, 1,
            tilt)
    end
    local star = Parts.eye({ kind = m.core, size = m.sun })
    gaps[#gaps + 1] = grow(star, 0.06)
    worlds[#worlds + 1], worlds[#worlds + 2] = star, cut(union(paths), union(gaps))
    return union(worlds)
end

function Signs.corona(m, hand)
    local list = { ring(m.rim, m.thick * min(1.2, hand.weight)) }
    local w = min(m.fine * hand.weight, 1.1 / (m.many * m.step))
    for i = 1, m.step do
        local top = m.rim + 0.1 + (0.85 - m.rim) * m.long[i]
        local ray = poly({ { -w, m.rim + 0.08 }, { w, m.rim + 0.08 }, { w * 0.35, top }, { -w * 0.35, top } })
        list[#list + 1] = around(ray, m.many, TAU * (i - 1) / (m.many * m.step))
    end
    list[#list + 1] = Parts.eye({ kind = m.core, size = m.rim * 0.5 })
    return union(list)
end

function Signs.comet(m, hand)
    local list, w = { disc(m.head, 0, -0.5) }, m.head * 1.7 / m.tails
    for i = 1, m.tails do
        local x, points = (i - (m.tails + 1) / 2) * w, {}
        for k = 0, 12 do
            local u = k / 12
            points[k + 1] = { x * (1 - u * 0.2) + m.bend * u * u, m.head - 0.44 - abs(x) * 0.5 + m.long[i] * 0.92 * u }
        end
        list[#list + 1] = Shapes.taper(points, w * 0.72, 0.02)
    end
    if m.halo then
        list[#list + 1] = both(ring(m.head + 0.12, 0.055 * hand.weight, 0, -0.5), function(_, y) return y + 0.46 end)
    end
    for i = 0, m.stars - 1 do
        list[#list + 1] = diamond(0.05, 0.09, (i % 2 == 1 and 1 or -1) * (0.45 + i * 0.08), -0.1 + i * 0.28)
    end
    local f = union(list)
    if m.hollow then f = cut(f, disc(m.head * 0.5, 0, -0.5)) end
    return move(f, 0, 0, 1, m.left and m.way or -m.way)
end

function Signs.gate(m, hand)
    local list, r, x, y = {}, 0.92, 0, 0
    for i = 0, m.many - 1 do
        local thick = m.thick * r * min(1.25, hand.weight)
        local band = ring(r - thick / 2, thick, x, y)
        if m.broken > 0 and i % 2 == 0 then
            band = cut(band, move(around(box(0.05, 9, 0, 9), m.broken, m.turn + i * 0.4), x, y))
        end
        list[#list + 1] = band
        local inner = r * m.fall
        local room = r - thick - inner - 0.03
        x, y, r = x + m.dx * room * 2, y + m.dy * room * 2, inner
    end
    list[#list + 1] = disc(max(m.eye, r * 0.5), x, y)
    return union(list)
end

function Signs.inline(m, hand)
    local list, y = {}, 0
    for i, world in ipairs(m.worlds) do
        local s, cy = world.size, y - world.size
        local body = Parts.eye({ kind = world.kind, size = world.kind == "ring" and s * 0.93 or s }, 0, cy)
        if i == m.ringed then
            local wide = s + 0.16
            local band = move(function(u, v)
                return abs(sqrt(u * u + (v / 0.28) ^ 2) - wide) * 0.4 - 0.028 * hand.weight
            end, 0, cy, 1, m.tilt)
            body = cut(body, both(grow(band, 0.03), function(_, v) return v - cy end))
            band = both(band, union({ function(_, v) return v - cy end, function(u, v) return 0.03 - body(u, v) end }))
            list[#list + 1] = band
        end
        list[#list + 1] = body
        y = y - s * 2 - m.gap
    end
    local half = -y / 2
    local f = move(union(list), 0, half)
    if m.beside == "side" then
        local arcs = both(ring(half + 0.02, 0.06 * hand.weight), function(_, v) return abs(v) - half * 0.75 end,
            function(u) return 0.3 - abs(u) end)
        f = union({ f, arcs })
    elseif m.beside == "beam" then
        f = union({ f, mirror(poly({ { 0.4, -half * 0.5 }, { 0.47, 0 }, { 0.4, half * 0.5 }, { 0.36, 0 } })) })
    end
    return move(f, 0, 0, 1, m.left and -m.lie or m.lie)
end

return Signs
