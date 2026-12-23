local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local widget, checkHover = Common.widget, Common.hover

---The × in a modal's top right corner.
---@alias MenuCloseArgs { x: number, y: number, callback: fun() }

---@param args MenuCloseArgs
---@return MenuWidget
local function Close(args)
    return widget(function(_self, ctx)
        MenuStyle.beginAt(ctx, args.x, args.y, 36, 36)
        local hover = checkHover(true)
        Gui:text("×", MenuStyle.fontOf("regular", 30), hover and C.textHover or C.dim)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        if hover and MenuStyle.clicked() then
            MenuStyle.playClick()
            args.callback()
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuClose = Close

return Close
