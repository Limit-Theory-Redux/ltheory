local Cache = require("Render.Cache")
local Sfx = require("Shared.Audio.Sfx")

local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentSliderFactory
---@overload fun(args: UIComponentSliderConstructor): UIComponentSlider
local Slider = setmetatable({}, ComponentFactory.meta)
Slider.__index = Slider

---@class UIComponentSlider: UIComponent
---@field visible boolean
---@field title string
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field sound SFXObject|nil
---@field color UIComponentSliderColors
---@field callback fun(value: number)
---@field render fun(self: UIComponentSlider) renders the button

---@class UIComponentSliderConstructor
---@field visible? boolean|(fun(): boolean)
---@field title? string|(fun(): string)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign) where the slider sits in its parent
---@field textAlign? UIAlign|(fun(): UIAlign) the title's alignment
---@field borderWidth? number|(fun(): number)
---@field borderColor? Color|(fun(): Color)
---@field color? UIComponentSliderColors
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field toolTip? string|(fun(): string) shown while the mouse is over it
---@field minValue? number|(fun(): number)
---@field maxValue? number|(fun(): number)
---@field currentValue? number|(fun(): number)
---@field increment? number|(fun(): number)
---@field showValueAsPercentage? boolean|(fun(): boolean)
---@field sound? SFXObject|(fun(): SFXObject)
---@field callback? fun(value: number)

---@class UIComponentSliderColors
---@field text Color|nil
---@field background Color|nil
---@field borderWidth number
---@field borderColor Color
---@field highlight Color|nil
---@field thumb Color|nil

---returns a button object
---@param args UIComponentSliderConstructor
---@return UIComponentSlider
function Slider.new(_, args)
    assert(args, "Slider needs its arguments")

    ---@class UIComponentSlider
    local newSlider = {}
    newSlider.state = UICore.ComponentState {
        visible = args.visible,
        title = args.title,
        width = args.width,
        height = args.height,
        size = args.size,
        padding = args.padding or { 0, 0 }, -- if non-zero, will remove the top and bottom of the inner slider
        margin = args.margin,
        borderWidth = args.borderWidth or 2,
        borderColor = args.borderColor or Color(0.0, 0.0, 0.0, 1.0),
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Left, AlignVertical.Center },
        color = {
            text = args.color and args.color.text or Color(0.7, 0.7, 0.7, 1.0),
            background = args.color and args.color.background or Color(0.85, 0.85, 0.85, 1.0),
            highlight = args.color and args.color.highlight or Color(0.95, 0.95, 0.95, 1.0),
            thumb = args.color and args.color.thumb or Color(1.0, 1.0, 1.0, 1.0)
        },
        font = args.font or { name = "Unageo-Medium", size = 12 },
        toolTip = UIComponent.ToolTip { text = args.toolTip },
        minValue = args.minValue or 0,
        maxValue = args.maxValue or 100,
        currentValue = args.currentValue or 50,
        increment = args.increment or 0,
        showValueAsPercentage = args.showValueAsPercentage or false, -- if value is representing 0-100 by 0-1
        sound = args.sound,
        callback = args.callback or function() Log.Warn("undefined slider callback function: " .. tostring(args.title)) end
    }

    ---@type number|nil
    local lastValue

    newSlider.render = function(self)
        if not self.state.visible() then
            return
        end

        Gui:beginHorizontalContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])

        if self.state.title and self.state.title() then
            Gui:text(self.state.title(), Cache.Font(self.state.font().name, self.state.font().size) --[[@as Font]],
                self.state.color().text)
            Gui:setAlignment(self.state.textAlign()[1], self.state.textAlign()[2])
        end

        Gui:beginHorizontalContainer()

        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        local containerPos = Gui:containerPos()
        local containerSize = Gui:containerSize()

        Gui:setBorderWidth(self.state.borderWidth())
        Gui:setBorderColor(self.state.borderColor())

        -- check mouse interaction
        local isMouseOverSlider = Gui:isMouseOver(FocusType.Mouse)
        local sliderHeld = isMouseOverSlider and Input:mouse():isDown(MouseControl.Left)

        -- slider stack
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

        -- slider body
        Gui:setBackgroundColor(Color(0.3, 0.3, 0.3, 0.7))
        Gui:rect()
        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        ---@type number
        local minValue = self.state.minValue() or 0
        ---@type number
        local maxValue = self.state.maxValue() or 100
        ---@type number
        local outerValue = self.state.currentValue()

        -- create internal representation
        local internalValue = (outerValue - minValue) / (maxValue - minValue) * 100
        local sliderValuePercent = internalValue
        ---@type number
        local increment = self.state.increment()

        if sliderHeld then
            ---@type number
            local padX = self.state.padding()[1]
            -- calculate relative mouse position
            local relativeMousePositionX = Input:mouse():position().x -
                (containerPos.x + padX)

            -- clamp the relative position to be within the container bounds
            if relativeMousePositionX < 0 then
                relativeMousePositionX = 0
            elseif relativeMousePositionX > (containerSize.x - 2 * padX) then
                relativeMousePositionX = (containerSize.x - 2 * padX)
            end

            internalValue = (relativeMousePositionX / (containerSize.x - 2 * padX)) * 100

            if increment > 0 then
                -- scale increment to match the internal range (0-100)
                local scaledIncrement = increment / (maxValue - minValue) * 100
                internalValue = math.floor(internalValue / scaledIncrement + 0.5) * scaledIncrement
                internalValue = math.max(0, math.min(internalValue, 100)) -- ensure internalValue is within the bounds
            end

            sliderValuePercent = internalValue

            local newOuterValue = internalValue / 100 * (maxValue - minValue) + minValue

            if not lastValue then
                lastValue = outerValue
            end

            if newOuterValue ~= lastValue then
                lastValue = self.state.currentValue()
                self.state.currentValue = function() return newOuterValue end

                if self.state.sound then
                    self.state.sound():play(1.0)
                else
                    Sfx.tick()
                end
            end

            -- set the background color to indicate interaction
            Gui:setBackgroundColor(self.state.color().highlight)
        else
            -- set default background color
            Gui:setBackgroundColor(self.state.color().background)
        end

        Gui:setPercentWidth(sliderValuePercent)

        -- slider thumb
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

        Gui:rect()
        Gui:setPercentWidth(sliderValuePercent - 0.5)
        Gui:setBackgroundColor(Color(1, 1, 1, 0))

        Gui:rect()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Default)
        Gui:setPercentWidth(0.5)
        Gui:setFixedHeight(self.state.size().y)
        Gui:setBackgroundColor(self.state.color().thumb)
        Gui:endContainer()

        -- slider value text
        ---@type string
        local sliderValueText

        if not self.state.showValueAsPercentage() then
            local function countDecimalPlaces(number)
                local str = tostring(number)
                local _, decimalPart = math.modf(number)
                if decimalPart == 0 then
                    return 0
                end
                return #str - str:find("%.")
            end

            local decimalPlaces = countDecimalPlaces(increment)
            sliderValueText = string.format("%." .. decimalPlaces .. "f", outerValue)
        else
            sliderValueText = string.format("%.0f", outerValue * 100) -- display as percentage
        end

        ---@type number
        local barHeight = self.state.size().y or self.state.height()
        Gui:text(sliderValueText,
            Cache.Font(self.state.font().name, math.floor(barHeight / 1.1)) --[[@as Font]], -- calculate interior text size from slider bar height
            self.state.color().text)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

        Gui:endContainer()
        Gui:endContainer()

        self.state.toolTip():render()

        Gui:endContainer()

        -- callback
        if lastValue and self.state.currentValue() ~= lastValue then
            self.state.callback(self.state.currentValue())
        end
    end

    return newSlider
end

-- Add to global UIComponent table
UIComponent.Slider = Slider

return Slider
