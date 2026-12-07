---@class PayloadConverter
local PayloadConverter = {
    Cache = {},
    CacheIndex = 1, -- TODO: reusable indices/cache slots
}
PayloadConverter.__index = PayloadConverter

local hasNewTable, newTable = pcall(require, 'table.new')
if not hasNewTable then
    newTable = function() return {} end
end

-- payload type -> element access description (built lazily: PayloadType is a runtime global)
PayloadConverter.ArrayTypes = nil
-- payload type -> the getter that reads it in one call (built with ArrayTypes)
PayloadConverter.Getters = nil
local function initArrayTypes()
    local function info(getter, ctype, convert)
        return { getter = getter, ctype = ctype, convert = convert }
    end
    PayloadConverter.ArrayTypes = {
        [PayloadType.BoolArray] = info("getBoolArrayAddr", "uint8_t const*", "bool"),
        [PayloadType.I8Array] = info("getI8ArrayAddr", "int8_t const*"),
        [PayloadType.U8Array] = info("getU8ArrayAddr", "uint8_t const*"),
        [PayloadType.I16Array] = info("getI16ArrayAddr", "int16_t const*"),
        [PayloadType.U16Array] = info("getU16ArrayAddr", "uint16_t const*"),
        [PayloadType.I32Array] = info("getI32ArrayAddr", "int32_t const*"),
        [PayloadType.U32Array] = info("getU32ArrayAddr", "uint32_t const*"),
        [PayloadType.I64Array] = info("getI64ArrayAddr", "int64_t const*", "number"),
        [PayloadType.U64Array] = info("getU64ArrayAddr", "uint64_t const*", "number"),
        [PayloadType.F32Array] = info("getF32ArrayAddr", "float const*"),
        [PayloadType.F64Array] = info("getF64ArrayAddr", "double const*"),
        [PayloadType.StringArray] = info(nil, nil),
    }
    PayloadConverter.Getters = {
        [PayloadType.Bool] = "getBool", [PayloadType.I8] = "getI8", [PayloadType.U8] = "getU8",
        [PayloadType.I16] = "getI16", [PayloadType.U16] = "getU16", [PayloadType.I32] = "getI32",
        [PayloadType.U32] = "getU32", [PayloadType.I64] = "getI64", [PayloadType.U64] = "getU64",
        [PayloadType.F32] = "getF32", [PayloadType.F64] = "getF64",
    }
end

-- Convert a typed array payload into a Lua sequence: bulk access through the raw element
-- address, no per-element FFI calls or callbacks.
---@param payload Payload
---@param payloadType integer
---@param arrayInfo table the type's ArrayTypes entry
local function typedArrayToValue(payload, payloadType, arrayInfo)
    local count = tonumber(payload:arrayLen())
    local result = newTable(count, 0)
    if count == 0 then
        return result
    end
    if payloadType == PayloadType.StringArray then
        for i = 0, count - 1 do
            result[i + 1] = ffi.string(payload:getStringArrayItem(i))
        end
        return result
    end
    local ptr = ffi.cast(arrayInfo.ctype, payload[arrayInfo.getter](payload))
    if arrayInfo.convert == "bool" then
        for i = 0, count - 1 do result[i + 1] = ptr[i] ~= 0 end
    elseif arrayInfo.convert == "number" then
        for i = 0, count - 1 do result[i + 1] = tonumber(ptr[i]) end
    else
        for i = 0, count - 1 do result[i + 1] = ptr[i] end
    end
    return result
end

-- Classifies a table.
-- Returns the element kind ("boolean" | "number" | "string") and the length for a proper non-empty
-- sequence (keys are exactly 1..n, all elements of the same kind), "mixed" for a sequence of tables
-- or of mixed element types and nil for anything else (empty or has other keys).
---@param value table
---@return string? kind
---@return integer? count
function PayloadConverter.SequenceKind(value)
    local n = #value
    if n == 0 then
        return nil
    end
    -- every key must be an integer in 1..n: count them
    local keys = 0
    for _ in pairs(value) do
        keys = keys + 1
    end
    if keys ~= n then
        return nil
    end
    local kind = rawtype(value[1])
    if kind ~= "boolean" and kind ~= "number" and kind ~= "string" then
        return "mixed", n
    end
    for i = 2, n do
        if rawtype(value[i]) ~= kind then
            return "mixed", n
        end
    end
    return kind, n
end

-- Convert Lua table into payload one
---@param value table
---@return PayloadTable
function PayloadConverter:valueToPayloadTable(value)
    local result = PayloadTable.Create()
    for name, payload in pairs(value) do
        local payload = self:valueToPayload(payload, true)
        if payload ~= nil then
            result:add(name, payload)
        end
    end
    return result
end

-- Convert a Lua table into a payload: a sequence of booleans, numbers or strings into a typed
-- array, any other sequence into a payload array, anything else into a payload table.
---@param value table
---@return Payload?
function PayloadConverter:tableToPayload(value)
    local kind, count = PayloadConverter.SequenceKind(value)
    if kind == "boolean" then
        local array = ffi.new("bool[?]", count, value)
        return Payload.FromBoolArray(array, count)
    end
    if kind == "number" then
        local array = ffi.new("double[?]", count, value)
        return Payload.FromF64Array(array, count)
    end
    if kind == "string" then
        local array = ffi.new("cstr[?]", count, value)
        return Payload.FromStringArray(array, count)
    end
    if kind == "mixed" then
        return self:sequenceToPayloadArray(value, count)
    end
    -- kind == nil: not a sequence (empty or has other keys): send as a table
    return Payload.FromTable(self:valueToPayloadTable(value))
end

-- Convert a sequence of tables or of mixed values into a payload array; nil when an item
-- can't be sent.
---@param value table
---@param count integer
---@return Payload?
function PayloadConverter:sequenceToPayloadArray(value, count)
    local array = PayloadArray.Create()
    for i = 1, count do
        local item = self:valueToPayload(value[i], true)
        if item == nil then
            Log.Warn("Unsupported payload: array item " .. i .. " can't be sent")
            return nil
        end
        array:add(item)
    end
    return Payload.FromArray(array)
end

-- Convert Lua value into payload
---@param value any
---@param rustPayload boolean
---@return Payload?
function PayloadConverter:valueToPayload(value, rustPayload)
    if rustPayload then
        if rawtype(value) == "nil" then
            return nil
        end
        if rawtype(value) == "boolean" then
            return Payload.FromBool(value)
        end
        -- LuaJIT has a single number type, so every number is sent as F64 (lossless for doubles).
        if rawtype(value) == "number" then
            return Payload.FromF64(value)
        end
        if rawtype(value) == "string" then
            return Payload.FromString(value)
        end

        if rawtype(value) == "table" then
            return self:tableToPayload(value)
        end

        -- TODO: ffi.istype(Payload, value)
        if tostring(ffi.typeof(value)) == "ctype<struct Payload *>" then
            return value
        end

        Log.Error("Unsupported payload type: " .. tostring(type(value)) .. ". Value: " .. tostring(value))
    else
        -- process Lua only payload
        local payloadId = PayloadConverter.CacheIndex
        PayloadConverter.Cache[payloadId] = value
        PayloadConverter.CacheIndex = PayloadConverter.CacheIndex + 1
        return Payload.FromLua(payloadId)
    end
end

-- Convert payload table into Lua one.
---@param payloadTable PayloadTable
function PayloadConverter:tablePayloadToValue(payloadTable)
    local result = {}
    local fieldsCount = tonumber(payloadTable:len())
    for index = 0, fieldsCount - 1 do
        local name = payloadTable:getName(index)
        local payload = payloadTable:getPayload(index)

        result[ffi.string(name)] = self:payloadToValue(payload)
    end
    return result
end

-- Convert a payload array (of payloads of any types) into a Lua sequence.
---@param array PayloadArray
function PayloadConverter:arrayPayloadToValue(array)
    local count = tonumber(array:len())
    local result = newTable(count, 0)
    for i = 0, count - 1 do
        result[i + 1] = self:payloadToValue(array:get(i))
    end
    return result
end

-- Convert payload into the lua value.
---@param payload Payload?
function PayloadConverter:payloadToValue(payload)
    if payload == nil then
        return nil
    end

    if PayloadConverter.ArrayTypes == nil then
        initArrayTypes()
    end

    local payloadType = payload:getType()
    local getter = PayloadConverter.Getters[payloadType]
    if getter then return payload[getter](payload) end
    if payloadType == PayloadType.Lua then
        local payloadId = tonumber(payload:getLua())
        -- TODO: clean cache?
        return PayloadConverter.Cache[payloadId]
    end
    if payloadType == PayloadType.String then return ffi.string(payload:getString()) end
    if payloadType == PayloadType.Table then return self:tablePayloadToValue(payload:getTable()) end
    if payloadType == PayloadType.Array then return self:arrayPayloadToValue(payload:getArray()) end

    local arrayInfo = PayloadConverter.ArrayTypes[payloadType]
    if arrayInfo ~= nil then
        return typedArrayToValue(payload, payloadType, arrayInfo)
    end

    Log.Error("Unexpected payload type: " .. tostring(payloadType))
end

return PayloadConverter
