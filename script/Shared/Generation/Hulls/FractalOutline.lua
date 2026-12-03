-- A mirrored hull cross-section from fractal flame variations (the fractal-flame prototype): a base
-- curve down the right side is bent by a weighted sum of the classic flame variations (linear,
-- sinusoidal, spherical, swirl, horseshoe, polar), and its mirror closes the left side. The outline
-- is resampled to a fixed point count so a loft can join it ring to ring.
-- Design: doc/script/ship-generators.md

---@class FractalOutline
---@overload fun(self: FractalOutline): FractalOutline class internal
---@overload fun(): FractalOutline class external
local FractalOutline = Class("FractalOutline", function() end)

---@class FlameWeights
---@field linear number|nil
---@field sine number|nil
---@field spherical number|nil
---@field swirl number|nil
---@field horseshoe number|nil
---@field polar number|nil

---The weighted flame variations at a point.
---@param x number
---@param y number
---@param w FlameWeights
---@return number, number
local function variations(x, y, w)
    local fx, fy = 0, 0
    local r2 = x * x + y * y + 1e-4
    local r = math.sqrt(r2)
    if (w.linear or 0) > 0 then fx, fy = fx + w.linear * x, fy + w.linear * y end
    if (w.sine or 0) > 0 then fx, fy = fx + w.sine * math.sin(x), fy + w.sine * math.sin(y) end
    if (w.spherical or 0) > 0 then fx, fy = fx + w.spherical * x / r2, fy + w.spherical * y / r2 end
    if (w.swirl or 0) > 0 then
        local s, c = math.sin(r2), math.cos(r2)
        fx, fy = fx + w.swirl * (x * s - y * c), fy + w.swirl * (x * c + y * s)
    end
    if (w.horseshoe or 0) > 0 then
        fx, fy = fx + w.horseshoe * (x - y) * (x + y) / r, fy + w.horseshoe * 2 * x * y / r
    end
    if (w.polar or 0) > 0 then
        fx, fy = fx + w.polar * math.atan2(y, x) / math.pi, fy + w.polar * (r - 1)
    end
    return fx, fy
end

---The outline: `count` points {x, y} anticlockwise seen from +z (the right side up its height, then
---the mirrored left side down), centred on its middle, in the prototype's units (about 7 wide and 10
---tall with the default weights).
---@param weights FlameWeights
---@param count integer An even number of points
---@return number[][]
function FractalOutline:points(weights, count)
    local steps = 30
    local right = {}
    for i = 0, steps do
        local t = i / steps
        -- The prototype's base curve, bottom to top: a bulge out to the right.
        local x, y = variations(math.sin(t * math.pi) * 3.5, -5 + t * 10, weights)
        right[#right + 1] = { math.max(0, x), y }
    end
    -- The closed path: up the right side, down the mirrored left side.
    local path = {}
    for i = 1, #right do path[#path + 1] = right[i] end
    for i = #right, 1, -1 do path[#path + 1] = { -right[i][1], right[i][2] } end
    -- Resampled to `count` points by length along the path.
    local lengths, total = { 0 }, 0
    for i = 2, #path do
        local dx, dy = path[i][1] - path[i - 1][1], path[i][2] - path[i - 1][2]
        total = total + math.sqrt(dx * dx + dy * dy)
        lengths[i] = total
    end
    local out, j = {}, 2
    for k = 0, count - 1 do
        local at = total * k / count
        while j < #path and lengths[j] < at do j = j + 1 end
        local span = math.max(lengths[j] - lengths[j - 1], 1e-9)
        local f = (at - lengths[j - 1]) / span
        out[#out + 1] = { path[j - 1][1] + (path[j][1] - path[j - 1][1]) * f, path[j - 1][2] + (path[j][2] - path[j - 1][2]) * f }
    end
    -- Centred, about 1 across.
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(out) do
        minX, maxX = math.min(minX, p[1]), math.max(maxX, p[1])
        minY, maxY = math.min(minY, p[2]), math.max(maxY, p[2])
    end
    local cx, cy = (minX + maxX) / 2, (minY + maxY) / 2
    for _, p in ipairs(out) do p[1], p[2] = p[1] - cx, p[2] - cy end
    -- Up the right side (x > 0, y rising) and down the left: anticlockwise seen from +z.
    return out
end

return FractalOutline()
