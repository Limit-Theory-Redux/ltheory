-- The dialog that imports a HUD, over Settings > HUD (see HudShare). From:
-- the files in the HUD folder, text pasted from the clipboard, or a .toml
-- file dropped on the game window; each listed with what it holds. Take:
-- what the HUD picked holds, each mode as its layout in miniature with a
-- choice (Replace yours, when you have a mode of that name; Add; Skip), and
-- its switching (Replace, Add, Skip); or Replace your HUD, which takes all of
-- it. What reading it left out is listed. Import makes the changes and
-- closes; like the rest of Settings, Back undoes them and Save writes
-- hud.toml.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudShare = require("UI.HmGui.Components.Hud.HudShare")
local Draw = require("UI.HmGui.Views.MainMenu.HudShareDraw")
local C = MenuStyle.color
local widget = Common.widget

local HudImportDialog = {}

-- The panel and its parts, in design pixels; its height follows the rows taken
local X, W, BAND, LEFT, FIELD_X = 450, 1020, 78, 33, 200
local FROM_Y, FILE_ROWS, FILE_H = 98, 5, 36
local LIST_W = W - LEFT - FIELD_X - 44
local PASTE_Y, FOLDER_Y, TAKE_Y = 290, 334, 378
local ROWS_TOP, ROW_H, VISIBLE_ROWS = 430, 58, 6
local THUMB_W, SEG_W = 88, 330
local NOTE_H, MAX_NOTES = 26, 2
local BUTTON_W, BUTTON_H = 180, 44

local MODE_CHOICES = { "replace", "add", "skip" } -- a mode you have one of
local NEW_CHOICES = { "add", "skip" }             -- a mode you don't have
local SWITCHING_CHOICES = { "replace", "add", "skip" }
local WORDS = { replace = "Replace", add = "Add", skip = "Skip" }

-- The dialog's state: `entries`, what From lists (pasted text and a dropped
-- file first, then the HUD folder's files), each { name, path or text,
-- import }; `selected`, the entry picked; `import` and `problem`, what reading
-- it gave; `choices` for it; `offset` and `rowOffset`, how far the lists are
-- scrolled.
local d = { open = false }

-- OPENING AND PICKING

---Opens the dialog on the HUD folder's files, the first HUD among them picked.
function HudImportDialog.open()
    d = { open = true, entries = HudShare.files(), offset = 0, rowOffset = 0 }
    for i, entry in ipairs(d.entries) do
        if entry.import then
            HudImportDialog.pick(i)
            break
        end
    end
end

---Whether the dialog is open.
---@return boolean
function HudImportDialog.isOpen()
    return d.open
end

function HudImportDialog.close()
    d.open = false
end

---What From lists (read-only).
---@return HudShareFile[]
function HudImportDialog.entries()
    return d.entries or {}
end

---Picks From's `index`th entry, as clicking it does: takes what reading it
---gave (logging what it leaves out) and sets the choices as `HudShare.choices` does.
---@param index integer
function HudImportDialog.pick(index)
    local entry = d.open and d.entries[index]
    if not entry then return end
    d.import, d.problem = entry.import, entry.problem
    for _, note in ipairs(d.import and d.import.notes or {}) do Log.Warn("%s: %s", entry.name, note) end
    d.selected, d.rowOffset = index, 0
    d.choices = d.import and HudShare.choices(d.import) or nil
end

---Puts `entry` first in From (instead of an earlier one of its `kind`) and picks it.
local function useEntry(entry)
    for i = #d.entries, 1, -1 do
        if d.entries[i].kind == entry.kind then table.remove(d.entries, i) end
    end
    table.insert(d.entries, 1, entry)
    d.offset = 0
    HudImportDialog.pick(1)
end

---Reads `text` as a HUD, as Paste text does with the clipboard's.
---@param text string
function HudImportDialog.useText(text)
    if not d.open then return end
    local import, problem = HudShare.read(text, "pasted text", true)
    useEntry({ kind = "text", name = "Pasted text", import = import, problem = problem })
end

---Reads the file at `path` as a HUD, as dropping it on the window does.
---@param path string
function HudImportDialog.useFile(path)
    if not d.open then return end
    local name = path:match("[^/\\]+$") or path
    local import, problem = HudShare.readFile(path, true)
    useEntry({ kind = "drop", name = "Dropped: " .. name, path = path, import = import, problem = problem })
end

---The HUD picked, as read, or nil and why when there is none or it can't be used.
---@return HudShareImport|nil
---@return string|nil problem
function HudImportDialog.picked()
    return d.import, d.problem
end

---What Import will do for the HUD picked (read-only; change it with the setters).
---@return HudShareChoices|nil
function HudImportDialog.choices()
    return d.choices
end

---Replace your HUD (true) or Add to your HUD.
---@param on boolean
function HudImportDialog.setWhole(on)
    if d.choices then d.choices.whole = on == true end
end

---What happens to the picked HUD's mode `id`: "replace" (when you have a mode
---of its name), "add" or "skip".
---@param id string
---@param choice string
function HudImportDialog.setMode(id, choice)
    if not (d.choices and d.choices.modes[id]) then return end
    if choice == "replace" and not HudShare.yours(d.import, id) then return end
    if WORDS[choice] then d.choices.modes[id] = choice end
end

---What happens to the picked HUD's switching: "replace", "add" or "skip".
---@param choice string
function HudImportDialog.setSwitching(choice)
    if d.choices and d.import.switching and WORDS[choice] then d.choices.switching = choice end
end

---Why Import can't be pressed, in words, or nil.
---@return string|nil
function HudImportDialog.problem()
    if not d.open then return nil end
    if not d.import then return d.problem or "Pick a HUD to import." end
    return HudShare.problem(d.import, d.choices)
end

---What Import does: imports the HUD picked as the choices say and closes.
---Returns whether it did.
---@return boolean
function HudImportDialog.import()
    if HudImportDialog.problem() then return false end
    if not HudShare.import(d.import, d.choices) then return false end
    d.open = false
    return true
end

-- WORDS

local function summary(import)
    if not import then return "not a HUD this game can read" end
    local words = Draw.count(#import.profile.order, "mode")
    if import.switching then words = words .. " and " .. Draw.count(#import.profile.rules, "rule") end
    return words
end

local function capital(text)
    return text:sub(1, 1):upper() .. text:sub(2)
end

-- WIDGETS (made once; a y that follows the rows is set before each render)

local pasteButton = UIComponent.MenuButton {
    x = FIELD_X, y = PASTE_Y, w = 170, h = 38, size = 21, title = "Paste text",
    toolTip = "Reads the clipboard's text as a HUD: an export copied as text, or a hud.toml.",
    callback = function() HudImportDialog.useText(ffi.string(Gui:clipboardText())) end,
}

local cancelArgs = {
    x = W - LEFT - 2 * BUTTON_W - 16, y = 0, w = BUTTON_W, h = BUTTON_H, size = 24, title = "Cancel",
    callback = HudImportDialog.close,
}
local importArgs = {
    x = W - LEFT - BUTTON_W, y = 0, w = BUTTON_W, h = BUTTON_H, size = 24, style = "go", title = "Import",
    enabled = function() return HudImportDialog.problem() == nil end,
    toolTip = function() return HudImportDialog.problem() or "Makes the changes. Back in Settings undoes them." end,
    callback = HudImportDialog.import,
}
local cancelButton, importButton = UIComponent.MenuButton(cancelArgs), UIComponent.MenuButton(importArgs)

-- DRAWING

---The rows Take lists for the HUD picked: its modes, then its switching.
local function takeRows()
    local rows = {}
    if not d.import then return rows end
    for _, id in ipairs(d.import.profile.order) do rows[#rows + 1] = { id = id } end
    if d.import.switching then rows[#rows + 1] = { switching = true } end
    return rows
end

---The y of each part below Take's rows, and the panel's height.
local function layout()
    local shown = math.min(VISIBLE_ROWS, #takeRows())
    local y = { notes = d.import and ROWS_TOP + shown * ROW_H + 4 or TAKE_Y + 44 }
    local notes = d.import and #d.import.notes or 0
    local noteLines = math.min(MAX_NOTES, notes) + (notes > MAX_NOTES and 1 or 0)
    y.status = y.notes + noteLines * NOTE_H + 10
    y.buttons = y.status + 40
    y.h = y.buttons + BUTTON_H + 30
    return y
end

---From's list: its entries, the one picked filled, scrolled by `offset`.
local function fromList(ctx)
    MenuStyle.beginAt(ctx, FIELD_X, FROM_Y, LIST_W, FILE_ROWS * FILE_H + 4)
    Gui:setBackgroundColor(C.arrowBox)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.buttonBorder)
    Gui:endContainer()
    if #d.entries == 0 then
        Draw.label(ctx, FIELD_X + 14, FROM_Y + 4, "The HUD folder has no files yet: export a HUD, or paste one.", 19,
            C.dim, FILE_H, "regular")
    end
    for row = 1, FILE_ROWS do
        local i = d.offset + row
        local entry = d.entries[i]
        if not entry then break end
        local y, on = FROM_Y + 2 + (row - 1) * FILE_H, i == d.selected
        if Draw.box(ctx, FIELD_X + 2, y, LIST_W - 4, FILE_H, on and C.listSelected or C.arrowBox,
                C.listHover, nil, true) then
            HudImportDialog.pick(i)
        end
        Draw.label(ctx, FIELD_X + 14, y, entry.name, 21, entry.import and C.text or C.dim, FILE_H, "regular")
        Draw.label(ctx, FIELD_X + 14, y, summary(entry.import), 17, C.dim, FILE_H, "regular", LIST_W - 28,
            AlignHorizontal.Right)
    end
    if #d.entries > FILE_ROWS then
        d.offset = Draw.scroll(ctx, FIELD_X + LIST_W + 10, FROM_Y, d.offset, FILE_ROWS, #d.entries)
    end
end

---@class HudTakeRow
---@field items table[]|nil the mode's items, for its thumbnail (nil: none)
---@field icon string|nil the mode's icon (nil: none)
---@field name string
---@field note string
---@field values string[] its choices
---@field chosen string the one chosen
---@field enabled boolean
---@field set fun(value: string) takes a choice

---A row of Take at height `y`: a thumbnail (or none), an icon, a name and a note, and its choices.
---@param row HudTakeRow
local function takeRow(ctx, y, row)
    local textX, ink = FIELD_X, row.enabled and C.text or C.dim
    if row.items then
        Draw.layout(ctx, FIELD_X, y + 4, THUMB_W, row.items)
        textX = FIELD_X + THUMB_W + 12
    end
    if row.icon then
        MenuStyle.beginAt(ctx, textX, y + 2, 24, 30)
        HudModeIcons.draw(row.icon, 12, 15, 20, ink)
        Gui:endContainer()
        textX = textX + 30
    end
    Draw.label(ctx, textX, y + 2, row.name, 21, ink, 30, "regular")
    Draw.label(ctx, textX, y + 28, row.note, 16, C.dim, 24, "regular")
    local words, index = {}, 1
    for i, value in ipairs(row.values) do
        words[i] = WORDS[value]
        if value == row.chosen then index = i end
    end
    local clicked = Draw.segmented(ctx, W - LEFT - 44 - SEG_W, y + 11, SEG_W, 36, words, index, row.enabled)
    if clicked then row.set(row.values[clicked]) end
end

---Take's row `r` (one of `takeRows`) at height `y`: the switching, or a mode.
local function takeRowOf(ctx, r, y, whole)
    local import = d.import
    if r.switching then
        local note = Draw.count(#import.profile.rules, "rule") .. ", "
            .. Draw.count(#import.profile.conditions, "condition")
        takeRow(ctx, y, { name = "Switching", note = note, values = SWITCHING_CHOICES,
            chosen = d.choices.switching, enabled = not whole, set = HudImportDialog.setSwitching })
        return
    end
    local mode, own = import.profile.modes[r.id], HudShare.yours(import, r.id)
    takeRow(ctx, y, {
        items = mode.items, icon = mode.icon, name = mode.name, note = own and "you have one" or "new",
        values = own and MODE_CHOICES or NEW_CHOICES, chosen = d.choices.modes[r.id], enabled = not whole,
        set = function(choice) HudImportDialog.setMode(r.id, choice) end,
    })
end

---Take's first line: Add to your HUD or Replace your HUD, and what that takes.
local function takeWhole(ctx, whole)
    local clicked = Draw.segmented(ctx, FIELD_X, TAKE_Y, 420, 40, { "Add to your HUD", "Replace your HUD" },
        whole and 2 or 1, true)
    if clicked then HudImportDialog.setWhole(clicked == 2) end
    local about = whole and "Your modes and rules become its own." or d.import.name .. ": " .. summary(d.import)
    Draw.label(ctx, FIELD_X + 436, TAKE_Y, about, 18, C.dim, 40, "regular")
end

---Take: Add to your HUD or Replace your HUD, then a row for each mode and the switching.
local function take(ctx)
    Draw.label(ctx, LEFT, TAKE_Y, "Take", 26)
    if not d.import then
        local text = d.problem and capital(d.problem) or "Pick a file, paste text or drop a .toml file on the window."
        Draw.label(ctx, FIELD_X, TAKE_Y, text, 19, d.problem and Draw.BAD or C.dim, 40, "regular")
        return
    end
    local whole = d.choices.whole
    takeWhole(ctx, whole)
    local rows = takeRows()
    for row = 1, VISIBLE_ROWS do
        local r = rows[d.rowOffset + row]
        if not r then break end
        takeRowOf(ctx, r, ROWS_TOP + (row - 1) * ROW_H, whole)
    end
    if #rows > VISIBLE_ROWS then
        d.rowOffset = Draw.scroll(ctx, W - LEFT - 30, ROWS_TOP + 8, d.rowOffset, VISIBLE_ROWS, #rows)
    end
end

---What reading the HUD left out: the first few, and how many more.
local function notes(ctx, y)
    local list = d.import and d.import.notes or {}
    for i = 1, math.min(MAX_NOTES, #list) do
        Draw.label(ctx, FIELD_X, y + (i - 1) * NOTE_H, capital(list[i]), 17, Draw.NOTE, NOTE_H, "regular")
    end
    if #list > MAX_NOTES then
        Draw.label(ctx, FIELD_X, y + MAX_NOTES * NOTE_H, "And " .. (#list - MAX_NOTES) .. " more: see the log.", 17,
            Draw.NOTE, NOTE_H, "regular")
    end
end

local function renderAt(w, args, y, ctx)
    args.y = y
    w:render(ctx)
end

local function render(ctx)
    local y = layout()
    Draw.label(ctx, LEFT, FROM_Y, "From", 26)
    fromList(ctx)
    pasteButton:render(ctx)
    Draw.label(ctx, FIELD_X + 186, PASTE_Y, "or drop a .toml file on the game window", 19, C.dim, 38, "regular")
    Draw.label(ctx, FIELD_X, FOLDER_Y, "The HUD folder: " .. HudShare.shownPath(HudShare.folder()), 17, C.dim, 30,
        "regular")
    take(ctx)
    notes(ctx, y.notes)
    local problem = d.import and HudImportDialog.problem()
    local off = d.import and not problem and HudShare.offSwitcher(d.import, d.choices) or 0
    local status = problem or off > 0
        and "The quick switcher is full: " .. Draw.count(off, "added mode") .. " won't be on it."
        or "Back in Settings undoes an import; Save writes hud.toml."
    Draw.label(ctx, LEFT, y.status, status, 18, problem and Draw.BAD or C.dim, 30, "regular")
    renderAt(cancelButton, cancelArgs, y.buttons, ctx)
    renderAt(importButton, importArgs, y.buttons, ctx)
end

local panelArgs = {
    x = X, y = 0, w = W, h = 0, band = BAND,
    contents = {
        UIComponent.MenuLabel { x = LEFT, y = 14, h = 50, size = 36, text = "IMPORT HUD", color = C.text },
        UIComponent.MenuClose { x = W - 54, y = 14, callback = HudImportDialog.close },
        widget(function(self, ctx) render(ctx) end),
    },
}
local overlay = UIComponent.MenuOverlay {
    visible = function() return d.open end,
    contents = { UIComponent.MenuPanel(panelArgs) },
}

--- The dialog, to add to the screen's contents (after what it covers). While
--- it's open, a file dropped on the window is read as a HUD.
HudImportDialog.widget = widget(function(self, ctx)
    if not d.open then return end
    local dropped = Input:dragAndDrop():getDroppedFile() -- a C string, NULL when nothing was dropped
    if dropped ~= nil then HudImportDialog.useFile(ffi.string(dropped)) end
    local y = layout()
    panelArgs.h = y.h
    panelArgs.y = math.max(20, math.floor((1080 - y.h) / 2))
    overlay:render(ctx)
end)

return HudImportDialog
