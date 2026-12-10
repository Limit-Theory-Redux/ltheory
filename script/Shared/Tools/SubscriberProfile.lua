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
local TOP = 22
-- How long a single call takes before it is logged as a hitch (seconds).
local SPIKE_S = 0.05

local spent, frames, since = {}, 0, nil
-- Named sections inside a subscriber (`mark`), reported apart.
local sections = {}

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
    local start = Engine:getTime()
    tunnel(...)
    local took = Engine:getTime() - start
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
    sections[name] = (sections[name] or 0) + (Engine:getTime() - t0)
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
        list[#list + 1] = { name = "  section " .. name, ms = seconds * 1000 / frames }
    end
    for id, seconds in pairs(spent) do
        list[#list + 1] = { name = nameOf(id), ms = seconds * 1000 / frames }
        total = total + seconds
    end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    Log.Info("SubscriberProfile: %.2f ms a frame in subscribers over %d frames (wall time)", total * 1000 / frames, frames)
    for i = 1, math.min(TOP, #list) do
        Log.Info("SubscriberProfile: %7.3f ms  %s", list[i].ms, list[i].name)
    end
    spent, sections, frames, since = {}, {}, 0, now
end

return SubscriberProfile()
