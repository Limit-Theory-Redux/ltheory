---@class (exact) GC
---@field debug { spreadFrames: integer, lastMem: number, emergencyTriggered: boolean, stepSize: integer }
---@field Collect fun()
---@field GetFrequency fun(): number
---@field GetMemory fun(): number
---@field GetPasses fun(): integer
---@field RegisterCallback fun(fn: fun())
---@field Start fun()
---@field Stop fun()
---@field Step fun(budget: number): boolean
---@field StepFor fun(budgetMs: number, chunkKB: integer): boolean
---@field UnregisterCallback fun(fn: fun())
local GC        = {}

local passes    = 0
local callbacks = {}
local proxyMT   = {}

-- Debug tracking
GC.debug        = {
    spreadFrames = 0,
    lastMem = 0,
    emergencyTriggered = false,
    stepSize = 0
}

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
    GC.debug.lastMem = GC.GetMemory()
    GC.debug.emergencyTriggered = true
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

---@param fn fun()
function GC.RegisterCallback(fn)
    table.insert(callbacks, fn)
end

function GC.Start()
    collectgarbage('restart')
end

function GC.Stop()
    collectgarbage('stop')
end

-- Incremental GC work for up to `budget` seconds (wall clock): the smallest
-- collector steps, one after another, until the cycle ends or time is up.
-- Stepping by an amount of memory instead (`collectgarbage('step', kb)`) has
-- no bound on time: a few thousand KB of work cost 10-25 ms on a busy heap.
-- Returns true when a cycle finished.
---@param budget number
---@return boolean
function GC.Step(budget)
    GC.debug.emergencyTriggered = false
    local t0 = Engine:getTime()
    ---@type boolean
    local done
    local steps = 0
    repeat
        done = collectgarbage('step', 0)
        steps = steps + 1
    until done or Engine:getTime() - t0 >= budget
    GC.debug.stepSize = steps
    GC.debug.lastMem = GC.GetMemory()
    GC.debug.spreadFrames = GC.debug.spreadFrames + 1
    return done
end

-- Incremental GC work bounded by time: steps of `chunkKB` until the cycle finishes or `budgetMs` has passed.
-- `collectgarbage('step', n)` does GC work in proportion to n (about 2 KB of marking or sweeping for each KB
-- asked, at the default step multiplier) in one go, so a large n is one long pause. Small chunks against a
-- clock keep each frame's share of GC work bounded instead. Returns true when a cycle finished.
---@param budgetMs number
---@param chunkKB integer
---@return boolean
function GC.StepFor(budgetMs, chunkKB)
    local deadline = Engine:getTime() + budgetMs / 1000
    ---@type boolean
    local done
    local chunks = 0
    repeat
        done = collectgarbage('step', chunkKB)
        chunks = chunks + 1
    until done or Engine:getTime() >= deadline
    GC.debug.stepSize = chunks * chunkKB
    GC.debug.emergencyTriggered = false
    GC.debug.lastMem = GC.GetMemory()
    GC.debug.spreadFrames = GC.debug.spreadFrames + 1
    return done
end

---@param fn fun()
function GC.UnregisterCallback(fn)
    for i = 1, #callbacks do
        if callbacks[i] == fn then table.remove(callbacks, i) end
    end
end

createProxy()

return GC
