-- General Purpose Component Object
---@class Component
local Component = Class("Component", function(self)
    ---@cast self Component
    self:addGuid()
    self.componentName = nil
end)

local NO_EVENTS = {}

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

---@return integer
function Component:getGuid()
    return self.guid
end

---@generic T: Component
---@return T
function Component:getArchetype()
    return (type(self))
end

---@param entityId integer
function Component:setEntityId(entityId)
    self.entityId = entityId
end

---@return EntityId
function Component:getEntityId()
    return self.entityId
end

-- `events` is made with the first handler: few components have one, and a battle makes hundreds of
-- components a frame.
function Component:addEvents()
    self.events = {}
end

function Component:removeEvent(eventName)
    if self.events then self.events[eventName] = nil end
end

---@return table Its handlers, to read
function Component:getEvents()
    return self.events or NO_EVENTS
end

---@return IteratorIndexed
function Component:iterEvents()
    return IteratorIndexed(self:getEvents())
end

---@param eventName string
function Component:registerEventHandler(eventName, callbackFn)
    if not self.events then self:addEvents() end
    insert(self.events, { name = eventName, callback = callbackFn })
end

return Component
