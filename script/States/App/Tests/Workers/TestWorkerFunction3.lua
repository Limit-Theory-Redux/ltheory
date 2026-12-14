-- The game's own paths first: a LUA_PATH set for another LuaJIT must not shadow its modules.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

local WorkerFunction = require("Core.Util.WorkerFunction")

-- Behaviour selected by the task: "error" raises, "nil" returns nothing, anything else is echoed.
Run = WorkerFunction.Create(function(payload)
    if payload == "error" then
        error("intentional worker error")
    end
    if payload == "nil" then
        return nil
    end
    return payload
end)
