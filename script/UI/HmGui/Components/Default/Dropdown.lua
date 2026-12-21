local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class UIComponentDropdownFactory
---@overload fun(args: UIComponentDropdownConstructor): UIComponentDropdown
local Dropdown = setmetatable({}, ComponentFactory.meta)
Dropdown.__index = Dropdown

---@class UIComponentDropdown: UIComponent
---@field selectedIndex number|nil
---@field selections string[]
---@field visible boolean
---@field width number
---@field height number
---@field padding { [1]: number, [2]: number }
---@field margin { [1]: number, [2]: number }
---@field align UIAlign
---@field textAlign UIAlign
---@field font UIComponentFont
---@field color UIComponentDropdownColors
---@field sound SFXObject|nil
---@field toolTip UIComponentToolTip
---@field callback fun(selectedIndex: number)
---@field render fun(self: UIComponentDropdown) renders the dropdown

---@class UIComponentDropdownConstructor
---@field lastIndex? integer
---@field selectedIndex? integer the item selected at the start
---@field selections? string[]|(fun(): string[])
---@field visible? boolean|(fun(): boolean)
---@field width number|(fun(): number)
---@field height number|(fun(): number)
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign)
---@field textAlign? UIAlign|(fun(): UIAlign)
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field toolTip? string|(fun(): string) shown while the mouse is over it
---@field color? UIComponentDropdownColors
---@field sound? SFXObject|(fun(): SFXObject)
---@field callback? fun(selectedIndex: number)

---@class UIComponentDropdownColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil
---@field clickArea { border: Color, checked: Color, notChecked: Color}|nil

-- Dropdown component. Set selections list to choose from.
---@param args UIComponentDropdownConstructor
---@return UIComponentDropdown
function Dropdown.new(_, args)
    assert(args, "Dropdown needs its arguments")

    ---@class UIComponentDropdown
    local newDropdown = {
        isDroppedDown = false,
        dropdownIcon = Tex2D.Load("./res/ui/dropdown.png"),
    }
    newDropdown.state = UICore.ComponentState {
        visible = args.visible,
        selections = args.selections or {},
        width = args.width,
        height = args.height,
        padding = args.padding,
        margin = args.margin,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Left, AlignVertical.Center },
        font = args.font or { name = "Roboto", size = 12 },
        color = {
            text = args.color and args.color.text or C.text,
            background = args.color and args.color.background or C.panel,
            highlight = args.color and args.color.highlight or C.hover,
        },
        toolTip = UIComponent.ToolTip { text = args.toolTip },
        sound = args.sound,
        callback = args.callback or function(selectedIndex)
            Log.Warn("undefined dropdown callback function: " .. tostring(selectedIndex))
        end,
        listSelector = UIComponent.ListSelector {
            selections = args.selections,
            selectedIndex = args.selectedIndex or 1,
            lastIndex = args.lastIndex,
            align = { AlignHorizontal.Stretch, AlignVertical.Default },
            color = { selected = C.tealWash },
            renderItem = function(self, selectedIndex)
                Gui:beginStackContainer()
                Gui:setPadding(5, 5)

                ---@type string[]
                local selections = self.state.selections()
                local text = selections[selectedIndex]
                Gui:text(text, Cache.Font(self.state.font().name, self.state.font().size) --[[@as Font]], self.state.color().text)

                Gui:endContainer()
            end,
        },
        dropdownComponent = UIComponent.ScrollArea {
            borderWidth = 2,
            height = 90,
            contents = {}, -- the list, set when it opens
        },
    }

    newDropdown.render = function(self)
        if not self.state.visible() or #self.state.selections() == 0 then
            return
        end

        -- Set the dropdown text that is displayed when no selection has yet been made
        local selectedText = "--Select--"
        ---@type string[]
        local selections = self.state.selections()
        ---@type UIComponentListSelector
        local listSelector = self.state.listSelector()
        if listSelector.selectedIndex then
            selectedText = selections[listSelector.selectedIndex]
        end

        -- main dropdown area
        Gui:beginHorizontalContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.edge)
        Gui:setPadding(1, 1)
        Gui:setSpacing(1)

        -- selected text
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        Gui:setBackgroundColor(self.state.color().background)
        Gui:setPadding(5, 5)

        Gui:text(selectedText, Cache.Font(self.state.font().name, self.state.font().size) --[[@as Font]], self.state.color().text)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)

        Gui:endContainer()

        local isMouseOverText = Gui:isMouseOver(FocusType.Mouse)

        self.state.toolTip():render()

        -- drop down button
        Gui:image(self.dropdownIcon)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)

        -- highlight dropdown button if hovered
        local isMouseOverButton = Gui:isMouseOver(FocusType.Mouse)
        if isMouseOverButton then
            Gui:setBackgroundColor(self.state.color().highlight)
        else
            Gui:setBackgroundColor(self.state.color().background)
        end

        Gui:endContainer() -- end of main dropdown area

        -- store main area size to make dropdown list the same width
        local mainContainerSize = Gui:elementSize()

        local isMouseOverMainContainer = Gui:isMouseOver(FocusType.Mouse)

        -- show/hide dropdown list if either text area or dropdown button was clicked
        local dropdownClicked = (isMouseOverText or isMouseOverButton) and
            Input:mouse():isPressed(MouseControl.Left)
        if dropdownClicked then
            if self.state.sound then
                self.state.sound():play(1.0)
            end

            self.isDroppedDown = not self.isDroppedDown
        end

        -- dropdown list layer
        if self.isDroppedDown then
            -- TODO: do this at the initialization step
            ---@type UIComponentScrollArea
            local dropdownComponent = self.state.dropdownComponent()
            dropdownComponent.state.contents = (function() return { self.state.listSelector() } end) --[[@as fun(): (UIComponent|UILayout|(fun(): UIComponent|UILayout))[] ]]

            Gui:beginLayerBelow()

            self.state.dropdownComponent():render()
            -- make dropdown list the same width as a main area (measured in screen pixels)
            Gui:setFixedWidth(mainContainerSize.x / Gui:containerScale())

            -- hide drop down list if user clicked outside list itself
            local clickedOutside = not isMouseOverText and not isMouseOverButton and not isMouseOverMainContainer
                and not Gui:isMouseOver(FocusType.Mouse) and Input:mouse():isPressed(MouseControl.Left)
            if clickedOutside then
                self.isDroppedDown = false
            end

            Gui:endLayer()

            if self.state.listSelector().selectionChanged then
                self.state.callback(self.state.listSelector().selectedIndex)

                -- hide drop down list if user made selection
                self.isDroppedDown = false
            end
        end
    end

    return newDropdown
end

-- Add to global UIComponent table
UIComponent.Dropdown = Dropdown

return Dropdown
