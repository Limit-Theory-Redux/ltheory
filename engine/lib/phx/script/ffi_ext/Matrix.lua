local libphx = require('libphx').lib

---@param _t Matrix
---@param mt FfiMetatable<Matrix>
function onDef_Matrix_t(_t, mt)
    function mt.__add(a, b)
        return Core.ManagedObject(libphx.Matrix_Sum(a, b), libphx.Matrix_Free) --[[@as Matrix]]
    end

    function mt.__mul(a, b)
        return Core.ManagedObject(libphx.Matrix_Product(a, b), libphx.Matrix_Free) --[[@as Matrix]]
    end

    function mt.__index.mulBox(m, box)
        local out = Box3f()
        libphx.Matrix_MulBox(m, box, out)
        return out
    end

    function mt.__index.mulDir(m, dir)
        local out = Vec3f()
        libphx.Matrix_MulDir(m, dir, out)
        return out
    end

    function mt.__index.mulPoint(m, p)
        local out = Vec3f()
        libphx.Matrix_MulPoint(m, p, out)
        return out
    end

    function mt.__index.mulVec(m, v)
        local out = Vec4f()
        libphx.Matrix_MulVec(m, v, out)
        return out
    end

    function mt.__index.getRight(m)
        local out = Vec3f()
        libphx.Matrix_GetRight(m, out)
        return out
    end

    function mt.__index.getUp(m)
        local out = Vec3f()
        libphx.Matrix_GetUp(m, out)
        return out
    end

    function mt.__index.getForward(m)
        local out = Vec3f()
        libphx.Matrix_GetForward(m, out)
        return out
    end

    function mt.__index.getPos(m)
        local out = Vec3f()
        libphx.Matrix_GetPos(m, out)
        return out
    end

    function mt.__index.getRow(m)
        local out = Vec4f()
        libphx.Matrix_GetRow(m, out)
        return out
    end
end
