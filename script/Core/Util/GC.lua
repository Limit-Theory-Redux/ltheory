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

-- With LTHEORY_GC_LOG=1: the time the engine takes to free its objects, by type, since the last report.
local LOG = os.getenv("LTHEORY_GC_LOG") == "1"
local freed = {}

---The function that frees an engine object once Lua drops it: `free` itself, timed when the collector is logged.
---Every engine object is made through it, so the plain one holds no closure: LuaJIT can't compile a function whose
---arguments one captures.
---@param instance ffi.cdata* A pointer
---@param free function
---@return function
function GC.Finalizer(instance, free) return free end

---Seconds since the engine started; 0 where none runs (a worker's state has the engine's type, not the engine).
---@return number
local function now()
    return Engine and Engine.getTime and Engine:getTime() or 0
end

---@param instance ffi.cdata*
---@param free function
---@return function
local function timed(instance, free)
    local kind = tostring(ffi.typeof(instance))
    return function(object)
        local from = now()
        free(object)
        local ms = (now() - from) * 1000
        local f = freed[kind]
        if not f then
            f = { kind = kind, n = 0, ms = 0, worst = 0 }
            freed[kind] = f
        end
        f.n, f.ms, f.worst = f.n + 1, f.ms + ms, math.max(f.worst, ms)
    end
end
if LOG then GC.Finalizer = timed end

---The types that took longest to free since the last call, with how many, their time and the slowest one.
---@return string
function GC.FreedReport()
    local kinds = {}
    for _, f in pairs(freed) do kinds[#kinds + 1] = f end
    table.sort(kinds, function(a, b) return a.ms > b.ms end)
    freed = {}
    local out = {}
    for i = 1, math.min(4, #kinds) do
        local f = kinds[i]
        out[i] = string.format("%s %d in %.1f ms (up to %.1f)", f.kind:match("struct ([%w_]+)") or f.kind, f.n, f.ms, f.worst)
    end
    return #out > 0 and "; freed: " .. table.concat(out, ", ") or ""
end

function GC.UnregisterCallback(fn)
    for i = 1, #callbacks do
        if callbacks[i] == fn then table.remove(callbacks, i) end
    end
end

createProxy()

return GC
