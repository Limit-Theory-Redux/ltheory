-- General Purpose Component Object
---@alias ComponentEventCallback fun(self: Component, ...: unknown)

---@class (exact) Component
---@field guid uint64
---@field entityId EntityId
---@field componentName string|nil
---@field events table<string|integer, { name: string, callback: ComponentEventCallback }>
---@field onDestroy? fun(self: Component, entityId?: EntityId)
local Component = Class("Component", function(self)
    ---@cast self Component
    self:addGuid()
    self.componentName = nil
    self:addEvents()
end)

-- One `__tostring` for every component class.
-- JIT note: a closure made per call (`function` inside a hot function) is FNEW, which LuaJIT can't compile.
local function componentToString(self)
    return format("%s(%s)", self.componentName or "Unnamed", tostring(self:getGuid()))
end

--- Naming Convention: ComponentCategory .. ComponentName; e.g. PhysicsRigidBody
---@param name string
function Component:setComponentName(name)
    if not name or type(name) ~= "string" then
        Log.Warn("Did not provide a valid string name for component name")
        return
    end

    self.componentName = name .. "Component"

    local mt = getmetatable(self)
    if mt then
        mt.__tostring = componentToString
        setmetatable(self, mt)
    end
end

---@return string|nil
function Component:getComponentName()
    if not self.componentName then
        Log.Warn("Component name is not set")
        return nil
    end

    return self.componentName
end

function Component:addGuid()
    self.guid = Guid.Create()
end

---@return uint64
function Component:getGuid()
    return self.guid
end

---@generic T: Component
---@return T
function Component:getArchetype()
    return classOf(self)
end

---@param entityId EntityId
function Component:setEntityId(entityId)
    self.entityId = entityId
end

---@return EntityId
function Component:getEntityId()
    return self.entityId
end

function Component:addEvents()
    self.events = {}
end

---@param eventName string|integer
function Component:removeEvent(eventName)
    self.events[eventName] = nil
end

---@return { name: string, callback: ComponentEventCallback }[]
function Component:getEvents()
    return self.events
end

---@return fun(): integer, { name: string, callback: ComponentEventCallback }
function Component:iterEvents()
    return IteratorIndexed(self.events)
end

---@param eventName string
---@param callbackFn ComponentEventCallback
function Component:registerEventHandler(eventName, callbackFn)
    insert(self.events, { name = eventName, callback = callbackFn })
end

return Component
