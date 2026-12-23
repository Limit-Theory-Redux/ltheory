local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, widget, isEnabled, checkHover = Common.value, Common.widget, Common.isEnabled, Common.hover

---The sidebar's nav list: items in sentence case on the left, the selected
---one lit by a teal bar at its left edge and a teal wash, and a hovered
---inactive item highlighted with a softer neutral wash.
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
        local selected = value(args.selected) --[[@as integer|nil]]
        for index, item in ipairs(args.items) do
            MenuStyle.beginAt(ctx, 0, args.y + (index - 1) * itemHeight, width, itemHeight)
            local enabled = isEnabled(item.enabled)
            local hover = checkHover(enabled)
            local isSelected = index == selected
            if isSelected then
                Gui:setBackgroundColor(C.listSelected)
                Gui:rect()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
                Gui:setFixedWidth(MenuStyle.line(2, ctx.s))
                Gui:setBackgroundColor(C.heading)
            elseif hover then
                Gui:setBackgroundColor(C.listHover)
            end
            Gui:text(item.title, MenuStyle.fontOf(isSelected and "medium" or "regular", size),
                (not enabled and C.disabled) or ((isSelected or hover) and C.textHover) or C.label)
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
