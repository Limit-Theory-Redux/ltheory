local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, widget = Common.value, Common.widget

---The sidebar's nav list: items in sentence case on the left, the selected
---(or hovered) one lit by a teal bar at its left edge and a faint wash.
---An item with `enabled` (a function) that answers false is drawn dimmed and
---cannot be clicked.
---@alias MenuNavArgs { y: number, items: { title: string, callback: fun(), enabled: (fun(): boolean)|nil }[], selected: integer|(fun(): integer|nil)|nil, align: string|nil, itemHeight: number|nil, size: number|nil, indent: number|nil }

---@param args MenuNavArgs
---@return MenuWidget
local function Nav(args)
    local itemHeight = args.itemHeight or 56
    local size = (args.size or 30) * 0.72
    local indent = args.indent or 28
    return widget(function(_self, ctx)
        local width = MenuStyle.SIDEBAR_WIDTH
        ---@type integer|nil
        local selected = value(args.selected)
        for index, item in ipairs(args.items) do
            MenuStyle.beginAt(ctx, 0, args.y + (index - 1) * itemHeight, width, itemHeight)
            local enabled = not item.enabled or item.enabled()
            local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
            local lit = hover or index == selected
            if lit then
                Gui:setBackgroundColor(C.listSelected)
                Gui:rect()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
                Gui:setFixedWidth(MenuStyle.line(2, ctx.s))
                Gui:setBackgroundColor(C.heading)
            end
            Gui:text(item.title, MenuStyle.fontOf(lit and "medium" or "regular", size),
                (not enabled and C.disabled) or (lit and C.textHover) or C.label)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(indent, 0, 0, 0)
            Gui:endContainer()
            if hover and MenuStyle.clicked() then
                MenuStyle.playClick()
                item.callback()
            end
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuNav = Nav

return Nav
