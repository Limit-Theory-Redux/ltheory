---@class (exact) WorkerFunction
---@field Create fun(f: fun(...): ...): (fun(number): string?)?
local WorkerFunction = {}

-- Wrap worker function in another one with payload FFI GC management.
---@param f fun(data: PayloadValue|nil): PayloadValue|nil Payload function
---@return (fun(number): string?)? -- Worker function wrapped in function with FFI Payload data management
function WorkerFunction.Create(f)
    if type(f) ~= 'function' then
        Log.Error("expected worker function")
        return nil
    end

    local libphx = require('libphx').lib
    local PayloadConverter = require("Core.Util.PayloadConverter")
    ---@param p Payload
    local function freePayload(p)
        libphx.Payload_Free(p)
    end

    ---@param payload number
    return function(payload)
        -- convert integer to the payload pointer sent from the Rust side
        local inPayloadPtr = ffi.cast("Payload*", payload)
        -- register payload in GC to avoid memory leaks
        local managedPayload = Core.ManagedObject(inPayloadPtr, freePayload)
        local result = f(PayloadConverter:payloadToValue(managedPayload))
        local outPayloadPtr = PayloadConverter:valueToPayload(result, true)
        if outPayloadPtr == nil then
            -- nil result: the engine delivers an empty task result
            return nil
        end
        -- 'forget' about payload before sending it to the Rust
        ffi.gc(outPayloadPtr, nil)
        -- encode exact 64-bit pointer bytes (avoiding f64 53-bit truncation)
        ---@type ffi.cdata*
        local ptrBuf = ffi.new("uintptr_t[1]", ffi.cast("uintptr_t", outPayloadPtr))
        return ffi.string(ptrBuf, ffi.sizeof("uintptr_t"))
    end
end

return WorkerFunction
