--- Trees and shrubs grown once, as branches and sprays of leaves (`TreeImages` draws them; every tree on a planet is
--- one of them, turned and scaled).
---
--- A broadleaf tree's branches compete for the space in its crown (space colonization, Runions, Lane & Prusinkiewicz
--- 2007): points at chance through the crown's envelope, more of them near its surface where the light is; each draws
--- the branch nearest to it (within `reach`) a step toward it, and is gone once one is within `kill`. A branch is as
--- thick as those it bears: r^n = r1^n + r2^n (the pipe model; n 2 to 3). A spruce's stand in whorls round a straight
--- trunk, the longest at its foot. Sprays of leaves sit on the thin branches, turned to the light.
---
--- Lengths are shares of the tree's height; y is up, its foot at the origin.
--- Design: doc/script/planets.md (Woods)
local TreeGrowth = {}

local sqrt, sin, cos, pi, max, min, floor = math.sqrt, math.sin, math.cos, math.pi, math.max, math.min, math.floor

-- The most branches (their pieces) and sprays a tree is kept as, the thickest branches first.
TreeGrowth.MOST = 1024

-- A spray's picture: broad leaves along a twig, small leaflets, needles, a frond's lower half and its upper.
local BROAD, FINE, NEEDLES, FROND, FROND_TIP = 0, 1, 2, 3, 7

-- What grows, in the order of include/terrain_tree_shape's kinds: `middle`, `tall`, `wide` its crown's envelope (its
-- middle's height, half height and half breadth), `flat` how much of the envelope's lower half is missing, `fork` the
-- height the trunk first branches at, `limbs` into how many, `boughs` how many clumps its leaves gather in, `points`
-- how many draw it, `step` a branch's step, `reach` and `kill` in steps, `rise` how much its branches turn up, `trunk`
-- its foot's radius, `spray` a spray's length, `leaf` its picture.
TreeGrowth.KINDS = {
    { name = "broadleaf", seed = 11, middle = 0.62, tall = 0.37, wide = 0.29, flat = 0.25, fork = 0.2,
        limbs = 3, boughs = 17, points = 1900, step = 0.02, reach = 13, kill = 2.2, rise = 0.12,
        trunk = 0.014, spray = 0.075, leaf = BROAD },
    { name = "tall broadleaf", seed = 29, middle = 0.74, tall = 0.25, wide = 0.28, flat = 0.45, fork = 0.46,
        limbs = 4, boughs = 13, points = 1700, step = 0.019, reach = 14, kill = 2.3, rise = 0.18,
        trunk = 0.013, spray = 0.066, leaf = BROAD },
    { name = "spruce", seed = 5, whorls = 34, first = 0.07, wide = 0.17, trunk = 0.011, spray = 0.07, leaf = NEEDLES },
    { name = "pine", seed = 17, middle = 0.73, tall = 0.26, wide = 0.19, flat = 0.1, fork = 0.42,
        leader = true, boughs = 12, points = 1000, step = 0.02, reach = 14, kill = 2.8, rise = 0.05,
        trunk = 0.011, spray = 0.07, leaf = NEEDLES },
    { name = "umbrella", seed = 23, middle = 0.8, tall = 0.15, wide = 0.46, flat = 0.75, fork = 0.24, limbs = 6,
        points = 1600, step = 0.022, reach = 24, kill = 2.4, rise = 0.0, trunk = 0.02, spray = 0.085, leaf = FINE },
    { name = "bush", seed = 31, middle = 0.5, tall = 0.5, wide = 0.55, flat = 0.0, fork = 0.03, stems = 6,
        points = 700, step = 0.035, reach = 12, kill = 2.4, rise = 0.15, trunk = 0.014, spray = 0.2, leaf = BROAD },
    { name = "scrub", seed = 37, middle = 0.52, tall = 0.48, wide = 0.62, flat = 0.1, fork = 0.02, stems = 8,
        points = 420, step = 0.04, reach = 9, kill = 2.6, rise = 0.05, trunk = 0.016, spray = 0.17, leaf = FINE },
    { name = "fern", seed = 41, fronds = 34, wide = 0.8, leaf = FROND },
}

-- Numbers at chance (0..1), the same for a seed on every machine.
local function chances(seed)
    local x = (seed * 48271 + 12345) % 2147483647
    return function()
        x = (x * 16807) % 2147483647
        return x / 2147483647
    end
end

local function unit(x, y, z)
    local l = sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return 0, 1, 0 end
    return x / l, y / l, z / l
end

-- A tree under way: its nodes (`px`.. where, `up` the node each grew from, 0 the first) and its sprays.
local function newTree(kind)
    return { kind = kind, chance = chances(kind.seed), n = 0, px = {}, py = {}, pz = {}, from = {}, sprays = {} }
end

local function addNode(t, x, y, z, from)
    local n = t.n + 1
    t.n, t.px[n], t.py[n], t.pz[n], t.from[n] = n, x, y, z, from
    return n
end

local function addSpray(t, x, y, z, ax, ay, az, nx, ny, nz, length)
    ax, ay, az = unit(ax, ay, az)
    -- Its face square to its axis.
    local d = nx * ax + ny * ay + nz * az
    nx, ny, nz = unit(nx - d * ax, ny - d * ay, nz - d * az)
    t.sprays[#t.sprays + 1] = { x = x, y = y, z = z, ax = ax, ay = ay, az = az, nx = nx, ny = ny, nz = nz,
        length = length, leaf = t.kind.leaf, sky = 1 }
end

-- The trunks up to where they fork.
local function growTrunks(t)
    local kind, chance = t.kind, t.chance
    local stems = kind.stems or 1
    for s = 1, stems do
        local a = 2 * pi * (s + 0.6 * chance()) / stems
        local out = stems > 1 and 0.05 or 0
        local leanX, leanZ = (chance() - 0.5) * 0.12, (chance() - 0.5) * 0.12
        if stems > 1 then leanX, leanZ = 0.5 * cos(a), 0.5 * sin(a) end
        local x, y, z = out * cos(a), 0, out * sin(a)
        local at = addNode(t, x, y, z, 0)
        local top = kind.leader and kind.middle + 0.9 * kind.tall or kind.fork
        while y < top do
            leanX, leanZ = leanX + (chance() - 0.5) * 0.09, leanZ + (chance() - 0.5) * 0.09
            leanX, leanZ = leanX * 0.93, leanZ * 0.93
            local dx, dy, dz = unit(leanX, 1, leanZ)
            x, y, z = x + dx * kind.step, y + dy * kind.step, z + dz * kind.step
            at = addNode(t, x, y, z, at)
        end
        -- Its limbs, on their way out to the crown's edge.
        local limbs = kind.limbs or 0
        for l = 1, limbs do
            local around = 2 * pi * (l + 0.5 * chance()) / limbs
            local far = 0.55 * kind.wide * (0.7 + 0.6 * chance())
            local rise = kind.middle - 0.6 * kind.tall - y
            local wayX, wayY, wayZ = unit(cos(around) * far, rise, sin(around) * far)
            local lx, ly, lz, from = x, y, z, at
            for _ = 1, floor(0.9 * sqrt(far * far + rise * rise) / kind.step) do
                local dx, dy, dz = unit(wayX + 0.5 * (chance() - 0.5), wayY + 0.3 * (chance() - 0.5),
                    wayZ + 0.5 * (chance() - 0.5))
                lx, ly, lz = lx + dx * kind.step, ly + dy * kind.step, lz + dz * kind.step
                from = addNode(t, lx, ly, lz, from)
            end
        end
    end
end

-- The points that draw the branches: `n` of them through the crown.
local function crownPoints(t)
    local kind, chance = t.kind, t.chance
    local x, y, z, n = {}, {}, {}, 0
    -- Its leaves gather in boughs, with gaps between them.
    local boughs = {}
    for k = 1, kind.boughs or 0 do
        local up = 1 - 1.6 * (k - 0.5) / kind.boughs
        local a, ring = 2.39996 * k + 0.6 * chance(), sqrt(1 - up * up)
        local out = 0.62 + 0.24 * chance()
        boughs[k] = { ring * cos(a) * out, up * out, ring * sin(a) * out, 0.3 + 0.14 * chance() }
    end
    local function onBough(ux, uy, uz)
        if #boughs == 0 then return true end
        for k = 1, #boughs do
            local b = boughs[k]
            local dx, dy, dz = ux - b[1], uy - b[2], uz - b[3]
            if dx * dx + dy * dy + dz * dz < b[4] * b[4] then return true end
        end
        return chance() < 0.06
    end
    -- Its crown is no smooth body: boughs lost and grown out here and there.
    local lumps = {}
    for k = 1, 9 do
        local ux, uy, uz = unit(chance() - 0.5, chance() - 0.35, chance() - 0.5)
        lumps[k] = { ux, uy, uz, (chance() - 0.55) * 0.7 }
    end
    while n < kind.points do
        local ux, uy, uz = 2 * chance() - 1, 2 * chance() - 1, 2 * chance() - 1
        local r = sqrt(ux * ux + uy * uy + uz * uz)
        if r <= 1 and r > 1e-3 and uy > -1 + kind.flat and onBough(ux, uy, uz) then
            local out = 1
            for k = 1, #lumps do
                local l = lumps[k]
                local d = max((ux * l[1] + uy * l[2] + uz * l[3]) / r - 0.55, 0) / 0.45
                out = out + l[4] * d * d
            end
            local deep = r ^ (kind.boughs and 0.85 or 0.62) * out / r
            n = n + 1
            x[n], z[n] = ux * deep * kind.wide, uz * deep * kind.wide
            y[n] = kind.middle + min(uy * deep, 1.03) * kind.tall
        end
    end
    return x, y, z, n
end

-- Grows the branches toward the points until none is left that draws one.
local function colonize(t, pause)
    local kind = t.kind
    local x, y, z, n = crownPoints(t)
    local step, reach, kill = kind.step, kind.reach * kind.step, kind.kill * kind.step
    local reach2, kill2 = reach * reach, kill * kill
    local px, py, pz = t.px, t.py, t.pz
    -- Each point's nearest node, and how far it is (squared).
    local near, dist = {}, {}
    for k = 1, n do near[k], dist[k] = 0, math.huge end
    local known = 0
    local sx, sy, sz = {}, {}, {}
    for _ = 1, 160 do
        for node = known + 1, t.n do
            local nx, ny, nz = px[node], py[node], pz[node]
            for k = 1, n do
                local dx, dy, dz = x[k] - nx, y[k] - ny, z[k] - nz
                local d = dx * dx + dy * dy + dz * dz
                if d < dist[k] then near[k], dist[k] = node, d end
            end
            if pause and node % 64 == 0 then pause() end
        end
        known = t.n
        local k = 1
        while k <= n do
            if dist[k] < kill2 then
                x[k], y[k], z[k], near[k], dist[k] = x[n], y[n], z[n], near[n], dist[n]
                n = n - 1
            else
                k = k + 1
            end
        end
        local drawn = {}
        for i = 1, n do
            if dist[i] < reach2 then
                local node = near[i]
                local dx, dy, dz = unit(x[i] - px[node], y[i] - py[node], z[i] - pz[node])
                if not sx[node] then
                    sx[node], sy[node], sz[node] = 0, 0, 0
                    drawn[#drawn + 1] = node
                end
                sx[node], sy[node], sz[node] = sx[node] + dx, sy[node] + dy, sz[node] + dz
            end
        end
        if #drawn == 0 or t.n > 5000 then break end
        for _, node in ipairs(drawn) do
            local dx, dy, dz = unit(sx[node], sy[node], sz[node])
            sx[node] = nil
            -- Bent up, and never at once off the way it came: a branch curves.
            local from = t.from[node]
            if from > 0 then
                local bx, by, bz = unit(px[node] - px[from], py[node] - py[from], pz[node] - pz[from])
                dx, dy, dz = dx + 0.45 * bx, dy + 0.45 * by, dz + 0.45 * bz
            end
            dx, dy, dz = unit(dx + (t.chance() - 0.5) * 0.25, dy + kind.rise, dz + (t.chance() - 0.5) * 0.25)
            addNode(t, px[node] + dx * step, py[node] + dy * step, pz[node] + dz * step, node)
        end
    end
end

-- How thick each node is, from the tips to the foot (a node comes after the one it grew from).
local function thicken(t)
    local n = 2.25
    local bears, sum = {}, {}
    for k = 1, t.n do bears[k], sum[k] = 0, 0 end
    for k = t.n, 1, -1 do
        if bears[k] == 0 then sum[k] = 1 end
        local from = t.from[k]
        if from > 0 then sum[from], bears[from] = sum[from] + sum[k], bears[from] + 1 end
    end
    local most = 0
    for k = 1, t.n do most = max(most, sum[k]) end
    local r = {}
    for k = 1, t.n do
        r[k] = max(t.kind.trunk * (sum[k] / most) ^ (1 / n), 0.0007)
        -- The trunk's foot spreads into its roots.
        if t.from[k] == 0 or t.py[k] < 0.05 then r[k] = r[k] * (1 + 0.8 * math.exp(-70 * t.py[k])) end
    end
    t.r, t.bears, t.weight = r, bears, sum
end

-- Sprays on the thin branches: one on from each tip, others off to its sides on the way there.
local function leafOut(t)
    local kind, chance = t.kind, t.chance
    local cx, cy, cz = 0, kind.middle - 0.35 * kind.tall, 0
    local turn = 0
    for k = 1, t.n do
        local from = t.from[k]
        if from > 0 and t.weight[k] <= 6 then
            local x, y, z = t.px[k], t.py[k], t.pz[k]
            local bx, by, bz = unit(x - t.px[from], y - t.py[from], z - t.pz[from])
            local ox, oy, oz = unit((x - cx) / kind.wide, (y - cy) / kind.tall, (z - cz) / kind.wide)
            local tip = t.bears[k] == 0
            for s = 1, tip and 2 or (t.weight[k] <= 3 and 1 or 0) do
                turn = turn + 2.39996
                -- Off the branch to a side, a little out and up; its face to the light, tilted at chance.
                local wx, wy, wz = cos(turn), 0.35 * sin(1.7 * turn), sin(turn)
                local aside = (tip and s == 1) and 0.35 or 1.15
                local ax, ay, az = bx + aside * wx + 0.35 * ox, by + aside * wy + 0.25 * oy, bz + aside * wz + 0.35 * oz
                local nx, nz = 0.55 * ox + 0.9 * (chance() - 0.5), 0.55 * oz + 0.9 * (chance() - 0.5)
                local ny = 0.9 + 0.35 * oy
                if kind.leaf == NEEDLES then ay = ay + 0.5 end
                addSpray(t, x, y, z, ax, ay, az, nx, ny, nz, kind.spray * (0.75 + 0.5 * chance()))
            end
        end
    end
end

-- The nodes of a spruce's bough.
local BOUGH = 4

-- A spruce: whorls of boughs round a straight trunk, bent down at its foot and up at its top, sprays along both sides.
local function growSpruce(t)
    local kind, chance = t.kind, t.chance
    local trunk = {}
    local steps = 40
    for k = 0, steps do trunk[k] = addNode(t, 0, k / steps, 0, k > 0 and trunk[k - 1] or 0) end
    local turn = 0
    for w = 1, kind.whorls do
        local f = (w - 1) / (kind.whorls - 1)
        local y0 = kind.first + (0.965 - kind.first) * f ^ 0.92
        local count = 5 + floor(2 * chance())
        for b = 1, count do
            local y = y0 + 0.018 * (chance() - 0.5)
            local a = turn + 2 * pi * (b + 0.5 * (chance() - 0.5)) / count
            -- Longest a little over its foot, where the lowest have lost their light.
            local long = kind.wide * (1 - y) ^ 0.82 * (0.72 + 0.45 * chance()) * min(1, 0.6 + 3.5 * (y - kind.first))
            long = max(long, 0.02)
            local fall = -0.5 + 1.15 * y + 0.2 * (chance() - 0.5)
            local x, z, yy = 0, 0, y
            local at = trunk[min(steps, floor(y * steps + 0.5))]
            for p = 1, BOUGH do
                local s = p / BOUGH
                local slope = fall + 0.55 * s * s
                local dx, dy, dz = unit(cos(a), slope, sin(a))
                local l = long / BOUGH
                x, yy, z = x + dx * l, yy + dy * l, z + dz * l
                at = addNode(t, x, yy, z, at)
                local size = kind.spray * (0.55 + 0.6 * (1 - y)) * (0.85 + 0.3 * chance())
                if p == BOUGH then
                    addSpray(t, x, yy, z, dx, dy - 0.1, dz, 0, 1, 0.2 * (chance() - 0.5), size)
                end
                -- To both sides, hanging off the bough.
                for side = -1, 1, 2 do
                    if long > 0.035 or p % 2 == 0 then
                        addSpray(t, x - 0.5 * dx * l, yy - 0.5 * dy * l, z - 0.5 * dz * l,
                            dx * 0.75 - side * sin(a) * 0.8, dy - 0.3, dz * 0.75 + side * cos(a) * 0.8,
                            0.5 * (chance() - 0.5), 1, 0.5 * (chance() - 0.5), size * (1.05 - 0.3 * s))
                    end
                end
            end
        end
        turn = turn + 0.7
    end
end

-- A fern: fronds from one foot, the outer ones low, each of two pieces: up and out, then over. A piece and the next
-- stay in turn, so a fern drawn with fewer has fewer fronds.
local function growFern(t)
    local kind, chance = t.kind, t.chance
    for k = 1, kind.fronds do
        local a = 2.39996 * k
        local up = 0.55 + 1.3 * ((13 * k) % kind.fronds) / kind.fronds + 0.3 * chance()
        local ax, ay, az = unit(cos(a), up, sin(a))
        local long = 0.42 + 0.18 * chance()
        local x, z = 0.02 * cos(a), 0.02 * sin(a)
        addSpray(t, x, 0, z, ax, ay, az, -up * cos(a), 1, -up * sin(a), long)
        local over = up - 1.1 - 0.4 * chance()
        x, z = x + 0.97 * long * ax, z + 0.97 * long * az
        addSpray(t, x, 0.97 * long * ay, z, cos(a), over, sin(a), -over * cos(a), 1, -over * sin(a), long)
        t.sprays[#t.sprays].leaf = FROND_TIP
    end
end

-- How much of the sky each spray sees through the others: the leaves passed on five ways up, by a grid of them.
local function shade(t)
    local N, cell = 20, 1.3 / 20
    local grid = {}
    local function at(x, y, z)
        return floor((x + 0.65) / cell) + N * (floor((z + 0.65) / cell) + N * floor((y + 0.05) / cell))
    end
    for _, s in ipairs(t.sprays) do
        local h = 0.5 * s.length
        local c = at(s.x + s.ax * h, s.y + s.ay * h, s.z + s.az * h)
        grid[c] = (grid[c] or 0) + 0.35 * s.length * s.length / (cell * cell)
    end
    local ways = { { 0, 1, 0 }, { 0.75, 0.66, 0 }, { -0.75, 0.66, 0 }, { 0, 0.66, 0.75 }, { 0, 0.66, -0.75 } }
    for _, s in ipairs(t.sprays) do
        local seen = 0
        local h = 0.5 * s.length
        for _, w in ipairs(ways) do
            local x, y, z, passed = s.x + s.ax * h, s.y + s.ay * h, s.z + s.az * h, 0
            for _ = 1, 8 do
                x, y, z = x + w[1] * cell, y + w[2] * cell, z + w[3] * cell
                passed = passed + (grid[at(x, y, z)] or 0)
            end
            seen = seen + math.exp(-0.5 * passed)
        end
        s.sky = seen / #ways
    end
end

-- Its branches' pieces, each two or three of its steps in one where it does not fork, the thickest first.
local function pieces(t)
    local list = {}
    local long = t.n > 1600 and 3 or 2
    local count, first = {}, {}
    for k = 1, t.n do
        local from = t.from[k]
        if from == 0 then
            count[k], first[k] = 0, k
        else
            local open = t.bears[from] == 1 and count[from] < long and count[from] > 0
            count[k] = open and count[from] + 1 or 1
            first[k] = open and first[from] or from
            local ends = t.bears[k] ~= 1 or count[k] >= long
            if ends then
                local a = first[k]
                list[#list + 1] = { ax = t.px[a], ay = t.py[a], az = t.pz[a], ra = min(t.r[a], 1.35 * t.r[k] + 0.0006),
                    bx = t.px[k], by = t.py[k], bz = t.pz[k], rb = t.r[k] }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.rb ~= b.rb then return a.rb > b.rb end
        return a.ay < b.ay
    end)
    for k = TreeGrowth.MOST + 1, #list do list[k] = nil end
    return list
end

---A tree of the kind `k` (1 on, `KINDS`), grown.
---@param k integer
---@param pause fun()|nil called now and then while it grows
---@return { branches: table[], sprays: table[], radius: number } # its branches' pieces { ax, ay, az, ra, bx, by, bz,
--- rb }, the thickest first; its sprays { x, y, z, ax, ay, az (its axis), nx, ny, nz (its face), length, leaf, sky (the
--- share of the sky it sees) } in an order at chance; the radius of the ball round (0, 0.5, 0) it all lies in
function TreeGrowth.grow(k, pause)
    local kind = TreeGrowth.KINDS[k]
    local t = newTree(kind)
    if kind.whorls then
        growSpruce(t)
        thicken(t)
        -- A spruce's trunk tapers evenly to its top.
        for n = 1, 41 do t.r[n] = kind.trunk * (1 - t.py[n]) ^ 0.9 * (1 + 0.8 * math.exp(-70 * t.py[n])) + 0.0008 end
        -- And each bough to its tip: `BOUGH` nodes, one after another.
        for n = 42, t.n do t.r[n] = 0.0017 * (1 - 0.85 * ((n - 42) % BOUGH + 1) / BOUGH) end
    elseif kind.fronds then
        growFern(t)
        t.r, t.bears, t.weight = {}, {}, {}
    else
        growTrunks(t)
        colonize(t, pause)
        thicken(t)
        leafOut(t)
    end
    if pause then pause() end
    shade(t)
    local sprays, chance = t.sprays, t.chance
    for i = kind.fronds and 0 or #sprays, 2, -1 do
        local j = 1 + floor(chance() * i)
        if j <= i then sprays[i], sprays[j] = sprays[j], sprays[i] end
    end
    -- More than are kept: those kept larger, for as much of a crown.
    local most = TreeGrowth.MOST
    if #sprays > most then
        local wider = sqrt(#sprays / most)
        for i = #sprays, most + 1, -1 do sprays[i] = nil end
        for _, s in ipairs(sprays) do s.length = s.length * wider end
    end
    local branches = pieces(t)
    local radius = 0.5
    for _, s in ipairs(sprays) do
        local x, y, z = s.x + s.ax * s.length, s.y + s.ay * s.length - 0.5, s.z + s.az * s.length
        radius = max(radius, sqrt(x * x + y * y + z * z) + 0.25 * s.length)
    end
    if pause then pause() end
    return { branches = branches, sprays = sprays, radius = radius }
end

return TreeGrowth
