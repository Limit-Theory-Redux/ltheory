-- Settings > HUD > Switching: whether rules switch the HUD's modes by
-- themselves, the rules (from the top; the first that holds wins) and the
-- mode for when none does, the conditions the rules share (both edited in
-- HudRuleDialog), and how long a mode picked by hand holds. All as rows of
-- the Settings page (`MenuRows`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudRuleRows = require("UI.HmGui.Components.Hud.HudRuleRows")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")
local HudRuleDialog = require("UI.HmGui.Views.MainMenu.HudRuleDialog")

local C, F, I = Style.Color, Style.Font, Style.Icon
local max, floor = math.max, math.floor

local SettingsHudSwitching = {}

-- A rule's buttons and the room between them, and the four of them.
local BUTTON, GAP = 28, 6
local BUTTONS_W = 4 * BUTTON + 3 * GAP
-- A rule's number, the room its mode takes at its right, and the words' size.
local NUMBER_W, MODE_W, SIZE = 30, 230, 14
local LINE_H = 32
local FACE = { light = F.Regular, strong = F.Semibold, code = "FiraMono" }

------------------------------------------------------------------------------
-- A rule in words

-- Each rule's pieces and their widths, kept while the conditions and the scale stay.
local layouts, layoutsFor, layoutsAt = {}, nil, nil

---Rule `text` as pieces with their widths, and whether it reads.
local function layoutOf(text, conditions, s)
    if conditions ~= layoutsFor or s ~= layoutsAt then
        layouts, layoutsFor, layoutsAt = {}, conditions, s
    end
    if layouts[text] then return layouts[text] end
    local ok = HudRules.compile(text, conditions).ok
    local pieces = { { text = "When ", kind = "light" } }
    for _, p in ipairs(HudRuleRows.phrase(text, conditions)) do
        local kind = p.code and "code" or (p.strong and "strong" or "light")
        pieces[#pieces + 1] = { text = p.text, kind = kind }
    end
    local px = max(6, floor(SIZE * s + 0.5))
    for _, p in ipairs(pieces) do p.w = Cache.Font(FACE[p.kind], px):getSize2(p.text).x / s end
    layouts[text] = { pieces = pieces, ok = ok }
    return layouts[text]
end

---Text at `x` in the current container, `width` at most (ending with "…" past that).
local function textAt(text, size, ink, face, x, width)
    Gui:beginStackContainer()
    Gui:setPosition(x, 0)
    Gui:setFixedSize(width, LINE_H)
    Style.text(text, size, ink, face)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(width)
    Gui:endContainer()
end

---@param color Color
---@param dim boolean
---@return Color
local function faded(color, dim)
    if not dim then return color end
    return Color(color.r, color.g, color.b, color.a * 0.45)
end

local function modeName(id)
    local mode = HudProfile.mode(id)
    return mode and mode.name or id
end

---Rule `i` as its row shows it, `width` wide: its number, "When" and its words, an arrow and its mode;
---faded while the rules are off, and as its text in red when it doesn't read.
local function drawRule(i, width)
    local rule = HudProfile.rules()[i]
    Gui:beginStackContainer()
    Gui:setFixedSize(width, LINE_H)
    if rule then
        local dim = not HudProfile.auto()
        local layout = layoutOf(rule.when or "", HudProfile.conditions(), Gui:containerScale())
        textAt(tostring(i), 14, faded(C.Ink3, dim), F.Number, 0, NUMBER_W)
        local x, right = NUMBER_W, width - MODE_W - 12
        for _, p in ipairs(layout.pieces) do
            if x >= right then break end
            local ink = p.kind == "code" and (layout.ok and C.Ink or C.DownInk)
                or p.kind == "strong" and C.Ink or C.Ink2
            textAt(p.text, SIZE, faded(ink, dim), FACE[p.kind], x, right - x)
            x = x + p.w
        end
        local mode = HudProfile.mode(rule.mode)
        local at = width - MODE_W
        textAt(I.CaretRight, 12, faded(C.Ink3, dim), F.Icon, at, 16)
        HudModeIcons.draw(mode and mode.icon or "", at + 34, LINE_H / 2, 20, faded(C.Ink, dim))
        textAt(modeName(rule.mode), SIZE, faded(C.Ink, dim), F.Semibold, at + 52, MODE_W - 52)
    end
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The rows

---A button in a row, whose text the page's help shows while the mouse is on it.
---@param list MenuRows
---@return boolean clicked
local function button(list, icon, title, about, enabled)
    Gui:beginStackContainer()
    Gui:setFixedSize(BUTTON, BUTTON)
    if PageKit.mouseIn() then list.check = { label = title, help = about } end
    local clicked = Style.iconButton(icon, BUTTON, enabled and Style.Button.Plain or Style.Button.Off)
    Gui:endContainer()
    return clicked
end

---The rules with rule `i` moved `by` places.
local function moveRule(i, by)
    local rules = {}
    for k, r in ipairs(HudProfile.rules()) do rules[k] = r end
    local j = i + by
    if j < 1 or j > #rules then return end
    rules[i], rules[j] = rules[j], rules[i]
    HudProfile.setRules(rules)
end

local function removeRule(i)
    local rules = {}
    for k, r in ipairs(HudProfile.rules()) do
        if k ~= i then rules[#rules + 1] = r end
    end
    HudProfile.setRules(rules)
end

local list, leadWidth -- the Settings page's rows and what a rule's words have of them, as of this frame

local ruleRows = {}

---@param i integer
---@return MenuRow
local function ruleRow(i)
    ruleRows[i] = ruleRows[i] or {
        kind = "custom", label = "Rule " .. i,
        lead = function() drawRule(i, leadWidth) end,
        help = function()
            local rule = HudProfile.rules()[i]
            if not rule then return nil end
            local text = { "When " }
            for _, p in ipairs(HudRuleRows.phrase(rule.when or "", HudProfile.conditions())) do
                text[#text + 1] = p.text
            end
            text[#text + 1] = ": " .. modeName(rule.mode) .. "."
            if not HudRules.compile(rule.when or "", HudProfile.conditions()).ok then
                text[#text + 1] = "\n\nThis rule doesn't read."
            end
            return table.concat(text) .. "\n\nRules higher up win. Space edits it."
        end,
        run = function() HudRuleDialog.editRule(i) end,
        draw = function()
            local count = #HudProfile.rules()
            Gui:beginHorizontalContainer()
            Gui:setSpacing(GAP)
            if button(list, I.Pencil, "Edit", "Edit this rule.", true) then HudRuleDialog.editRule(i) end
            if button(list, I.ArrowUp, "Move up", "Move it up: rules higher up win.", i > 1) then moveRule(i, -1) end
            if button(list, I.ArrowDown, "Move down", "Move it down.", i < count) then moveRule(i, 1) end
            if button(list, I.XMark, "Remove", "Take this rule out.", true) then removeRule(i) end
            Gui:endContainer()
        end,
    }
    return ruleRows[i]
end

local function conditionReads(c)
    return HudRules.compile(c.expr or "", HudProfile.conditions(), c.name).ok
end

local conditionRows = {}

---@param i integer
---@return MenuRow
local function conditionRow(i)
    if conditionRows[i] then return conditionRows[i] end
    local function condition() return HudProfile.conditions()[i] or { name = "", expr = "" } end
    local function code() return condition().name .. " = " .. (condition().expr or "") end
    conditionRows[i] = {
        kind = "custom", labelWidth = 320,
        label = function() return condition().label or condition().name end,
        cells = { {
            text = code, width = 780, face = "FiraMono",
            ink = function() return conditionReads(condition()) and C.Ink3 or C.DownInk end,
        } },
        help = function()
            return code() .. (conditionReads(condition()) and "" or "\n\nThis condition doesn't read.")
        end,
        run = function() HudRuleDialog.editCondition(i) end,
        draw = function()
            if button(list, I.Pencil, "Edit", "Edit this condition.", true) then HudRuleDialog.editCondition(i) end
        end,
    }
    return conditionRows[i]
end

local function off() return not HudProfile.auto() end

local function modeIds() return HudProfile.modeIds() end

--- Whether the rules switch the modes.
---@type MenuRow
SettingsHudSwitching.autoRow = {
    kind = "toggle", label = "Switch modes by itself",
    help = "On: the rules pick the HUD mode as the situation changes.\nOff: the mode stays as you pick it on the "
        .. "quick switcher.",
    get = function() return HudProfile.auto() end,
    set = function(on) HudProfile.setAuto(on) end,
}

local HOLDS = { "situation", "auto" } -- as `HudProfile.pickHolds`

--- How long a mode picked by hand holds.
---@type MenuRow
SettingsHudSwitching.holdsRow = {
    kind = "choice", label = "Your pick holds",
    options = { "Until the situation changes", "Until you pick Auto" },
    help = "While the rules are on, how long a mode you pick on the quick switcher stays: until the rules would "
        .. "pick another mode, or until you pick Auto.",
    get = function() return HudProfile.pickHolds() == "auto" and 2 or 1 end,
    set = function(i) HudProfile.setPickHolds(HOLDS[i]) end,
}

---@type MenuRow
local otherwiseRow = {
    kind = "choice", listWidth = 360,
    label = function() return off() and "Start in" or "Otherwise" end,
    help = function()
        return off() and "The mode the HUD is in, and starts the game in."
            or "The mode the rules pick when none of them holds."
    end,
    options = function()
        local names = {}
        for i, id in ipairs(modeIds()) do names[i] = modeName(id) end
        return names
    end,
    get = function()
        local shown = off() and HudProfile.modeInUse() or HudProfile.otherwise()
        for i, id in ipairs(modeIds()) do
            if id == shown then return i end
        end
        return 1
    end,
    set = function(i)
        local id = modeIds()[i]
        if off() then HudProfile.setMode(id, true) else HudProfile.setOtherwise(id) end
    end,
}

---@type MenuRow
local addRuleRow = {
    kind = "button", label = "Add a rule", title = "+ Add rule",
    enabled = function() return #HudProfile.rules() < HudProfile.MAX_RULES end,
    help = function()
        if #HudProfile.rules() < HudProfile.MAX_RULES then return "Adds a rule at the bottom of the list." end
        return "There's room for " .. HudProfile.MAX_RULES .. " rules: take one out first."
    end,
    run = function() HudRuleDialog.editRule(nil) end,
}

---@type MenuRow
local addConditionRow = {
    kind = "button", label = "Add a condition", title = "+ Add condition",
    enabled = function() return #HudProfile.conditions() < HudProfile.MAX_CONDITIONS end,
    help = function()
        if #HudProfile.conditions() < HudProfile.MAX_CONDITIONS then
            return "Adds a condition the rules can use by its name."
        end
        return "There's room for " .. HudProfile.MAX_CONDITIONS .. " conditions: take one out first."
    end,
    run = function() HudRuleDialog.editCondition(nil) end,
}

local switchingSection = { kind = "section", label = "Switching" }
local firstNote = {
    kind = "note", label = "The first rule that holds picks the mode. You can always pick one on the quick switcher.",
}
local rulesSection = { kind = "section", label = "Rules", note = "top to bottom: the first that holds wins" }
local noRules = { kind = "note", label = "No rules: the HUD stays in the mode below." }
local conditionsSection = { kind = "section", label = "Conditions", note = "checks the rules share" }
local noConditions = { kind = "note", label = "No conditions." }
local switcherSection = { kind = "section", label = "Quick switcher" }
local wheelNote = {
    kind = "note", label = "Hold X in flight: Auto is the wheel's first slot and gives the mode back to the rules.",
}

local rows = {}

---The page's rows, under the tab's own.
---@param menuRows MenuRows what draws them
---@param width number the column's width
---@return MenuRow[]
function SettingsHudSwitching.rows(menuRows, width)
    list = menuRows
    -- (a row's padding and the room either side of its fill)
    leadWidth = width - 40 - 24 - BUTTONS_W
    for i = #rows, 1, -1 do rows[i] = nil end
    local function add(row) rows[#rows + 1] = row end
    add(switchingSection)
    add(SettingsHudSwitching.autoRow)
    add(firstNote)
    add(rulesSection)
    local rules = #HudProfile.rules()
    for i = 1, rules do add(ruleRow(i)) end
    if rules == 0 then add(noRules) end
    add(addRuleRow)
    add(otherwiseRow)
    add(conditionsSection)
    local conditions = #HudProfile.conditions()
    for i = 1, conditions do add(conditionRow(i)) end
    if conditions == 0 then add(noConditions) end
    add(addConditionRow)
    add(switcherSection)
    add(SettingsHudSwitching.holdsRow)
    add(wheelNote)
    return rows
end

return SettingsHudSwitching
