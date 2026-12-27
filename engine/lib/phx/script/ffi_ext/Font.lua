local libphx = require('libphx').lib

-- Font::load now creates its own text shader eagerly, so it needs the
-- current Renderer too (see doc/engine/render-thread.md).
function onDef_Font(t, mt)
    t.Load = function(name, size)
        local _instance = libphx.Font_Load(Renderer, name, size)
        return (Core.ManagedObject(_instance, libphx.Font_Free))
    end
end

-- The sizes `getSize2` told lately, by font and text: `recent`, and the ones before them, dropped when `recent` is
-- full.
local KEPT = 1024
local recent, before, count = setmetatable({}, { __mode = "k" }), nil, 0

local function measure(font, text)
    local size = before and before[font] and before[font][text]
    if not size then
        size = Vec2i()
        libphx.Font_GetSize2(font, Renderer, text, size)
    end
    if count >= KEPT then recent, before, count = setmetatable({}, { __mode = "k" }), recent, 0 end
    local sizes = recent[font]
    if not sizes then
        sizes = {}
        recent[font] = sizes
    end
    sizes[text] = size
    count = count + 1
    return size
end

function onDef_Font_t(t, mt)
    mt.__index.getSize = function(self, text)
        local v = Vec4i()
        libphx.Font_GetSize(self, Renderer, text, v)
        return v
    end

    -- To read only: the same text gives the same size again.
    mt.__index.getSize2 = function(self, text)
        local sizes = recent[self]
        return sizes and sizes[text] or measure(self, text)
    end

    -- Now takes the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change.
    mt.__index.draw = function(self, text, x, y, color)
        libphx.Font_Draw(self, Renderer, text, x, y, color)
    end

    mt.__index.drawOutlined = function(self, text, x, y, color, outline, halo)
        libphx.Font_DrawOutlined(self, Renderer, text, x, y, color, outline, halo)
    end
end
