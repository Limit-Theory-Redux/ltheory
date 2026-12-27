-- A hull's surface, modelled: a cross-section swept along a path, each of its faces divided into rows along
-- it, each row one kind of surface (plating, stepped armour, a deck of windows, a trench of machinery, glass,
-- fins, ribs, a light line). So a hull is one continuous body whose detail belongs to it. Detail sizes are in
-- metres and the shape in the hull's own units (`metre` of them to a metre), so a small hull and a large one
-- carry detail of the same size. Its faces are tagged `HullBuilder.Fitted`: the hull shader draws no plates
-- of its own over them, only their tone, fine seams and lights.
-- Design: doc/script/hull-skin.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")

local max, min, floor, ceil, sqrt = math.max, math.min, math.floor, math.ceil, math.sqrt
local Fitted = HullBuilder.Fitted

-- The hull units a vertex is welded within: corners of neighbouring faces share it, so curves shade smooth. A hull
-- reaches 65536 of them either way of its middle at most; one built in larger units sets its own (`weld`).
local WELD = 2e-5

---@class HullSkin
---@field builder HullBuilder
---@field m number Hull units to a metre
---@field rough number 0 elegant (long, even plates) .. 1 rough (mixed plates, clutter)
---@field weld number The hull units its vertices are welded within
---@field thin number|nil Hull units to a metre of its plates' thickness, where its detail is built `larger`
---@field farSteps integer|nil The fewest steps kept along a coarse sweep of more (`FAR_STEPS` without it)
---@field farShare number|nil The share of a coarse sweep's steps that is kept (`FAR_SHARE` without it)
---@field unlit boolean|nil Its lights are out: a ruin's
---@field language table The form's (`Config/Gen/Rulesets/Hulls/HullLanguages`)
---@overload fun(self: HullSkin, builder: HullBuilder, rng: RNG, metre: number, language: table, rough: number|nil): HullSkin class internal
---@overload fun(builder: HullBuilder, rng: RNG, metre: number, language: table, rough: number|nil): HullSkin class external
local HullSkin = Class("HullSkin", function(self, builder, rng, metre, language, rough)
    self.builder, self.rng, self.m, self.language = builder, rng, metre, language
    self.rough = rough or 1 - (language.finish or 0.5)
    self.welded, self.spoken, self.profiles, self.swell, self.fine, self.weld = {}, {}, {}, 0, 5, WELD
end)

---What a row of a face is.
---@class HullSkinRow
---@field w number Its share of the face's width
---@field kind string A key of `ROWS`
---@field tone integer|nil Its plates' tone (`HullBuilder.Fitted`)
---@field length number|nil A plate's length, metres
---@field across integer|nil Plates side by side
---@field depth number|nil How deep a sunk row lies, metres
---@field pitch number|nil Metres between panes, fins, ribs or frames
---@field lit number|nil The share of its lights that are on

local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function length(a) return sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
local function unit(a)
    local l = max(length(a), 1e-12)
    return { a[1] / l, a[2] / l, a[3] / l }
end
local function lerp(a, b, t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t } end
HullSkin.sub, HullSkin.cross, HullSkin.length, HullSkin.unit, HullSkin.lerp = sub, cross, length, unit, lerp

---A vertex of tone `tone` at `p`, shared with every face of that tone and part that meets there.
function HullSkin:vertex(p, tone)
    if self.unlit and tone >= Fitted.Window then tone = Fitted.Dark end
    if self.plainOnly then tone = tone + Fitted.Far end
    local builder = self.builder
    local part = (builder.partIndex or 0) * 64 + tone
    -- What is built turned or placed (`HullBuilder:rolled`, `framed`) shares its vertices only within that.
    local place, weld = builder.roll or builder.frame or self, self.weld
    local placed = self.welded[place]
    if not placed then
        placed = {}
        self.welded[place] = placed
    end
    local welded = placed[part]
    if not welded then
        welded = {}
        placed[part] = welded
    end
    local key = floor(p[1] / weld + 0.5) + 131072 * (floor(p[2] / weld + 0.5) + 131072 * floor(p[3] / weld + 0.5))
    local index = welded[key]
    if not index then
        index = builder:vertex(p[1], p[2], p[3], 0, Fitted.Base + tone * Fitted.Step)
        welded[key] = index
    end
    return index
end

---A quad, anticlockwise seen from outside.
function HullSkin:quad(a, b, c, d, tone)
    local i, j, k, l = self:vertex(a, tone), self:vertex(b, tone), self:vertex(c, tone), self:vertex(d, tone)
    if self.flip then j, l = l, j end
    if i ~= j and j ~= k and k ~= i then self.builder:tri(i, j, k) end
    if i ~= k and k ~= l and l ~= i then self.builder:tri(i, k, l) end
end

---A block standing on the surface `O` (u, t, height above it), from `h0` to `h1`, its top drawn in by `cu`, `ct`
---(a chamfer) and following the surface in `k` steps.
function HullSkin:block(O, u0, u1, t0, t1, h0, h1, tone, k, cu, ct)
    k, cu, ct = k or 1, cu or 0, ct or 0
    for i = 0, k - 1 do
        local a, b = t0 + (t1 - t0) * i / k, t0 + (t1 - t0) * (i + 1) / k
        local ta, tb = i == 0 and a + ct or a, i == k - 1 and b - ct or b
        self:sheet(O, u0 + cu, u1 - cu, ta, tb, h1, 1, tone)
        self:quad(O(u0, a, h0), O(u0 + cu, ta, h1), O(u0 + cu, tb, h1), O(u0, b, h0), tone)
        self:quad(O(u1, a, h0), O(u1, b, h0), O(u1 - cu, tb, h1), O(u1 - cu, ta, h1), tone)
    end
    local n = self:stepsAcross(u0, u1)
    for j = 0, n - 1 do
        local x, y = j / n, (j + 1) / n
        local a, b = u0 + (u1 - u0) * x, u0 + (u1 - u0) * y
        local c, d = u0 + cu + (u1 - u0 - 2 * cu) * x, u0 + cu + (u1 - u0 - 2 * cu) * y
        self:quad(O(a, t0, h0), O(b, t0, h0), O(d, t0 + ct, h1), O(c, t0 + ct, h1), tone)
        self:quad(O(a, t1, h0), O(c, t1 - ct, h1), O(d, t1 - ct, h1), O(b, t1, h0), tone)
    end
end

---How many steps a strip from `u0` to `u1` across the face takes: more than one where the face swells.
function HullSkin:stepsAcross(u0, u1)
    return self.swell > 0 and max(1, ceil((u1 - u0) * self.fine - 0.01)) or 1
end

---The surface itself at height `h`, in `k` steps.
function HullSkin:sheet(O, u0, u1, t0, t1, h, k, tone)
    local n = self:stepsAcross(u0, u1)
    for i = 0, k - 1 do
        local a, b = t0 + (t1 - t0) * i / k, t0 + (t1 - t0) * (i + 1) / k
        for j = 0, n - 1 do
            local x, y = u0 + (u1 - u0) * j / n, u0 + (u1 - u0) * (j + 1) / n
            self:quad(O(x, a, h), O(y, a, h), O(y, b, h), O(x, b, h), tone)
        end
    end
end

---The floor and sides of a channel sunk to `h` (below 0).
function HullSkin:channel(O, u0, u1, t0, t1, h, k, floorTone, wallTone)
    self:sheet(O, u0, u1, t0, t1, h, k, floorTone)
    for i = 0, k - 1 do
        local a, b = t0 + (t1 - t0) * i / k, t0 + (t1 - t0) * (i + 1) / k
        self:quad(O(u0, a, 0), O(u0, a, h), O(u0, b, h), O(u0, b, 0), wallTone)
        self:quad(O(u1, a, 0), O(u1, b, 0), O(u1, b, h), O(u1, a, h), wallTone)
    end
    self:quad(O(u0, t0, 0), O(u1, t0, 0), O(u1, t0, h), O(u0, t0, h), wallTone)
    self:quad(O(u0, t1, 0), O(u0, t1, h), O(u1, t1, h), O(u1, t1, 0), wallTone)
end

---A row being built: where it lies (`O`, u0..u1, t0..t1), the face's size (`Lu`, `Lt`) and its curve's steps.
---@class HullSkinFace
---@field O fun(u: number, t: number, h: number): number[]
---@field u0 number
---@field u1 number
---@field t0 number
---@field t1 number
---@field Lu number
---@field Lt number
---@field k integer

local ROWS = {}

function ROWS.plain(self, r, f) self:sheet(f.O, f.u0, f.u1, f.t0, f.t1, 0, f.k, r.tone or Fitted.Hull) end

-- Plates in a running bond of mixed lengths, a seam's gap apart over a dark underlay, some with a hatch.
function ROWS.plate(self, r, f)
    local O, m, rng, rough = f.O, self.m, self.rng, self.rough
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    self:sheet(O, f.u0, f.u1, f.t0, f.t1, 0, f.k, Fitted.Dark)
    local across = r.across or max(1, floor(wide * f.Lu / ((r.width or 60) * m) + 0.5))
    local n = max(1, floor(f.Lt / ((r.length or 90) * m) + 0.5))
    local thick, gap, tone = (r.height or 1.6 + 1.6 * rough) * (self.thin or m), ut(1.3), r.tone or Fitted.Hull
    for a = 0, across - 1 do
        local a0, a1 = f.u0 + wide * a / across + gap / 2, f.u0 + wide * (a + 1) / across - gap / 2
        local i = rng:getUniform() < rough * 0.5 and -0.5 or 0
        while i < n do
            local x = rng:getUniform()
            local w = x < 0.35 and 2 or x > 0.86 and 0.5 or (x > 0.5 and x < 0.5 + 0.12 * rough) and 3 or 1
            local b0, b1 = max(f.t0 + T * i / n, f.t0), min(f.t0 + T * (i + w) / n, f.t1)
            i = i + w
            if b1 - b0 > tt(8) then
                local y, own = rng:getUniform(), tone
                if y < 0.05 + 0.11 * rough then own = rough > 0.5 and Fitted.Dark or Fitted.Hull
                elseif y > 1 - 0.03 * rough then own = Fitted.Light end
                local h = thick * (0.75 - 0.4 * rough + (0.4 + 0.9 * rough) * rng:getUniform())
                local k = max(1, ceil(f.k * (b1 - b0) / T))
                b0, b1 = b0 + tt(0.65), b1 - tt(0.65)
                self:block(O, a0, a1, b0, b1, 0, h, own, k, ut(1), tt(1))
                if rng:getUniform() < 0.16 + 0.34 * rough then
                    local uw, tw = a1 - a0, b1 - b0
                    local su, st = min(uw * 0.35, ut(14)), min(tw * 0.3, tt(22))
                    local u, t = a0 + uw * (0.1 + 0.5 * rng:getUniform()), b0 + tw * (0.1 + 0.5 * rng:getUniform())
                    self:block(O, u, u + su, t, t + st, h, h + (1.5 + 5 * rough * rng:getUniform()) * (self.thin or m),
                        rng:getUniform() < 0.4 * rough and Fitted.Hull or Fitted.Dark, 1, su * 0.12, st * 0.12)
                end
            end
        end
    end
end

-- Armour stepped up off the plating in long runs, themselves plated: the detail between the hull's shape and
-- its plates.
function ROWS.step(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    ROWS.plate(self, { tone = r.tone, length = r.length, across = 1 }, f)
    local inset, h = wide * (r.inset or 0.16), (r.height or 8) * m
    local n = max(1, floor(f.Lt / ((r.run or 400) * m) + 0.5))
    local function raised(u, t, z) return O(u, t, z + h) end
    for i = 0, n - 1 do
        local b0 = f.t0 + T * (i + 0.06 + 0.08 * rng:getUniform()) / n
        local b1 = f.t0 + T * (i + 0.94 - 0.12 * rng:getUniform()) / n
        local k = max(1, ceil(f.k * (b1 - b0) / T))
        self:block(O, f.u0 + inset, f.u1 - inset, b0, b1, 0, h * 0.98, Fitted.Hull, k)
        ROWS.plate(self, { tone = r.tone, length = (r.length or 90) * 0.7, across = 2 },
            { O = raised, u0 = f.u0 + inset, u1 = f.u1 - inset, t0 = b0, t1 = b1, Lu = f.Lu,
                Lt = f.Lt * (b1 - b0) / T, k = k })
    end
end

-- Decks of windows in a dark band, lit in runs.
function ROWS.windows(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function ut(x) return x * m / f.Lu end
    local depth, pitch = -(r.depth or 3) * m, r.pitch or 9
    local decks = r.across or max(1, floor(wide * f.Lu / (9 * m)))
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Void, Fitted.Dark)
    local n = floor(f.Lt / (pitch * m))
    local half = pitch * 0.3 * m / f.Lt * T
    for a = 0, decks - 1 do
        local c, hw = f.u0 + wide * (a + 0.5) / decks, min(ut(1.8), wide / decks * 0.32)
        local on, left = true, 0
        for i = 0, n - 1 do
            if left <= 0 then on, left = rng:getUniform() < (r.lit or 0.6), rng:getInt(3, 14) end
            left = left - 1
            if on and rng:getUniform() < 0.92 then
                local b = f.t0 + T * (i + 0.5) / n
                self:sheet(O, c - hw, c + hw, b - half, b + half, depth * 0.8, 1, r.tone or Fitted.Window)
            end
        end
        if a > 0 then
            local u = f.u0 + wide * a / decks
            self:block(O, u - ut(0.6), u + ut(0.6), f.t0, f.t1, depth, depth * 0.2, Fitted.Hull, f.k)
        end
    end
end

-- A light line in a groove.
function ROWS.line(self, r, f)
    local O, m = f.O, self.m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, -2 * m, f.k, Fitted.Dark, Fitted.Dark)
    local c, hw = (f.u0 + f.u1) / 2, min(1.6 * m / f.Lu, (f.u1 - f.u0) * 0.3)
    self:sheet(O, c - hw, c + hw, f.t0, f.t1, -1.4 * m, f.k, r.tone or Fitted.Line)
end

-- A channel of machinery: pipes along it, housings on its floor, frames across it at an even pitch.
function ROWS.trench(self, r, f)
    local O, m, rng, rough = f.O, self.m, self.rng, self.rough
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    local depth = -(r.depth or 14) * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Dark, Fitted.Dark)
    local W = wide * f.Lu / m
    for _ = 1, max(1, floor(W / 22)) do
        local c, w = f.u0 + wide * (0.05 + 0.9 * rng:getUniform()), ut(1.2 + 2 * rng:getUniform())
        self:block(O, c - w, c + w, f.t0, f.t1, depth, depth + (2 + 3 * rng:getUniform()) * m,
            rng:getUniform() < 0.25 and Fitted.Accent or Fitted.Hull, f.k)
    end
    for _ = 1, floor(f.Lt / m * W / (r.each or 900)) do
        local uw, tw = min(ut(3 + 11 * rng:getUniform()), wide * 0.4), min(tt(5 + 24 * rng:getUniform()), T * 0.4)
        local a, b = f.u0 + uw + (wide - 2 * uw) * rng:getUniform(), f.t0 + tw + (T - 2 * tw) * rng:getUniform()
        local top = depth + (3 + 9 * rng:getUniform() * (1 + 0.5 * rough)) * m
        self:block(O, a - uw, a + uw, b - tw, b + tw, depth, top,
            rng:getUniform() < 0.55 and Fitted.Dark or Fitted.Hull,
            1, uw * 0.15, tw * 0.15)
        if rng:getUniform() < 0.22 then
            self:sheet(O, a - uw * 0.5, a + uw * 0.5, b - tw * 0.3, b - tw * 0.1, top + 0.3 * m, 1, Fitted.Window)
        end
    end
    local frames = floor(f.Lt / ((r.pitch or 110) * m))
    for i = 0, frames do
        local b = min(max(f.t0 + T * i / max(frames, 1), f.t0 + tt(3)), f.t1 - tt(3))
        self:block(O, f.u0, f.u1, b - tt(3), b + tt(3), depth, 0.5 * m, Fitted.Hull)
    end
end

-- Glazing between frames, lit rows behind it (gardens, promenades).
function ROWS.glass(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function tt(x) return x * m / f.Lt * T end
    local depth = -4 * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Panel, Fitted.Hull)
    local n = max(1, floor(f.Lt / ((r.pitch or 26) * m)))
    for i = 0, n do
        local b = min(max(f.t0 + T * i / n, f.t0 + tt(1)), f.t1 - tt(1))
        self:block(O, f.u0, f.u1, b - tt(1), b + tt(1), depth, 0, Fitted.Hull)
        if i < n and rng:getUniform() < (r.lit or 0.75) then
            local b2 = f.t0 + T * (i + 1) / n
            for j = 0, 2 do
                local x = f.u0 + wide * (j + 0.5) / 3
                self:sheet(O, x - wide * 0.06, x + wide * 0.06, b + tt(4), b2 - tt(4), depth * 0.9, 1,
                    r.tone or Fitted.Line)
            end
        end
    end
end

-- Radiator fins across the row over a warm core.
function ROWS.fins(self, r, f)
    local O, m = f.O, self.m
    local T = f.t1 - f.t0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    self:channel(O, f.u0, f.u1, f.t0, f.t1, -6 * m, f.k, Fitted.Dark, Fitted.Dark)
    local n = floor(f.Lt / ((r.pitch or 12) * m))
    for i = 0, n - 1 do
        local b = f.t0 + T * (i + 0.5) / n
        self:block(O, f.u0 + ut(1.5), f.u1 - ut(1.5), b - tt(1), b + tt(1), -6 * m, (r.height or 4) * m, Fitted.Panel)
    end
    local c = (f.u0 + f.u1) / 2
    self:sheet(O, c - ut(1.5), c + ut(1.5), f.t0, f.t1, -5 * m, f.k, r.tone or Fitted.Accent)
end

-- Armour in two terraces.
function ROWS.terrace(self, r, f)
    local m, T = self.m, f.t1 - f.t0
    ROWS.step(self, r, f)
    local h, inset = (r.height or 9) * m, (f.u1 - f.u0) * ((r.inset or 0.14) + 0.17)
    local n = max(1, floor(f.Lt / ((r.run or 400) * m) + 0.5))
    for i = 0, n - 1 do
        local a, b = f.t0 + T * (i + 0.24) / n, f.t0 + T * (i + 0.72) / n
        self:block(f.O, f.u0 + inset, f.u1 - inset, a, b, h, h * 1.9, r.tone or Fitted.Hull,
            max(1, ceil(f.k * (b - a) / T)), 1.2 * m / f.Lu, 1.2 * m / f.Lt * T)
    end
end

-- Scales, each lying over the next, in rows set half a scale apart.
function ROWS.scales(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local tone, h = r.tone or Fitted.Hull, (r.height or 5) * m
    self:sheet(O, f.u0, f.u1, f.t0, f.t1, 0, f.k, Fitted.Dark)
    local across = max(1, floor(wide * f.Lu / ((r.width or 45) * m) + 0.5))
    local n = max(1, floor(f.Lt / ((r.length or 60) * m) + 0.5))
    for a = 0, across - 1 do
        local u0, u1 = f.u0 + wide * a / across, f.u0 + wide * (a + 1) / across
        for i = 0, n do
            local at = i - (a % 2) * 0.5
            local b0, b1 = f.t0 + T * max(at, 0) / n, f.t0 + T * min(at + 1.12, n) / n
            if b1 - b0 > T / n * 0.2 then
                local top = h * (0.8 + 0.4 * rng:getUniform())
                local steps, k = self:stepsAcross(u0, u1), max(1, ceil(f.k * (b1 - b0) / T))
                for s = 0, k - 1 do
                    local p, q = s / k, (s + 1) / k
                    local c, d, x, y = b0 + (b1 - b0) * p, b0 + (b1 - b0) * q, top * (0.1 + 0.9 * p),
                        top * (0.1 + 0.9 * q)
                    for j = 0, steps - 1 do
                        local v, w = u0 + (u1 - u0) * j / steps, u0 + (u1 - u0) * (j + 1) / steps
                        self:quad(O(v, c, x), O(w, c, x), O(w, d, y), O(v, d, y), tone)
                        if s == k - 1 then self:quad(O(v, d, 0), O(v, d, y), O(w, d, y), O(w, d, 0), Fitted.Dark) end
                    end
                    self:quad(O(u0, c, 0), O(u0, c, x), O(u0, d, y), O(u0, d, 0), Fitted.Dark)
                    self:quad(O(u1, c, 0), O(u1, d, 0), O(u1, d, y), O(u1, c, x), Fitted.Dark)
                end
            end
        end
    end
end

-- Pores that glow, scattered in clusters over a smooth hide.
function ROWS.pores(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    self:sheet(O, f.u0, f.u1, f.t0, f.t1, 0, f.k, Fitted.Hull)
    local pitch = r.pitch or 20
    local n, across = floor(f.Lt / (pitch * m)), max(1, floor(wide * f.Lu / (pitch * 0.9 * m)))
    local on, left = true, 0
    for i = 0, n - 1 do
        if left <= 0 then on, left = rng:getUniform() < (r.lit or 0.6), rng:getInt(3, 9) end
        left = left - 1
        for a = 0, on and across - 1 or -1 do
            local u = f.u0 + wide * (a + 0.5 + 0.25 * (i % 2 * 2 - 1) * (across > 1 and 1 or 0)) / across
            local size = pitch * (0.12 + 0.16 * rng:getUniform()) * m
            local hu, ht, b = min(size / f.Lu, wide * 0.3), size * 1.7 / f.Lt * T, f.t0 + T * (i + 0.5) / n
            local z = 0.4 * m
            self:quad(O(u, b - ht, z), O(u + hu, b, z), O(u, b + ht, z), O(u - hu, b, z), r.tone or Fitted.Line)
        end
    end
end

-- Tall slits of light between piers.
function ROWS.slits(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local pitch, depth = r.pitch or 24, -7 * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Void, Fitted.Dark)
    local n = max(1, floor(f.Lt / (pitch * m)))
    for i = 0, n - 1 do
        local b0, b1 = f.t0 + T * i / n, f.t0 + T * (i + 1) / n
        self:block(O, f.u0, f.u1, b0, b0 + (b1 - b0) * 0.55, depth, 0, Fitted.Hull)
        if rng:getUniform() < (r.lit or 0.6) then
            self:sheet(O, f.u0 + wide * 0.1, f.u1 - wide * 0.1, b0 + (b1 - b0) * 0.68, b0 + (b1 - b0) * 0.87,
                depth * 0.8, 1,
                r.tone or Fitted.Window)
        end
    end
end

-- Heavy ribs over a dark recess.
function ROWS.ribs(self, r, f)
    local O, m = f.O, self.m
    local T = f.t1 - f.t0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    local depth = -(r.depth or 8) * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Dark, Fitted.Dark)
    local n = floor(f.Lt / ((r.pitch or 40) * m))
    for i = 0, n - 1 do
        local b = f.t0 + T * (i + 0.5) / n
        self:block(O, f.u0, f.u1, b - tt(5), b + tt(5), depth, (r.height or 2) * m, r.tone or Fitted.Hull, 1, ut(3),
            tt(2))
    end
end

-- Great cargo doors in groups, plating between them: each a shutter of slats sunk between its jambs, a lamp
-- over it, now and then one half open.
function ROWS.doors(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    local depth = -(r.depth or 7) * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Dark, Fitted.Dark)
    local n = max(1, floor(f.Lt / ((r.pitch or 90) * m) + 0.5))
    local jamb = min(tt(7), T / n * 0.14)
    for i = 0, n do
        local b = min(max(f.t0 + T * i / n, f.t0 + jamb), f.t1 - jamb)
        self:block(O, f.u0, f.u1, b - jamb, b + jamb, depth, 1.5 * m, r.tone or Fitted.Hull, 1, ut(1), tt(1))
    end
    local slats = min(max(3, floor(wide * f.Lu / (7 * m))), 7)
    local group, left = true, rng:getInt(2, 4)
    for i = 0, n - 1 do
        local b0, b1 = f.t0 + T * i / n + jamb, f.t0 + T * (i + 1) / n - jamb
        if left == 0 then group, left = not group, group and rng:getInt(1, 3) or rng:getInt(2, 4) end
        left = left - 1
        if b1 > b0 and not group then
            self:block(O, f.u0, f.u1, b0 - jamb * 0.2, b1 + jamb * 0.2, depth, 0, self.rough < 0.6 and Fitted.Light
                or Fitted.Hull, 1)
        elseif b1 > b0 then
            local open = rng:getUniform() < (r.open or 0.12) and floor(slats * 0.6) or 0
            for j = 0, slats - 1 do
                local a, b = f.u0 + wide * (j + 0.08) / slats, f.u0 + wide * (j + 0.92) / slats
                if j >= open then
                    self:block(O, a, b, b0, b1, depth, depth * 0.45, Fitted.Light, 1, ut(0.8))
                elseif j == 0 then
                    self:sheet(O, a, b, b0 + (b1 - b0) * 0.06, b1 - (b1 - b0) * 0.06, depth * 0.95, 1, Fitted.Window)
                end
            end
            local c, half = (b0 + b1) / 2, (b1 - b0) * 0.16
            self:block(O, f.u1 - ut(2.4), f.u1 - ut(0.4), c - half, c + half, depth, 1.2 * m, Fitted.Accent)
        end
    end
end

-- Hangar bays along a flank: deep openings between piers, most of them dark behind their frames, some lit from within,
-- a sill below each.
function ROWS.bays(self, r, f)
    local O, m, rng = f.O, self.m, self.rng
    local T, wide = f.t1 - f.t0, f.u1 - f.u0
    local function ut(x) return x * m / f.Lu end
    local function tt(x) return x * m / f.Lt * T end
    local depth = -(r.depth or 30) * m
    self:channel(O, f.u0, f.u1, f.t0, f.t1, depth, f.k, Fitted.Void, Fitted.Dark)
    local n = max(1, floor(f.Lt / ((r.pitch or 100) * m) + 0.5))
    local pier = min(tt(9), T / n * 0.2)
    for i = 0, n do
        local b = min(max(f.t0 + T * i / n, f.t0 + pier), f.t1 - pier)
        self:block(O, f.u0, f.u1, b - pier, b + pier, depth, 2 * m, r.tone or Fitted.Hull, 1, ut(2), tt(2))
    end
    local lit, left = true, 0
    for i = 0, n - 1 do
        if left <= 0 then lit, left = rng:getUniform() < (r.lit or 0.55), rng:getInt(1, 4) end
        left = left - 1
        local b0, b1 = f.t0 + T * i / n + pier, f.t0 + T * (i + 1) / n - pier
        if b1 > b0 then
            self:block(O, f.u0, f.u0 + wide * 0.12, b0, b1, depth, -1.5 * m, Fitted.Hull)
            if lit then
                -- Its roof lamps, and the light on its back wall.
                self:sheet(O, f.u0 + wide * 0.84, f.u0 + wide * 0.92, b0 + (b1 - b0) * 0.08, b1 - (b1 - b0) * 0.08,
                    depth * 0.35, 1, Fitted.Window)
                self:sheet(O, f.u0 + wide * 0.3, f.u0 + wide * 0.38, b0 + (b1 - b0) * 0.2, b1 - (b1 - b0) * 0.2,
                    depth * 0.96, 1, Fitted.Window)
            else
                self:block(O, f.u0 + wide * 0.16, f.u1 - wide * 0.06, b0, b1, depth, depth * 0.45, Fitted.Panel)
            end
        end
    end
end

---The row `r` as the skin's language makes it.
---@param r HullSkinRow
---@return HullSkinRow
function HullSkin:speak(r)
    local s = self.spoken[r]
    if not s then
        s = {}
        for k, v in pairs(r) do s[k] = v end
        for k, v in pairs(self.language.rows and self.language.rows[r.kind] or {}) do s[k] = v end
        if s.kind == "plate" or s.kind == "step" or s.kind == "terrace" then
            s.length = (s.length or 90) * (self.language.plate or 1)
        end
        self.spoken[r] = s
    end
    return s
end

---The section `points` ({x, y} in -1..1) with its corners as the skin's language stands them.
---@param points number[][]
---@return number[][]
function HullSkin:profile(points)
    local made = self.profiles[points]
    if not made then
        made = {}
        local round, corner = self.language.round, self.language.corner or 1
        for i, p in ipairs(points) do
            local x, y = p[1], p[2]
            if round then
                local l = sqrt(x * x + y * y)
                made[i] = { x / l, y / l }
            else
                made[i] = { (x < 0 and -1 or 1) * math.abs(x) ^ corner, (y < 0 and -1 or 1) * math.abs(y) ^ corner }
            end
        end
        self.profiles[points] = made
    end
    return made
end

-- Kept only where the sweep is coarse (`plainOnly`): the body's shape, for its collision and its far levels.
local COARSE = { windows = Fitted.Void, slits = Fitted.Void, trench = Fitted.Dark, glass = Fitted.Panel,
    fins = Fitted.Panel,
    ribs = Fitted.Dark, doors = Fitted.Dark, bays = Fitted.Void,
    line = Fitted.Line }

-- The least swell (in an edge's length) a coarse sweep still shows: sections of ten sides and more have less.
local FLAT = 0.08
-- The steps along a coarse sweep that are kept: one of more has this share of them, but no fewer than these.
local FAR_STEPS, FAR_SHARE = 24, 0.7

-- The rows with lights in them.
local LIT = { windows = true, slits = true, pores = true, bays = true }

-- A windowed band seen from far: its lit runs, each one strip along it, as bright as its panes are together.
local function litRuns(self, r, f)
    local rng, T, wide = self.rng, f.t1 - f.t0, f.u1 - f.u0
    local n = min(max(1, floor(f.Lt / (90 * self.m))), 20)
    for i = 0, n - 1 do
        if rng:getUniform() < (r.lit or 0.6) then
            local a, b = 0.35 * rng:getUniform(), 1 - 0.35 * rng:getUniform()
            local low = rng:getUniform() * 0.3
            self:sheet(f.O, f.u0 + wide * (0.12 + low), f.u0 + wide * (0.48 + low), f.t0 + T * (i + a) / n,
                f.t0 + T * (i + b) / n, 0.8 * self.m, max(1, ceil(f.k * (b - a) / n)), Fitted.Glazed)
        end
    end
end

---@class HullSkinSweep
---@field k integer|nil Steps along the sweep (32)
---@field open boolean|nil The section's last point does not join its first
---@field cap boolean|nil Closed at both ends
---@field straight boolean|nil Its faces are flat in every language (bars, panels)
---@field about (fun(t: number): number[])|nil The middle its faces look away from (the section's own without it)

---Sweeps the section `sec(t)` (its points, {x, y, z} each) from `t0` to `t1`; `faces[i]` are the rows across the
---face between its points i and i + 1 (used in turn where there are fewer), from the first point to the second.
---@param sec fun(t: number): number[][]
---@param t0 number
---@param t1 number
---@param faces HullSkinRow[][]
---@param o HullSkinSweep|nil
function HullSkin:sweep(sec, t0, t1, faces, o)
    o = o or {}
    local k, made = o.k or 32, {}
    -- From afar a long curve needs fewer steps.
    local least = self.farSteps or FAR_STEPS
    if self.plainOnly and k > least then k = max(least, ceil(k * (self.farShare or FAR_SHARE))) end
    local function at(t)
        local p = made[t]
        if not p then
            p = sec(t)
            made[t] = p
        end
        return p
    end
    local n, e, tm = #at(t0), (t1 - t0) * 1e-3, (t0 + t1) / 2
    local middle = { 0, 0, 0 }
    for _, p in ipairs(at(tm)) do for a = 1, 3 do middle[a] = middle[a] + p[a] / n end end
    if o.about then middle = o.about(tm) end
    -- A round language's faces swell into arcs that meet smoothly at the section's corners.
    local swell = self.language.round and not o.straight and math.tan(math.pi / (2 * (o.open and 2 * n or n))) / 2 or 0
    self.swell = swell
    for i = 1, o.open and n - 1 or n do
        local j = i % n + 1
        local normals = {}
        local function normal(t)
            local q = normals[t]
            if not q then
                local p0, p1 = at(max(t - e, t0)), at(min(t + e, t1))
                local across = sub(p1[j], p1[i])
                if length(across) < 1e-7 then across = sub(at(tm)[j], at(tm)[i]) end
                q = unit(cross(across, sub(lerp(p1[i], p1[j], 0.5), lerp(p0[i], p0[j], 0.5))))
                normals[t] = q
            end
            return q
        end
        local pm, nm = lerp(at(tm)[i], at(tm)[j], 0.5), normal(tm)
        local out = sub(pm, middle)
        local sign = nm[1] * out[1] + nm[2] * out[2] + nm[3] * out[3] < 0 and -1 or 1
        local function O(u, t, h)
            local p = at(t)
            local a, b = p[i], p[j]
            local ex, ey, ez = b[1] - a[1], b[2] - a[2], b[3] - a[3]
            local x, y, z = a[1] + ex * u, a[2] + ey * u, a[3] + ez * u
            if swell > 0 then
                -- The face swells into an arc between its edges.
                local q, l = normal(t), sqrt(ex * ex + ey * ey + ez * ez)
                local out, lean = h + swell * l * 4 * u * (1 - u), l > 1e-9 and h * (2 * u - 1) * 4 * swell / l or 0
                return { x + q[1] * out * sign + ex * lean, y + q[2] * out * sign + ey * lean,
                    z + q[3] * out * sign + ez * lean }
            end
            if h == 0 then return { x, y, z } end
            local q = normal(t)
            return { x + q[1] * h * sign, y + q[2] * h * sign, z + q[3] * h * sign }
        end
        local Lt, Lu, last = 0, 0, nil
        for s = 0, 16 do
            local p = at(t0 + (t1 - t0) * s / 16)
            local mid = lerp(p[i], p[j], 0.5)
            if last then Lt = Lt + length(sub(mid, last)) end
            last = mid
            if s % 4 == 0 then Lu = Lu + length(sub(p[j], p[i])) / 5 end
        end
        Lu, Lt = max(Lu, 1e-6), max(Lt, 1e-6)
        self.flip = sign < 0
        local rows, total, u = faces[(i - 1) % #faces + 1], 0, 0
        for _, r in ipairs(rows) do total = total + r.w end
        for _, asked in ipairs(rows) do
            local r = self:speak(asked)
            local f = { O = O, u0 = u, u1 = u + r.w / total, t0 = t0, t1 = t1, Lu = Lu, Lt = Lt, k = k }
            u = f.u1
            self.fine = not self.plainOnly and f.Lu / self.m > 40 and 5 or 2
            -- From afar a face that hardly swells is flat.
            if self.plainOnly and swell < FLAT then self.fine = 1 end
            if self.plainOnly then
                self:sheet(O, f.u0, f.u1, t0, t1, 0, k, COARSE[r.kind] or r.tone or Fitted.Hull)
                if LIT[r.kind] then litRuns(self, r, f) end
            elseif (f.u1 - f.u0) * Lu < 2 * self.m or r.kind == "scales" and (f.u1 - f.u0) * Lu < 24 * self.m then
                self:sheet(O, f.u0, f.u1, t0, t1, 0, k, Fitted.Hull)
            else
                ROWS[r.kind](self, r, f)
            end
        end
        self.flip = false
    end
    self.swell = 0
    if o.cap then
        for _, t in ipairs({ t0, t1 }) do
            local p, c = at(t), { 0, 0, 0 }
            for _, q in ipairs(p) do for a = 1, 3 do c[a] = c[a] + q[a] / n end end
            local other = at(t == t0 and t0 + (t1 - t0) * 0.05 or t1 - (t1 - t0) * 0.05)
            local d = cross(sub(p[1], c), sub(p[2], c))
            local e = sub(other[1], p[1])
            self.flip = d[1] * e[1] + d[2] * e[2] + d[3] * e[3] > 0
            for i = 1, n do self:quad(c, p[i], p[i % n + 1], c, o.capTone or Fitted.Dark) end
        end
        self.flip = false
    end
end

---A drum or ring: the section `points` ({radius, height} each, along z) turned about z from `a0` to `a1`.
---@param points number[][]
---@param faces HullSkinRow[][]
---`o.from` ({r, z}) is what its faces look away from instead: a bowl's wall seen from inside.
---@param o table|nil `HullSkinSweep`'s, with a0, a1 (a full turn), c (its centre) and solid (a drum: it looks
---away from its axis, not from its section's middle)
function HullSkin:turn(points, faces, o)
    o = o or {}
    local c, r, z = o.c or { 0, 0, 0 }, 0, 0
    for _, p in ipairs(points) do r, z = r + p[1] / #points, z + p[2] / #points end
    if o.solid then r = 0 end
    if o.from then r, z = o.from[1], o.from[2] end
    self:sweep(function(t)
        local cos, sin, s = math.cos(t), math.sin(t), {}
        for i, p in ipairs(points) do s[i] = { c[1] + p[1] * cos, c[2] + p[1] * sin, c[3] + p[2] } end
        return s
    end, o.a0 or 0, o.a1 or 2 * math.pi, faces, { k = o.k or 96, open = o.open, cap = o.cap,
        about = function(t) return { c[1] + r * math.cos(t), c[2] + r * math.sin(t), c[3] + z } end })
end

---A beam: the section `profile` ({x, y} in -1..1) carried along `at(t)` = {o, x, y, w, h}: its middle, its unit
---side and up, its half width and height there.
function HullSkin:beam(at, t0, t1, profile, faces, o)
    if not (o and o.straight) then profile = self:profile(profile) end
    self:sweep(function(t)
        local f, s = at(t), {}
        for i, p in ipairs(profile) do
            local a, b = p[1] * f.w, p[2] * f.h
            s[i] = { f.o[1] + f.x[1] * a + f.y[1] * b, f.o[2] + f.x[2] * a + f.y[2] * b,
                f.o[3] + f.x[3] * a + f.y[3] * b }
        end
        return s
    end, t0, t1, faces, o or { k = 24, cap = true })
end

---Builds what `fn` builds with its detail `by` times as large, its plates as thin as before: many copies of one thing
---need less on each.
---@param by number
---@param fn fun()
function HullSkin:larger(by, fn)
    local m, thin = self.m, self.thin
    self.m, self.thin = m * by, thin or m
    fn()
    self.m, self.thin = m, thin
end

---A body along z through `profile` ({z, r} each, z rising), straight between its points: a drum, a tank, a bow.
---@param section number[][] Its section, {x, y} in -1..1
---@param faces HullSkinRow[][]
---@param o table|nil `HullSkinSweep`'s (capped, 16 steps), with x, y (its axis) and high (its height by its width)
function HullSkin:drum(profile, section, faces, o)
    o = o or {}
    local z0, z1 = profile[1][1], profile[#profile][1]
    self:beam(function(t)
        local z, r = z0 + (z1 - z0) * t, profile[#profile][2]
        for i = 2, #profile do
            local a, b = profile[i - 1], profile[i]
            if z <= b[1] then
                r = a[2] + (b[2] - a[2]) * (z - a[1]) / max(b[1] - a[1], 1e-6)
                break
            end
        end
        return { o = { o.x or 0, o.y or 0, z }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, w = r, h = r * (o.high or 1) }
    end, 0, 1, section, faces, { k = o.k or 16, cap = true, capTone = o.capTone or Fitted.Hull, straight = o.straight })
end

local BOX = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }

---The unit side and up of a beam running along `d`.
local function sides(d)
    local x = unit(cross(d, math.abs(d[3]) > 0.9 and { 1, 0, 0 } or { 0, 0, 1 }))
    return x, cross(x, d)
end

---A plain bar from `a` to `b`, half widths `w` and `h`.
function HullSkin:bar(a, b, w, h, tone)
    local x, y = sides(unit(sub(b, a)))
    tone = tone or Fitted.Hull
    self:beam(function(t) return { o = lerp(a, b, t), x = x, y = y, w = w, h = h or w } end, 0, 1, BOX,
        { { { w = 1, kind = "plain", tone = tone } } },
        { k = 1, cap = not self.plainOnly, straight = true, capTone = tone })
end

---An antenna needle from `a` to `b`, thinning in stages, a red light at its tip.
function HullSkin:needle(a, b, w)
    local d = unit(sub(b, a))
    local x, y = sides(d)
    local round = {}
    local n = self.plainOnly and 4 or 8
    for i = 0, n - 1 do round[i + 1] = { math.cos(i * 2 * math.pi / n), math.sin(i * 2 * math.pi / n) } end
    local plain = { { { w = 1, kind = "plain", tone = Fitted.Hull } } }
    for _, s in ipairs({ { 0, 0.32, 1 }, { 0.3, 0.62, 0.55 }, { 0.6, 1, 0.25 } }) do
        self:beam(function(t) return { o = lerp(a, b, t), x = x, y = y, w = w * s[3], h = w * s[3] } end, s[1], s[2],
            round,
            plain, { k = self.plainOnly and 1 or 2, cap = not self.plainOnly })
    end
    local e, light = 3 * self.m, self.builder.Light.Red
    self.builder:tagged(self.builder.Tag.Light + light, function()
        self.builder:panel({ b[1], b[2], b[3], e, e, e }, { b[1] + d[1] * e, b[2] + d[2] * e, b[3] + d[3] * e, e, e,
            e })
    end)
end

---A lattice girder from `a` to `b`, half width `w`, its members `r`.
function HullSkin:lattice(a, b, w, r)
    local d = sub(b, a)
    local n = max(1, floor(length(d) / (w * 2) + 0.5))
    local x, y = sides(unit(d))
    local function corner(i, k)
        local o, q = lerp(a, b, i / n), BOX[(k - 1) % 4 + 1]
        return { o[1] + (x[1] * q[1] + y[1] * q[2]) * w, o[2] + (x[2] * q[1] + y[2] * q[2]) * w,
            o[3] + (x[3] * q[1] + y[3] * q[2]) * w }
    end
    for k = 1, 4 do
        self:bar(corner(0, k), corner(n, k), r)
        for i = 0, n do
            if i < n then self:bar(corner(i, k), corner(i + 1, k + 1), r * 0.55, nil, Fitted.Dark) end
            if not self.plainOnly then self:bar(corner(i, k), corner(i, k + 1), r * 0.7) end
        end
    end
end

---A lit docking mouth at `o` opening along `d` (unit, level), half sizes `w`, `h`, `deep` into the hull, marked
---as a port.
function HullSkin:mouth(o, d, w, h, deep)
    local x, y = sides(d)
    local function P(a, b, c)
        return { o[1] + x[1] * a + y[1] * b + d[1] * c, o[2] + x[2] * a + y[2] * b + d[2] * c,
            o[3] + x[3] * a + y[3] * b + d[3] * c }
    end
    local rim = min(w, h) * 0.18
    self.flip = true
    for _, q in ipairs({ { -w - rim, w + rim, h, h + rim }, { -w - rim, w + rim, -h - rim, -h }, { -w - rim, -w, -h,
        h },
        { w, w + rim, -h, h } }) do
        self:block(function(u, t, z) return P(q[1] + (q[2] - q[1]) * u, q[3] + (q[4] - q[3]) * t, z) end, 0, 1, 0, 1,
            -deep,
            rim * 0.8, Fitted.Hull)
    end
    local back = -deep * 0.98
    self:quad(P(-w, -h, back), P(w, -h, back), P(w, h, back), P(-w, h, back), Fitted.Void)
    self.flip = false
    if not self.plainOnly then
        for i = 0, 5 do
            local c0 = -deep * (0.05 + 0.16 * i)
            local c1 = c0 - deep * 0.035
            local a, b, l = w * 0.985, h * 0.985, Fitted.Window
            self:quad(P(-a, -h * 0.8, c0), P(-a, h * 0.8, c0), P(-a, h * 0.8, c1), P(-a, -h * 0.8, c1), l)
            self:quad(P(a, -h * 0.8, c0), P(a, -h * 0.8, c1), P(a, h * 0.8, c1), P(a, h * 0.8, c0), l)
            self:quad(P(-w * 0.75, b, c0), P(w * 0.75, b, c0), P(w * 0.75, b, c1), P(-w * 0.75, b, c1), l)
        end
        for _, s in ipairs({ -1, 1 }) do
            self:bar(P(s * (w + rim * 0.5), -h * 0.5, rim * 0.85), P(s * (w + rim * 0.5), h * 0.5, rim * 0.85),
                rim * 0.12, nil,
                Fitted.Line)
        end
    end
    self.builder:port(o[1], o[2], o[3], d[1], d[2], d[3])
end

return HullSkin
