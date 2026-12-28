-- Logs each frame that took too long, with what the main thread spent it on, while LTHEORY_HITCH_LOG
-- is set: a frame over that many milliseconds (25 when the value is not a number) and over twice the
-- median of the frames before it (in a run's first frames, over the milliseconds alone). A report
-- splits the frame into the event loop (the Lua subscribers, each system's handler of an event, with
-- the engine work they call), the wait for the render thread at the frame's end and the rest of the
-- engine's frame (window events, input); lists the subscribers that took the most and the sections
-- they mark by name (`SubscriberProfile:mark`); tells what the Lua compiler did in it (`JitWatch`) and
-- how much of the frame the main thread had a processor, and how fast that ran (`CpuClock`); and adds
-- the render thread's times in the frames after it. Averages (`FrameTimeLog`, `SubscriberProfile`)
-- smooth such a frame away; this names what made it long.
--
-- The timings come from `SubscriberProfile`, which times every subscriber and section while this is
-- on and hands each timing over as it is taken. Recording a frame allocates nothing: the frame's
-- lists are reused, and only a hitch's report is built as tables.
local SubscriberName = require("Shared.Tools.SubscriberName")
local CostCapture = require("Shared.Tools.CostCapture")
local CpuClock = require("Shared.Tools.CpuClock")
local JitWatch = require("Shared.Tools.JitWatch")

-- Frames whose times give the median a frame is judged against.
local HISTORY = 120
-- Until this many frames are known, a frame over the floor is a hitch without the median: the first
-- frames of a run, where a scene's loading stalls are, have no median worth the name.
local MIN_HISTORY = 10
-- Subscribers, and sections, a full report lists.
local TOP = 8
-- Frames a report waits before it is written: the render thread runs a few frames behind the main
-- thread, so its times for the hitch's frame arrive only then.
local SETTLE_FRAMES = 4
-- Seconds between full reports. A hitch sooner after the last full one gets one line, so a stall of
-- many slow frames (a loading screen) logs one breakdown and then a line a frame.
local FULL_EVERY_S = 1
-- Frames after the Lua compiler dropped its code in which a slow frame is put down to it: the code is
-- compiled again as it runs hot.
local FLUSH_FRAMES = 60
-- The shortest time (ms) a subscriber or section is listed with on its own; shorter ones are summed.
local SHOW_MS = 0.5
-- The smallest allocation (KB) a subscriber's line shows.
local SHOW_KB = 256
-- The render thread's frames left out of reports. Its first frame is timed from the thread's start,
-- through the app's loading, and its GPU times come up to three frames (the frames in flight) late,
-- so the first four would put the loading's render work on whichever frame came first.
local RT_WARMUP_FRAMES = 4

---@class HitchRecorder
---@overload fun(self: HitchRecorder): HitchRecorder class internal
---@overload fun(): HitchRecorder class external
local HitchRecorder = Class("HitchRecorder", function(self)
    local floor = os.getenv("LTHEORY_HITCH_LOG")
    self.enabled = floor ~= nil and floor ~= ""
    self.floorMs = tonumber(floor) or 25
    self.frameNo = 0
    -- The last frames' times (ms) as a ring, and a list to sort them in.
    self.times, self.head, self.count, self.sorted = {}, 0, 0, {}
    -- This frame's subscribers and sections, a slot each: `slot[key]` is its index while `stamp[key]`
    -- is this frame's number (a key is a tunnel id or a section's name). The lists below are by index.
    self.slot, self.stamp = {}, {}
    self.keys, self.isSection, self.secs, self.calls, self.kb, self.n = {}, {}, {}, {}, {}, 0
    self.startAt, self.loopEndAt = nil, nil
    -- The main thread's processor time at the frame's start (s), nil where it can't be told.
    self.cpuAt = nil
    -- The compiler's counts at the frame's start, and the frame of its last flush.
    self.compiled, self.givenUp, self.flushes, self.flushFrame = 0, 0, 0, nil
    -- Reports waiting for the render thread's times (`SETTLE_FRAMES`).
    self.pending = {}
    self.rtFrame = nil
    self.lastFullAt = -math.huge
    self.hitches = 0
    -- Functions told of each report as it is written (`listen`).
    self.listeners = {}
end)

---Turns the recorder on from code, as LTHEORY_HITCH_LOG does, for frames over `floorMs` (25 by
---default). `SubscriberProfile:refresh()` then times the subscribers the reports list.
---@param floorMs number|nil
function HitchRecorder:enable(floorMs)
    self.enabled = true
    self.floorMs = floorMs or self.floorMs
end

---Turns the recorder off again: reports still waiting for the render thread's times are dropped, and
---the next `enable` starts timing frames afresh. `SubscriberProfile:refresh()` then stops timing the
---subscribers.
function HitchRecorder:disable()
    self.enabled = false
    JitWatch:set(false)
    self.startAt, self.loopEndAt = nil, nil
    self.pending = {}
end

---What a hitch's time went to: the section or the subscriber that took the most of it (a section
---that holds most of its subscriber's time names it more closely; one outside every subscriber, a
---scheduler's task, can take more than any), or, when neither took a third of the frame, the part
---of the frame that did; a frame that was slow in all its subscribers alike is told as that.
---@param p table A hitch report (`listen`)
---@return string
function HitchRecorder.causeOf(p)
    local name, ms = p.cause or "no subscriber", p.causeMs or 0
    if p.section and p.sectionMs >= 0.5 * ms then name, ms = p.section, p.sectionMs end
    if ms >= p.ms / 3 then return name end
    local outside, wait, rest = p.outsideMs or 0, p.waitMs or 0, p.restMs or 0
    local spread = (p.loopMs or 0) - outside
    if spread >= wait and spread >= rest and spread >= outside then
        return p.flushAgo and "all systems at once, after the Lua compiler dropped its code" or "all systems at once"
    end
    if wait >= outside and wait >= rest then return "waiting for the render thread" end
    if rest >= outside then return "outside the event loop" end
    return "the event loop, outside the subscribers"
end

---Calls `fn(report)` with each hitch as its report is written: its `number`, the time it began `at`
---(s), `ms`, the `median` it was judged against (nil in a run's first frames), `loopMs`, `waitMs`,
---`restMs`, the render thread's `execMs`, `presentMs` and `gpuMs`, the subscriber that took the most
---(`cause`, `causeMs`) and the section that did (`section`, `sectionMs`; nil when none was marked).
---@param fn fun(report: table)
function HitchRecorder:listen(fn)
    self.listeners[#self.listeners + 1] = fn
end

---The slot of `key` in this frame's lists, made on its first use in the frame.
---@param key integer|string
---@param isSection boolean
---@return integer
local function slotOf(self, key, isSection)
    if self.stamp[key] == self.frameNo then return self.slot[key] end
    local i = self.n + 1
    self.n = i
    self.slot[key], self.stamp[key] = i, self.frameNo
    self.keys[i], self.isSection[i] = key, isSection
    self.secs[i], self.calls[i], self.kb[i] = 0, 0, 0
    return i
end

---Adds a subscriber's call to this frame: the seconds it took and the KB it allocated.
---@param tunnelId integer
---@param seconds number
---@param kb number
function HitchRecorder:call(tunnelId, seconds, kb)
    local i = slotOf(self, tunnelId, false)
    self.secs[i] = self.secs[i] + seconds
    self.calls[i] = self.calls[i] + 1
    self.kb[i] = self.kb[i] + kb
end

---Adds the seconds a named section took to this frame.
---@param name string
---@param seconds number
function HitchRecorder:mark(name, seconds)
    local i = slotOf(self, name, true)
    self.secs[i] = self.secs[i] + seconds
    self.calls[i] = self.calls[i] + 1
end

---Judges the frame that just ended and writes the reports that are due; call first thing in a frame.
function HitchRecorder:frameStart()
    if not self.enabled then return end
    JitWatch:set(true)
    if JitWatch.flushes > self.flushes then self.flushFrame = self.frameNo end
    local now = Engine:getTime()
    self:settle()
    -- A cost capture's own frames are slow by its measuring, not by the scene.
    if CostCapture.isolating then
        self.frameNo, self.n, self.startAt = self.frameNo + 1, 0, nil
        return
    end
    if self.startAt then
        local ms = (now - self.startAt) * 1000
        if ms > self.floorMs then
            if self.count < MIN_HISTORY then
                self:hold(ms, nil)
            else
                local median = self:median()
                if ms > 2 * median then self:hold(ms, median) end
            end
        end
        self.head = self.head % HISTORY + 1
        self.times[self.head] = ms
        self.count = math.min(self.count + 1, HISTORY)
    elseif self.count == 0 then
        Log.Info("HitchRecorder: logging frames over %.0f ms and over twice the median", self.floorMs)
    end
    self.frameNo = self.frameNo + 1
    self.n = 0
    self.startAt, self.cpuAt = now, CpuClock.threadSeconds()
    self.compiled, self.givenUp, self.flushes = JitWatch.compiled, JitWatch.givenUp, JitWatch.flushes
end

---Notes the end of the frame's event loop; call last thing in it.
function HitchRecorder:frameEnd()
    if not self.enabled then return end
    self.loopEndAt = Engine:getTime()
end

---The median of the last frames' times (ms); at least one is known.
---@return number
function HitchRecorder:median()
    local n = self.count
    -- `count` only grows, so the list never holds more than the `n` copied in.
    local s = self.sorted
    for i = 1, n do s[i] = self.times[i] end
    table.sort(s)
    return s[math.ceil(n / 2)]
end

---Keeps the frame that just ended as a report, written once the render thread's times for it are in.
---@param ms number The frame's time
---@param median number|nil The median it was judged against; nil in a run's first frames
function HitchRecorder:hold(ms, median)
    local entries, subscribersMs = {}, 0
    for i = 1, self.n do
        entries[i] = { key = self.keys[i], isSection = self.isSection[i], ms = self.secs[i] * 1000,
            calls = self.calls[i], kb = self.kb[i] }
        if not self.isSection[i] then subscribersMs = subscribersMs + entries[i].ms end
    end
    table.sort(entries, function(a, b) return a.ms > b.ms end)
    -- A frame whose event loop didn't reach its end (an error) has no end of its own.
    local loopMs = (math.max(self.loopEndAt or self.startAt, self.startAt) - self.startAt) * 1000
    -- The main thread's wait at the end of the frame that just ended.
    local waitMs = tonumber(Renderer:statsMainWaitUs()) / 1000
    self.hitches = self.hitches + 1
    local cpu = CpuClock.threadSeconds()
    self.pending[#self.pending + 1] = {
        number = self.hitches, at = self.startAt, ms = ms, median = median, entries = entries,
        loopMs = loopMs, outsideMs = math.max(0, loopMs - subscribersMs), waitMs = waitMs,
        restMs = math.max(0, ms - loopMs - waitMs),
        cpuMs = cpu and self.cpuAt and (cpu - self.cpuAt) * 1000, core = CpuClock.describe(),
        compiled = JitWatch.compiled - self.compiled, givenUp = JitWatch.givenUp - self.givenUp,
        flushAgo = self.flushFrame and self.frameNo - self.flushFrame <= FLUSH_FRAMES
            and self.frameNo - self.flushFrame or nil,
        due = self.frameNo + SETTLE_FRAMES, rtFrames = 0, execMs = 0, presentMs = 0, gpuMs = 0,
    }
end

---Adds the render thread's newest frame to the waiting reports, and writes those that are due.
function HitchRecorder:settle()
    local rtFrame = tonumber(Renderer:statsFrameCount())
    local fresh = rtFrame ~= self.rtFrame and rtFrame > RT_WARMUP_FRAMES
    self.rtFrame = rtFrame
    local pending = self.pending
    if #pending == 0 then return end
    local execMs, presentMs, gpuMs = 0, 0, 0
    if fresh then
        -- The render thread's frame time counts its wait for the main thread's commands too: a main
        -- thread stall would show as the render thread's.
        execMs = math.max(0, tonumber(Renderer:statsFrameTimeUs()) - tonumber(Renderer:statsRecvWaitUs())) / 1000
        presentMs = tonumber(Renderer:statsPresentWaitUs()) / 1000
        if Renderer:statsGpuAvailable() then gpuMs = tonumber(Renderer:statsGpuTotalUs()) / 1000 end
    end
    local i = 1
    while i <= #pending do
        local p = pending[i]
        if fresh then
            p.rtFrames = p.rtFrames + 1
            p.execMs = math.max(p.execMs, execMs)
            p.presentMs = math.max(p.presentMs, presentMs)
            p.gpuMs = math.max(p.gpuMs, gpuMs)
        end
        if self.frameNo >= p.due then
            self:write(p)
            table.remove(pending, i)
        else
            i = i + 1
        end
    end
end

---@return string
local function label(e)
    return e.isSection and e.key or SubscriberName(e.key)
end

---A subscriber's calls in the frame, when more than one, and what it allocated, when much.
---@return string
local function detail(e)
    local s = e.calls > 1 and string.format(" x%d", e.calls) or ""
    if e.kb >= 1024 then return s .. string.format(", %.1f MB allocated", e.kb / 1024) end
    if e.kb >= SHOW_KB then return s .. string.format(", %.0f KB allocated", e.kb) end
    return s
end

---Logs a report's subscribers, the costliest first, with the rest summed in a line.
---@param entries table[]
local function writeSubscribers(entries)
    local shown, restMs, restN = 0, 0, 0
    for _, e in ipairs(entries) do
        if not e.isSection then
            if shown < TOP and (e.ms >= SHOW_MS or shown == 0) then
                shown = shown + 1
                Log.Info("HitchRecorder: %9.2f ms  %s%s", e.ms, label(e), detail(e))
            else
                restMs, restN = restMs + e.ms, restN + 1
            end
        end
    end
    if restN > 0 then Log.Info("HitchRecorder: %9.2f ms  %d more subscribers", restMs, restN) end
end

---Logs a report's sections in one line, the costliest first: parts of the subscribers' time, or of the
---scheduler's.
---@param entries table[]
local function writeSections(entries)
    local sections = {}
    for _, e in ipairs(entries) do
        if e.isSection and #sections < TOP and e.ms >= SHOW_MS then
            sections[#sections + 1] = string.format("%s %.1f", e.key, e.ms)
        end
    end
    if #sections > 0 then Log.Info("HitchRecorder:   sections (ms): %s", table.concat(sections, ", ")) end
end

---Names a report's costliest subscriber and section (`cause`, `section`) and tells the listeners.
---@param p table
function HitchRecorder:tell(p)
    p.causeMs, p.sectionMs = 0, 0
    for _, e in ipairs(p.entries) do
        if e.isSection and not p.section then
            p.section, p.sectionMs = e.key, e.ms
        elseif not e.isSection and not p.cause then
            p.cause, p.causeMs = label(e), e.ms
        end
    end
    for _, fn in ipairs(self.listeners) do fn(p) end
end

---Writes a report: in full, or as one line within `FULL_EVERY_S` of the last full one.
---@param p table
function HitchRecorder:write(p)
    if #self.listeners > 0 then self:tell(p) end
    local median = p.median and string.format("median %.1f", p.median) or "early frame"
    if p.at - self.lastFullAt < FULL_EVERY_S then
        local top = p.entries[1]
        Log.Info("HitchRecorder: hitch %d: %.1f ms (%s)%s", p.number, p.ms, median,
            top and string.format(", most in %s: %.1f ms", label(top), top.ms) or "")
        return
    end
    self.lastFullAt = p.at
    Log.Info("HitchRecorder: hitch %d at %.1f s: %.1f ms (%s): event loop %.1f ms (%.1f outside the"
        .. " subscribers), waiting for the render thread %.1f ms, the rest %.1f ms", p.number, p.at, p.ms, median,
        p.loopMs, p.outsideMs, p.waitMs, p.restMs)
    writeSubscribers(p.entries)
    writeSections(p.entries)
    if p.cpuMs then
        Log.Info("HitchRecorder:   main thread on a processor for %.1f ms of it%s", p.cpuMs,
            p.core and "; " .. p.core or "")
    end
    if p.compiled + p.givenUp > 0 or p.flushAgo then
        Log.Info("HitchRecorder:   Lua compiler: %d traces compiled, %d given up%s", p.compiled, p.givenUp,
            p.flushAgo and string.format("; it dropped all its code %d frames before (%d times so far)", p.flushAgo,
                JitWatch.flushes) or "")
    end
    if p.rtFrames > 0 then
        Log.Info("HitchRecorder:   render thread, %d frames after it: up to %.1f ms executing, %.1f ms"
            .. " presenting%s", p.rtFrames, p.execMs, p.presentMs,
            p.gpuMs > 0 and string.format(", GPU %.1f ms", p.gpuMs) or "")
    end
end

return HitchRecorder()
