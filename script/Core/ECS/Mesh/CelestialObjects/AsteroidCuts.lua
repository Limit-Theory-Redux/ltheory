--- The cut an asteroid base stands in: a pit dug straight down into the rock with a level floor and steep walls,
--- stepped back in benches as an open mine's are. Its outline is a rounded rectangle, anything from a round pit to a
--- long slot. It is dug where the rock lies broad and even, not on a corner of it.
--- `AsteroidCaves` rolls it with the cave whose mouth is in its floor; the density shader carves it.

local AsteroidLobes = require("Core.ECS.Mesh.CelestialObjects.AsteroidLobes")
local AsteroidSurface = require("Core.ECS.Mesh.CelestialObjects.AsteroidSurface")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

local norm, randQuat, rotate = AsteroidLobes.norm, AsteroidLobes.randQuat, AsteroidLobes.rotate
local dist = AsteroidSurface.dist
local cos, sin, pi, max, min = math.cos, math.sin, math.pi, math.max, math.min

local AsteroidCuts = {}

-- The ways out of the rock a place is looked for along, the places looked at closely, the turns each is tried at.
local WAYS, CLOSE, TURNS = 72, 14, 6
-- The steps a ray to the surface takes at most, how near it comes, and how deep in the rock that is: a shelf thinner
-- than this over a gap is no ground.
local STEPS, NEAR, SOLID = 24, 0.008, 0.02

---How far from p along the unit direction d solid rock is first met; `most` where it is not.
local function toRock(s, x, y, z, dx, dy, dz, most)
    local t = 0
    for _ = 1, STEPS do
        local d = dist(s, x + dx * t, y + dy * t, z + dz * t) + SOLID
        if d < NEAR then return t end
        t = t + max(d * 0.8, NEAR)
        if t >= most then return most end
    end
    return t
end

---How far what the measured surface leaves out (`AsteroidSurface`) may dig into the rock, about.
local function rough(s)
    return 0.5 * (s.broken[2] + s.bump[1] + (s.fracture and s.fracture[1] or 0) + (s.ridge and s.ridge[1] * 0.5 or 0)
        + (s.strata and s.strata[1] or 0))
end

---Two unit directions across the unit direction n, turned `turn` about it.
local function across(nx, ny, nz, turn)
    local ax, ay, az = 0, 0, 1
    if math.abs(nz) > 0.9 then ax, az = 1, 0 end
    local ux, uy, uz = norm(ay * nz - az * ny, az * nx - ax * nz, ax * ny - ay * nx)
    local vx, vy, vz = ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
    local c, d = cos(turn), sin(turn)
    ux, uy, uz = ux * c + vx * d, uy * c + vy * d, uz * c + vz * d
    return ux, uy, uz, ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
end

-- How unevenly a cut's rim may lie, from its low side to its mean, a share of its depth, before it is dug smaller; how
-- much smaller it is then at each try, and how often.
local DIPS, NARROW, NARROWER = 0.75, 0.92, 7
-- The places its rim is measured at, how far out past the walls' tops, and how many of the lowest may lie lower than
-- its low side: a spill in one wall.
local RIM, PAST, SPILL = 20, 1.08, 2
-- What a gap in its rim, under its low side, counts against a place.
local GAP = 0.5
-- How far the walls lean out, a share of their height (the shader's `cutPit`).
local LEAN = 0.12
-- How high its low side stands over its floor, a share of its depth.
local LEAST = 0.8

---The ground round an outline of half sizes `a` and `b` about m, its corners round by the share `round`, at `n` places:
---its low side (all but `spill` of them lie higher), its highest and its mean height over m's plane, and its lowest.
local function ground(s, m, f, a, b, round, n, spill)
    local heights, sum, reach = {}, 0, max(0.35, max(a, b) * 1.2)
    -- An ellipse squared off as its corners are sharper.
    local k = 0.45 + 0.55 * round
    for i = 0, n - 1 do
        local c, d = cos((i + 0.5) * 2 * pi / n), sin((i + 0.5) * 2 * pi / n)
        local x, y = a * (c < 0 and -1 or 1) * math.abs(c) ^ k, b * (d < 0 and -1 or 1) * math.abs(d) ^ k
        local ox, oy, oz = m[1] + f[7] * reach, m[2] + f[8] * reach, m[3] + f[9] * reach
        local h = reach - toRock(s, ox + f[1] * x + f[4] * y, oy + f[2] * x + f[5] * y, oz + f[3] * x + f[6] * y,
            -f[7], -f[8], -f[9], 2 * reach)
        heights[i + 1], sum = h, sum + h
    end
    table.sort(heights)
    return heights[1 + spill], heights[n], sum / n, heights[1]
end

-- The places its floor is measured at on each of its two rounds, and what a hollow under all of it counts against a
-- place.
local FLOOR, HOLLOW = 8, 0.6

---The share of the floor of half sizes `a` and `b`, `down` along the frame's axis from m, that has no rock under it.
local function hollow(s, m, f, a, b, down)
    local open = 0
    local function probe(x, y)
        if dist(s, m[1] + f[7] * down + f[1] * x + f[4] * y, m[2] + f[8] * down + f[2] * x + f[5] * y,
                m[3] + f[9] * down + f[3] * x + f[6] * y) > -SOLID then
            open = open + 1
        end
    end
    probe(0, 0)
    for i = 0, FLOOR - 1 do
        local c, d = cos((i + 0.5) * 2 * pi / FLOOR), sin((i + 0.5) * 2 * pi / FLOOR)
        probe(a * c * 0.5, b * d * 0.5)
        probe(a * c, b * d)
    end
    return open / (2 * FLOOR + 1)
end

---@class AsteroidCut
---@field long number Half its length, `wide` half its width, `deep` how far its floor lies under the ground
---@field round number Its corners' radius, a share of the lesser half
---@field gate number How far along it the cave's mouth lies in its floor
---@field tunnel number The radius of the tunnel from there
---@field benches integer The steps its walls go back in, each `benchHigh` high and `benchWide` wide
---@field noise number How far its broken walls step back
---@field floor number[] Its floor's middle; axis (out), e1 (along it), e2 (across)
---@field down number How far its floor lies under the ground at its middle

-- The narrowest its tunnel is, over how much of its volume the rock fills (`fit`): a cell and a third of the
-- rock's middle levels, which still hold it open.
local TUNNEL = 0.042

-- Its sizes that are given as shares of the rock's.
local SHARES = { "long", "wide", "deep", "gate", "tunnel", "benchHigh", "benchWide", "noise" }

---Digs the cut `asked` (its sizes in shares of how far the rock's surface lies from its middle, on average) into the
---rock `s` about its middle (cx, cy, cz), at the place whose rim lies highest and most even, with the fewest gaps in
---its walls and hollows under its floor.
---@param rng RNG
---@param s table The rock's shape
---@param asked table An `AsteroidCut`'s sizes
---@param reach number How far the rock reaches from its middle
---@return AsteroidCut cut In the rock's units
function AsteroidCuts.dig(rng, s, asked, cx, cy, cz, reach)
    -- The ways out, spread evenly and turned by the seed.
    local q, golden, found = randQuat(rng), pi * (3 - math.sqrt(5)), {}
    local ways, mean = {}, 0
    for i = 0, WAYS - 1 do
        FrameScheduler:checkpoint()
        local h = 1 - 2 * (i + 0.5) / WAYS
        local r = math.sqrt(1 - h * h)
        local dx, dy, dz = rotate(q, cos(golden * i) * r, sin(golden * i) * r, h)
        local far = 2 * reach
        local t = far - toRock(s, cx + dx * far, cy + dy * far, cz + dz * far, -dx, -dy, -dz, far)
        ways[i], mean = { dx, dy, dz, t }, mean + t / WAYS
    end
    local c = {}
    for k, v in pairs(asked) do c[k] = v end
    for _, k in ipairs(SHARES) do c[k] = asked[k] * mean end
    local wide = math.sqrt(c.long * c.wide)
    -- How far its walls' tops stand out past their feet.
    local out = c.benches * c.benchWide + c.noise + LEAN * c.deep
    for i = 0, WAYS - 1 do
        FrameScheduler:checkpoint()
        local dx, dy, dz, t = table.unpack(ways[i])
        local m = { cx + dx * t, cy + dy * t, cz + dz * t }
        -- The ground's way out there, over a cut's width.
        local e = wide * 0.5
        local gx = dist(s, m[1] + e, m[2], m[3]) - dist(s, m[1] - e, m[2], m[3])
        local gy = dist(s, m[1], m[2] + e, m[3]) - dist(s, m[1], m[2] - e, m[3])
        local gz = dist(s, m[1], m[2], m[3] + e) - dist(s, m[1], m[2], m[3] - e)
        local nx, ny, nz = norm(gx, gy, gz)
        local lean = nx * dx + ny * dy + nz * dz
        if lean > 0.6 then
            local f = { across(nx, ny, nz, 0) }
            f[7], f[8], f[9] = nx, ny, nz
            local low, high = ground(s, m, f, wide * PAST, wide * PAST, 1, 8, 0)
            -- Even ground, near the middle of the rock's face.
            found[#found + 1] = { m = m, n = { nx, ny, nz }, score = (high - low) - 0.4 * low + 0.25 * (1 - lean),
                i = i }
        end
    end
    table.sort(found, function(a, b) return a.score < b.score or a.score == b.score and a.i < b.i end)
    local best
    for k = 1, min(CLOSE, #found) do
        FrameScheduler:checkpoint()
        local p = found[k]
        for j = 0, TURNS - 1 do
            local f = { across(p.n[1], p.n[2], p.n[3], j * pi / TURNS) }
            f[7], f[8], f[9] = p.n[1], p.n[2], p.n[3]
            local low, _, mean, least = ground(s, p.m, f, (c.long + out) * PAST, (c.wide + out) * PAST, c.round, RIM,
                SPILL)
            -- How unevenly its rim lies, how far under its middle (what must be dug deeper for it), and how deep a gap
            -- there is in it.
            local score = (mean - low) * 1.5 - low * 0.4 + (low - least) * GAP + 0.004 * k
            if not best or score < best.score then
                score = score + HOLLOW * hollow(s, p.m, f, c.long, c.wide, min(low - LEAST * c.deep, -c.deep) - SOLID)
            end
            if not best or score < best.score then best = { score = score, p = p, f = f, low = low, mean = mean } end
        end
    end
    if not best then
        local dx, dy, dz = rotate(q, 0, 0, 1)
        local t = 2 * reach - toRock(s, cx + dx * 2 * reach, cy + dy * 2 * reach, cz + dz * 2 * reach, -dx, -dy, -dz,
            2 * reach)
        local f = { across(dx, dy, dz, 0) }
        f[7], f[8], f[9] = dx, dy, dz
        best = { p = { m = { cx + dx * t, cy + dy * t, cz + dz * t } }, f = f, low = 0, mean = 0 }
    end
    local f, m = best.f, best.p.m
    -- On a narrow face, where a rim still falls away, it is dug smaller.
    for _ = 1, NARROWER do
        if best.mean - best.low < DIPS * c.deep and best.low > -c.deep then break end
        c.long, c.wide, c.gate = c.long * NARROW, c.wide * NARROW, c.gate * NARROW
        local low, _, mean = ground(s, m, f, (c.long + out) * PAST, (c.wide + out) * PAST, c.round, RIM, SPILL)
        best.low, best.mean = low, mean
    end
    -- And the tunnel with it, or the way in would fill its floor.
    c.tunnel = max(asked.tunnel / asked.wide * c.wide, TUNNEL / s.fit)
    -- Its floor lies under the low side of its rim: deeper in the middle, where the rock bulges.
    local down = min(best.low - LEAST * c.deep - rough(s), -c.deep)
    c.floor, c.axis = { m[1] + f[7] * down, m[2] + f[8] * down, m[3] + f[9] * down }, { f[7], f[8], f[9] }
    c.e1, c.e2, c.down = { f[1], f[2], f[3] }, { f[4], f[5], f[6] }, -down
    return c
end

return AsteroidCuts
