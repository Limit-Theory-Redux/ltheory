local CursorManager = require("Input.CursorManager")

local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class (exact) UIComponentTextViewFactory: metatable
---@field focusedAt number
---@field new fun(self: UIComponentTextViewFactory, args: UIComponentTextViewConstructor): UIComponentTextView
---@field typing fun(): boolean
---@field grouped fun(n: number|nil): string
---@field number fun(view: UIComponentTextView): integer|nil
---@overload fun(args: UIComponentTextViewConstructor): UIComponentTextView
local TextView = setmetatable({}, ComponentFactory.meta)

--- When a text box last drew itself with the keyboard (Motion.now): a box
--- clicked into keeps the engine's focus after it is gone from the screen
--- (a tab changed, a panel closed), which must not keep the keys from the
--- game (`TextView.typing`)
TextView.focusedAt = -math.huge
TextView.__index = TextView

---@class (exact) UIComponentTextView: UIComponent
---@field state UIComponentState
---@field render fun(self: UIComponentTextView) renders the text

---@class (exact) UIComponentTextViewConstructor
---@field visible? boolean|(fun(): boolean)
---@field text? string|(string|UIComponentTextViewStyledText)[] a string, or sections: a string, or `{ text, style }`
---@field editable? boolean|(fun(): boolean)
---@field alignment? TextAlignment
---@field style UIComponentTextViewStyle Default text style
---@field multiline? boolean
---@field backgroundColor? Color|(fun(): Color)
---@field widthInLayout? number|(fun(): number)
---@field heightInLayout? number|(fun(): number)
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field borderWidth? number|(fun(): number)
---@field borderColor? Color|(fun(): Color)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field align? UIAlign|(fun(): UIAlign)
---@field showContainer? boolean|(fun(): boolean)
---@field callback? fun(self: UIComponentTextViewConstructor)

---@class (exact) UIComponentTextViewSection
---@field text string
---@field style UIComponentTextViewStyle

---@alias UIComponentTextViewStyledText { [1]: string, [2]: UIComponentTextViewStyle }

---@class (exact) UIComponentTextViewStyle
---@field font? UIComponentTextViewFont
---@field locale? string
---@field brush? Color
---@field selectionBrush? Color the highlight behind selected text
---@field cursorBrush? Color the text cursor
---@field lineHeight? number
---@field wordSpacing? number
---@field letterSpacing? number
---@field underline boolean|UIComponentTextViewDecoration|nil
---@field strikethrough boolean|UIComponentTextViewDecoration|nil

---@class (exact) UIComponentTextViewFont
---@field family string
---@field size number
---@field stretch? number
---@field italic? boolean
---@field weight? number

---@class (exact) UIComponentTextViewDecoration
---@field offset number|nil
---@field size number|nil
---@field brush Color|nil

-- build text style from arguments style
---@param style UIComponentTextViewStyle
---@param default boolean If true then font family, size and brush will be initialized with default values if they are nil
---@return TextStyle
local function buildStyle(style, default)
    local textStyle = TextStyle.Create()

    local fontFamily = nil
    local fontSize = nil
    local brush = nil

    if style then
        if style.font then
            fontFamily = style.font.family
            fontSize = style.font.size

            if style.font.stretch then
                textStyle:setFontStretch(style.font.stretch)
            end

            if style.font.italic then
                textStyle:setFontItalic(style.font.italic)
            end

            if style.font.weight then
                textStyle:setFontWeight(style.font.weight)
            end
        end

        if style.locale then
            textStyle:setLocale(style.locale)
        end

        brush = style.brush
        if not brush and default then
            brush = C.text
        end

        if style.underline then
            if type(style.underline) == "boolean" then
                if style.underline and brush then
                    textStyle:setUnderline(true)
                    textStyle:setUnderlineOffset(2)
                    textStyle:setUnderlineSize(2)
                    textStyle:setUnderlineBrush(brush)
                end
            elseif type(style.underline) == "table" then
                textStyle:setUnderline(true)

                if style.underline.offset then
                    textStyle:setUnderlineOffset(style.underline.offset)
                end
                if style.underline.size then
                    textStyle:setUnderlineSize(style.underline.size)
                end
                if style.underline.brush then
                    textStyle:setUnderlineBrush(style.underline.brush)
                end
            else
                Log.Error("Expected underline parameter either as boolean or table but was " ..
                    tostring(type(style.underline)) .. ": " .. tostring(style.underline))
            end
        end

        if style.strikethrough then
            if type(style.strikethrough) == "boolean" then
                if style.strikethrough and brush then
                    textStyle:setStrikethrough(true)
                    textStyle:setStrikethroughOffset(2)
                    textStyle:setStrikethroughSize(2)
                    textStyle:setStrikethroughBrush(brush)
                end
            elseif type(style.strikethrough) == "table" then
                textStyle:setStrikethrough(true)

                if style.strikethrough.offset then
                    textStyle:setStrikethroughOffset(style.strikethrough.offset)
                end
                if style.strikethrough.size then
                    textStyle:setStrikethroughSize(style.strikethrough.size)
                end
                if style.strikethrough.brush then
                    textStyle:setStrikethroughBrush(style.strikethrough.brush)
                end
            else
                Log.Error("Expected strikethrough parameter either as boolean or table but was " ..
                    tostring(type(style.strikethrough)) .. ": " .. tostring(style.strikethrough))
            end
        end

        if style.lineHeight then
            textStyle:setLineHeight(style.lineHeight)
        end

        if style.wordSpacing then
            textStyle:setWordSpacing(style.wordSpacing)
        end

        if style.letterSpacing then
            textStyle:setLetterSpacing(style.letterSpacing)
        end
    end

    if fontFamily then
        textStyle:setFontFamily(fontFamily)
    elseif default then
        textStyle:setFontFamily("RobotoBold")
    end

    if fontSize then
        textStyle:setFontSize(fontSize)
    elseif default then
        textStyle:setFontSize(14)
    end

    if brush then
        textStyle:setBrush(brush)
    end

    return textStyle
end

---@param args UIComponentTextViewConstructor
---@return TextData
local function buildTextData(args)
    local text = args.text or "undefined text"

    ---@type { startPos: integer, endPos: integer, style: TextStyle }[]
    local sections = {}

    if type(text) == "table" then
        local section_text = ""
        for _, section in ipairs(text) do
            if type(section) == "table" then
                local part = section[1]
                if type(part) == "string" and section[2] then
                    table.insert(sections, {
                        startPos = #section_text,
                        endPos = #section_text + #part,
                        style = buildStyle(section[2], false)
                    })

                    section_text = section_text .. part
                else
                    Log.Error(
                        "Expected section description as table with 'string' text and 'table' style fields but was " ..
                        tostring(section))
                end
            elseif type(section) == "string" then
                section_text = section_text .. section
            else
                Log.Error("Expected section description as table or string but was " ..
                    tostring(type(section)) .. ": " .. tostring(section))
            end
        end
        text = section_text
    end

    local multiline = args.multiline == true

    local cursorColor = args.style.cursorBrush or C.text
    local selectionColor = args.style.selectionBrush or C.tealSoft
    local textData = TextData.Create(text, buildStyle(args.style, true), cursorColor, selectionColor,
        args.alignment or TextAlignment.Start, multiline)

    for _, section in ipairs(sections) do
        textData:setSectionStyle(section.startPos, section.endPos, section.style)
    end

    return textData
end

-- returns a text object
---@param args UIComponentTextViewConstructor
---@return UIComponentTextView
function TextView.new(_, args)
    assert(args, "TextView needs its arguments")

    local state = UICore.ComponentState {
        visible = args.visible,
        textData = buildTextData(args),
        editable = args.editable or false,
        borderWidth = args.borderWidth or 0,
        widthInLayout = args.widthInLayout,
        heightInLayout = args.heightInLayout,
        margin = args.margin,
        borderColor = args.borderColor or C.edge,
        backgroundColor = args.backgroundColor,
        width = args.width,
        height = args.height,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        showContainer = args.showContainer or function() return GameState.debug.metricsEnabled end,
        showContainerColor = Color((math.random() + math.random(50, 99)) / 100, (math.random() + math.random(50, 99)) / 100, (math.random() + math.random(50, 99)) / 100, .4),
        callback = args.callback,
    }

    ---@param self UIComponentTextView
    local function render(self)
        if not self.state.visible() then
            return
        end

        Gui:textView(self.state.textData(), self.state.editable())
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])

        if self.state.backgroundColor then Gui:setBackgroundColor(self.state.backgroundColor()) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        if self.state.borderWidth() > 0 then
            Gui:setBorderWidth(self.state.borderWidth())
            Gui:setBorderColor(self.state.borderColor())
        elseif self.state.showContainer() then
            Gui:setBorderColor(self.state.showContainerColor())
            Gui:setBorderWidth(1)
        end

        if self.state.width then Gui:setFixedWidth(self.state.width()) end
        if self.state.height then Gui:setFixedHeight(self.state.height()) end

        local mouseOver = Gui:isMouseOver(FocusType.Mouse)
        if mouseOver and self.state.editable() then CursorManager:want("text") end
        if Input:isPressed(Button.MouseLeft) then
            Gui:setFocus(mouseOver)
        end
        if Gui:hasFocus() then TextView.focusedAt = require("UI.HmGui.Components.Motion").now() end

        if self.state.callback and Gui:hasFocus() and Gui:getTextViewChanges(self.state.textData()) then
            self.state:callback()
        end
    end

    ---@type UIComponentTextView
    local newTextView = { state = state, render = render }
    return newTextView
end

--- Whether a text box on the screen has the keyboard (typing goes to it,
--- not to the game's keys): the engine's focus, held by a box drawn this
--- frame or the last.
---@return boolean
function TextView.typing()
    local Motion = require("UI.HmGui.Components.Motion")
    return Gui:hasActiveInput() and Motion.now() - TextView.focusedAt <= math.max(0.25, Motion.dt() * 3)
end

--- A whole number with thousands commas ("12,500"); "" for nil.
---@param n number|nil
---@return string
function TextView.grouped(n)
    if not n then return "" end
    local s = tostring(math.floor(math.abs(n) + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- Strip non-digits from a numeric TextView immediately and play ui_error if
--- any invalid character (e.g. a letter) was typed.
---@param view UIComponentTextView a TextView
---@return integer|nil
function TextView.number(view)
    local ok, typed = pcall(function() return require("ffi").string(view.state.textData():text()) end)
    if not ok or not typed then return nil end
    local rejected = typed:find("[^%d,]") ~= nil
    local digits = typed:gsub("%D", ""):gsub("^0+(%d)", "%1")
    local n = tonumber(digits)
    if #digits > 12 then n = 999999999999 end
    local shown = n and TextView.grouped(n) or ""
    if shown ~= typed then
        local data = view.state.textData()
        data:setText(shown)
        data:setCursorPos(#shown)
    end
    if rejected then
        require("Shared.Audio.Sfx").play("ui_error", 0.55, 0.12)
    end
    return n and math.floor(n) or nil
end

-- Add to global UIComponent table
UIComponent.TextView = TextView

return TextView
