local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local C = MenuStyle.color
local renderChildren, widget = Common.renderChildren, Common.widget

---The sidebar: full window height at the left edge, over a dark fade that
---runs out into the scene. Its contents are placed relative to its left
---edge and to the top of the design area.
---@alias MenuSidebarArgs { contents: MenuChild[]|(fun(): MenuChild[]) }

---@param args MenuSidebarArgs
---@return MenuWidget
local function Sidebar(args)
    return widget(function(_self, ctx)
        -- The fade: from the window's left edge (the design area may be
        -- centred in a wider window) out past the sidebar
        Gui:beginStackContainer()
        Gui:setPosition(0, 0)
        Gui:setFixedWidth(ctx.ox + MenuStyle.SIDEBAR_X + MenuStyle.SIDEBAR_WIDTH + 400)
        Gui:setPercentHeight(100)
        EdgeStyle.fade("left", ctx.ox + MenuStyle.SIDEBAR_X + MenuStyle.SIDEBAR_WIDTH + 80, 320, 0.92)
        Gui:endContainer()

        Gui:beginStackContainer()
        Gui:setPosition(MenuStyle.SIDEBAR_X, 0)
        Gui:setFixedWidth(MenuStyle.SIDEBAR_WIDTH)
        Gui:setPercentHeight(100)
        Gui:setBackgroundColor(C.sidebar)
        renderChildren(args.contents, { s = ctx.s, ox = 0, oy = ctx.oy })
        Gui:endContainer()
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuSidebar = Sidebar

return Sidebar
