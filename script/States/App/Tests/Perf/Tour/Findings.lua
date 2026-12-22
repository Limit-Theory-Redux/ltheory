-- The problems a benchmark tour's digest shows (`Perf/Tour/Digest`), worst first: legs that failed,
-- legs whose frames ran slow and what bound them, the longest stalls, the time the game spent
-- loading or building instead of running, the hitch causes that cost the most, memory that grew, and
-- what a `neutral` leg (one that should leave the world as it found it) left behind. Each finding has
-- a `severity` (high, medium, low), a `kind`, its leg (or none, for the whole run), its `impact` in
-- `unit` (s lost, s held, MB, or a count) and a sentence with the figures, for a reader or a tool.
local JsonText = require("Shared.Tools.JsonText")

local obj = JsonText.object

local Findings = {}

-- A leg is slow once it loses this many seconds over the 60 fps budget, or its 95th percentile frame
-- is over this (30 fps); most of it is below 30 fps when its median is.
local SLOW_LOST_S, SLOW_P95_MS = 1, 1000 / 30
-- A frame this long is a stall; a leg's worst is named.
local STALL_MS = 250
-- A leg holds the simulation (a load, a build) this long before it's named; this long, it's high.
local HELD_S, HELD_HIGH_S = 10, 60
-- A hitch cause is named once its hitches add up to this many ms.
local CAUSE_MS = 1000
-- A leg's process grows this many MB, or its Lua heap this many, before it's named.
local LEG_PROCESS_MB, LEG_HEAP_MB = 300, 50
-- The process grows this many MB over the tour before it's named.
local TOUR_PROCESS_MB = 1000
-- Process growth (MB) beyond the Lua heap's and the textures' that a leg can have before it's named.
local NATIVE_MB = 200
-- What a neutral leg may leave beyond what it found: entities (or this share of them), textures,
-- meshes, Lua heap MB, texture MB and process MB.
local LEFT = { entities = 10, entityShare = 0.02, textures = 2, meshes = 2, heapMb = 10, textureMb = 32,
    processMb = 100 }
-- Findings the digest lists.
local TOP = 20

local SEVERITY = { high = 1, medium = 2, low = 3 }
local KIND = { ["leg-failed"] = 1, ["slow-leg"] = 2, stall = 3, held = 4, leftover = 5, ["hitch-cause"] = 6,
    ["memory-growth"] = 7, ["native-growth"] = 8 }

---@param list table[]
local function add(list, severity, kind, leg, impact, unit, text, ...)
    list[#list + 1] = obj("severity", severity, "kind", kind, "leg", leg, "impact", impact, "unit", unit,
        "text", string.format(text, ...))
end

---"bound by the GPU (GPU 25.1, main 12.0, render 8.2 ms a frame)"
---@param t table A leg's `threads`
---@return string
local function boundText(t)
    local names = { main = "the main thread", render = "the render thread", gpu = "the GPU" }
    return string.format("bound by %s (main %.1f, render %s, GPU %s ms a frame)", names[t.bound] or "?", t.mainMs,
        t.renderMs and string.format("%.1f", t.renderMs) or "n/a", t.gpuMs and string.format("%.1f", t.gpuMs) or "n/a")
end

---@param leg table
---@param list table[]
local function slowLeg(leg, list)
    local f, t = leg.frames, leg.threads
    if f.lostS < SLOW_LOST_S and f.p95Ms <= SLOW_P95_MS then return end
    local severity = f.medianMs > SLOW_P95_MS and "high" or (f.p95Ms > SLOW_P95_MS or f.lostS >= 5) and "medium"
        or "low"
    local extra = ""
    if t.bound == "gpu" and leg.gpuPasses[1] then
        local p = leg.gpuPasses[1]
        extra = string.format("; heaviest GPU pass %s, %.1f ms (%.0f%% of the GPU's frame)", p.pass, p.ms,
            100 * p.share)
    elseif leg.hitches.causes[1] then
        local c = leg.hitches.causes[1]
        extra = string.format("; most hitch time in %s (%d hitches, %.0f ms)", c.cause, c.count, c.totalMs)
    end
    add(list, severity, "slow-leg", leg.name, f.lostS, "s",
        "%s: median %.1f ms (%.0f fps), 95%% %.1f, 99%% %.1f; %.1f s lost over the 60 fps budget in %.0f s; %s%s",
        leg.title, f.medianMs, 1000 / math.max(f.medianMs, 1e-3), f.p95Ms, f.p99Ms, f.lostS, leg.seconds, boundText(t),
        extra)
end

---@param leg table
---@param list table[]
local function stall(leg, list)
    local f = leg.frames
    if f.worstMs < STALL_MS then return end
    local where = ""
    for _, s in ipairs(leg.slowStretches) do
        if s.worstMs >= f.worstMs then
            where = string.format(", in a %.1f s slow stretch from %.1f s into the run (%.1f s into the leg)%s",
                s.seconds, s.runAtS, s.atS, #s.causes > 0 and (": " .. table.concat(s.causes, ", ")) or "")
            break
        end
    end
    add(list, f.over1000Ms > 0 and "high" or "medium", "stall", leg.name, f.worstMs / 1000, "s",
        "%s: worst frame %.0f ms%s; %d frames over 100 ms, %d over 1 s", leg.title, f.worstMs, where, f.over100Ms,
        f.over1000Ms)
end

---@param leg table
---@param list table[]
local function held(leg, list)
    if not leg.heldS or leg.heldS < HELD_S then return end
    add(list, leg.heldS >= HELD_HIGH_S and "high" or "medium", "held", leg.name, leg.heldS, "s",
        "%s: %.0f s of its %.0f s without the simulation running (a load or a build held it, or the frames"
        .. " fell behind)", leg.title, leg.heldS, leg.seconds)
end

---@param leg table
---@param list table[]
local function leftovers(leg, list)
    local c, a = leg.memory.change, leg.memory.start
    if not leg.neutral or leg.status ~= "ran" or not c then return end
    local parts = {}
    if c.entities > math.max(LEFT.entities, LEFT.entityShare * a.entities) then
        parts[#parts + 1] = string.format("%+d entities", c.entities)
    end
    if c.textures > LEFT.textures or (c.textureMb or 0) > LEFT.textureMb then
        parts[#parts + 1] = string.format("%+d textures (%+.0f MB)", c.textures, c.textureMb or 0)
    end
    if c.meshes > LEFT.meshes then parts[#parts + 1] = string.format("%+d meshes", c.meshes) end
    if c.heapMb > LEFT.heapMb then parts[#parts + 1] = string.format("Lua heap %+.0f MB", c.heapMb) end
    if c.processMb > LEFT.processMb then parts[#parts + 1] = string.format("process %+.0f MB", c.processMb) end
    if #parts == 0 then return end
    add(list, "medium", "leftover", leg.name, c.processMb, "MB",
        "%s should leave the world as it found it, but left %s", leg.title, table.concat(parts, ", "))
end

---@param leg table
---@param list table[]
local function legMemory(leg, list)
    local c = leg.memory.change
    if not c then return end
    if c.processMb >= LEG_PROCESS_MB or c.heapMb >= LEG_HEAP_MB then
        add(list, "medium", "memory-growth", leg.name, c.processMb, "MB",
            "%s: process %+.0f MB, Lua heap %+.0f MB, entities %+d, textures %+d (%+.0f MB), meshes %+d", leg.title,
            c.processMb, c.heapMb, c.entities, c.textures, c.textureMb or 0, c.meshes)
    end
    local native = c.processMb - math.max(0, c.heapMb) - math.max(0, c.textureMb or 0)
    if native >= NATIVE_MB then
        add(list, "low", "native-growth", leg.name, native, "MB",
            "%s: the process grew %.0f MB, the Lua heap %.0f and textures %.0f of it: %.0f MB elsewhere (meshes,"
            .. " buffers, native allocations)", leg.title, c.processMb, c.heapMb, c.textureMb or 0, native)
    end
end

---@param digest table
---@param list table[]
local function tour(digest, list)
    for i = 1, math.min(3, #digest.hitchCauses) do
        local c = digest.hitchCauses[i]
        if c.totalMs >= CAUSE_MS then
            add(list, i == 1 and "medium" or "low", "hitch-cause", nil, c.totalMs / 1000, "s",
                "%s: %d hitches, %.1f s in all, worst %.0f ms, in %s", c.cause, c.count, c.totalMs / 1000, c.worstMs,
                table.concat(c.legs, ", "))
        end
    end
    local c = digest.memory.change
    if c and c.processMb >= TOUR_PROCESS_MB then
        local legs = {}
        for _, leg in ipairs(digest.legs) do
            if leg.memory.change then legs[#legs + 1] = leg end
        end
        table.sort(legs, function(a, b) return a.memory.change.processMb > b.memory.change.processMb end)
        local most = {}
        for i = 1, math.min(3, #legs) do
            most[i] = string.format("%s %+.0f", legs[i].name, legs[i].memory.change.processMb)
        end
        add(list, "medium", "memory-growth", nil, c.processMb, "MB",
            "The process grew %.0f MB over the tour (%.0f to %.0f MB, peak %.0f), most in: %s MB", c.processMb,
            digest.memory.start.processMb, digest.memory["end"].processMb, digest.memory.peakProcessMb or 0,
            table.concat(most, ", "))
    end
end

---The findings of a digest (`Perf/Tour/Digest`), the worst first: by severity, then kind, then impact.
---@param digest table
---@return table[]
function Findings.of(digest)
    local list = {}
    for _, leg in ipairs(digest.legs) do
        if leg.status == "failed" or leg.status == "cut short" then
            add(list, "high", "leg-failed", leg.name, 0, "count", "%s %s: %s", leg.title, leg.status,
                tostring(leg.why))
        end
        if leg.frames then
            slowLeg(leg, list)
            stall(leg, list)
            held(leg, list)
            leftovers(leg, list)
            legMemory(leg, list)
        end
    end
    tour(digest, list)
    table.sort(list, function(a, b)
        if a.severity ~= b.severity then return SEVERITY[a.severity] < SEVERITY[b.severity] end
        if a.kind ~= b.kind then return KIND[a.kind] < KIND[b.kind] end
        return a.impact > b.impact
    end)
    for i = #list, TOP + 1, -1 do list[i] = nil end
    return list
end

return Findings
