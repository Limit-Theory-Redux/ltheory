local libphx = require('libphx').lib
local Converter = require('Core.Util.Converter')
local PayloadConverter = require('Core.Util.PayloadConverter')

-- Event id -> name, for the profiler scope names (custom events add theirs
-- in EventBus:register).
---@type table<Event|integer, string>
local eventNames = {}

-- The id the next script event gets (EventBus:addEvents); set on first use,
-- as the Event table may load after this file.
---@type integer|nil
local nextFreeEventId

---@param event Event|integer
---@return string
local function eventScopeName(event)
    local name = eventNames[event]
    if name then return name end
    if Event then
        for k, v in pairs(Event) do
            if v == event and type(k) == "string" then
                eventNames[event] = k
                return k
            end
        end
    end
    return tostring(event)
end

-- Who a handler belongs to: the subscriber's class name (Class/Subclass
-- put the class in the instance's metatable, and the class prints as its
-- name), else where the callback was defined.
---@param ctxTable EventBusContext|nil
---@param callback fun(ctx: EventBusContext|nil, eventData: EventData, payload: PayloadValue|nil)
---@return string
local function subscriberName(ctxTable, callback)
    if type(ctxTable) == "table" then
        local cls = getmetatable(ctxTable)
        local clsMt = type(cls) == "table" and getmetatable(cls)
        if clsMt and clsMt.__tostring then
            return tostring(cls)
        end
    end
    local info = debug.getinfo(callback, "S")
    if info then
        return string.format("%s:%d", info.short_src:match("[^/\\]+$") or info.short_src, info.linedefined)
    end
    return "?"
end

---@param _t EventBus
---@param mt FfiMetatable<EventBus>
function onDef_EventBus_t(_t, mt)
    -- TODO: should return a handler
    ---@class (exact) EventBus
    ---@field register fun(self: EventBus, event: Event|integer, eventName: string, frameStage: FrameStage<integer>, rustPayload: boolean|nil)
    ---@field subscribe fun(self: EventBus, event: Event|integer, ctxTable: EventBusContext|nil, callback: fun(ctx: EventBusContext|nil, eventData: EventData, payload: PayloadValue|nil)): integer
    ---@field unsubscribe fun(self: EventBus, tunnelId: integer)
    ---@field send fun(self: EventBus, event: Event|integer, ctxTable: EventBusContext|nil, payload: Payload|number|boolean|string|nil)
    ---@field dispatch fun(self: EventBus, event: Event|integer, payload: Payload|nil)
    ---@field nextEvent fun(self: EventBus): (EventData?, PayloadValue?)
    ---@field addEvents fun(self: EventBus, newEvents: string[]): table<string, integer> new event ids, by name

    -- Add the scripts' own events after the engine's: each name goes into
    -- the Event table with the next free id. A name already there is an
    -- error and is skipped. Register the events before using them.
    ---@param _self EventBus
    ---@param newEvents string[]
    ---@return table<string, integer>
    mt.__index.addEvents = function(_self, newEvents)
        ---@type table<string, integer>
        local added = {}
        if type(newEvents) ~= 'table' then
            Log.Error("new events should be in a table")
            return added
        end
        local nextId = nextFreeEventId or Event.EngineEventsCount
        for _, newEvent in ipairs(newEvents) do
            if Event[newEvent] == nil then
                Event[newEvent] = nextId
                added[newEvent] = nextId
                nextId = nextId + 1
            else
                Log.Error("event '" .. newEvent .. "' already exists")
            end
        end
        nextFreeEventId = nextId
        return added
    end

    ---@param self EventBus
    ---@param event Event|integer
    ---@param eventName string
    ---@param frameStage FrameStage<integer>
    ---@param rustPayload? boolean
    mt.__index.register = function(self, event, eventName, frameStage, rustPayload)
        rustPayload = rustPayload == nil or rustPayload
        eventNames[event] = eventName
        -- Log.Debug("Rust payload: " .. tostring(rustPayload))
        libphx.EventBus_Register(self, event, eventName, frameStage, rustPayload)
    end

    ---@param self EventBus
    ---@param event Event|integer
    ---@param ctxTable EventBusContext|nil
    ---@param callback fun(ctx: EventBusContext|nil, eventData: EventData, payload: PayloadValue|nil)
    ---@return integer
    mt.__index.subscribe = function(self, event, ctxTable, callback)
        local entityId = ctxTable and ctxTable.getGuid and ctxTable:getGuid()
        local entityIdPtr = Converter.ToValuePtr(entityId, "uint64")

        ---@type integer
        local tunnelId = libphx.EventBus_Subscribe(self, event, entityIdPtr --[[@as ffi.cdata*]])
        local subName = subscriberName(ctxTable, callback)
        local evName = eventScopeName(event)
        if EventTunnelNames then
            EventTunnelNames[tunnelId] = string.format("%s:%s", subName, evName)
        end
        -- Each handler is a profiler scope ("Lua.<Subscriber>.<Event>") so
        -- every Lua system shows up in the always-on timings
        -- (Shared.Tools.LuaTimers, the render info overlay) and, while the
        -- profiler is on, in its trace (F10 / the stats server's
        -- /profile.json). See ffi_ext/Profiler.lua.
        if Profiler then
            local scope = string.format("Lua.%s.%s", subName, evName)
            local beginScope, endScope = Profiler.Begin, Profiler.End
            EventTunnels[tunnelId] = function(...)
                beginScope(scope)
                callback(ctxTable, ...)
                endScope()
            end
        else
            EventTunnels[tunnelId] = function(...) callback(ctxTable, ...) end
        end
        return tunnelId
    end

    ---@param self EventBus
    ---@param tunnelId integer
    mt.__index.unsubscribe = function(self, tunnelId)
        libphx.EventBus_Unsubscribe(self, tunnelId)
        EventTunnels[tunnelId] = nil
        if EventTunnelNames then
            EventTunnelNames[tunnelId] = nil
        end
    end

    ---@param self EventBus
    ---@param event Event|integer
    ---@param ctxTable EventBusContext|nil
    ---@param payload Payload|number|boolean|string|nil
    mt.__index.send = function(self, event, ctxTable, payload)
        local entityId = ctxTable and ctxTable.getGuid and ctxTable:getGuid()
        local entityIdPtr = Converter.ToValuePtr(entityId, "uint64")
        local rustPayload = self:hasRustPayload(event)
        libphx.EventBus_Send(self, event, entityIdPtr --[[@as ffi.cdata*]], PayloadConverter:valueToPayload(payload, rustPayload) --[[@as Payload]])
    end

    ---@param self EventBus
    ---@param event Event|integer
    ---@param payload Payload|number|boolean|string|nil
    mt.__index.dispatch = function(self, event, payload)
        local rustPayload = self:hasRustPayload(event)
        local entityIdPtr = Converter.ToValuePtr(nil, "uint64") --[[@as ffi.cdata*]]
        libphx.EventBus_Send(self, event, entityIdPtr, PayloadConverter:valueToPayload(payload, rustPayload) --[[@as Payload]])
    end

    mt.__index.nextEvent = function(self)
        local eventData = Core.ManagedObject(libphx.EventBus_NextEvent(self), libphx.EventData_Free)
        if eventData == nil then
            return nil, nil
        end

        ---@type Payload|nil
        local payload = eventData:payload()
        local payloadValue = nil
        if payload ~= nil then
            payloadValue = PayloadConverter:payloadToValue(payload)
        end
        return eventData, payloadValue
    end
end
