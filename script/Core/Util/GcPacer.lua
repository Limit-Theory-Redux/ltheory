-- Runs the Lua garbage collector a slice a frame, so that no frame pays for more than its share.
--
-- The collector's own pacing works by memory, inside whatever call allocates; here it is stopped, and `frame`
-- steps it once a frame against a clock.
--
-- - The heap may grow to `goalKB`: what was in use after the last cycle and a margin (`marginFor`). What was
--   allocated while the cycle swept is left out of what is in use: a cycle keeps it, garbage or not.
--   Every cycle marks all that is in use again, so a wide margin, with fewer cycles, costs less.
-- - A cycle starts early enough to end before that. How early follows from the rate the game allocates at and
--   from what the last cycle cost.
-- - A slice is what the cycle needs to end in time, and at most a share of the frame (`SHARE`). The share grows
--   for a heap past its goal, up to `SHARE_MAX`: a load's garbage takes longer to go, rather than whole frames.
-- - Only a game that goes on allocating faster than that share collects gets more, as much as it takes to keep up
--   (`keepUpMs`): the heap has to stay bounded.
-- - A cycle starts at least every `WAIT_MAX` seconds. The meshes and textures behind dropped Lua objects are freed by
--   a cycle too, and the heap hardly shows them.
--
-- The marking half of a cycle ends in one step that can't be split: it goes again through every table written
-- since the marking began. So marking takes its full share of each frame; sweeping can take as long as it likes.
--
-- LTHEORY_GC_LOG=1 logs every cycle, with the engine's objects that took longest to free (`GC.FreedReport`).

local LOG = os.getenv("LTHEORY_GC_LOG") == "1"

-- The margin: `MARGIN` times what is in use, from `MARGIN_MIN_KB` to `MARGIN_MAX_KB`; on a heap so large that this is
-- little, `MARGIN_LEAST` times.
local MARGIN, MARGIN_LEAST, MARGIN_MIN_KB, MARGIN_MAX_KB = 1.5, 0.5, 32 * 1024, 128 * 1024
-- Milliseconds: the smallest slice, and the largest one a cycle is planned with.
local SLICE_MIN, SLICE_PLAN = 0.5, 4
-- A slice's share of the frame's other work: usually, and at most (`OVER_MAX` margins past the goal).
local SHARE, SHARE_MAX, OVER_MAX = 0.15, 0.35, 4
-- What keeping up may take of a frame, times its other work, and how much more than the steady need it is given.
local KEEP_UP_MAX, KEEP_UP_SPARE = 2, 1.5
-- Seconds without a cycle.
local WAIT_MAX = 20
-- A long frame (a load's) gets no more than this many ms to take a share of.
local FRAME_MAX = 100
-- What a step is asked for (KB; it does about twice that of marking or sweeping). The collector counts every object it
-- frees for Lua as the same small cost, some 20 of them for each KB, while freeing one can take the engine long (a
-- mesh, a collision shape). So a sweeping step asks for the least there is.
local CHUNK_KB, SWEEP_CHUNK_KB = 8, 1
-- How fast the allocation rates follow what a frame allocates.
local RATE_FOLLOW = 0.1
-- The most a frame adds to the steady rate: this much (KB) over twice the rate. A single frame that allocates a load's
-- worth hardly moves it.
local STEADY_STEP_KB = 4096

---@param inUseKB number
---@return number
local function marginFor(inUseKB)
    return math.max(MARGIN_MIN_KB, math.min(MARGIN_MAX_KB, inUseKB * MARGIN), inUseKB * MARGIN_LEAST)
end

-- Holds a table nothing else holds, from the start of a cycle: weak entries go in the step that ends the marking.
local probe = setmetatable({}, { __mode = "v" })
local function setProbe() probe[1] = {} end
-- (a function of its own: the value read must not stay on the stack, where the marking would find it)
local function isMarking() return probe[1] ~= nil end

---@class GcPacer
---@overload fun(self: GcPacer, clock: (fun(): number)|nil): GcPacer class internal
---@overload fun(clock: (fun(): number)|nil): GcPacer class external
local GcPacer = Class("GcPacer", function(self, clock)
    ---@type fun(): number Seconds
    self.clock = clock or function() return Engine:getTime() end
    self.running = false
    -- Before the first cycle nothing is known of what is in use: the first frame starts one.
    self.goalKB = 0
    self.marginKB = MARGIN_MIN_KB
    -- KB allocated a frame, smoothed
    self.rateKB = 0
    -- The same without single large frames: what goes on being allocated
    self.steadyKB = 0
    -- What a cycle costs (ms): the last one's, and that for each KB it went through
    self.workMs, self.msPerKB = 40, 0.0006
    self.cycleAt = nil
    self.warned = false
    self.lastKB = nil
    self.lastEnd = nil
    -- The cycle that runs, and the last slice (ms)
    self.cycle = nil
    self.sliceMs = 0
    self.passes = 0
end)

---The most a slice may take (ms).
---@param frameMs number The frame without the collector
---@param heapKB number
---@return number
function GcPacer:sliceMax(frameMs, heapKB)
    local over = math.max(0, heapKB - self.goalKB) / self.marginKB
    local share = SHARE + (SHARE_MAX - SHARE) * math.min(1, over / OVER_MAX)
    frameMs = math.min(frameMs, FRAME_MAX)
    local most = math.max(SLICE_MIN, frameMs * share)
    if over == 0 then return most end
    local keepUpMs = math.min(self.steadyKB * self.msPerKB * KEEP_UP_SPARE, frameMs * KEEP_UP_MAX)
    if keepUpMs > frameMs * SHARE_MAX and not self.warned then
        self.warned = true
        Log.Warn("GC: %.1f MB of garbage a frame is more than its share of the frames collects; it takes up to "
            .. "%.0f ms a frame to keep up (heap %.0f MB)", self.steadyKB / 1024, keepUpMs, heapKB / 1024)
    end
    return math.max(most, keepUpMs)
end

---Starts a cycle, whatever the heap is at: after a load, whose garbage is all there at once.
function GcPacer:begin()
    if self.running then return end
    self.running, self.cycleAt = true, self.clock()
    setProbe()
    -- `newKB`: allocated since the marking ended
    self.cycle = {
        startKB = collectgarbage("count"), newKB = 0, ms = 0, frames = 0,
        worstSlice = 0, worstStep = 0, sweeping = false,
    }
end

---The collector's share of this frame; call it once a frame, at a point where nothing else is running.
function GcPacer:frame()
    local now = self.clock()
    local heapKB = collectgarbage("count")
    local frameMs = self.lastEnd and (now - self.lastEnd) * 1000 or 0
    local grewKB = math.max(0, heapKB - (self.lastKB or heapKB))
    self.rateKB = self.rateKB + (grewKB - self.rateKB) * RATE_FOLLOW
    local steadyKB = math.min(grewKB, self.steadyKB * 2 + STEADY_STEP_KB)
    self.steadyKB = self.steadyKB + (steadyKB - self.steadyKB) * RATE_FOLLOW
    self.sliceMs = 0

    if not self.running then
        local planned = self.workMs / math.max(SLICE_MIN, math.min(SLICE_PLAN, frameMs * SHARE))
        if heapKB + self.rateKB * planned >= self.goalKB or now - self.cycleAt >= WAIT_MAX then self:begin() end
    end
    if self.running and self.cycle.sweeping then self.cycle.newKB = self.cycle.newKB + grewKB end
    if self.running then self:slice(now, frameMs, heapKB) end

    -- (a full collection somewhere in the frame has let the collector run by itself again)
    GC.Stop()
    self.lastEnd = self.clock()
    self.lastKB = collectgarbage("count")
end

---One slice of the running cycle.
---@param now number
---@param frameMs number
---@param heapKB number
function GcPacer:slice(now, frameMs, heapKB)
    local c = self.cycle
    -- What is left of the cycle, over the frames until the heap is at its goal.
    local left = math.max(self.workMs - c.ms, self.workMs * 0.25)
    local frames = math.max(1, (self.goalKB - heapKB) / math.max(1, self.rateKB))
    local most = self:sliceMax(frameMs, heapKB)
    local budget = c.sweeping and math.max(SLICE_MIN, math.min(left / frames, most)) or most

    local deadline = now + budget / 1000
    local at, done = now, false
    repeat
        done = GC.Step(c.sweeping and SWEEP_CHUNK_KB or CHUNK_KB)
        local after = self.clock()
        local stepMs = (after - at) * 1000
        if stepMs > c.worstStep then c.worstStep, c.worstIn = stepMs, c.sweeping and "sweeping" or "marking" end
        at = after
        if not c.sweeping and not isMarking() then
            c.sweeping, c.markMs = true, c.ms + (at - now) * 1000
        end
    until done or at >= deadline
    local spent = (at - now) * 1000
    self.sliceMs = spent
    c.ms, c.frames, c.worstSlice = c.ms + spent, c.frames + 1, math.max(c.worstSlice, spent)
    if done then self:finish() end
end

---The end of a cycle: the next goal comes from what is left.
function GcPacer:finish()
    local c, heapKB = self.cycle, collectgarbage("count")
    self.running, self.cycle = false, nil
    self.passes = self.passes + 1
    -- (what was allocated while it swept is the next cycle's work)
    self.workMs, self.msPerKB = c.ms, c.ms / math.max(1, c.startKB)
    local goal, inUseKB = self.goalKB, math.max(0, heapKB - c.newKB)
    self.marginKB = marginFor(inUseKB)
    self.goalKB = inUseKB + self.marginKB
    if heapKB < self.goalKB then self.warned = false end
    if LOG then
        Log.Info("GC cycle: %.0f -> %.0f MB (goal %.0f, next %.0f), %.0f ms (marking %.0f) in %d frames, "
            .. "slice up to %.1f ms, step up to %.1f ms (%s), %.0f KB a frame%s", c.startKB / 1024, heapKB / 1024, goal / 1024,
            self.goalKB / 1024, c.ms, c.markMs or c.ms, c.frames, c.worstSlice, c.worstStep, c.worstIn or "marking", self.rateKB,
            GC.FreedReport())
    end
end

return GcPacer
