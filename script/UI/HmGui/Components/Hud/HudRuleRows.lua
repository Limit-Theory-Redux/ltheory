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
    return ((string.format("%.6f", n):gsub("0+$", ""):gsub("%.$", "")))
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

--- A condition or a yes-or-no variable, or `not` one, as a row; else nil.
local function nameRow(n, isCondition)
    local negated = n.t == "not" and n.a.t == "name"
    local name = n.t == "name" and n or negated and n.a
    if not name then return nil end
    local v = name.v
    if not (isCondition[v] or (VAR[v] and VAR[v].type == "bool")) then return nil end
    return { s = (isCondition[v] and "c:" or "v:") .. v, op = negated and "not" or "is" }
end

--- A state == or != one of its values as a row; else nil.
local function stateRow(n)
    local b = n.b
    if not ((b.t == "name" or b.t == "word") and (n.op == "==" or n.op == "!=")) then return nil end
    return { s = "v:" .. n.a.v, op = n.op == "==" and "is" or "not", val = b.v }
end

--- A number variable `var` (or since(event)) compared with a number as a
--- row; else nil.
local function numberRow(n, var)
    local a, b = n.a, n.b
    if b.t ~= "num" then return nil end
    if var and var.type == "num" then
        return { s = "v:" .. a.v, op = n.op, val = HudRuleRows.formatNumber(b.v, var.unit) }
    end
    local event = a.t == "call" and a.name == "since" and a.args[1]
    if event and event.t == "name" then
        return { s = "e:" .. event.v, op = n.op, val = HudRuleRows.formatNumber(b.v, "s") }
    end
    return nil
end

--- A test as a row, or nil when it isn't a simple one.
local function rowOf(n, isCondition)
    local row = nameRow(n, isCondition)
    if row or n.t ~= "cmp" then return row end
    local var = n.a.t == "name" and VAR[n.a.v]
    if var and var.type == "enum" then return stateRow(n) end
    return numberRow(n, var)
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

--- A since(event) row in words, through `add(text, strong)`: "hit in the
--- last 8s", "no hit for 8s", or else "seconds since hit is 8s".
local function eventWords(add, name, row)
    if row.op == "<" or row.op == "<=" then
        add(name, true)
        add(" in the last ")
        add(row.val, true)
    elseif row.op == ">" or row.op == ">=" then
        add("no ")
        add(name, true)
        add(" for ")
        add(row.val, true)
    else
        add("seconds since " .. name, false)
        add(" " .. OP_WORDS[row.op] .. " ")
        add(row.val, true)
    end
end

--- A row in words, through `add(text, strong)`; `labels` has the
--- conditions' labels by name.
local function rowWords(add, row, labels)
    local kind, name = row.s:sub(1, 1), row.s:sub(3)
    if kind == "e" then return eventWords(add, name, row) end
    local var = VAR[name]
    if kind == "c" or var.type == "bool" then
        if row.op == "not" then add("not ") end
        add(kind == "c" and labels[name] or words(name), true)
        return
    end
    local opWords = OP_WORDS[row.op]
    if var.type == "enum" then opWords = row.op == "not" and "is not" or "is" end
    add(words(name), true)
    add(" " .. opWords .. " ")
    add(row.val, true)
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
        rowWords(add, row, labels)
    end
    return pieces
end

--- Rule `text` with each name in it (as the rules read them: whole names, a
--- path like target.kind as one, nothing inside quotes) put through `f`.
local function eachName(text, f)
    local out, i = {}, 1
    while i <= #text do
        local c = text:sub(i, i)
        if c == '"' then
            local close = text:find('"', i + 1, true) or #text
            out[#out + 1] = text:sub(i, close)
            i = close + 1
        elseif c:match("[%a_]") and not text:sub(i - 1, i - 1):match("[%w_%.]") then
            local word = text:match("^[%a_][%w_%.]*", i)
            out[#out + 1] = f(word)
            i = i + #word
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return table.concat(out)
end

--- Whether rule `text` uses the name `name` (a condition's).
---@param text string
---@param name string
---@return boolean
function HudRuleRows.uses(text, name)
    local found = false
    eachName(text, function(word)
        found = found or word == name
        return word
    end)
    return found
end

--- Rule `text` with the name `old` (a condition's) renamed `new`.
---@param text string
---@param old string
---@param new string
---@return string
function HudRuleRows.rename(text, old, new)
    return eachName(text, function(word) return word == old and new or word end)
end

return HudRuleRows
