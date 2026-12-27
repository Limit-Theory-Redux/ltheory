-- The benchmark tour's record and report (`Perf/Tour`). For each leg: its frames (their times, the
-- render thread's and the GPU's, the GPU's by render pass), the hitches the hitch recorder named in
-- it, the memory at its start and end (`Probe.memory`) and the world at its end (`Probe.world`); for
-- a fixed-step run, a checksum of the bodies' state every second of simulated time (`Probe.checksum`).
-- Written as Markdown, with a summary in the log. Given an earlier report, it names the first
-- checksum the two runs differ at.
local GpuPasses     = require("Shared.Tools.GpuPasses")
local HitchRecorder = require("Shared.Tools.HitchRecorder")
local CostCapture   = require("Shared.Tools.CostCapture")
local Probe         = require("States.App.Tests.Perf.Tour.Probe")

-- The hitch recorder's section for the tour's own measuring (`Probe`) in a frame.
local MEASURING = "tour: measuring"
-- Rows of each table of a leg's costs.
local COST_ROWS = 15

-- Hitch causes a leg's line lists.
local TOP_CAUSES = 3
-- GPU passes a leg's line lists.
local TOP_PASSES = 5

---`fn(...)`'s result, its time marked as the tour's measuring in this frame's hitch report.
---@param fn function
---@return any
local function measured(fn, ...)
    local t = Engine:getTime()
    local result = fn(...)
    HitchRecorder:mark(MEASURING, Engine:getTime() - t)
    return result
end

---@class TourReport
---@overload fun(self: TourReport, info: table): TourReport class internal
---@overload fun(info: table): TourReport class external
local Report = Class("TourReport", function(self, info)
    -- The run's settings (seed, step, window...), for the report's heading.
    self.info = info
    ---@type table[] The legs, in order: those run, cut short, failed or skipped
    self.legs = {}
    ---@type table|nil The running leg's record
    self.leg = nil
    -- The record the frame being timed belongs to: the leg that ran it, unless the tour measured the
    -- memory in it (`boundary`: a leg's end and the next one's beginning, a full collection each),
    -- which makes it the tour's frame, not the game's. A leg starts the frame after (`Perf/Tour`).
    -- Hitches in such a frame are left out too.
    self.counting = nil
    self.boundary = false
    self.hitches = {}
    self.sums = {}
    self.rtFrame, self.gpuFrame = nil, nil
end)

---Starts a leg's record, with the memory at its start.
---@param leg table The leg (`Perf/Tour/Flights` describes one)
function Report:beginLeg(leg)
    -- A `neutral` leg leaves the world as it found it (a save and a load, the map opened and shut).
    local record = { name = leg.name, title = leg.title, neutral = leg.neutral == true, status = "ran", notes = {},
        frames = {},
        rt = { n = 0, exec = 0, execMax = 0, present = 0, draws = 0, drawsMax = 0, gpuN = 0, gpu = 0, gpuMax = 0,
            wait = 0, passes = {} } }
    record.startMem = measured(Probe.memory)
    self.legs[#self.legs + 1] = record
    self.leg = record
    self.boundary = true
end

---Adds a line about the running leg (what it found, what it had to make).
---@param text string
function Report:note(text, ...)
    if not self.leg then return end
    local line = string.format(text, ...)
    self.leg.notes[#self.leg.notes + 1] = line
    Log.Info("Tour: %s: %s", self.leg.name, line)
end

---Ends the running leg's record: how it ended (`ran`, `cut short` when it ran out of time, `failed`),
---the seconds it simulated, and the world and the memory at its end.
---@param game table
---@param status string
---@param why string|nil
---@param simS number
function Report:endLeg(game, status, why, simS)
    local record = self.leg
    if not record then return end
    record.status, record.why, record.simS = status, why, simS
    record.world = measured(Probe.world, game)
    record.endMem = measured(Probe.memory)
    self.leg = nil
    self.boundary = true
    Log.Info("Tour: %s %s%s", record.name, status, why and (": " .. why) or "")
end

---Marks the leg just begun as one that couldn't run here, and why.
---@param why string
function Report:skipLeg(why)
    local record = self.leg
    if not record then return end
    record.status, record.why = "skipped", why
    self.leg = nil
    Log.Info("Tour: %s skipped: %s", record.name, why)
end

---The time of the frame that just ended (`ms`, ended at `now`), for the leg that ran it, with the
---render thread's newest times.
---@param ms number
---@param now number Seconds (`Engine:getTime`)
function Report:frameTimed(ms, now)
    local record = self.counting
    -- A cost capture's own frames are slow by its measuring.
    if not record or CostCapture.isolating then return end
    local frames = record.frames
    frames[#frames + 1] = ms
    record.firstAt = record.firstAt or (now - ms / 1000)
    record.lastAt = now
    local rt = record.rt
    rt.wait = rt.wait + tonumber(Renderer:statsMainWaitUs()) / 1000
    local rtFrame = tonumber(Renderer:statsFrameCount())
    if rtFrame ~= self.rtFrame then
        self.rtFrame = rtFrame
        -- The render thread's frame time counts its wait for the main thread's commands too.
        local exec = math.max(0, tonumber(Renderer:statsFrameTimeUs()) - tonumber(Renderer:statsRecvWaitUs())) / 1000
        local draws = tonumber(Renderer:statsDrawCalls())
        rt.n = rt.n + 1
        rt.exec, rt.execMax = rt.exec + exec, math.max(rt.execMax, exec)
        rt.present = rt.present + tonumber(Renderer:statsPresentWaitUs()) / 1000
        rt.draws, rt.drawsMax = rt.draws + draws, math.max(rt.drawsMax, draws)
    end
    -- GPU times come a few frames late, each frame's once.
    local gpuFrame = tonumber(Renderer:statsGpuFrames())
    if gpuFrame ~= self.gpuFrame and Renderer:statsGpuAvailable() then
        self.gpuFrame = gpuFrame
        local gpu = tonumber(Renderer:statsGpuTotalUs()) / 1000
        rt.gpuN, rt.gpu, rt.gpuMax = rt.gpuN + 1, rt.gpu + gpu, math.max(rt.gpuMax, gpu)
        for _, pass in ipairs(GpuPasses.read()) do
            rt.passes[pass.label] = (rt.passes[pass.label] or 0) + pass.ms
        end
    end
end

---Keeps the running leg's cost capture (`CostCapture`).
---@param result table
function Report:costs(result)
    if self.leg then self.leg.costs = result end
end

---Notes which leg the frame that just ran belongs to; its time is known at the next frame's start.
function Report:frameDone()
    self.counting = not self.boundary and self.leg or nil
    self.boundary = false
end

---A hitch the hitch recorder reported (`HitchRecorder:listen`), unless the tour measured in its frame.
---@param p table
function Report:hitch(p)
    for _, e in ipairs(p.entries or {}) do
        if e.isSection and e.key == MEASURING then return end
    end
    self.hitches[#self.hitches + 1] = { at = p.at, ms = p.ms, median = p.median, what = HitchRecorder.causeOf(p),
        cause = p.cause, causeMs = p.causeMs, section = p.section, sectionMs = p.sectionMs }
end

---Takes the bodies' checksum at simulation step `step`.
---@param step integer
---@param simS number
function Report:sample(step, simS)
    local sum, bodies = Probe.checksum()
    self.sums[#self.sums + 1] = { step = step, simS = simS, leg = self.leg and self.leg.name or "-", bodies = bodies,
        sum = bit.tohex(sum) }
end

---@param sorted number[]
---@param share number
---@return number
local function percentile(sorted, share)
    if #sorted == 0 then return 0 end
    return sorted[math.max(1, math.ceil(#sorted * share))]
end

---A leg's frame statistics: count, seconds, median, 95th and 99th percentiles, worst (ms).
---@param frames number[]
---@return table
local function frameStats(frames)
    local sorted, total = {}, 0
    for i, ms in ipairs(frames) do
        sorted[i] = ms
        total = total + ms
    end
    table.sort(sorted)
    return { n = #sorted, seconds = total / 1000, median = percentile(sorted, 0.5), p95 = percentile(sorted, 0.95),
        p99 = percentile(sorted, 0.99), worst = sorted[#sorted] or 0 }
end
Report.frameStats = frameStats

---Gives each hitch to the leg whose frames it happened in (`firstAt`..`lastAt`).
function Report:assignHitches()
    for _, record in ipairs(self.legs) do record.hitches = {} end
    for _, h in ipairs(self.hitches) do
        for _, record in ipairs(self.legs) do
            if record.firstAt and h.at >= record.firstAt - 1e-3 and h.at < record.lastAt then
                record.hitches[#record.hitches + 1] = h
                break
            end
        end
    end
end

---A leg's hitch causes, the most frequent first: "name (count, worst ms)".
---@param hitches table[]
---@return string
local function causes(hitches)
    local byName, names = {}, {}
    for _, h in ipairs(hitches) do
        local name = h.what
        local c = byName[name]
        if not c then
            c = { name = name, count = 0, worst = 0 }
            byName[name] = c
            names[#names + 1] = c
        end
        c.count, c.worst = c.count + 1, math.max(c.worst, h.ms)
    end
    table.sort(names, function(a, b) return a.count > b.count or (a.count == b.count and a.worst > b.worst) end)
    local parts = {}
    for i = 1, math.min(TOP_CAUSES, #names) do
        parts[i] = string.format("%s (%d, worst %.0f ms)", names[i].name, names[i].count, names[i].worst)
    end
    return table.concat(parts, "; ")
end

---A leg's heaviest GPU passes, the heaviest first: "label ms (share of the GPU's frame)", a frame's
---average over the frames the GPU measured.
---@param rt table The leg's render figures
---@return string
local function heaviestPasses(rt)
    local list = {}
    for label, ms in pairs(rt.passes) do list[#list + 1] = { label = label, ms = ms / rt.gpuN } end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    local frame, parts = rt.gpu / rt.gpuN, {}
    for i = 1, math.min(TOP_PASSES, #list) do
        local pass = list[i]
        parts[i] = string.format("%s %.1f (%.0f%%)", pass.label, pass.ms, 100 * pass.ms / math.max(frame, 1e-6))
    end
    return table.concat(parts, ", ")
end

---@param v number|nil
---@return string
local function mb(v)
    return v and string.format("%.0f", v) or "n/a"
end

---"a → b" for a memory figure at a leg's start and end, with the change.
---@param a number|nil
---@param b number|nil
---@param unit string
---@return string
local function change(a, b, unit)
    if not a or not b then return "n/a" end
    return string.format("%s → %s%s (%+.0f)", mb(a), mb(b), unit, b - a)
end

---A leg's lines in the report's Legs section.
---@param record table
---@param out string[]
local function legLines(record, out)
    out[#out + 1] = string.format("### %s (%s): %s", record.title, record.name, record.status)
    out[#out + 1] = ""
    if record.why then out[#out + 1] = "- " .. record.why end
    for _, note in ipairs(record.notes) do out[#out + 1] = "- " .. note end
    if record.status == "skipped" then
        out[#out + 1] = ""
        return
    end
    local f, rt = frameStats(record.frames), record.rt
    out[#out + 1] = string.format("- Frames: %d in %.1f s (%.0f a second): median %.1f ms, 95%% %.1f, 99%% %.1f,"
        .. " worst %.1f",
        f.n, f.seconds, f.n / math.max(f.seconds, 1e-6), f.median, f.p95, f.p99, f.worst)
    if rt.n > 0 then
        out[#out + 1] = string.format("- Render thread: executing %.1f ms a frame (worst %.1f), presenting %.1f;"
            .. " %.0f draw calls a frame (most %d); the main thread waited %.1f ms a frame for it", rt.exec / rt.n,
            rt.execMax, rt.present / rt.n, rt.draws / rt.n, rt.drawsMax, rt.wait / math.max(1, f.n))
    end
    if rt.gpuN > 0 then
        out[#out + 1] = string.format("- GPU: %.1f ms a frame (worst %.1f)", rt.gpu / rt.gpuN, rt.gpuMax)
        if next(rt.passes) then
            out[#out + 1] = "- Heaviest GPU passes, ms a frame (share of the GPU's frame): " .. heaviestPasses(rt)
        end
    end
    out[#out + 1] = string.format("- Hitches: %d%s", #record.hitches,
        #record.hitches > 0 and (": " .. causes(record.hitches)) or "")
    local a, b = record.startMem, record.endMem
    if a and b then
        out[#out + 1] = string.format("- Memory: process %s, Lua heap %s, entities %d → %d, textures %d → %d (%s),"
            .. " meshes %d → %d", change(a.processMb, b.processMb, " MB"), change(a.heapMb, b.heapMb, " MB"),
            a.entities, b.entities, a.textures, b.textures, change(a.textureMb, b.textureMb, " MB"), a.meshes, b.meshes)
    end
    local w = record.world
    if w then
        out[#out + 1] = string.format("- World at its end: system %s, %d ships (%d virtual), %d stations, %d wrecks,"
            .. " %d debris fields (%d pieces), %d asteroids as bodies", tostring(w.system), w.ships, w.virtual,
            w.stations, w.wrecks, w.debrisFields, w.debrisPieces, w.rocks)
    end
    if record.costs then
        out[#out + 1] = ""
        out[#out + 1] = "What a frame costs partway through it:"
        out[#out + 1] = ""
        for _, line in ipairs(CostCapture.lines(record.costs, COST_ROWS)) do out[#out + 1] = line end
    end
    out[#out + 1] = ""
end

---The summary table's row of a leg.
---@param record table
---@return string
local function summaryRow(record)
    if record.status == "skipped" then
        return string.format("| %s | skipped | | | | | | | | |", record.title)
    end
    local f = frameStats(record.frames)
    local a, b = record.startMem or {}, record.endMem or {}
    return string.format("| %s | %s | %d | %.1f | %.1f | %.1f | %.1f | %.1f | %d | %s → %s | %s → %s |",
        record.title, record.status, f.n, f.seconds, f.median, f.p95, f.p99, f.worst, #record.hitches, mb(a.processMb),
        mb(b.processMb), mb(a.heapMb), mb(b.heapMb))
end

---The checksums of an earlier report, by step.
---@param path string
---@return table<integer, table>|nil
local function readSums(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local sums = {}
    for line in file:lines() do
        local step, simS, leg, bodies, sum = line:match("^| (%d+) | ([%d%.]+) | (%S+) | (%d+) | (%x+) |")
        if step then
            sums[tonumber(step)] = { simS = tonumber(simS), leg = leg, bodies = tonumber(bodies), sum = sum }
        end
    end
    file:close()
    return sums
end

---The line comparing this run's checksums with an earlier report's.
---@param path string
---@return string
function Report:compareWith(path)
    local theirs = readSums(path)
    if not theirs then return "Could not read " .. path .. " to compare with." end
    local shared = 0
    for _, mine in ipairs(self.sums) do
        local other = theirs[mine.step]
        if other then
            shared = shared + 1
            if other.sum ~= mine.sum or other.bodies ~= mine.bodies then
                return string.format("Compared with %s: the runs differ first at step %d (%.0f s simulated, leg %s):"
                    .. " %d bodies, checksum %s here; %d, %s there.", path, mine.step, mine.simS, mine.leg, mine.bodies,
                    mine.sum, other.bodies, other.sum)
            end
        end
    end
    return string.format("Compared with %s: the same at all %d checksums both runs took.", path, shared)
end

---The report's summary: the table of legs, the whole tour's frames and memory, the save and load's.
---@param out string[]
function Report:summaryLines(out)
    out[#out + 1] = "| Leg | Status | Frames | Seconds | Median ms | 95% | 99% | Worst | Hitches | Process MB"
        .. " | Lua heap MB |"
    out[#out + 1] = "|---|---|---|---|---|---|---|---|---|---|---|"
    local all, first, last, saveLoad = {}, nil, nil, nil
    for _, record in ipairs(self.legs) do
        out[#out + 1] = summaryRow(record)
        for _, ms in ipairs(record.frames) do all[#all + 1] = ms end
        if record.startMem then
            first = first or record.startMem
            last = record.endMem or last
        end
        if record.name == "saveload" and record.status == "ran" then saveLoad = record end
    end
    out[#out + 1] = ""
    local f = frameStats(all)
    out[#out + 1] = string.format("Whole tour: %d frames in %.0f s: median %.1f ms, 95%% %.1f, 99%% %.1f, worst %.1f;"
        .. " %d hitches.", f.n, f.seconds, f.median, f.p95, f.p99, f.worst, #self.hitches)
    if first and last then
        out[#out + 1] = ""
        out[#out + 1] = string.format("Memory over the tour: process %s (peak %s MB), Lua heap %s, entities %d → %d,"
            .. " textures %d → %d (%s).", change(first.processMb, last.processMb, " MB"), mb(last.peakMb),
            change(first.heapMb, last.heapMb, " MB"), first.entities, last.entities, first.textures, last.textures,
            change(first.textureMb, last.textureMb, " MB"))
    end
    if saveLoad then
        local a, b = saveLoad.startMem, saveLoad.endMem
        out[#out + 1] = ""
        out[#out + 1] = string.format("Before the save and after the load: process %s, Lua heap %s, entities %d → %d,"
            .. " textures %d → %d.", change(a.processMb, b.processMb, " MB"), change(a.heapMb, b.heapMb, " MB"),
            a.entities, b.entities, a.textures, b.textures)
    end
end

---Writes the report to `path` (Markdown) and its summary to the log; compares the checksums with an
---earlier report's when `comparePath` is given.
---@param path string
---@param comparePath string|nil
---@return boolean written
function Report:write(path, comparePath)
    self:assignHitches()
    local out = { "# " .. (self.info.title or "Benchmark tour"), "", self.info.heading, "", "## Summary", "" }
    local summaryFrom = #out + 1
    self:summaryLines(out)
    local summaryTo = #out
    local compared = comparePath and self:compareWith(comparePath) or nil
    if compared then
        out[#out + 1] = ""
        out[#out + 1] = compared
    end
    out[#out + 1] = ""
    out[#out + 1] = "## Legs"
    out[#out + 1] = ""
    for _, record in ipairs(self.legs) do legLines(record, out) end
    out[#out + 1] = "## Hitches"
    out[#out + 1] = ""
    out[#out + 1] = "| Seconds in | ms | Median ms | Cause | Costliest subscriber | ms | Costliest section | ms |"
    out[#out + 1] = "|---|---|---|---|---|---|---|---|"
    local origin = self.legs[1] and self.legs[1].firstAt or 0
    for _, h in ipairs(self.hitches) do
        out[#out + 1] = string.format("| %.1f | %.1f | %s | %s | %s | %.1f | %s | %s |", h.at - origin, h.ms,
            h.median and string.format("%.1f", h.median) or "-", h.what, h.cause or "-", h.causeMs or 0,
            h.section or "-", h.section and string.format("%.1f", h.sectionMs) or "-")
    end
    -- Only a fixed-step run takes checksums (`Perf/Tour`).
    if #self.sums > 0 then
        out[#out + 1] = ""
        out[#out + 1] = "## Checksums"
        out[#out + 1] = ""
        out[#out + 1] = "| Step | Simulated s | Leg | Bodies | Checksum |"
        out[#out + 1] = "|---|---|---|---|---|"
        for _, s in ipairs(self.sums) do
            out[#out + 1] = string.format("| %d | %.0f | %s | %d | %s |", s.step, s.simS, s.leg, s.bodies, s.sum)
        end
    end
    local text = table.concat(out, "\n") .. "\n"
    local file = io.open(path, "w")
    if file then
        file:write(text)
        file:close()
    end
    for i = summaryFrom, summaryTo do
        if out[i] ~= "" then Log.Info("Tour: %s", out[i]) end
    end
    if compared then Log.Info("Tour: %s", compared) end
    Log.Info("Tour: report %s %s", file and "written to" or "could not be written to", path)
    return file ~= nil
end

return Report
