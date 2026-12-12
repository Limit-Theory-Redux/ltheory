local libphx = require('libphx').lib

function onDef_HmGui_t(t, mt)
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
    ---Draws `count` layers from layer `first` (0 the page; later ones its dropdown lists and tooltips).
    mt.__index.drawLayers = function(self, first, count)
        libphx.HmGui_DrawLayers(self, Renderer, first, count)
    end

    mt.__index.beginWindow = function(self, name)
        Gui:beginStackContainer()
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setPadding(8, 8)
    end

    mt.__index.endWindow = function(self)
        Gui:endContainer()
        Gui:endContainer()
    end

    --- Invisible element that stretches in all directions.
    --- Use for pushing neighbor elements to the sides. See [`Self::checkbox`] for example.
    mt.__index.spacer = function(self)
        Gui:rect();
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch);
        Gui:setBackgroundColor(Color(0, 0, 0, 0))
    end

    mt.__index.horizontalDivider = function(self, height)
        Gui:rect();
        Gui:setFixedHeight(height);
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch);
    end

    mt.__index.verticalDivider = function(self, width)
        Gui:rect();
        Gui:setFixedWidth(width);
        Gui:setVerticalAlignment(AlignVertical.Stretch);
    end
end
