-- A text the player can type over, in the docked screens' look: it reads as plain text with a pencil
-- after it, and a click puts the cursor in it. Enter or a click elsewhere keeps what was typed, Escape
-- drops it. One field has the keyboard at a time (`isTyping`); the game's keys wait meanwhile. HmGui's
-- text view is only drawn while the field is typed in: it leaves room round its text, so a text at rest
-- drawn with it wouldn't line up with the texts above and below.

local ffi = require("ffi")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C = Style.Color

local PAD = 8
local GAP = 8
local PENCIL = 11
local PENCIL_W = 14
-- The room HmGui leaves before the text of a text view, which a plain text doesn't have.
local VIEW_PAD = 5

---@class DockedTextField
---@field size number The text's size, design pixels
---@field most integer The most characters it takes
---@field view UIComponentTextView|nil Made at the first click
---@field key any What the text belongs to while it is typed over (`DockedTextFieldArgs.key`)
---@field commit fun(text: string)|nil The last draw's `commit`
local TextField = {}
TextField.__index = TextField

-- The field being typed in, whether it was drawn this frame, and whether one was forgotten that may still
-- have the keyboard.
---@type DockedTextField|nil
local typedIn = nil
local drawn = false
local forgotten = false

---@param options { size: number, most: integer }
---@return DockedTextField
function TextField.new(options)
    return setmetatable({ size = options.size, most = options.most }, TextField)
end

---Whether a field has the keyboard.
---@return boolean
function TextField.isTyping()
    return typedIn ~= nil
end

---Forgets the field being typed in, with what was typed (a new visit to a station).
function TextField.reset()
    forgotten = forgotten or typedIn ~= nil
    typedIn = nil
end

---Call once a frame, after everything that may hold a field is drawn, inside a container. HmGui keeps
---the keyboard on a widget that is no longer drawn, so a field that went with its screen while it was
---typed in lets go here, and keeps what was typed: the click that switched the screen was a click
---elsewhere.
function TextField.endFrame()
    local field = typedIn
    local gone = field ~= nil and not drawn
    if gone or (forgotten and not field) then
        -- A widget can only give up its own focus: the last one takes it, then lets go.
        Gui:setFocus(true)
        Gui:setFocus(false)
    end
    drawn, forgotten = false, false
    if field and gone then
        typedIn = nil
        field.commit(field:typed())
    end
end

---What the field holds now.
---@return string
function TextField:typed()
    return ffi.string(self.view.state.textData():text())
end

---The text view, made at the first call.
---@return UIComponentTextView
function TextField:textView()
    if self.view then return self.view end
    self.view = UIComponent.TextView {
        text = "",
        editable = true,
        multiline = false,
        style = {
            font = { size = self.size, family = "Unageo", weight = 600 },
            brush = C.Ink,
            selectionBrush = Color(C.Holo.r, C.Holo.g, C.Holo.b, 0.45),
            cursorBrush = C.Ink,
        },
        align = { AlignHorizontal.Left, AlignVertical.Center },
    }
    self.view.state.textData():setMaxLength(self.most)
    return self.view
end

---The text view while the field is typed in, and the end of that: Enter or a click elsewhere hands over
---what was typed, Escape or another `key` drops it.
---@param args DockedTextFieldArgs
---@param clicked boolean Whether the box was clicked this frame
function TextField:drawTyped(args, clicked)
    local view = self:textView()
    view:render()
    Gui:setFixedWidth(args.width - 2 * PAD + VIEW_PAD - GAP - PENCIL_W)
    if clicked then Gui:setFocus(true) end
    Gui:getTextViewChanges(view.state.textData())
    local dropped = self.key ~= args.key or Input:isPressed(Button.KeyboardEscape)
    local entered = Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter)
    if dropped or entered then Gui:setFocus(false) end
    if Gui:hasFocus() then
        drawn, self.commit = true, args.commit
        return
    end
    typedIn = nil
    if not dropped then args.commit(self:typed()) end
end

---@class DockedTextFieldArgs
---@field key any What the text belongs to: when it changes under the player's typing, that is dropped
---@field text string What it shows while it isn't typed in
---@field width number The box while it is typed in; a longer text is cut to it with "…"
---@field height number
---@field commit fun(text: string) Takes what was typed, once it is done

---Draws the field. Its text lines up with what is above and below it: the box, which shows under the
---mouse and while it is typed in, stands out to the left of it.
---@param args DockedTextFieldArgs
function TextField:draw(args)
    Gui:beginHorizontalContainer()
    local over = Style.hover()
    local clicked = over and Style.pressed()
    if clicked and typedIn ~= self then
        typedIn, self.key = self, args.key
        self:textView().state.textData():setText(args.text)
    end
    local typing = typedIn == self
    if typing then Gui:setFixedWidth(args.width) end
    Gui:setFixedHeight(args.height)
    Gui:setMarginLeft(-PAD - 1)
    Gui:setPaddingEx(typing and PAD - VIEW_PAD or PAD, 0, PAD, 0)
    Gui:setSpacing(GAP)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setClipping(true)
    self:box(typing, over)
    if typing then
        self:drawTyped(args, clicked)
    else
        Style.text(args.text, self.size, C.Ink, Style.Font.Semibold)
        Gui:setMaxWidth(args.width - 2 * PAD - GAP - PENCIL_W)
    end
    Style.icon(Style.Icon.Pencil, PENCIL, typing and C.Holo or over and C.Ink or C.Ink3)
    Gui:endContainer()
end

---The box's ground and border: none until the mouse is on it or it is typed in.
---@param typing boolean
---@param over boolean
function TextField:box(typing, over)
    Gui:setBackgroundColor(typing and C.Void or over and C.Raise or C.Clear)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(typing and C.Holo or over and C.Line2 or C.Clear)
end

return TextField
