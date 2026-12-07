-- A hull's radius along its length from an IFS "flame" (the hull-constructor prototype): two affine
-- maps, the main one most of the time and a branch now and then, iterated from a point; the points
-- that fall along the length give the profile's width there. The presets are the prototype's maps;
-- the random choices come from the seed. `radii` turns the point cloud into a smooth radius per
-- station, which a loft can close into a surface.
-- Design: doc/script/ship-generators.md

---@class FlameProfile
---@overload fun(self: FlameProfile): FlameProfile class internal
---@overload fun(): FlameProfile class external
local FlameProfile = Class("FlameProfile", function() end)

---The maps of each preset: {a, b, c, d, e, f} for x' = a x + b y + e, y' = c x + d y + f.
FlameProfile.presets = {
    bifurcated = { main = { 0.82, 0.12, -0.12, 0.82, 0.0, 1.2 }, branch = { -0.40, 0.20, 0.20, 0.40, 0.5, 0.8 } },
    classic = { main = { 0.85, 0.04, -0.04, 0.85, 0.0, 1.6 }, branch = { 0.20, -0.26, 0.23, 0.22, 0.0, 1.6 } },
    serrated = { main = { 0.75, 0.25, -0.15, 0.75, 0.0, 1.8 }, branch = { 0.35, 0.00, 0.00, 0.35, -0.4, 1.1 } },
    bulbous = { main = { 0.88, 0.01, -0.01, 0.88, 0.0, 1.0 }, branch = { 0.50, -0.10, 0.10, 0.50, 0.0, 1.4 } },
    plasma = { main = { 0.80, -0.08, 0.15, 0.80, 0.1, 1.5 }, branch = { 0.28, 0.30, -0.20, 0.28, -0.2, 1.3 } },
}
FlameProfile.presetNames = { "bifurcated", "classic", "serrated", "bulbous", "plasma" }

---The flame's points: `u` its width, `v` its place along the length (0 to 1).
---@param rng RNG
---@param options { preset: string|nil, count: integer|nil, noise: number|nil, pinch: number|nil, branch: number|nil }
---@return { u: number, v: number }[]
function FlameProfile:sample(rng, options)
    local maps = self.presets[options.preset or "bifurcated"] or self.presets.bifurcated
    local count, noise, pinch = options.count or 150, options.noise or 0.05, options.pinch or 1.1
    local branch = options.branch or 0.18
    local points = {}
    local x, y = 0.1, 0.1
    for i = 1, count * 8 do
        local t = rng:getUniform() < branch and maps.branch or maps.main
        x, y = t[1] * x + t[2] * y + t[5], t[3] * x + t[4] * y + t[6]
        if i > 50 then
            local v = y / 10
            if v >= 0 and v <= 1 then
                local u = math.abs(x) * 0.35 * v ^ pinch
                if noise > 0 then u = math.max(0.01, u + (math.sin(v * 25) + math.cos(x * 10)) * noise) end
                points[#points + 1] = { u = u, v = v }
                if #points >= count then break end
            end
        end
    end
    return points
end

---A radius at each of `stations` places along the length (station 1 at v = 0): the widest flame
---point near each, gaps filled from the neighbours, smoothed, closing in over the last stretch to the
---tail (`tail`: the share it closes by, 0.55 by default; the flame alone only widens, and its tail would
---end in a flat face), never under `floor` of the widest.
---@param points { u: number, v: number }[]
---@param stations integer
---@param floor number|nil The least radius, as a share of the largest (0.08 by default)
---@param tail number|nil
---@return number[] radii
function FlameProfile:radii(points, stations, floor, tail)
    local widest = {}
    for _, p in ipairs(points) do
        local k = math.min(stations, math.floor(p.v * (stations - 1) + 0.5) + 1)
        widest[k] = math.max(widest[k] or 0, p.u)
    end
    -- Fill the stations no point fell near from the nearest ones on either side.
    local radii = {}
    for k = 1, stations do
        if widest[k] then
            radii[k] = widest[k]
        else
            local lo, hi = k - 1, k + 1
            while lo >= 1 and not widest[lo] do lo = lo - 1 end
            while hi <= stations and not widest[hi] do hi = hi + 1 end
            local a, b = widest[lo], widest[hi]
            if a and b then
                radii[k] = a + (b - a) * (k - lo) / (hi - lo)
            else
                radii[k] = a or b or 0
            end
        end
    end
    local smooth, largest = {}, 0
    for k = 1, stations do
        local a, b, c = radii[math.max(1, k - 1)], radii[k], radii[math.min(stations, k + 1)]
        local v = (k - 1) / math.max(stations - 1, 1)
        local closing = math.max(0, math.min(1, (v - 0.7) / 0.3))
        smooth[k] = (0.25 * a + 0.5 * b + 0.25 * c) * (1 - (tail or 0.55) * closing * closing * (3 - 2 * closing))
        largest = math.max(largest, smooth[k])
    end
    local least = largest * (floor or 0.08)
    for k = 1, stations do smooth[k] = math.max(smooth[k], least) end
    return smooth
end

---The flame's points as the prototypes loft them: sorted along the length, each a ring of its own
---(points closer than `minGap` merged, the wider kept), with the prototypes' scale: z = (v - 0.5) *
---`length`, radius = u * `radiusScale` (8, the prototypes' 20 * 0.4: a longer hull is slenderer). The
---jagged run of radii is the hull's crystalline outline.
---@param points { u: number, v: number }[]
---@param length number
---@param minGap number|nil In v, 0.004 by default
---@param radiusScale number|nil
---@return { z: number, r: number, v: number }[]
function FlameProfile:stations(points, length, minGap, radiusScale)
    local scale = radiusScale or 8
    table.sort(points, function(a, b) return a.v < b.v end)
    local out = {}
    for _, p in ipairs(points) do
        local last = out[#out]
        if last and p.v - last.v < (minGap or 0.004) then
            if p.u * scale > last.r then last.r = p.u * scale end
        else
            out[#out + 1] = { z = (p.v - 0.5) * length, r = p.u * scale, v = p.v }
        end
    end
    return out
end

return FlameProfile()
