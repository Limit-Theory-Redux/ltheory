--[[
    LuaTimers - always-on timings of the scripts' scopes.

    Every `Profiler.Begin(name)` / `Profiler.End()` pair (the `Sim.*` steps in
    Meridian, every EventBus handler as `Lua.<Subscriber>.<Event>`, and any
    other scope) is timed here as well as by the engine profiler: the
    profiler records a trace only while it is on (F10), these run always and
    cost two calls into the engine a scope (ScopeTimers, Rust: no string and
    no allocation per call).

    `Profiler.LoopMarker()` (once a frame, Application) closes the frame;
    every second the numbers become a report: per scope its mean time a
    frame, its worst frame and its calls a frame, times include the scopes
    nested inside. The report shows in the render info overlay
    (Ctrl+Shift+F3) and, with `Config.game.debug.luaTimers.log` (on by
    default in a headless run), goes to the log every `logEvery` seconds.

    Usage beyond the profiler scopes:
        LuaTimers.begin("Name") ... LuaTimers.finish()
]]

local LuaTimers = {}

---@type ScopeTimers|nil
local timers
---@type table<string, integer>
local slotOf = {}
---@type string[] slot + 1 -> name
local names = {}
local lastLog = 0
local reportsSeen = 0

---@return ScopeTimers|nil
local function get()
    if timers then return timers end
    if not ScopeTimers then return nil end -- the engine types load first
    timers = ScopeTimers.Create()
    return timers
end

--- The slot of a scope name, made on first use.
---@param name string
---@return integer
function LuaTimers.slot(name)
    local s = slotOf[name]
    if s then return s end
    s = #names
    names[s + 1] = name
    slotOf[name] = s
    return s
end

--- Start timing `name`.
---@param name string
function LuaTimers.begin(name)
    local t = timers or get()
    if t then t:begin(slotOf[name] or LuaTimers.slot(name)) end
end

--- Stop the scope begun last.
function LuaTimers.finish()
    if timers then timers:stop() end
end

---@class (exact) LuaTimerRow
---@field name string
---@field mean number ms a frame
---@field worst number ms, the worst frame
---@field calls number a frame

--- The last report, slowest first.
---@param top integer|nil how many rows (default all)
---@return LuaTimerRow[] rows
---@return number frameMs the mean whole frame
---@return integer frames in the report
function LuaTimers.report(top)
    ---@type LuaTimerRow[]
    local rows = {}
    if not timers then return rows, 0, 0 end
    for s = 0, timers:getSlotCount() - 1 do
        local mean = timers:getMeanMs(s)
        if mean > 0 then
            rows[#rows + 1] = {
                name = names[s + 1] or tostring(s),
                mean = mean,
                worst = timers:getWorstMs(s),
                calls = timers:getCalls(s),
            }
        end
    end
    table.sort(rows, function(a, b) return a.mean > b.mean end)
    if top then
        for i = #rows, top + 1, -1 do rows[i] = nil end
    end
    return rows, timers:getFrameMs(), timers:getFrames()
end

---@param cfg { top?: integer }
local function logReport(cfg)
    local rows, frameMs, frames = LuaTimers.report(cfg.top or 15)
    Log.Info("[LuaTimers] %d frames, %.2f ms a frame (mean, worst, calls a frame):", frames, frameMs)
    for _, r in ipairs(rows) do
        Log.Info("[LuaTimers]   %-44s %7.3f %7.3f %6.1f", r.name, r.mean, r.worst, r.calls)
    end
end

--- Close the frame (Profiler.LoopMarker calls this).
function LuaTimers.frame()
    local t = timers or get()
    if not t or not t:endFrame() then return end
    reportsSeen = reportsSeen + 1
    local cfg = Config and Config.game and Config.game.debug and Config.game.debug.luaTimers
    if not cfg then return end
    local log = cfg.log
    if log == nil then log = Engine and Engine.isHeadless and Engine:isHeadless() or false end
    if log and reportsSeen - lastLog >= (cfg.logEvery or 10) then
        lastLog = reportsSeen
        logReport(cfg)
    end
end

return LuaTimers
