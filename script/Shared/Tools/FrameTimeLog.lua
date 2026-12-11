-- Logs how even the frames are every LTHEORY_FRAME_LOG seconds: the wall time between frames as its
-- median, 95th and 99th percentiles and worst, and the hitches (frames over twice the median and over
-- `hitchMs`). Averages hide the stalls a player feels; this is for measuring them in a log. With it,
-- the render thread's side as averages a frame: its draw calls, the time it spent executing a frame,
-- and the time the main thread waited for it.

---@class FrameTimeLog
---@overload fun(self: FrameTimeLog): FrameTimeLog class internal
---@overload fun(): FrameTimeLog class external
local FrameTimeLog = Class("FrameTimeLog", function(self)
    self.intervalS = tonumber(os.getenv("LTHEORY_FRAME_LOG"))
    self.enabled = self.intervalS ~= nil and self.intervalS > 0
    -- A frame this long (ms), and twice the median, counts as a hitch.
    self.hitchMs = 25
    self.samples = {}
    self.n = 0
    self.clock = nil
    self.lastAt = nil
    self.nextAt = 0
    -- Render-thread sums over the interval, one sample per frame it completed.
    self.rtFrame = nil
    self.rtN, self.draws, self.execUs, self.waitUs = 0, 0, 0, 0
end)

local function at(sorted, n, p)
    return sorted[math.max(1, math.min(n, math.ceil(n * p)))]
end

---Notes the frame's time and logs the report when it is due; call once a frame.
function FrameTimeLog:frame()
    if not self.enabled then return end
    self.clock = self.clock or TimeStamp.Now()
    local now = self.clock:getElapsed()
    if self.lastAt then
        self.n = self.n + 1
        self.samples[self.n] = (now - self.lastAt) * 1000
    else
        self.nextAt = now + self.intervalS
    end
    self.lastAt = now
    -- The stats are the last frame the render thread completed: count each one once.
    local rtFrame = tonumber(Renderer:statsFrameCount())
    if rtFrame ~= self.rtFrame then
        self.rtFrame = rtFrame
        self.rtN = self.rtN + 1
        self.draws = self.draws + tonumber(Renderer:statsDrawCalls())
        self.execUs = self.execUs + tonumber(Renderer:statsFrameTimeUs())
        self.waitUs = self.waitUs + tonumber(Renderer:statsMainWaitUs())
    end
    if now < self.nextAt or self.n == 0 then return end
    self.nextAt = now + self.intervalS

    local s, n = self.samples, self.n
    for i = #s, n + 1, -1 do s[i] = nil end
    table.sort(s)
    local median = at(s, n, 0.5)
    local hitch = math.max(self.hitchMs, 2 * median)
    local hitches = 0
    for i = n, 1, -1 do
        if s[i] <= hitch then break end
        hitches = hitches + 1
    end
    local rtN = math.max(1, self.rtN)
    Log.Info("FrameTimeLog: %d frames, p50 %.1f p95 %.1f p99 %.1f max %.1f ms, %d hitches over %.0f ms"
        .. " | render thread: %.0f draws, %.2f ms executing, main waited %.2f ms",
        n, median, at(s, n, 0.95), at(s, n, 0.99), s[n], hitches, hitch,
        self.draws / rtN, self.execUs / rtN / 1000, self.waitUs / rtN / 1000)
    self.n = 0
    self.rtN, self.draws, self.execUs, self.waitUs = 0, 0, 0, 0
end

return FrameTimeLog()
