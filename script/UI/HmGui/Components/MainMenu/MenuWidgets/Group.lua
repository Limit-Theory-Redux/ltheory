local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local renderChildren, widget = Common.renderChildren, Common.widget

---Widgets shown together, or not at all: its contents are placed like its
---parent's own, and drawn only while `visible()` answers true.
---@alias MenuGroupArgs { visible: (fun(): boolean), contents: MenuChild[]|(fun(): MenuChild[]) }

---@param args MenuGroupArgs
---@return MenuWidget
local function Group(args)
    return widget(function(_self, ctx)
        if args.visible() then renderChildren(args.contents, ctx) end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuGroup = Group

return Group
