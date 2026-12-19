-- JSON text from Lua values. An object made with `JsonText.object` keeps its keys in the order they
-- were given, and its nil values are written as null, so documents with the same fields read and
-- diff alike; any other table with string keys is written with its keys sorted. A table with no
-- keys is an empty array unless `JsonText.object` made it. Whole numbers are written without a
-- fraction; NaN and the infinities, which JSON has no words for, as null.
--
--   JsonText.encode(JsonText.object("name", "belt", "ms", 12.5, "notes", { "a", "b" }))
local JsonText = {}

-- The keys of each object `JsonText.object` made, in order (weak, so the objects are freed).
local ORDER = setmetatable({}, { __mode = "k" })

local INDENT = "  "
-- An object of names and numbers alone goes on one line when it fits in this many characters.
local INLINE_WIDTH = 120

---An object whose keys are written in the order given, as pairs: `JsonText.object("a", 1, "b", nil)`.
---A nil value is written as null, so its key is always there.
---@return table
function JsonText.object(...)
    local t, keys = {}, {}
    for i = 1, select("#", ...), 2 do
        local key, value = select(i, ...)
        keys[#keys + 1] = key
        t[key] = value
    end
    ORDER[t] = keys
    return t
end

local ESCAPES = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r',
    ['\t'] = '\\t' }

---@param s string
---@return string
local function quote(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        return ESCAPES[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
end

---@param v number
---@return string
local function number(v)
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format("%d", v) end
    return string.format("%.10g", v)
end

---The keys of `t` in the order they are written, or nil when `t` is an array.
---@param t table
---@return string[]|nil
local function keysOf(t)
    local order = ORDER[t]
    if order then return order end
    if next(t) == nil or t[1] ~= nil then return nil end
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    return keys
end

local write

---@param t table
---@return boolean
local function allScalars(t)
    for _, v in ipairs(t) do
        if type(v) == "table" then return false end
    end
    return true
end

---An object as one line, when its values are all names and numbers; nil otherwise.
---@param t table
---@param keys string[]
---@return string|nil
local function inlineObject(t, keys)
    local parts = {}
    for i, key in ipairs(keys) do
        local v = t[key]
        if type(v) == "table" then return nil end
        local out = {}
        write(v, "", out)
        parts[i] = quote(key) .. ": " .. out[1]
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

---Appends `t`, an object or an array, to `out`, its members indented one level past `pad`.
---@param t table
---@param pad string
---@param out string[]
local function writeTable(t, pad, out)
    local keys, inner = keysOf(t), pad .. INDENT
    if not keys then
        if #t == 0 then
            out[#out + 1] = "[]"
        elseif allScalars(t) then
            -- A list of numbers or names stays on one line.
            out[#out + 1] = "["
            for i, v in ipairs(t) do
                if i > 1 then out[#out + 1] = ", " end
                write(v, inner, out)
            end
            out[#out + 1] = "]"
        else
            out[#out + 1] = "[\n"
            for i, v in ipairs(t) do
                out[#out + 1] = inner
                write(v, inner, out)
                out[#out + 1] = i < #t and ",\n" or "\n"
            end
            out[#out + 1] = pad .. "]"
        end
        return
    end
    if #keys == 0 then
        out[#out + 1] = "{}"
        return
    end
    local line = inlineObject(t, keys)
    if line and #pad + #line <= INLINE_WIDTH then
        out[#out + 1] = line
        return
    end
    out[#out + 1] = "{\n"
    for i, key in ipairs(keys) do
        out[#out + 1] = inner .. quote(key) .. ": "
        write(t[key], inner, out)
        out[#out + 1] = i < #keys and ",\n" or "\n"
    end
    out[#out + 1] = pad .. "}"
end

---Appends `v` to `out`.
---@param v any
---@param pad string
---@param out string[]
function write(v, pad, out)
    local kind = type(v)
    if kind == "table" then
        writeTable(v, pad, out)
    elseif kind == "string" then
        out[#out + 1] = quote(v)
    elseif kind == "number" then
        out[#out + 1] = number(v)
    elseif kind == "boolean" then
        out[#out + 1] = tostring(v)
    else
        out[#out + 1] = "null"
    end
end

---`value` as JSON text, indented two spaces a level, with a newline at its end.
---@param value any
---@return string
function JsonText.encode(value)
    local out = {}
    write(value, "", out)
    out[#out + 1] = "\n"
    return table.concat(out)
end

return JsonText
