-- Pieces the docked Projects screens share: how a project kind and a status look, economy time as a
-- clock, and an inline picker (a field that opens a list of choices under itself).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C = Style.Color
local F = Style.Font

local Look = {}

-- Industry kinds in amber, security kinds in green, as the docked layouts mark them.
local KIND_COLOR = {
    Supply = C.Warn, BuildShip = C.Warn, Fleet = C.Warn,
    Secure = C.UpInk, Guard = C.UpInk, Escort = C.UpInk, Destroy = C.UpInk,
}

local KIND_LABEL = {
    Supply = "SUPPLY", BuildShip = "BUILD SHIP", Fleet = "FLEET", Secure = "SECURE", Guard = "GUARD",
    Escort = "ESCORT", Destroy = "DESTROY",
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

-- The picker that is open, by its id: only one opens at a time.
local openPicker = nil

---Closes any open picker.
function Look.closePickers()
    openPicker = nil
end

---Adds a picker: a field showing the current choice; clicked, it lists the choices under itself.
---`choices` lists `{ value, label, note }` (a `note` greys the choice out and says why). Returns the
---value picked this frame, or nil.
---@param id string
---@param current string the current choice's label
---@param choices { [1]: any, [2]: string, [3]: string|nil }[]
---@param width number
---@return any|nil
function Look.picker(id, current, choices, width)
    local picked = nil
    local open = openPicker == id
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 28)
    Gui:setPadding(10, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    Gui:setBackgroundColor(hover and C.Raise or C.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(open and C.Holo or C.Line)
    Style.text(current, 13, C.Ink, F.Regular)
    Style.fill()
    Style.icon(open and Style.Icon.CaretDown or Style.Icon.CaretRight, 10, C.Ink2)
    Gui:endContainer()
    if hover and Style.pressed() then
        if open then openPicker = nil else openPicker = id end
    end
    if open then
        Gui:beginVerticalContainer()
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setBackgroundColor(C.PanelHi)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.Holo)
        Gui:setPadding(0, 4)
        if #choices == 0 then
            Gui:beginStackContainer()
            Gui:setFixedHeight(26)
            Gui:setPadding(10, 0)
            Style.text("Nothing to choose from now.", 12, C.Ink3, F.Regular)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end
        for _, choice in ipairs(choices) do
            Gui:beginHorizontalContainer()
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Gui:setFixedHeight(26)
            Gui:setPadding(10, 0)
            Gui:setSpacing(8)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            local over = not choice[3] and Style.hover()
            Gui:setBackgroundColor(over and C.HoloDim or C.Clear)
            Style.text(choice[2], 13, choice[3] and C.Ink3 or C.Ink, F.Regular)
            if choice[3] then
                Style.fill()
                Style.text(choice[3], 11, C.Ink3, F.Italic)
            end
            Gui:endContainer()
            if over and Style.pressed() then
                picked = choice[1]
                openPicker = nil
            end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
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
