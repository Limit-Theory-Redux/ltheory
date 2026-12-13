-- The dialog that exports the HUD, over Settings > HUD (see HudShare): a name,
-- which modes go (each shown as its layout in miniature, all picked at
-- first), and whether the switching (rules, conditions, Otherwise) goes with
-- them. Each mode takes its elements with it: when each shows, where it sits,
-- its size, text size and opacity. A few lines of the file show what it
-- holds. Save file writes it to the HUD folder; Copy as text puts it on the
-- clipboard. Either says where it went, and the dialog stays open.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudShare = require("UI.HmGui.Components.Hud.HudShare")
local Draw = require("UI.HmGui.Views.MainMenu.HudShareDraw")
local C = MenuStyle.color
local widget = Common.widget

local HudExportDialog = {}

-- The panel and its parts, in design pixels; its height follows the modes' rows
local X, W, BAND, LEFT, FIELD_X = 440, 1040, 78, 33, 220
local NAME_Y, MODES_Y = 98, 192
local PER_ROW, CARD_W, CARD_GAP, CARD_PAD = 5, 148, 10, 6
local THUMB_W = CARD_W - 2 * CARD_PAD
local THUMB_H = math.ceil(THUMB_W * 9 / 16)
local CARD_H = CARD_PAD + THUMB_H + 34
local PREVIEW_LINES, LINE_H, LINE_CHARS = 5, 20, 120 -- the preview spans the panel, in FiraMono 13
local BUTTON_W, BUTTON_H = 180, 44
local ASPECTS = { "when it shows", "where it sits", "size", "text size", "opacity" }

-- What's exported: its `name`, the modes `picked` (by id) and `switching`;
-- `status`, what the last Save or Copy did (`bad` when it failed); `preview`,
-- the file's lines shown, made again after a change.
local d = { open = false }

local function defaultName()
    local profile = HudProfile.current()
    if profile.changed and not profile.name:match("^My ") then return "My " .. profile.name end
    return profile.name
end

---Opens the dialog with every mode and the switching picked.
function HudExportDialog.open()
    local picked = {}
    for _, id in ipairs(HudProfile.modeIds()) do picked[id] = true end
    d = { open = true, name = defaultName(), picked = picked, switching = true }
end

---Whether the dialog is open.
---@return boolean
function HudExportDialog.isOpen()
    return d.open
end

function HudExportDialog.close()
    d.open = false
end

---The ids of the modes picked, in the profile's order.
---@return string[]
function HudExportDialog.picked()
    local ids = {}
    for _, id in ipairs(HudProfile.modeIds()) do
        if d.picked and d.picked[id] then ids[#ids + 1] = id end
    end
    return ids
end

---What's missing before it can be exported, in words, or nil.
---@return string|nil
function HudExportDialog.problem()
    if not d.open then return nil end
    if not tostring(d.name or ""):find("%S") then return "Give the export a name." end
    if #HudExportDialog.picked() == 0 then return "Pick at least one mode." end
    return nil
end

local function changed()
    d.status, d.preview = nil, nil
end

---Sets the export's name, as typing in its field does.
---@param name string
function HudExportDialog.setName(name)
    if not d.open then return end
    d.name = tostring(name)
    changed()
end

---Picks mode `id` to go in the export, or leaves it out, as clicking its card does.
---@param id string
---@param on boolean
function HudExportDialog.setPicked(id, on)
    if not (d.open and HudProfile.mode(id)) then return end
    d.picked[id] = on == true
    changed()
end

---Whether the switching goes with the modes.
---@param on boolean
function HudExportDialog.setSwitching(on)
    if not d.open then return end
    d.switching = on == true
    changed()
end

---The export's text, as it stands.
---@return string
function HudExportDialog.text()
    return HudShare.exportText(d.name, HudExportDialog.picked(), d.switching)
end

---What Copy as text does: puts the export on the clipboard. Returns its text,
---or nil while `problem` says what's missing.
---@return string|nil
function HudExportDialog.copy()
    if not d.open or HudExportDialog.problem() then return nil end
    local text = HudExportDialog.text()
    Gui:setClipboardText(text)
    d.status, d.bad = "Copied: paste it where you share it.", false
    return text
end

---What Save file does: writes the export to the HUD folder. Returns its path,
---or nil when it couldn't (or while `problem` says what's missing).
---@return string|nil
function HudExportDialog.save()
    if not d.open or HudExportDialog.problem() then return nil end
    local path = HudShare.save(d.name, HudExportDialog.picked(), d.switching)
    if path then
        d.status, d.bad = "Saved: " .. HudShare.shownPath(path), false
    else
        d.status, d.bad = "It couldn't be saved: the log says why.", true
    end
    return path
end

---What the status line says: what the last Save or Copy did, what's missing,
---or where the file goes; and whether it's a problem.
local function status()
    if d.status then return d.status, d.bad end
    local problem = HudExportDialog.problem()
    if problem then return problem, true end
    local file = HudShare.fileName(d.name)
    if File.Exists(HudShare.folder() .. file) then
        return "The HUD folder has a file called " .. file .. ": Save file replaces it.", false
    end
    return "Save file writes " .. file .. " to the HUD folder, next to hud.toml.", false
end

---The switching's counts for the modes picked.
local function switchingWords()
    local keep, rules = {}, 0
    for _, id in ipairs(HudExportDialog.picked()) do keep[id] = true end
    for _, rule in ipairs(HudProfile.rules()) do
        if keep[rule.mode] then rules = rules + 1 end
    end
    local conditions = #HudProfile.conditions()
    if rules == 0 and conditions == 0 then return "No rules or conditions go with these modes." end
    return Draw.count(rules, "rule") .. " for these modes, " .. Draw.count(conditions, "condition")
        .. (keep[HudProfile.otherwise()] and " and Otherwise." or ".")
end

---The first mode in the file: its header, then its first elements, each line
---cut to fit.
local function previewLines()
    if d.preview then return d.preview end
    local lines, started = {}, false
    for line in (HudExportDialog.text() .. "\n"):gmatch("(.-)\n") do
        local header = line:match("^%[modes%.") ~= nil
        if header and started then break end
        started = started or header
        local wanted = header or started and (line:match("^items") or line:match("^%s+{"))
        if wanted and #lines < PREVIEW_LINES then
            lines[#lines + 1] = #line > LINE_CHARS and line:sub(1, LINE_CHARS - 3) .. "..." or line
        end
    end
    d.preview = lines
    return lines
end

-- WIDGETS (made once; a y that follows the modes' rows is set before each render)

local nameField = UIComponent.MenuTextField {
    x = FIELD_X, y = NAME_Y, w = 520, h = 44, size = 24,
    toolTip = "The export's name: the file's, and the one whoever imports it sees.",
    get = function() return d.name or "" end,
    set = HudExportDialog.setName,
}

local function allPicked()
    return #HudExportDialog.picked() == #HudProfile.modeIds()
end

local allButton = UIComponent.MenuButton {
    x = LEFT, y = MODES_Y + 46, w = 110, h = 34, size = 19,
    title = function() return allPicked() and "None" or "All" end,
    toolTip = "Picks every mode, or none.",
    callback = function()
        local on = not allPicked()
        for _, id in ipairs(HudProfile.modeIds()) do HudExportDialog.setPicked(id, on) end
    end,
}

local switchingArgs = {
    x = FIELD_X, y = 0,
    toolTip = "The rules that switch the modes, the conditions they share, Otherwise, and how the rules run.\n"
        .. "Rules for modes left out stay behind.",
    get = function() return d.switching end,
    set = HudExportDialog.setSwitching,
}
local switchingBox = UIComponent.MenuCheckbox(switchingArgs)

local cancelArgs = {
    x = W - LEFT - 3 * BUTTON_W - 32, y = 0, w = BUTTON_W, h = BUTTON_H, size = 24,
    title = function() return d.status and "Close" or "Cancel" end,
    callback = HudExportDialog.close,
}
local copyArgs = {
    x = W - LEFT - 2 * BUTTON_W - 16, y = 0, w = BUTTON_W, h = BUTTON_H, size = 22, title = "Copy as text",
    enabled = function() return HudExportDialog.problem() == nil end,
    toolTip = "Puts the export on the clipboard, to paste in a message or a post.",
    callback = HudExportDialog.copy,
}
local saveArgs = {
    x = W - LEFT - BUTTON_W, y = 0, w = BUTTON_W, h = BUTTON_H, size = 22, style = "go", title = "Save file",
    enabled = function() return HudExportDialog.problem() == nil end,
    toolTip = function()
        return HudExportDialog.problem() or "Writes the export to the HUD folder, next to hud.toml."
    end,
    callback = HudExportDialog.save,
}
local cancelButton = UIComponent.MenuButton(cancelArgs)
local copyButton = UIComponent.MenuButton(copyArgs)
local saveButton = UIComponent.MenuButton(saveArgs)

-- DRAWING

---The y of each part below the cards, and the panel's height.
local function rows()
    local n = math.max(1, math.ceil(#HudProfile.modeIds() / PER_ROW))
    local y = { legend = MODES_Y + n * CARD_H + (n - 1) * CARD_GAP + 6 }
    y.each = y.legend + 46
    y.switching = y.each + 92
    y.preview = n <= 2 and y.switching + 84 or nil -- left out when the cards take the room
    y.status = (y.preview and y.preview + 40 + PREVIEW_LINES * LINE_H + 16 or y.switching + 70) + 12
    y.buttons = y.status + 44
    y.h = y.buttons + BUTTON_H + 30
    return y
end

---Mode `id`'s card at x, y: its layout, icon and name, and a tick while it's
---picked. Clicking it picks it or leaves it out.
local function card(ctx, x, y, id)
    local mode, on = HudProfile.mode(id), d.picked[id] == true
    if Draw.box(ctx, x, y, CARD_W, CARD_H, on and C.listSelected or C.box, on and C.listHover or C.boxHover,
            on and C.fill or C.buttonBorder, true) then
        HudExportDialog.setPicked(id, not on)
    end
    Draw.layout(ctx, x + CARD_PAD, y + CARD_PAD, THUMB_W, mode.items)
    local rowY = y + CARD_PAD + THUMB_H + 2
    MenuStyle.beginAt(ctx, x + CARD_PAD, rowY, 24, 30)
    HudModeIcons.draw(mode.icon, 12, 15, 20, on and C.text or C.dim)
    Gui:endContainer()
    Draw.label(ctx, x + CARD_PAD + 28, rowY, mode.name, 17, on and C.text or C.dim, 30, "regular", CARD_W - 64)
    MenuStyle.beginAt(ctx, x + CARD_W - CARD_PAD - 14, rowY + 8, 14, 14)
    if on then
        Gui:setBackgroundColor(C.check)
    else
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.dim)
    end
    Gui:endContainer()
end

---Boxed words for what each element keeps, in a row from x, y.
local function aspects(ctx, x, y)
    for _, text in ipairs(ASPECTS) do
        local w = 26 + #text * 9
        MenuStyle.beginAt(ctx, x, y, w, 32)
        Gui:setBackgroundColor(C.box)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.buttonBorder)
        Gui:text(text, MenuStyle.fontOf("regular", 17), C.text)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        x = x + w + 8
    end
end

local function renderAt(w, args, y, ctx)
    args.y = y
    w:render(ctx)
end

local function render(ctx)
    local y = rows()
    Draw.label(ctx, LEFT, NAME_Y + 2, "Name", 26)
    nameField:render(ctx)
    Draw.label(ctx, LEFT, MODES_Y, "Modes", 26)
    allButton:render(ctx)
    for i, id in ipairs(HudProfile.modeIds()) do
        local col, row = (i - 1) % PER_ROW, math.floor((i - 1) / PER_ROW)
        card(ctx, FIELD_X + col * (CARD_W + CARD_GAP), MODES_Y + row * (CARD_H + CARD_GAP), id)
    end
    Draw.legend(ctx, FIELD_X, y.legend)
    Draw.label(ctx, LEFT, y.each, "Each element", 26)
    aspects(ctx, FIELD_X, y.each + 4)
    Draw.label(ctx, FIELD_X, y.each + 42, "Places are kept from their anchor, so they land in the same spot on "
        .. "any screen size.", 18, C.dim, 30, "regular")
    Draw.label(ctx, LEFT, y.switching, "Switching", 26)
    renderAt(switchingBox, switchingArgs, y.switching, ctx)
    Draw.label(ctx, FIELD_X + 52, y.switching, "Rules and conditions", 22, d.switching and C.text or C.dim)
    Draw.label(ctx, FIELD_X, y.switching + 40, switchingWords(), 18, C.dim, 30, "regular")
    if y.preview then
        Draw.label(ctx, LEFT, y.preview, "In the file", 26)
        Draw.label(ctx, FIELD_X, y.preview, "The first mode's first elements, as the file has them.", 18, C.dim, 36,
            "regular")
        local boxY = y.preview + 40
        MenuStyle.beginAt(ctx, LEFT, boxY, W - 2 * LEFT, PREVIEW_LINES * LINE_H + 12)
        Gui:setBackgroundColor(C.arrowBox)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.buttonBorder)
        Gui:endContainer()
        local mono = Cache.Font("FiraMono", 13)
        for i, line in ipairs(previewLines()) do
            MenuStyle.beginAt(ctx, LEFT + 10, boxY + 6 + (i - 1) * LINE_H, W - 2 * LEFT - 20, LINE_H)
            Gui:text(line, mono, C.dim)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end
    end
    local text, bad = status()
    Draw.label(ctx, LEFT, y.status, text, 18, bad and Draw.BAD or C.dim, 30, "regular")
    renderAt(cancelButton, cancelArgs, y.buttons, ctx)
    renderAt(copyButton, copyArgs, y.buttons, ctx)
    renderAt(saveButton, saveArgs, y.buttons, ctx)
end

local panelArgs = {
    x = X, y = 0, w = W, h = 0, band = BAND,
    contents = {
        UIComponent.MenuLabel { x = LEFT, y = 14, h = 50, size = 36, text = "EXPORT HUD", color = C.text },
        UIComponent.MenuClose { x = W - 54, y = 14, callback = HudExportDialog.close },
        widget(function(self, ctx) render(ctx) end),
    },
}
local overlay = UIComponent.MenuOverlay {
    visible = function() return d.open end,
    contents = { UIComponent.MenuPanel(panelArgs) },
}

--- The dialog, to add to the screen's contents (after what it covers).
HudExportDialog.widget = widget(function(self, ctx)
    if not d.open then return end
    local y = rows()
    panelArgs.h = y.h
    panelArgs.y = math.max(20, math.floor((1080 - y.h) / 2))
    overlay:render(ctx)
end)

return HudExportDialog
