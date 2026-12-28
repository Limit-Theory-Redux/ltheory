---A docking path's curve and timing: a smooth curve through waypoints (a centripetal Catmull-Rom
---spline, which neither overshoots nor loops at sharp turns or uneven spacing), sampled about evenly
---by arc length; frames along it (the tangent and an up that turns with it, carried back from the
---curve's end so the end's frame is the one asked for); and a speed profile over it (each sample's
---speed limit, eased in and out at a steady acceleration) with the time each sample is reached.
---Points are {x, y, z} arrays in any one frame and unit: the curve of points scaled, turned or mirrored
---is the curve of the points' images, so a path checked in a mesh's coordinates holds in the world.
-- Design: doc/script/docking.md

local DockPath = {}

local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function len(a) return (math.sqrt(dot(a, a))) end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function norm(a, fallback)
    local l = len(a)
    if l < 1e-12 then return fallback or { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end
---a * ka + b * kb
local function mix(a, ka, b, kb) return { a[1] * ka + b[1] * kb, a[2] * ka + b[2] * kb, a[3] * ka + b[3] * kb } end

DockPath.sub, DockPath.dot, DockPath.len, DockPath.cross, DockPath.norm = sub, dot, len, cross, norm

---The point at parameter t of the centripetal Catmull-Rom segment from p1 to p2 (knots t0..t3).
local function catmullRom(p0, p1, p2, p3, t0, t1, t2, t3, t)
    local a1 = mix(p0, (t1 - t) / (t1 - t0), p1, (t - t0) / (t1 - t0))
    local a2 = mix(p1, (t2 - t) / (t2 - t1), p2, (t - t1) / (t2 - t1))
    local a3 = mix(p2, (t3 - t) / (t3 - t2), p3, (t - t2) / (t3 - t2))
    local b1 = mix(a1, (t2 - t) / (t2 - t0), a2, (t - t0) / (t2 - t0))
    local b2 = mix(a2, (t3 - t) / (t3 - t1), a3, (t - t1) / (t3 - t1))
    return mix(b1, (t2 - t) / (t2 - t1), b2, (t - t1) / (t2 - t1))
end

---The curve through `points` (at least two), sampled at most `step` apart along each span. Points
---closer than `step` * 1e-3 to the one before are dropped. The ends are extended straight (a mirrored
---neighbour), so the curve leaves its first point toward the second and meets its last from the one
---before.
---@param points number[][]
---@param step number
---@return table curve { pts = number[][], s = number[] (arc length at each sample), total = number,
---knots = integer[] (the sample at each point kept, by the point's index in `points`) }
function DockPath.sample(points, step)
    local kept, from = {}, {}
    for i, p in ipairs(points) do
        if #kept == 0 or len(sub(p, kept[#kept])) > step * 1e-3 then
            kept[#kept + 1] = p
        end
        from[i] = #kept
    end
    local pts, s, knotOfKept = { { kept[1][1], kept[1][2], kept[1][3] } }, { 0 }, { 1 }
    local n = #kept
    if n >= 2 then
        local knot = { 0 }
        for i = 2, n do knot[i] = knot[i - 1] + math.sqrt(len(sub(kept[i], kept[i - 1]))) end
        local first = mix(kept[1], 2, kept[2], -1)
        local last = mix(kept[n], 2, kept[n - 1], -1)
        local tFirst = -math.sqrt(len(sub(kept[2], kept[1])))
        local tLast = knot[n] + math.sqrt(len(sub(kept[n], kept[n - 1])))
        for i = 1, n - 1 do
            local p0, t0 = kept[i - 1] or first, knot[i - 1] or tFirst
            local p3, t3 = kept[i + 2] or last, knot[i + 2] or tLast
            local p1, p2, t1, t2 = kept[i], kept[i + 1], knot[i], knot[i + 1]
            local pieces = math.max(2, math.ceil(len(sub(p2, p1)) / step))
            for k = 1, pieces do
                local q = k == pieces and { p2[1], p2[2], p2[3] }
                    or catmullRom(p0, p1, p2, p3, t0, t1, t2, t3, t1 + (t2 - t1) * k / pieces)
                s[#s + 1] = s[#s] + len(sub(q, pts[#pts]))
                pts[#pts + 1] = q
            end
            knotOfKept[i + 1] = #pts
        end
    end
    local knots = {}
    for i = 1, #points do knots[i] = knotOfKept[from[i]] end
    return { pts = pts, s = s, total = s[#s], knots = knots }
end

---Each sample's frame: its forward (the curve's tangent) and an up across it that turns with the
---curve (carried from sample to sample by the least turn), carried back from the last sample, whose up
---is `endUp` made square to its forward.
---@param pts number[][]
---@param endUp number[] {x, y, z}
---@return number[][] forward, number[][] up
function DockPath.frames(pts, endUp)
    local n = #pts
    local forward = {}
    for i = 1, n do
        local a, b = pts[math.max(1, i - 1)], pts[math.min(n, i + 1)]
        forward[i] = norm(sub(b, a), forward[i - 1])
    end
    -- A tangent of a run of repeated points is the one before it (or after it, at the start).
    for i = n - 1, 1, -1 do
        if len(sub(pts[math.min(n, i + 1)], pts[math.max(1, i - 1)])) < 1e-12 then forward[i] = forward[i + 1] end
    end
    local up = {}
    local function square(u, f)
        local v = sub(u, mix(f, dot(u, f), f, 0))
        if len(v) < 1e-6 then
            v = math.abs(f[2]) < 0.9 and { 0, 1, 0 } or { 1, 0, 0 }
            v = sub(v, mix(f, dot(v, f), f, 0))
        end
        return norm(v)
    end
    up[n] = square(endUp, forward[n])
    for i = n - 1, 1, -1 do up[i] = square(up[i + 1], forward[i]) end
    return forward, up
end

---The time each sample is reached, flown at each sample's speed limit at most (`limit(i)`), from
---`vStart` to `vEnd`, speeding up and slowing down at `accel` at most. Speeds and the acceleration in
---the curve's units a second.
---@param s number[] Arc length at each sample
---@param limit fun(i: integer): number
---@param accel number
---@param vStart number
---@param vEnd number
---@return number[] t, number[] v
function DockPath.timing(s, limit, accel, vStart, vEnd)
    local n = #s
    local v = {}
    for i = 1, n do v[i] = math.max(1e-6, limit(i)) end
    v[1] = math.min(v[1], math.max(vStart, 0))
    v[n] = math.min(v[n], math.max(vEnd, 0))
    for i = 2, n do v[i] = math.min(v[i], math.sqrt(v[i - 1] * v[i - 1] + 2 * accel * (s[i] - s[i - 1]))) end
    for i = n - 1, 1, -1 do v[i] = math.min(v[i], math.sqrt(v[i + 1] * v[i + 1] + 2 * accel * (s[i + 1] - s[i]))) end
    local t = { 0 }
    for i = 2, n do
        local ds = s[i] - s[i - 1]
        local avg = (v[i] + v[i - 1]) * 0.5
        t[i] = t[i - 1] + (avg > 1e-9 and ds / avg or 0)
    end
    return t, v
end

---The sample segment that time `time` falls in, from `hint` on (a cursor that only moves forward), and
---the share of the way through it: samples i and i + 1, share 0..1.
---@param t number[]
---@param time number
---@param hint integer|nil
---@return integer i, number share
function DockPath.at(t, time, hint)
    local n = #t
    local i = math.max(1, math.min(hint or 1, n - 1))
    if time < t[i] then i = 1 end
    while i < n - 1 and t[i + 1] <= time do i = i + 1 end
    if n < 2 then return 1, 0 end
    local span = t[i + 1] - t[i]
    local share = span > 1e-12 and (time - t[i]) / span or 1
    return i, math.max(0, math.min(1, share))
end

---How far the point p is from the curve's samples between `first` and `last` (by its polyline).
---@param pts number[][]
---@param p number[]
---@param first integer|nil
---@param last integer|nil
---@return number
function DockPath.distance(pts, p, first, last)
    local best = math.huge
    for i = first or 1, (last or #pts) - 1 do
        local a, b = pts[i], pts[i + 1]
        local ab, ap = sub(b, a), sub(p, a)
        local l2 = dot(ab, ab)
        local k = l2 > 1e-18 and math.max(0, math.min(1, dot(ap, ab) / l2)) or 0
        best = math.min(best, len(sub(ap, mix(ab, k, ab, 0))))
    end
    if (last or #pts) == (first or 1) then best = len(sub(p, pts[first or 1])) end
    return best
end

return DockPath
