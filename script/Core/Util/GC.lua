local GC        = {}

local passes    = 0
local callbacks = {}
local proxyMT   = {}

local function createProxy()
    if not proxyMT.__gc then
        proxyMT.__gc = function()
            passes = passes + 1
            for i = 1, #callbacks do callbacks[i]() end
            createProxy()
        end
    end

    local proxy = newproxy(true)
    debug.setmetatable(proxy, proxyMT)
end

-- Force a full GC pass
function GC.Collect()
    collectgarbage('collect')
end

-- Average GC frequency since Engine_Init
function GC.GetFrequency()
    return passes / Engine:getTime()
end

-- GC Memory in Kb
function GC.GetMemory()
    return collectgarbage('count')
end

-- Cumulative number of full GC passes
function GC.GetPasses()
    return passes
end

function GC.RegisterCallback(fn)
    table.insert(callbacks, fn)
end

function GC.Start()
    collectgarbage('restart')
end

function GC.Stop()
    collectgarbage('stop')
end

-- One step of the collector, which stays stopped. A step sets the collector's own threshold again, and with it the
-- collector runs by itself. After the last step of a cycle that threshold can be far below the heap: the next
-- allocation then books the difference as work owed, and the step after it does all of that at once (over
-- 100 ms on a heap of 200 MB). So it is stopped again before anything can allocate.
---@param sizeKB integer About half of what the step marks or sweeps
---@return boolean finished Whether a cycle ended
function GC.Step(sizeKB)
    local finished = collectgarbage('step', sizeKB)
    collectgarbage('stop')
    return finished
end

function GC.UnregisterCallback(fn)
    for i = 1, #callbacks do
        if callbacks[i] == fn then table.remove(callbacks, i) end
    end
end

createProxy()

return GC
