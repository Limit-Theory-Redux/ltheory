-- An event subscriber's name for a log: its context's class and its event's name (`Event`), as in
-- "App:PostRender". `EventBus:subscribe` keeps "context:event id" per tunnel in `EventTunnelNames`;
-- the event id is turned into the event's name here.

-- Kept by the stored name, not the tunnel id: an id can be handed out again after an unsubscribe.
local cache = {}

---@param tunnelId integer
---@return string
return function(tunnelId)
    local raw = EventTunnelNames[tunnelId] or tostring(tunnelId)
    local name = cache[raw]
    if name then return name end
    name = raw:gsub(":(%d+)$", function(n)
        for eventName, id in pairs(Event) do
            if rawtype(id) == "number" and tostring(id) == n then return ":" .. eventName end
        end
        return ":" .. n
    end)
    cache[raw] = name
    return name
end
