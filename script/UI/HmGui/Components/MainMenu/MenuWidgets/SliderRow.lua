local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget = Common.value, Common.makeToolTip, Common.widget

---A slider in one row, for panels with many: its label at the left, the bar in the middle and the
---value at the right, `w` wide and `h` high (default 40). Drag anywhere on the bar; the value snaps
---to `increment`. `min` and `max` are the bar's ends; `get` and `set` read and change the value in
---the same units (a caller with a curved scale converts in them). `fill` and `fillHover` colour the
---bar's filled part in place of the menus' blue.
---@param args { x: number, y: number, w: number, h: number|nil, label: string|function, labelW: number|nil, valueW: number|nil, size: number|nil, min: number, max: number, increment: number|nil, get: function, set: function, format: function|nil, enabled: function|nil, fill: Color|nil, fillHover: Color|nil, toolTip: string|function|nil }
local function SliderRow(args)
    local toolTip = makeToolTip(args.toolTip)
    local h = args.h or 40
    local labelW, valueW = args.labelW or 170, args.valueW or 110
    local size = args.size or 21
    local format = args.format or function(v) return string.format("%.2f", v) end
    local dragging = false

    return widget(function(self, ctx)
        local s = ctx.s
        local enabled = not args.enabled or args.enabled()
        local range = args.max - args.min
        local barX, barW = args.x + labelW, args.w - labelW - valueW - 12
        local barH = math.floor(h * 0.45)
        local barY = args.y + (h - barH) / 2

        MenuStyle.beginAt(ctx, args.x, args.y, labelW - 8, h)
        Gui:text(tostring(value(args.label)), MenuStyle.fontOf("light", size), enabled and C.label or C.disabled)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMaxWidth(labelW - 8)
        Gui:endContainer()

        -- The bar takes the mouse in the row's whole height, so it is easy to hit
        MenuStyle.beginAt(ctx, barX, args.y, barW, h)
        local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
        local pos = Gui:containerPos()
        local mouse = Input:mouse()
        if hover and mouse:isPressed(MouseControl.Left) then
            dragging = true
        elseif not mouse:isDown(MouseControl.Left) or not enabled then
            dragging = false
        end
        if dragging and range > 0 then
            local t = Math.Clamp((mouse:position().x - pos.x) / (barW * s), 0, 1) -- window pixels
            local v = args.min + t * range
            if args.increment and args.increment > 0 then
                v = args.min + math.floor((v - args.min) / args.increment + 0.5) * args.increment
                v = Math.Clamp(v, args.min, args.max)
            end
            if v ~= args.get() then args.set(v) end
        end
        Gui:endContainer()
        if toolTip then toolTip:render() end

        local frac = range > 0 and Math.Clamp((args.get() - args.min) / range, 0, 1) or 0
        MenuStyle.beginAt(ctx, barX, barY, barW, barH)
        Gui:setBackgroundColor(C.track)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        if frac > 0 then
            Gui:rect()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
            Gui:setFixedWidth(frac * (barW - 4))
            local fill = (hover or dragging) and (args.fillHover or C.fillHover) or (args.fill or C.fill)
            Gui:setBackgroundColor(enabled and fill or C.track)
        end
        Gui:endContainer()

        -- the thumb, on top of the bar and sticking out of it
        local thumbW = math.max(4, math.floor(h * 0.2 + 0.5))
        MenuStyle.beginAt(ctx, barX + frac * barW - thumbW / 2, barY - 4, thumbW, barH + 8)
        Gui:setBackgroundColor(enabled and C.thumb or C.disabled)
        Gui:endContainer()

        MenuStyle.beginAt(ctx, args.x + args.w - valueW, args.y, valueW, h)
        Gui:text(format(args.get()), MenuStyle.fontOf("light", size), enabled and C.text or C.disabled)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuSliderRow = SliderRow

return SliderRow
