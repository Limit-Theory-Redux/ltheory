-- Rules (see HudRules) as rows of choices, for Settings: a rule that is a
-- chain of simple tests joined by one word (all "and", or all "or") shows as
-- rows, a test each. A row's subject (`subjects`) is a condition or a
-- yes-or-no variable (is / is not), a state (is / is not one of its values), a
-- number compared with a value, or the seconds since an event compared with a
-- value:
--
--   { s = "c:under_fire", op = "is" }
--   { s = "v:ship.hull", op = "<", val = "50%" }
--   { s = "v:drive.state", op = "not", val = "idle" }
--   { s = "e:hit", op = "<", val = "8s" }
--
-- `fromText` reads a rule into rows (nil when it isn't such a chain), `toText`
-- writes rows as a rule, and `phrase` says a rule in words for the rules list.

local HudRules = require("UI.HmGui.Components.Hud.HudRules")

local HudRuleRows = {}

--- How a row compares a number: the operator and its words.
HudRuleRows.NUMBER_OPS = {
    { op = "<", words = "is below" }, { op = "<=", words = "is at most" }, { op = ">", words = "is above" },
    { op = ">=", words = "is at least" }, { op = "==", words = "is" }, { op = "!=", words = "is not" },
}
local OP_WORDS = {}
for _, o in ipairs(HudRuleRows.NUMBER_OPS) do OP_WORDS[o.op] = o.words end

local VAR = HudRules.VAR

--- What a row can test, in the order Settings lists them: the conditions,
--- the variables, then the events. Each: `id` (as a row's `s`), `label`,
--- `kind` ("cond", "bool", "num" or "enum"), `name`, and for a variable its
--- `var`, for a number its `unit`.
---@param conditions table[]|nil
---@return table[]
function HudRuleRows.subjects(conditions)
    local list = {}
    for _, c in ipairs(conditions or {}) do
        list[#list + 1] = { id = "c:" .. c.name, label = c.label, kind = "cond", name = c.name }
    end
    for _, v in ipairs(HudRules.VARS) do
        list[#list + 1] = { id = "v:" .. v.path, label = v.path, kind = v.type, name = v.path, var = v, unit = v.unit }
    end
    for _, e in ipairs(HudRules.EVENTS) do
        list[#list + 1] = { id = "e:" .. e.id, label = "seconds since " .. e.id, kind = "num", name = e.id, unit = "s" }
    end
    return list
end

local function trim(n)
    return ((string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", "")))
end

--- Number `v` (in SI units, a fraction for %) as a rule writes it in `unit`.
---@param v number
---@param unit string
---@return string
function HudRuleRows.formatNumber(v, unit)
    if unit == "%" then return trim(v * 100) .. "%" end
    if (unit == "m" or unit == "m/s") and v >= 1000 and v % 100 == 0 then return trim(v / 1000) .. "k" .. unit end
    if unit == "s" and v > 0 and v < 1 then return trim(v * 1000) .. "ms" end
    return trim(v) .. (unit or "")
end

--- The tests of a chain joined by one word: the word and the tests, or nil.
local function chain(ast)
    local leaves, join = {}, nil
    local function flatten(n)
        if (n.t == "and" or n.t == "or") and (join == nil or join == n.t) then
            join = n.t
            flatten(n.a)
            flatten(n.b)
        else
            leaves[#leaves + 1] = n
        end
    end
    flatten(ast)
    return join or "and", leaves
end

--- A test as a row, or nil when it isn't a simple one.
local function rowOf(n, isCondition)
    local negated = n.t == "not" and n.a.t == "name"
    local name = n.t == "name" and n or negated and n.a
    if name and (isCondition[name.v] or (VAR[name.v] and VAR[name.v].type == "bool")) then
        return { s = (isCondition[name.v] and "c:" or "v:") .. name.v, op = negated and "not" or "is" }
    end
    if n.t ~= "cmp" then return nil end
    local a, b = n.a, n.b
    local var = a.t == "name" and VAR[a.v]
    if var and var.type == "enum" and (b.t == "name" or b.t == "word") and (n.op == "==" or n.op == "!=") then
        return { s = "v:" .. a.v, op = n.op == "==" and "is" or "not", val = b.v }
    end
    if var and var.type == "num" and b.t == "num" then
        return { s = "v:" .. a.v, op = n.op, val = HudRuleRows.formatNumber(b.v, var.unit) }
    end
    if a.t == "call" and a.name == "since" and a.args[1] and a.args[1].t == "name" and b.t == "num" then
        return { s = "e:" .. a.args[1].v, op = n.op, val = HudRuleRows.formatNumber(b.v, "s") }
    end
    return nil
end

--- Rule `text` as rows: `{ join = "and"|"or", rows = {...} }`, or nil when it
--- doesn't read or isn't a chain of simple tests.
---@param text string
---@param conditions table[]|nil
---@return { join: string, rows: table[] }|nil
function HudRuleRows.fromText(text, conditions)
    local k = HudRules.compile(text, conditions)
    if not k.ast then return nil end
    local isCondition = {}
    for _, c in ipairs(conditions or {}) do isCondition[c.name] = true end
    local join, leaves = chain(k.ast)
    local rows = {}
    for i, leaf in ipairs(leaves) do
        rows[i] = rowOf(leaf, isCondition)
        if not rows[i] then return nil end
    end
    return { join = join, rows = rows }
end

--- A row as a test in a rule.
---@param row table
---@return string
function HudRuleRows.rowText(row)
    local kind, name = row.s:sub(1, 1), row.s:sub(3)
    if kind == "e" then return string.format("since(%s) %s %s", name, row.op, row.val or "") end
    local var = VAR[name]
    if kind == "c" or (var and var.type == "bool") then return row.op == "not" and "not " .. name or name end
    if var and var.type == "enum" then
        return string.format("%s %s %s", name, row.op == "not" and "!=" or "==", row.val or "")
    end
    return string.format("%s %s %s", name, row.op, row.val or "")
end

--- Rows as a rule, joined by `join` ("and" or "or").
---@param rows table[]
---@param join string
---@return string
function HudRuleRows.toText(rows, join)
    local parts = {}
    for i, row in ipairs(rows) do parts[i] = HudRuleRows.rowText(row) end
    return table.concat(parts, " " .. join .. " ")
end

--- A variable's path in words: without "ship.", dots and underscores as spaces.
local function words(path)
    return (path:gsub("^ship%.", ""):gsub("[%._]", " "))
end

--- Rule `text` in words, for the rules list: a list of pieces `{ text, strong }`
--- (strong: a name or a value). A rule that isn't a chain of simple tests is
--- its own text, as one piece with `code` set.
---@param text string
---@param conditions table[]|nil
---@return table[]
function HudRuleRows.phrase(text, conditions)
    local chained = HudRuleRows.fromText(text, conditions)
    if not chained then return { { text = text, code = true } } end
    local labels = {}
    for _, c in ipairs(conditions or {}) do labels[c.name] = c.label end
    local pieces = {}
    local function add(str, strong) pieces[#pieces + 1] = { text = str, strong = strong == true } end
    for i, row in ipairs(chained.rows) do
        if i > 1 then add(" " .. chained.join .. " ") end
        local kind, name = row.s:sub(1, 1), row.s:sub(3)
        local var = VAR[name]
        if kind == "c" or (kind == "v" and var.type == "bool") then
            if row.op == "not" then add("not ") end
            add(kind == "c" and labels[name] or words(name), true)
        elseif kind == "e" and (row.op == "<" or row.op == "<=") then
            add(name, true)
            add(" in the last ")
            add(row.val, true)
        elseif kind == "e" and (row.op == ">" or row.op == ">=") then
            add("no ")
            add(name, true)
            add(" for ")
            add(row.val, true)
        else
            add(kind == "e" and "seconds since " .. name or words(name), kind ~= "e")
            local isState = kind ~= "e" and var and var.type == "enum"
            add(" " .. (isState and (row.op == "not" and "is not" or "is") or OP_WORDS[row.op]) .. " ")
            add(row.val, true)
        end
    end
    return pieces
end

return HudRuleRows
