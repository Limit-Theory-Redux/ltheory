-- The dialog that adds one of the HUD's modes or edits one, over Settings >
-- HUD. A mode has a name, an icon (one of HudModeIcons') and whether it's on
-- the quick switcher; a new one also starts from a mode (a copy of what it
-- shows and where), or with every element hidden or shown. OK (Create, for a
-- new mode) keeps the changes, unless the name has a problem; Cancel drops
-- them. Delete takes the mode out, unless a rule or Otherwise uses it, or it's
-- the only mode (`HudProfile.whyKeepMode`).

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local C = MenuStyle.color
local widget = Common.widget

local HudModeDialog = {}

-- The panels on the screen (a new mode's is taller) and their parts, in design pixels
local X, W, BAND = 560, 800, 78
local NEW_Y, NEW_H, EDIT_Y, EDIT_H = 150, 700, 200, 580
local LEFT, FIELD_X = 33, 240
local FIELD_W = W - LEFT - FIELD_X
local NAME_Y, PROBLEM_Y, ICON_Y = 98, 146, 184
local CELL, GAP, PER_ROW = 64, 10, 7
local AFTER_ICONS = ICON_Y + 2 * (CELL + GAP) + 16 -- under two rows of icons
local BUTTON_W, BUTTON_H = 156, 44

local BAD = Color(0.96, 0.45, 0.40, 1.00)

-- What the dialog edits: the mode's `id` (nil: a new mode), its `name`, `icon`
-- and `switcher`, a new mode's `from`, and `done`, called with a new mode's id.
local d = { open = false }

-- OPENING AND CLOSING

---A name no mode has yet: "New mode", else "New mode 2", "New mode 3"...
local function freeName()
    local name, n = "New mode", 1
    while HudProfile.modeNameProblem(name) do
        n = n + 1
        name = "New mode " .. n
    end
    return name
end

---Opens the dialog on a new mode that starts as mode `from` shows (its id, or
---"hidden" or "always"; default: the first mode). Create calls `done(id)`.
---@param from string|nil
---@param done fun(id: string)|nil
function HudModeDialog.newMode(from, done)
    d = {
        open = true, name = freeName(), icon = HudModeIcons.DEFAULT, from = from or HudProfile.modeIds()[1],
        switcher = #HudProfile.switcherModes() < HudProfile.MAX_SWITCHER, done = done,
    }
end

---Opens the dialog on mode `id` (nothing happens when there is no such mode).
---@param id string
function HudModeDialog.editMode(id)
    local mode = HudProfile.mode(id)
    if not mode then return end
    d = { open = true, id = id, name = mode.name, icon = mode.icon, switcher = mode.switcher }
end

---Whether the dialog is open.
---@return boolean
function HudModeDialog.isOpen()
    return d.open
end

function HudModeDialog.close()
    d.open = false
end

---What's wrong with the mode as it stands, or nil: the name's problem.
---@return string|nil
function HudModeDialog.problem()
    if not d.open then return nil end
    if not d.id and not HudProfile.canAddMode() then
        return "A HUD has at most " .. HudProfile.MAX_MODES .. " modes."
    end
    return HudProfile.modeNameProblem(d.name, d.id)
end

local function canKeep()
    return HudModeDialog.problem() == nil
end

---Whether the mode can be on the quick switcher: it is now, or the switcher has room.
local function switcherRoom()
    if d.id then return HudProfile.canBeOnSwitcher(d.id) end
    return #HudProfile.switcherModes() < HudProfile.MAX_SWITCHER
end

local function keep()
    if d.id then
        HudProfile.editMode(d.id, d.name, d.icon)
        HudProfile.setOnSwitcher(d.id, d.switcher)
        d.open = false
        return
    end
    local id = HudProfile.addMode(d.name, d.icon, d.from, d.switcher)
    d.open = false
    if id and d.done then d.done(id) end
end

---Sets the mode's name, as typing in its name field does.
---@param name string
function HudModeDialog.setName(name)
    if d.open then d.name = name end
end

---Sets the mode's icon, as clicking one does.
---@param icon string
function HudModeDialog.setIcon(icon)
    if d.open and HudModeIcons.has(icon) then d.icon = icon end
end

---Sets what a new mode starts from: a mode's id, "hidden" or "always".
---@param from string
function HudModeDialog.setFrom(from)
    if d.open then d.from = from end
end

---Puts the mode on the quick switcher or takes it off (while it has room).
---@param on boolean
function HudModeDialog.setSwitcher(on)
    if d.open and (not on or switcherRoom()) then d.switcher = on == true end
end

---What OK (Create) does: keeps the changes and closes, unless the name has a
---problem. Returns whether it kept them.
---@return boolean
function HudModeDialog.ok()
    if not (d.open and canKeep()) then return false end
    keep()
    return true
end

---What Delete does: takes the mode out and closes, unless it's a new mode or
---`HudProfile.whyKeepMode` says why not. Returns whether it did.
---@return boolean
function HudModeDialog.delete()
    if not (d.open and d.id) then return false end
    if HudProfile.removeMode(d.id) then d.open = false end
    return not d.open
end

-- WIDGETS (made once; a y that differs between the panels is set before each render)

local Button, Checkbox, Dropdown = UIComponent.MenuButton, UIComponent.MenuCheckbox, UIComponent.MenuDropdown

local function label(ctx, x, y, text, size, color, h, font)
    MenuStyle.beginAt(ctx, x, y)
    Gui:setFixedHeight(h or 40)
    Gui:text(text, MenuStyle.fontOf(font or "light", size), color or C.label)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

local function paragraph(ctx, x, y, w, text)
    MenuStyle.beginAt(ctx, x, y, w, 90)
    Gui:text(text, MenuStyle.fontOf("regular", 19), C.dim)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMaxWidth(w)
    Gui:setTextWrap(true)
    Gui:setTextAlign(AlignHorizontal.Left)
    Gui:endContainer()
end

local function renderAt(w, args, y, ctx)
    args.y = y
    w:render(ctx)
end

local nameField = UIComponent.MenuTextField {
    x = FIELD_X, y = NAME_Y, w = FIELD_W, h = 44, size = 24,
    toolTip = "The mode's name, as Settings and the quick switcher show it.",
    get = function() return d.name or "" end,
    set = HudModeDialog.setName,
}

---The icons a mode can have, in rows of PER_ROW: the mode's is filled blue.
local iconGrid = widget(function(self, ctx)
    for i, name in ipairs(HudModeIcons.NAMES) do
        local x = FIELD_X + (i - 1) % PER_ROW * (CELL + GAP)
        local y = ICON_Y + math.floor((i - 1) / PER_ROW) * (CELL + GAP)
        MenuStyle.beginAt(ctx, x, y, CELL, CELL)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        local chosen = name == d.icon
        if chosen then
            Gui:setBackgroundColor(hover and C.fillHover or C.fill)
        else
            Gui:setBackgroundColor(hover and C.fieldHover or C.field)
            Gui:setBorderWidth(2)
            Gui:setBorderColor(C.fieldBorder)
        end
        HudModeIcons.draw(name, CELL / 2, CELL / 2, 38, chosen and C.fieldText or C.text)
        Gui:endContainer()
        if hover and not chosen and MenuStyle.clicked() then
            MenuStyle.playClick()
            HudModeDialog.setIcon(name)
        end
    end
end)

---What a new mode can start from: the modes' ids, then every element hidden or shown.
local function fromChoices()
    local ids = {}
    for i, id in ipairs(HudProfile.modeIds()) do ids[i] = id end
    ids[#ids + 1], ids[#ids + 2] = "hidden", "always"
    return ids
end

local fromDropdown = Dropdown {
    x = FIELD_X, y = AFTER_ICONS, w = 420, size = 24, maxRows = 9,
    toolTip = "What each element shows in the new mode at first, and where.\n"
        .. "Change it in the table after.",
    selections = function()
        local list = {}
        for i, id in ipairs(fromChoices()) do
            local mode = HudProfile.mode(id)
            list[i] = mode and "A copy of " .. mode.name or id == "hidden" and "Nothing shown" or "Everything shown"
        end
        return list
    end,
    getIndex = function()
        for i, id in ipairs(fromChoices()) do
            if id == d.from then return i end
        end
        return 0
    end,
    setIndex = function(i) HudModeDialog.setFrom(fromChoices()[i]) end,
}

local switcherArgs = {
    x = FIELD_X, y = 0,
    toolTip = function()
        return switcherRoom() and "On the quick switcher: hold H in flight for a wheel of its modes."
            or "The quick switcher holds " .. HudProfile.MAX_SWITCHER .. " modes: take one off it first."
    end,
    enabled = switcherRoom,
    get = function() return d.switcher end,
    set = HudModeDialog.setSwitcher,
}
local switcherBox = Checkbox(switcherArgs)

local cancelArgs = {
    x = W - LEFT - BUTTON_W - 16 - BUTTON_W, y = 0, w = BUTTON_W, h = BUTTON_H, size = 24, title = "Cancel",
    callback = HudModeDialog.close,
}
local okArgs = {
    x = W - LEFT - BUTTON_W, y = 0, w = BUTTON_W, h = BUTTON_H, size = 24, style = "go",
    title = function() return d.id and "OK" or "Create" end,
    enabled = canKeep,
    toolTip = function() return HudModeDialog.problem() or (d.id and "Keeps the changes." or "Adds the mode.") end,
    callback = HudModeDialog.ok,
}
local deleteArgs = {
    x = LEFT, y = 0, w = 230, h = BUTTON_H, size = 24, title = "Delete mode",
    enabled = function() return d.id ~= nil and HudProfile.whyKeepMode(d.id) == nil end,
    toolTip = function() return d.id and HudProfile.whyKeepMode(d.id) or "Takes this mode out of the HUD." end,
    callback = HudModeDialog.delete,
}
local cancelButton, okButton, deleteButton = Button(cancelArgs), Button(okArgs), Button(deleteArgs)

-- DRAWING

---The name, its problem and the icons: the top of both panels.
local function renderTop(ctx)
    label(ctx, LEFT, NAME_Y + 2, "Name", 26)
    nameField:render(ctx)
    local problem = HudModeDialog.problem()
    if problem then label(ctx, FIELD_X, PROBLEM_Y, problem, 18, BAD, 30, "regular") end
    label(ctx, LEFT, ICON_Y + 12, "Icon", 26)
    iconGrid:render(ctx)
end

local function renderSwitcher(ctx, y)
    label(ctx, LEFT, y, "Quick switcher", 26)
    renderAt(switcherBox, switcherArgs, y, ctx)
    local text = switcherRoom() and "On the wheel (hold H in flight)"
        or "The wheel is full: " .. HudProfile.MAX_SWITCHER .. " modes"
    label(ctx, FIELD_X + 52, y, text, 22, switcherRoom() and C.text or C.dim)
end

local function renderButtons(ctx, y)
    renderAt(cancelButton, cancelArgs, y, ctx)
    renderAt(okButton, okArgs, y, ctx)
end

local function renderNew(ctx)
    renderTop(ctx)
    label(ctx, LEFT, AFTER_ICONS, "Start from", 26)
    label(ctx, FIELD_X, AFTER_ICONS + 46, "What each element shows at first. Change it in the table after.", 18,
        C.dim, 30, "regular")
    local switcherY = AFTER_ICONS + 96
    renderSwitcher(ctx, switcherY)
    paragraph(ctx, LEFT, switcherY + 70, W - 2 * LEFT, "Your mode is a mode like the others: set what it shows "
        .. "in the table. To have the HUD switch to it by itself, add a rule for it on the Switching page.")
    renderButtons(ctx, NEW_H - 76)
    fromDropdown:render(ctx) -- last: its list opens over what's below it
end

local function renderEdit(ctx)
    renderTop(ctx)
    renderSwitcher(ctx, AFTER_ICONS)
    local why = HudProfile.whyKeepMode(d.id)
    if why then label(ctx, LEFT, EDIT_H - 76 - 44, why, 18, C.dim, 30, "regular") end
    renderAt(deleteButton, deleteArgs, EDIT_H - 76, ctx)
    renderButtons(ctx, EDIT_H - 76)
end

local function panel(y, h, title, render)
    return UIComponent.MenuPanel {
        x = X, y = y, w = W, h = h, band = BAND,
        contents = {
            UIComponent.MenuLabel { x = LEFT, y = 14, h = 50, size = 36, text = title, color = C.text },
            UIComponent.MenuClose { x = W - 54, y = 14, callback = HudModeDialog.close },
            widget(function(self, ctx) render(ctx) end),
        },
    }
end

local newOverlay = UIComponent.MenuOverlay {
    visible = function() return d.open and d.id == nil end,
    contents = { panel(NEW_Y, NEW_H, "NEW MODE", renderNew) },
}
local editOverlay = UIComponent.MenuOverlay {
    visible = function() return d.open and d.id ~= nil end,
    contents = { panel(EDIT_Y, EDIT_H, "EDIT MODE", renderEdit) },
}

--- The dialog, to add to the screen's contents (after what it covers).
HudModeDialog.widget = widget(function(self, ctx)
    newOverlay:render(ctx)
    editOverlay:render(ctx)
end)

return HudModeDialog
