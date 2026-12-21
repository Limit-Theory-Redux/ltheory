local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentSwitchFactory
---@overload fun(args: UIComponentSwitchConstructor): UIComponentSwitch
local Switch = setmetatable({}, ComponentFactory.meta)
Switch.__index = Switch

---@class UIComponentSwitch: UIComponent
---@field visible boolean
---@field title string
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field sound SFXObject|nil
---@field color UIComponentSwitchColors
---@field borderWidth number
---@field borderColor Color
---@field font UIComponentFont
---@field toolTip UIComponentToolTip
---@field callback fun(value: boolean)
---@field render fun(self: UIComponentSwitch) renders the button

---@class UIComponentSwitchConstructor
---@field visible? boolean|(fun(): boolean)
---@field title? string|(fun(): string)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign) where the switch sits in its parent
---@field textAlign? UIAlign|(fun(): UIAlign) the title's alignment
---@field borderWidth? number|(fun(): number)
---@field borderColor? Color|(fun(): Color)
---@field color? UIComponentSwitchColors
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field toolTip? string|(fun(): string) shown while the mouse is over it
---@field sound? SFXObject|(fun(): SFXObject)
---@field currentValue? boolean|(fun(): boolean)
---@field callback? fun(value: boolean)

---@class UIComponentSwitchColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil
---@field thumb Color|nil

---returns a button object
---@param args UIComponentSwitchConstructor
---@return UIComponentSwitch
function Switch.new(_, args)
    assert(args, "Switch needs its arguments")

    ---@class UIComponentSwitch
    local newSwitch = {}
    newSwitch.state = UICore.ComponentState {
        visible = args.visible,
        title = args.title,
        width = args.width or 40,
        height = args.height or 10,
        size = args.size,
        padding = args.padding,
        margin = args.margin or { 0, 10 },
        borderWidth = args.borderWidth or 2,
        borderColor = args.borderColor or Color(0.0, 0.0, 0.0, 1.0),
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Center, AlignVertical.Center },
        color = {
            text = args.color and args.color.text or Color(0.7, 0.7, 0.7, 1.0),
            background = args.color and args.color.background or Color(0.3, 0.3, 0.3, 0.7),
            highlight = args.color and args.color.highlight or Color(0.95, 0.95, 0.95, 1.0),
            thumb = args.color and args.color.thumb or Color(1.0, 1.0, 1.0, 1.0)
        },
        font = args.font or { name = "Unageo-Medium", size = 12 },
        toolTip = UIComponent.ToolTip { text = args.toolTip },
        sound = args.sound,
        currentValue = args.currentValue or false,
        callback = args.callback or function() Log.Warn("undefined switch callback function: " .. tostring(args.title)) end
    }

    newSwitch.render = function(self)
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

        Gui:beginStackContainer()

        local isMouseOver = Gui:isMouseOver(FocusType.Mouse)

        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        Gui:setBorderWidth(self.state.borderWidth())
        Gui:setBorderColor(self.state.borderColor())

        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:rect()

        if self.state.currentValue() then
            Gui:setBackgroundColor(self.state.color().background)
        else
            Gui:setBackgroundColor(self.state.color().thumb)
        end
        Gui:setPercentSize(50, 100)

        Gui:rect()

        if self.state.currentValue() then
            Gui:setBackgroundColor(self.state.color().thumb)
        else
            Gui:setBackgroundColor(self.state.color().background)
        end
        Gui:setPercentSize(50, 100)

        Gui:endContainer()
        Gui:endContainer()

        self.state.toolTip():render()

        Gui:endContainer()

        local switchClicked = isMouseOver and Input:mouse():isPressed(MouseControl.Left)
        if switchClicked then
            local valueState = self.state.currentValue()
            self.state.currentValue = function() return not valueState end

            if self.state.sound then
                self.state.sound():play(1.0)
            end

            self.state.callback(self.state.currentValue())
        end
    end

    return newSwitch
end

-- Add to global UIComponent table
UIComponent.Switch = Switch

return Switch
