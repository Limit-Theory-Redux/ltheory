local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local renderChildren = Common.renderChildren

---The whole window as a stack container, scaled to the window (the design area
---fits it, `MenuStyle.context`); its contents are placed in it in design pixels.
---@alias MenuScreenArgs { contents: MenuChild[]|(fun(): MenuChild[]) }

---@param args MenuScreenArgs
---@return UIComponent
local function Screen(args)
    ---@param ctx MenuContext|nil the parent's, when it is inside another widget
    local function render(_, ctx)
        ctx = ctx or MenuStyle.context()
        Gui:beginStackContainer()
        Gui:setScale(ctx.s)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
        renderChildren(args.contents, ctx)
        Gui:endContainer()
    end
    return { render = render }
end

-- Add to the global UIComponent table
UIComponent.MenuScreen = Screen

return Screen
