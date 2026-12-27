local libphx = require('libphx').lib

function onDef_Quat(t, mt)
    ---@class Quat
    ---@field FromEuler fun(yaw: number, pitch: number, roll: number, out: Quat|nil): Quat

    -- Written into `out` if given, else into a new Quat.
    function t.FromEuler(yaw, pitch, roll, out)
        local out = out or Quat_t()
        libphx.Quat_FromEuler(yaw, pitch, roll, out)
        return out
    end
end

function onDef_Quat_t(t, mt)
    ---@class Quat
    ---@field mul fun(self: Quat, p: Quat, out: Quat|nil): Quat
    ---@field mulV fun(self: Quat, v: Vec3f, out: Vec3f|nil): Vec3f
    ---@field getRight fun(self: Quat, out: Vec3f|nil): Vec3f
    ---@field getUp fun(self: Quat, out: Vec3f|nil): Vec3f
    ---@field getForward fun(self: Quat, out: Vec3f|nil): Vec3f

    -- The product is a plain Quat value, written by Rust into one Lua allocates: no finalizer, and LuaJIT compiles
    -- the call (it doesn't compile C functions returning a struct by value).
    function mt.__mul(a, b)
        local out = Quat_t()
        libphx.Quat_Mul(a, b, out)
        return out
    end

    -- The product written into `out` if given, else into a new Quat. `out` is neither of the two multiplied.
    function mt.__index.mul(a, b, out)
        local out = out or Quat_t()
        libphx.Quat_Mul(a, b, out)
        return out
    end

    function mt.__index.getAxisX(q)
        local out = Vec3f()
        libphx.Quat_GetAxisX(q, out)
        return out
    end

    function mt.__index.getAxisY(q)
        local out = Vec3f()
        libphx.Quat_GetAxisY(q, out)
        return out
    end

    function mt.__index.getAxisZ(q)
        local out = Vec3f()
        libphx.Quat_GetAxisZ(q, out)
        return out
    end

    function mt.__index.getRight(q, out)
        local out = out or Vec3f()
        libphx.Quat_GetRight(q, out)
        return out
    end

    function mt.__index.getUp(q, out)
        local out = out or Vec3f()
        libphx.Quat_GetUp(q, out)
        return out
    end

    function mt.__index.getForward(q, out)
        local out = out or Vec3f()
        libphx.Quat_GetForward(q, out)
        return out
    end

    -- `v` turned by `q`, written into `out` if given (not `v` itself), else into a new vector.
    function mt.__index.mulV(q, v, out)
        local out = out or Vec3f()
        libphx.Quat_MulV(q, v, out)
        return out
    end
end
