-- Shapes the big constructs are built of (stations, gates): sections of a style's form, tubes, drums,
-- beams, swept tubes along paths, and tori round the z axis, added to a `HullBuilder`. The nose is at
-- -z, right is +x, up is +y, as the builder has it.
-- Design: doc/script/station-generators.md

local HullShapes = require("Shared.Generation.Hulls.HullShapes")

---@class HullForms
local HullForms = {}

function HullForms.pick(rng, range)
    if type(range) == "number" then return range end
    return rng:getUniformRange(range[1], range[2])
end

---A section of the style's form, radius `r` (half sizes `rx`, `ry`), centred on (cx, cy).
function HullForms.section(form, rx, ry, cx, cy)
    -- Fine sections: a station is seen far larger than a ship, its outlines must stay smooth.
    local points
    if form == "crystalline" then
        points = HullShapes:slab(6, rx, ry, 1)
    elseif form == "ancient" then
        points = HullShapes:slab(32, rx, ry, 0.15)
    elseif form == "organic" then
        points = {}
        for i = 0, 47 do
            local a = math.pi / 2 + i / 48 * math.pi * 2
            local lobe = 1 + 0.08 * math.cos(5 * (a - math.pi / 2))
            points[#points + 1] = { math.cos(a) * rx * lobe, math.sin(a) * ry * lobe }
        end
    else
        points = HullShapes:slab(24, rx, ry, 1)
    end
    if cx or cy then
        for _, p in ipairs(points) do p[1], p[2] = p[1] + (cx or 0), p[2] + (cy or 0) end
    end
    return points
end

---A tube along z through rings of the form's section: { {z, rx, ry}, ... }, centred on (cx, cy).
function HullForms.tube(builder, form, profile, cx, cy)
    local rings = {}
    for _, s in ipairs(profile) do
        rings[#rings + 1] = { z = s[1], points = HullForms.section(form, s[2], s[3] or s[2], cx, cy) }
    end
    builder:loft(rings)
    return rings
end

---A square tube from `a` to `b` (any direction), half widths `hw` across, `hh` up: a bay, a spar, a mast.
function HullForms.beam(builder, a, b, hw, hh)
    local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local l = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    dx, dy, dz = dx / l, dy / l, dz / l
    -- Axes across: "up" toward +z unless along it.
    local ux, uy, uz = 0, 0, 1
    if math.abs(dz) > 0.9 then ux, uy, uz = 0, 1, 0 end
    local rx, ry, rz = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    ux, uy, uz = ry * dz - rz * dy, rz * dx - rx * dz, rx * dy - ry * dx
    -- Rings along its length, not only at its ends: occlusion is taken per vertex, and the ends are
    -- buried in what the beam joins.
    local rings = {}
    local steps = 6
    for k = 0, steps do
        local t = k / steps
        local p = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
        local points = {}
        for _, c in ipairs({ { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }) do
            points[#points + 1] = { p[1] + rx * hw * c[1] + ux * hh * c[2], p[2] + ry * hw * c[1] + uy * hh * c[2],
                p[3] + rz * hw * c[1] + uz * hh * c[2] }
        end
        rings[#rings + 1] = { z = p[3], points = points }
    end
    builder:loft(rings, true)
end

---A section of the column or a pod: a short drum along z from `z0` to `z1`, its ends chamfered.
function HullForms.drum(builder, form, z0, z1, rx, ry, cx, cy)
    local c = math.min((z1 - z0) * 0.2, math.min(rx, ry) * 0.3)
    local profile = { { z0, rx * 0.8, ry * 0.8 } }
    for k = 0, 4 do profile[#profile + 1] = { z0 + c + (z1 - z0 - 2 * c) * k / 4, rx, ry } end
    profile[#profile + 1] = { z1, rx * 0.8, ry * 0.8 }
    HullForms.tube(builder, form, profile, cx, cy)
end

---A tube along a path of points (any direction): `radii` per point (or one for all), `sides` sides,
---turned `turn` round the path. Stalks, spires, spokes.
function HullForms.sweep(builder, path, radii, sides, turn)
    sides = sides or 8
    turn = turn or math.pi / sides
    local rings = {}
    for k, p in ipairs(path) do
        local q0, q1 = path[math.max(k - 1, 1)], path[math.min(k + 1, #path)]
        local tx, ty, tz = q1[1] - q0[1], q1[2] - q0[2], q1[3] - q0[3]
        local tl = math.max(math.sqrt(tx * tx + ty * ty + tz * tz), 1e-9)
        tx, ty, tz = tx / tl, ty / tl, tz / tl
        local ux, uy, uz = 0, 0, 1
        if math.abs(tz) > 0.9 then ux, uy, uz = 1, 0, 0 end
        local rx, ry, rz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
        local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
        rx, ry, rz = rx / rl, ry / rl, rz / rl
        ux, uy, uz = ry * tz - rz * ty, rz * tx - rx * tz, rx * ty - ry * tx
        local r = type(radii) == "table" and radii[k] or radii
        local points = {}
        for i = 0, sides - 1 do
            local a = turn + i / sides * math.pi * 2
            local c, s = math.cos(a) * r, math.sin(a) * r
            points[#points + 1] = { p[1] + rx * c + ux * s, p[2] + ry * c + uy * s, p[3] + rz * c + uz * s }
        end
        rings[#rings + 1] = { z = p[3], points = points }
    end
    builder:loft(rings, true)
end

---Points from `a` to `b` in `n` steps, bowed by `bow` (an offset {x, y, z} at the middle).
function HullForms.path(a, b, n, bow)
    local list = {}
    for k = 0, n do
        local t = k / n
        local w = 4 * t * (1 - t)
        list[#list + 1] = { a[1] + (b[1] - a[1]) * t + (bow and bow[1] * w or 0), a[2] + (b[2] - a[2]) * t + (bow and bow[2] * w or 0),
            a[3] + (b[3] - a[3]) * t + (bow and bow[3] * w or 0) }
    end
    return list
end

---A torus round the z axis at height `z`, radius `r`: its section `tr` across (radial) and `th` along z,
---with `sides` sides. With `lumpy`, its radius and section swell and shrink round it (grown).
function HullForms.ring(builder, z, r, tr, th, sides, lumpy, bevel, square)
    sides = sides or 8
    local shape = HullShapes:slab(sides, 1, 1, bevel or 1)
    local rings = {}
    for k = 0, 96 do
        local phi = k / 96 * math.pi * 2
        local cphi, sphi = math.cos(phi), math.sin(phi)
        local rr, swell = r, 1
        -- A square ring: its outline a rounded square (a superellipse) of half width `r`.
        if square then rr = r / (math.abs(cphi) ^ 8 + math.abs(sphi) ^ 8) ^ (1 / 8) end
        if lumpy then
            rr = r * (1 + 0.04 * math.sin(5 * phi))
            swell = 1 + 0.35 * math.sin(7 * phi + 1.3) ^ 2
        end
        local points = {}
        for i = 1, sides do
            local q = shape[i]
            local d = rr + q[1] * tr * swell
            points[#points + 1] = { cphi * d, sphi * d, z + q[2] * th * swell }
        end
        rings[#rings + 1] = { z = z, points = points }
    end
    builder:loft(rings, true)
end

---A profile along z ({ {z, r}, ... }, z rising) as a girth function: the radius at any z.
function HullForms.girthOf(profile)
    return function(z)
        if z <= profile[1][1] then return profile[1][2] end
        for k = 2, #profile do
            local a, b = profile[k - 1], profile[k]
            if z <= b[1] then
                local t = (z - a[1]) / math.max(b[1] - a[1], 1e-9)
                return a[2] + (b[2] - a[2]) * t
            end
        end
        return profile[#profile][2]
    end
end

return HullForms
