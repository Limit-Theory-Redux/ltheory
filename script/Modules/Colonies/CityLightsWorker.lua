-- Worker script of a settlement's lights (`CityLights`, doc/script/colonies.md "City lights"): its streets
-- grown as a road graph out of its centre the way a city grows (after Parish & Müller's and Elinder's
-- growth: roads extend a segment at a time, avenues outward along its highways and toward the denser
-- ground, collectors branching off them and local streets off those, each ending where it meets a road
-- or joining a crossing near its end), then the lamps along them baked into a light map: the light a
-- settlement shows from above at night, as astronauts photograph it (sodium on avenues, whiter on local
-- streets, the brightest downtown, dark where no road goes: parks, yards, the countryside).
--
-- It is grown on its world's ground: streets stop at the shore, keep off steep slopes and climb gently,
-- and the built-up area its people need spreads along the coast and up the valleys where water and
-- hills take part of it.
--
-- Task: { seed, radius (km: its built-up edge), decay (km: its density's decay length), culture (0
--         sprawl, 1 compact, 2 dense), bearings (radians: its highways' directions out of it), centres
--         ({ x, y, decay, weight }: km, its other centres' places and density, against its own), size
--         (texels a side), extent (km: the map's half-width), path (where the map is written),
--         ground (nil: flat land; else its heights, `PlanetHeight`'s patch over a face of its world's
--         cube: { heights (n * n, row-major, 0.5 the sea's level), n, rect { x, y, w, h } over the face's
--         uv, look, right, up (the face's axes), c, e, f (its centre's unit direction and its streets'
--         axes), radius (the world's, km), relief (km of height per unit), sea (whether it has one) }) }
-- Its streets are written to `path .. ".roads"`: a float32 seven-tuple each, its ends (km in its streets'
-- frame) and their ground's height (km above the sea): ax, ay, ah, bx, by, bh, then its tier (1 an
-- avenue, 2 a collector, 3 a local street). The result: { light (its total, unit-light km², for the
-- shader to keep its light the same from afar), streets (how many) }.
-- The map is written to `path`: size * size texels, row by row, four bytes each: its sodium light and
-- its white light (`LIGHT_SCALE` per unit), the distance to the nearest road (0..255 over `ROAD_REACH_KM`)
-- and that road's class (255 an avenue, 170 a collector, 85 a local street, 0 none in reach).
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

local WorkerFunction = require("Core.Util.WorkerFunction")
local ffi = require("ffi")

-- Per culture, per tier (avenue, collector, local street): segment length (km), the most it turns at a
-- step (degrees; Elinder's grid, normal and chaotic presets), how likely a road of the next tier
-- branches off at each side at a step. Streets fill the built-up area evenly (a city's streets are
-- about as dense at its edge as downtown; its people and its light are not); avenues run on a little
-- past its edge.
local TIERS = {
    [0] = {
        { len = 0.8, turn = 2, branch = 0.9 },
        { len = 0.4, turn = 0, branch = 0.95 },
        { len = 0.13, turn = 0, branch = 0.25 },
    },
    [1] = {
        { len = 0.6, turn = 12, branch = 0.8 },
        { len = 0.3, turn = 5, branch = 0.95 },
        { len = 0.11, turn = 4, branch = 0.25 },
    },
    [2] = {
        { len = 0.5, turn = 25, branch = 0.7 },
        { len = 0.25, turn = 12, branch = 0.9 },
        { len = 0.09, turn = 10, branch = 0.3 },
    },
}
-- The band its streets thin out over, in shares of its edge's distance (`inside`: 1 at the centre, 0
-- on the edge): all kept above `FRAY_IN`, none past `FRAY_OUT`.
local FRAY_IN, FRAY_OUT = 0.3, -0.45
-- Lights out in the countryside round it (farms, hamlets, roadside): per km² at its edge, falling off
-- over this share of its radius, and how many of them come in hamlets.
local RURAL_PER_KM2, RURAL_FALLOFF, HAMLET_SHARE = 1.5, 0.35, 0.4

local function smoothstep(e0, e1, x)
    local t = math.max(0, math.min(1, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
end

-- How likely a street goes on across a road it meets (a grid's streets run through), per culture.
local THROUGH = { [0] = 0.9, [1] = 0.6, [2] = 0.3 }
-- Candidate headings an avenue weighs at each step.
local HEADINGS = 7
-- The most segments a settlement grows.
local MAX_SEGMENTS = 60000
-- Lamps: their spacing along a road (km) and each one's light, per tier; how much whiter than sodium
-- each tier is lit (avenues sodium, local streets mostly white LED), and downtown, how much brighter.
local LAMP_KM = 0.035
local LAMP_LIGHT = { 3.0, 1.8, 0.75 }
local LAMP_WHITE = { 0.1, 0.15, 0.45 }
local DOWNTOWN = 1.5
-- Lights off the streets (yards, buildings, car parks), per km² at the centre's density.
local LOT_LIGHT = 0.4
-- The map's bytes per unit of light per texel, and the farthest distance from a road it holds (km).
local LIGHT_SCALE = 12
local ROAD_REACH_KM = 0.1

-- The steepest grade (rise per run) each tier climbs, and the slope past which no one builds.
local GRADE = { 0.08, 0.12, 0.16 }
local SLOPE_BUILT, SLOPE_NONE = 0.12, 0.3
-- How far the built-up area may spread past its edge where water and slopes take its land (the area
-- its people need stays about the same), at most.
local SPREAD_MAX = 2.2

local function rng(seed)
    local s = (math.floor(seed) % 2147483646) + 1
    return function()
        s = (s * 48271) % 2147483647
        return s / 2147483647
    end
end

-- A smooth random function of the angle round the centre: `n` harmonics, values about -1..1.
local function angular(random, n)
    local amps, phases = {}, {}
    for k = 1, n do
        amps[k] = (random() * 2 - 1) / k
        phases[k] = random() * 2 * math.pi
    end
    return function(theta)
        local v = 0
        for k = 1, n do v = v + amps[k] * math.cos(k * theta + phases[k]) end
        return v
    end
end

-- Its ground, resampled from its height patch to a grid over its map: at (x, y) km in its streets'
-- frame, the height (km above the sea), whether it is under water, and how fit it is to build on (1 flat
-- land, 0 water or too steep).
local function ground(task)
    local gr = task.ground
    if not gr then
        return function() return 0, false, 1 end
    end
    local g, extent, R = gr.n, task.extent, gr.radius
    local cell = 2 * extent / g
    local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
    local heights, n, rect = gr.heights, gr.n, gr.rect
    local function patch(x, y)
        local d = {
            gr.c[1] + (gr.e[1] * x + gr.f[1] * y) / R,
            gr.c[2] + (gr.e[2] * x + gr.f[2] * y) / R,
            gr.c[3] + (gr.e[3] * x + gr.f[3] * y) / R,
        }
        local t = dot(d, gr.look)
        local u = (dot(d, gr.right) / t + 1) * 0.5
        local v = (-dot(d, gr.up) / t + 1) * 0.5
        local fi = (u - rect.x) / rect.w * n - 0.5
        local fj = (v - rect.y) / rect.h * n - 0.5
        local i, j = math.floor(fi), math.floor(fj)
        local tx, ty = fi - i, fj - j
        local function at(a, b)
            a, b = math.max(0, math.min(n - 1, a)), math.max(0, math.min(n - 1, b))
            return heights[b * n + a + 1]
        end
        return (at(i, j) * (1 - tx) + at(i + 1, j) * tx) * (1 - ty)
            + (at(i, j + 1) * (1 - tx) + at(i + 1, j + 1) * tx) * ty
    end
    local h = {}
    for j = 0, g - 1 do
        for i = 0, g - 1 do
            h[j * g + i] = (patch((i + 0.5) * cell - extent, (j + 0.5) * cell - extent) - 0.5) * gr.relief
        end
    end
    local wet, fit = {}, {}
    for j = 0, g - 1 do
        for i = 0, g - 1 do
            local k = j * g + i
            local dx = (h[j * g + math.min(g - 1, i + 1)] - h[j * g + math.max(0, i - 1)]) / (2 * cell)
            local dy = (h[math.min(g - 1, j + 1) * g + i] - h[math.max(0, j - 1) * g + i]) / (2 * cell)
            local slope = math.sqrt(dx * dx + dy * dy)
            wet[k] = gr.sea and h[k] <= 0
            fit[k] = wet[k] and 0 or 1 - math.max(0, math.min(1, (slope - SLOPE_BUILT) / (SLOPE_NONE - SLOPE_BUILT)))
        end
    end
    return function(x, y)
        local fi, fj = (x + extent) / cell - 0.5, (y + extent) / cell - 0.5
        local i = math.max(0, math.min(g - 2, math.floor(fi)))
        local j = math.max(0, math.min(g - 2, math.floor(fj)))
        local tx, ty = math.max(0, math.min(1, fi - i)), math.max(0, math.min(1, fj - j))
        local k = j * g + i
        local height = (h[k] * (1 - tx) + h[k + 1] * tx) * (1 - ty) + (h[k + g] * (1 - tx) + h[k + g + 1] * tx) * ty
        local near = (ty < 0.5 and 0 or g) + (tx < 0.5 and 0 or 1)
        local f = (fit[k] * (1 - tx) + fit[k + 1] * tx) * (1 - ty) + (fit[k + g] * (1 - tx) + fit[k + g + 1] * tx) * ty
        return height, gr.sea and height <= 0 or wet[k + near], f
    end
end

-- Where the settlement is built: its density (1 at the centre), its edge ragged round it and drawn out
-- along its highways; parks and yards, unbuilt patches inside it.
local function shape(task, random, at)
    local radius, decay = task.radius, task.decay
    local rag = angular(random, 6)
    local bearings = task.bearings or {}
    -- Parks, yards and rail lands: blocks of a few hundred metres, some long and thin.
    local parks = {}
    local area = math.pi * radius * radius
    for _ = 1, math.floor(area / 10) do
        local r = radius * math.sqrt(random()) * 0.95
        local a = random() * 2 * math.pi
        local w = 0.15 + random() * random() * 1.2 * math.min(1, radius / 4)
        local h = w * (0.3 + random() * (random() < 0.2 and 3 or 1))
        parks[#parks + 1] = { x = r * math.cos(a), y = r * math.sin(a), w = w, h = h, a = random() * math.pi }
    end
    local fray = angular(random, 24)
    local function edge0(theta)
        local e = radius * (0.85 + 0.45 * rag(theta) + 0.15 * fray(theta))
        for _, b in ipairs(bearings) do
            local d = math.abs((theta - b + math.pi) % (2 * math.pi) - math.pi)
            e = math.max(e, radius * (1 + 0.8 * math.exp(-(d / 0.07) ^ 2)))
        end
        return e
    end
    -- Where water and slopes take part of its land, it spreads further on the land it has: the land it
    -- lacks within its edge (its people need about as much as ever) is taken past its edge where there is
    -- land there (along a coast, up a valley), never past `SPREAD_MAX` of it or the map.
    local BINS = 48
    local spread, need, got, beyond = {}, {}, {}, {}
    local lacking, offered = 0, 0
    for b = 0, BINS - 1 do
        local theta = (b + 0.5) / BINS * 2 * math.pi
        local c, s = math.cos(theta), math.sin(theta)
        local e0 = edge0(theta)
        local step = e0 / 24
        need[b], got[b] = 0, 0
        for k = 1, 24 do
            local r = k * step
            local _, _, f = at(r * c, r * s)
            need[b], got[b] = need[b] + r, got[b] + r * f
        end
        local _, _, f = at(e0 * 1.1 * c, e0 * 1.1 * s)
        beyond[b] = f
        lacking, offered = lacking + need[b] - got[b], offered + f * need[b]
    end
    for b = 0, BINS - 1 do
        local theta = (b + 0.5) / BINS * 2 * math.pi
        local c, s = math.cos(theta), math.sin(theta)
        local e0 = edge0(theta)
        local step = e0 / 24
        -- Its share of what is lacking, by the land past its edge.
        local target = got[b] + (offered > 0 and lacking * beyond[b] * need[b] / offered or 0)
        local limit = math.min(SPREAD_MAX * e0, task.extent * 0.95)
        local r, sum = 0, 0
        while r < limit and (sum < target or r < e0) do
            r = r + step
            local _, _, f = at(r * c, r * s)
            sum = sum + r * f
        end
        spread[b] = r / e0
    end
    local function stretch(theta)
        local fb = (theta / (2 * math.pi)) * BINS - 0.5
        local b0 = math.floor(fb)
        local t = fb - b0
        -- Smoothly between neighbouring directions (the edge stays one shape).
        local a = spread[b0 % BINS] * (1 - t) + spread[(b0 + 1) % BINS] * t
        local m = (spread[(b0 - 1) % BINS] + spread[(b0 + 2) % BINS]) * 0.5
        return 0.7 * a + 0.3 * m
    end
    local function edge(theta)
        return edge0(theta) * stretch(theta % (2 * math.pi))
    end
    -- Its density, and how far inside its edge a point is (as a share of the edge's distance: 1 at
    -- the centre, 0 on the edge, below outside).
    local centres = task.centres or {}
    local function density(x, y)
        local _, wet, f = at(x, y)
        -- Water is never built on; a slope only thinly, and its streets thin out sooner.
        if wet then return 0, -1 end
        local r = math.sqrt(x * x + y * y)
        local e = edge(math.atan(y, x))
        local inside = 1 - r / e - 1.2 * (1 - f)
        if r > e then return f * 0.25 * math.exp(-r / decay) * math.max(0, 1 + 2 * (1 - r / e)), inside end
        local d = math.exp(-r / decay)
        for _, c in ipairs(centres) do
            local dc = math.sqrt((x - c.x) ^ 2 + (y - c.y) ^ 2)
            d = math.max(d, math.min(1, c.weight) * math.exp(-dc / c.decay))
        end
        return f * d * math.min(1, (e - r) / (0.15 * radius)), inside
    end
    local function park(x, y)
        for _, p in ipairs(parks) do
            local dx, dy = x - p.x, y - p.y
            local c, s = math.cos(p.a), math.sin(p.a)
            if math.abs(dx * c + dy * s) < p.w and math.abs(dy * c - dx * s) < p.h then return true end
        end
        return false
    end
    return density, park
end

local function grow(task, density, park, random, at)
    local tiers = TIERS[task.culture] or TIERS[1]
    local segs = {}
    local cell = 0.25
    local hash = {}
    local function addToHash(i, s)
        for gx = math.floor(math.min(s.ax, s.bx) / cell), math.floor(math.max(s.ax, s.bx) / cell) do
            for gy = math.floor(math.min(s.ay, s.by) / cell), math.floor(math.max(s.ay, s.by) / cell) do
                local k = gx * 65536 + gy
                local list = hash[k]
                if not list then list = {} hash[k] = list end
                list[#list + 1] = i
            end
        end
    end
    local function nearby(x, y, fn)
        local gx, gy = math.floor(x / cell), math.floor(y / cell)
        for dx = -1, 1 do
            for dy = -1, 1 do
                local list = hash[(gx + dx) * 65536 + gy + dy]
                if list then
                    for _, i in ipairs(list) do fn(segs[i]) end
                end
            end
        end
    end
    local function cross(ax, ay, bx, by, cx, cy, dx, dy)
        local rx, ry, sx, sy = bx - ax, by - ay, dx - cx, dy - cy
        local den = rx * sy - ry * sx
        if math.abs(den) < 1e-12 then return nil end
        local t = ((cx - ax) * sy - (cy - ay) * sx) / den
        local u = ((cx - ax) * ry - (cy - ay) * rx) / den
        if t > 1e-4 and t <= 1 and u >= 0 and u <= 1 then return t end
        return nil
    end
    -- The queue: by time, then tier (avenues first).
    local queue, head = {}, 1
    local buckets = {}
    local function push(p)
        local key = p.t * 4 + p.tier
        local b = buckets[key]
        if not b then
            b = {}
            buckets[key] = b
            queue[#queue + 1] = key
            table.sort(queue, function(a, c) return a < c end)
        end
        b[#b + 1] = p
    end
    local function pop()
        while #queue > 0 do
            local key = queue[1]
            local b = buckets[key]
            if #b > 0 then return table.remove(b) end
            table.remove(queue, 1)
            buckets[key] = nil
        end
        return nil
    end
    -- Avenues start out of the centre along its highways, and a few more round it.
    local starts = {}
    for _, b in ipairs(task.bearings or {}) do starts[#starts + 1] = b end
    local extra = task.culture == 2 and 6 or 4
    local base = random() * 2 * math.pi
    for k = 0, extra - 1 do starts[#starts + 1] = base + k * 2 * math.pi / extra end
    for _, a in ipairs(starts) do push({ t = 0, x = 0, y = 0, a = a, tier = 1, step = 0 }) end
    while #segs < MAX_SEGMENTS do
        local p = pop()
        if not p then break end
        local tier = tiers[p.tier]
        local len = tier.len
        local turn = math.rad(tier.turn)
        local a = p.a
        if p.tier == 1 then
            local best = -math.huge
            local out = math.atan(p.y, p.x)
            local far = p.x * p.x + p.y * p.y > 1e-6
            local h0 = at(p.x, p.y)
            for h = 0, HEADINGS - 1 do
                local try = p.a + turn * (2 * h / (HEADINGS - 1) - 1)
                local d = density(p.x + math.cos(try) * len * 3, p.y + math.sin(try) * len * 3)
                local h1, wet = at(p.x + math.cos(try) * len, p.y + math.sin(try) * len)
                -- Toward the denser ground and outward, round water and up the gentlest way.
                local score = d * (0.75 + 0.25 * random()) + (far and 0.3 * math.cos(try - out) or 0)
                    - 4 * math.abs(h1 - h0) / len - (wet and 10 or 0)
                if score > best then best, a = score, try end
            end
        else
            -- A street keeps to the heading it set out on, wiggling within its turn.
            a = (p.base or p.a) + turn * (2 * random() - 1)
        end
        local bx, by = p.x + math.cos(a) * len, p.y + math.sin(a) * len
        local ha = at(p.x, p.y)
        local hb, wet = at(bx, by)
        local _, wetMid = at((p.x + bx) * 0.5, (p.y + by) * 0.5)
        if wet or wetMid then
            -- To the shore and no further.
            local lo, hi = 0, wetMid and 0.5 or 1
            for _ = 1, 6 do
                local m = (lo + hi) * 0.5
                local _, w = at(p.x + (bx - p.x) * m, p.y + (by - p.y) * m)
                if w then hi = m else lo = m end
            end
            if lo * len < 0.3 * len then goto continue end
            bx, by = p.x + (bx - p.x) * lo, p.y + (by - p.y) * lo
            hb = at(bx, by)
        end
        if math.abs(hb - ha) > GRADE[p.tier] * len * (wet and 1.5 or 1) then goto continue end
        local d, inside = density(bx, by)
        -- Past its inner edge its streets thin out step by step (the built-up area frays into suburbs and
        -- the countryside over a broad band, as night photographs show), avenues running on furthest.
        local keep = p.tier == 1 and inside > -0.6
            or p.tier > 1 and random() < smoothstep(FRAY_OUT, FRAY_IN, inside) and not park(bx, by)
        local open = keep
        if open then
            local cut, ends, taken = 1, false, false
            local ux, uy = math.cos(a), math.sin(a)
            nearby(bx, by, function(s)
                local t = cross(p.x, p.y, bx, by, s.ax, s.ay, s.bx, s.by)
                if t and t < cut then cut, ends = t, true end
                -- A road already there, along the same way: this one would run on top of it.
                local sx, sy = s.bx - s.ax, s.by - s.ay
                local sl = math.sqrt(sx * sx + sy * sy)
                if sl > 1e-9 and math.abs(ux * sy - uy * sx) < 0.2 * sl then
                    local q = math.max(0, math.min(1, ((bx - s.ax) * sx + (by - s.ay) * sy) / (sl * sl)))
                    local ex, ey = bx - s.ax - sx * q, by - s.ay - sy * q
                    if ex * ex + ey * ey < (0.3 * len) ^ 2 then taken = true end
                end
            end)
            if taken then goto continue end
            if cut < 1 and p.tier > 1 and random() < (THROUGH[task.culture] or 0.5) then
                -- On across it: the crossing is a junction of both.
                ends = false
            elseif cut < 1 then
                bx, by = p.x + (bx - p.x) * cut, p.y + (by - p.y) * cut
            else
                local snap = 0.45 * len
                local nx, ny, nd
                nearby(bx, by, function(s)
                    for e = 0, 1 do
                        local ex, ey = e == 0 and s.ax or s.bx, e == 0 and s.ay or s.by
                        local dd = math.sqrt((ex - bx) ^ 2 + (ey - by) ^ 2)
                        if dd < snap and (not nd or dd < nd) and (ex ~= p.x or ey ~= p.y) then
                            nx, ny, nd = ex, ey, dd
                        end
                    end
                end)
                if nx then bx, by, ends = nx, ny, true end
            end
            local s = { ax = p.x, ay = p.y, bx = bx, by = by, tier = p.tier }
            segs[#segs + 1] = s
            addToHash(#segs, s)
            if wet or wetMid then ends = true end
            if not ends then
                push({ t = p.t + 1, x = bx, y = by, a = a, base = p.base or (p.tier > 1 and p.a or nil),
                    tier = p.tier, step = p.step + 1 })
                -- Roads of the next tier off it at right angles (local streets also off each other: the
                -- cross streets of their blocks).
                local child = math.min(3, p.tier + 1)
                for side = -1, 1, 2 do
                    if random() < tier.branch * (0.7 + 0.3 * math.min(1, d * 4)) then
                        local h = (p.base or a) + side * math.pi / 2
                        -- A sprawling city's streets keep to one grid (its section lines), whichever
                        -- avenue they leave.
                        if task.culture == 0 then h = math.floor(h / (math.pi / 2) + 0.5) * math.pi / 2 end
                        push({ t = p.t + (child == 2 and 3 or 1), x = bx, y = by, a = h, base = h, tier = child,
                            step = 0 })
                    end
                end
            end
        end
        ::continue::
    end
    return segs
end

-- The lamps along the roads and the lights off them, baked into the map (light per texel, splatted
-- bilinearly), and each texel's nearest road.
local function bake(task, segs, density, park, random, at)
    local n, extent = task.size, task.extent
    local texel = 2 * extent / n
    local sodium = ffi.new("float[?]", n * n)
    local white = ffi.new("float[?]", n * n)
    local dist = ffi.new("float[?]", n * n)
    local class = ffi.new("uint8_t[?]", n * n)
    for i = 0, n * n - 1 do dist[i] = ROAD_REACH_KM end
    local total = 0
    local function splat(x, y, s, w)
        local fx, fy = (x + extent) / texel - 0.5, (y + extent) / texel - 0.5
        local ix, iy = math.floor(fx), math.floor(fy)
        local tx, ty = fx - ix, fy - iy
        for dy = 0, 1 do
            for dx = 0, 1 do
                local i, j = ix + dx, iy + dy
                if i >= 0 and j >= 0 and i < n and j < n then
                    local k = (dx == 1 and tx or 1 - tx) * (dy == 1 and ty or 1 - ty)
                    sodium[j * n + i] = sodium[j * n + i] + s * k
                    white[j * n + i] = white[j * n + i] + w * k
                end
            end
        end
        total = total + s + w
    end
    local reach = math.ceil(ROAD_REACH_KM / texel) + 1
    for _, s in ipairs(segs) do
        local dx, dy = s.bx - s.ax, s.by - s.ay
        local len = math.sqrt(dx * dx + dy * dy)
        -- Lamps every LAMP_KM, starting at a random offset.
        local t = random() * LAMP_KM
        while t < len do
            local x, y = s.ax + dx * t / len, s.ay + dy * t / len
            local d, inside = density(x, y)
            -- Out in the country a road is lit only near the town (an avenue past its edge dims out).
            local lit = s.tier == 1 and smoothstep(-0.5, 0.2, inside) or 1
            local light = lit * LAMP_LIGHT[s.tier] * (1 + DOWNTOWN * d * d) * (0.6 + 0.8 * random())
            local w = math.min(1, LAMP_WHITE[s.tier] + 0.3 * d)
            if random() < 0.9 then splat(x, y, light * (1 - w), light * w) end
            t = t + LAMP_KM
        end
        -- The nearest road.
        local i0 = math.max(0, math.floor((math.min(s.ax, s.bx) + extent) / texel) - reach)
        local i1 = math.min(n - 1, math.floor((math.max(s.ax, s.bx) + extent) / texel) + reach)
        local j0 = math.max(0, math.floor((math.min(s.ay, s.by) + extent) / texel) - reach)
        local j1 = math.min(n - 1, math.floor((math.max(s.ay, s.by) + extent) / texel) + reach)
        local l2 = math.max(len * len, 1e-12)
        local cls = ({ 255, 170, 85 })[s.tier]
        for j = j0, j1 do
            local y = (j + 0.5) * texel - extent
            for i = i0, i1 do
                local x = (i + 0.5) * texel - extent
                local u = math.max(0, math.min(1, ((x - s.ax) * dx + (y - s.ay) * dy) / l2))
                local ex, ey = x - s.ax - dx * u, y - s.ay - dy * u
                local dd = math.sqrt(ex * ex + ey * ey)
                local k = j * n + i
                if dd < dist[k] or (dd < dist[k] + 0.3 * texel and cls > class[k]) then
                    dist[k], class[k] = math.min(dd, dist[k]), math.max(cls, class[k])
                end
            end
        end
    end
    -- Lights off the streets: scattered points, more where it is denser, none in parks.
    local count = math.floor(LOT_LIGHT * (2 * extent) ^ 2 / (LAMP_KM * LAMP_KM) * 0.02)
    for _ = 1, count do
        local x, y = (random() * 2 - 1) * extent, (random() * 2 - 1) * extent
        local d = density(x, y)
        if d > 0 and not park(x, y) and random() < d then
            local light = 0.5 * (0.5 + random())
            splat(x, y, light * 0.5, light * 0.5)
        end
    end
    -- The countryside: lone lights and hamlets round it, thinning out away from its edge.
    local radius = task.radius
    local rural = math.floor(RURAL_PER_KM2 * (2 * extent) ^ 2)
    for _ = 1, rural do
        local x, y = (random() * 2 - 1) * extent, (random() * 2 - 1) * extent
        local _, inside = density(x, y)
        local out = math.max(0, -inside) * math.sqrt(x * x + y * y) / math.max(1e-6, 1 - inside)
        if inside < 0.1 and random() < math.exp(-out / (RURAL_FALLOFF * radius)) then
            local _, wet, f = at(x, y)
        local houses = (wet or random() > f) and 0
            or random() < HAMLET_SHARE and math.floor(3 + random() * 10) or 1
            for _ = 1, houses do
                local hx, hy = x + (random() - 0.5) * 0.25, y + (random() - 0.5) * 0.25
                local light = 0.6 * (0.4 + random())
                local _, w = at(hx, hy)
                if not w then splat(hx, hy, light * 0.6, light * 0.4) end
            end
        end
    end
    local out = ffi.new("uint8_t[?]", n * n * 4)
    for k = 0, n * n - 1 do
        out[4 * k] = math.min(255, math.floor(sodium[k] * LIGHT_SCALE + 0.5))
        out[4 * k + 1] = math.min(255, math.floor(white[k] * LIGHT_SCALE + 0.5))
        out[4 * k + 2] = math.floor(math.min(1, dist[k] / ROAD_REACH_KM) * 255 + 0.5)
        out[4 * k + 3] = dist[k] < ROAD_REACH_KM and class[k] or 0
    end
    local file = assert(io.open(task.path, "wb"))
    file:write(ffi.string(out, n * n * 4))
    file:close()
    -- Its streets, for what is built along them up close.
    local roads = ffi.new("float[?]", math.max(1, #segs * 7))
    for i, s in ipairs(segs) do
        local k = (i - 1) * 7
        roads[k], roads[k + 1], roads[k + 2] = s.ax, s.ay, (at(s.ax, s.ay))
        roads[k + 3], roads[k + 4], roads[k + 5] = s.bx, s.by, (at(s.bx, s.by))
        roads[k + 6] = s.tier
    end
    file = assert(io.open(task.path .. ".roads", "wb"))
    file:write(ffi.string(roads, #segs * 7 * 4))
    file:close()
    return { light = total, streets = #segs }
end

Run = WorkerFunction.Create(function(task)
    local random = rng(task.seed)
    local at = ground(task)
    local density, park = shape(task, random, at)
    local segs = grow(task, density, park, random, at)
    return bake(task, segs, density, park, random, at)
end)
