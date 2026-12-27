-- Times every event subscriber (each system's PreSim, Sim, PostSim, render... handlers) and the sections
-- systems mark inside them while it is enabled: when LTHEORY_PROFILE_SUBSCRIBERS is set, or while the
-- hitch recorder (`HitchRecorder`, LTHEORY_HITCH_LOG) or a cost capture (`CostCapture`) is on, which
-- get each timing as it is taken. With
-- LTHEORY_PROFILE_SUBSCRIBERS it logs, every `REPORT_S` seconds, the costliest subscribers in
-- milliseconds and KB allocated per frame, with the total. A subscriber is named by its context's class and the event
-- (`SubscriberName`). For measuring what the simulation costs at a scale (`Testbeds/EconomyGame` with
-- LTHEORY_ECONOMY_SHIPS), apart from the renderer's GPU time.
local HitchRecorder = require("Shared.Tools.HitchRecorder")
local CostCapture = require("Shared.Tools.CostCapture")
local SubscriberName = require("Shared.Tools.SubscriberName")

---@class SubscriberProfile
---@overload fun(self: SubscriberProfile): SubscriberProfile class internal
---@overload fun(): SubscriberProfile class external
local SubscriberProfile = Class("SubscriberProfile", function(self)
    -- The averages' report.
    self.reporting = os.getenv("LTHEORY_PROFILE_SUBSCRIBERS") ~= nil
    -- Subscribers and sections are timed: for the report, the hitch recorder or both.
    self.enabled = self.reporting or HitchRecorder.enabled
end)

---Follows the hitch recorder and the cost capture as they are turned on and off (the application calls it
---each frame): times the subscribers from now on, or no longer.
function SubscriberProfile:refresh()
    self.enabled = self.reporting or HitchRecorder.enabled or CostCapture.timing
end

local REPORT_S = 5
local TOP = 40
-- How long a single call takes before it is logged as a hitch (seconds).
local SPIKE_S = 0.05
-- A section past the top that ran this long at once (ms) is listed too.
local SPIKE_SECTION_MS = 1

local spent, frames, since = {}, 0, nil
-- KB each subscriber allocated: the collector is stopped and stepped once a frame (`Application`), so
-- the heap's growth over a call is what the call allocated (the collector's own step shows negative).
local allocated = {}
-- Named counts a frame (`count`), reported as averages.
local counts = {}
local count = collectgarbage
-- Named sections inside a subscriber (`mark`), reported apart, with the longest single mark of each (a
-- part that runs once a second shows its cost there, not in the average), and the KB allocated in those
-- whose caller read the heap too.
local sections, worst, sectionKB = {}, {}, {}

---Calls the tunnel and adds its time to its subscriber.
---@param tunnelId integer
---@param tunnel function
function SubscriberProfile:call(tunnelId, tunnel, ...)
    local kb = count("count")
    local start = Engine:getTime()
    tunnel(...)
    local took = Engine:getTime() - start
    local grew = count("count") - kb
    if HitchRecorder.enabled then HitchRecorder:call(tunnelId, took, grew) end
    if CostCapture.timing then CostCapture:call(tunnelId, took, grew) end
    if not self.reporting then return end
    allocated[tunnelId] = (allocated[tunnelId] or 0) + grew
    spent[tunnelId] = (spent[tunnelId] or 0) + took
    -- A single call that takes a frame's worth or more is a hitch: named when it happens.
    if took >= SPIKE_S then
        Log.Info("SubscriberProfile: spike: %.0f ms in %s", took * 1000, SubscriberName(tunnelId))
    end
end

---Where a section starts: the time and the KB on the Lua heap, both 0 while disabled (a clock read for each
---ship is a real cost in a large battle). The heap is read only for the report, the one that shows it: that call
---is never compiled, so it would slow down the very loops that are timed. `mark` takes both:
---`local t, kb = SubscriberProfile:clock() ... SubscriberProfile:mark("weapons: AI", t, kb)`.
---@return number t0
---@return number kb0
function SubscriberProfile:clock()
    if not self.enabled then return 0, 0 end
    if not self.reporting then return Engine:getTime(), 0 end
    return Engine:getTime(), count("count")
end

---Adds the wall time since `t0` (an `Engine:getTime()`) to the named section; nothing while disabled. A caller
---times a part of its work: `local t = Engine:getTime() ... SubscriberProfile:mark("physics", t)`. With `kb0`
---(`clock`) the report also says what the section allocated.
---@param name string
---@param t0 number
---@param kb0 number|nil
function SubscriberProfile:mark(name, t0, kb0)
    -- A start of 0 is a clock that was off (profiling began between the read and the mark).
    if not self.enabled or t0 == 0 then return end
    if kb0 and self.reporting then sectionKB[name] = (sectionKB[name] or 0) + count("count") - kb0 end
    self:add(name, Engine:getTime() - t0)
end

---Adds seconds the caller timed itself to the named section (many short stretches of a frame in one go);
---nothing while disabled.
---@param name string
---@param took number
function SubscriberProfile:add(name, took)
    if not self.enabled then return end
    if HitchRecorder.enabled then HitchRecorder:mark(name, took) end
    if CostCapture.timing then CostCapture:mark(name, took) end
    if not self.reporting then return end
    sections[name] = (sections[name] or 0) + took
    if not worst[name] or took > worst[name] then worst[name] = took end
end

---Adds `n` to the named count of this frame (things drawn, ships stepped), reported as an average a
---frame; nothing without the report.
---@param name string
---@param n number
function SubscriberProfile:count(name, n)
    if not self.reporting then return end
    counts[name] = (counts[name] or 0) + n
end

---Counts a frame, and logs the report when it is due.
function SubscriberProfile:frame()
    if not self.reporting then return end
    frames = frames + 1
    local now = Engine:getTime()
    since = since or now
    if now - since < REPORT_S then return end
    local list, total = {}, 0
    -- Sections are parts of subscribers' time: listed, not added to the total.
    for name, seconds in pairs(sections) do
        list[#list + 1] = { name = "  section " .. name, ms = seconds * 1000 / frames,
            worst = worst[name] * 1000, sectionKB = sectionKB[name] and sectionKB[name] / frames }
    end
    for id, seconds in pairs(spent) do
        list[#list + 1] = { name = SubscriberName(id), ms = seconds * 1000 / frames,
            kb = (allocated[id] or 0) / frames }
        total = total + seconds
    end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    local kbTotal = 0
    for _, kb in pairs(allocated) do kbTotal = kbTotal + kb end
    Log.Info("SubscriberProfile: %.2f ms and %.1f KB a frame in subscribers over %d frames (wall time)",
        total * 1000 / frames, kbTotal / frames, frames)
    local names = {}
    for name in pairs(counts) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        Log.Info("SubscriberProfile: %9.1f  count %s", counts[name] / frames, name)
    end
    for i = 1, #list do
        -- The costliest, and any section with a long single run (a spike in a cheap average).
        if i > TOP and not (list[i].worst and list[i].worst >= SPIKE_SECTION_MS) then goto next end
        local kb = list[i].kb
        if kb then
            Log.Info("SubscriberProfile: %7.3f ms  %s (%.1f KB allocated)", list[i].ms, list[i].name, kb)
        elseif list[i].sectionKB then
            Log.Info("SubscriberProfile: %7.3f ms  %s (at most %.1f ms at once, %.1f KB allocated)", list[i].ms,
                list[i].name, list[i].worst, list[i].sectionKB)
        elseif list[i].worst then
            Log.Info("SubscriberProfile: %7.3f ms  %s (at most %.1f ms at once)", list[i].ms, list[i].name,
                list[i].worst)
        else
            Log.Info("SubscriberProfile: %7.3f ms  %s", list[i].ms, list[i].name)
        end
        ::next::
    end
    spent, sections, worst, sectionKB, allocated, counts, frames, since = {}, {}, {}, {}, {}, {}, 0, now
end

return SubscriberProfile()
