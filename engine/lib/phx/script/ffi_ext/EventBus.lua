local libphx = require('libphx').lib
local Converter = require('Core.Util.Converter')
local PayloadConverter = require('Core.Util.PayloadConverter')

function onDef_EventBus_t(t, mt)
    -- TODO: should return a handler
    ---@class EventBus
    ---@field register fun(self: EventBus, event: string, eventName: string, frameStage: FrameStage<integer>, rustPayload: boolean|nil)
    ---@field subscribe fun(self: EventBus, event: string, ctxTable: table|nil, callback: function): integer
    ---@field unsubscribe fun(self: EventBus, tunnelId: integer)
    ---@field send fun(self: EventBus, event: string, ctxTable: table|nil, payload: Payload|number|boolean|string|nil)
    ---@field dispatch fun(self: EventBus, event: string, payload: Payload|nil)
    ---@field nextEvent fun(self: EventBus): (EventData?, any?)

    mt.__index.register = function(self, event, eventName, frameStage, rustPayload)
        local rustPayload = rustPayload == nil or rustPayload
        -- Log.Debug("Rust payload: " .. tostring(rustPayload))
        libphx.EventBus_Register(self, event, eventName, frameStage, rustPayload)
    end

    mt.__index.subscribe = function(self, event, ctxTable, callback)
        -- A nil callback would otherwise only fail at the first dispatch, far from the caller.
        assert(callback ~= nil, "EventBus:subscribe: callback is nil for event " .. tostring(event))
        local entityId = ctxTable and ctxTable.getGuid and ctxTable:getGuid()
        local entityIdPtr = Converter.ToValuePtr(entityId, "uint64")

        local tunnelId = libphx.EventBus_Subscribe(self, event, entityIdPtr)
        EventTunnels[tunnelId] = function(...) callback(ctxTable, ...) end
        -- (`type` names a class for its instances: any table is an owner.)
        if EventTunnelOwners and rawtype(ctxTable) == "table" then EventTunnelOwners[tunnelId] = ctxTable end
        -- Who listens, for the subscriber profile (`Shared/Tools/SubscriberProfile.lua`).
        local who = ctxTable and type(ctxTable) or "-"
        if who == "table" then who = rawget(ctxTable, "__name") or (getmetatable(ctxTable) and getmetatable(ctxTable).__name) end
        if who == nil or who == "-" then
            -- No class to name it by: the callback's file and line.
            local info = debug.getinfo(callback, "S")
            who = info and info.short_src and ((info.short_src:match("([^/]+)%.lua$") or info.short_src) .. "@" .. info.linedefined) or "App"
        end
        EventTunnelNames[tunnelId] = string.format("%s:%s", tostring(who), tostring(event))
        return tunnelId
    end

    mt.__index.unsubscribe = function(self, tunnelId)
        libphx.EventBus_Unsubscribe(self, tunnelId)
        EventTunnels[tunnelId] = nil
        if EventTunnelOwners then EventTunnelOwners[tunnelId] = nil end
    end

    mt.__index.send = function(self, event, ctxTable, payload)
        local entityId = ctxTable and ctxTable.getGuid and ctxTable:getGuid()
        local entityIdPtr = Converter.ToValuePtr(entityId, "uint64")
        local rustPayload = self:hasRustPayload(event)
        libphx.EventBus_Send(self, event, entityIdPtr, PayloadConverter:valueToPayload(payload, rustPayload))
    end

    mt.__index.dispatch = function(self, event, payload)
        local rustPayload = self:hasRustPayload(event)
        libphx.EventBus_Send(self, event, nil, PayloadConverter:valueToPayload(payload, rustPayload))
    end

    mt.__index.nextEvent = function(self)
        -- The bus's own object, good until the next call: nothing here to free.
        local eventData = libphx.EventBus_NextEvent(self)
        if eventData == nil then
            return nil, nil
        end

        local payload = eventData:payload()
        local payloadValue = nil
        if payload ~= nil then
            payloadValue = PayloadConverter:payloadToValue(payload)
        end
        return eventData, payloadValue
    end
end
