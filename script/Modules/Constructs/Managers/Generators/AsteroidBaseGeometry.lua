-- What an asteroid base is laid out with (`AsteroidBaseGenerator`): vectors {x, y, z}, rays against the rock's
-- trimesh, and putting what one builder built into another.
local AsteroidBaseGeometry = {}

-- Vectors {x, y, z} -------------------------------------------------------------------------------------

local function add(a, b) return { a[1] + b[1], a[2] + b[2], a[3] + b[3] } end
local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function mul(a, k) return { a[1] * k, a[2] * k, a[3] * k } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function len(a) return math.sqrt(dot(a, a)) end
local function norm(a)
    local l = len(a)
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end
---a + b * k
local function madd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end

---Two unit directions across the unit `n`, turned `spin` round it.
local function across(n, spin)
    local ref = math.abs(n[3]) < 0.9 and { 0, 0, 1 } or { 1, 0, 0 }
    local u = norm(cross(ref, n))
    local v = cross(n, u)
    if spin and spin ~= 0 then
        local c, s = math.cos(spin), math.sin(spin)
        u, v = add(mul(u, c), mul(v, s)), add(mul(u, -s), mul(v, c))
    end
    return u, v
end

---v turned by the quaternion q {x, y, z, w}.
local function rotate(q, v)
    local ux, uy, uz, w = q[1], q[2], q[3], q[4]
    local x, y, z = v[1], v[2], v[3]
    local tx, ty, tz = 2 * (uy * z - uz * y), 2 * (uz * x - ux * z), 2 * (ux * y - uy * x)
    return { x + w * tx + (uy * tz - uz * ty), y + w * ty + (uz * tx - ux * tz), z + w * tz + (ux * ty - uy * tx) }
end

---How far p is from the segment a..b.
local function segmentDistance(p, a, b)
    local ab, ap = sub(b, a), sub(p, a)
    local l2 = dot(ab, ab)
    local t = l2 > 1e-12 and math.max(0, math.min(1, dot(ap, ab) / l2)) or 0
    return len(sub(p, madd(a, ab, t)))
end

local function v3(a) return Vec3f(a[1], a[2], a[3]) end

---How far from `o` along the unit `d` the trimesh `body` is first met, within `reach`; nil when not.
local function cast(body, o, d, reach)
    local t = body:castLocalRay(v3(o), Vec3f(d[1] * reach, d[2] * reach, d[3] * reach), 1)
    if t < 0 then return nil end
    return t * reach
end

---Whether the segment a..b meets the trimesh `body`.
local function blocked(body, a, b)
    local d = sub(b, a)
    local l = len(d)
    if l < 1e-9 then return false end
    return body:castLocalRay(v3(a), v3(d), 1) >= 0
end

-- Directions spread over the sphere (a Fibonacci spiral), for a clear sphere's rays.
local SPHERE = {}
do
    local n, golden = 14, math.pi * (3 - math.sqrt(5))
    for i = 0, n - 1 do
        local y = 1 - 2 * (i + 0.5) / n
        local r = math.sqrt(1 - y * y)
        SPHERE[#SPHERE + 1] = { math.cos(golden * i) * r, y, math.sin(golden * i) * r }
    end
end

---Whether nothing of `body` is within `r` of p (rays out over the sphere).
local function clearSphere(body, p, r)
    for _, d in ipairs(SPHERE) do
        if cast(body, p, d, r) then return false end
    end
    return true
end

-- The finer spread of directions a glide's clearance is checked along, and how many.
local CHECK_RAYS = 26
local CHECK_DIRS = {}
do
    local golden = math.pi * (3 - math.sqrt(5))
    for i = 0, CHECK_RAYS - 1 do
        local y = 1 - 2 * (i + 0.5) / CHECK_RAYS
        local r = math.sqrt(1 - y * y)
        CHECK_DIRS[#CHECK_DIRS + 1] = { math.cos(golden * i) * r, y, math.sin(golden * i) * r }
    end
end

---Whether nothing of any of `bodies` is within `r` of p (the finer spread of rays).
local function roomAt(bodies, p, r)
    for _, body in ipairs(bodies) do
        for _, d in ipairs(CHECK_DIRS) do
            if cast(body, p, d, r) then return false end
        end
    end
    return true
end

-- Builders --------------------------------------------------------------------------------------------

---The box of a builder's vertices: {min, max}.
local function boxOf(builder)
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for _, v in ipairs(builder.vertices) do
        for k = 1, 3 do
            lo[k], hi[k] = math.min(lo[k], v[k]), math.max(hi[k], v[k])
        end
    end
    return { min = lo, max = hi }
end

---A frame to put what a builder built into the base's: `origin` plus its x, y, z along `e1`, `e2`, `e3`,
---scaled by `s` (`scale`), after moving it by `-shift`.
local function frameOf(origin, e1, e2, e3, s, shift)
    shift = shift or { 0, 0, 0 }
    local function point(p)
        local x, y, z = (p[1] - shift[1]) * s, (p[2] - shift[2]) * s, (p[3] - shift[3]) * s
        return { origin[1] + e1[1] * x + e2[1] * y + e3[1] * z, origin[2] + e1[2] * x + e2[2] * y + e3[2] * z,
            origin[3] + e1[3] * x + e2[3] * y + e3[3] * z }
    end
    local function dir(d)
        return { e1[1] * d[1] + e2[1] * d[2] + e3[1] * d[3], e1[2] * d[1] + e2[2] * d[2] + e3[2] * d[3],
            e1[3] * d[1] + e2[3] * d[2] + e3[3] * d[3] }
    end
    return { point = point, dir = dir, scale = s }
end

---Adds what `from` built into `into` through the frame `f` (`frameOf`): its vertices, faces, moving
---parts and ports.
local function merge(into, from, f)
    local base = #into.vertices
    local partBase = #into.parts
    for _, v in ipairs(from.vertices) do
        local p = f.point(v)
        into.vertices[#into.vertices + 1] = { p[1], p[2], p[3], v[4], v[5], v[6] and v[6] + partBase or nil }
    end
    for _, t in ipairs(from.tris) do
        into.tris[#into.tris + 1] = { t[1] + base, t[2] + base, t[3] + base }
    end
    for _, part in ipairs(from.parts) do
        local info = part.info
        if info.slide then
            info = {}
            for k, v in pairs(part.info) do info[k] = v end
            info.slide = info.slide * f.scale
        end
        into.parts[#into.parts + 1] = { pivot = f.point(part.pivot), axis = norm(f.dir(part.axis)), info = info }
    end
    for _, p in ipairs(from.ports) do
        local at, d = f.point(p), norm(f.dir({ p[4], p[5], p[6] }))
        into.ports[#into.ports + 1] = { at[1], at[2], at[3], d[1], d[2], d[3] }
    end
end

AsteroidBaseGeometry.add = add
AsteroidBaseGeometry.sub = sub
AsteroidBaseGeometry.mul = mul
AsteroidBaseGeometry.dot = dot
AsteroidBaseGeometry.cross = cross
AsteroidBaseGeometry.len = len
AsteroidBaseGeometry.norm = norm
AsteroidBaseGeometry.madd = madd
AsteroidBaseGeometry.across = across
AsteroidBaseGeometry.rotate = rotate
AsteroidBaseGeometry.segmentDistance = segmentDistance
AsteroidBaseGeometry.v3 = v3
AsteroidBaseGeometry.cast = cast
AsteroidBaseGeometry.blocked = blocked
AsteroidBaseGeometry.clearSphere = clearSphere
AsteroidBaseGeometry.roomAt = roomAt
AsteroidBaseGeometry.boxOf = boxOf
AsteroidBaseGeometry.frameOf = frameOf
AsteroidBaseGeometry.merge = merge
AsteroidBaseGeometry.SPHERE = SPHERE

return AsteroidBaseGeometry
