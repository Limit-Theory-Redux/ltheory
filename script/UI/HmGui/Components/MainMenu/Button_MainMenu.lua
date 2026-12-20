local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentMainMenuButtonFactory
---@overload fun(args: UIComponentMainMenuButtonConstructor): UIComponentMainMenuButton
local Button = setmetatable({}, ComponentFactory.meta)
Button.__index = Button

---@class UIComponentMainMenuButton: UIComponentButton
---@field visible boolean
---@field title string
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field padding { [1]: number, [2]: number }|nil
---@field margin { [1]: number, [2]: number }|nil
---@field color UIComponentButtonColors
---@field font UIComponentFont
---@field focused boolean|(fun(): boolean)|nil
---@field callback function
---@field render fun(self: UIComponentButton) renders the button

---@class UIComponentMainMenuButtonConstructor
---@field visible? boolean|(fun(): boolean)
---@field title string|(fun(): string)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field align? UIAlign|(fun(): UIAlign)
---@field textAlign? UIAlign|(fun(): UIAlign)
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field color? UIComponentButtonColors
---@field font? UIComponentFont|(fun(): UIComponentFont)
---@field focused? boolean|(fun(): boolean)
---@field callback? function

---@class UIComponentMainMenuButtonColors
---@field text Color|nil
---@field background Color|nil
---@field highlight Color|nil

---returns a button object
---@param args UIComponentMainMenuButtonConstructor
---@return UIComponentMainMenuButton
function Button.new(_, args)
    assert(args, "Button needs its arguments")

    ---@class UIComponentMainMenuButton
    local newButton = {}
    newButton.state = UICore.ComponentState {
        visible = args.visible,
        title = args.title,
        width = args.width,
        height = args.height,
        margin = args.margin,
        size = args.size,
        padding = args.padding,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        textAlign = args.textAlign or { AlignHorizontal.Center, AlignVertical.Center },
        color = {
            text = args.color and args.color.text or Color(1.0, 1.0, 1.0, 1.0),
            background = args.color and args.color.background or Color(0.0, 0.0, 0.0, 0.5),
            highlight = args.color and args.color.highlight or Color(0.3, 0.3, 0.3, 1.0)
        },
        font = args.font or { name = "Unageo-Regular", size = 13 },
        -- Lit as if hovered: the button the keyboard is on (a menu's focus)
        focused = args.focused,
        callback = args.callback or function() Log.Warn("undefined button callback function: " .. args.title) end
    }

    newButton.render = function(self)
        if not self.state.visible() then
            return
        end

        Gui:beginStackContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])

        Gui:beginStackContainer()
        Gui:setOpacity(1.0)

        local isMouseOver = Gui:isMouseOver(FocusType.Mouse)
        local focused = self.state.focused and self.state.focused()
        if isMouseOver or focused then
            Gui:setBackgroundColor(self.state.color().highlight)
        else
            Gui:setBackgroundColor(self.state.color().background)
        end
        if focused then
            Gui:setBorderWidth(2)
            Gui:setBorderColor(Color(0.35, 0.70, 1.00, 0.95))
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

        Gui:endContainer()

        local buttonClicked = isMouseOver and Input:mouse():isPressed(MouseControl.Left)
        if buttonClicked then
            -- hardcoding the sound
            if Config.audio.sounds.click then
                Config.audio.sounds.click:play(1.0)
            end

            self.state.callback()
        end
    end

    return newButton
end

-- Add to global UIComponent table
UIComponent.Button_MainMenu = Button

return Button
