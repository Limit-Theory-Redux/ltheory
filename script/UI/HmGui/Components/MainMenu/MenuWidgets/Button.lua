local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget = Common.value, Common.makeToolTip, Common.widget

---A boxed button. `style` "go" is the green one (Start), "blue" a blue one (a
---screen of its own, such as the HUD editor). Nothing is drawn while `visible()` is false.
---@param args { x: number, y: number, w: number, h: number, title: string|function, size: number|nil, style: string|nil, uppercase: boolean|nil, enabled: function|nil, visible: function|nil, toolTip: string|function|nil, callback: function }
local function Button(args)
    local toolTip = makeToolTip(args.toolTip)
    return widget(function(self, ctx)
        if args.visible and not args.visible() then return end
        local enabled = not args.enabled or args.enabled()
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, args.h)
        local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
        local go = args.style == "go"
        if go then
            Gui:setBackgroundColor(hover and C.goHover or C.go)
            Gui:setBorderColor(C.goBorder)
        elseif args.style == "blue" then
            Gui:setBackgroundColor(hover and C.fillHover or C.fill)
            Gui:setBorderColor(C.check)
        else
            Gui:setBackgroundColor(hover and C.buttonHover or C.button)
            Gui:setBorderColor(C.buttonBorder)
        end
        Gui:setBorderWidth(1)
        local title = value(args.title)
        if args.uppercase ~= false then
            title = string.upper(title)
        end
        Gui:text(title, MenuStyle.fontOf("light", args.size or 23), enabled and C.text or C.disabled)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        if toolTip then toolTip:render() end
        if hover and MenuStyle.clicked() then
            MenuStyle.playClick()
            args.callback()
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuButton = Button

return Button
