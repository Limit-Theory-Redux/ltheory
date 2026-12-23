local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class (exact) UIComponentToolTipFactory: metatable
---@field new fun(self: UIComponentToolTipFactory, args: UIComponentToolTipConstructor): UIComponentToolTip
---@overload fun(args: UIComponentToolTipConstructor): UIComponentToolTip
local ToolTip = setmetatable({}, ComponentFactory.meta)
ToolTip.__index = ToolTip

-- Where the tool tip opens: this far right of and below the cursor.
local CURSOR_OFFSET_X, CURSOR_OFFSET_Y = 15, 20
-- Gap between the cursor and a tool tip moved to its left or above it.
local FLIPPED_GAP = 4

---@class (exact) UIComponentToolTipState
---@field visible fun(): boolean
---@field text? fun(): string
---@field font fun(): string
---@field size fun(): number
---@field color fun(): Color
---@field padding fun(): { [1]: number, [2]: number }
---@field backgroundColor fun(): Color
---@field borderWidth fun(): number
---@field borderColor fun(): Color
---@field align fun(): UIAlign

---@class (exact) UIComponentToolTip: UIComponent
---@field state UIComponentToolTipState
---@field render fun(self: UIComponentToolTip) renders the text

---@class (exact) UIComponentToolTipConstructor
---@field visible? boolean|(fun(): boolean)
---@field text? string|(fun(): string)
---@field font? string|(fun(): string)
---@field size? number|(fun(): number)
---@field color? Color|(fun(): Color)
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field backgroundColor? Color|(fun(): Color)
---@field borderWidth? number|(fun(): number)
---@field borderColor? Color|(fun(): Color)
---@field align? UIAlign|(fun(): UIAlign)

---@generic T
---@param v T|(fun(): T)
---@return fun(): T
local function get(v)
    return function()
        if type(v) == "function" then return v() end
        return v
    end
end

---@generic T
---@param v T|(fun(): T)|nil
---@return (fun(): T)|nil
local function opt(v)
    if v == nil then return nil end
    return get(v)
end

-- Shows a tool tip message in a separate layout if mouse is hovering over previous element.
-- The text may have several lines separated by "\n". The tool tip stays inside the window.
-- This component cannot be used on its own but as a part of another one. See Button for example.
-- Add ToolTip as a parameter to the existing component, initialize it (at least text field)
-- and then call its render function after element for wich you want to show a tool tip,
-- in case of Button that its outer container.
---@param args UIComponentToolTipConstructor
---@return UIComponentToolTip
function ToolTip.new(_, args)
    assert(args, "ToolTip needs its arguments")

    ---@type UIComponentToolTipState
    local state = {
        visible = get(args.visible == nil and true or args.visible),
        text = opt(args.text),
        font = get(args.font or "RobotoBold"),
        size = get(args.size or 14),
        color = get(args.color or C.text),
        padding = get(args.padding or { 10, 10 }),
        backgroundColor = get(args.backgroundColor or C.bgSolid),
        borderWidth = get(args.borderWidth or 1),
        borderColor = get(args.borderColor or C.edgeBright),
        align = get(args.align or { AlignHorizontal.Center, AlignVertical.Center }),
    }

    ---@param self UIComponentToolTip
    local function render(self)
        if not self.state.visible() or not self.state.text or not Gui:isMouseOver(FocusType.Mouse) then
            return
        end

        local font = Cache.Font(self.state.font(), self.state.size())
        local padding = self.state.padding()
        local borderWidth = self.state.borderWidth()
        local align = self.state.align()

        -- A text widget draws a single line, so every "\n" starts a text widget
        -- of its own. Each is measured like the text widget measures itself.
        ---@type string[]
        local lines = {}
        local textWidth, textHeight = 0, 0
        for line in (tostring(self.state.text()) .. "\n"):gmatch("(.-)\n") do
            local size = font:getSize2(line)
            lines[#lines + 1] = line
            textWidth = math.max(textWidth, size.x)
            textHeight = textHeight + size.y
        end

        local boxWidth = textWidth + 2 * (padding[1] + borderWidth)
        local boxHeight = textHeight + 2 * (padding[2] + borderWidth)

        -- Below and right of the cursor so it is not covered (TODO: use the
        -- actual cursor size); on the other side of the cursor where the box
        -- would leave the window, and never past its left/top edge.
        local mouse = Input:mouse():position()
        local window = Window:size()
        local x = mouse.x + CURSOR_OFFSET_X
        local y = mouse.y + CURSOR_OFFSET_Y
        if x + boxWidth > window.x then
            x = mouse.x - FLIPPED_GAP - boxWidth
        end
        if y + boxHeight > window.y then
            y = mouse.y - FLIPPED_GAP - boxHeight
        end
        Gui:beginLayerAtPos(Vec2f(math.max(0, x), math.max(0, y)))

        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setPadding(padding[1], padding[2])
        Gui:setBackgroundColor(self.state.backgroundColor())
        Gui:setBorderWidth(borderWidth)
        Gui:setBorderColor(self.state.borderColor())

        Gui:beginVerticalContainer()
        for _, line in ipairs(lines) do
            Gui:text(line, font, self.state.color())
            Gui:setAlignment(align[1], align[2])
        end
        Gui:endContainer()

        Gui:endContainer()

        Gui:endLayer()
    end

    ---@type UIComponentToolTip
    local newToolTip = { state = state, render = render }
    return newToolTip
end

-- Add to global UIComponent table
UIComponent.ToolTip = ToolTip

return ToolTip
