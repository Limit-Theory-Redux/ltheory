-- JSON for files the player can read, edit and share (`hud.json`): plain Lua
-- values in, plain Lua values out. Nothing in a file runs: it is only read.
--
--   local text = Json.encode(value)          -- objects' keys sorted, two-space indents
--   local value, problem = Json.decode(text) -- nil and why on a mistake
--
-- Objects are tables with string keys, arrays tables with keys 1 to n. An empty
-- table is an array (`[]`) unless `Json.object` marked it; `decode` marks the
-- empty objects it reads, so a file reads and writes back the same. `null` reads
-- as `Json.null`. Numbers are written with up to 14 significant digits.

local Json = {}

Json.null = setmetatable({}, { __tostring = function() return "null" end })

local OBJECT = { __jsonObject = true }

--- Marks `t` (default: a new table) as an object, so it writes as `{}` while empty.
---@param t table|nil
---@return table
function Json.object(t) return setmetatable(t or {}, OBJECT) end

local ESCAPES = {
    ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function encodeString(s)
    return '"' .. s:gsub('[%c"\\]', function(c) return ESCAPES[c] or string.format("\\u%04x", c:byte()) end) .. '"'
end

local function isArray(t)
    if getmetatable(t) == OBJECT then return false end
    local n = #t
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
    end
    return true
end

local function encodeValue(v, indent, out)
    local kind = type(v)
    if v == Json.null or v == nil then
        out[#out + 1] = "null"
    elseif kind == "boolean" then
        out[#out + 1] = tostring(v)
    elseif kind == "number" then
        assert(v == v and v ~= math.huge and v ~= -math.huge, "Json: can't write NaN or infinity")
        out[#out + 1] = (v % 1 == 0 and math.abs(v) < 1e15) and string.format("%d", v) or string.format("%.14g", v)
    elseif kind == "string" then
        out[#out + 1] = encodeString(v)
    elseif kind == "table" then
        local inner = indent .. "  "
        if isArray(v) then
            if #v == 0 then
                out[#out + 1] = "[]"
                return
            end
            out[#out + 1] = "[\n"
            for i = 1, #v do
                out[#out + 1] = inner
                encodeValue(v[i], inner, out)
                out[#out + 1] = i < #v and ",\n" or "\n"
            end
            out[#out + 1] = indent .. "]"
        else
            local keys = {}
            for k in pairs(v) do
                assert(type(k) == "string", "Json: an object's keys must be strings")
                keys[#keys + 1] = k
            end
            if #keys == 0 then
                out[#out + 1] = "{}"
                return
            end
            table.sort(keys)
            out[#out + 1] = "{\n"
            for i, k in ipairs(keys) do
                out[#out + 1] = inner .. encodeString(k) .. ": "
                encodeValue(v[k], inner, out)
                out[#out + 1] = i < #keys and ",\n" or "\n"
            end
            out[#out + 1] = indent .. "}"
        end
    else
        error("Json: can't write a " .. kind)
    end
end

--- `value` as JSON text, ending with a newline.
---@param value any
---@return string
function Json.encode(value)
    local out = {}
    encodeValue(value, "", out)
    out[#out + 1] = "\n"
    return table.concat(out)
end

-- Reading: a cursor over the text; `fail` throws a message with the line.

local function decodeError(text, pos, what)
    local line = 1
    for _ in text:sub(1, pos - 1):gmatch("\n") do line = line + 1 end
    error({ json = string.format("line %d: %s", line, what) }, 0)
end

local function skip(text, pos)
    return text:find("[^ \t\r\n]", pos) or #text + 1
end

local decodeValue

local function utf8(code)
    if code < 0x80 then return string.char(code) end
    if code < 0x800 then return string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64) end
    return string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
end

local UNESCAPES = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

local function decodeString(text, pos)
    local parts, i = {}, pos + 1
    while true do
        local c = text:sub(i, i)
        if c == "" then decodeError(text, pos, "a string with no closing quote") end
        if c == '"' then return table.concat(parts), i + 1 end
        if c == "\\" then
            local e = text:sub(i + 1, i + 1)
            if e == "u" then
                local hex = text:sub(i + 2, i + 5)
                if not hex:match("^%x%x%x%x$") then decodeError(text, i, "a \\u escape without four hex digits") end
                parts[#parts + 1] = utf8(tonumber(hex, 16))
                i = i + 6
            elseif UNESCAPES[e] then
                parts[#parts + 1] = UNESCAPES[e]
                i = i + 2
            else
                decodeError(text, i, "an unknown escape \\" .. e)
            end
        else
            local j = text:find('["\\]', i) or #text + 1
            parts[#parts + 1] = text:sub(i, j - 1)
            i = j
        end
    end
end

function decodeValue(text, pos)
    pos = skip(text, pos)
    local c = text:sub(pos, pos)
    if c == "{" then
        local obj = Json.object()
        pos = skip(text, pos + 1)
        if text:sub(pos, pos) == "}" then return obj, pos + 1 end
        while true do
            if text:sub(pos, pos) ~= '"' then decodeError(text, pos, "a key that isn't a string") end
            local key
            key, pos = decodeString(text, pos)
            pos = skip(text, pos)
            if text:sub(pos, pos) ~= ":" then decodeError(text, pos, "a missing ':' after a key") end
            obj[key], pos = decodeValue(text, pos + 1)
            pos = skip(text, pos)
            local d = text:sub(pos, pos)
            if d == "}" then
                -- a filled object needs no mark: it writes as one anyway
                return next(obj) and setmetatable(obj, nil) or obj, pos + 1
            end
            if d ~= "," then decodeError(text, pos, "a missing ',' or '}' in an object") end
            pos = skip(text, pos + 1)
        end
    elseif c == "[" then
        local arr = {}
        pos = skip(text, pos + 1)
        if text:sub(pos, pos) == "]" then return arr, pos + 1 end
        while true do
            arr[#arr + 1], pos = decodeValue(text, pos)
            pos = skip(text, pos)
            local d = text:sub(pos, pos)
            if d == "]" then return arr, pos + 1 end
            if d ~= "," then decodeError(text, pos, "a missing ',' or ']' in an array") end
            pos = pos + 1
        end
    elseif c == '"' then
        return decodeString(text, pos)
    elseif text:sub(pos, pos + 3) == "true" then
        return true, pos + 4
    elseif text:sub(pos, pos + 4) == "false" then
        return false, pos + 5
    elseif text:sub(pos, pos + 3) == "null" then
        return Json.null, pos + 4
    else
        local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        local value = num and tonumber(num)
        if not value then decodeError(text, pos, c == "" and "the text ends early" or "an unexpected '" .. c .. "'") end
        return value, pos + #num
    end
end

--- The value in `text`, or nil and what's wrong (with its line).
---@param text string
---@return any value
---@return string|nil problem
function Json.decode(text)
    local ok, value, pos = pcall(decodeValue, text, 1)
    if not ok then
        if type(value) == "table" and value.json then return nil, value.json end
        error(value, 0)
    end
    pos = skip(text, pos)
    if pos <= #text then
        local ok2, problem = pcall(decodeError, text, pos, "more text after the value")
        return nil, not ok2 and problem.json or "more text after the value"
    end
    return value
end

return Json
