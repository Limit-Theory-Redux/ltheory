local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local makeToolTip, widget, checkHover = Common.makeToolTip, Common.widget, Common.hover

---A row of choices in one field, side by side; the chosen one is filled blue.
---Click one to choose it. For a few short choices that all fit (a dropdown
---holds more).
---@alias MenuSegmentedArgs { x: number, y: number, w: number, h: number|nil, choices: string[], getIndex: (fun(): integer), setIndex: (fun(index: integer)), size: number|nil, toolTip: string|(fun(): string)|nil }

---@param args MenuSegmentedArgs
---@return MenuWidget
local function Segmented(args)
    local toolTip = makeToolTip(args.toolTip)
    local h = args.h or 46
    return widget(function(_self, ctx)
        local n = #args.choices
        local cell = args.w / n
        ---@type integer|nil
        local chosen = args.getIndex()
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, h)
        Gui:setBackgroundColor(C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        Gui:endContainer()
        -- each choice is a widget of its own on top of the field: the tool tip
        -- follows each, as only the widget under the mouse is hovered
        for i, choice in ipairs(args.choices) do
            MenuStyle.beginAt(ctx, args.x + (i - 1) * cell + 2, args.y + 2, cell - 4, h - 4)
            local hover = checkHover(true)
            local active = i == chosen
            if active then
                Gui:setBackgroundColor(hover and C.fillHover or C.fill)
            elseif hover then
                Gui:setBackgroundColor(C.fieldHover)
            end
            Gui:text(choice, MenuStyle.fontOf(active and "medium" or "light", args.size or 23),
                active and C.ink or (hover and C.textHover or C.text))
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
            if toolTip then toolTip:render() end
            if hover and not active and MenuStyle.clicked() then
                MenuStyle.playClick()
                args.setIndex(i)
            end
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuSegmented = Segmented

return Segmented
