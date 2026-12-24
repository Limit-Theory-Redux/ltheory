-- What a frame costs, part by part: a capture of the view on screen that lists every event subscriber's
-- time on the main thread, every render pass's on the GPU and every material's within them, the
-- costliest first. The other tools show that a scene is slow (`Perf/Tour`, `PerfPanel`) or what made a
-- single frame long (`HitchRecorder`); this shows what its ordinary frames go to.
--
-- A capture runs over some frames in three stages:
--   1. ordinary frames: the frame's time, each subscriber's and section's (`SubscriberProfile`), the
--      render thread's and the GPU's as a whole. Everything runs as it does in play.
--   2. each GPU pass by itself (`Renderer:gpuCapture(1)`): in an ordinary frame the passes overlap, so
--      their times can't be compared; here the GPU finishes one before it starts the next.
--   3. the same with each pass split by material (`Renderer:gpuCapture(2)`): near what each costs, not
--      exactly, as a tile-based GPU no longer skips what a later material covers.
-- The simulation is held through 2 and 3, so they measure the same view; their frames are slow and are
-- no measure of the scene (`isolating`).
--
-- To take one: Ctrl+F10, in any app; LTHEORY_COSTS_AT=<s,s,...> that many seconds after the start;
-- or `CostCapture:start(fn)` from code (the benchmark tour takes one at each stop). The report goes to
-- the log and, as JSON, to costs/ in the game's files folder, or to LTHEORY_COSTS_FILE. Two of them, or
-- two tours' digests, compare with tools/costs/compare.py.
local SubscriberName = require("Shared.Tools.SubscriberName")
local JsonText       = require("Shared.Tools.JsonText")
local ffi            = require("ffi")

-- Frames each stage measures, and the seconds it may take (a very slow scene is measured on fewer).
local FRAMES, FRAMES_S = 60, 4
local GPU_FRAMES, GPU_S = 8, 6
-- Frames after the last stage that still wait for its slow ones (the frames in flight).
local SETTLE_FRAMES = 5
-- The fewest measured frames a stage ends with, whatever its time.
local LEAST_FRAMES = 3
-- A stage that measures nothing for this long (s) is given up: no GPU timing on this machine.
local GIVE_UP_S = 15
-- Rows of each table the log shows; the JSON has them all.
local TOP = 15
-- Sections that hold time no subscriber does, by how their names begin. The others are parts of a
-- subscriber's time (or of the scheduler's), listed apart and not added up.
local OWN_TIME = { "scheduler: ", "event loop: " }

---@class CostCapture
---@overload fun(self: CostCapture): CostCapture class internal
---@overload fun(): CostCapture class external
local CostCapture = Class("CostCapture", function(self)
    -- "frames", "passes", "materials" or "settling" while a capture runs.
    self.stage = nil
    -- Subscribers and sections are timed (`SubscriberProfile`).
    self.timing = false
    -- The GPU's passes are timed by themselves: the frames are the capture's, not the scene's.
    self.isolating = false
    self.at = {}
    for s in (os.getenv("LTHEORY_COSTS_AT") or ""):gmatch("[%d%.]+") do self.at[#self.at + 1] = tonumber(s) end
end)

---Begins a capture; `done(result)` is called when it ends. False when one is running.
---@param done fun(result: table)|nil
---@return boolean started
function CostCapture:start(done)
    if self.stage then return false end
    self.done = done
    self.result = nil
    -- Seconds by tunnel id (a subscriber) or name (a section): the running frame's, all frames', the most in one.
    self.now, self.sum, self.most, self.kb = {}, {}, {}, {}
    self.frames, self.gpu, self.gpuFrame = {}, {}, nil
    self.wait, self.exec, self.present, self.rtFrame, self.rtN = 0, 0, 0, nil, 0
    self:enter("frames")
    self.timing = true
    self.lastAt = nil
    return true
end

---@param stage string|nil
function CostCapture:enter(stage)
    self.stage, self.stageAt = stage, Engine:getTime()
end

---Adds a subscriber's call (`SubscriberProfile`): its seconds, and the KB it allocated.
---@param tunnelId integer
---@param seconds number
---@param kb number
function CostCapture:call(tunnelId, seconds, kb)
    self.now[tunnelId] = (self.now[tunnelId] or 0) + seconds
    self.kb[tunnelId] = (self.kb[tunnelId] or 0) + kb
end

---Adds a named section's seconds (`SubscriberProfile`).
---@param name string
---@param seconds number
function CostCapture:mark(name, seconds)
    self.now[name] = (self.now[name] or 0) + seconds
end

---An ordinary frame ended: adds its figures to the totals.
---@param ms number
function CostCapture:addFrame(ms)
    self.frames[#self.frames + 1] = ms
    for key, seconds in pairs(self.now) do
        self.sum[key] = (self.sum[key] or 0) + seconds
        self.most[key] = math.max(self.most[key] or 0, seconds)
        self.now[key] = nil
    end
    self.wait = self.wait + tonumber(Renderer:statsMainWaitUs()) / 1000
    local rtFrame = tonumber(Renderer:statsFrameCount())
    if rtFrame ~= self.rtFrame then
        self.rtFrame, self.rtN = rtFrame, self.rtN + 1
        -- The render thread's frame time counts its wait for the main thread's commands too.
        self.exec = self.exec
            + math.max(0, tonumber(Renderer:statsFrameTimeUs()) - tonumber(Renderer:statsRecvWaitUs())) / 1000
        self.present = self.present + tonumber(Renderer:statsPresentWaitUs()) / 1000
    end
    local gpuFrame = tonumber(Renderer:statsGpuFrames())
    if gpuFrame ~= self.gpuFrame and Renderer:statsGpuAvailable() then
        self.gpuFrame = gpuFrame
        self.gpu[#self.gpu + 1] = tonumber(Renderer:statsGpuTotalUs()) / 1000
    end
end

---@param list number[]
---@return number
local function median(list)
    local sorted = {}
    for i, v in ipairs(list) do sorted[i] = v end
    table.sort(sorted)
    return sorted[math.ceil(#sorted / 2)] or 0
end

---@param name string
---@return boolean
local function ownTime(name)
    for _, prefix in ipairs(OWN_TIME) do
        if name:sub(1, #prefix) == prefix then return true end
    end
    return false
end

local function byMs(a, b)
    if a.ms ~= b.ms then return a.ms > b.ms end
    return a.name < b.name
end

---The main thread's rows (they add up to the mean frame) and the parts sections mark within them.
---@return table[] rows
---@return table[] parts
---@return number meanMs
function CostCapture:mainThread()
    local n = math.max(1, #self.frames)
    local rows, parts, named, total = {}, {}, 0, 0
    for _, ms in ipairs(self.frames) do total = total + ms end
    for key, seconds in pairs(self.sum) do
        local isSection = rawtype(key) == "string"
        local row = { name = isSection and key or SubscriberName(key), ms = seconds * 1000 / n,
            most = self.most[key] * 1000, kb = self.kb[key] and self.kb[key] / n or nil }
        if isSection and not ownTime(key) then
            parts[#parts + 1] = row
        else
            rows[#rows + 1] = row
            named = named + row.ms
        end
    end
    local wait = self.wait / n
    rows[#rows + 1] = { name = "waiting for the render thread", ms = wait }
    rows[#rows + 1] = { name = "the rest (window events, input, the engine)",
        ms = math.max(0, total / n - named - wait) }
    table.sort(rows, byMs)
    table.sort(parts, byMs)
    return rows, parts, total / n
end

---The GPU capture's rows, the costliest first.
---@return table[] rows
---@return number totalMs
local function gpuRows()
    local rows, total = {}, 0
    for us, passes, name in ffi.string(Renderer:gpuCaptureReport()):gmatch("([%d%.]+)\t([%d%.]+)\t([^\n]+)") do
        local row = { name = name, ms = tonumber(us) / 1000, passes = tonumber(passes) }
        rows[#rows + 1] = row
        total = total + row.ms
    end
    return rows, total
end

---The textures the renderer holds, by kind, the largest first.
---@return table[] rows
---@return number totalMb
local function textureRows()
    local rows, total = {}, 0
    for bytes, count, kind in ffi.string(Renderer:gpuCaptureTextures()):gmatch("(%d+)\t(%d+)\t([^\n]+)") do
        local row = { name = kind, mb = tonumber(bytes) / 2 ^ 20, count = tonumber(count) }
        rows[#rows + 1] = row
        total = total + row.mb
    end
    return rows, total
end

---Whether the running GPU stage has measured enough, or can't.
---@param now number
---@return boolean over
function CostCapture:gpuStageOver(now)
    local frames, seconds = tonumber(Renderer:gpuCaptureFrames()), now - self.stageAt
    return frames >= GPU_FRAMES or (frames >= LEAST_FRAMES and seconds > GPU_S) or seconds > GIVE_UP_S
end

---Turns to the next stage of the running capture, or ends it.
---@param now number
function CostCapture:advance(now)
    if self.stage == "frames" then
        self.timing = false
        local rows, parts, mean = self:mainThread()
        self.result = { frames = #self.frames, frameMs = median(self.frames), meanMs = mean, gpuMs = median(self.gpu),
            renderThreadMs = self.exec / math.max(1, self.rtN), presentMs = self.present / math.max(1, self.rtN),
            main = rows, parts = parts, passes = {}, materials = {}, passesMs = 0, materialsMs = 0,
            textures = {}, texturesMb = 0 }
        if not Renderer:statsGpuAvailable() then return self:finish() end
        GameState:HoldSim("cost capture")
        self.isolating = true
        Renderer:gpuCapture(1)
        self:enter("passes")
    elseif self.stage == "passes" then
        self.result.passes, self.result.passesMs = gpuRows()
        Renderer:gpuCapture(2)
        self:enter("materials")
    else
        self.result.materials, self.result.materialsMs = gpuRows()
        self.result.textures, self.result.texturesMb = textureRows()
        Renderer:gpuCapture(0)
        GameState:ReleaseSim("cost capture")
        self:enter("settling")
        self.settle = SETTLE_FRAMES
    end
end

function CostCapture:finish()
    self:enter(nil)
    local done, result = self.done, self.result
    self.done, self.result = nil, nil
    if done then done(result) else self:save(result) end
end

---Counts a frame; the application calls it as each frame starts.
function CostCapture:tick()
    local now = Engine:getTime()
    if not self.stage then
        if self.at[1] and now >= self.at[1] then
            table.remove(self.at, 1)
            self:start()
        end
        return
    end
    if self.stage == "settling" then
        self.settle = self.settle - 1
        if self.settle > 0 then return end
        self.isolating = false
        return self:finish()
    end
    if self.stage ~= "frames" then
        if self:gpuStageOver(now) then self:advance(now) end
        return
    end
    -- The frame `start` was called in is timed from its middle: the first whole one is the next.
    if self.lastAt then
        self:addFrame((now - self.lastAt) * 1000)
        local seconds = now - self.stageAt
        if #self.frames >= FRAMES or (#self.frames >= LEAST_FRAMES and seconds > FRAMES_S) then
            return self:advance(now)
        end
    else
        self.now = {}
    end
    self.lastAt = now
end

---What bounds the frame: the GPU, the main thread or the render thread.
---@param r table
---@return string
local function boundBy(r)
    local main = r.meanMs
    for _, row in ipairs(r.main) do
        if row.name == "waiting for the render thread" then main = main - row.ms end
    end
    if r.gpuMs >= main and r.gpuMs >= r.renderThreadMs then return "the GPU" end
    return main >= r.renderThreadMs and "the main thread" or "the render thread"
end

---A result as lines of text (Markdown): what the frame took and the costliest rows of each table.
---@param r table
---@param top integer|nil Rows a table shows (all of them without)
---@return string[]
function CostCapture.lines(r, top)
    local out = {}
    local function add(text, ...) out[#out + 1] = select("#", ...) > 0 and string.format(text, ...) or text end
    local function rows(title, list, columns, cells, amount)
        amount = amount or "ms"
        if #list == 0 then return end
        add("")
        add("%s", title)
        add("")
        add("%s", columns)
        add("%s", (columns:gsub("[^|]+", "---")))
        local rest, restN = 0, 0
        for i, row in ipairs(list) do
            if top and i > top then rest, restN = rest + row[amount], restN + 1 else add("%s", cells(row)) end
        end
        if restN > 0 then
            local _, bars = columns:gsub("|", "")
            add("| %.2f | %d more |%s", rest, restN, (" |"):rep(bars - 3))
        end
    end
    add("Frame %.1f ms (median of %d), GPU %.1f, render thread %.1f; bound by %s.", r.frameMs, r.frames, r.gpuMs,
        r.renderThreadMs, boundBy(r))
    rows(string.format("Main thread, ms a frame (%.1f in all):", r.meanMs), r.main,
        "| ms | what | at most | KB allocated |", function(row)
            return string.format("| %.2f | %s | %s | %s |", row.ms, row.name,
                row.most and string.format("%.1f", row.most) or "", row.kb and string.format("%.0f", row.kb) or "")
        end)
    rows("Marked parts of it:", r.parts, "| ms | part | at most |",
        function(row) return string.format("| %.2f | %s | %.1f |", row.ms, row.name, row.most) end)
    local function gpu(row) return string.format("| %.2f | %s | %.0f |", row.ms, row.name, row.passes) end
    rows(string.format("GPU, each pass by itself (%.1f ms in all; %.1f in an ordinary frame, where they overlap):",
        r.passesMs, r.gpuMs), r.passes, "| ms | pass | times |", gpu)
    rows(string.format("GPU by material (%.1f ms in all, split passes cost more):", r.materialsMs), r.materials,
        "| ms | pass: material | times |", gpu)
    rows(string.format("Textures held (%.0f MB in all):", r.texturesMb), r.textures, "| MB | kind | count |",
        function(row) return string.format("| %.1f | %s | %d |", row.mb, row.name, row.count) end, "mb")
    return out
end

---A result for JSON (`JsonText`).
---@param r table
---@return table
function CostCapture.json(r)
    local obj = JsonText.object
    local function round(v) return v and math.floor(v * 1000 + 0.5) / 1000 end
    local function list(rows)
        local out = {}
        for i, row in ipairs(rows) do
            out[i] = obj("name", row.name, "ms", round(row.ms), "most", round(row.most), "kb", round(row.kb),
                "passes", row.passes, "mb", round(row.mb), "count", row.count)
        end
        return out
    end
    return obj("frame_ms", round(r.frameMs), "mean_ms", round(r.meanMs), "frames", r.frames, "gpu_ms", round(r.gpuMs),
        "render_thread_ms", round(r.renderThreadMs), "present_ms", round(r.presentMs), "bound_by", boundBy(r),
        "textures_mb", round(r.texturesMb), "main", list(r.main), "parts", list(r.parts),
        "passes", list(r.passes), "materials", list(r.materials),
        "textures", list(r.textures))
end

---Writes a result to the log and to its JSON file.
---@param r table
function CostCapture:save(r)
    for _, line in ipairs(CostCapture.lines(r, TOP)) do
        if line ~= "" then Log.Info("CostCapture: %s", line) end
    end
    local path = os.getenv("LTHEORY_COSTS_FILE")
    if not path or path == "" then
        local dir = Config.paths.files .. "costs/"
        Directory.Create(dir)
        path = dir .. "costs-" .. os.date("%Y%m%d-%H%M%S") .. ".json"
    end
    local file = io.open(path, "w")
    if file then
        file:write(JsonText.encode(CostCapture.json(r)))
        file:close()
    end
    Log.Info("CostCapture: %s %s", file and "written to" or "could not be written to", path)
end

return CostCapture()
