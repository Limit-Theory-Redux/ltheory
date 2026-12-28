-- The dialog that edits one of the HUD's mode rules or conditions, over
-- Settings > HUD. The rule shows twice, kept in step: as rows of choices (see
-- HudRuleRows; only for a chain of simple tests) and as text. Under the text:
-- whether it reads, its errors and warnings in words and, in a game, whether
-- it holds right now. Then the mode a rule shows and how long it holds after,
-- or a condition's name and label. At the right, what rules can read: click a
-- name to add it to the text. OK keeps the changes (not while the rule has
-- errors), Cancel drops them.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudFeeds = require("Modules.UI.HudFeeds")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudRuleRows = require("UI.HmGui.Components.Hud.HudRuleRows")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")
local C = MenuStyle.color
local widget, glyphButton, makeToolTip = Common.widget, Common.glyphButton, Common.makeToolTip

local HudRuleDialog = {}

-- The panel on the screen and its parts inside it, in design pixels
local X, Y, W, H, BAND = 346, 66, 1308, 990, 78
local LEFT, FIELD_X, TEXT_W = 33, 302, 736
local ROW_Y, ROW_PITCH, MAX_ROWS = 146, 54, 4
local COL = { join = 8, joinW = 104, subject = 122, subjectW = 240, op = 372, opW = 158, value = 540, valueW = 185,
    remove = 737 }
local BOTTOM_Y = 700 -- "Then show" or the name, a line above "Hold it after" or the label
local BUTTONS_Y = H - 76
local LIST = { x = 812, y = 184, w = 467, h = BUTTONS_Y - 24 - 184 }
local LIST_ROW, LIST_HEAD = 28, 36
local MESSAGE_H, MESSAGE_PITCH, MESSAGES = 40, 46, 3

local GOOD = Color(0.36, 0.78, 0.47, 1.00)
local BAD = Color(0.96, 0.45, 0.40, 1.00)
local WARN = Color(0.95, 0.78, 0.35, 1.00)
local SENSOR = Color(0.30, 0.58, 0.98, 1.00)
local LATER = Color(0.45, 0.47, 0.52, 1.00)

-- What a row's number starts at, by its unit
local START_VALUE = { ["%"] = "50%", s = "8s", m = "1km", ["m/s"] = "100m/s", [""] = "1" }
local YES_NO = { { op = "is", words = "is true" }, { op = "not", words = "is false" } }
local IS_NOT = { { op = "is", words = "is" }, { op = "not", words = "is not" } }

-- What the dialog edits: `kind` "rule" or "condition", its `index` (nil: a new
-- one), the rule's `text` and `chain` (its rows, nil when it has none), and a
-- rule's `mode` and `hold` or a condition's `name` and `label`.
local d = { open = false }

-- CONDITIONS AND ROWS

---The conditions the rule is read with: the profile's, and for a condition
---the one edited, as it stands, at its place.
local function conditions()
    local list = HudProfile.conditions()
    if d.kind ~= "condition" then return list end
    local memo = d.memo
    if memo and memo.name == d.name and memo.text == d.text and memo.base == list then return memo.list end
    local out = {}
    for i, c in ipairs(list) do
        if i ~= d.index then out[#out + 1] = c end
    end
    table.insert(out, math.min(d.index or #out + 1, #out + 1), { name = d.name, label = d.label, expr = d.text })
    d.memo = { name = d.name, text = d.text, base = list, list = out }
    return out
end

local function compiled()
    return HudRules.compile(d.text, conditions(), d.kind == "condition" and d.name or nil)
end

---The conditions other than the one edited.
local function otherConditions()
    local list = {}
    for i, c in ipairs(HudProfile.conditions()) do
        if not (d.kind == "condition" and i == d.index) then list[#list + 1] = c end
    end
    return list
end

local function startRow(subject)
    if subject.kind == "enum" then return { s = subject.id, op = "is", val = subject.var.values[1] } end
    if subject.kind == "num" then return { s = subject.id, op = "<", val = START_VALUE[subject.unit or ""] or "1" } end
    return { s = subject.id, op = "is" }
end

local function rowAt(i)
    return d.chain and d.chain.rows[i]
end

local function kindOf(row)
    local subject = row and d.subjectById[row.s]
    if subject then return subject.kind end
    return row and row.s:sub(1, 1) == "e" and "num" or "cond"
end

local function opsOf(row)
    local kind = kindOf(row)
    if kind == "num" then return HudRuleRows.NUMBER_OPS end
    if kind == "enum" then return IS_NOT end
    return YES_NO
end

local function statesOf(row)
    local subject = row and d.subjectById[row.s]
    return subject and subject.var and subject.var.values or {}
end

---The rows changed: write them as the text.
local function writeRows()
    d.text = HudRuleRows.toText(d.chain.rows, d.chain.join)
end

---The text changed: read the rows from it (text only past `MAX_ROWS` tests).
local function readText(text)
    d.text = text
    local chain = HudRuleRows.fromText(text, conditions())
    d.chain = chain and #chain.rows <= MAX_ROWS and chain or nil
end

local function insert(word)
    local text = (d.text or ""):gsub("%s+$", "")
    readText(text == "" and word or text .. " " .. word)
end

---What uses condition `index` ("rule 2", a condition's label), in words.
local function usersOf(index)
    local name, users = HudProfile.conditions()[index].name, {}
    for i, r in ipairs(HudProfile.rules()) do
        if HudRuleRows.uses(r.when, name) then users[#users + 1] = "rule " .. i end
    end
    for i, c in ipairs(HudProfile.conditions()) do
        if i ~= index and HudRuleRows.uses(c.expr, name) then users[#users + 1] = c.label or c.name end
    end
    return users
end

---What's wrong with the rule's length or the condition's name or label, or nil.
local function keepProblem()
    if #d.text > HudRules.TEXT_LENGTH then
        return string.format("It's too long: at most %d characters.", HudRules.TEXT_LENGTH)
    end
    if d.kind ~= "condition" then return nil end
    if #d.label > HudRules.NAME_LENGTH then return "The label is too long." end
    local name = d.name
    if name == "" then return "A condition needs a name." end
    if #name > HudRules.NAME_LENGTH or not name:match(HudRules.NAME_PATTERN) then
        return "A name is one lowercase word: letters, digits and _, not starting with a digit."
    end
    local taken = HudRules.nameTaken(name)
    if taken then return string.format('"%s" is %s: pick another name.', name, taken) end
    for i, c in ipairs(HudProfile.conditions()) do
        if c.name == name and i ~= d.index then return string.format('Another condition is called "%s".', name) end
    end
    return nil
end

local function canKeep()
    return compiled().ok and not keepProblem()
end

-- WHAT RULES CAN READ

---The dot of a condition: blue when it reads the sensor, grey when it reads
---only what isn't in the game yet, else green.
local function conditionDot(expr)
    local game, later = false, false
    for word in expr:gmatch("[%a_][%w_%.]*") do
        local known = HudRules.VAR[word] or HudRules.EVENT[word]
        if known then
            if known.group == "Sensor" or known.sensor then return SENSOR end
            if known.later then later = true else game = true end
        end
    end
    return (later and not game) and LATER or GOOD
end

---The other conditions, under their head when there are any.
local function addConditions(list)
    local others = otherConditions()
    if #others > 0 then list[#list + 1] = { head = "YOUR CONDITIONS" } end
    for _, c in ipairs(others) do
        list[#list + 1] = { name = c.name, about = c.expr or "", insert = c.name, dot = conditionDot(c.expr or ""),
            tip = (c.label or c.name) .. ": " .. (c.expr or "") }
    end
end

---Variable `v`'s tip: its text, its values or unit, and what it still needs.
local function variableTip(v)
    local tip = v.text
    if v.values then tip = tip .. "\nOne of: " .. table.concat(v.values, ", ") .. "." end
    if v.unit and v.unit ~= "" then tip = tip .. "\nCompare it with a number in " .. v.unit .. "." end
    if v.later then tip = tip .. "\nNot in the game yet: it needs " .. v.needs .. "." end
    return tip
end

---The variables, under their groups' heads.
local function addVariables(list)
    local group
    for _, v in ipairs(HudRules.VARS) do
        if v.group ~= group then
            group = v.group
            list[#list + 1] = { head = string.upper(group) }
        end
        list[#list + 1] = {
            name = v.path, insert = v.path, tip = variableTip(v),
            about = v.values and table.concat(v.values, " | ") or v.text:gsub("%.$", ""),
            dot = v.later and LATER or (v.group == "Sensor" and SENSOR or GOOD),
        }
    end
end

---The events, as since(event), under their head.
local function addEvents(list)
    list[#list + 1] = { head = "SECONDS SINCE" }
    for _, e in ipairs(HudRules.EVENTS) do
        local call = "since(" .. e.id .. ")"
        list[#list + 1] = {
            name = call, insert = call, about = e.text,
            tip = "Seconds since " .. e.text .. " (no value before it ever did)."
                .. (e.later and "\nNot in the game yet." or ""),
            dot = e.later and LATER or (e.sensor and SENSOR or GOOD),
        }
    end
end

---The list at the right: group heads and entries ({ name, about, insert, dot, tip }).
local function listEntries()
    local list = {}
    addConditions(list)
    addVariables(list)
    addEvents(list)
    return list
end

local listScale = 1 -- the menu's UI scale, for measuring in the list
local listTipText = ""
local listTip = UIComponent.ToolTip { text = function() return listTipText end }

local function listHeight()
    local h = 6
    for _, e in ipairs(d.entries or {}) do h = h + (e.head and LIST_HEAD or LIST_ROW) end
    return h
end

local function listRows(ctx)
    local w = LIST.w - 18
    local nameFont, aboutFont = Cache.Font("FiraMonoMedium", 16), MenuStyle.fontOf("regular", 16)
    local measure = Cache.Font("FiraMonoMedium", math.max(6, math.floor(16 * ctx.s + 0.5)))
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedSize(w, listHeight())
    local y = 4
    for _, e in ipairs(d.entries or {}) do
        if e.head then
            MenuStyle.beginAt(ctx, 14, y, w - 14, LIST_HEAD)
            Gui:text(e.head, MenuStyle.fontOf("regular", 16), C.dim)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
            Gui:setMarginEx(0, 0, 0, 5)
            Gui:endContainer()
            y = y + LIST_HEAD
        else
            MenuStyle.beginAt(ctx, 4, y, w - 8, LIST_ROW)
            local hover = Gui:isMouseOver(FocusType.Mouse)
            if hover then Gui:setBackgroundColor(C.listHover) end
            Gui:circle(e.dot, false)
            Gui:setFixedSize(9, 9)
            Gui:setPosition(12, LIST_ROW / 2 - 4.5)
            local nameW = measure:getSize2(e.name).x / ctx.s
            Gui:beginStackContainer()
            Gui:setPosition(30, 0)
            Gui:setFixedHeight(LIST_ROW)
            Gui:text(e.name, nameFont, hover and C.textHover or C.text)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
            Gui:beginStackContainer()
            Gui:setPosition(30 + nameW + 10, 0)
            Gui:setFixedHeight(LIST_ROW)
            Gui:text(e.about, aboutFont, C.dim)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMaxWidth(math.max(10, w - 8 - 30 - nameW - 18))
            Gui:endContainer()
            Gui:endContainer()
            if hover then
                listTipText = e.tip or e.about
                listTip:render()
                if MenuStyle.clicked() then
                    MenuStyle.playClick()
                    insert(e.insert)
                end
            end
            y = y + LIST_ROW
        end
    end
    Gui:endContainer()
end

local listScroll = UIComponent.ScrollArea {
    width = LIST.w - 2,
    height = LIST.h - 2,
    scrollDirection = Enums.UI.ScrollDirection.Vertical,
    scrollbarFading = false,
    scrollbarSize = 8,
    scrollbarBackgroundColor = C.track,
    scrollbarKnobColor = C.fill,
    contents = { { state = {}, render = function() listRows({ s = listScale, ox = 0, oy = 0 }) end } },
}

-- OPENING AND CLOSING

local function setSubjects()
    d.subjects = HudRuleRows.subjects(otherConditions())
    d.subjectIndex, d.subjectById, d.subjectLabels = {}, {}, {}
    for i, s in ipairs(d.subjects) do
        d.subjectIndex[s.id], d.subjectById[s.id], d.subjectLabels[i] = i, s, s.label
    end
    d.entries = listEntries()
end

local function startWith(subject)
    d.chain = { join = "and", rows = { startRow(subject) } }
    writeRows()
end

---Opens the dialog on rule `index`, or on a new rule when it's nil.
---@param index integer|nil
function HudRuleDialog.editRule(index)
    local rule = index and HudProfile.rules()[index]
    d = { open = true, kind = "rule", index = rule and index or nil }
    setSubjects()
    d.mode = rule and rule.mode or HudProfile.modeIds()[1]
    d.hold = rule and rule.hold or 0
    if rule then readText(rule.when) else startWith(d.subjects[1]) end
end

---Opens the dialog on condition `index`, or on a new condition when it's nil.
---@param index integer|nil
function HudRuleDialog.editCondition(index)
    local c = index and HudProfile.conditions()[index]
    d = { open = true, kind = "condition", index = c and index or nil }
    if c then
        d.name, d.label = c.name, c.label or c.name
    else
        local n, name = 1, "new_condition"
        while HudRules.nameTaken(name) or HudRules.compile(name, HudProfile.conditions()).ok do
            n = n + 1
            name = "new_condition_" .. n
        end
        d.name, d.label = name, "new condition"
    end
    setSubjects()
    if c then readText(c.expr) else startWith(d.subjectById["v:ship.hull"] or d.subjects[1]) end
end

---Whether the dialog is open. It closes when the rule or condition it edits is gone (the HUD was reset or changed).
---@return boolean
function HudRuleDialog.isOpen()
    if d.open and d.index then
        local list = d.kind == "rule" and HudProfile.rules() or HudProfile.conditions()
        d.open = list[d.index] ~= nil
    end
    return d.open
end

function HudRuleDialog.close()
    d.open = false
end

local function keep()
    if d.kind == "rule" then
        local rules = {}
        for i, r in ipairs(HudProfile.rules()) do rules[i] = r end
        local entry = { when = d.text, mode = d.mode, hold = d.hold }
        if d.index then rules[d.index] = entry else rules[#rules + 1] = entry end
        HudProfile.setRules(rules)
    else
        local old = d.index and HudProfile.conditions()[d.index].name
        local list = {}
        for i, c in ipairs(HudProfile.conditions()) do list[i] = { name = c.name, label = c.label, expr = c.expr } end
        local entry = { name = d.name, label = d.label:match("%S") and d.label or d.name, expr = d.text }
        if d.index then list[d.index] = entry else list[#list + 1] = entry end
        if old and old ~= d.name then -- what used the old name uses the new one
            for _, c in ipairs(list) do c.expr = HudRuleRows.rename(c.expr, old, d.name) end
            local rules = {}
            for i, r in ipairs(HudProfile.rules()) do
                rules[i] = { when = HudRuleRows.rename(r.when, old, d.name), mode = r.mode, hold = r.hold }
            end
            HudProfile.setConditions(list)
            HudProfile.setRules(rules)
        else
            HudProfile.setConditions(list)
        end
    end
    d.open = false
end

local function delete()
    local list = {}
    local from = d.kind == "rule" and HudProfile.rules() or HudProfile.conditions()
    for i, entry in ipairs(from) do
        if i ~= d.index then list[#list + 1] = entry end
    end
    if d.kind == "rule" then HudProfile.setRules(list) else HudProfile.setConditions(list) end
    d.open = false
end

---Sets the rule's text, as typing in its text field does.
---@param text string
function HudRuleDialog.setText(text)
    if d.open then readText(text) end
end

---Sets the condition's name, as typing in its name field does.
---@param name string
function HudRuleDialog.setName(name)
    if d.open then d.name = name end
end

---Whether the rows show the rule (it's a chain of simple tests), and how many.
---@return integer|nil
function HudRuleDialog.rowCount()
    return d.chain and #d.chain.rows or nil
end

---What OK does: keeps the changes and closes, unless something is wrong.
---Returns whether it kept them.
---@return boolean
function HudRuleDialog.ok()
    if not (d.open and canKeep()) then return false end
    keep()
    return true
end

---What Delete does: takes the rule or condition out and closes (not a new
---one, nor a condition something uses). Returns whether it did.
---@return boolean
function HudRuleDialog.delete()
    if not (d.open and d.index) or (d.kind == "condition" and #usersOf(d.index) > 0) then return false end
    delete()
    return true
end

-- WIDGETS (made once; their y is set before each render)

local Dropdown, TextField, Button = UIComponent.MenuDropdown, UIComponent.MenuTextField, UIComponent.MenuButton

local slots = {}
for i = 1, MAX_ROWS do
    local slot = {}
    slot.joinArgs = {
        x = COL.join, y = 0, w = COL.joinW, size = 21, selections = { "and", "or" },
        toolTip = "And: every line must hold. Or: one of them is enough.",
        getIndex = function() return d.chain and d.chain.join == "or" and 2 or 1 end,
        setIndex = function(k)
            d.chain.join = k == 2 and "or" or "and"
            writeRows()
        end,
    }
    slot.subjectArgs = {
        x = COL.subject, y = 0, w = COL.subjectW, size = 21, maxRows = 15,
        toolTip = "What this line tests: one of your conditions, something rules read,\n"
            .. "or the seconds since an event.",
        selections = function() return d.subjectLabels or {} end,
        getIndex = function()
            local row = rowAt(i)
            return row and d.subjectIndex[row.s] or 0
        end,
        setIndex = function(k)
            d.chain.rows[i] = startRow(d.subjects[k])
            writeRows()
        end,
    }
    slot.opArgs = {
        x = COL.op, y = 0, w = COL.opW, size = 21,
        selections = function()
            local words = {}
            for k, o in ipairs(opsOf(rowAt(i))) do words[k] = o.words end
            return words
        end,
        getIndex = function()
            local row = rowAt(i)
            for k, o in ipairs(opsOf(row)) do
                if row and o.op == row.op then return k end
            end
            return 0
        end,
        setIndex = function(k)
            rowAt(i).op = opsOf(rowAt(i))[k].op
            writeRows()
        end,
    }
    slot.stateArgs = {
        x = COL.value, y = 0, w = COL.valueW, size = 21,
        selections = function() return statesOf(rowAt(i)) end,
        getIndex = function()
            local row = rowAt(i)
            for k, v in ipairs(statesOf(row)) do
                if row and v == row.val then return k end
            end
            return 0
        end,
        setIndex = function(k)
            rowAt(i).val = statesOf(rowAt(i))[k]
            writeRows()
        end,
    }
    slot.numberArgs = {
        x = COL.value, y = 0, w = COL.valueW, h = 40, size = 20, mono = true,
        toolTip = "A number with its unit: 50%, 8s, 500ms, 2km, 300m/s.",
        get = function()
            local row = rowAt(i)
            return row and row.val or ""
        end,
        set = function(text)
            local row = rowAt(i)
            if not row then return end
            row.val = text
            writeRows()
        end,
    }
    slot.join, slot.subject, slot.op = Dropdown(slot.joinArgs), Dropdown(slot.subjectArgs), Dropdown(slot.opArgs)
    slot.state, slot.number = Dropdown(slot.stateArgs), TextField(slot.numberArgs)
    slots[i] = slot
end
local removeTip = makeToolTip("Takes this line out of the rule.")

local addArgs = {
    x = COL.subject, y = 0, w = 208, h = 38, size = 20, title = "+ And another",
    toolTip = "Adds a line to the rule.",
    enabled = function() return d.chain ~= nil and #d.chain.rows < MAX_ROWS end,
    callback = function()
        local last = d.chain.rows[#d.chain.rows]
        d.chain.rows[#d.chain.rows + 1] = startRow(d.subjectById[last.s] or d.subjects[1])
        writeRows()
    end,
}
local addButton = Button(addArgs)

local textArgs = {
    x = LEFT, y = 0, w = TEXT_W, h = 46, size = 20, mono = true,
    get = function() return d.text or "" end,
    set = readText,
}
local textField = TextField(textArgs)

local function modeIndex()
    for i, id in ipairs(HudProfile.modeIds()) do
        if id == d.mode then return i end
    end
    return 0
end

local modeDropdown = Dropdown {
    x = FIELD_X, y = BOTTOM_Y, w = 312, maxRows = 6,
    toolTip = "The mode the HUD switches to while this rule is the first that holds.",
    selections = function()
        local list = {}
        for i, id in ipairs(HudProfile.modeIds()) do list[i] = HudProfile.mode(id).name end
        return list
    end,
    getIndex = modeIndex,
    setIndex = function(i) d.mode = HudProfile.modeIds()[i] end,
}
local holdSlider = UIComponent.MenuSlider {
    x = FIELD_X, y = BOTTOM_Y + 58 - 34, label = "", min = 0, max = 30, increment = 1,
    toolTip = "How long the mode stays after the rule stops holding.",
    format = function(v) return v < 0.5 and "no" or string.format("%d s", math.floor(v + 0.5)) end,
    get = function() return d.hold or 0 end,
    set = function(v) d.hold = v end,
}
local nameField = TextField {
    x = FIELD_X, y = BOTTOM_Y, w = 312, h = 40, size = 20, mono = true,
    toolTip = "The word rules use for this condition: lowercase letters, digits and _.\n"
        .. "Renaming it renames it in the rules that use it.",
    get = function() return d.name or "" end,
    set = function(text) d.name = text end,
}
local labelField = TextField {
    x = FIELD_X, y = BOTTOM_Y + 58, w = 466, h = 40, size = 21,
    toolTip = "How the rules list says this condition.",
    get = function() return d.label or "" end,
    set = function(text) d.label = text end,
}

local deleteButton = Button {
    x = LEFT, y = BUTTONS_Y, w = 260, h = 44, size = 24,
    title = function() return d.kind == "rule" and "Delete rule" or "Delete condition" end,
    enabled = function() return d.kind == "rule" or #usersOf(d.index) == 0 end,
    toolTip = function()
        if d.kind == "rule" then return "Takes this rule out of the list." end
        local users = usersOf(d.index)
        if #users == 0 then return "Takes this condition out of the list." end
        return "In use by " .. table.concat(users, ", ") .. ": change those first."
    end,
    callback = HudRuleDialog.delete,
}
local cancelButton = Button {
    x = W - LEFT - 156 - 16 - 156, y = BUTTONS_Y, w = 156, h = 44, size = 24, title = "Cancel",
    callback = HudRuleDialog.close,
}
local okButton = Button {
    x = W - LEFT - 156, y = BUTTONS_Y, w = 156, h = 44, size = 24, title = "OK", style = "go",
    enabled = canKeep,
    toolTip = function() return canKeep() and "Keeps the changes." or "Fix what's in red first." end,
    callback = HudRuleDialog.ok,
}

-- DRAWING

-- How `label` sets text: its size, its color (by name in MenuStyle.color,
-- "label" without one), its line's height (40) and its font ("light").
local HEADING = { size = 26, color = "text" }
local FIELD_NAME = { size = 26 }
local NOTE = { size = 19, color = "dim", font = "regular" }
local LINE_NOTE = { size = 19, color = "dim", h = 30, font = "regular" }
local LEGEND = { size = 17, color = "dim", h = 30, font = "regular" }

---Text at x, y, in one of the styles above.
local function label(ctx, x, y, text, style)
    MenuStyle.beginAt(ctx, x, y)
    Gui:setFixedHeight(style.h or 40)
    Gui:text(text, MenuStyle.fontOf(style.font or "light", style.size), C[style.color or "label"])
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

local MARKS = {
    check = { { 0.18, 0.55, 0.42, 0.78 }, { 0.42, 0.78, 0.84, 0.24 } },
    cross = { { 0.22, 0.22, 0.78, 0.78 }, { 0.78, 0.22, 0.22, 0.78 } },
    warn = { { 0.5, 0.16, 0.5, 0.58 }, { 0.5, 0.84, 0.5, 0.85 } },
}

---A line of the verdict: a tinted box with a bar and a mark at its left.
local function message(ctx, y, color, mark, text)
    MenuStyle.beginAt(ctx, LEFT, y, TEXT_W, MESSAGE_H)
    Gui:setBackgroundColor(Color(color.r * 0.3, color.g * 0.3, color.b * 0.3, 0.6))
    Gui:rect()
    Gui:setFixedSize(4, MESSAGE_H)
    Gui:setPosition(0, 0)
    Gui:setBackgroundColor(color)
    for _, st in ipairs(MARKS[mark]) do
        Gui:strokeBetween(color, st[1], st[2], st[3], st[4], 0, 2.6)
        Gui:setFixedSize(20, 20)
        Gui:setPosition(16, (MESSAGE_H - 20) / 2)
        Gui:setStrokeRoundCaps(true)
    end
    Gui:beginStackContainer()
    Gui:setPosition(48, 0)
    Gui:setFixedHeight(MESSAGE_H)
    Gui:text(text, MenuStyle.fontOf("regular", 19), C.text)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(TEXT_W - 60)
    Gui:endContainer()
    Gui:endContainer()
end

local feedState = { values = {} }

---The verdict lines: the name's problem, the rule's errors, else "Reads
---fine" (and, in a game, whether it holds now); then its warnings.
local function verdict(ctx, y)
    local k = compiled()
    local lines = {}
    local problem = keepProblem()
    if problem then lines[#lines + 1] = { BAD, "cross", problem } end
    for _, e in ipairs(k.errors) do lines[#lines + 1] = { BAD, "cross", e } end
    if k.ok and not problem then
        local text = "Reads fine."
        if HudFeeds.ship then
            local holds = HudRules.test(d.text, HudRules.state(HudFeeds, feedState), conditions())
            text = text .. " Right now it is " .. tostring(holds) .. "."
        end
        lines[#lines + 1] = { GOOD, "check", text }
        if HudFeeds.ship and not HudFeeds.sensor and conditionDot(d.text) == SENSOR then
            lines[#lines + 1] = { WARN, "warn", "Your ship has no sensor: what this reads of one has no value." }
        end
    end
    for _, w in ipairs(k.warnings) do lines[#lines + 1] = { WARN, "warn", w } end
    for i = 1, math.min(#lines, MESSAGES) do
        message(ctx, y + (i - 1) * MESSAGE_PITCH, lines[i][1], lines[i][2], lines[i][3])
    end
end

local function renderAt(w, args, y, ctx)
    args.y = y
    w:render(ctx)
end

local function renderRows(ctx)
    local rows = d.chain.rows
    for i, row in ipairs(rows) do
        local slot, y = slots[i], ROW_Y + (i - 1) * ROW_PITCH
        if i > 1 then renderAt(slot.join, slot.joinArgs, y, ctx) end
        renderAt(slot.subject, slot.subjectArgs, y, ctx)
        renderAt(slot.op, slot.opArgs, y, ctx)
        local kind = kindOf(row)
        if kind == "enum" then
            renderAt(slot.state, slot.stateArgs, y, ctx)
        elseif kind == "num" then
            renderAt(slot.number, slot.numberArgs, y, ctx)
        end
        if glyphButton(ctx, COL.remove, y + 4.5, 31, "remove", #rows > 1, removeTip) then
            table.remove(rows, i)
            writeRows()
            break
        end
    end
end

---Everything in the panel below its band.
local function renderContents(ctx)
    local rule = d.kind == "rule"
    local n = d.chain and #d.chain.rows or 0
    label(ctx, LEFT, 100, rule and "When" or "Holds when", HEADING)
    local textHeadY
    if d.chain then
        renderRows(ctx)
        local addY = ROW_Y + n * ROW_PITCH
        renderAt(addButton, addArgs, addY, ctx)
        textHeadY = addY + 58
    else
        MenuStyle.beginAt(ctx, LEFT, ROW_Y, TEXT_W, 40)
        Gui:text('It has brackets, "and" mixed with "or", or over ' .. MAX_ROWS .. ' tests: edit it as text below.',
            MenuStyle.fontOf("regular", 20), C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        textHeadY = ROW_Y + 60
    end
    label(ctx, LEFT, textHeadY, "As text", HEADING)
    label(ctx, LEFT + 102, textHeadY, "edit either: they follow each other", NOTE)
    renderAt(textField, textArgs, textHeadY + 40, ctx)
    verdict(ctx, textHeadY + 98)
    if rule then
        label(ctx, LEFT, BOTTOM_Y, "Then show", FIELD_NAME)
        label(ctx, LEFT, BOTTOM_Y + 58, "Hold it after", FIELD_NAME)
        holdSlider:render(ctx)
        MenuStyle.beginAt(ctx, LEFT, BOTTOM_Y + 116, TEXT_W, 60)
        Gui:text("Hold keeps the mode a while after the rule stops holding, so the HUD doesn't flicker "
            .. "between modes.", MenuStyle.fontOf("regular", 19), C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMaxWidth(TEXT_W)
        Gui:setTextWrap(true)
        Gui:setTextAlign(AlignHorizontal.Left)
        Gui:endContainer()
        modeDropdown:render(ctx) -- last: its list opens over what's below it
    else
        label(ctx, LEFT, BOTTOM_Y, "Name", FIELD_NAME)
        label(ctx, LEFT, BOTTOM_Y + 58, "Shown as", FIELD_NAME)
        nameField:render(ctx)
        labelField:render(ctx)
        label(ctx, LEFT, BOTTOM_Y + 116, "Rules use the name; the rules list shows the label.", LINE_NOTE)
    end
    -- what rules can read
    label(ctx, LIST.x, 100, "What rules can read", HEADING)
    label(ctx, LIST.x + 262, 100, "click to add", NOTE)
    local legend = { { GOOD, "in the game" }, { SENSOR, "with a sensor" }, { LATER, "not yet" } }
    for i, entry in ipairs(legend) do
        local x = LIST.x + (i - 1) * 150
        MenuStyle.beginAt(ctx, x, 151, 9, 9)
        Gui:circle(entry[1], false)
        Gui:setFixedSize(9, 9)
        Gui:endContainer()
        label(ctx, x + 16, 140, entry[2], LEGEND)
    end
    MenuStyle.beginAt(ctx, LIST.x, LIST.y, LIST.w, LIST.h)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.bandRule)
    Gui:setBackgroundColor(C.arrowBox)
    listScale = ctx.s
    listScroll:render()
    Gui:endContainer()
    if d.index then deleteButton:render(ctx) end
    cancelButton:render(ctx)
    okButton:render(ctx)
end

local function title()
    if d.kind == "rule" then return d.index and "RULE " .. d.index or "NEW RULE" end
    return d.index and "CONDITION" or "NEW CONDITION"
end

--- The dialog, to add to the screen's contents (after what it covers).
HudRuleDialog.widget = UIComponent.MenuOverlay {
    visible = HudRuleDialog.isOpen,
    contents = {
        UIComponent.MenuPanel {
            x = X, y = Y, w = W, h = H, band = BAND,
            contents = {
                UIComponent.MenuLabel { x = LEFT, y = 14, h = 50, size = 36, text = title, color = C.text },
                UIComponent.MenuClose { x = W - 54, y = 14, callback = HudRuleDialog.close },
                widget(function(self, ctx) renderContents(ctx) end),
            },
        },
    },
}

return HudRuleDialog
