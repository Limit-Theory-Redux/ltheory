-- The benchmark tour's digest: the run condensed into JSON (`LTHEORY_TOUR_DIGEST`), for comparing runs
-- and for tools to read. It has the same fields in every run, legs by name and figures rounded, so
-- two digests line up field by field; `run.setup` says what has to match for them to be compared.
--
-- For each leg: its frames against a 60 fps budget (the seconds lost over it), what bounds them (the
-- main thread, the render thread or the GPU), its heaviest GPU passes, its slow stretches (when, how
-- long, what caused them), its hitches by cause, its memory and the world at its start and end, and
-- what a `neutral` leg left behind. For the run: the worst hitches, the hitch causes over every leg,
-- the memory over the tour, and `findings`, the problems ranked by how much they cost
-- (`Perf/Tour/Findings`).
local JsonText = require("Shared.Tools.JsonText")
local CostCapture = require("Shared.Tools.CostCapture")
local Findings = require("States.App.Tests.Perf.Tour.Findings")
local Report   = require("States.App.Tests.Perf.Tour.Report")

local obj = JsonText.object

local Digest = {}

Digest.SCHEMA = "ltr-benchmark-digest"
Digest.VERSION = 1
-- The frame time a frame is judged against (60 fps): the time over it is lost.
Digest.BUDGET_MS = 1000 / 60
-- A frame this long (30 fps), or twice its leg's median, is slow; slow frames make up a stretch.
local SLOW_MS = 1000 / 30
-- Slow frames closer together than this belong to one stretch.
local MERGE_S = 0.5
-- Stretches a leg lists (the costliest), causes a stretch or a leg names, passes, worst hitches.
local TOP_STRETCHES, TOP_CAUSES, TOP_PASSES, TOP_HITCHES = 5, 5, 5, 10

---@param v number|nil
---@param digits integer|nil
---@return number|nil
local function round(v, digits)
    if not v then return nil end
    local m = 10 ^ (digits or 1)
    return math.floor(v * m + 0.5) / m
end

---Seconds lost over the budget in `frames` (ms), from index `from` to `to`.
---@param frames number[]
---@param from integer|nil
---@param to integer|nil
---@return number
local function lostS(frames, from, to)
    local lost = 0
    for i = from or 1, to or #frames do lost = lost + math.max(0, frames[i] - Digest.BUDGET_MS) end
    return lost / 1000
end

---The hitches' causes, the costliest first: name, count, worst and total ms, and the legs they were in.
---@param hitches table[]
---@param top integer
---@return table[]
local function causesOf(hitches, top)
    local byName, list = {}, {}
    for _, h in ipairs(hitches) do
        local c = byName[h.what]
        if not c then
            c = { name = h.what, count = 0, worst = 0, total = 0, legs = {}, inLeg = {} }
            byName[h.what], list[#list + 1] = c, c
        end
        c.count, c.worst, c.total = c.count + 1, math.max(c.worst, h.ms), c.total + h.ms
        if h.leg and not c.inLeg[h.leg] then c.inLeg[h.leg], c.legs[#c.legs + 1] = true, h.leg end
    end
    table.sort(list, function(a, b) return a.total > b.total end)
    local out = {}
    for i = 1, math.min(top, #list) do
        local c = list[i]
        out[i] = obj("cause", c.name, "count", c.count, "worstMs", round(c.worst), "totalMs", round(c.total, 0),
            "legs", c.legs)
    end
    return out
end

---A leg's slow stretches, the costliest `TOP_STRETCHES` in time order: frames over `SLOW_MS` or
---twice the median, with the frames between them when they are closer than `MERGE_S`.
---@param record table
---@param median number
---@param origin number The run's first frame (s, `Engine:getTime`)
---@return table[]
local function slowStretches(record, median, origin)
    local frames, slowMs = record.frames, math.max(SLOW_MS, 2 * median)
    local list, t, open = {}, 0, nil
    for i, ms in ipairs(frames) do
        if ms > slowMs then
            if open and t - open.lastEnd <= MERGE_S * 1000 then
                open.to, open.lastEnd, open.slow = i, t + ms, open.slow + 1
            else
                open = { from = i, to = i, at = t, lastEnd = t + ms, slow = 1 }
                list[#list + 1] = open
            end
        end
        t = t + ms
    end
    for _, s in ipairs(list) do
        s.lost, s.worst = lostS(frames, s.from, s.to), 0
        for i = s.from, s.to do s.worst = math.max(s.worst, frames[i]) end
    end
    table.sort(list, function(a, b) return a.lost > b.lost end)
    for i = #list, TOP_STRETCHES + 1, -1 do list[i] = nil end
    table.sort(list, function(a, b) return a.at < b.at end)
    local out = {}
    for i, s in ipairs(list) do
        local from, to = record.firstAt + s.at / 1000, record.firstAt + s.lastEnd / 1000
        local inside = {}
        for _, h in ipairs(record.hitches) do
            if h.at >= from - 1e-3 and h.at < to then inside[#inside + 1] = h end
        end
        local causes = {}
        for j, c in ipairs(causesOf(inside, 3)) do causes[j] = string.format("%s (%d)", c.cause, c.count) end
        out[i] = obj("atS", round(s.at / 1000), "runAtS", round(from - origin), "seconds", round(to - from, 2),
            "frames", s.to - s.from + 1, "slowFrames", s.slow, "worstMs", round(s.worst), "lostS", round(s.lost, 2),
            "causes", causes)
    end
    return out
end

---A leg's heaviest GPU passes: label, ms a frame, share of the GPU's frame.
---@param rt table
---@return table[]
local function passesOf(rt)
    if rt.gpuN == 0 then return {} end
    local list, frame = {}, math.max(rt.gpu / rt.gpuN, 1e-6)
    for label, ms in pairs(rt.passes) do list[#list + 1] = { label = label, ms = ms / rt.gpuN } end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    local out = {}
    for i = 1, math.min(TOP_PASSES, #list) do
        out[i] = obj("pass", list[i].label, "ms", round(list[i].ms, 2), "share", round(list[i].ms / frame, 2))
    end
    return out
end

---What a leg's frames waited on, ms a frame: the main thread's own work (its frame less its wait for
---the render thread), the render thread's and the GPU's, and which of them is the most (`bound`).
---@param record table
---@param f table The leg's frame statistics
---@return table
local function threadsOf(record, f)
    local rt = record.rt
    if f.n == 0 then return obj("mainMs", nil, "mainWaitMs", nil, "renderMs", nil, "gpuMs", nil, "bound", nil) end
    local wait = rt.wait / f.n
    local main = math.max(0, f.seconds * 1000 / f.n - wait)
    local render = rt.n > 0 and rt.exec / rt.n or nil
    local gpu = rt.gpuN > 0 and rt.gpu / rt.gpuN or nil
    local bound, most = "main", main
    if render and render > most then bound, most = "render", render end
    if gpu and gpu > most then bound = "gpu" end
    return obj("mainMs", round(main, 2), "mainWaitMs", round(wait, 2), "renderMs", round(render, 2),
        "renderWorstMs", round(rt.execMax), "presentMs", rt.n > 0 and round(rt.present / rt.n, 2) or nil,
        "gpuMs", round(gpu, 2), "gpuWorstMs", rt.gpuN > 0 and round(rt.gpuMax) or nil,
        "drawCalls", rt.n > 0 and round(rt.draws / rt.n, 0) or nil, "drawCallsMost", rt.n > 0 and rt.drawsMax or nil,
        "bound", bound)
end

local MEMORY_FIELDS = { { "processMb", 0 }, { "heapMb", 1 }, { "entities" }, { "textures" }, { "textureMb", 0 },
    { "meshes" }, { "pipelines" }, { "bindGroups" } }

---A memory probe's figures (`Probe.memory`) as an object, rounded: those of `a`, or with `b` the
---change from `a` to `b`. Nil without a probe.
---@param a table|nil
---@param b table|nil
---@return table|nil
local function memoryFigures(a, b)
    local args = {}
    for _, field in ipairs(MEMORY_FIELDS) do
        local key = field[1]
        local v = a[key]
        if b then v = (a[key] and b[key]) and b[key] - a[key] or nil end
        args[#args + 1], args[#args + 2] = key, round(v, field[2] or 0)
    end
    return obj(unpack(args))
end

---@param probe table|nil
---@return table|nil
local function memoryOf(probe)
    return probe and memoryFigures(probe) or nil
end

---@param a table|nil
---@param b table|nil
---@return table|nil
local function memoryChange(a, b)
    return a and b and memoryFigures(a, b) or nil
end

---A leg as the digest has it. A skipped leg has the same fields, null.
---@param record table
---@param origin number
---@return table
local function legOf(record, origin)
    local ran = record.status ~= "skipped" and #record.frames > 0
    local f = Report.frameStats(record.frames)
    local over = { 0, 0, 0 }
    for _, ms in ipairs(record.frames) do
        if ms > SLOW_MS then over[1] = over[1] + 1 end
        if ms > 100 then over[2] = over[2] + 1 end
        if ms > 1000 then over[3] = over[3] + 1 end
    end
    local frames = ran and obj("count", f.n, "fps", round(f.n / math.max(f.seconds, 1e-6)), "medianMs",
        round(f.median), "p95Ms", round(f.p95), "p99Ms", round(f.p99), "worstMs", round(f.worst), "over33Ms", over[1],
        "over100Ms", over[2], "over1000Ms", over[3], "lostS", round(lostS(record.frames), 2)) or nil
    local w = record.world
    return obj("name", record.name, "title", record.title, "status", record.status, "why", record.why,
        "notes", record.notes, "neutral", record.neutral,
        "startS", ran and round(record.firstAt - origin) or nil, "seconds", ran and round(f.seconds) or nil,
        "simulatedS", ran and round(record.simS) or nil,
        "heldS", ran and record.simS and round(math.max(0, f.seconds - record.simS)) or nil,
        "frames", frames, "threads", ran and threadsOf(record, f) or nil,
        "gpuPasses", ran and passesOf(record.rt) or {},
        "slowStretches", ran and slowStretches(record, f.median, origin) or {},
        "hitches", obj("count", #(record.hitches or {}), "causes", causesOf(record.hitches or {}, TOP_CAUSES)),
        "memory", obj("start", memoryOf(record.startMem), "end", memoryOf(record.endMem),
            "change", memoryChange(record.startMem, record.endMem)),
        "costs", record.costs and CostCapture.json(record.costs) or nil,
        "world", w and obj("system", w.system, "ships", w.ships, "virtualShips", w.virtual, "stations", w.stations,
            "wrecks", w.wrecks, "debrisFields", w.debrisFields, "debrisPieces", w.debrisPieces,
            "asteroidBodies", w.rocks) or nil)
end

---The run's worst hitches, the longest first.
---@param hitches table[]
---@param origin number
---@return table[]
local function worstHitches(hitches, origin)
    local list = {}
    for i, h in ipairs(hitches) do list[i] = h end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    local out = {}
    for i = 1, math.min(TOP_HITCHES, #list) do
        local h = list[i]
        out[i] = obj("leg", h.leg, "runAtS", round(h.at - origin), "ms", round(h.ms), "medianMs", round(h.median),
            "cause", h.what, "subscriber", h.cause, "subscriberMs", round(h.causeMs), "section", h.section,
            "sectionMs", round(h.sectionMs))
    end
    return out
end

---The memory over the tour: the first leg's start, the last one's end, the peak.
---@param legs table[]
---@return table
local function tourMemory(legs)
    local first, last
    for _, record in ipairs(legs) do
        if record.startMem then
            first = first or record.startMem
            last = record.endMem or last
        end
    end
    return obj("start", memoryOf(first), "end", memoryOf(last), "change", memoryChange(first, last),
        "peakProcessMb", last and round(last.peakMb, 0) or nil)
end

---The digest of `report` (written, so its hitches are given to their legs) for the run `run`
---(`Perf/Tour`'s settings: `run.setup` and the rest are written as given).
---@param report table
---@param run table
---@return table
function Digest.build(report, run)
    local origin = report.legs[1] and report.legs[1].firstAt or 0
    local legs, all = {}, {}
    for i, record in ipairs(report.legs) do
        for _, h in ipairs(record.hitches or {}) do h.leg = record.name end
        for _, ms in ipairs(record.frames) do all[#all + 1] = ms end
        legs[i] = legOf(record, origin)
    end
    local f = Report.frameStats(all)
    local failed = {}
    for _, leg in ipairs(legs) do
        if leg.status == "failed" or leg.status == "cut short" then failed[#failed + 1] = leg.name end
    end
    local digest = obj("schema", Digest.SCHEMA, "version", Digest.VERSION, "run", run,
        "budgetMs", round(Digest.BUDGET_MS, 2),
        "summary", obj("seconds", round(f.seconds), "frames", f.n, "fps", round(f.n / math.max(f.seconds, 1e-6)),
            "medianMs", round(f.median), "p95Ms", round(f.p95), "p99Ms", round(f.p99), "worstMs", round(f.worst),
            "lostS", round(lostS(all), 2), "hitches", #report.hitches, "failedLegs", failed),
        "findings", {}, "legs", legs, "memory", tourMemory(report.legs),
        "hitchCauses", causesOf(report.hitches, 10), "worstHitches", worstHitches(report.hitches, origin))
    digest.findings = Findings.of(digest)
    return digest
end

---Writes the digest of `report` for `run` to `path` as JSON.
---@param report table
---@param run table
---@param path string
---@return boolean written
function Digest.write(report, run, path)
    local text = JsonText.encode(Digest.build(report, run))
    local file = io.open(path, "w")
    if file then
        file:write(text)
        file:close()
    end
    Log.Info("Tour: digest %s %s", file and "written to" or "could not be written to", path)
    return file ~= nil
end

return Digest
