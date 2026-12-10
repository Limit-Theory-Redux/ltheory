local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget = Common.value, Common.makeToolTip, Common.widget

---@class MenuDropdownArgs
---@field x number
---@field y number
---@field w number
---@field selections string[]|function the choices, or a function that gives them
---@field getIndex function the index of the choice
---@field setIndex function picks the choice at an index
---@field enabled function|nil whether it can be used (always, without it)
---@field size number|nil the text size (26)
---@field maxRows integer|nil the open list's rows per column (one column, without it)
---@field toolTip string|function|nil

---A dropdown: the choice in a field, a dark box with a white triangle at its
---right end, and the list below it when open: in columns of `maxRows` when
---it has more choices than that.
---@param args MenuDropdownArgs
local function Dropdown(args)
    local toolTip = makeToolTip(args.toolTip)
    local H, ROW_H = 40, 34
    local open = false

    -- The field: `text`, the choice, and the arrow box at its right. Returns
    -- whether the mouse is over it while it can be used.
    local function drawField(ctx, enabled, text)
        local w = args.w
        MenuStyle.beginAt(ctx, args.x, args.y, w, H)
        local hoverField = enabled and Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hoverField and C.fieldHover or C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        Gui:text(text, MenuStyle.fontOf("light", args.size or 26), enabled and C.text or C.disabled)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(10, 0, 0, 0)
        Gui:setMaxWidth(w - 60) -- left of the arrow box; a longer name ends with "…"
        Gui:rect()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Stretch)
        Gui:setFixedWidth(38)
        Gui:setBackgroundColor(C.arrowBox)
        Gui:triangle(enabled and C.arrow or C.disabled, 0, 0, 1, 0, 0.5, 1, false)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setFixedSize(22, 17)
        Gui:setMarginEx(0, 0, 8, 0)
        Gui:endContainer()
        return hoverField
    end

    -- Opens the list's frame on its layer: a row of `columns` columns, or one.
    local function beginList(w, columns)
        Gui:beginLayerBelow()
        if columns > 1 then Gui:beginHorizontalContainer() else Gui:beginVerticalContainer() end
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMinWidth(w)
        Gui:setPadding(0, 4)
        Gui:setBackgroundColor(C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
    end

    -- Row `i` of the list, choice `name`; returns whether it was clicked.
    local function listRow(i, name, index, font)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setFixedHeight(ROW_H)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        if hover then
            Gui:setBackgroundColor(C.listHover)
        elseif i == index then
            Gui:setBackgroundColor(C.listSelected)
        end
        Gui:text(name, font, hover and C.textHover or C.text)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(10, 0, 20, 0)
        Gui:endContainer()
        return hover and MenuStyle.clicked()
    end

    local dropdown
    dropdown = widget(function(self, ctx)
        local enabled = not args.enabled or args.enabled()
        local selections = value(args.selections) or {}
        local index = args.getIndex()
        local hoverField = drawField(ctx, enabled, selections[index] or "")
        if toolTip and not open then toolTip:render() end

        if hoverField and MenuStyle.clicked() then
            MenuStyle.playClick()
            open = not open
        elseif not enabled then
            open = false
        elseif open then
            self:renderList(args.w, selections, index)
        end
    end)

    ---The open list, on a layer of its own below the field; as wide as the
    ---field, or wider when a choice's name needs it. A list longer than
    ---`maxRows` shows in columns side by side, each at least as wide.
    dropdown.renderList = function(self, w, selections, index)
        local listFont = MenuStyle.fontOf("light", math.min(24, args.size or 24))
        local perColumn = math.max(1, args.maxRows or #selections)
        local columns = math.ceil(#selections / perColumn)
        beginList(w, columns)
        local picked
        for i, name in ipairs(selections) do
            if columns > 1 and (i - 1) % perColumn == 0 then
                Gui:beginVerticalContainer()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
                Gui:setMinWidth(w)
            end
            if listRow(i, name, index, listFont) then picked = i end
            if columns > 1 and (i % perColumn == 0 or i == #selections) then Gui:endContainer() end
        end
        Gui:endContainer()
        local hoverList = Gui:isMouseOver(FocusType.Mouse)
        Gui:endLayer()

        if picked then
            MenuStyle.playClick()
            open = false
            args.setIndex(picked)
        elseif MenuStyle.clicked() and not hoverList then
            open = false
        end
    end

    return dropdown
end

-- Add to the global UIComponent table
UIComponent.MenuDropdown = Dropdown

return Dropdown
