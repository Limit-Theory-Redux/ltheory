local libphx = require('libphx').lib

-- Font::load now creates its own text shader eagerly, so it needs the
-- current Renderer too (see doc/engine/render-thread.md).
---@param t Font
---@param _mt FfiMetatable<Font>
function onDef_Font(t, _mt)
    ---@param name string
    ---@param size integer
    ---@return Font
    t.Load = function(name, size)
        local _instance = libphx.Font_Load(Renderer, name, size)
        return assert(Core.ManagedObject(_instance, libphx.Font_Free))
    end
end

---@param _t Font
---@param mt FfiMetatable<Font>
function onDef_Font_t(_t, mt)
    ---@param self Font
    ---@param text string
    ---@return Vec4i
    mt.__index.getSize = function(self, text)
        local v = Vec4i()
        libphx.Font_GetSize(self, Renderer, text, v)
        return v
    end

    ---@param self Font
    ---@param text string
    ---@return Vec2i
    mt.__index.getSize2 = function(self, text)
        return libphx.Font_GetSize2(self, Renderer, text)
    end

    -- Now takes the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change.
    ---@param self Font
    ---@param text string
    ---@param x number
    ---@param y number
    ---@param color Color
    mt.__index.draw = function(self, text, x, y, color)
        libphx.Font_Draw(self, Renderer, text, x, y, color)
    end

    ---@param self Font
    ---@param text string
    ---@param x number
    ---@param y number
    ---@param color Color
    ---@param outline Color
    ---@param halo Color
    mt.__index.drawOutlined = function(self, text, x, y, color, outline, halo)
        libphx.Font_DrawOutlined(self, Renderer, text, x, y, color, outline, halo)
    end
end
