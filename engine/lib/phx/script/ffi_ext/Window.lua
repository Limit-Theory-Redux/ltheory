local libphx = require('libphx').lib

---@param _t Window
---@param mt FfiMetatable<Window>
function onDef_Window_t(_t, mt)
    ---@class (exact) Window
    ---@field public setMousePosition fun(self: Window, x: number, y: number): Vec2f
    ---@param self Window
    ---@param x number
    ---@param y number
    ---@return Vec2f
    mt.__index.setMousePosition = function(self, x, y)
        local v = Vec2f(x, y)
        libphx.Window_SetCursorPosition(self, v)
        return v
    end

    -- These now take the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change.
    mt.__index.beginDraw = function(self)
        libphx.Window_BeginDraw(self, Renderer)
    end
    mt.__index.endDraw = function(self)
        libphx.Window_EndDraw(self, Renderer)
    end
end
