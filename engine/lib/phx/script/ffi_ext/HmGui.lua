local libphx = require('libphx').lib

---@param _t HmGui
---@param mt FfiMetatable<HmGui>
function onDef_HmGui_t(_t, mt)
    -- Now takes the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change.
    mt.__index.endGui = function(self)
        libphx.HmGui_EndGui(self, Renderer, Input)
    end

    -- Now takes the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change.
    mt.__index.draw = function(self)
        libphx.HmGui_Draw(self, Renderer)
    end

    -- The window's name is not drawn: it is a plain padded stack.
    mt.__index.beginWindow = function(_self, _name)
        Gui:beginStackContainer()
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setPadding(8, 8)
    end

    mt.__index.endWindow = function(_self)
        Gui:endContainer()
        Gui:endContainer()
    end

    --- Invisible element that stretches in all directions.
    --- Use for pushing neighbor elements to the sides. See [`Self::checkbox`] for example.
    mt.__index.spacer = function(_self)
        Gui:rect();
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch);
        Gui:setBackgroundColor(Color(0, 0, 0, 0))
    end

    ---@param _self HmGui
    ---@param height number
    mt.__index.horizontalDivider = function(_self, height)
        Gui:rect();
        Gui:setFixedHeight(height);
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch);
    end

    ---@param _self HmGui
    ---@param width number
    mt.__index.verticalDivider = function(_self, width)
        Gui:rect();
        Gui:setFixedWidth(width);
        Gui:setVerticalAlignment(AlignVertical.Stretch);
    end
end
