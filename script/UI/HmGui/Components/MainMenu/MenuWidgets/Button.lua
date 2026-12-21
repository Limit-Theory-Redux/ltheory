local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget = Common.value, Common.makeToolTip, Common.widget

---@alias MenuButtonArgs { x: number, y: number, w: number, h: number, title: string|(fun(): string), size: number|nil, style: string|nil, uppercase: boolean|nil, enabled: (fun(): boolean)|nil, toolTip: string|(fun(): string)|nil, callback: fun() }

---A hairline button, teal on hover. `style` "go" is the filled teal one (Start).
---@param args MenuButtonArgs
---@return MenuWidget
local function Button(args)
    local toolTip = makeToolTip(args.toolTip)
    return widget(function(_self, ctx)
        local enabled = not args.enabled or args.enabled()
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, args.h)
        local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
        local go = args.style == "go"
        if go then
            Gui:setBackgroundColor(hover and C.goHover or C.go)
            Gui:setBorderColor(C.goBorder)
        else
            Gui:setBackgroundColor(hover and C.buttonHover or C.button)
            Gui:setBorderColor(hover and C.goBorder or C.buttonBorder)
        end
        Gui:setBorderWidth(1)
        ---@type string
        local title = value(args.title)
        if args.uppercase ~= false then
            title = string.upper(title)
        end
        Gui:text(title, MenuStyle.fontOf("medium", (args.size or 23) * 0.8),
            not enabled and C.disabled or (go and C.ink or C.text))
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
