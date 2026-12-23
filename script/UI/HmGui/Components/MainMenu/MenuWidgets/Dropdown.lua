local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local value, makeToolTip, widget, isEnabled, checkHover, fieldBorder =
    Common.value, Common.makeToolTip, Common.widget, Common.isEnabled, Common.hover, Common.fieldBorder

---A dropdown: the choice in a field, a dark box with a white triangle at its
---right end, and the list below it when open. Only one dropdown's list is open
---at a time; `hasOpen` and `closeAll` let Escape, tab switches and view close
---dismiss it (mirroring `TextEntry.typing` and `TextEntry.blur`).
---@alias MenuDropdownArgs { x: number, y: number, w: number, selections: string[]|(fun(): string[]), getIndex: (fun(): integer|nil), setIndex: (fun(index: integer)), enabled: (fun(): boolean)|nil, toolTip: string|(fun(): string)|nil }

---@type MenuWidget|nil
local openDropdown = nil

---@param _ MenuDropdownFactory
---@param args MenuDropdownArgs
---@return MenuWidget
local function newDropdown(_, args)
    local toolTip = makeToolTip(args.toolTip)
    local H, ROW_H = 40, 34

    ---The open list, on a layer of its own below the field; as wide as the
    ---field, or wider when a choice's name needs it.
    ---@param owner MenuWidget
    ---@param w number
    ---@param selections string[]
    ---@param index integer|nil
    local function renderList(owner, w, selections, index)
        local listFont = MenuStyle.fontOf("light", 24)
        Gui:beginLayerBelow()
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMinWidth(w)
        Gui:setPadding(0, 4)
        Gui:setBackgroundColor(C.panel)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.fieldFocus)
        ---@type integer|nil
        local picked
        for i, name in ipairs(selections) do
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setFixedHeight(ROW_H)
            local hover = checkHover(true)
            if hover then
                Gui:setBackgroundColor(C.listHover)
            elseif i == index then
                Gui:setBackgroundColor(C.listSelected)
            end
            Gui:text(name, listFont, hover and C.textHover or C.text)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(10, 0, 20, 0)
            Gui:endContainer()
            if hover and MenuStyle.clicked() then
                picked = i
            end
        end
        Gui:endContainer()
        local hoverList = Gui:isMouseOver(FocusType.Mouse)
        Gui:endLayer()

        if picked then
            MenuStyle.playClick()
            if openDropdown == owner then openDropdown = nil end
            args.setIndex(picked)
        elseif MenuStyle.clicked() and not hoverList then
            if openDropdown == owner then openDropdown = nil end
        end
    end

    return widget(function(self, ctx)
        local enabled = isEnabled(args.enabled)
        local selections = (value(args.selections) or {}) --[[@as string[] ]]
        local index = args.getIndex()
        local w = args.w
        local open = openDropdown == self

        MenuStyle.beginAt(ctx, args.x, args.y, w, H)
        local hoverField = checkHover(enabled)
        Gui:setBackgroundColor((hoverField or open) and C.fieldHover or C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(fieldBorder(enabled, open, hoverField))
        Gui:text(selections[index] or "", MenuStyle.fontOf("light", 26), enabled and C.text or C.disabled)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(10, 0, 0, 0)
        Gui:setMaxWidth(w - 60) -- left of the arrow box; a longer name ends with "…"
        Gui:rect()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Stretch)
        Gui:setFixedWidth(38)
        Gui:setBackgroundColor(C.arrowBox)
        local arrowColor = (not enabled and C.disabled) or ((open or hoverField) and C.textHover or C.arrow)
        if open then
            Gui:triangle(arrowColor, 0, 1, 1, 1, 0.5, 0, false)
        else
            Gui:triangle(arrowColor, 0, 0, 1, 0, 0.5, 1, false)
        end
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setFixedSize(22, 17)
        Gui:setMarginEx(0, 0, 8, 0)
        Gui:endContainer()
        if toolTip and not open then toolTip:render() end

        if hoverField and MenuStyle.clicked() then
            MenuStyle.playClick()
            openDropdown = open and nil or self
        elseif not enabled then
            if open then openDropdown = nil end
        elseif open then
            renderList(self, w, selections, index)
        end
    end)
end

---@class (exact) MenuDropdownFactory
---@field hasOpen fun(): boolean
---@field closeAll fun()
---@overload fun(args: MenuDropdownArgs): MenuWidget
local Dropdown = setmetatable({}, { __call = newDropdown })

---Whether any `MenuDropdown` currently has its list open.
---@return boolean
function Dropdown.hasOpen()
    return openDropdown ~= nil
end

---Close whichever `MenuDropdown` is currently open.
function Dropdown.closeAll()
    openDropdown = nil
end

-- Add to the global UIComponent table
UIComponent.MenuDropdown = Dropdown

return Dropdown
