-- The HUD's rules: a small language for the situations the HUD switches its
-- modes for (see HudModeRules), read from the HUD feeds.
--
--   since(hit) < 8s or locked_on
--   drive.state in [charging, active, decelerating]
--   target.kind == station and target.distance < 10km
--
-- A rule reads variables (`VARS`: your ship, flight, navigation, the sensor),
-- the time since an event (`since(name)`, `EVENTS`) and the profile's named
-- conditions, each itself a rule. Words: and, or, not, in, true, false;
-- comparisons == != < <= > >=; `x in [a, b]` for a state that is one of
-- several; brackets. A state can only be == or != one of its values. Numbers
-- can carry a unit, kept in SI units: % (a hundredth), s, ms, m, km, m/s,
-- km/s; a number of the wrong unit for what it's compared with is an error.
--
-- A variable can have no value (no target, no sensor): a comparison with it is
-- false, and as a yes or no it counts as no. Variables and events that aren't
-- in the game yet always have none (`later`); a rule that reads them gets a
-- warning, not an error. So does one that reads since(mode), which the rules'
-- own switches set.
--
-- `compile` reads and checks a rule, with its errors and warnings in plain
-- words for Settings (an unknown name gets a "Did you mean ...?"); `state`
-- builds what rules read from the HUD feeds; `test` answers a rule for a
-- state; `pick` runs a list of rules.

local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SensorKinds = require("Modules.Sensors.SensorKinds")
local SensorPicture = require("Modules.Sensors.SensorPicture")

local HudRules = {}

--- What rules can read: `path`, `type` ("num", "bool" or "enum"), a number's
--- `unit` ("" for a count), a state's `values`, the `group` and `text` the
--- Settings list shows, and `later` (with what it `needs`) for those not in
--- the game yet.
HudRules.VARS = {
    { path = "ship.hull", type = "num", unit = "%", group = "Your ship", text = "Your hull, 0 to 100%." },
    { path = "ship.shield", type = "num", unit = "%", group = "Your ship",
        text = "Your shield, 0 to 100% (0 without a shield)." },
    { path = "speed", type = "num", unit = "m/s", group = "Flight", text = "Your speed." },
    { path = "camera", type = "enum", values = { "first_person", "chase", "orbit", "free", "rts" },
        group = "Flight", text = "The camera mode." },
    { path = "drive.state", type = "enum", values = { "idle", "charging", "active", "decelerating" },
        group = "Navigation", text = "The travel drive." },
    { path = "drive.charge", type = "num", unit = "%", group = "Navigation",
        text = "How far the travel drive has charged." },
    { path = "autopilot.on", type = "bool", group = "Navigation", text = "The autopilot flies your ship." },
    { path = "autopilot.eta", type = "num", unit = "s", group = "Navigation",
        text = "Seconds to the autopilot's destination (no value while it doesn't know)." },
    { path = "zone", type = "enum", values = { "star", "planet", "moon", "open_space" }, group = "Navigation",
        text = "The gravity zone you're in." },
    { path = "dock.state", type = "enum", values = { "none", "approaching", "entering", "docked", "leaving" },
        group = "Navigation", text = "The docking, which flies your ship from the approach until it's clear "
            .. "of the port again; none while you fly it." },
    { path = "target.exists", type = "bool", group = "Sensor", text = "Your sensor has a target, heard or not." },
    { path = "target.tier", type = "num", unit = "", group = "Sensor",
        text = "What your sensor knows of the target: 0 nothing, 1 heard, 2 classed, 3 identified, "
            .. "4 fully scanned." },
    { path = "target.kind", type = "enum",
        values = { "none", "unknown", "ship", "station", "asteroid", "planet", "star", "wreck" }, group = "Sensor",
        text = "What the target is, once it's classed (L2): unknown before, none without a target." },
    { path = "target.standing", type = "enum",
        values = { "none", "unknown", "hostile", "neutral", "friendly", "owned" }, group = "Sensor",
        text = "The target's standing, once it's classed (L2): unknown before, none without a target." },
    { path = "target.distance", type = "num", unit = "m", group = "Sensor",
        text = "Distance to the target (no value without one)." },
    { path = "contacts.heard", type = "num", unit = "", group = "Sensor",
        text = "How many contacts your sensor and your other ships hear (not stars, planets and rocks)." },
    { path = "contacts.hostile", type = "num", unit = "", group = "Sensor",
        text = "Those of them that are classed as hostile." },
    { path = "contacts.nearest_hostile", type = "num", unit = "m", group = "Sensor",
        text = "Distance to the nearest of those (no value without one)." },
    { path = "scanning", type = "bool", group = "Sensor", text = "Your sensor is scanning its target." },
    { path = "heard_within", type = "num", unit = "m", group = "Sensor",
        text = "How far others can hear your ship (no value without a sensor)." },
    { path = "locked_on", type = "bool", group = "Combat", text = "A guided missile is homing on you." },
    { path = "weapons.capacitor", type = "num", unit = "%", group = "Combat",
        text = "The charge your weapons, your boost and your cloak draw on (no value without a capacitor)." },
    { path = "weapons.firing", type = "bool", group = "Combat", text = "You're firing." },
}

--- The events `since(name)` can read: `id`, the `text` Settings shows,
--- `sensor` for those only a sensor sends, and `later` for those nothing in
--- the game sends yet. Each is a HudFeeds event.
HudRules.EVENTS = {
    { id = "hit", text = "your shield or hull dropped" },
    { id = "speed", text = "your speed changed" },
    { id = "drive", text = "the travel drive or the autopilot is at work" },
    { id = "zone", text = "you entered another gravity zone" },
    { id = "camera", text = "the camera mode changed" },
    { id = "contact", text = "your sensor heard something new", sensor = true },
    { id = "tier", text = "your sensor knows a contact better", sensor = true },
    { id = "target", text = "you picked a new target", sensor = true },
    { id = "scan", text = "your sensor scanned", sensor = true },
    { id = "pulse", text = "your sensor sent a pulse", sensor = true },
    { id = "mode", text = "the HUD's mode changed" },
    { id = "fire", text = "you fired" },
    { id = "missile", text = "a guided missile homes on you" },
    { id = "lock", text = "something locked on to you", later = true },
    { id = "scanned", text = "someone scanned you", later = true },
}

--- A condition's name: a lowercase word (letters, digits, _), at most this long.
HudRules.NAME_PATTERN, HudRules.NAME_LENGTH = "^[a-z_][a-z0-9_]*$", 40
--- A rule's text (or a condition's): at most this many characters.
HudRules.TEXT_LENGTH = 400

local VARS, EVENTS = HudRules.VARS, HudRules.EVENTS
local VAR, EVENT, EVENT_IDS = {}, {}, {}
for _, v in ipairs(VARS) do VAR[v.path] = v end
for i, e in ipairs(EVENTS) do EVENT[e.id], EVENT_IDS[i] = e, e.id end
HudRules.VAR, HudRules.EVENT = VAR, EVENT

local KEYWORDS = { ["and"] = true, ["or"] = true, ["not"] = true, ["in"] = true, ["true"] = true, ["false"] = true }
local UNITS = { ["%"] = 0.01, s = 1, ms = 0.001, m = 1, km = 1000, ["m/s"] = 1, ["km/s"] = 1000 }
local UNIT_ORDER = { "km/s", "m/s", "km", "ms", "m", "s", "%" } -- the longest that fits wins
local FAMILY = { ["%"] = "%", s = "s", ms = "s", m = "m", km = "m", ["m/s"] = "m/s", ["km/s"] = "m/s" }
local EXAMPLE = { ["%"] = "50%", s = "8s", m = "10km", ["m/s"] = "100m/s", [""] = "1" }
local OPS2 = { ["=="] = true, ["!="] = true, ["<="] = true, [">="] = true }
local OPS1 = { ["<"] = true, [">"] = true, ["("] = true, [")"] = true, ["["] = true, ["]"] = true, [","] = true }
local MAX_DEPTH = 8 -- conditions inside conditions, at most this deep

local function contains(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

--- Stops reading a rule with `message`; `compile` turns it into an error.
local function fail(message, ...)
    error({ rule = string.format(message, ...) }, 0)
end

local function snippet(src, i)
    return (src:sub(i, i + 11):gsub("%s+$", ""))
end

--- The rule's tokens: { k = kind, v = value, unit, text }.
local function tokenize(src)
    local out, i = {}, 1
    while true do
        i = src:find("%S", i)
        if not i then return out end
        local c = src:sub(i, i)
        local num = src:match("^%d+%.%d+", i) or src:match("^%d+", i)
        if num then
            local j, unit = i + #num, ""
            for _, u in ipairs(UNIT_ORDER) do
                if src:sub(j, j + #u - 1) == u and not src:sub(j + #u, j + #u):match("[%a_]") then
                    unit = u
                    break
                end
            end
            if unit == "" and src:sub(j, j):match("[%a_]") then fail("I can't read \"%s\"", snippet(src, i)) end
            out[#out + 1] = { k = "num", v = tonumber(num) * (UNITS[unit] or 1), unit = unit, text = num .. unit }
            i = j + #unit
        elseif c:match("[%a_]") then
            local word = src:match("^[%a_][%w_%.]*", i)
            out[#out + 1] = KEYWORDS[word] and { k = word, text = word } or { k = "id", v = word, text = word }
            i = i + #word
        elseif c == '"' then
            local close = src:find('"', i + 1, true)
            if not close then fail("A quote isn't closed") end
            out[#out + 1] = { k = "str", v = src:sub(i + 1, close - 1), text = src:sub(i, close) }
            i = close + 1
        elseif OPS2[src:sub(i, i + 1)] then
            out[#out + 1] = { k = src:sub(i, i + 1), text = src:sub(i, i + 1) }
            i = i + 2
        elseif OPS1[c] then
            out[#out + 1] = { k = c, text = c }
            i = i + 1
        else
            fail("I can't read \"%s\"", snippet(src, i))
        end
    end
end

--- The rule as a tree: num { v, unit }, word { v } (a quoted word), bool
--- { v }, name { v }, call { name, args }, cmp { op, a, b }, in { a, list },
--- not { a }, and { a, b }, or { a, b }; each with its type in `t`.
local function parse(src)
    local toks, i = tokenize(src), 1
    local END = { k = "end", text = "" }
    local function peek() return toks[i] or END end
    local function take(k)
        local tok = peek()
        if tok.k ~= k then
            if k == "end" then fail("There's something left over: \"%s\"", tok.text) end
            fail("Expected \"%s\" here", k)
        end
        i = i + 1
        return tok
    end
    local orExpr
    local function primary()
        local tok = peek()
        if tok.k == "(" then
            i = i + 1
            local e = orExpr()
            take(")")
            return e
        end
        if tok.k == "num" then i = i + 1; return { t = "num", v = tok.v, unit = tok.unit } end
        if tok.k == "str" then i = i + 1; return { t = "word", v = tok.v } end
        if tok.k == "true" or tok.k == "false" then i = i + 1; return { t = "bool", v = tok.k == "true" } end
        if tok.k == "id" then
            i = i + 1
            if peek().k ~= "(" then return { t = "name", v = tok.v } end
            i = i + 1
            local args = {}
            if peek().k ~= ")" then
                args[1] = primary()
                while peek().k == "," do
                    i = i + 1
                    args[#args + 1] = primary()
                end
            end
            take(")")
            return { t = "call", name = tok.v, args = args }
        end
        if tok.k == "end" then fail("The rule stops too early") end
        fail("Didn't expect \"%s\" here", tok.text)
    end
    local function comparison()
        local a = primary()
        local tok = peek()
        if tok.k == "==" or tok.k == "!=" or tok.k == "<" or tok.k == "<=" or tok.k == ">" or tok.k == ">=" then
            i = i + 1
            return { t = "cmp", op = tok.k, a = a, b = primary() }
        end
        if tok.k == "in" then
            i = i + 1
            take("[")
            local list = { primary() }
            while peek().k == "," do
                i = i + 1
                list[#list + 1] = primary()
            end
            take("]")
            return { t = "in", a = a, list = list }
        end
        return a
    end
    local function notExpr()
        if peek().k == "not" then
            i = i + 1
            return { t = "not", a = notExpr() }
        end
        return comparison()
    end
    local function andExpr()
        local a = notExpr()
        while peek().k == "and" do
            i = i + 1
            a = { t = "and", a = a, b = notExpr() }
        end
        return a
    end
    orExpr = function()
        local a = andExpr()
        while peek().k == "or" do
            i = i + 1
            a = { t = "or", a = a, b = andExpr() }
        end
        return a
    end
    local e = orExpr()
    take("end")
    return e
end

local function distance(a, b)
    local row = {}
    for j = 0, #b do row[j] = j end
    for i = 1, #a do
        local diag = row[0]
        row[0] = i
        for j = 1, #b do
            local up = row[j]
            row[j] = math.min(row[j] + 1, row[j - 1] + 1, diag + (a:sub(i, i) == b:sub(j, j) and 0 or 1))
            diag = up
        end
    end
    return row[#b]
end

--- The name in `names` closest to `word` (its last part counts too), or nil
--- when none is close.
local function suggest(word, names)
    local best, bestDistance = nil, math.huge
    for _, name in ipairs(names) do
        local tail = name:match("([^%.]+)$") or name
        local d = math.min(distance(word, name), distance(word, tail) + 1)
        if d < bestDistance then best, bestDistance = name, d end
    end
    return bestDistance <= math.max(2, math.floor(#word / 3)) and best or nil
end

-- Contexts: per list of conditions (by their names and rules), their names
-- and the rules read and compiled with them, so a rule is read once.
local contexts, contextCount = {}, 0
local NO_CONDITIONS = {}
-- The context of each conditions list already seen: profiles replace their
-- lists rather than change them, so the rules that run each frame skip the key.
local contextOf = setmetatable({}, { __mode = "k" })

local function context(conditions)
    conditions = conditions or NO_CONDITIONS
    local ctx = contextOf[conditions]
    if ctx then return ctx end
    local parts = {}
    for i, c in ipairs(conditions) do parts[i] = c.name .. "=" .. c.expr end
    local key = table.concat(parts, "\n")
    ctx = contexts[key]
    if not ctx then
        if contextCount >= 32 then contexts, contextCount = {}, 0 end
        ctx = { byName = {}, names = {}, parsed = {}, compiled = {} }
        for _, v in ipairs(VARS) do ctx.names[#ctx.names + 1] = v.path end
        for _, c in ipairs(conditions) do
            ctx.byName[c.name] = c
            ctx.names[#ctx.names + 1] = c.name
        end
        contexts[key], contextCount = ctx, contextCount + 1
    end
    contextOf[conditions] = ctx
    return ctx
end

--- `text` read into a tree, or false and why.
local function parsed(ctx, text)
    local entry = ctx.parsed[text]
    if not entry then
        local ok, result = pcall(parse, text)
        if not ok and type(result) ~= "table" then error(result, 0) end
        entry = ok and { ast = result } or { ast = false, problem = result.rule }
        ctx.parsed[text] = entry
    end
    return entry.ast, entry.problem
end

--- The names a tree reads (not the events in since()).
local function namesIn(n, out)
    if n.t == "name" then out[#out + 1] = n.v end
    if n.a then namesIn(n.a, out) end
    if n.b then namesIn(n.b, out) end
    for _, item in ipairs(n.list or NO_CONDITIONS) do namesIn(item, out) end
    return out
end

--- Whether condition `from` uses condition `target`, itself or through others.
local function reaches(ctx, from, target, visited)
    if visited[from] then return false end
    visited[from] = true
    local ast = parsed(ctx, ctx.byName[from].expr)
    if not ast then return false end
    for _, name in ipairs(namesIn(ast, {})) do
        if name == target or (ctx.byName[name] and reaches(ctx, name, target, visited)) then return true end
    end
    return false
end

--- The errors and warnings in a rule's tree; `self`, the condition it is.
local function check(ast, ctx, self)
    local errors, warnings, said = {}, {}, {}
    local function add(list, message, ...)
        message = string.format(message, ...)
        if not said[message] then
            said[message] = true
            list[#list + 1] = message
        end
    end
    local function unknown(word)
        local s = suggest(word, ctx.names)
        if s then add(errors, "\"%s\" isn't something rules can read. Did you mean %s?", word, s)
        else add(errors, "\"%s\" isn't something rules can read", word) end
    end
    local function valueText(n)
        return n.v ~= nil and tostring(n.v) or "that"
    end

    local walk
    local function needBool(n)
        local kind, info = walk(n)
        if kind == "bool" then return end
        if kind == "unknown" then
            unknown(info)
        elseif kind == "num" then
            if n.t == "name" then
                add(errors, "A number on its own isn't yes or no: compare it, like %s < %s", n.v,
                    EXAMPLE[VAR[n.v].unit])
            elseif n.t == "call" then
                add(errors, "A number on its own isn't yes or no: compare it, like since(hit) < 8s")
            else
                add(errors, "A number on its own isn't yes or no")
            end
        elseif kind == "enum" then
            local values = VAR[info].values
            add(errors, "%s needs a value, like %s == %s", info, info, values[2] or values[1])
        else
            add(errors, "\"%s\" on its own isn't yes or no", valueText(n))
        end
    end

    --- A number literal compared with a number variable or since(): of its unit.
    local function units(subject, literal)
        if literal.t ~= "num" then return end
        local unit, label
        if subject.t == "call" and subject.name == "since" and subject.args[1] then
            unit, label = "s", "since(" .. valueText(subject.args[1]) .. ")"
        elseif subject.t == "name" and VAR[subject.v] and VAR[subject.v].type == "num" then
            unit, label = VAR[subject.v].unit, subject.v
        else
            return
        end
        if literal.unit ~= "" then
            if unit == "" then
                add(errors, "%s is a count: write it without a unit", label)
            elseif FAMILY[literal.unit] ~= FAMILY[unit] then
                add(errors, "%s is in %s, not %s", label, unit, literal.unit)
            end
        elseif unit == "%" and literal.v > 1 then
            add(errors, "%s goes from 0 to 100%%: did you mean %s%%?", label, tostring(literal.v))
        end
    end

    --- A comparison of state `path` with `other`: that must be one of its
    --- values, and the comparison == or !=.
    local function compareState(n, path, other)
        local values = VAR[path].values
        if (other.t == "name" or other.t == "word") and not VAR[other.v] then
            if not contains(values, other.v) then
                local s = suggest(other.v, values)
                if s then add(errors, "\"%s\" isn't a value of %s. Did you mean %s?", other.v, path, s)
                else add(errors, "\"%s\" isn't a value of %s (%s)", other.v, path, table.concat(values, ", ")) end
            end
        else
            add(errors, "%s is a state: compare it with one of %s", path, table.concat(values, ", "))
        end
        if n.op ~= "==" and n.op ~= "!=" then add(errors, "%s can only be == or != a state", path) end
    end

    local function compare(n)
        local ka, ia = walk(n.a)
        local kb, ib = walk(n.b)
        if ka == "enum" then return compareState(n, ia, n.b) end
        if kb == "enum" then return compareState(n, ib, n.a) end
        if ka == "unknown" then unknown(ia) end
        if kb == "unknown" then unknown(ib) end
        if ka == "unknown" or kb == "unknown" then return end
        if (ka == "num") ~= (kb == "num") then
            add(errors, "That compares a number with something that isn't one")
        elseif ka ~= kb then
            add(errors, "Those two can't be compared")
        elseif ka ~= "num" and n.op ~= "==" and n.op ~= "!=" then
            add(errors, "Only numbers can be compared with %s", n.op)
        elseif ka == "num" then
            units(n.a, n.b)
            units(n.b, n.a)
        end
    end

    local function within(n)
        local kind, info = walk(n.a)
        if kind ~= "enum" then
            if kind == "unknown" then unknown(info) end
            add(errors, "\"in [...]\" works on states, like drive.state in [charging, active]")
            return
        end
        local values = VAR[info].values
        for _, item in ipairs(n.list) do
            if not ((item.t == "name" or item.t == "word") and contains(values, item.v)) then
                add(errors, "\"%s\" isn't a value of %s (%s)", valueText(item), info, table.concat(values, ", "))
            end
        end
    end

    --- A name's kind: a variable's type (and its path), "bool" for a
    --- condition, else "unknown" (and the word).
    local function nameKind(n)
        local var = VAR[n.v]
        if var then
            if var.later then
                add(warnings, "%s isn't in the game yet (it needs %s): for now it has no value", n.v, var.needs)
            end
            return var.type, n.v
        end
        if not ctx.byName[n.v] then return "unknown", n.v end
        if self and n.v == self then
            add(errors, "%s uses itself", self)
        elseif self and reaches(ctx, n.v, self, {}) then
            add(errors, "%s leads back to %s", n.v, self)
        end
        return "bool"
    end

    --- A call's kind, "num": since(event), with an error for anything else,
    --- a warning for an event nothing sends yet and one for since(mode).
    local function callKind(n)
        local a = n.args[1]
        if n.name ~= "since" then
            add(errors, "There's no %s(); rules know since(event)", n.name)
        elseif #n.args ~= 1 or a.t ~= "name" then
            add(errors, "since() needs one event, like since(hit)")
        elseif not EVENT[a.v] then
            local s = suggest(a.v, EVENT_IDS)
            if s then add(errors, "\"%s\" isn't an event. Did you mean since(%s)?", a.v, s)
            else add(errors, "\"%s\" isn't an event", a.v) end
        elseif EVENT[a.v].later then
            add(warnings, "since(%s): nothing in the game sends it yet (%s), so for now it never happened", a.v,
                EVENT[a.v].text)
        elseif a.v == "mode" then
            add(warnings, "since(mode): the rules' own switches set it too, so a rule that reads it can keep "
                .. "switching modes by itself")
        end
        return "num"
    end

    --- A node's kind: "num", "bool", "str", "enum" (and its path) or
    --- "unknown" (and the word).
    walk = function(n)
        local t = n.t
        if t == "num" then return "num" end
        if t == "bool" then return "bool" end
        if t == "word" then return "str" end
        if t == "name" then return nameKind(n) end
        if t == "call" then return callKind(n) end
        if t == "not" then
            needBool(n.a)
        elseif t == "and" or t == "or" then
            needBool(n.a)
            needBool(n.b)
        elseif t == "cmp" then
            compare(n)
        elseif t == "in" then
            within(n)
        end
        return "bool"
    end

    needBool(ast)
    return errors, warnings
end

---@class HudRuleCompiled
---@field ok boolean it reads and checks without errors
---@field ast table|nil the rule's tree, when it reads
---@field errors string[]
---@field warnings string[]

local function compile(ctx, text, self)
    if type(text) ~= "string" then return { ok = false, errors = { "Write a rule" }, warnings = {} } end
    local key = self and text .. "\0" .. self or text
    local result = ctx.compiled[key]
    if result then return result end
    if not text:find("%S") then
        result = { ok = false, errors = { "Write a rule" }, warnings = {} }
    else
        local ast, problem = parsed(ctx, text)
        if not ast then
            result = { ok = false, errors = { problem }, warnings = {} }
        else
            local errors, warnings = check(ast, ctx, self)
            result = { ok = #errors == 0, ast = ast, errors = errors, warnings = warnings }
        end
    end
    ctx.compiled[key] = result
    return result
end

local evaluate

--- A name's value: a variable's (nil: it has none), a condition's answer
--- (false past MAX_DEPTH conditions deep), else the word: a state's value.
local function nameValue(ctx, n, state, depth)
    if VAR[n.v] then return state.values[n.v] end
    local cond = ctx.byName[n.v]
    if not cond then return n.v end
    if depth >= MAX_DEPTH then return false end
    local k = compile(ctx, cond.expr, cond.name)
    return k.ok and evaluate(ctx, k.ast, state, depth + 1) == true
end

--- Comparison `op` of values `a` and `b`: false when either has none, and
--- for < <= > >= unless both are numbers.
local function compareValues(op, a, b)
    if a == nil or b == nil then return false end
    if op == "==" then return a == b end
    if op == "!=" then return a ~= b end
    if type(a) ~= "number" or type(b) ~= "number" then return false end
    if op == "<" then return a < b end
    if op == "<=" then return a <= b end
    if op == ">" then return a > b end
    return a >= b
end

--- Whether `x in [...]` holds: x is one of the list's values.
local function oneOf(ctx, n, state, depth)
    local a = evaluate(ctx, n.a, state, depth)
    for _, item in ipairs(n.list) do
        if item.v == a then return true end
    end
    return false
end

evaluate = function(ctx, n, state, depth)
    local t = n.t
    if t == "num" or t == "bool" or t == "word" then return n.v end
    if t == "name" then return nameValue(ctx, n, state, depth) end
    if t == "call" then
        local at = state.events[n.args[1].v]
        return at and state.time - at or math.huge
    end
    if t == "not" then return evaluate(ctx, n.a, state, depth) ~= true end
    if t == "and" then
        return evaluate(ctx, n.a, state, depth) == true and evaluate(ctx, n.b, state, depth) == true
    end
    if t == "or" then
        return evaluate(ctx, n.a, state, depth) == true or evaluate(ctx, n.b, state, depth) == true
    end
    if t == "cmp" then
        return compareValues(n.op, evaluate(ctx, n.a, state, depth), evaluate(ctx, n.b, state, depth))
    end
    if t == "in" then return oneOf(ctx, n, state, depth) end
    return false
end

--- Reads and checks rule `text` with the profile's `conditions` ({ name,
--- label, expr }); `self` names the condition `text` is the rule of, which
--- mustn't use itself. The result is shared: read it, don't change it.
---@param text string
---@param conditions table[]|nil
---@param self string|nil
---@return HudRuleCompiled
function HudRules.compile(text, conditions, self)
    return compile(context(conditions), text, self)
end

--- Whether rule `text` holds in `state` (false when it doesn't compile).
---@param text string
---@param state table from `HudRules.state`
---@param conditions table[]|nil
---@return boolean
function HudRules.test(text, state, conditions)
    local ctx = context(conditions)
    local k = compile(ctx, text)
    return k.ok and evaluate(ctx, k.ast, state, 0) == true
end

--- Runs `rules` ({ when, mode, hold }) in order for `state`: the first that
--- holds, or held less than its `hold` seconds ago, picks its mode; when none
--- does, `otherwise`. `memory` (kept by the caller, empty to start) has when
--- each rule last held, by its place in the list. Returns the mode and the
--- rule's place (nil for `otherwise`).
---@param rules table[]
---@param otherwise string
---@param state table from `HudRules.state`
---@param conditions table[]|nil
---@param memory table<integer, number>
---@return string mode
---@return integer|nil rule
function HudRules.pick(rules, otherwise, state, conditions, memory)
    local ctx = context(conditions)
    local picked
    for i, rule in ipairs(rules) do
        local k = compile(ctx, rule.when)
        local ok = k.ok and evaluate(ctx, k.ast, state, 0) == true
        if ok then memory[i] = state.time end
        local held = not ok and (rule.hold or 0) > 0 and memory[i] ~= nil and state.time - memory[i] < rule.hold
        if (ok or held) and not picked then picked = i end
    end
    return picked and rules[picked].mode or otherwise, picked
end

--- Why `name` can't name a condition (a word of the rules, something they
--- read, a state's value), or nil when it can.
---@param name string
---@return string|nil
function HudRules.nameTaken(name)
    if KEYWORDS[name] then return "a word of the rules" end
    if VAR[name] then return "something rules read" end
    if EVENT[name] then return "an event since() reads" end
    for _, v in ipairs(VARS) do
        if v.values and contains(v.values, name) then return "a value of " .. v.path end
    end
    return nil
end

local CAMERAS = { FirstPerson = "first_person", Chase = "chase", Orbit = "orbit", Free = "free", RTS = "rts" }

local function zoneName(zone)
    local Z = Enums.GravityWellZone
    if zone == Z.Star then return "star" end
    if zone == Z.Planet then return "planet" end
    if zone == Z.Moon then return "moon" end
    return "open_space"
end

--- Your hull and shield, your speed and the camera mode.
local function shipValues(v, ship, flight, view)
    v["ship.hull"] = ship and ship.hull or nil
    v["ship.shield"] = ship and ship.shield or nil
    v["speed"] = flight and flight.speed / UniverseScaleConfig.globalScale or nil
    v["camera"] = view and (CAMERAS[view.cameraName] or tostring(view.cameraName):lower()) or nil
end

--- The travel drive, the autopilot, the gravity zone and the docking.
local function navigationValues(v, nav)
    v["drive.state"] = nav and nav.driveState or nil
    v["drive.charge"] = nav and nav.driveCharge or nil
    v["autopilot.on"] = nav ~= nil and nav.autopilot
    v["autopilot.eta"] = nav and nav.autopilot and nav.autopilotEta > 0 and nav.autopilotEta or nil
    v["zone"] = nav and zoneName(nav.zoneType) or nil
    v["dock.state"] = nav and nav.dockState or nil
end

--- What target contact `c` is, or its standing (`key`), once it's classed
--- (tier 2): `default` if it doesn't say, unknown before (no contact too),
--- none without a target.
local function classed(exists, c, tier, key, default)
    if not exists then return "none" end
    if tier < 2 then return "unknown" end
    return c.object[key] or default
end

--- The sensor's target: whether there is one (heard or not), what the
--- sensor knows of it, what it is, its standing and its distance.
local function targetValues(v, sensor)
    local c = sensor and sensor.target and sensor.target.contact
    local exists = c ~= nil or (sensor ~= nil and sensor.targeted == true)
    local tier = c and math.max(c.reading.tier, c.known) or 0
    v["target.exists"] = exists
    v["target.tier"] = tier
    v["target.kind"] = classed(exists, c, tier, "kind", "unknown")
    v["target.standing"] = classed(exists, c, tier, "standing", "neutral")
    v["target.distance"] = c and c.distance or nil
end

--- The contacts the sensor hears, or another ship of the player's (natural
--- bodies don't count), the hostile ones among them and the nearest of those;
--- whether it scans, and how far others hear your ship.
local function contactValues(v, sensor)
    local heard, hostile, nearest = 0, 0, nil
    for _, contact in ipairs(sensor and sensor.objects or NO_CONDITIONS) do
        local natural = SensorKinds[contact.object.kind].natural
        if not natural and not contact.ghost and SensorPicture.tierNow(contact) >= 1 then
            heard = heard + 1
            if math.max(contact.known, contact.shared or 0) >= 2 and contact.object.standing == "hostile" then
                hostile = hostile + 1
                nearest = math.min(nearest or math.huge, contact.distance)
            end
        end
    end
    v["contacts.heard"], v["contacts.hostile"], v["contacts.nearest_hostile"] = heard, hostile, nearest
    v["scanning"] = sensor ~= nil and sensor.scanning
    v["heard_within"] = sensor and sensor.heardWithin or nil
end

--- What rules read, from the HUD feeds (see HudFeeds): `values` by variable
--- path (nil: no value), and the feeds' clock and events. Fills `into` when
--- given, to keep using one table.
---@param feeds HudFeeds
---@param into table|nil
---@return { values: table<string, any>, time: number, events: table<string, number> }
function HudRules.state(feeds, into)
    local state = into or { values = {} }
    local v = state.values
    state.time, state.events = feeds.time, feeds.events
    shipValues(v, feeds.ship, feeds.flight, feeds.view)
    navigationValues(v, feeds.navigation)
    targetValues(v, feeds.sensor)
    contactValues(v, feeds.sensor)
    v["weapons.firing"] = feeds.aim ~= nil and feeds.aim.firing
    v["weapons.capacitor"] = feeds.weapons and feeds.weapons.charge
    v.locked_on = feeds.missiles ~= nil
    return state
end

return HudRules
