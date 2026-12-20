local Parametric = {}

---@return GenParametricFn
function Parametric.Circle()
    return Parametric.Ellipse(1, 1)
end

---@param sx number|nil
---@param sy number|nil
---@return GenParametricFn
function Parametric.Ellipse(sx, sy)
    sx, sy = sx or 1, sy or 2
    return function(t)
        return Vec2d(sx * cos(t), sy * sin(t))
    end
end

---@param sx number|nil
---@return GenParametricFn
function Parametric.Shroom(sx)
    sx = sx or 3
    return function(t)
        return Vec2d((sx + cos(t)) * cos(t),
            (sx + sin(t)) * sin(t))
    end
end

-- Curvy diamond shape
-- 3-prong:        a = 3
-- 4-prong:        a = 4 etc..
-- 4-prong default
-- divides each result by a to guaruntee that
-- the resulting shape has a max radius of (about) a
---@param a number|nil
---@return GenParametricFn
function Parametric.Hypocycloid(a)
    a = a or 5
    a = a - 1
    return function(t)
        return Vec2d(
            (a * cos(t) + cos(a * t)) / a,
            (a * sin(t) - sin(a * t)) / a
        )
    end
end

---@param sx number|nil
---@param sy number|nil
---@return GenParametricFn
function Parametric.Parabola(sx, sy)
    sx, sy = sx or 1, sy or 1
    return function(t)
        return Vec2d(sx * cos(2 * t), sy * sin(t))
    end
end

---@param sx number|nil
---@param sy number|nil
---@return GenParametricFn
function Parametric.Rectangle(sx, sy)
    sx, sy = sx or 1, sy or 1
    return function(t)
        local c, s = cos(t), sin(t)
        return Vec2d(
            sx * (abs(c) * c - abs(s) * s),
            sy * (abs(c) * c + abs(s) * s))
    end
end

---@param rng RNG
---@return GenParametricFn|nil
function Parametric.Random(rng)
    local curveType = rng:getInt(1, 6)
    local sx = rng:getUniformRange(0.5, 2.0)
    local sy = rng:getUniformRange(0.5, 2.0)
    if curveType == 1 then return Parametric.Ellipse(sx, sy) end
    if curveType == 2 then return Parametric.Hypocycloid(rng:getInt(3, 10)) end
    if curveType == 3 then return Parametric.Parabola(sx, sy) end
    if curveType == 4 then return Parametric.Rectangle(sx, sy) end
    if curveType == 5 then return Parametric.Shroom(rng:getUniformRange(2, 5)) end
    if curveType == 6 then return Parametric.Circle() end
end

-- only returns functions with radial symmetry
---@param rng RNG
---@return GenParametricFn|nil
function Parametric.RandomRadial(rng)
    local curveType = rng:getInt(1, 3)
    local sx = rng:getUniformRange(0.5, 2.0)
    local sy = rng:getUniformRange(0.5, 2.0)
    if curveType == 1 then return Parametric.Ellipse(sx, sy) end
    if curveType == 2 then return Parametric.Hypocycloid(rng:getInt(3, 10)) end
    if curveType == 3 then return Parametric.Circle() end
end

return Parametric
