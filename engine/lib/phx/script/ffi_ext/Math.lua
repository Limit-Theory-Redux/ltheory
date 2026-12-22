---@class (exact) Math
---@field Tau number
---@field Pi number
---@field Pi2 number
---@field Pi4 number
---@field Pi6 number
---@field Infinity number
---@field Float32MaxInt number
---@field Float64MaxInt number
---@field ToRadians fun(degrees: number): number
---@field ToDegrees fun(radians: number): number
---@field Approx fun(a: number, b: number): boolean
---@field Avg fun(a: number, b: number): number
---@field DivAndMod fun(x: number, divisor: number): (number, number)
---@field EMA fun(last: number, current: number, dt: number, period: number): number
---@field GeomAvg fun(a: number, b: number): number
---@field Lerp fun(a: number, b: number, t: number): number
---@field LerpSnap fun(a: number, b: number, t: number): number
---@field Impact fun(pSrc: Position, pDst: Position, vSrc: Vec3f, vDst: Vec3f, speed: number): number?, Position?
---@field InverseLerp fun(a: number, b: number, v: number): number
---@field OrthoVector fun(e1: Vec3f): Vec3f
---@field OrthoBasis fun(e1: Vec3f): (Vec3f, Vec3f)
---@field IsInfinite fun(x: number): boolean
---@field IsNaN fun(x: number): boolean
---@field IsOk fun(x: number): boolean
---@field AbsMax fun(a: number, b: number): number
---@field SmoothStep3 fun(x: number): number
---@field SmoothStep5 fun(x: number): number
---@field SmoothStep7 fun(x: number): number
---@field Round fun(x: number): number
---@field Saturate fun(x: number): number
---@field Sign fun(x: number): number
---@field Sign0 fun(x: number): number
---@field Snap fun(x: number, a: number, b: number, epsilon: number): number
---@field Spherical fun(radius: number, pitch: number, yaw: number): Vec3f
---@field Wrap fun(x: number, min: number, max: number): number

---@param t Math
---@param _mt FfiMetatable<Math>
function onDef_Math(t, _mt)
    t.Tau           = 6.283185307179586232
    t.Pi            = 3.141592653589793116
    t.Pi2           = 1.570796326794896558
    t.Pi4           = 0.785398163397448279
    t.Pi6           = 0.52359877559829881566
    t.Infinity      = math.huge

    t.Float32MaxInt = 16777216         -- 2^24
    t.Float64MaxInt = 9007199254740992 -- 2^53

    t.ToRadians     = rad
    t.ToDegrees     = deg

    ---@param a number
    ---@param b number
    ---@return boolean
    t.Approx        = function(a, b)
        return abs(a - b) < 1e-4
    end

    ---@param a number
    ---@param b number
    ---@return number
    t.Avg           = function(a, b)
        return (a + b) / 2.0
    end

    ---@param x number
    ---@param divisor number
    ---@return number
    ---@return number
    t.DivAndMod     = function(x, divisor)
        local div = floor(x / divisor)
        local mod = x - div * divisor
        return div, mod
    end

    -- Exponential moving average
    ---@param last number
    ---@param current number
    ---@param dt number
    ---@param period number
    ---@return number
    t.EMA           = function(last, current, dt, period)
        local factor = exp(-dt / period)
        return factor * last + (1.0 - factor) * current
    end

    ---@param a number
    ---@param b number
    ---@return number
    t.GeomAvg       = function(a, b)
        return (sqrt(a * b))
    end

    ---@param a number
    ---@param b number
    ---@param factor number
    ---@return number
    t.Lerp          = function(a, b, factor)
        return a + (b - a) * factor
    end

    ---@param a number
    ---@param b number
    ---@param factor number
    ---@return number
    t.LerpSnap      = function(a, b, factor)
        local r = a + (b - a) * factor
        if abs(a - r) < 1e-3 then r = a end
        if abs(b - r) < 1e-3 then r = b end
        return r
    end

    -- Compute projectile impact time and point given position and velocity of
    -- source / destination + closing speed of projectile. Assumes projectile
    -- inherits the velocity of source (in addition to the closing speed).
    -- Returns impact_time, impact_point or nil if no solution exists
    ---@param pSrc Position
    ---@param pDst Position
    ---@param vSrc Vec3f
    ---@param vDst Vec3f
    ---@param speed number
    ---@return number?
    ---@return Position?
    t.Impact        = function(pSrc, pDst, vSrc, vDst, speed)
        local dp = pDst - pSrc
        local dv = vDst - vSrc
        local a = dv:lengthSquared() - speed * speed
        local b = 2.0 * dv:dot(dp)
        local c = dp:lengthSquared()
        local d = b * b - 4.0 * a * c
        if d <= 0 then return nil end
        d = sqrt(d)
        local impactTime = max((-b - d) / (2.0 * a), (-b + d) / 2.0 * a)
        return impactTime, pDst + dv:scale(impactTime)
    end

    ---@param a number
    ---@param b number
    ---@param v number
    ---@return number
    t.InverseLerp   = function(a, b, v)
        return (v - a) / (b - a)
    end

    ---@param e1 Vec3f
    ---@return Vec3f
    t.OrthoVector   = function(e1)
        local absY = abs(e1.y)
        if absY < 0.5 then
            return Vec3f(e1.z, 0, -e1.x):normalize()
        else
            return Vec3f(e1.y, -e1.x, 0):normalize()
        end
    end

    ---@param e1 Vec3f
    ---@return Vec3f
    ---@return Vec3f
    t.OrthoBasis    = function(e1)
        local e2 = Math.OrthoVector(e1)
        local e3 = e1:cross(e2):normalize()
        return e2, e3
    end

    ---@param x number
    ---@return boolean
    t.IsInfinite    = function(x)
        return x == math.huge or x == -math.huge
    end

    ---@param x number
    ---@return boolean
    t.IsNaN         = function(x)
        return x ~= x
    end

    ---@param x number
    ---@return boolean
    t.IsOk          = function(x)
        return not Math.IsInfinite(x) and not Math.IsNaN(x)
    end

    ---@param a number
    ---@param b number
    ---@return number
    t.AbsMax        = function(a, b)
        return abs(b) > abs(a) and b or a
    end

    -- Smoothstep 3rd order ('Smoothstep')
    -- 3x^2 - 2x^3
    ---@param x number
    ---@return number
    t.SmoothStep3   = function(x)
        return x * x * (3 - 2 * x)
    end

    -- Smoothstep 5th order ('Smootherstep')
    -- 6x^5 - 15x^4 + 10x^3
    ---@param x number
    ---@return number
    t.SmoothStep5   = function(x)
        return x * x * x * (10 + x * (-15 + 6 * x))
    end

    -- Smoothstep 7th order ('Smootheststep')
    -- -20x^7 + 70x^6 - 84x^5 + 35x^4
    ---@param x number
    ---@return number
    t.SmoothStep7   = function(x)
        return x * x * x * x * (35 + x * (-84 + x * (70 - 20 * x)))
    end

    ---@param x number
    ---@return number
    t.Round         = function(x)
        return floor(x + 0.5)
    end

    ---@param x number
    ---@return number
    t.Saturate      = function(x)
        return max(0.0, min(1.0, x))
    end

    ---@param x number
    ---@return number
    t.Sign          = function(x)
        return (x >= 0 and 1) or -1
    end

    ---@param x number
    ---@return number
    t.Sign0         = function(x)
        return (x > 0 and 1) or (x < 0 and -1) or 0
    end

    ---@param x number
    ---@param a number
    ---@param b number
    ---@param epsilon number
    ---@return number
    t.Snap          = function(x, a, b, epsilon)
        if abs(x - a) < epsilon then return a end
        if abs(x - b) < epsilon then return b end
        return x
    end

    ---@param radius number
    ---@param pitch number
    ---@param yaw number
    ---@return Vec3f
    t.Spherical     = function(radius, pitch, yaw)
        return (Vec3f(
            radius * cos(pitch) * cos(yaw),
            radius * sin(pitch),
            radius * cos(pitch) * sin(yaw)))
    end

    -- WARNING : Integers only! Floats will wrap incorrectly.
    ---@param x number
    ---@param min number
    ---@param max number
    ---@return number
    t.Wrap          = function(x, min, max)
        -- NOTE : Lua's integer mod function wraps negative back to positive,
        --        hence the following simple formula works:
        --           wrapped = offset % range + min
        return (x - min) % (max - min + 1) + min
    end
end
