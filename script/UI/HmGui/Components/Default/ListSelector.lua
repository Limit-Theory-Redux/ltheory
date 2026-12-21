local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class UIComponentListSelectorFactory
---@overload fun(args: UIComponentListSelectorConstructor): UIComponentListSelector
local ListSelector = setmetatable({}, ComponentFactory.meta)
ListSelector.__index = ListSelector

---@class UIComponentListSelector: UIComponent
---@field visible boolean
---@field lastIndex number|nil
---@field selectedIndex number|1
---@field selections string[]
---@field layoutType GuiLayoutType|GuiLayoutType.Vertical
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field padding { [1]: number, [2]: number }
---@field margin { [1]: number, [2]: number }
---@field align UIAlign
---@field textAlign UIAlign
---@field font UIComponentFont
---@field color UIComponentListSelectorColors
---@field sound SFXObject|nil
---@field callback fun(selectedIndex: number)
---@field renderItem fun(self: UIComponentListSelector, selectedIndex: number)
---@field render fun(self: UIComponentListSelector) renders the list selector

---@class UIComponentListSelectorConstructor
---@field visible? boolean|(fun(): boolean)
---@field lastIndex? integer
---@field selectedIndex? integer the item selected at the start
---@field selections? string[]|(fun(): string[])
---@field layoutType? GuiLayoutType|(fun(): GuiLayoutType)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign)
---@field textAlign? UIAlign|(fun(): UIAlign)
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field color? UIComponentListSelectorColors
---@field sound? SFXObject|(fun(): SFXObject)
---@field renderItem? fun(self: UIComponentListSelector, selectedIndex: number)
---@field callback? fun(selectedIndex: number)

---@class UIComponentListSelectorColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil
---@field selected Color|nil

-- Component draws vertical or horizontal elements using `renderItem` function and
-- allows to select one of them using mouse. Index of the selected item is being sent into the `callback` function.
---@param args UIComponentListSelectorConstructor
---@return UIComponentListSelector
function ListSelector.new(_, args)
    assert(args, "ListSelector needs its arguments")

    ---@class UIComponentListSelector
    local newListSelector = {
        selectionChanged = false,
        lastIndex = args.lastIndex,
    }
    newListSelector.state = UICore.ComponentState {
        selections = args.selections or {},
        visible = args.visible,
        layoutType = args.layoutType or GuiLayoutType.Vertical,
        width = args.width,
        height = args.height,
        size = args.size,
        padding = args.padding,
        margin = args.margin,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Left, AlignVertical.Center },
        font = args.font or { name = "Roboto", size = 12 },
        color = {
            text = args.color and args.color.text or C.text,
            background = args.color and args.color.background or C.panel,
            highlight = args.color and args.color.highlight or C.hover,
            selected = args.color and args.color.selected or nil,
        },
        sound = args.sound,
        renderItem = args.renderItem or function(_selectedIndex)
            Log.Warn("undefined list selector item rendering function: " .. args.selections)
        end,
        callback = args.callback,
    }

    newListSelector.render = function(self)
        if not self.state.visible() or #self.state.selections() == 0 then
            return
        end

        self.selectionChanged = false

        Gui:beginContainer(self.state.layoutType())
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        -- render elements
        ---@type string[]
        local selections = self.state.selections()
        for i, _ in ipairs(selections) do
            self.state.renderItem(self, i)

            if self.state.layoutType() == GuiLayoutType.Horizontal then
                Gui:setVerticalAlignment(AlignVertical.Stretch)
            elseif self.state.layoutType() == GuiLayoutType.Vertical then
                Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            end

            local isMouseOver = Gui:isMouseOver(FocusType.Mouse)

            -- highlight elements depending on if it selected, hovered over or not
            if isMouseOver then
                Gui:setBackgroundColor(self.state.color().highlight)
            elseif self.selectedIndex == i and self.state.color().selected then
                Gui:setBackgroundColor(self.state.color().selected)
            else
                Gui:setBackgroundColor(self.state.color().background)
            end

            if not self.lastIndex then
                self.lastIndex = self.selectedIndex
            end

            -- save selection if it was clicked
            local elementClicked = isMouseOver and Input:mouse():isPressed(MouseControl.Left)
            if elementClicked then
                self.selectionChanged = self.selectedIndex ~= i
                self.selectedIndex = i
            end
        end

        Gui:endContainer()

        if self.selectionChanged then
            if self.state.sound then
                self.state.sound():play(1.0)
            end

            if self.state.callback then
                self.state.callback(self.selectedIndex)
            end
        end
    end

    return newListSelector
end

-- Add to global UIComponent table
UIComponent.ListSelector = ListSelector

return ListSelector
