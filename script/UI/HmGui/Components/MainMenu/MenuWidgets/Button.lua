local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget, isEnabled, checkHover =
    Common.value, Common.makeToolTip, Common.widget, Common.isEnabled, Common.hover

---@alias MenuButtonArgs { x: number, y: number, w: number, h: number, title: string|(fun(): string), size: number|nil, style: string|(fun(): string|nil)|nil, uppercase: boolean|nil, enabled: (fun(): boolean)|nil, toolTip: string|(fun(): string)|nil, callback: fun() }

---A hairline button, teal on hover. `style` "go" is the filled teal one (Start),
---and "danger" tints the button with `MenuStyle.color.error` (destructive confirmation).
---@param args MenuButtonArgs
---@return MenuWidget
local function Button(args)
    local toolTip = makeToolTip(args.toolTip)
    return widget(function(_self, ctx)
        local enabled = isEnabled(args.enabled)
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, args.h)
        local hover = checkHover(enabled)
        local rawStyle = args.style
        ---@type string|nil
        local style
        if type(rawStyle) == "function" then
            style = rawStyle()
        else
            style = rawStyle
        end
        local go = style == "go"
        local danger = style == "danger"
        if not enabled then
            if go then
                Gui:setBackgroundColor(EdgeStyle.alpha(C.go, 0.35))
            elseif danger then
                Gui:setBackgroundColor(EdgeStyle.alpha(C.error, 0.12))
            else
                Gui:setBackgroundColor(C.button)
            end
            Gui:setBorderColor(C.buttonBorderDisabled)
        elseif go then
            Gui:setBackgroundColor(hover and C.goHover or C.go)
            Gui:setBorderColor(C.goBorder)
        elseif danger then
            Gui:setBackgroundColor(EdgeStyle.alpha(C.error, hover and 0.45 or 0.25))
            Gui:setBorderColor(C.error)
        else
            Gui:setBackgroundColor(hover and C.buttonHover or C.button)
            Gui:setBorderColor(hover and C.goBorder or C.buttonBorder)
        end
        Gui:setBorderWidth(1)
        local title = value(args.title) --[[@as string]]
        if args.uppercase ~= false then
            title = string.upper(title)
        end
        Gui:text(title, MenuStyle.fontOf("medium", (args.size or 23) * 0.8),
            not enabled and C.disabled or (go and C.ink or (danger and C.textHover or C.text)))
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
