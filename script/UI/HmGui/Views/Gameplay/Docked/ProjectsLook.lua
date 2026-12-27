-- Pieces the docked Projects screens share: how a project kind and a status look, economy time as a
-- clock, and an inline picker (a field that opens a list of choices under itself).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C = Style.Color
local F = Style.Font

local Look = {}

-- Industry kinds in amber, security kinds in green, as the docked layouts mark them.
local KIND_COLOR = {
    Supply = C.Warn, BuildShip = C.Warn, Fleet = C.Warn, BuildStation = C.Warn, ExpandStation = C.Warn,
    HireShip = C.Warn, MendGate = C.Warn,
    Secure = C.UpInk, Guard = C.UpInk, Escort = C.UpInk, Destroy = C.UpInk, Commission = C.UpInk,
}

local KIND_LABEL = {
    Supply = "SUPPLY", BuildShip = "BUILD SHIP", Fleet = "FLEET", Secure = "SECURE", Guard = "GUARD",
    Escort = "ESCORT", Destroy = "DESTROY", BuildStation = "BUILD STATION", ExpandStation = "EXTEND STATION",
    HireShip = "HIRE SHIP", MendGate = "BUILD GATE",
}

---@param kind string
---@return Color
function Look.kindColor(kind)
    return KIND_COLOR[kind] or C.Ink2
end

---Adds a project kind as a small coloured label.
---@param kind string
---@param size number|nil 11 by default
function Look.kindLabel(kind, size)
    Style.text(KIND_LABEL[kind] or kind:upper(), size or 11, Look.kindColor(kind), F.Semibold)
end

-- A project's status: its words and colour.
local STATUS = {
    planning = { "Planning", C.Ink2 },
    active = { "Active", C.Cyan },
    waiting = { "Waiting", C.Warn },
    done = { "Done", C.UpInk },
    failed = { "Failed", C.DownInk },
    cancelled = { "Cancelled", C.Ink3 },
    running = { "Running", C.Cyan },
    stopped = { "Stopped", C.Ink3 },
}

---@param status string
---@return string text, Color color
function Look.status(status)
    local s = STATUS[status] or { status, C.Ink2 }
    return s[1], s[2]
end

---Adds a status as a chip.
---@param status string
function Look.statusChip(status)
    local text, color = Look.status(status)
    Style.chip(text:upper(), color, nil, nil, 11)
end

---Adds a status as a dot and its word.
---@param status string
function Look.statusDot(status)
    local text, color = Look.status(status)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("•", 14, color, F.Semibold)
    Style.text(text, 12, C.Ink, F.Regular)
    Gui:endContainer()
end

---Economy seconds as a clock: "12:05", or "1:02:05" past an hour.
---@param seconds number
---@return string
function Look.clock(seconds)
    seconds = math.max(0, math.floor(seconds))
    local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

---A label column and its control on a row of an editor; `add` adds the control.
---@param label string
---@param add function
---@param labelWidth number|nil 110 by default
function Look.field(label, add, labelWidth)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenVerticalAlignment(AlignVertical.Top)
    Gui:beginStackContainer()
    Gui:setFixedSize(labelWidth or 110, 28)
    Style.text(label:upper(), 11, C.Ink3, F.Medium)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setSpacing(6)
    add()
    Gui:endContainer()
    Gui:endContainer()
end

-- The open picker, by its id (only one opens at a time), and how far its list is scrolled.
local picker = { open = nil, scroll = 0 }

local FIELD_H = 28
local ROW_H = 26
-- A list's padding and border above and below its rows, and the gap it keeps from the screen's edge.
local LIST_EXTRA_H = 10
local SCREEN_MARGIN = 8
-- The most choices a list shows at once; the wheel scrolls through more.
local LIST_ROWS = 12
local WHEEL_ROWS = 3

---Closes any open picker.
function Look.closePickers()
    picker.open = nil
end

---How many rows of a list fit in `room` design pixels.
---@param room number
---@return integer
local function rowsIn(room)
    return math.floor((room - LIST_EXTRA_H - SCREEN_MARGIN) / ROW_H)
end

---Adds an open picker's list of choices: one `ROW_H` row each, `rows` at a time, scrolled by the
---wheel. Returns the value of the choice clicked, if any, and whether the mouse is on the list.
---@param choices { [1]: any, [2]: string, [3]: string|nil }[]
---@param width number
---@param rows integer
---@return any|nil picked, boolean over
local function drawList(choices, width, rows)
    local picked, over = nil, false
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMinWidth(width)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Holo)
    Gui:setPadding(0, 4)
    local scrolls = #choices > rows
    if scrolls and Gui:isMouseOver(FocusType.Scroll) then
        local wheel = Input:mouse():scroll().y
        if wheel > 0 then picker.scroll = picker.scroll - WHEEL_ROWS elseif wheel < 0 then picker.scroll = picker.scroll + WHEEL_ROWS end
    end
    picker.scroll = math.max(0, math.min(#choices - rows, picker.scroll))

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if #choices == 0 then
        Gui:beginStackContainer()
        Gui:setFixedHeight(ROW_H)
        Gui:setPadding(10, 0)
        Style.placeholder("Nothing to choose from now.", nil, 12)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    for i = picker.scroll + 1, math.min(#choices, picker.scroll + rows) do
        local choice = choices[i]
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(ROW_H)
        Gui:setPadding(10, 0)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        -- A greyed-out choice doesn't take the mouse, so the list (under it) gets it.
        local rowOver = not choice[3] and Style.hover()
        Gui:setBackgroundColor(rowOver and C.HoloDim or C.Clear)
        Style.text(choice[2], 13, choice[3] and C.Ink3 or C.Ink, F.Regular)
        if choice[3] then
            Style.fill()
            Style.text(choice[3], 11, C.Ink3, F.Italic)
        end
        Gui:endContainer()
        if rowOver then
            over = true
            if Style.clicked() then picked = choice[1] end
        end
    end
    Gui:endContainer()

    -- How far through the choices the rows in view are: a thumb on a track down the right edge.
    if scrolls then
        Gui:beginStackContainer()
        Gui:setFixedSize(4, rows * ROW_H)
        Gui:setMarginEx(0, 0, 4, 0)
        Gui:setBackgroundColor(C.Line)
        Gui:rect()
        Gui:setPosition(0, rows * ROW_H * picker.scroll / #choices)
        Gui:setFixedSize(4, math.max(8, rows * ROW_H * rows / #choices))
        Gui:setBackgroundColor(C.Holo)
        Gui:endContainer()
    end
    Gui:endContainer()
    -- The rows take the mouse first, so the list has it only between and beside them.
    return picked, over or Style.hover()
end

---Adds a picker: a field showing the current choice; clicked, it lists the choices on a layer over
---the screen, under the field, or over it when there is more room there. A click outside the list
---closes it. `choices` lists `{ value, label, note }` (a `note` greys the choice out and says why).
---Returns the value picked this frame, or nil.
---@param id string
---@param current string the current choice's label
---@param choices { [1]: any, [2]: string, [3]: string|nil }[]
---@param width number
---@return any|nil
function Look.picker(id, current, choices, width)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, FIELD_H)
    Gui:setPadding(10, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    -- Where the field was last frame in screen pixels (a frame behind while the frame's scale
    -- changes), and this frame's screen pixels per design pixel, which the list is drawn at: the room
    -- the list has under and over the field.
    local pos, scale = Gui:containerPos(), Gui:containerScale()
    local hover = Style.hover()
    if hover and Style.clicked() then
        if picker.open == id then picker.open = nil else picker.open, picker.scroll = id, 0 end
    end
    local open = picker.open == id
    Gui:setBackgroundColor(hover and C.Raise or C.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(open and C.Holo or C.Line)
    Style.text(current, 13, C.Ink, F.Regular)
    Style.fill()
    Style.icon(open and Style.Icon.CaretDown or Style.Icon.CaretRight, 10, C.Ink2)
    Gui:endContainer()
    if not open then return nil end

    local wanted = math.max(1, math.min(#choices, LIST_ROWS))
    local below = rowsIn((Window:height() - pos.y) / scale - FIELD_H)
    local above = rowsIn(pos.y / scale)
    local rows
    if below >= wanted or below >= above then
        rows = math.max(1, math.min(wanted, below))
        Gui:beginLayerBelow()
    else
        rows = math.max(1, math.min(wanted, above))
        Gui:beginLayerAtPos(Vec2f(pos.x, pos.y - (rows * ROW_H + LIST_EXTRA_H) * scale))
    end
    local picked, over = drawList(choices, width, rows)
    Gui:endLayer()
    if picked ~= nil then
        picker.open = nil
    elseif Style.pressed() and not over and not hover then
        picker.open = nil
    end
    return picked
end

---Adds a number with steps either side (`steps` lists the deltas, smallest last on each side);
---returns the new value when a step was clicked, else nil. The value stays at or above `min`.
---@param value number
---@param steps number[] such as { 100, 1000 }
---@param min number
---@param boxWidth number|nil 76 by default
---@return number|nil
function Look.stepper(value, steps, min, boxWidth)
    local changed = nil
    -- Each step's button as wide as its label needs, so three steps a side fit an editor's column.
    local function width(label)
        return 16 + 6.5 * #label:gsub("[\128-\191]", "")
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for i = #steps, 1, -1 do
        local label = "−" .. Style.thousands(steps[i])
        if Style.button(label, width(label), 28, Style.Button.Plain, 11) then
            changed = math.max(min, value - steps[i])
        end
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(boxWidth or 76, 28)
    Gui:setBackgroundColor(C.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line)
    Style.text(Style.thousands(value), 14, C.Ink, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    for i = 1, #steps do
        local label = "+" .. Style.thousands(steps[i])
        if Style.button(label, width(label), 28, Style.Button.Plain, 11) then
            changed = value + steps[i]
        end
    end
    Gui:endContainer()
    return changed
end

---Adds a section title inside a panel: small capitals over a rule.
---@param title string
---@param right function|nil adds content on the title's right
function Look.section(title, right)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setFixedHeight(34)
    Gui:setPadding(20, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(title:upper(), 12, C.Ink2, F.Semibold)
    Style.fill()
    if right then right() end
    Gui:endContainer()
    Style.rule()
end

return Look
