-- The galaxy map's territories as shapes (`MapRenderer`): a claiming system's cell is the part of its
-- claim's disc nearer to it than to any other claiming system, so its borders are exact at every zoom.

local Territory = {}

-- The sides of the polygon a claim's rim is cut as.
local RIM_SIDES = 72
-- Colours closer than this are one territory.
local SAME = 0.04

local rimX, rimZ = {}, {}
for k = 1, RIM_SIDES do
    local a = 2 * math.pi * (k - 1) / RIM_SIDES
    rimX[k], rimZ[k] = math.cos(a), math.sin(a)
end

---A polygon around the origin: its corners, and for each the label of the edge that leaves it.
local function newPolygon()
    return { n = 0, x = {}, z = {}, label = {} }
end

local function push(p, x, z, label)
    local n = p.n + 1
    p.n = n
    p.x[n], p.z[n], p.label[n] = x, z, label
end

---Cuts `p` to the half plane `x*nx + z*nz <= limit` into `out`; the edge along the cut takes `label`.
---Returns `out` and `p` (the next cut's scratch), or `p` and `out` when nothing was cut.
local function cut(p, out, nx, nz, limit, label)
    local over = false
    for i = 1, p.n do
        if p.x[i] * nx + p.z[i] * nz > limit then
            over = true
            break
        end
    end
    if not over then return p, out end
    out.n = 0
    for i = 1, p.n do
        local j = i % p.n + 1
        local ax, az, bx, bz = p.x[i], p.z[i], p.x[j], p.z[j]
        local da, db = ax * nx + az * nz - limit, bx * nx + bz * nz - limit
        if da <= 0 then push(out, ax, az, p.label[i]) end
        if (da <= 0) ~= (db <= 0) then
            local t = da / (da - db)
            -- Leaving the half plane the outline runs on along the cut; entering it, along its old edge.
            push(out, ax + (bx - ax) * t, az + (bz - az) * t, da <= 0 and label or p.label[i])
        end
    end
    return out, p
end

local function lum(s)
    return math.max(s.r, s.g, s.b)
end

---The shapes of the claims in `claims` (per system: x, z, radius, claims; r, g, b, a) for `count`
---systems: the cells of every system with a colour as triangles, and the lines where two colours meet or
---a claim runs out, each once, in the brighter side's colour.
---@param claims ffi.cdata* float buffer, 8 a system
---@param count integer
---@return number[] triangles Per triangle: ax, az, bx, bz; cx, cz, 0, 0; r, g, b, 0
---@return number[] lines Per line: ax, az, bx, bz; r, g, b, 0
function Territory.build(claims, count)
    local systems, reach = {}, 0
    for i = 0, count - 1 do
        local f = i * 8
        if claims[f + 3] > 0.5 and claims[f + 2] > 0 then
            systems[#systems + 1] = {
                i = i, x = claims[f], z = claims[f + 1], radius = claims[f + 2],
                r = claims[f + 4], g = claims[f + 5], b = claims[f + 6],
            }
            reach = math.max(reach, claims[f + 2])
        end
    end

    -- Neighbours by a grid of squares two claims wide.
    local size = 2 * reach
    local squares = {}
    local function square(gx, gz) return gx * 100003 + gz end
    for _, s in ipairs(systems) do
        local key = square(math.floor(s.x / size), math.floor(s.z / size))
        squares[key] = squares[key] or {}
        table.insert(squares[key], s)
    end

    local triangles, lines = {}, {}
    local t, l = 0, 0
    local a, b = newPolygon(), newPolygon()
    local near = {}
    local function nearer(p, q) return p.d2 < q.d2 end
    for _, s in ipairs(systems) do
        if lum(s) > 0.02 then
            local n = 0
            local gx, gz = math.floor(s.x / size), math.floor(s.z / size)
            for ix = gx - 1, gx + 1 do
                for iz = gz - 1, gz + 1 do
                    for _, o in ipairs(squares[square(ix, iz)] or {}) do
                        local dx, dz = o.x - s.x, o.z - s.z
                        local d2 = dx * dx + dz * dz
                        if o ~= s and d2 < (s.radius + o.radius) ^ 2 then
                            n = n + 1
                            near[n] = near[n] or {}
                            near[n].o, near[n].dx, near[n].dz, near[n].d2 = o, dx, dz, d2
                        end
                    end
                end
            end
            for i = #near, n + 1, -1 do near[i] = nil end
            table.sort(near, nearer)

            local R = s.radius
            local p, spare = a, b
            p.n = 0
            push(p, -R, -R, false)
            push(p, R, -R, false)
            push(p, R, R, false)
            push(p, -R, R, false)
            -- How far the cell's farthest corner lies: a system past twice that cuts nothing.
            local far = R * math.sqrt(2)
            for i = 1, n do
                local c = near[i]
                if c.d2 >= 4 * far * far or p.n == 0 then break end
                -- Two systems in one place: the first keeps the cell.
                if c.d2 < 1e-12 then
                    if c.o.i < s.i then p.n = 0 end
                else
                    local before = p
                    p, spare = cut(p, spare, c.dx, c.dz, c.d2 * 0.5, c.o)
                    if p ~= before then
                        far = 0
                        for k = 1, p.n do far = math.max(far, math.sqrt(p.x[k] ^ 2 + p.z[k] ^ 2)) end
                    end
                end
            end
            local rim = R * math.cos(math.pi / RIM_SIDES)
            if far > rim then
                for k = 1, RIM_SIDES do p, spare = cut(p, spare, rimX[k], rimZ[k], rim, false) end
            end
            a, b = p, spare

            for i = 1, p.n do
                local j = i % p.n + 1
                local ax, az, bx, bz = s.x + p.x[i], s.z + p.z[i], s.x + p.x[j], s.z + p.z[j]
                triangles[t + 1], triangles[t + 2], triangles[t + 3], triangles[t + 4] = s.x, s.z, ax, az
                triangles[t + 5], triangles[t + 6], triangles[t + 7], triangles[t + 8] = bx, bz, 0, 0
                triangles[t + 9], triangles[t + 10], triangles[t + 11], triangles[t + 12] = s.r, s.g, s.b, 0
                t = t + 12
                local o = p.label[i]
                local r, g, blue = o and o.r or 0, o and o.g or 0, o and o.b or 0
                local differs = (r - s.r) ^ 2 + (g - s.g) ^ 2 + (blue - s.b) ^ 2 > SAME * SAME
                if differs and (bx - ax) ^ 2 + (bz - az) ^ 2 > 1e-12 then
                    local mine, theirs = lum(s), o and lum(o) or 0
                    if not o or mine > theirs or (mine == theirs and s.i < o.i) then
                        lines[l + 1], lines[l + 2], lines[l + 3], lines[l + 4] = ax, az, bx, bz
                        lines[l + 5], lines[l + 6], lines[l + 7], lines[l + 8] = s.r, s.g, s.b, 0
                        l = l + 8
                    end
                end
            end
        end
    end
    return triangles, lines
end

return Territory
