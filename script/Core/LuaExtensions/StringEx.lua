-- The string metatable's index is the string library: extend it so LuaLS
-- knows these functions (on `string` and as methods of any string)
---@class (exact) stringlib
---@field __mod fun(fmt: string, ...): string
---@field beginsWith fun(a: string, b: string): boolean
---@field capitalize fun(s: string): string
---@field contains fun(a: string, b: string): boolean
---@field endsWith fun(a: string, b: string): boolean
---@field escape fun(str: string): string
---@field indent fun(s: string, prefix: string): string
---@field join fun(delim: string, elems: (string|number)[]): string
---@field parse fun(str: string, format: string, fn: fun(...), ...): string, integer
---@field replace fun(str: string, src: string, dst: string|number|table<string, string|number>|fun(...: string): string?): string, integer
---@field split fun(str: string, delim: string): string[]
---@field splitPair fun(str: string, delim: string): string?, string?
---@field stripPrefix fun(str: string, pre: string): string
---@field stripTo fun(str: string, pattern: string): string?
local string = getmetatable('').__index

---@generic T
---@param fmt string
---@param args T[]|string|number|boolean
---@return string
function string.__mod(fmt, args)
    if type(args) == 'table' then
        return string.format(fmt, unpack(args))
    else
        return string.format(fmt, args)
    end
end

---@param a string
---@param b string
---@return boolean
function string.beginsWith(a, b)
    local la, lb = #a, #b
    if la < lb then return false end
    if lb < 1 then return true end
    return string.sub(a, 0, lb) == b
end

---@param s string
---@return string
function string.capitalize(s)
    return s:sub(1, 1):upper() .. s:sub(2)
end

---@param a string
---@param b string
---@return boolean
function string.contains(a, b)
    return string.match(a, b) ~= nil
end

---@param a string
---@param b string
---@return boolean
function string.endsWith(a, b)
    local la, lb = #a, #b
    if la < lb then return false end
    if lb < 1 then return true end
    return string.sub(a, -lb) == b
end

-- NOTE : This is a work-in-progress! Probably needs lots more escapes to be bulletproof.
---@param str string
---@return string
function string.escape(str)
    local result = str
        :gsub('\\', '\\\\')
        :gsub('\n', '\\n')
        :gsub('\r', '')
        :gsub('\t', '\\t')
        :gsub('"', '\\"')
    return result
end

---@param s string
---@param prefix string
---@return string
function string.indent(s, prefix)
    local lines = s:split('\n')
    for i = 1, #lines do
        lines[i] = prefix .. lines[i]
    end
    return table.concat(lines, '\n')
end

---@param delim string
---@param elems (string|number)[]
---@return string
function string.join(delim, elems)
    return table.concat(elems, delim)
end

---@generic T
---@param str string
---@param format string
---@param fn fun(...: T)
---@param ... T
---@return string, integer
function string.parse(str, format, fn, ...)
    local args = { ... }
    return string.gsub(str, format, function(...)
        fn(unpack(args), ...)
        return ''
    end)
end

---@param str string
---@param src string
---@param dst string|number|table<string, string|number>|fun(...: string): string?
---@return string, integer
function string.replace(str, src, dst)
    return string.gsub(str, src, dst)
end

---@param str string
---@param delim string
---@return string[]
function string.split(str, delim)
    local result = {}
    local from = 1
    local delim_from, delim_to = string.find(str, delim, from)
    while delim_from do
        table.insert(result, string.sub(str, from, delim_from - 1))
        from = delim_to + 1
        delim_from, delim_to = string.find(str, delim, from)
    end
    table.insert(result, string.sub(str, from))
    return result
end

---@param str string
---@param delim string
---@return string?, string?
function string.splitPair(str, delim)
    local first, last = string.find(str, delim)
    if not first then return nil end
    return string.sub(str, 1, first - 1), string.sub(str, last + 1)
end

---@param str string
---@param pre string
---@return string
function string.stripPrefix(str, pre)
    local index = 1
    local l1 = str:len()
    local l2 = pre:len()
    while index <= l1 and index <= l2 and string.byte(str, index) == string.byte(pre, index) do
        index = index + 1
    end
    return string.sub(str, index)
end

---@param str string
---@param pattern string
---@return string?
function string.stripTo(str, pattern)
    local _, last = string.find(str, pattern)
    if not last then return nil end
    return string.sub(str, last + 1)
end
