local libphx = require('libphx').lib

---@param t fun(x?: number, y?: number, z?: number, w?: number): Quat
---@param mt FfiMetatable<Quat>
function onDef_Quat_t(t, mt)
    -- The product is a plain Quat value, written by Rust into one Lua allocates: no finalizer, and LuaJIT compiles
    -- the call (it doesn't compile C functions returning a struct by value).
    ---@param a Quat
    ---@param b Quat
    ---@return Quat
    function mt.__mul(a, b)
        local out = t()
        libphx.Quat_Mul(a, b, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getAxisX(q)
        local out = Vec3f()
        libphx.Quat_GetAxisX(q, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getAxisY(q)
        local out = Vec3f()
        libphx.Quat_GetAxisY(q, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getAxisZ(q)
        local out = Vec3f()
        libphx.Quat_GetAxisZ(q, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getRight(q)
        local out = Vec3f()
        libphx.Quat_GetRight(q, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getUp(q)
        local out = Vec3f()
        libphx.Quat_GetUp(q, out)
        return out
    end

    ---@param q Quat
    ---@return Vec3f
    function mt.__index.getForward(q)
        local out = Vec3f()
        libphx.Quat_GetForward(q, out)
        return out
    end

    ---@param q Quat
    ---@param v Vec3f
    ---@return Vec3f
    function mt.__index.mulV(q, v)
        local out = Vec3f()
        libphx.Quat_MulV(q, v, out)
        return out
    end
end
