local WorkerFunction = {}

-- Wrap worker function in another one with payload FFI GC management.
---@param f fun(any): any Payload function
---@return (fun(number): number?)? -- Worker function wrapped in function with FFI Payload data management
function WorkerFunction.Create(f)
    if type(f) ~= 'function' then
        Log.Error("expected worker function")
        return nil
    end

    local libphx = require('libphx').lib
    local PayloadConverter = require("Core.Util.PayloadConverter")

    -- With Lua hot reloading on, a worker's state looks for changed scripts before each task.
    local LuaReload = nil
    if package.loaded["Core.Reload.SourceRecord"] then
        require("Core.Reload.SourceRecord").noteRun(debug.getinfo(f, "S").source:sub(2))
        LuaReload = require("Core.Reload.LuaReload")
        LuaReload:start()
    end

    return function(payload)
        if LuaReload then LuaReload:check() end
        -- convert integer to the payload pointer sent from the Rust side
        local inPayloadPtr = ffi.cast("Payload*", payload)
        -- register payload in GC to avoid memory leaks
        local managedPayload = Core.ManagedObject(inPayloadPtr, libphx.Payload_Free)
        local result = f(PayloadConverter:payloadToValue(managedPayload))
        local outPayloadPtr = PayloadConverter:valueToPayload(result, true)
        if outPayloadPtr == nil then
            -- nil result: the engine delivers an empty task result
            return nil
        end
        -- 'forget' about payload before sending it to the Rust
        ffi.gc(outPayloadPtr, nil)
        -- cast payload pointer to number to be sent to Rust
        local outPayload = tonumber(ffi.cast("uintptr_t", outPayloadPtr))
        return outPayload
    end
end

return WorkerFunction
