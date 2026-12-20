local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentRadioGroupFactory
---@overload fun(args: UIComponentRadioGroupConstructor): UIComponentRadioGroup
local RadioGroup = setmetatable({}, ComponentFactory.meta)
RadioGroup.__index = RadioGroup

---@class UIComponentRadioGroup: UIComponent
---@field visible boolean
---@field lastIndex number|nil
---@field selectedIndex number|1
---@field selections string[]
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field padding { [1]: number, [2]: number }
---@field margin { [1]: number, [2]: number }
---@field align UIAlign
---@field textAlign UIAlign
---@field font UIComponentFont
---@field color UIComponentRadioGroupColors
---@field sound SFXObject|nil
---@field callback fun(selectedIndex: number)
---@field render fun(self: UIComponentRadioGroup) renders the radio group

---@class UIComponentRadioGroupConstructor
---@field visible? boolean|(fun(): boolean)
---@field lastIndex? integer
---@field selectedIndex? integer the item selected at the start
---@field selections? string[]|(fun(): string[])
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign)
---@field textAlign? UIAlign|(fun(): UIAlign)
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field color? UIComponentRadioGroupColors
---@field sound? SFXObject|(fun(): SFXObject)
---@field callback? fun(selectedIndex: number)

---@class UIComponentRadioGroupColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil
---@field clickArea { border: Color, checked: Color, notChecked: Color}|nil

-- Component draws vertically list of radio button elements and allows to select one of them
-- using mouse. Index of the selected item is being sent into the `callback` function.
---@param args UIComponentRadioGroupConstructor
---@return UIComponentRadioGroup
function RadioGroup.new(_, args)
    assert(args, "RadioGroup needs its arguments")

    ---@class UIComponentRadioGroup
    local newRadioGroup = {
        selectionChanged = false,
        lastIndex = args.lastIndex,
    }
    newRadioGroup.state = UICore.ComponentState {
        visible = args.visible,
        selections = args.selections or {},
        width = args.width,
        height = args.height,
        size = args.size,
        padding = args.padding,
        margin = args.margin,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Left, AlignVertical.Center },
        font = args.font or { name = "Exo2", size = 12 },
        clickArea = {
            size = { 10, 10 },
            borderWidth = 3,
        },
        color = {
            text = args.color and args.color.text or Color(1.0, 1.0, 1.0, 1.0),
            background = args.color and args.color.background or Color(0.0, 0.0, 0.0, 1.0),
            highlight = args.color and args.color.highlight or Color(0.1, 0.1, 0.1, 1.0),
            clickArea = {
                border = args.color and args.color.clickArea and args.color.clickArea.border or Color(1, 1, 1, 1),
                checked = args.color and args.color.clickArea and args.color.clickArea.checked or Color(0.1, 0.5, 1, 1),
                notChecked = args.color and args.color.clickArea and args.color.clickArea.notChecked or Color(0, 0, 0, 0),
            }
        },
        sound = args.sound,
        callback = args.callback or function(_selectedIndex)
            Log.Warn("undefined radio group callback function: " .. args.selections)
        end
    }

    newRadioGroup.render = function(self)
        if not self.state.visible() or #self.state.selections() == 0 then
            return
        end

        self.selectionChanged = false

        Gui:beginVerticalContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

        -- draw radio buttons
        ---@type string[]
        local selections = self.state.selections()
        for i, name in ipairs(selections) do
            Gui:beginHorizontalContainer()
            Gui:setOpacity(1.0)

            local isMouseOver = Gui:isMouseOver(FocusType.Mouse)

            -- draw background depending on if radio button hovered or not
            if isMouseOver then
                Gui:setBackgroundColor(self.state.color().highlight)
            else
                Gui:setBackgroundColor(self.state.color().background)
            end

            if not self.lastIndex then
                self.lastIndex = self.selectedIndex
            end

            -- save selection if it was clicked
            local triggered = isMouseOver and Input:mouse():isPressed(MouseControl.Left)
            if triggered then
                self.selectionChanged = self.selectedIndex ~= i
                self.selectedIndex = i
            end

            -- radio button text
            Gui:text(name, Cache.Font(self.state.font().name, self.state.font().size) --[[@as Font]], self.state.color().text)
            Gui:setAlignment(self.state.textAlign()[1], self.state.textAlign()[2])

            Gui:spacer()

            -- radio button selection box
            Gui:rect()
            Gui:setFixedSize(self.state.clickArea().size[1], self.state.clickArea().size[2])
            Gui:setBorderWidth(self.state.clickArea().borderWidth)
            Gui:setVerticalAlignment(AlignVertical.Center)
            Gui:setBorderColor(self.state.color().clickArea.border)

            if self.selectedIndex == i then
                Gui:setBackgroundColor(self.state.color().clickArea.checked)
            else
                Gui:setBackgroundColor(self.state.color().clickArea.notChecked)
            end

            Gui:endContainer()

            if self.state.size then
                local size = self.state.size()
                Gui:setFixedSize(size.x, size.y)
            else
                if self.state.width then Gui:setFixedWidth(self.state.width()) end
                if self.state.height then Gui:setFixedHeight(self.state.height()) end
            end

            if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
            if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end
        end

        Gui:endContainer()

        if self.selectionChanged then
            if self.state.sound then
                self.state.sound():play(1.0)
            end

            self.state.callback(self.selectedIndex)
        end
    end

    return newRadioGroup
end

-- Add to global UIComponent table
UIComponent.RadioGroup = RadioGroup

return RadioGroup
