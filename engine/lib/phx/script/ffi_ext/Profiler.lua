---@type number
local memory

---@param t Profiler
---@param _mt FfiMetatable<Profiler>
function onDef_Profiler(t, _mt)
    -- Every scope is timed always (Shared.Tools.LuaTimers, a cheap summary)
    -- and traced by the engine profiler while that is on (F10). A scope
    -- begun with the profiler off is not ended in it, even if it is turned
    -- on in between.
    local rawBegin, rawEnd, rawLoop, isEnabled = t.Begin, t.End, t.LoopMarker, t.IsEnabled
    ---@type { begin: fun(name: string), finish: fun(), frame: fun() }?
    local LuaTimers
    ---@type boolean[]
    local traced = {}
    local depth = 0
    ---@param name string
    t.Begin = function(name)
        LuaTimers = LuaTimers or require("Shared.Tools.LuaTimers")
        LuaTimers.begin(name)
        depth = depth + 1
        local on = isEnabled()
        traced[depth] = on
        if on then rawBegin(name) end
    end
    t.End = function()
        if LuaTimers then LuaTimers.finish() end
        if depth > 0 then
            local on = traced[depth]
            depth = depth - 1
            if on then rawEnd() end
        end
    end
    t.LoopMarker = function()
        rawLoop()
        depth = 0
        if LuaTimers then LuaTimers.frame() end
    end

    t.BeginMemoryProfile = function()
        GC.Collect()
        --GC.Stop()
        memory = GC.GetMemory()
    end

    t.EndMemoryProfile = function()
        local dMemory = GC.GetMemory() - memory
        --GC.Start() **disable automatic since we do manually GC in Application.lua (@IllustrisJack)**
        return dMemory
    end

    ---@param name string
    ---@param fn fun()
    t.TimeGPU = function(name, fn)
        Renderer:gpuFinish()
        local begin = TimeStamp.Now()
        fn()
        Renderer:gpuFinish()
        local duration = begin:getElapsedMs()
        Log.Info('%s : %.2f ms', name, duration)
    end
end
