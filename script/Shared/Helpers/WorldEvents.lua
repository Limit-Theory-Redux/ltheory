-- What happens in the game, told to whoever listens: the code where a thing happens reports it once,
-- with a payload of the kind's fields (`WorldEventDefs`), and the listeners of that kind are called
-- at once, in the order they subscribed. Reporting with no listeners costs a table lookup and the
-- payload the reporter built; a frequent reporter asks `heard` before building one. Nothing is
-- reported per frame. Missions and anything else that reacts to the world's events listen.

local WorldEventDefs = require("Shared.Definitions.WorldEventDefs")

---@class WorldEvents
local WorldEvents = Class("WorldEvents", function(self)
    ---@type table<WorldEventKind, fun(event: table)[]>
    self.listeners = {}
    -- Whether each report is checked against its kind's fields (tests turn it on).
    self.checking = false
end)

WorldEvents.Kinds = WorldEventDefs

---@param kind WorldEventKind
---@param listener fun(event: table) Called with the payload, its `kind` set
---@return fun() unsubscribe
function WorldEvents:subscribe(kind, listener)
    assert(WorldEventDefs[kind], "WorldEvents: no event kind " .. tostring(kind))
    local list = self.listeners[kind]
    if not list then
        list = {}
        self.listeners[kind] = list
    end
    list[#list + 1] = listener
    return function()
        for i, other in ipairs(list) do
            if other == listener then
                table.remove(list, i)
                return
            end
        end
    end
end

---Whether `kind` has listeners: a reporter can skip building a costly payload when it has none.
---@param kind WorldEventKind
---@return boolean
function WorldEvents:heard(kind)
    local list = self.listeners[kind]
    return list ~= nil and #list > 0
end

---Tells the listeners of `kind`.
---@param kind WorldEventKind
---@param payload table The kind's fields
function WorldEvents:report(kind, payload)
    local list = self.listeners[kind]
    if not list or #list == 0 then return end
    if self.checking then
        local problem = self:check(kind, payload)
        assert(not problem, problem)
    end
    payload.kind = kind
    -- A listener may unsubscribe while it is called: walk a copy.
    local calls = { unpack(list) }
    for i = 1, #calls do calls[i](payload) end
end

-- `rawtype`: the game's `type` names a class instance by its class (an entity is "Entity").
local function typeOk(value, want)
    if want == "any" then return true end
    if want == "entity" then return rawtype(value) == "table" and value.id ~= nil end
    if want == "item" then return rawtype(value) == "number" end
    return rawtype(value) == want
end

---What is wrong with a payload for `kind`, nil when nothing is.
---@param kind WorldEventKind
---@param payload table
---@return string|nil problem
function WorldEvents:check(kind, payload)
    local fields = WorldEventDefs[kind]
    if not fields then return "no event kind " .. tostring(kind) end
    if rawtype(payload) ~= "table" then return kind .. ": the payload is not a table" end
    for name, want in pairs(fields) do
        local optional = want:sub(-1) == "?"
        if optional then want = want:sub(1, -2) end
        local value = payload[name]
        if value == nil then
            if not optional then return kind .. ": " .. name .. " is missing" end
        elseif not typeOk(value, want) then
            return string.format("%s: %s is a %s, not a %s", kind, name, rawtype(value), want)
        end
    end
    for name in pairs(payload) do
        if name ~= "kind" and not fields[name] then return kind .. ": " .. name .. " is not one of its fields" end
    end
    return nil
end

return WorldEvents()
