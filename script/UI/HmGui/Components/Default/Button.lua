local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class UIComponentButtonFactory
---@overload fun(args: UIComponentButtonConstructor): UIComponentButton
local Button = setmetatable({}, ComponentFactory.meta)
Button.__index = Button

---@class UIComponentButton: UIComponent
---@field visible boolean
---@field title string
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field sound SFXObject|nil
---@field color UIComponentButtonColors
---@field font UIComponentFont
---@field toolTip UIComponentToolTip
---@field render fun(self: UIComponentButton) renders the button

---@class UIComponentButtonConstructor
---@field visible? boolean|(fun(): boolean)
---@field title string|(fun(): string)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign)
---@field textAlign? UIAlign|(fun(): UIAlign)
---@field color? UIComponentButtonColors
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field toolTip? string|(fun(): string) shown while the mouse is over it
---@field sound? SFXObject|(fun(): SFXObject)
---@field callback? function

---@class UIComponentButtonColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil

---@class UIComponentFont
---@field name string
---@field size number

---returns a button object
---@param args UIComponentButtonConstructor
---@return UIComponentButton
function Button.new(_, args)
    assert(args, "Button needs its arguments")

    ---@class UIComponentButton
    local newButton = {}
    newButton.state = UICore.ComponentState {
        visible = args.visible,
        title = args.title,
        width = args.width,
        height = args.height,
        size = args.size,
        padding = args.padding,
        margin = args.margin,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Center, AlignVertical.Center },
        color = {
            text = args.color and args.color.text or C.text,
            background = args.color and args.color.background or C.panel,
            highlight = args.color and args.color.highlight or C.hover
        },
        font = args.font or { name = "Roboto", size = 12 },
        toolTip = UIComponent.ToolTip { text = args.toolTip },
        sound = args.sound,
        callback = args.callback or function() Log.Warn("undefined button callback function: " .. tostring(args.title)) end
    }

    newButton.render = function(self)
        if not self.state.visible() then
            return
        end

        Gui:beginStackContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        Gui:setOpacity(1.0)

        local isMouseOver = Gui:isMouseOver(FocusType.Mouse)
        if isMouseOver then
            Gui:setBackgroundColor(self.state.color().highlight)
        else
            Gui:setBackgroundColor(self.state.color().background)
        end

        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        -- no need for an if check, since we always have a default defined
        Gui:text(self.state.title(), Cache.Font(self.state.font().name, self.state.font().size) --[[@as Font]], self.state.color().text)
        Gui:setAlignment(self.state.textAlign()[1], self.state.textAlign()[2])

        Gui:endContainer()

        self.state.toolTip():render()

        local buttonClicked = isMouseOver and Input:mouse():isPressed(MouseControl.Left)
        if buttonClicked then
            if self.state.sound then
                self.state.sound():play(1.0)
            end

            self.state.callback()
        end
    end

    return newButton
end

-- Add to global UIComponent table
UIComponent.Button = Button

return Button
