local libphx = require('libphx').lib

-- ClipRect's C functions all take the current Renderer as their first
-- argument now (see doc/engine/render-thread.md); inject the global
-- `Renderer` set by SetEngine so call sites don't change.
---@param t ClipRect
---@param _mt FfiMetatable<ClipRect>
function onDef_ClipRect(t, _mt)
    ---@param x number
    ---@param y number
    ---@param sx number
    ---@param sy number
    t.Push = function(x, y, sx, sy)
        libphx.ClipRect_Push(Renderer, x, y, sx, sy)
    end

    ---@param x number
    ---@param y number
    ---@param sx number
    ---@param sy number
    t.PushCombined = function(x, y, sx, sy)
        libphx.ClipRect_PushCombined(Renderer, x, y, sx, sy)
    end

    t.PushDisabled = function()
        libphx.ClipRect_PushDisabled(Renderer)
    end

    ---@param tx number
    ---@param ty number
    ---@param sx number
    ---@param sy number
    t.PushTransform = function(tx, ty, sx, sy)
        libphx.ClipRect_PushTransform(Renderer, tx, ty, sx, sy)
    end

    t.Pop = function()
        libphx.ClipRect_Pop(Renderer)
    end

    t.PopTransform = function()
        libphx.ClipRect_PopTransform(Renderer)
    end
end
