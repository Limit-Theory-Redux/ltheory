local ffi = require("ffi")

--- Plain Lua data to bytes and back: the encoding a saved game is written in.
---
--- What can be encoded: nil, booleans, numbers, strings, and tables of those
--- (keys: strings, numbers and booleans). Not functions, userdata, cdata or
--- a table that contains itself -- each is an error naming where it was, so a
--- snapshot that picks up something it should not fails loudly at save time
--- rather than writing a file that cannot be read.
---
--- The format, value by value, a tag byte first:
---
---   0 nil        1 false        2 true
---   3 integer    >= 0, as an unsigned LEB128 varint
---   4 integer    < 0, the varint of its magnitude
---   5 number     anything else (fractions, huge, inf, nan): 8 bytes, IEEE
---                double, little-endian
---   6 string     a varint length and the bytes -- and it joins the string
---                table under the next index
---   7 string     seen before: the varint of its index in the string table
---   8 table      a varint count and that many array values (1..n), then a
---                varint count and that many key, value pairs
---
--- Strings are interned because a game's state repeats them endlessly: item
--- names, station keys, faction names, field names of every record. Each is
--- written once and referred to by a small number after that. Integers are
--- varints because nearly all of them are small (ids, counts, units). The
--- pairs of a table are written in sorted key order, so the same state always
--- encodes to the same bytes.
---@class (exact) SaveCodec
---@field encode fun<T>(value: T): string
---@field decode fun(bytes: string): SaveDataValue|nil
local SaveCodec = {}

local TAG_NIL, TAG_FALSE, TAG_TRUE = 0, 1, 2
local TAG_UINT, TAG_NINT, TAG_F64 = 3, 4, 5
local TAG_STR, TAG_STRREF, TAG_TABLE = 6, 7, 8

local BYTES = {} ---@type table<integer, string>
for i = 0, 255 do
    BYTES[i] = string.char(i)
end

local CHAR_NIL = BYTES[TAG_NIL]
local CHAR_FALSE = BYTES[TAG_FALSE]
local CHAR_TRUE = BYTES[TAG_TRUE]
local CHAR_UINT = BYTES[TAG_UINT]
local CHAR_NINT = BYTES[TAG_NINT]
local CHAR_F64 = BYTES[TAG_F64]
local CHAR_STR = BYTES[TAG_STR]
local CHAR_STRREF = BYTES[TAG_STRREF]
local CHAR_TABLE = BYTES[TAG_TABLE]

--- The largest integer a double holds exactly: past it, a number is a double.
local MAX_EXACT = 2 ^ 53

--- Decode an 8-byte little-endian IEEE-754 double without FFI pointer indexing.
---@param bytes string
---@param pos integer 1-based start offset
---@return number
local function decodeF64(bytes, pos)
    local b1, b2, b3, b4, b5, b6, b7, b8 = bytes:byte(pos, pos + 7)
    local sign = b8 >= 128 and -1 or 1
    local exp = (b8 % 128) * 16 + math.floor(b7 / 16)
    local frac = ((((((b7 % 16) * 256 + b6) * 256 + b5) * 256 + b4) * 256 + b3) * 256 + b2) * 256 + b1
    if exp == 0 then
        if frac == 0 then return sign * 0.0 end
        return sign * math.ldexp(frac, -1074)
    elseif exp == 2047 then
        if frac == 0 then return sign * math.huge end
        return 0 / 0
    end
    return sign * math.ldexp(4503599627370496 + frac, exp - 1075)
end

------------------------------------------------------------------------------
-- Writing
------------------------------------------------------------------------------

---@param out string[]
---@param n integer >= 0
local function writeVarint(out, n)
    if n < 128 then
        out[#out + 1] = BYTES[n]
        return
    end
    -- Arithmetic rather than bit operations: LuaJIT's are 32 bit, and an
    -- integer here may be up to 2^53
    repeat
        local byte = n % 128
        n = math.floor((n - byte) / 128)
        if n > 0 then byte = byte + 128 end
        out[#out + 1] = BYTES[byte]
    until n == 0
end

---@alias SaveKey string|number|boolean
---@class (exact) SaveDataTable
---@field [SaveKey] SaveDataValue
---@alias SaveDataValue SaveKey|SaveDataTable

---@param a SaveKey
---@param b SaveKey
---@return boolean
local function keyLess(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "boolean" then return (not a) and (b == true) end
    return a < b
end

---@param pathKeys SaveKey[]
---@param pathIsIndex boolean[]
---@param depth integer
---@return string
local function formatPath(pathKeys, pathIsIndex, depth)
    local parts = { "save" }
    for i = 1, depth do
        if pathIsIndex[i] then
            parts[#parts + 1] = "[" .. tostring(pathKeys[i]) .. "]"
        else
            parts[#parts + 1] = "." .. tostring(pathKeys[i])
        end
    end
    return table.concat(parts)
end

---@generic T
---@param out string[]
---@param value T
---@param strings { index: table<string, integer>, count: integer } the string table so far
--- (the strings in a table of their own: a counter beside them would be
--- found by a string that spells its name, "count")
---@param seen table<SaveDataTable, boolean> tables being written (for cycles)
---@param pathKeys SaveKey[] active path segments (formatted only on error)
---@param pathIsIndex boolean[] whether each segment is an array index
---@param depth integer current path depth
local function writeValue(out, value, strings, seen, pathKeys, pathIsIndex, depth)
    local kind = type(value)
    if value == nil then
        out[#out + 1] = CHAR_NIL
    elseif kind == "boolean" then
        out[#out + 1] = value and CHAR_TRUE or CHAR_FALSE
    elseif kind == "number" then
        -- (-0 goes as a double: as an integer it would come back +0)
        if value == math.floor(value) and value > -MAX_EXACT and value < MAX_EXACT
            and not (value == 0 and 1 / value < 0) then
            if value >= 0 then
                out[#out + 1] = CHAR_UINT
                writeVarint(out, math.floor(value))
            else
                out[#out + 1] = CHAR_NINT
                writeVarint(out, math.floor(-value))
            end
        else
            out[#out + 1] = CHAR_F64 .. ffi.string(ffi.new("double[1]", value), 8)
        end
    elseif kind == "string" then
        local index = strings.index[value]
        if index then
            out[#out + 1] = CHAR_STRREF
            writeVarint(out, index)
        else
            strings.count = strings.count + 1
            strings.index[value] = strings.count
            out[#out + 1] = CHAR_STR
            writeVarint(out, #value)
            out[#out + 1] = value
        end
    elseif kind == "table" then
        -- An object is not data: saved, it would come back a plain table
        -- without its methods
        -- (asked here directly: the codec runs in the tools too, without
        -- the game's class library)
        local mt = getmetatable(value)
        local cls = type(mt) == "table" and rawget(mt, "__type") or nil
        if cls then
            error(string.format("SaveCodec: %s is a %s object, which cannot be saved",
                formatPath(pathKeys, pathIsIndex, depth), tostring(cls)), 0)
        end
        if seen[value] then
            error(string.format("SaveCodec: %s contains itself", formatPath(pathKeys, pathIsIndex, depth)), 0)
        end
        seen[value] = true
        -- The array part: 1..n without a gap
        local n = 0
        while value[n + 1] ~= nil do n = n + 1 end
        out[#out + 1] = CHAR_TABLE
        writeVarint(out, n)
        local nextDepth = depth + 1
        if n > 0 then
            pathIsIndex[nextDepth] = true
            for i = 1, n do
                pathKeys[nextDepth] = i
                writeValue(out, value[i], strings, seen, pathKeys, pathIsIndex, nextDepth)
            end
        end
        -- The rest, sorted, so the same data is the same bytes.
        -- Skip allocating/sorting a keys array when there are 0 or 1 hash keys.
        local hashCount = 0
        ---@type SaveKey|nil
        local firstKey = nil
        ---@type SaveKey[]|nil
        local keys = nil
        ---@type SaveKey|nil
        local k = next(value)
        while k ~= nil do
            local keyKind = type(k)
            local isArray = keyKind == "number" and k >= 1 and k <= n and k == math.floor(k)
            if not isArray then
                if keyKind ~= "string" and keyKind ~= "number" and keyKind ~= "boolean" then
                    error(string.format("SaveCodec: %s has a key of type %s",
                        formatPath(pathKeys, pathIsIndex, depth), keyKind), 0)
                end
                hashCount = hashCount + 1
                if hashCount == 1 then
                    firstKey = k
                elseif hashCount == 2 then
                    keys = { firstKey, k }
                else
                    keys[hashCount] = k
                end
            end
            k = next(value, k)
        end
        writeVarint(out, hashCount)
        if hashCount == 1 then
            writeValue(out, firstKey, strings, seen, pathKeys, pathIsIndex, depth)
            pathIsIndex[nextDepth] = false
            pathKeys[nextDepth] = firstKey
            writeValue(out, value[firstKey], strings, seen, pathKeys, pathIsIndex, nextDepth)
        elseif hashCount > 1 and keys then
            table.sort(keys, keyLess)
            pathIsIndex[nextDepth] = false
            for i = 1, hashCount do
                local key = keys[i]
                writeValue(out, key, strings, seen, pathKeys, pathIsIndex, depth)
                pathKeys[nextDepth] = key
                writeValue(out, value[key], strings, seen, pathKeys, pathIsIndex, nextDepth)
            end
        end
        seen[value] = nil
    else
        error(string.format("SaveCodec: %s is a %s, which cannot be saved",
            formatPath(pathKeys, pathIsIndex, depth), kind), 0)
    end
end

--- Encode a value.
---@generic T
---@param value T
---@return string bytes
function SaveCodec.encode(value)
    ---@type string[]
    local out = {}
    writeValue(out, value, { index = {}, count = 0 }, {}, {}, {}, 0)
    return table.concat(out)
end

------------------------------------------------------------------------------
-- Reading
------------------------------------------------------------------------------

--- Decode what `encode` wrote. Any inconsistency -- a tag that does not
--- exist, a length past the end, bytes left over -- is an error, never a
--- half-read value.
---@param bytes string
---@return SaveDataValue|nil value
function SaveCodec.decode(bytes)
    local pos = 1
    local size = #bytes
    ---@type string[]
    local strings = {}

    ---@param what string
    local function fail(what)
        error(string.format("SaveCodec: %s at byte %d of %d", what, pos - 1, size), 0)
    end

    ---@return integer
    local function readByte()
        if pos > size then fail("ran out of data") end
        local b = bytes:byte(pos)
        pos = pos + 1
        return b
    end

    ---@return integer
    local function readVarint()
        local n, scale = 0, 1
        while true do
            local b = readByte()
            n = n + (b % 128) * scale
            if b < 128 then return n end
            scale = scale * 128
            if scale > MAX_EXACT then fail("a varint too long") end
        end
    end

    ---@type fun(depth: integer): SaveDataValue|nil
    local readValue
    ---@param depth integer
    readValue = function(depth)
        if depth > 200 then fail("data nested too deep") end
        local tag = readByte()
        if tag == TAG_NIL then return nil end
        if tag == TAG_FALSE then return false end
        if tag == TAG_TRUE then return true end
        if tag == TAG_UINT then return readVarint() end
        if tag == TAG_NINT then return -readVarint() end
        if tag == TAG_F64 then
            if pos + 7 > size then fail("ran out of data in a number") end
            local val = decodeF64(bytes, pos)
            pos = pos + 8
            return val
        end
        if tag == TAG_STR then
            local length = readVarint()
            if pos + length - 1 > size then fail("ran out of data in a string") end
            local value = bytes:sub(pos, pos + length - 1)
            pos = pos + length
            strings[#strings + 1] = value
            return value
        end
        if tag == TAG_STRREF then
            local index = readVarint()
            local value = strings[index]
            if value == nil then fail("a reference to string " .. index .. " before it was seen") end
            return value
        end
        if tag == TAG_TABLE then
            ---@type SaveDataTable
            local result = {}
            local n = readVarint()
            for i = 1, n do result[i] = readValue(depth + 1) end
            local pairsCount = readVarint()
            for _ = 1, pairsCount do
                local key = readValue(depth + 1)
                if key == nil then fail("a nil key") end
                if type(key) == "table" then fail("a table key") end
                assert(key ~= nil)
                ---@cast key -SaveDataTable
                result[key] = readValue(depth + 1)
            end
            return result
        end
        fail("an unknown tag " .. tag)
    end

    local value = readValue(0)
    if pos <= size then fail(string.format("%d bytes left over", size - pos + 1)) end
    return value
end

return SaveCodec
