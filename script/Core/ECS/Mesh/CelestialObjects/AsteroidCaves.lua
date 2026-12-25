--- The caves carved into procedural asteroids (`AsteroidProcMesh`).
--- A cave a base can sit in: a mouth on the surface, a bent tunnel of capsules to a chamber
--- (a turned ellipsoid) deep near the middle, and thin light shafts from the chamber to the
--- surface. It is rolled on a stream of its own, after the rest of the shape, so the rest of the
--- shape is the same with or without one (but for archetype caves that would run into the
--- chamber, which it fills). The density shader carves it last, in unwarped
--- coordinates, with noise that only widens it: the core path is clear whatever the rest of the
--- rock does.

local AsteroidLobes = require("Core.ECS.Mesh.CelestialObjects.AsteroidLobes")
local AsteroidCuts = require("Core.ECS.Mesh.CelestialObjects.AsteroidCuts")

local range, randDir, norm = AsteroidLobes.range, AsteroidLobes.randDir, AsteroidLobes.norm
local randQuat, rotate = AsteroidLobes.randQuat, AsteroidLobes.rotate
local lobeLevel, underPlanes = AsteroidLobes.lobeLevel, AsteroidLobes.underPlanes
local segDist, bodyDist = AsteroidLobes.segDist, AsteroidLobes.bodyDist

local AsteroidCaves = {}

local MAX_CARVE = 8

--- About how far the shape's noise (warp, deformation, crags, bumps, fractures, ridges, strata,
--- chips) moves its surface in: half the sum of how far each can, as they seldom all dig in at
--- one place. Rock thinner than this round a hollow may break.
local function relief(s)
    return 0.5 * (s.deform[1] + s.warp * 0.5 + (s.crag and s.crag[1] * 0.35 or 0) + s.bump[1]
        + (s.fracture and s.fracture[1] or 0) + (s.ridge and s.ridge[1] * 0.5 or 0)
        + (s.strata and s.strata[1] or 0) + (s.chips and #s.chips > 0 and 0.02 or 0))
end

local function lobeVolume(l) return l.a[1] * l.a[2] * l.a[3] end

--- The lobes' centre, weighted by their volumes.
local function lobeCentroid(lobes)
    local x, y, z, w = 0, 0, 0, 0
    for _, l in ipairs(lobes) do
        local v = lobeVolume(l)
        x, y, z, w = x + l.c[1] * v, y + l.c[2] * v, z + l.c[3] * v, w + v
    end
    return x / w, y / w, z / w
end

--- Where the two lobes that overlap the most meet: on the line between their centres, the point
--- deepest in both. Nil when no lobe overlaps another.
local function largestOverlap(lobes)
    local best, bx, by, bz = 0, nil, nil, nil
    for i = 1, #lobes - 1 do
        for j = i + 1, #lobes do
            local a, b = lobes[i], lobes[j]
            local level, px, py, pz = 1e9, 0, 0, 0
            for k = 0, 16 do
                local t = k / 16
                local x = a.c[1] + (b.c[1] - a.c[1]) * t
                local y = a.c[2] + (b.c[2] - a.c[2]) * t
                local z = a.c[3] + (b.c[3] - a.c[3]) * t
                local m = math.max(lobeLevel(a, x, y, z), lobeLevel(b, x, y, z))
                if m < level then level, px, py, pz = m, x, y, z end
            end
            local size = (1 - level) * math.min(lobeVolume(a), lobeVolume(b)) ^ (1 / 3)
            if level < 1 and size > best then best, bx, by, bz = size, px, py, pz end
        end
    end
    return bx, by, bz
end

--- The point of the lobes that reaches farthest along the unit direction n (on the lobe that
--- holds the support), pulled under the cut planes: where n leaves the rock's outline.
local function supportPoint(s, nx, ny, nz)
    local best, bx, by, bz = -1e9, 0, 0, 0
    for _, l in ipairs(s.lobes) do
        local lx, ly, lz = rotate(l.q, nx, ny, nz, true)
        local ax, ay, az = l.a[1] * l.a[1] * lx, l.a[2] * l.a[2] * ly, l.a[3] * l.a[3] * lz
        local k = math.sqrt((l.a[1] * lx) ^ 2 + (l.a[2] * ly) ^ 2 + (l.a[3] * lz) ^ 2)
        local h = k + l.c[1] * nx + l.c[2] * ny + l.c[3] * nz
        if h > best then
            local wx, wy, wz = rotate(l.q, ax / k, ay / k, az / k)
            best, bx, by, bz = h, l.c[1] + wx, l.c[2] + wy, l.c[3] + wz
        end
    end
    return underPlanes(s.planes, bx, by, bz)
end

--- The chamber's centre: of a grid of points over the rock (and a finer one round the best), the
--- one deepest in it, less a share of its distance from the lobes' centre.
local function chamberCentre(s, reach)
    local cx, cy, cz = lobeCentroid(s.lobes)
    local best, bx, by, bz = -1e9, 0, 0, 0
    local function probe(x, y, z)
        local score = -bodyDist(s, x, y, z) - 0.3 * math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2)
        if score > best then best, bx, by, bz = score, x, y, z end
    end
    local N = 13
    local step = 2 * reach / N
    for i = 0, N - 1 do
        for j = 0, N - 1 do
            for k = 0, N - 1 do
                probe(-reach + step * (i + 0.5), -reach + step * (j + 0.5), -reach + step * (k + 0.5))
            end
        end
    end
    local ox, oy, oz = bx, by, bz
    for i = -2, 2 do
        for j = -2, 2 do
            for k = -2, 2 do probe(ox + i * step * 0.4, oy + j * step * 0.4, oz + k * step * 0.4) end
        end
    end
    return bx, by, bz
end

--- p moved along the unit direction d until it lies `clear` outside the noiseless rock (or stops
--- `limit` out). Nil when it never leaves the rock.
local function exitPoint(s, x, y, z, dx, dy, dz, clear, limit)
    local step = 0.02
    for i = 1, math.floor(limit / step) do
        local px, py, pz = x + dx * step * i, y + dy * step * i, z + dz * step * i
        if bodyDist(s, px, py, pz) > clear then return px, py, pz end
    end
    return nil
end

--- p pulled back inside the ball of radius `edge` (the density volume's reach, in rock units).
local function inside(edge, x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l <= edge then return x, y, z end
    return x * edge / l, y * edge / l, z * edge / l
end

--- One try at the tunnel: the mouth where the rock reaches farthest along n (or `at`, in a cut's
--- floor `down` under the ground), a straight entry under it, then a polyline bent sideways to the
--- chamber at c. Nil when the rock does not hold it: a point of it past the entry lies less than
--- `need` deep.
local function tryTunnel(rng, s, o, nx, ny, nz, c, need, edge, rel, at, down)
    local mx, my, mz
    if at then mx, my, mz = at[1], at[2], at[3] else mx, my, mz = supportPoint(s, nx, ny, nz) end
    local out = rel + o.tunnelR * (1 + o.noise) + (down or 0)
    local ox, oy, oz = inside(edge, mx + nx * out, my + ny * out, mz + nz * out)
    -- Under a cut's floor it turns no sooner than a wall is left over it.
    local entry = at and (2 + o.noise) * o.tunnelR + o.wall or 2 * o.tunnelR + rel
    local ex, ey, ez = mx - nx * entry, my - ny * entry, mz - nz * entry
    if bodyDist(s, ex, ey, ez) >= 0 then return nil end
    local vx, vy, vz = c[1] - ex, c[2] - ey, c[3] - ez
    local len = math.sqrt(vx * vx + vy * vy + vz * vz)
    if len < 1e-3 then return nil end
    -- Sideways: a random direction across the entry-to-chamber line
    local sx, sy, sz = randDir(rng)
    local along = (sx * vx + sy * vy + sz * vz) / (len * len)
    sx, sy, sz = norm(sx - vx * along, sy - vy * along, sz - vz * along)
    local bend = range(rng, o.bend[1], o.bend[2]) * len
    local caps = rng:getInt(o.capsules[1], o.capsules[2])
    local path = { { ox, oy, oz }, { ex, ey, ez } }
    local inner = caps - 2
    for k = 1, inner do
        local t = k / (inner + 1)
        local b = bend * math.sin(math.pi * t)
        path[#path + 1] = { ex + vx * t + sx * b, ey + vy * t + sy * b, ez + vz * t + sz * b }
    end
    path[#path + 1] = { c[1], c[2], c[3] }
    -- Every point past the entry deep enough for the tunnel and its wall
    local walked = 0
    for k = 2, #path - 1 do
        local a, b = path[k], path[k + 1]
        local sl = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
        local n = math.max(1, math.ceil(sl / 0.02))
        for i = 1, n do
            local t = i / n
            walked = walked + sl / n
            if walked > need and -bodyDist(s, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t,
                    a[3] + (b[3] - a[3]) * t) < need then
                return nil
            end
        end
    end
    return { mouth = { mx, my, mz }, axis = { nx, ny, nz }, path = path, cap = out }
end

--- The rotation that turns +z onto the unit direction n.
local function quatToward(nx, ny, nz)
    if nz < -0.9999 then return { 1, 0, 0, 0 } end
    local x, y, z, w = -ny, nx, 0, 1 + nz
    local l = math.sqrt(x * x + y * y + z * z + w * w)
    return { x / l, y / l, z / l, w / l }
end

--- A sideways unit direction across the unit direction n.
local function across(rng, nx, ny, nz)
    local sx, sy, sz = randDir(rng)
    local d = sx * nx + sy * ny + sz * nz
    return norm(sx - nx * d, sy - ny * d, sz - nz * d)
end

--- The mouth's funnel (`carve.flare`): from `core` wide `depth` under the mouth m to `rimR` at the
--- surface round the axis n, its outline wandering and broken (`o.outline`, `o.rimBlocks`), cut no
--- farther out than `cap`. { mx, my, mz, rimR, nx, ny, nz, depth, outline, blocks, cap, core }.
local function flare(o, m, nx, ny, nz, rimR, depth, cap, core)
    return { m[1], m[2], m[3], rimR, nx, ny, nz, depth, o.outline, o.rimBlocks, cap, core }
end

--- A shallow hangar dent at the mouth along n: a funnel sunk into the surface, its axis tilted, its
--- foot narrow and its rim broken. Nil when the rock behind its floor is too thin.
local function tryDent(rng, s, o, nx, ny, nz, edge, rel)
    local mx, my, mz = supportPoint(s, nx, ny, nz)
    local depth = o.dent.depth + 0.5 * rel
    local back = depth + o.wall + rel
    if bodyDist(s, mx - nx * back, my - ny * back, mz - nz * back) > -o.wall then return nil end
    local out = rel + o.tunnelR * (1 + o.noise)
    local ox, oy, oz = inside(edge, mx + nx * out, my + ny * out, mz + nz * out)
    local fx, fy, fz = mx - nx * depth * 0.4, my - ny * depth * 0.4, mz - nz * depth * 0.4
    local core = o.tunnelR * o.dent.core
    local sx, sy, sz = across(rng, nx, ny, nz)
    local tilt = range(rng, 0, o.dent.tilt)
    local tx, ty, tz = norm(nx + sx * tilt, ny + sy * tilt, nz + sz * tilt)
    local rimR = o.dent.radius * range(rng, 0.85, 1.15)
    return {
        mouth = { mx, my, mz }, axis = { nx, ny, nz },
        path = { { ox, oy, oz }, { fx, fy, fz } },
        chamber = { c = { mx, my, mz }, a = { rimR, rimR, depth }, q = quatToward(tx, ty, tz) },
        radius = core,
        flare = flare(o, { mx, my, mz }, tx, ty, tz, rimR, depth, out, core),
    }
end

-- The steps the chamber is moved away from a cut at most, and how long each is.
local AWAY, AWAY_STEP = 12, 0.02

--- Moves the chamber (its radius `rC`) away from the cut over it, and makes it smaller, until a wall stands between
--- them: where the rock has room for the largest.
local function clearOfCut(s, o, cut, chamber, rC, rel)
    local c, n, f, e1, e2 = chamber.c, cut.axis, cut.floor, cut.e1, cut.e2
    local best, at = -1e9, c
    for i = 0, AWAY do
        local x, y, z = c[1] - n[1] * i * AWAY_STEP, c[2] - n[2] * i * AWAY_STEP, c[3] - n[3] * i * AWAY_STEP
        local rx, ry, rz = x - f[1], y - f[2], z - f[3]
        local u = math.max(math.abs(rx * e1[1] + ry * e1[2] + rz * e1[3]) - cut.long, 0)
        local v = math.max(math.abs(rx * e2[1] + ry * e2[2] + rz * e2[3]) - cut.wide, 0)
        local w = math.max(-(rx * n[1] + ry * n[2] + rz * n[3]), 0)
        -- The rock is noisy on its outside, not at the cut's floor.
        local room = math.min(-bodyDist(s, x, y, z) - rel, math.sqrt(u * u + v * v + w * w))
        local r = math.min((room - o.wall) / (1 + o.noise), rC)
        if r > best + 1e-6 then best, at = r, { x, y, z } end
    end
    local k = best / rC
    if best > 0 then chamber.c, chamber.a = at, { chamber.a[1] * k, chamber.a[2] * k, chamber.a[3] * k } end
    return best
end

--- The cut `o.cut` dug for a base (`AsteroidCuts.dig`), the cave's mouth in its floor: a tunnel from there to the
--- chamber, or where the rock holds none the cut alone (a dent).
local function cutWith(rng, s, o, chamber, rC, edge, rel, reach, carve)
    local c = chamber.c
    local cut = AsteroidCuts.dig(RNG.Create(rng:get31()), s, o.cut, c[1], c[2], c[3], reach)
    o.tunnelR, carve.radius = cut.tunnel, cut.tunnel
    if rC > 0 then rC = clearOfCut(s, o, cut, chamber, rC, rel) end
    c = chamber.c
    local need = o.tunnelR * (1 + o.noise) + o.wall + rel
    local n, f, e = cut.axis, cut.floor, cut.e1
    local mouth = { f[1] + e[1] * cut.gate, f[2] + e[2] * cut.gate, f[3] + e[3] * cut.gate }
    carve.cut, carve.mouth, carve.axis, carve.shafts = cut, mouth, n, {}
    for attempt = 0, rC >= o.chamberR[1] and o.rerolls * 2 or -1 do
        local tunnel = tryTunnel(rng, s, o, n[1], n[2], n[3], c, need, edge, rel, mouth, cut.down)
        if tunnel then
            carve.mode, carve.path, carve.chamber, carve.rerolls = "tunnel", tunnel.path, chamber, attempt
            return true
        end
    end
    carve.mode, carve.rerolls = "dent", o.rerolls
    local ox, oy, oz = inside(edge, mouth[1] + n[1] * (cut.down + rel), mouth[2] + n[2] * (cut.down + rel),
        mouth[3] + n[3] * (cut.down + rel))
    carve.path = { { ox, oy, oz }, { mouth[1] + n[1] * o.tunnelR, mouth[2] + n[2] * o.tunnelR,
        mouth[3] + n[3] * o.tunnelR } }
    carve.chamber = { c = mouth, a = { cut.long, cut.wide, cut.down }, q = quatToward(n[1], n[2], n[3]) }
    return false
end

--- Roll the shape's carved cave (`s.carve`) from `seed` with the options `o`: a tunnel, else (no
--- path the rock holds after `o.rerolls` re-rolls) a dent, else none. `edge` is the density
--- volume's reach in rock units.
function AsteroidCaves.roll(seed, s, o, reach, edge)
    local rng = RNG.Create(seed * 47 + 13)
    local rel = relief(s)
    local need = o.tunnelR * (1 + o.noise) + o.wall + rel
    local carve = { mode = "none", rerolls = 0, radius = o.tunnelR, noise = o.noise, noiseFreq = o.noiseFreq }

    -- The mouth faces away from where the lobes overlap most (a neck or a crease is a poor
    -- door); a rock of one lobe, or one whose overlap sits at its centre, faces anywhere
    local gx, gy, gz = lobeCentroid(s.lobes)
    local ax, ay, az = largestOverlap(s.lobes)
    local n0x, n0y, n0z
    if ax and math.sqrt((gx - ax) ^ 2 + (gy - ay) ^ 2 + (gz - az) ^ 2) > 0.05 then
        n0x, n0y, n0z = norm(gx - ax, gy - ay, gz - az)
    else
        n0x, n0y, n0z = randDir(rng)
    end

    -- The chamber: where the rock is deepest without the archetype's caves, which are filled where
    -- they would run into it; as large as the rock round its centre then holds
    local cx, cy, cz = chamberCentre(setmetatable({ holes = {} }, { __index = s }), reach)
    local keep = o.chamberR[2] * (1 + o.noise) + o.wall + rel
    for i = #s.holes, 1, -1 do
        local h = s.holes[i]
        if segDist(cx, cy, cz, h[1], h[2], h[3], h[5], h[6], h[7]) < keep + h[4] * 1.4 then
            table.remove(s.holes, i)
        end
    end
    local depth = -bodyDist(s, cx, cy, cz)
    local rC = math.min(o.chamberR[2], (depth - o.wall - rel) / (1 + o.noise))
    local chamber = {
        c = { cx, cy, cz },
        a = { rC, rC * range(rng, o.chamberShape[1], o.chamberShape[2]),
            rC * range(rng, o.chamberShape[1], o.chamberShape[2]) },
        q = randQuat(rng),
    }

    if o.cut then
        cutWith(rng, s, o, chamber, rC, edge, rel, reach, carve)
        -- Boulders over the cut's edge are left out (they would float, or hang over it).
        local cut = carve.cut
        local n = cut.axis
        local over = math.sqrt(cut.long ^ 2 + cut.wide ^ 2) + cut.benches * cut.benchWide + 0.05
        for i = #s.boulderList, 1, -1 do
            local b, f = s.boulderList[i], cut.floor
            local x, y, z = b[1] - f[1], b[2] - f[2], b[3] - f[3]
            local h = x * n[1] + y * n[2] + z * n[3]
            if h > -b[4] and math.sqrt(math.max(x * x + y * y + z * z - h * h, 0)) < over + b[4] then
                table.remove(s.boulderList, i)
            end
        end
        return carve
    end

    local dirs = {}
    local tunnel
    for attempt = 0, o.rerolls do
        -- Each re-roll strays further from the first direction
        local jx, jy, jz = randDir(rng)
        local j = 0.35 + 0.3 * attempt
        local nx, ny, nz = norm(n0x + jx * j, n0y + jy * j, n0z + jz * j)
        dirs[#dirs + 1] = { nx, ny, nz }
        if rC >= o.chamberR[1] then
            tunnel = tryTunnel(rng, s, o, nx, ny, nz, chamber.c, need, edge, rel)
            if tunnel then carve.rerolls = attempt; break end
        end
    end

    if tunnel then
        carve.mode, carve.mouth, carve.axis, carve.path, carve.chamber = "tunnel", tunnel.mouth, tunnel.axis,
            tunnel.path, chamber
        local R = o.tunnelR
        carve.flare = flare(o, tunnel.mouth, tunnel.axis[1], tunnel.axis[2], tunnel.axis[3],
            R * range(rng, o.flare[1], o.flare[2]), R * range(rng, o.flareDepth[1], o.flareDepth[2]) + 0.5 * rel,
            tunnel.cap, R)
        -- Light shafts: thin capsules from inside the chamber out through the rock, not toward the mouth
        carve.shafts = {}
        local nShafts = math.min(rng:getInt(o.shafts[1], o.shafts[2]), MAX_CARVE - (#tunnel.path - 1))
        for _ = 1, nShafts do
            local dx, dy, dz = randDir(rng)
            if dx * tunnel.axis[1] + dy * tunnel.axis[2] + dz * tunnel.axis[3] > 0.3 then
                dx, dy, dz = -dx, -dy, -dz
            end
            local r = range(rng, o.shaftR[1], o.shaftR[2])
            local sx, sy, sz = cx + dx * rC * 0.5, cy + dy * rC * 0.5, cz + dz * rC * 0.5
            local fx, fy, fz = exitPoint(s, sx, sy, sz, dx, dy, dz, rel + r * 2, 2 * reach)
            if fx then
                fx, fy, fz = inside(edge, fx, fy, fz)
                carve.shafts[#carve.shafts + 1] = { sx, sy, sz, r, fx, fy, fz }
            end
        end
    else
        carve.rerolls = o.rerolls
        for _, d in ipairs(dirs) do
            local dent = tryDent(rng, s, o, d[1], d[2], d[3], edge, rel)
            if dent then
                carve.mode, carve.mouth, carve.axis, carve.path, carve.chamber = "dent", dent.mouth, dent.axis,
                    dent.path, dent.chamber
                carve.radius, carve.flare, carve.shafts = dent.radius, dent.flare, {}
                break
            end
        end
    end
    -- Boulders the mouth's funnel would undercut are left out (they would float)
    local f = carve.flare
    if f then
        local reachF = 2.5 * f[12] + (f[4] - f[12]) * (1.9 + f[9] + f[10] + 0.25) + f[8]
        for i = #s.boulderList, 1, -1 do
            local b = s.boulderList[i]
            if math.sqrt((b[1] - f[1]) ^ 2 + (b[2] - f[2]) ^ 2 + (b[3] - f[3]) ^ 2) < reachF + b[4] then
                table.remove(s.boulderList, i)
            end
        end
    end
    return carve
end

--- The capsules the density shader carves for a cave: the path's segments at the tunnel's
--- radius, then the shafts. { ax, ay, az, r, bx, by, bz } each, at most MAX_CARVE.
function AsteroidCaves.capsules(carve)
    local caps = {}
    for k = 1, #carve.path - 1 do
        local a, b = carve.path[k], carve.path[k + 1]
        caps[#caps + 1] = { a[1], a[2], a[3], carve.radius, b[1], b[2], b[3] }
    end
    for _, sh in ipairs(carve.shafts or {}) do caps[#caps + 1] = sh end
    while #caps > MAX_CARVE do table.remove(caps) end
    return caps
end

--- The carve options: Config.gen.asteroids.carve, with the fields of `opts` over it (when it is a
--- table; `true` keeps the defaults).
function AsteroidCaves.options(opts)
    local o = {}
    for k, v in pairs(Config.gen.asteroids.carve) do o[k] = v end
    if rawtype(opts) == "table" then
        for k, v in pairs(opts) do o[k] = v end
    end
    return o
end

return AsteroidCaves
