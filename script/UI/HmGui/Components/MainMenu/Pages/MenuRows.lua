local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font
local min, max, floor = math.min, math.max, math.floor

local ROW_H = 40
local CHOICE_W, CHOICE_H = 300, 30
local SLIDER_W, VALUE_W = 240, 78
-- An open list's rows, and how many a column of it has at most.
local LIST_ROW_H, LIST_ROWS = 30, 14
local ONOFF = { { false, "Off" }, { true, "On" } }

---@class MenuRow one line of a page: its label, and its control at the right
---@field kind "section"|"note"|"toggle"|"choice"|"slider"|"checks"|"button"|"custom"
---@field label string|fun(): string
---@field help string|fun(): string|nil what the page's right side says of it
---@field visible fun(): boolean|nil
---@field enabled fun(): boolean|nil
---@field changed fun(): boolean|nil whether it differs from what is saved
---@field default any its value (a choice: its index) as the game sets it, for the help
---@field get fun(): any toggle, slider: its value; choice: its index
---@field set fun(value: any)
---@field options string[]|fun(): string[]|nil choice
---@field min number|nil slider
---@field max number|nil slider
---@field step number|nil slider
---@field format fun(value: number): string|nil slider
---@field checks { label: string, help: string, get: (fun(): boolean), set: fun(on: boolean) }[]|nil
---@field title string|nil button
---@field run fun()|nil button; custom: what Space, the right arrow and the gamepad do with it
---@field draw fun(row: MenuRow)|nil custom: adds its control
---@field picture fun(width: number)|nil adds a picture of what it changes, `width` wide, under the help
---@field pinned boolean|nil in a list that pins rows: it stays above the scrolled ones
---@field note string|fun(): string|nil section, row: a few dim words after the label
---@field columns (table[]|fun(): table[])|nil section: captions `{ text, width }` over the rows' cells
---@field cells table[]|nil what stands before the control: `{ text, width, ink, face, size }`, each a value
---or a function; a longer text ends with "…"
---@field lead fun(row: MenuRow)|nil adds what stands at the left in place of the label
---@field labelWidth number|nil a longer label ends with "…"
---@field segmented boolean|nil choice: its options as joined buttons
---@field buttonWidth number|nil segmented: each button's width; nil fits its text
---@field fromList boolean|nil choice: picked from its list alone, so a stray arrow key changes nothing
---@field drawOption fun(index: integer, ink: Color, width: number, height: number, inList: boolean)|nil choice:
---draws an option in its field and in its list, in place of its name
---@field listWidth number|nil choice: its list's width

---A page's rows: they scroll when there are more than fit, the arrow keys pick one and change it, Space
---switches a toggle, opens a choice's list and presses a button, and the picked one is what the page's help
---is about.
---@class MenuRows
---@field id string
---@field picked MenuRow|nil
---@field rowHeight number|nil a scrolled row's height (40)
---@field pins boolean|nil the rows that lead with `pinned` stay above the scrolled ones
---@field check { label: string, help: string }|nil the part of a row under the mouse, which the help is about
---@field foot { label: string, help: string }|nil the same for a button of the page's foot
---@overload fun(self: MenuRows, id: string): MenuRows class internal
---@overload fun(id: string): MenuRows class external
local MenuRows = Class("MenuRows", function(self, id)
    self.id = id
    self.shown = {}
    self.picked = nil
    self.pinnedCount = 0
    ---@type MenuRow|nil the choice whose list is open
    self.open = nil
end)

local function value(v)
    if type(v) == "function" then return v() end
    return v
end

---@param row MenuRow
---@return boolean
local function usable(row) return not row.enabled or row.enabled() end

---@param row MenuRow
---@return boolean whether it can be picked
local function pickable(row) return row.kind ~= "section" and row.kind ~= "note" end

---Whether a row of `rows[from]` to `rows[to]` can be picked.
---@param rows MenuRow[]
---@param from integer
---@param to integer
local function anyPickable(rows, from, to)
    for i = from, to do
        if pickable(rows[i]) then return true end
    end
    return false
end

---@param rows MenuRow[]
---@private
function MenuRows:refresh(rows)
    local shown, pickedShows, first = self.shown, false, nil
    for i = #shown, 1, -1 do shown[i] = nil end
    for _, row in ipairs(rows) do
        if not row.visible or row.visible() then
            shown[#shown + 1] = row
            if pickable(row) then
                first = first or row
                if row == self.picked then pickedShows = true end
            end
        end
    end
    if not pickedShows then self.picked, self.open = first, nil end
end

---Changes a row by one step, as the left and right keys do.
---@param row MenuRow
---@param by integer 1 or -1
local function change(row, by)
    if not usable(row) then return end
    if row.kind == "toggle" then
        row.set(by > 0)
    elseif row.kind == "choice" then
        if row.fromList then return end
        local count, now = #value(row.options), row.get()
        local to = max(1, min(count, (now or 1) + by))
        if to ~= now then row.set(to) end
    elseif row.kind == "slider" then
        row.set(max(row.min, min(row.max, row.get() + by * row.step)))
    elseif row.run and by > 0 then
        row.run()
    end
end

---Opens a choice's list.
---@private
---@param row MenuRow
function MenuRows:openList(row)
    self.open, self.hot = row, nil
end

---@private
---@param keys PageKeys
function MenuRows:follow(keys)
    local by = (keys.down and 1 or 0) - (keys.up and 1 or 0)
    if by ~= 0 then
        local at = 0
        for i, row in ipairs(self.shown) do
            if row == self.picked then at = i end
        end
        local to = at + by
        while self.shown[to] and not pickable(self.shown[to]) do to = to + by end
        if self.shown[to] then
            self.picked, self.open = self.shown[to], nil
            local listed = to - self.pinnedCount
            if listed > 0 then
                -- (with its section's name when it is the first of it, and with the words over the first row
                -- that can be picked or under the last, which the keys would not reach otherwise)
                local shownFirst = by < 0 and max(1, listed - 1) or listed
                if not anyPickable(self.shown, self.pinnedCount + 1, to - 1) then shownFirst = 1 end
                Style.showRow(self.id, shownFirst)
                if not anyPickable(self.shown, to + 1, #self.shown) then
                    Style.showRow(self.id, #self.shown - self.pinnedCount)
                end
                Style.showRow(self.id, listed)
            end
        end
    end
    local turn = (keys.right and 1 or 0) - (keys.left and 1 or 0)
    local row = self.picked
    if not row then return end
    if turn ~= 0 then change(row, turn) end
    if keys.space and usable(row) then
        if row.kind == "toggle" then
            row.set(not row.get())
        elseif row.kind == "choice" then
            if not row.segmented then
                self:openList(row)
                self.justOpened = true
            end
        elseif row.run then
            row.run()
        end
    end
end

------------------------------------------------------------------------------
-- Controls

---@param row MenuRow
local function toggle(row)
    if not usable(row) then
        -- (as wide as the two joined buttons draw, so what stands before it stays in line)
        Style.cell(row.get() and "On" or "Off", 132, 14, C.Ink3, F.Medium, AlignHorizontal.Center, 28)
        return
    end
    local on = Style.segmented(ONOFF, row.get() and true or false, 64, 28)
    if on ~= nil then
        MenuStyle.playClick()
        row.set(on)
    end
end

---@param row MenuRow
---@param id string
local function slider(row, id)
    local steps = floor((row.max - row.min) / row.step + 0.5)
    local now = row.get()
    Style.cell(row.format and row.format(now) or tostring(now), VALUE_W, 14, C.Ink, F.Number, AlignHorizontal.Right)
    local to = Style.slider(id, floor((now - row.min) / row.step + 0.5), 0, steps, SLIDER_W)
    if to then row.set(row.min + to * row.step) end
end

---The names of an open choice, on a layer of its own under the field, or over it where the window ends.
---@private
---@param row MenuRow
---@param options string[]
---@param field { x: number, y: number, scale: number } where the field stands, window pixels
function MenuRows:list(row, options, field)
    local index, picked = row.get(), nil
    if row.fromList then self.hot = self.hot or index or 1 end
    local marked = row.fromList and self.hot or index
    local width = row.listWidth or CHOICE_W
    PageKit.coverPage()
    local height = (min(#options, LIST_ROWS) * LIST_ROW_H + 10) * field.scale
    if field.y + CHOICE_H * field.scale + height > Window:height() and field.y >= height then
        Gui:beginLayerAtPos(Vec2f(field.x, field.y - height))
    else
        Gui:beginLayerBelow()
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(1, 4)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    for first = 1, #options, LIST_ROWS do
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMinWidth(width - 4)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        for i = first, min(#options, first + LIST_ROWS - 1) do
            Gui:beginStackContainer()
            Gui:setFixedHeight(LIST_ROW_H)
            local hover = Style.hover()
            if hover then Gui:setBackgroundColor(C.Raise) elseif i == marked then Gui:setBackgroundColor(C.HoloDim) end
            local ink = i == marked and C.Cyan or C.Ink
            if row.drawOption then
                row.drawOption(i, ink, width - 4, LIST_ROW_H, true)
            else
                Style.text(options[i], 14, ink, F.Medium)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setMarginEx(14, 0, 14, 0)
            end
            Gui:endContainer()
            if hover and Style.pressed() then picked = i end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endLayer()
    -- (the press of the key that opened it is still there in its first frame)
    if self.justOpened then
        self.justOpened = false
    else
        -- (the page's keys are the list's while it is open)
        local by = (Input:isPressed(Button.KeyboardDown) or Input:isPressed(Button.GamepadDPadDown)) and 1
            or (Input:isPressed(Button.KeyboardUp) or Input:isPressed(Button.GamepadDPadUp)) and -1 or 0
        if by ~= 0 then
            if row.fromList then self.hot = max(1, min(#options, self.hot + by)) else change(row, by) end
        end
        local take = Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardSpace)
            or Input:isPressed(Button.GamepadSouth)
        if take and row.fromList then picked = self.hot end
        if take or Style.pressed() or Input:isPressed(Button.KeyboardEscape) or Input:isPressed(Button.GamepadEast) then
            self.open = nil
        end
    end
    if picked then
        MenuStyle.playClick()
        row.set(picked)
    end
end

---@param icon string
---@param on boolean
---A button at an end of a control's frame.
---@return boolean clicked
local function stepButton(icon, on)
    Gui:beginStackContainer()
    Gui:setFixedSize(CHOICE_H, CHOICE_H)
    local hover = on and Style.hover()
    if hover then Gui:setBackgroundColor(C.Raise) end
    Style.icon(icon, 11, on and (hover and C.Ink or C.Ink2) or C.Line)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.pressed()
end

-- The parts of a control's frame: a button at each end, and what stands between them.
MenuRows.FIELD_BUTTON_W, MenuRows.FIELD_MIDDLE_W, MenuRows.FIELD_H = CHOICE_H, CHOICE_W - 2 * CHOICE_H - 2, CHOICE_H
MenuRows.fieldButton = stepButton

---Begins the frame of a row's control, as wide as a choice's. End it with `Gui:endContainer`.
---@param lit boolean|nil its list is open, or it is typed into
function MenuRows.beginField(lit)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(CHOICE_W, CHOICE_H)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(lit and C.Holo or C.Line)
end

---A choice as joined buttons.
---@param row MenuRow
local function joined(row)
    local options, index = value(row.options), row.get()
    local buttons = {}
    for i, name in ipairs(options) do buttons[i] = { i, name, not usable(row) } end
    local to = Style.segmented(buttons, index, row.buttonWidth, 28)
    if to and to ~= index then
        MenuStyle.playClick()
        row.set(to)
    end
end

---@private
---@param row MenuRow
function MenuRows:choice(row)
    if row.segmented then
        joined(row)
        return
    end
    local options, index, on = value(row.options), row.get(), usable(row)
    local wasOpen, open = self.open == row, false
    MenuRows.beginField(wasOpen)
    local pos = Gui:containerPos()
    local field = { x = pos.x, y = pos.y, scale = Gui:containerScale() }
    if row.fromList then
        Style.gap(CHOICE_H, CHOICE_H)
    elseif stepButton("\u{f053}", on and (index or 1) > 1) then
        change(row, -1)
    end
    local middle = CHOICE_W - 2 * CHOICE_H - 2
    Gui:beginStackContainer()
    Gui:setFixedSize(middle, CHOICE_H)
    local hover = on and Style.hover()
    local ink = on and (hover and C.Cyan or C.Ink) or C.Ink3
    if row.drawOption and options[index] then
        row.drawOption(index, ink, middle, CHOICE_H, false)
    else
        Style.text(options[index] or "–", 14, ink, F.Medium)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setMaxWidth(middle - 8)
    end
    Gui:endContainer()
    if row.fromList then
        open = stepButton(Style.Icon.CaretDown, on)
    elseif stepButton("\u{f054}", on and (index or 0) < #options) then
        change(row, 1)
    end
    Gui:endContainer()
    if wasOpen then
        self:list(row, options, field)
    elseif open or hover and Style.pressed() then
        MenuStyle.playClick()
        self:openList(row)
    end
end

---@private
---@param row MenuRow
function MenuRows:checks(row)
    for i, check in ipairs(row.checks) do
        if i > 1 then Style.gap(14) end
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(28)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local over, on = Style.hover(), check.get()
        Gui:beginStackContainer()
        Gui:setFixedSize(18, 18)
        Gui:setBackgroundColor(on and C.HoloDim or C.Void)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(on and C.Holo or C.Line2)
        if on then
            Style.icon(Style.Icon.Check, 10, C.Cyan)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        end
        Gui:endContainer()
        Style.text(check.label, 14, over and C.Ink or C.Ink2, F.Medium)
        Gui:endContainer()
        if over then self.check = check end
        if over and Style.pressed() then
            MenuStyle.playClick()
            check.set(not on)
        end
    end
end

---@private
---@param row MenuRow
function MenuRows:control(row)
    if row.kind == "toggle" then
        toggle(row)
    elseif row.kind == "slider" then
        slider(row, self.id .. tostring(value(row.label)))
    elseif row.kind == "choice" then
        self:choice(row)
    elseif row.kind == "checks" then
        self:checks(row)
    elseif row.kind == "button" then
        if Style.button(row.title, CHOICE_W, CHOICE_H, usable(row) and Style.Button.Plain or Style.Button.Off, 14) then
            MenuStyle.playClick()
            row.run()
        end
    elseif row.draw then
        row:draw()
    end
end

------------------------------------------------------------------------------
-- The rows

---A text in a box `width` wide, which ends with "…" where it is longer.
---@param text string
---@param width number
---@param size number
---@param ink Color
---@param face string
local function cut(text, width, size, ink, face)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, ROW_H - 8)
    Style.text(text, size, ink, face)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(width)
    Gui:endContainer()
end

---@param row MenuRow
---@param height number
local function section(row, height)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(height)
    Gui:setPadding(20, 0)
    Gui:setSpacing(row.columns and 12 or 14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(value(row.label):upper(), 11, C.Ink3, F.Semibold)
    local note = value(row.note)
    if note then Style.text(note, 12, C.Ink3, F.Regular) end
    Style.rect(nil, 1, C.Line3)
    for _, column in ipairs(value(row.columns) or {}) do cut(column[1], column[2], 11, C.Ink3, F.Medium) end
    Gui:endContainer()
end

---A line of words between the rows.
---@param row MenuRow
---@param height number
local function words(row, height)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(height)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cutText(value(row.label), 13, C.Ink3, F.Regular)
    Gui:endContainer()
end

---@private
---@param row MenuRow
---@param keys PageKeys
---@param height number
function MenuRows:row(row, keys, height)
    Gui:beginStackContainer()
    Gui:setFixedHeight(height)
    local over = PageKit.mouseIn()
    if over and (keys.mouseMoved or Style.pressed()) then self.picked = row end
    local picked = self.picked == row
    if picked then
        Gui:setBackgroundColor(C.HoloDim)
        Style.rect(3, height, C.Holo)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(20, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local ink = usable(row) and (picked and C.Ink or C.Ink2) or C.Ink3
    if row.lead then
        row:lead()
    elseif row.labelWidth then
        cut(value(row.label), row.labelWidth, 15, ink, F.Medium)
    else
        Style.text(value(row.label), 15, ink, F.Medium)
    end
    if row.changed and row.changed() then Style.rect(6, 6, C.Warn) end
    local note = value(row.note)
    if note then Style.text(note, 12, C.Ink3, F.Regular) end
    Style.fill()
    for _, cell in ipairs(row.cells or {}) do
        cut(value(cell.text), cell.width, cell.size or 13, value(cell.ink) or C.Ink3, cell.face or F.Regular)
    end
    self:control(row)
    Gui:endContainer()
    Gui:endContainer()
end

---@private
---@param row MenuRow
---@param keys PageKeys
---@param height number
function MenuRows:line(row, keys, height)
    if row.kind == "section" then
        section(row, height)
    elseif row.kind == "note" then
        words(row, height)
    else
        self:row(row, keys, height)
    end
end

---Draws the rows in what is left of the page's column.
---@param rows MenuRow[]
---@param keys PageKeys
function MenuRows:draw(rows, keys)
    self:refresh(rows)
    self.check = nil
    local pinned = 0
    while self.pins and self.shown[pinned + 1] and self.shown[pinned + 1].pinned do pinned = pinned + 1 end
    self.pinnedCount = pinned
    self:follow(keys)
    for i = 1, pinned do self:line(self.shown[i], keys, ROW_H) end
    if pinned > 0 then Style.rule(C.Line) end
    local height = self.rowHeight or ROW_H
    local first, last = Style.beginList(self.id, #self.shown - pinned, height)
    for i = first, last do self:line(self.shown[pinned + i], keys, height) end
    Style.endList(self.id)
end

---What a row is by default, as its control says it.
---@param row MenuRow
---@return string|nil
local function defaultText(row)
    local default = value(row.default)
    if default == nil then return nil end
    if row.kind == "toggle" then return default and "On" or "Off" end
    if row.kind == "choice" then return value(row.options)[default] end
    return row.format and row.format(default) or tostring(default)
end

---Adds what the picked row is for.
---@param width number
function MenuRows:help(width)
    local row = self.picked
    if not row then return end
    local check = self.check or self.foot
    if check then
        PageKit.about(width, check.label, check.help)
        return
    end
    local default = defaultText(row)
    PageKit.about(width, value(row.label), value(row.help), default and "Default: " .. default, row.picture)
end

---Closes what is open; the page starts over at its first row next.
function MenuRows:close()
    self.open, self.picked, self.check, self.foot = nil, nil, nil, nil
    Style.resetList(self.id)
end

return MenuRows
