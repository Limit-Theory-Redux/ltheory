local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")
local C = MenuStyle.color
local value, makeToolTip, widget = Common.value, Common.makeToolTip, Common.widget

-- Each style's colors (MenuStyle.color): its fill, its fill under the mouse, its border.
local STYLES = {
    go = { fill = "go", hover = "goHover", border = "goBorder" },
    blue = { fill = "fill", hover = "fillHover", border = "check" },
    danger = { fill = "danger", hover = "dangerHover", border = "dangerBorder" },
}
local PLAIN = { fill = "button", hover = "buttonHover", border = "buttonBorder" }

---@class MenuButtonArgs
---@field x number
---@field y number
---@field w number
---@field h number
---@field title string|function
---@field size number|nil
---@field style string|nil "go", "blue" or "danger"; else the plain one
---@field uppercase boolean|nil
---@field enabled function|nil
---@field visible function|nil
---@field toolTip string|function|nil
---@field callback function

---A boxed button. `style` "go" is the green one (Start), "blue" a blue one (a
---screen of its own, such as the HUD editor), "danger" a red one (an action that
---can't be undone). Nothing is drawn while `visible()` is false.
---@param args MenuButtonArgs
local function Button(args)
    local toolTip = makeToolTip(args.toolTip)
    return widget(function(self, ctx)
        if args.visible and not args.visible() then return end
        local enabled = not args.enabled or args.enabled()
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, args.h)
        local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
        local style = STYLES[args.style] or PLAIN
        Gui:setBackgroundColor(C[hover and style.hover or style.fill])
        Gui:setBorderColor(C[style.border])
        Gui:setBorderWidth(1)
        local title = value(args.title)
        if hover then ScreenEvents:hover(title) end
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
