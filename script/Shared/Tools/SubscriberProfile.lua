-- Times every event subscriber (each system's PreSim, Sim, PostSim, render... handlers) when
-- LTHEORY_PROFILE_SUBSCRIBERS is set, and logs, every `REPORT_S` seconds, the costliest ones in
-- milliseconds per frame, with the total. A subscriber is named by its context's class and the event
-- (`EventTunnelNames`, kept by `EventBus:subscribe`). For measuring what the simulation costs at a
-- scale (`Testbeds/EconomyGame` with LTHEORY_ECONOMY_SHIPS), apart from the renderer's GPU time.

---@class SubscriberProfile
---@overload fun(self: SubscriberProfile): SubscriberProfile class internal
---@overload fun(): SubscriberProfile class external
local SubscriberProfile = Class("SubscriberProfile", function(self)
    self.enabled = os.getenv("LTHEORY_PROFILE_SUBSCRIBERS") ~= nil
end)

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
-- part that runs once a second shows its cost there, not in the average).
local sections, worst = {}, {}

---A subscriber's name: its context's class and its event's (`Event`), "App:PostRender".
---@param tunnelId integer
---@return string
local function nameOf(tunnelId)
    local name = EventTunnelNames[tunnelId] or tostring(tunnelId)
    return (name:gsub(":(%d+)$", function(n)
        for eventName, id in pairs(Event) do
            if rawtype(id) == "number" and tostring(id) == n then return ":" .. eventName end
        end
        return ":" .. n
    end))
end

---Calls the tunnel and adds its time to its subscriber.
---@param tunnelId integer
---@param tunnel function
function SubscriberProfile:call(tunnelId, tunnel, ...)
    local kb = count("count")
    local start = Engine:getTime()
    tunnel(...)
    local took = Engine:getTime() - start
    allocated[tunnelId] = (allocated[tunnelId] or 0) + (count("count") - kb)
    spent[tunnelId] = (spent[tunnelId] or 0) + took
    -- A single call that takes a frame's worth or more is a hitch: named when it happens.
    if took >= SPIKE_S then
        Log.Info("SubscriberProfile: spike: %.0f ms in %s", took * 1000, nameOf(tunnelId))
    end
end

---Adds the wall time since `t0` (an `Engine:getTime()`) to the named section; nothing while disabled. A caller
---times a part of its work: `local t = Engine:getTime() ... SubscriberProfile:mark("physics", t)`.
---@param name string
---@param t0 number
function SubscriberProfile:mark(name, t0)
    if not self.enabled then return end
    local took = Engine:getTime() - t0
    sections[name] = (sections[name] or 0) + took
    if not worst[name] or took > worst[name] then worst[name] = took end
end

---Adds `n` to the named count of this frame (things drawn, ships stepped), reported as an average a
---frame; nothing while disabled.
---@param name string
---@param n number
function SubscriberProfile:count(name, n)
    if not self.enabled then return end
    counts[name] = (counts[name] or 0) + n
end

---Counts a frame, and logs the report when it is due.
function SubscriberProfile:frame()
    if not self.enabled then return end
    frames = frames + 1
    local now = Engine:getTime()
    since = since or now
    if now - since < REPORT_S then return end
    local list, total = {}, 0
    -- Sections are parts of subscribers' time: listed, not added to the total.
    for name, seconds in pairs(sections) do
        list[#list + 1] = { name = "  section " .. name, ms = seconds * 1000 / frames, worst = worst[name] * 1000 }
    end
    for id, seconds in pairs(spent) do
        list[#list + 1] = { name = nameOf(id), ms = seconds * 1000 / frames, kb = (allocated[id] or 0) / frames }
        total = total + seconds
    end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    Log.Info("SubscriberProfile: %.2f ms a frame in subscribers over %d frames (wall time)", total * 1000 / frames, frames)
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
        elseif list[i].worst then
            Log.Info("SubscriberProfile: %7.3f ms  %s (at most %.1f ms at once)", list[i].ms, list[i].name, list[i].worst)
        else
            Log.Info("SubscriberProfile: %7.3f ms  %s", list[i].ms, list[i].name)
        end
        ::next::
    end
    spent, sections, worst, allocated, counts, frames, since = {}, {}, {}, {}, {}, 0, now
end

return SubscriberProfile()
