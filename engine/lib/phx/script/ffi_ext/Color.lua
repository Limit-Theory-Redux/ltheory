---@param t fun(r?: number, g?: number, b?: number, a?: number): Color
---@param mt FfiMetatable<Color>
function onDef_Color_t(t, mt)
    local Color = t

    mt.__index.clone = function(self)
        return (Color(self.r, self.g, self.b, self.a))
    end

    ---@param self Color
    ---@param amount number
    mt.__index.desaturate = function(self, amount)
        -- Each channel `amount` of the way to the grey of the same brightness
        local x = (self.r + self.g + self.b) / 3.0
        self.r = self.r + (x - self.r) * amount
        self.g = self.g + (x - self.g) * amount
        self.b = self.b + (x - self.b) * amount
    end

    ---@param self Color
    ---@param target Color
    ---@param factor number
    ---@return Color
    mt.__index.lerp = function(self, target, factor)
        return Color(
            (1.0 - factor) * self.r + factor * target.r,
            (1.0 - factor) * self.g + factor * target.g,
            (1.0 - factor) * self.b + factor * target.b,
            (1.0 - factor) * self.a + factor * target.a)
    end

    mt.__index.lum = function(self)
        return 0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b
    end

    mt.__index.toVec3 = function(self)
        return Vec3f(self.r, self.g, self.b)
    end
end

--------------------------------------------------------------------------------

---@param p number
---@param q number
---@param t number
---@return number
local function hueComponent(p, q, t)
    if t < 0 then t = t + 1 end
    if t > 1 then t = t - 1 end
    if t < 1 / 6 then return p + (q - p) * 6 * t end
    if t < 1 / 2 then return q end
    if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
    return p;
end

---@param t Color
---@param _mt FfiMetatable<Color>
function onDef_Color(t, _mt)
    ---@param h number
    ---@param s number
    ---@param l number
    ---@return Color
    t.FromHSL = function(h, s, l)
        ---@type number
        local q
        if l < 0.5 then
            q = l * (1 + s)
        else
            q = l + s - l * s
        end

        local p = 2 * l - q;
        local r = hueComponent(p, q, h + 1 / 3);
        local g = hueComponent(p, q, h);
        local b = hueComponent(p, q, h - 1 / 3);
        return (Color(r, g, b))
    end

    ---@param K number
    ---@param gamma? number
    ---@return Color
    t.FromTemperature = function(K, gamma)
        K = K / 100
        gamma = gamma or 2.2
        ---@type number, number, number
        local r, g, b

        if K <= 66 then
            r = 255
        else
            r = 329.698727446 * ((K - 60) ^ -0.1332047592)
        end

        if K <= 66 then
            g = 99.4708025861 * log(K) - 161.1195681661
        else
            g = 288.1221695283 * ((K - 60) ^ -0.0755148492)
        end

        if K >= 66 then
            b = 255
        elseif K <= 19 then
            b = 0
        else
            b = 138.5177312231 * log(K - 10) - 305.0447927307
        end
        r = Math.Clamp(r / 255, 0, 1) ^ gamma
        g = Math.Clamp(g / 255, 0, 1) ^ gamma
        b = Math.Clamp(b / 255, 0, 1) ^ gamma
        local l = sqrt(r * r + g * g + b * b)
        return (Color(r / l, g / l, b / l))
    end

    ---@param rng RNG
    ---@param minHue number
    ---@param maxHue number
    ---@param minSat number
    ---@param maxSat number
    ---@param minLum number
    ---@param maxLum number
    ---@return Color
    t.Random = function(rng, minHue, maxHue, minSat, maxSat, minLum, maxLum)
        local hue = rng:getUniformRange(minHue, maxHue)
        local sat = rng:getUniformRange(minSat, maxSat)
        local lum = rng:getUniformRange(minLum, maxLum)
        return (Color.FromHSL(hue, sat, lum))
    end

    ---@type ffi.ctype*?
    local colorType
    ---@type ffi.ctype*?
    local vec3fType
    ---@type ffi.ctype*?
    local vec4fType

    ---@alias ColorTable number[]|{ r?: number, g?: number, b?: number, a?: number, x?: number, y?: number, z?: number, w?: number }

    --- Normalize any color representation (`Color`, `Vec3f`, `Vec4f`, `{r, g, b[, a]}`,
    --- or `{x, y, z[, w]}`) into a `Color`. Uses `ffi.istype` on cdata because reading
    --- a missing struct field in LuaJIT throws instead of returning `nil`.
    ---@param value Color|Vec3f|Vec4f|ColorTable|nil
    ---@param alpha? number optional alpha override
    ---@return Color
    t.from = function(value, alpha)
        if value == nil then
            return Color(1, 1, 1, alpha or 1)
        end
        if type(value) == "cdata" then
            colorType = colorType or ffi.typeof("Color")
            if ffi.istype(colorType, value) then
                ---@cast value -Vec3f, -Vec4f, -ColorTable, -nil
                return Color(value.r, value.g, value.b, alpha ~= nil and alpha or value.a)
            end
            vec4fType = vec4fType or ffi.typeof("Vec4f")
            if ffi.istype(vec4fType, value) then
                ---@cast value -Color, -Vec3f, -ColorTable, -nil
                return Color(value.x, value.y, value.z, alpha ~= nil and alpha or value.w)
            end
            vec3fType = vec3fType or ffi.typeof("Vec3f")
            if ffi.istype(vec3fType, value) then
                ---@cast value -Color, -Vec4f, -ColorTable, -nil
                return Color(value.x, value.y, value.z, alpha ~= nil and alpha or 1)
            end
        elseif type(value) == "table" then
            local r = value.r ~= nil and value.r or (value.x ~= nil and value.x or value[1])
            local g = value.g ~= nil and value.g or (value.y ~= nil and value.y or value[2])
            local b = value.b ~= nil and value.b or (value.z ~= nil and value.z or value[3])
            local a = alpha
            if a == nil then
                a = value.a ~= nil and value.a or (value.w ~= nil and value.w or value[4])
            end
            return Color(r or 1, g or 1, b or 1, a or 1)
        end
        return Color(1, 1, 1, alpha or 1)
    end
end
