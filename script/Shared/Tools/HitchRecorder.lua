-- Logs each frame that took too long, with what the main thread spent it on, while
-- MERIDIAN_HITCH_LOG is set (or while enabled from code, e.g. by RenderInfoOverlay):
-- a frame over that many milliseconds (25 when the value is not a number) and over twice
-- the median of the frames before it (in a run's first frames, over the milliseconds alone).
-- A report splits the frame into the event loop (the Lua subscribers, each system's handler
-- of an event, with the engine work they call), the wait for the render thread at the frame's
-- end and the rest of the engine's frame (window events, input); lists the subscribers that
-- took the most and the sections marked by name (`HitchRecorder:mark`); and adds the render
-- thread's times in the frames after it.
--
-- Recording a normal frame allocates nothing: the frame's lists are reused, and only a
-- hitch's report is built as tables.

-- Frames whose times give the median a frame is judged against.
local HISTORY = 120
-- Until this many frames are known, a frame over the floor is a hitch without the median:
-- the first frames of a run, where a scene's loading stalls are, have no median worth the name.
local MIN_HISTORY = 10
-- Subscribers, and sections, a full report lists.
local TOP = 8
-- Frames a report waits before it is written: the render thread runs a few frames behind the
-- main thread, so its times for the hitch's frame arrive only then.
local SETTLE_FRAMES = 4
-- Seconds between full reports. A hitch sooner after the last full one gets one line, so a
-- stall of many slow frames (a loading screen) logs one breakdown and then a line a frame.
local FULL_EVERY_S = 1
-- The shortest time (ms) a subscriber or section is listed with on its own; shorter ones are summed.
local SHOW_MS = 0.5
-- The smallest allocation (KB) a subscriber's line shows.
local SHOW_KB = 256
-- The render thread's frames left out of reports. Its first frame is timed from the thread's
-- start, through the app's loading, and its GPU times come up to three frames (the frames in
-- flight) late, so the first four would put the loading's render work on whichever frame came first.
local RT_WARMUP_FRAMES = 4

---@class (exact) HitchEntry
---@field key integer|string
---@field isSection boolean
---@field ms number
---@field calls integer
---@field kb number

---@class (exact) HitchReport
---@field number integer
---@field at number
---@field ms number
---@field median number|nil
---@field entries HitchEntry[]
---@field loopMs number
---@field outsideMs number
---@field waitMs number
---@field restMs number
---@field due integer
---@field rtFrames integer
---@field execMs number
---@field presentMs number
---@field gpuMs number
---@field cause string|nil
---@field causeMs number|nil
---@field section string|nil
---@field sectionMs number|nil

---@class (exact) HitchRecorder
---@field __index HitchRecorder
---@field enabled boolean
---@field envEnabled boolean
---@field floorMs number
---@field frameNo integer
---@field times number[]
---@field head integer
---@field count integer
---@field sorted number[]
---@field slot table<integer|string, integer>
---@field stamp table<integer|string, integer>
---@field keys (integer|string)[]
---@field isSection boolean[]
---@field secs number[]
---@field calls integer[]
---@field kb number[]
---@field n integer
---@field startAt number|nil
---@field loopEndAt number|nil
---@field pending HitchReport[]
---@field rtFrame number|nil
---@field lastFullAt number
---@field hitches integer
---@field listeners (fun(report: HitchReport))[]
---@field new fun(envFloor?: string|nil): HitchRecorder
---@field causeOf fun(p: HitchReport): string
local HitchRecorder = {}
HitchRecorder.__index = HitchRecorder

---Creates a new HitchRecorder instance. Reads `MERIDIAN_HITCH_LOG` unless `envFloor` is provided.
---@param envFloor string|nil
---@return HitchRecorder
function HitchRecorder.new(envFloor)
    local floor = envFloor
    if floor == nil then
        floor = os.getenv("MERIDIAN_HITCH_LOG")
    end
    local envOn = floor ~= nil and floor ~= ""
    local self = setmetatable({
        enabled = envOn,
        envEnabled = envOn,
        floorMs = tonumber(floor) or 25,
        frameNo = 0,
        -- The last frames' times (ms) as a ring, and a list to sort them in.
        times = {},
        head = 0,
        count = 0,
        sorted = {},
        -- This frame's subscribers and sections, a slot each: `slot[key]` is its index while
        -- `stamp[key]` is this frame's number (a key is a tunnel id or a section's name).
        slot = {},
        stamp = {},
        keys = {},
        isSection = {},
        secs = {},
        calls = {},
        kb = {},
        n = 0,
        startAt = nil,
        loopEndAt = nil,
        -- Reports waiting for the render thread's times (`SETTLE_FRAMES`).
        pending = {},
        rtFrame = nil,
        lastFullAt = -math.huge,
        hitches = 0,
        -- Functions told of each report as it is written (`listen`).
        listeners = {},
    }, HitchRecorder)
    return self
end

---Turns the recorder on from code, as MERIDIAN_HITCH_LOG does, for frames over `floorMs`
---(25 by default).
---@param floorMs number|nil
function HitchRecorder:enable(floorMs)
    self.enabled = true
    self.floorMs = floorMs or self.floorMs
end

---Turns the recorder off again: reports still waiting for the render thread's times are
---dropped, and the next `enable` starts timing frames afresh.
function HitchRecorder:disable()
    self.enabled = false
    self.startAt = nil
    self.loopEndAt = nil
    self.pending = {}
end

---What a hitch's time went to: the section or the subscriber that took the most of it
---(a section that holds most of its subscriber's time names it more closely), or, when
---neither took a third of the frame, the part of the frame that did.
---@param p HitchReport A hitch report (`listen`)
---@return string
function HitchRecorder.causeOf(p)
    local name = p.cause or "no subscriber"
    local ms = p.causeMs or 0
    local section = p.section
    if section and (p.sectionMs or 0) >= 0.5 * ms then
        name = section
        ms = p.sectionMs or 0
    end
    if ms >= p.ms / 3 then return name end
    local outside = p.outsideMs or 0
    local wait = p.waitMs or 0
    local rest = p.restMs or 0
    if wait >= outside and wait >= rest then return "waiting for the render thread" end
    if rest >= outside then return "outside the event loop" end
    return "the event loop, outside the subscribers"
end

---Calls `fn(report)` with each hitch as its report is written.
---@param fn fun(report: HitchReport)
function HitchRecorder:listen(fn)
    self.listeners[#self.listeners + 1] = fn
end

---The slot of `key` in this frame's lists, made on its first use in the frame.
---@param self HitchRecorder
---@param key integer|string
---@param isSection boolean
---@return integer
local function slotOf(self, key, isSection)
    if self.stamp[key] == self.frameNo then return self.slot[key] end
    local i = self.n + 1
    self.n = i
    self.slot[key] = i
    self.stamp[key] = self.frameNo
    self.keys[i] = key
    self.isSection[i] = isSection
    self.secs[i] = 0
    self.calls[i] = 0
    self.kb[i] = 0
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
    local now = Engine:getTime()
    self:settle()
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
        if self.count < HISTORY then
            self.count = self.count + 1
        end
    else
        Log.Info("HitchRecorder: logging frames over %.0f ms and over twice the median", self.floorMs)
    end
    self.frameNo = self.frameNo + 1
    self.n = 0
    self.startAt = now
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
    ---@type HitchEntry[]
    local entries = {}
    local subscribersMs = 0
    for i = 1, self.n do
        local entryMs = self.secs[i] * 1000
        entries[i] = {
            key = self.keys[i],
            isSection = self.isSection[i],
            ms = entryMs,
            calls = self.calls[i],
            kb = self.kb[i],
        }
        if not self.isSection[i] then subscribersMs = subscribersMs + entryMs end
    end
    table.sort(entries, function(a, b) return a.ms > b.ms end)
    -- A frame whose event loop didn't reach its end (an error) has no end of its own.
    local startAt = self.startAt or 0
    local loopEndAt = self.loopEndAt or startAt
    local loopMs = math.max(0, loopEndAt - startAt) * 1000
    -- The main thread's wait at the end of the frame that just ended.
    local waitMs = (tonumber(Renderer:statsMainWaitUs()) or 0) / 1000
    self.hitches = self.hitches + 1
    ---@type HitchReport
    local report = {
        number = self.hitches,
        at = startAt,
        ms = ms,
        median = median,
        entries = entries,
        loopMs = loopMs,
        outsideMs = math.max(0, loopMs - subscribersMs),
        waitMs = waitMs,
        restMs = math.max(0, ms - loopMs - waitMs),
        due = self.frameNo + SETTLE_FRAMES,
        rtFrames = 0,
        execMs = 0,
        presentMs = 0,
        gpuMs = 0,
        cause = nil,
        causeMs = nil,
        section = nil,
        sectionMs = nil,
    }
    self.pending[#self.pending + 1] = report
end

---Adds the render thread's newest frame to the waiting reports, and writes those that are due.
function HitchRecorder:settle()
    local rtFrame = tonumber(Renderer:statsFrameCount()) or 0
    local fresh = rtFrame ~= self.rtFrame and rtFrame > RT_WARMUP_FRAMES
    self.rtFrame = rtFrame
    local pending = self.pending
    if #pending == 0 then return end
    local execMs, presentMs, gpuMs = 0, 0, 0
    if fresh then
        -- The render thread's frame time counts its wait for the main thread's commands too:
        -- a main thread stall would show as the render thread's.
        local frameUs = tonumber(Renderer:statsFrameTimeUs()) or 0
        local recvUs = tonumber(Renderer:statsRecvWaitUs()) or 0
        execMs = math.max(0, frameUs - recvUs) / 1000
        presentMs = (tonumber(Renderer:statsPresentWaitUs()) or 0) / 1000
        if Renderer:statsGpuAvailable() then
            gpuMs = (tonumber(Renderer:statsGpuTotalUs()) or 0) / 1000
        end
    end
    local i = 1
    while i <= #pending do
        local p = pending[i]
        if fresh then
            p.rtFrames = p.rtFrames + 1
            if execMs > p.execMs then p.execMs = execMs end
            if presentMs > p.presentMs then p.presentMs = presentMs end
            if gpuMs > p.gpuMs then p.gpuMs = gpuMs end
        end
        if self.frameNo >= p.due then
            self:write(p)
            table.remove(pending, i)
        else
            i = i + 1
        end
    end
end

---@param e HitchEntry
---@return string
local function label(e)
    if e.isSection then
        return tostring(e.key)
    end
    local tunnelId = e.key --[[@as integer]]
    return (EventTunnelNames and EventTunnelNames[tunnelId]) or tostring(tunnelId)
end

---A subscriber's calls in the frame, when more than one, and what it allocated, when much.
---@param e HitchEntry
---@return string
local function detail(e)
    local s = e.calls > 1 and string.format(" x%d", e.calls) or ""
    if e.kb >= 1024 then return s .. string.format(", %.1f MB allocated", e.kb / 1024) end
    if e.kb >= SHOW_KB then return s .. string.format(", %.0f KB allocated", e.kb) end
    return s
end

---Logs a report's subscribers, the costliest first, with the rest summed in a line.
---@param entries HitchEntry[]
local function writeSubscribers(entries)
    local shown, restMs, restN = 0, 0, 0
    for _, e in ipairs(entries) do
        if not e.isSection then
            if shown < TOP and (e.ms >= SHOW_MS or shown == 0) then
                shown = shown + 1
                Log.Info("HitchRecorder: %9.2f ms  %s%s", e.ms, label(e), detail(e))
            else
                restMs = restMs + e.ms
                restN = restN + 1
            end
        end
    end
    if restN > 0 then Log.Info("HitchRecorder: %9.2f ms  %d more subscribers", restMs, restN) end
end

---Logs a report's sections in one line, the costliest first: parts of the subscribers' time.
---@param entries HitchEntry[]
local function writeSections(entries)
    ---@type string[]
    local sections = {}
    for _, e in ipairs(entries) do
        if e.isSection and #sections < TOP and e.ms >= SHOW_MS then
            sections[#sections + 1] = string.format("%s %.1f", tostring(e.key), e.ms)
        end
    end
    if #sections > 0 then Log.Info("HitchRecorder:   sections (ms): %s", table.concat(sections, ", ")) end
end

---Names a report's costliest subscriber and section (`cause`, `section`) and tells the listeners.
---@param p HitchReport
function HitchRecorder:tell(p)
    p.causeMs = 0
    p.sectionMs = 0
    for _, e in ipairs(p.entries) do
        if e.isSection and not p.section then
            p.section = tostring(e.key)
            p.sectionMs = e.ms
        elseif not e.isSection and not p.cause then
            p.cause = label(e)
            p.causeMs = e.ms
        end
    end
    for _, fn in ipairs(self.listeners) do fn(p) end
end

---Writes a report: in full, or as one line within `FULL_EVERY_S` of the last full one.
---@param p HitchReport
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
    if p.rtFrames > 0 then
        Log.Info("HitchRecorder:   render thread, %d frames after it: up to %.1f ms executing, %.1f ms"
            .. " presenting%s", p.rtFrames, p.execMs, p.presentMs,
            p.gpuMs > 0 and string.format(", GPU %.1f ms", p.gpuMs) or "")
    end
end

return HitchRecorder.new()
