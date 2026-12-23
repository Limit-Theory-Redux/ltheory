local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class (exact) UIComponentTextFactory: metatable
---@field OutlineMinSize number
---@field addOutlined fun(text: string, font: Font, size: number, color: Color, glow?: Color|nil)
---@field new fun(self: UIComponentTextFactory, args: UIComponentTextConstructor): UIComponentText
---@overload fun(args: UIComponentTextConstructor): UIComponentText
local Text = setmetatable({}, ComponentFactory.meta)
Text.__index = Text

--- From this size (the text's own size, before any UI scale) `outline = true`
--- draws the 1 px outline as well as the halo; smaller text gets the halo alone.
Text.OutlineMinSize = 24

local NO_OUTLINE = C.none
local BLACK = C.black

--- The outlined text variant: the font's outlined glyphs (`Gui:textOutlined`)
--- with a halo, and a 1 px outline as well when `mode` is "outline", or
--- `true` from `Text.OutlineMinSize` on.
---@param text string
---@param font Font
---@param size number
---@param color Color
---@param mode boolean|"halo"|"outline"
---@param outlineColor Color
---@param haloColor Color
local function addOutlined(text, font, size, color, mode, outlineColor, haloColor)
    local withOutline = mode == "outline" or (mode == true and size >= Text.OutlineMinSize)
    Gui:textOutlined(text, font, color, withOutline and outlineColor or NO_OUTLINE, haloColor)
end

--- Adds a text widget as `outline = true` draws it (a black halo, plus a
--- black 1 px outline from `Text.OutlineMinSize`), for text placed by hand
--- that reads like every outlined text on any background. `glow` adds a
--- soft light in its colour round the glyphs, under the halo, so the text
--- stays readable (`Gui:setTextGlow`; alpha = strength). Halo and glow
--- reach past the widget: turn clipping off on the container around it.
---@param text string
---@param font Font
---@param size number the font's size, real pixels
---@param color Color
---@param glow Color|nil
function Text.addOutlined(text, font, size, color, glow)
    addOutlined(text, font, size, color, true, BLACK, BLACK)
    if glow and glow.a > 0 then
        Gui:setTextGlow(glow)
    end
end

---@class (exact) UIComponentTextState
---@field visible fun(): boolean
---@field font fun(): string
---@field size fun(): number
---@field padding fun(): { [1]: number, [2]: number }
---@field margin fun(): { [1]: number, [2]: number }
---@field color fun(): Color
---@field text fun(): string
---@field width? fun(): number
---@field height? fun(): number
---@field widthInLayout? fun(): number
---@field heightInLayout? fun(): number
---@field align fun(): UIAlign
---@field outline fun(): boolean|"halo"|"outline"
---@field outlineColor fun(): Color
---@field haloColor fun(): Color
---@field wrap? fun(): number
---@field textAlign? fun(): AlignHorizontal

---@class (exact) UIComponentText: UIComponent
---@field state UIComponentTextState
---@field render fun(self: UIComponentText) renders the text

---@class (exact) UIComponentTextConstructor
---@field visible? boolean|(fun(): boolean)
---@field font? string|(fun(): string)
---@field size? number|(fun(): number)
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field color? Color|(fun(): Color)
---@field text? string|(fun(): string)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field widthInLayout? number|(fun(): number)
---@field heightInLayout? number|(fun(): number)
---@field align? UIAlign|(fun(): UIAlign)
---@field outline? boolean|"halo"|"outline"|(fun(): boolean|"halo"|"outline") keeps the text readable on any background (Gui:textOutlined): `true` = a 3 px halo, plus a 1 px outline from `Text.OutlineMinSize`; `"halo"` = the halo alone; `"outline"` = outline and halo at any size; nil/false = plain text
---@field outlineColor? Color|(fun(): Color) the outline's colour, black by default
---@field haloColor? Color|(fun(): Color) the halo's colour, black by default (alpha 1 = full strength)
---@field wrap? number|(fun(): number) break the text into lines no wider than this (pixels), between words; a "\n" in the text always starts a new line
---@field textAlign? AlignHorizontal|(fun(): AlignHorizontal) where each line sits: Left, Right or centred (the default)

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

---returns a text object
---@param args UIComponentTextConstructor
---@return UIComponentText
function Text.new(_, args)
    assert(args, "Text needs its arguments")

    ---@type UIComponentTextState
    local state = {
        visible = get(args.visible == nil and true or args.visible),
        font = get(args.font or "RobotoMedium"),
        size = get(args.size or 14),
        padding = get(args.padding or { 0, 0 }),
        margin = get(args.margin or { 0, 0 }),
        color = get(args.color or C.text),
        text = get(args.text or "undefined text"),
        width = opt(args.width),
        height = opt(args.height),
        widthInLayout = opt(args.widthInLayout),
        heightInLayout = opt(args.heightInLayout),
        align = get(args.align or { AlignHorizontal.Default, AlignVertical.Default }),
        outline = get(args.outline or false),
        outlineColor = get(args.outlineColor or BLACK),
        haloColor = get(args.haloColor or BLACK),
        wrap = opt(args.wrap),
        textAlign = opt(args.textAlign),
    }

    ---@param self UIComponentText
    local function render(self)
        if not self.state.visible() then
            return
        end

        Gui:beginStackContainer()
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])

        if self.state.width then Gui:setFixedWidth(self.state.width()) end
        if self.state.height then Gui:setFixedHeight(self.state.height()) end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        local text = tostring(self.state.text())
        local font = Cache.Font(self.state.font(), self.state.size())
        local outline = self.state.outline()
        if outline then
            Gui:setClipping(false) -- the halo reaches past the text's box
            addOutlined(text, font, self.state.size(), self.state.color(), outline, self.state.outlineColor(),
                self.state.haloColor())
        else
            Gui:text(text, font, self.state.color())
        end
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        if self.state.wrap then
            Gui:setMaxWidth(self.state.wrap())
            Gui:setTextWrap(true)
        end
        if self.state.textAlign then
            Gui:setTextAlign(self.state.textAlign())
        end

        Gui:endContainer()
    end

    ---@type UIComponentText
    local newText = { state = state, render = render }
    return newText
end

-- Add to global UIComponent table
UIComponent.Text = Text

return Text
