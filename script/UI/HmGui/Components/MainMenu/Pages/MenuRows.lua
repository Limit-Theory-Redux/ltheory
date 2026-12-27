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
---@field kind "section"|"toggle"|"choice"|"slider"|"checks"|"button"|"custom"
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
---@field run fun()|nil button
---@field draw fun(row: MenuRow)|nil custom: adds its control
---@field picture fun(width: number)|nil adds a picture of what it changes, `width` wide, under the help

---A page's rows: they scroll when there are more than fit, the arrow keys pick one and change it, Space
---switches a toggle and opens a choice's list, and the picked one is what the page's help is about.
---@class MenuRows
---@field id string
---@field picked MenuRow|nil
---@overload fun(self: MenuRows, id: string): MenuRows class internal
---@overload fun(id: string): MenuRows class external
local MenuRows = Class("MenuRows", function(self, id)
    self.id = id
    self.shown = {}
    self.picked = nil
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

---@param rows MenuRow[]
---@private
function MenuRows:refresh(rows)
    local shown, pickedShows, first = self.shown, false, nil
    for i = #shown, 1, -1 do shown[i] = nil end
    for _, row in ipairs(rows) do
        if not row.visible or row.visible() then
            shown[#shown + 1] = row
            if row.kind ~= "section" then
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
        local count = #value(row.options)
        row.set(max(1, min(count, (row.get() or 1) + by)))
    elseif row.kind == "slider" then
        row.set(max(row.min, min(row.max, row.get() + by * row.step)))
    elseif row.kind == "button" and by > 0 then
        row.run()
    end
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
        while self.shown[to] and self.shown[to].kind == "section" do to = to + by end
        if self.shown[to] then
            self.picked, self.open = self.shown[to], nil
            -- (with its section's name when it is the first of it)
            Style.showRow(self.id, by < 0 and max(1, to - 1) or to)
            Style.showRow(self.id, to)
        end
    end
    local turn = (keys.right and 1 or 0) - (keys.left and 1 or 0)
    local row = self.picked
    if not row then return end
    if turn ~= 0 then change(row, turn) end
    if keys.space and usable(row) then
        if row.kind == "toggle" then row.set(not row.get()) elseif row.kind == "choice" then
            self.open, self.justOpened = row, true
        end
    end
end

------------------------------------------------------------------------------
-- Controls

---@param row MenuRow
local function toggle(row)
    if not usable(row) then
        Style.text(row.get() and "On" or "Off", 14, C.Ink3, F.Medium)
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

---The names of an open choice, on a layer of its own under the field.
---@private
---@param row MenuRow
---@param options string[]
function MenuRows:list(row, options)
    local index, picked = row.get(), nil
    PageKit.coverPage()
    Gui:beginLayerBelow()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(1, 4)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    for first = 1, #options, LIST_ROWS do
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMinWidth(CHOICE_W - 4)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        for i = first, min(#options, first + LIST_ROWS - 1) do
            Gui:beginStackContainer()
            Gui:setFixedHeight(LIST_ROW_H)
            local hover = Style.hover()
            if hover then Gui:setBackgroundColor(C.Raise) elseif i == index then Gui:setBackgroundColor(C.HoloDim) end
            Style.text(options[i], 14, i == index and C.Cyan or C.Ink, F.Medium)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(14, 0, 14, 0)
            Gui:endContainer()
            if hover and Style.pressed() then picked = i end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endLayer()
    if picked then
        MenuStyle.playClick()
        row.set(picked)
    end
    -- (the press of the key that opened it is still there in its first frame)
    if self.justOpened then
        self.justOpened = false
        return
    end
    -- (the page's keys are the list's while it is open)
    if Input:isPressed(Button.KeyboardUp) then change(row, -1) end
    if Input:isPressed(Button.KeyboardDown) then change(row, 1) end
    if Style.pressed() or Input:isPressed(Button.KeyboardEscape) or Input:isPressed(Button.KeyboardEnter)
        or Input:isPressed(Button.KeyboardSpace) or Input:isPressed(Button.GamepadEast) then
        self.open = nil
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

---@private
---@param row MenuRow
function MenuRows:choice(row)
    local options, index, on = value(row.options), row.get(), usable(row)
    local wasOpen = self.open == row
    MenuRows.beginField(wasOpen)
    if stepButton("\u{f053}", on and (index or 1) > 1) then change(row, -1) end
    Gui:beginStackContainer()
    Gui:setFixedSize(CHOICE_W - 2 * CHOICE_H - 2, CHOICE_H)
    local hover = on and Style.hover()
    Style.text(options[index] or "–", 14, on and (hover and C.Cyan or C.Ink) or C.Ink3, F.Medium)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setMaxWidth(CHOICE_W - 2 * CHOICE_H - 10)
    Gui:endContainer()
    if stepButton("\u{f054}", on and (index or 0) < #options) then change(row, 1) end
    Gui:endContainer()
    if wasOpen then
        self:list(row, options)
    elseif hover and Style.pressed() then
        MenuStyle.playClick()
        self.open = row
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

---@param row MenuRow
local function section(row)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(20, 0)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(value(row.label):upper(), 11, C.Ink3, F.Semibold)
    Style.rect(nil, 1, C.Line3)
    Gui:endContainer()
end

---@private
---@param row MenuRow
---@param keys PageKeys
function MenuRows:row(row, keys)
    Gui:beginStackContainer()
    Gui:setFixedHeight(ROW_H)
    local over = PageKit.mouseIn()
    if over and (keys.mouseMoved or Style.pressed()) then self.picked = row end
    local picked = self.picked == row
    if picked then
        Gui:setBackgroundColor(C.HoloDim)
        Style.rect(3, ROW_H, C.Holo)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(20, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(value(row.label), 15, usable(row) and (picked and C.Ink or C.Ink2) or C.Ink3, F.Medium)
    if row.changed and row.changed() then Style.rect(6, 6, C.Warn) end
    Style.fill()
    self:control(row)
    Gui:endContainer()
    Gui:endContainer()
end

---Draws the rows in what is left of the page's column.
---@param rows MenuRow[]
---@param keys PageKeys
function MenuRows:draw(rows, keys)
    self:refresh(rows)
    self.check = nil
    self:follow(keys)
    local first, last = Style.beginList(self.id, #self.shown, ROW_H)
    for i = first, last do
        local row = self.shown[i]
        if row.kind == "section" then section(row) else self:row(row, keys) end
    end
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
    local check = self.check
    if check then
        PageKit.about(width, check.label, check.help)
        return
    end
    local default = defaultText(row)
    PageKit.about(width, value(row.label), value(row.help), default and "Default: " .. default, row.picture)
end

---Closes what is open; the page starts over at its first row next.
function MenuRows:close()
    self.open, self.picked = nil, nil
    Style.resetList(self.id)
end

return MenuRows
