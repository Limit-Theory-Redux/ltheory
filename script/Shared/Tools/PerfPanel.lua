-- The performance panel: live figures in the window's bottom-right corner, over whatever the game drew.
-- - frames a second and the frame's time, and a graph of the last five seconds' frames, each bar the
--   slowest frame of its slice of time (a frame fills the slices it lasted): green to 60 frames a
--   second, amber to 30, red past that;
-- - the median, 95%, 99% and worst frame: of the last five seconds, or of a section a caller marks
--   (`startSection`: the benchmark tour's legs);
-- - the main thread's, the render thread's and the GPU's time a frame, the GPU's share of the frame
--   and the draw calls (Windows doesn't give a process the driver's GPU usage; the share of the frame
--   the GPU worked is the nearest it has);
-- - the GPU's three heaviest render passes, by their running average, each with its time a frame;
-- - the process's memory since the panel was shown, a tick at each section's start; the Lua heap,
--   the textures' memory and the entities;
-- - the hitches of the last minute (or of the section) and what the worst of them went to.
--
-- It shows while Settings > Interface > Performance Panel is on, for a run started with
-- `ltr --perf-panel`, or when a caller forces it (`force`). In capture mode the setting alone doesn't
-- show it, so captures stay as they were. While it shows, the hitch recorder runs (it names the
-- hitches' causes, and logs each hitch); the panel turns the recorder off again when it hides, unless
-- something else turned it on. Hidden, it reads nothing. The frame's figures are read every frame; the
-- memory and the entities, slower to read, twice a second.
local DrawEx            = require("UI.DrawEx")
local Registry          = require("Core.ECS.Registry")
local GpuPasses         = require("Shared.Tools.GpuPasses")
local HitchRecorder     = require("Shared.Tools.HitchRecorder")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local SimPace           = require("Core.Util.SimPace")

local Panel = {}
Panel.__index = Panel

local FONT = "Unageo-Medium"
local WIDTH, PAD, GAP = 320, 12, 8
local GRAPH_S, COLUMNS, GRAPH_H, GRAPH_MS = 5, 148, 64, 50
local MEMORY_H, SAMPLE_S = 34, 0.5
-- The memory graph's samples are halved, every other one dropped, when there are more than this.
local MEMORY_SAMPLES = 2000
-- The GPU passes listed, and the height of their rows with their heading.
local PASSES = 3
local PASSES_H = 18 + PASSES * 18 + 6
-- Frame times are counted in buckets of a quarter millisecond, to 200 ms; slower frames count in the
-- last one (the worst frame is kept exactly).
local BUCKET_MS, BUCKETS = 0.25, 800
-- Without a section, the hitches of this many seconds are counted.
local HITCH_S = 60
-- How fast the figures shown follow the frames: each frame moves them this share of the way.
local FOLLOW = 0.08
local MB = 1024 * 1024
-- The renderer reports the most a u64 holds for what the backend can't count.
local UNKNOWN = 1.8e19

local colors = {
    bg = Color(0.03, 0.04, 0.06, 0.84),
    border = Color(0.23, 0.25, 0.32, 1),
    graph = Color(0.06, 0.07, 0.11, 1),
    guide = Color(0.23, 0.27, 0.34, 1),
    good = Color(0.36, 0.79, 0.65, 1),
    slow = Color(0.94, 0.62, 0.15, 1),
    hitch = Color(0.89, 0.29, 0.29, 1),
    track = Color(0.12, 0.15, 0.2, 1),
    cpu = Color(0.5, 0.47, 0.87, 1),
    gpu = Color(0.85, 0.35, 0.19, 1),
    memory = Color(0.52, 0.72, 0.92, 1),
    tick = Color(0.17, 0.2, 0.27, 1),
}
local WHITE, MUTED, RED = { 1, 1, 1 }, { 0.56, 0.6, 0.67 }, { 0.94, 0.58, 0.58 }
local WARN = { 0.94, 0.62, 0.15 }

---Starts the figures afresh: the frames, the memory graph and the hitches.
function Panel:reset()
    self.columns, self.column, self.frameMs, self.mainMs, self.renderMs, self.gpuMs = {}, nil, nil, 0, 0, nil
    self.draws, self.rtFrame, self.gpuFrame, self.passes = 0, nil, nil, {}
    self.section, self.buckets, self.frames, self.worst = nil, {}, 0, 0
    -- The last five seconds' frames, oldest first (`first`..`last`), while no section is marked.
    self.recentAt, self.recentMs, self.first, self.last = {}, {}, 1, 0
    self.hitches = {}
    self.memory, self.ticks, self.startedAt, self.nextSample = {}, {}, nil, 0
    self.processMb, self.heapMb, self.textureMb, self.entities = 0, 0, nil, 0
    self.lastAt = nil
end

---@return table
function Panel.new()
    local panel = setmetatable({ active = false, forced = false, captureMode = false, listening = false,
        ownsRecorder = false }, Panel)
    panel:reset()
    return panel
end

---Notes whether the application captures frames (`LTHEORY_CAPTURE`): then the setting alone doesn't
---show the panel.
---@param captureMode boolean
function Panel:init(captureMode)
    self.captureMode = captureMode == true
end

---Whether the panel shows: forced, asked for on the command line (`--perf-panel`) or, outside
---capture mode, switched on in the settings.
---@return boolean
function Panel:shown()
    return self.forced or __perf_panel__ == true or (not self.captureMode and GameState.ui.perfPanel == true)
end

---Shows the panel whatever the settings (`true`), or leaves it to them again (`false`). Forced on, it
---starts at once, so a section marked straight after is kept.
---@param on boolean
function Panel:force(on)
    self.forced = on
    if self:shown() and not self.active then self:start() end
end

---The panel starts showing: figures afresh, and the hitch recorder on.
function Panel:start()
    self.active = true
    self:reset()
    if not HitchRecorder.enabled then
        HitchRecorder:enable()
        SubscriberProfile:refresh()
        self.ownsRecorder = true
    end
    if not self.listening then
        self.listening = true
        HitchRecorder:listen(function(p) if self.active then self:hitch(p) end end)
    end
end

---The panel stops showing: the hitch recorder off again if the panel turned it on.
function Panel:stop()
    self.active = false
    if self.ownsRecorder then
        HitchRecorder:disable()
        SubscriberProfile:refresh()
        self.ownsRecorder = false
    end
end

local function follow(shown, value)
    return shown and shown + (value - shown) * FOLLOW or value
end

local function entityCount()
    local n = 0
    for _ in pairs(Registry.entities) do n = n + 1 end
    return n
end

local function bucketOf(ms)
    return math.min(BUCKETS, math.floor(ms / BUCKET_MS) + 1)
end

---The heaviest of the GPU's passes by their running average (the renderer lists them by the last
---frame's time, which jumps about from frame to frame).
---@return table[]
local function heaviestPasses()
    local list = {}
    for i, pass in ipairs(GpuPasses.read()) do list[i] = pass end
    table.sort(list, function(a, b) return a.smoothMs > b.smoothMs end)
    for i = #list, PASSES + 1, -1 do list[i] = nil end
    return list
end

---The render thread's and the GPU's newest times, each frame's once.
function Panel:readRenderer()
    local rtFrame = tonumber(Renderer:statsFrameCount())
    if rtFrame ~= self.rtFrame then
        self.rtFrame = rtFrame
        -- The render thread's frame time counts its waits for the main thread's commands and for the GPU too.
        local wait = tonumber(Renderer:statsGpuWaitUs())
        local exec = tonumber(Renderer:statsFrameTimeUs()) - tonumber(Renderer:statsRecvWaitUs()) - wait
        self.renderMs = follow(self.renderMs, math.max(0, exec) / 1000)
        self.gpuWaitMs = follow(self.gpuWaitMs, wait / 1000)
        self.submitMs = follow(self.submitMs, tonumber(Renderer:statsSubmitUs()) / 1000)
        self.uploadMs = follow(self.uploadMs, tonumber(Renderer:statsUploadUs()) / 1000)
        self.pipelineMs = follow(self.pipelineMs, tonumber(Renderer:statsPipelineUs()) / 1000)
        self.presentMs = follow(self.presentMs, tonumber(Renderer:statsPresentWaitUs()) / 1000)
        self.submits = tonumber(Renderer:statsSubmits())
        self.draws = tonumber(Renderer:statsDrawCalls())
    end
    local gpuFrame = tonumber(Renderer:statsGpuFrames())
    if gpuFrame ~= self.gpuFrame and Renderer:statsGpuAvailable() then
        self.gpuFrame = gpuFrame
        self.gpuMs = follow(self.gpuMs, tonumber(Renderer:statsGpuTotalUs()) / 1000)
        self.passes = heaviestPasses()
    end
end

---The memory and the entities, twice a second; the process's memory also goes on the graph.
---@param now number
function Panel:sample(now)
    if now < self.nextSample then return end
    self.nextSample = now + SAMPLE_S
    self.processMb = tonumber(ProcessMemory.ResidentBytes()) / MB
    self.heapMb = collectgarbage("count") / 1024
    local textureBytes = tonumber(Renderer:statsTextureBytes())
    self.textureMb = textureBytes < UNKNOWN and textureBytes / MB or nil
    self.entities = entityCount()
    local memory = self.memory
    memory[#memory + 1] = { at = now, mb = self.processMb }
    if #memory > MEMORY_SAMPLES then
        local kept = {}
        for i = 1, #memory, 2 do kept[#kept + 1] = memory[i] end
        if kept[#kept] ~= memory[#memory] then kept[#kept + 1] = memory[#memory] end
        self.memory = kept
    end
end

---Without a section: the frames older than the graph's five seconds leave the frame figures.
---@param now number
function Panel:forgetOld(now)
    local at, ms = self.recentAt, self.recentMs
    local worstLeft = false
    while self.first <= self.last and at[self.first] < now - GRAPH_S do
        local old = ms[self.first]
        local bucket = bucketOf(old)
        self.buckets[bucket] = self.buckets[bucket] - 1
        self.frames = self.frames - 1
        worstLeft = worstLeft or old >= self.worst
        at[self.first], ms[self.first] = nil, nil
        self.first = self.first + 1
    end
    if worstLeft then
        self.worst = 0
        for i = self.first, self.last do self.worst = math.max(self.worst, ms[i]) end
    end
    -- Now and then the list starts again from 1, so its indices don't grow without end.
    if self.first > 4096 then
        local keptAt, keptMs = {}, {}
        for i = self.first, self.last do
            keptAt[i - self.first + 1], keptMs[i - self.first + 1] = at[i], ms[i]
        end
        self.recentAt, self.recentMs, self.last, self.first = keptAt, keptMs, self.last - self.first + 1, 1
    end
end

---A frame that ran: `ms` from its start to the next's.
---@param ms number
---@param now number Seconds (`Engine:getTime`)
function Panel:frame(ms, now)
    self.startedAt = self.startedAt or now
    self.frameMs = follow(self.frameMs, ms)
    self.mainMs = follow(self.mainMs, math.max(0, ms - tonumber(Renderer:statsMainWaitUs()) / 1000))
    -- The graph's bars: the slowest frame in each slice of time. A frame fills every slice it took, so
    -- a slow one draws as wide as it lasted.
    local column = math.floor(now * COLUMNS / GRAPH_S)
    for c = math.max((self.column or column - 1) + 1, column - COLUMNS + 1), column do
        self.columns[c % COLUMNS] = 0
    end
    self.column = column
    local from = math.max(math.floor((now - ms / 1000) * COLUMNS / GRAPH_S), column - COLUMNS + 1)
    for c = from, column do
        self.columns[c % COLUMNS] = math.max(self.columns[c % COLUMNS] or 0, ms)
    end
    local bucket = bucketOf(ms)
    self.buckets[bucket] = (self.buckets[bucket] or 0) + 1
    self.frames, self.worst = self.frames + 1, math.max(self.worst, ms)
    if not self.section then
        self.last = self.last + 1
        self.recentAt[self.last], self.recentMs[self.last] = now, ms
        self:forgetOld(now)
        while self.hitches[1] and self.hitches[1].at < now - HITCH_S do table.remove(self.hitches, 1) end
    end
    self:readRenderer()
    self:sample(now)
end

---Each frame, first thing (`Application:eventLoop`): starts or stops the panel as its switches
---change, and times the frame before this one while it shows.
function Panel:tick()
    local shown = self:shown()
    if shown ~= self.active then
        if shown then self:start() else self:stop() end
    end
    if not shown then return end
    local now = Engine:getTime()
    if self.lastAt then self:frame((now - self.lastAt) * 1000, now) end
    self.lastAt = now
end

---Marks a section (`label`, such as "this leg"): the frame figures and the hitches count from now
---until the next, instead of over the last seconds, and the memory graph gets a tick.
---@param label string
---@param now number Seconds (`Engine:getTime`)
function Panel:startSection(label, now)
    self.section, self.buckets, self.frames, self.worst, self.hitches = label, {}, 0, 0, {}
    self.recentAt, self.recentMs, self.first, self.last = {}, {}, 1, 0
    self.ticks[#self.ticks + 1] = now
end

---A hitch the hitch recorder reported, with what its time went to: a script's subscriber by its
---file's name and line (`Tour@263:Render`), not its whole path.
---@param p table A hitch report (`HitchRecorder:listen`)
function Panel:hitch(p)
    local what = HitchRecorder.causeOf(p)
    self.hitches[#self.hitches + 1] = { at = p.at, ms = p.ms, what = what:match("[^\\/]+$") or what }
end

---The frame time that `share` of the counted frames took no longer than, to a bucket's width.
---@param share number
---@return number ms
function Panel:percentile(share)
    local want, seen = share * self.frames, 0
    for b = 1, BUCKETS do
        seen = seen + (self.buckets[b] or 0)
        if seen >= want then return math.min(b * BUCKET_MS, self.worst) end
    end
    return self.worst
end

---`s` cut to fit `w` pixels at `size`, with "..." where it was cut.
local function fit(s, size, w)
    local font = Cache.Font(FONT, size)
    if font:getSize(s).z <= w then return s end
    while #s > 1 and font:getSize(s .. "...").z > w do s = s:sub(1, -2) end
    return s .. "..."
end

local function text(s, size, x, y, w, color, alignX)
    DrawEx.TextAlpha(FONT, s, size, x, y, w, size + 4, color[1], color[2], color[3], 1, alignX or 0, 0.5)
end

local function frameColor(ms)
    if ms > 33.3 then return colors.hitch end
    return ms > 16.7 and colors.slow or colors.good
end

---Frames a second, the frame's time, and the graph of the last five seconds.
function Panel:drawFrames(x, y, w)
    local ms = self.frameMs or 0
    local fps = string.format("%.0f", ms > 0 and 1000 / ms or 0)
    text(fps, 26, x, y, w, WHITE)
    text("fps", 13, x + Cache.Font(FONT, 26):getSize(fps).z + 6, y + 6, 30, MUTED)
    text(string.format("%.1f ms a frame", ms), 12, x, y + 4, w, MUTED, 1)
    -- The world's speed over the clock's: slower at a very low frame rate (`SimPace`) or in slow motion, 0 paused.
    local speed = SimPace.ofClock(EventBus:getTimeScale(), ms / 1000)
    text(string.format("sim %.2fx", speed), 12, x, y + 4, w, speed < 1 and WARN or MUTED, 0.5)
    y = y + 36
    text("FRAME TIME, LAST 5 SECONDS", 11, x, y, w, MUTED)
    y = y + 18
    Imm.Rect(x, y, w, GRAPH_H, colors.graph)
    local barW = w / COLUMNS
    for i = 0, COLUMNS - 1 do
        local c = (self.column or 0) - COLUMNS + 1 + i
        local f = self.columns[c % COLUMNS] or 0
        if f > 0 then
            local h = math.min(GRAPH_H, math.max(1, GRAPH_H * f / GRAPH_MS))
            Imm.Rect(x + i * barW, y + GRAPH_H - h, math.max(1, barW - 0.5), h, frameColor(f))
        end
    end
    for _, ref in ipairs({ 16.7, 33.3 }) do
        local ly = y + GRAPH_H - GRAPH_H * ref / GRAPH_MS
        Imm.Line(x, ly, x + w, ly, colors.guide, 1)
        text(string.format("%.1f ms", ref), 10, x, ly - 14, w - 4, MUTED, 1)
    end
    y = y + GRAPH_H + 4
    local quarter = w / 4
    local figures = { { "median", self:percentile(0.5) }, { "95%", self:percentile(0.95) },
        { "99%", self:percentile(0.99) }, { "worst", self.worst } }
    for i, figure in ipairs(figures) do
        text(string.format("%s %.1f", figure[1], figure[2]), 12, x + (i - 1) * quarter, y, quarter, MUTED)
    end
    return y + 24
end

---One bar: a label (`labelW` across, 62 unless given), how full of the frame its time is, and its
---milliseconds.
local function bar(label, ms, frameMs, color, x, y, w, labelW)
    labelW = labelW or 62
    text(label, 12, x, y, labelW, MUTED)
    local tx, tw = x + labelW + 8, w - labelW - 8 - 60
    Imm.Rect(tx, y + 5, tw, 7, colors.track)
    local share = frameMs > 0 and math.min(1, ms / frameMs) or 0
    if share > 0 then Imm.Rect(tx, y + 5, tw * share, 7, color) end
    text(string.format("%.1f ms", ms), 12, x, y, w, WHITE, 1)
end

---The main thread's, the render thread's and the GPU's time a frame, the GPU's share and the draws.
function Panel:drawThreads(x, y, w)
    local frameMs = self.frameMs or 0
    bar("main", self.mainMs, frameMs, colors.cpu, x, y, w)
    bar("render", self.renderMs, frameMs, colors.cpu, x, y + 18, w)
    -- What the render thread's time goes to, and what it waits for on top of it.
    text(string.format("%d submits %.1f · uploads %.1f · shaders %.1f", self.submits or 0, self.submitMs or 0,
        self.uploadMs or 0, self.pipelineMs or 0), 12, x + 70, y + 36, w - 70, MUTED)
    text(string.format("waits: GPU %.1f · picture shown %.1f", self.gpuWaitMs or 0, self.presentMs or 0), 12, x + 70,
        y + 54, w - 70, MUTED)
    y = y + 72
    if self.gpuMs then
        bar("GPU", self.gpuMs, frameMs, colors.gpu, x, y, w)
        local busy = frameMs > 0 and math.min(100, 100 * self.gpuMs / frameMs) or 0
        text("GPU busy", 12, x, y + 18, 62, MUTED)
        text(string.format("%.0f%% of the frame", busy), 12, x + 70, y + 18, w, WHITE)
    else
        text("GPU times: not given by this backend", 12, x, y + 18, w, MUTED)
    end
    text(string.format("%d draws", self.draws), 12, x, y + 18, w, MUTED, 1)
    return y + 44
end

---The GPU's heaviest passes, each a bar of its share of the GPU's frame; nothing without GPU times.
function Panel:drawPasses(x, y, w)
    if not self.gpuMs then return y end
    text("HEAVIEST GPU PASSES", 11, x, y, w, MUTED)
    y = y + 18
    for i, pass in ipairs(self.passes) do
        bar(fit(pass.label, 12, 110), pass.smoothMs, self.gpuMs, colors.gpu, x, y + (i - 1) * 18, w, 110)
    end
    return y + PASSES * 18 + 6
end

---The process's memory since the panel was shown, scaled to its lowest and highest, a tick at each
---section.
function Panel:drawMemoryGraph(x, y, w)
    Imm.Rect(x, y, w, MEMORY_H, colors.graph)
    local samples, from = self.memory, self.startedAt
    local n = #samples
    -- Samples are at least SAMPLE_S apart, so two of them span the graph from the first frame.
    if n < 2 or not from then return end
    local span = samples[n].at - from
    for _, at in ipairs(self.ticks) do
        local tx = x + w * (at - from) / span
        Imm.Line(tx, y, tx, y + MEMORY_H, colors.tick, 1)
    end
    local low, high = math.huge, 0
    for _, s in ipairs(samples) do low, high = math.min(low, s.mb), math.max(high, s.mb) end
    local range = math.max(1, high - low)
    local function point(s)
        return x + w * (s.at - from) / span, y + MEMORY_H - 3 - (MEMORY_H - 6) * (s.mb - low) / range
    end
    -- At most one segment a pixel and a half across, however long the run.
    local step = math.max(1, math.floor(n / (w / 1.5)))
    local px, py = point(samples[1])
    for i = 1 + step, n + step - 1, step do
        local qx, qy = point(samples[math.min(i, n)])
        Imm.Line(px, py, qx, qy, colors.memory, 1.5)
        px, py = qx, qy
    end
end

---The memory: the process's now and since the panel was shown; the Lua heap, the textures, the
---entities.
function Panel:drawMemory(x, y, w)
    text("MEMORY SINCE SHOWN", 11, x, y, w, MUTED)
    text(string.format("%.0f MB process", self.processMb), 12, x, y, w, WHITE, 1)
    y = y + 20
    self:drawMemoryGraph(x, y, w)
    y = y + MEMORY_H + 6
    local third = w / 3
    local textures = self.textureMb and string.format("textures %.1f GB", self.textureMb / 1024) or "textures ?"
    text(string.format("Lua %.0f MB", self.heapMb), 12, x, y, third, MUTED)
    text(textures, 12, x + third, y, third, MUTED)
    text(string.format("entities %d", self.entities), 12, x + 2 * third, y, third, MUTED)
    return y + 22
end

---The hitches' line: how many in the section or the last minute, and what the worst went to.
function Panel:drawHitches(x, y, w)
    local worst
    for _, h in ipairs(self.hitches) do
        if not worst or h.ms > worst.ms then worst = h end
    end
    local line = string.format("hitches %s %d", self.section or "last minute", #self.hitches)
    if worst then line = line .. " · worst: " .. worst.what end
    text(fit(line, 12, w), 12, x, y, w, worst and RED or MUTED)
end

---Draws the panel in the window's bottom-right corner, over whatever the game drew.
function Panel:draw()
    if not self.active or not self.frameMs then return end
    local size = Window:size()
    local w, h = WIDTH, 392 + (self.gpuMs and PASSES_H or 0)
    local x0, y0 = size.x - w - 14, size.y - h - 14
    Imm.Rect(x0, y0, w, h, colors.bg)
    Imm.Border(1, x0, y0, w, h, colors.border)
    local x, iw = x0 + PAD, w - 2 * PAD
    local y = self:drawFrames(x, y0 + PAD, iw)
    y = self:drawThreads(x, y + GAP, iw)
    y = self:drawPasses(x, y, iw)
    y = self:drawMemory(x, y, iw)
    self:drawHitches(x, y, iw)
end

return Panel.new()
