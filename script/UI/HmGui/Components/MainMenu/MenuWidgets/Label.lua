local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, widget = Common.value, Common.widget

---A line of text, centred vertically in `h` (default: a line of its size), so
---labels line up with a control of the same y and h. `align` "left" puts its
---left edge at x (clamped to `w`, or to the parent panel's width when omitted),
---"right" its right edge at x (within `w` to the left of x, default: from the
---parent's left edge), and "center" centres it in `w` from x. A text longer
---than its box ends with "…", or wraps onto multiple lines when `wrap` is true.
---@alias MenuLabelArgs { x: number, y: number, text: string|(fun(): string), size: number|nil, font: string|nil, color: Color|(fun(): Color)|nil, align: string|nil, w: number|nil, h: number|nil, wrap: boolean|nil, visible: (fun(): boolean)|nil }

---@param args MenuLabelArgs
---@return MenuWidget
local function Label(args)
    local align = args.align or "left"
    local hAlign = ({ left = AlignHorizontal.Left, right = AlignHorizontal.Right, center = AlignHorizontal.Center })[align]
        or AlignHorizontal.Left
    return widget(function(_self, ctx)
        if args.visible and not args.visible() then
            return
        end
        local size = args.size or 27
        local h = args.h or size * 1.5
        local w = args.w
        if align == "right" then
            w = w or args.x
            MenuStyle.beginAt(ctx, args.x - w, args.y, w, h)
        else
            if not w and align == "left" and ctx.w then
                w = math.max(0, ctx.w - args.x)
            end
            if w then
                MenuStyle.beginAt(ctx, args.x, args.y, w, h)
            else
                MenuStyle.beginAt(ctx, args.x, args.y)
                Gui:setFixedHeight(h)
            end
        end
        Gui:text(tostring(value(args.text)), MenuStyle.fontOf(args.font or "light", size), (value(args.color) --[[@as Color|nil]]) or C.label)
        Gui:setAlignment(hAlign, AlignVertical.Center)
        Gui:setTextAlign(hAlign)
        if w then
            Gui:setMaxWidth(w)
            if args.wrap then
                Gui:setTextWrap(true)
            end
        end
        Gui:endContainer()
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuLabel = Label

return Label
