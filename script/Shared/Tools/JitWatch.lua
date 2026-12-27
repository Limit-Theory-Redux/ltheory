-- Counts what LuaJIT's trace compiler does: the traces it compiles, those it gives up on, and the times it
-- throws all its compiled code away (`flushes`: the machine code area or the trace list was full), after
-- which everything runs interpreted until it is compiled again. While `HitchRecorder` is on, which writes
-- the counts of a slow frame into its report.
--
-- LuaJIT has one listener for these events: with LTHEORY_JITV set `jit.v` has it, and this counts nothing.
---@class JitWatch
---@overload fun(self: JitWatch): JitWatch class internal
---@overload fun(): JitWatch class external
local JitWatch = Class("JitWatch", function(self)
    self.watching = false
    -- Since the watch began.
    self.compiled, self.givenUp, self.flushes = 0, 0, 0
end)

local watch
-- Called inside the compiler: it only counts.
local function onTrace(what)
    if what == "stop" then
        watch.compiled = watch.compiled + 1
    elseif what == "abort" then
        watch.givenUp = watch.givenUp + 1
    elseif what == "flush" then
        watch.flushes = watch.flushes + 1
    end
end
jit.off(onTrace)

---Starts or stops the counting; nothing when it is already so.
---@param on boolean
function JitWatch:set(on)
    if on == self.watching or os.getenv("LTHEORY_JITV") then return end
    self.watching = on
    if on then jit.attach(onTrace, "trace") else jit.attach(onTrace) end
end

watch = JitWatch()
return watch
