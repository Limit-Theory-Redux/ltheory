local ChildrenComponent = require("Modules.Core.Components.ChildrenComponent")
local ParentComponent   = require("Modules.Core.Components.ParentComponent")
local NameComponent     = require("Modules.Core.Components.NameComponent")

-- Entity and Registry are so tightly coupled that they need to be defined together in the same file.

---@alias EntityId uint64 a Guid: boxed 64-bit cdata, not a Lua number

---@class Entity A non-owning handle to an entity in the ECS.
---@field id EntityId
---@field stationArchetype string|nil
---@field isTradeHub boolean|nil
---@field lunarMineral integer|nil the moon mineral a lunar operation supplies it with (a capital's trade hub: LunarOps)
---@field isHideout boolean|nil
---@field systemHostility integer|nil
---@field systemRuleset string|nil
---@field _baseRenderMeshes table|nil
---@field turretHandles table|nil
---@field turrets table|nil
---@field marketRefreshedAt number|nil
---@overload fun(self: Entity, id: EntityId): Entity class internal
---@overload fun(id: EntityId): Entity class external
local Entity            = Class("Entity", function(self, id)
    self.id = id
end)

-- One handle per entity: `Entity(id)` gives back the handle already made for
-- that id while anything still holds it. Handles used to be made fresh each
-- time the registry was walked, so `==` between two handles of one ship was
-- false and a table keyed by a handle (NPC records, the combat log) never
-- found the entity a projectile hit. Keyed like the registry's own tables
-- (by the id value it hands out); weak, so a handle nothing holds goes.
local handles = setmetatable({}, { __mode = "v" })
local newHandle = Entity.new
function Entity.new(id)
    local handle = handles[id]
    if handle then return handle end
    handle = newHandle(id)
    handles[id] = handle
    return handle
end

---@class ComponentStorage
---@field sparse table<EntityId, Component>
---@field dense  Component[]
---@field entityMap table<EntityId, integer>  -- entityId -> dense index

---@class Registry
---@field entities table<EntityId, table<any, true>>
---@field components table<any, ComponentStorage>

---@class Registry
---@overload fun(self: Registry): Registry class internal
---@overload fun(): Registry class external
local Registry          = Class("Registry", function(self)
    self:clear()
end)

Registry.DESTROY_MODE   = {
    KEEP_CHILDREN    = 0, -- children stay alive, parent link removed
    DESTROY_CHILDREN = 1, -- recursively destroy the whole subtree
}

function Entity:__tostring()
    local nameComponent = self:get(NameComponent)
    if not nameComponent then
        return format("unnamed(%d)", self.id)
    end
    return format("%s(%d)", self:get(NameComponent):getName(), self.id)
end

---@generic T
---@param component T
---@return T|nil
function Entity:add(component)
    return Registry.Instance:add(self, component)
end

--- The entity's component of a type, or nil.
--- LuaLS limit: a component class with an `---@overload` (its constructor)
--- doesn't bind `T` to the instance type, so a result passed on to a
--- parameter typed with that component needs `--[[@as ThatComponent]]`.
---@generic T
---@param componentType T
---@return T|nil
function Entity:get(componentType)
    if not self:isValid() then
        return nil
    end
    return Registry.Instance:get(self, componentType)
end

---@generic T
---@param componentType T
---@return T|nil
function Entity:remove(componentType)
    return Registry.Instance:remove(self, componentType)
end

-- This function constructs a new entity with the specified name and list of components.
---@param name string
---@param ... any
---@return Entity
function Entity.Create(name, ...)
    local entity = Registry.Instance:createEntity()
    entity:add(NameComponent(name or "Entity"))
    for _, component in ipairs({ ... }) do
        entity:add(component)
    end
    return entity
end

function Entity:isValid()
    return Registry.Instance:hasEntity(self)
end

--- Whether a value is an entity handle (valid or not): the one way to ask.
--- Not `type(v) == ...` and not duck-typing on its methods: a position, a
--- plain table or an entity of another kind must not pass, and must not be
--- indexed to find out (a cdata Position errors on a missing field).
---@param v any
---@return boolean
function Entity.is(v)
    return isInstance(v, Entity)
end

function Registry:clear()
    self.entities = {}
    SetLengthMetamethod(self.entities)
    self.components = {}
    SetLengthMetamethod(self.components)

    Log.Info("Initialized Registry")
end

---@return Entity A new unique entity
function Registry:createEntity()
    local id = Guid.Create()
    self.entities[id] = {}
    return Entity(id)
end

---@param entity Entity
---@param mode? EntityDestroyMode
---@return boolean wasSuccessful
function Registry:destroyEntity(entity, mode)
    mode = mode or self.DESTROY_MODE.KEEP_CHILDREN

    local entityId = entity.id
    local entityComponentIndex = self.entities[entityId]
    if not entityComponentIndex then
        return false
    end

    -- Collect lifecycle callbacks up front: components owning unique native
    -- resources (Mesh/Tex2D cdata - which the Lua GC can NEVER finalize,
    -- see CReference docs) declare `onDestroy(self, entityId)` for
    -- deterministic release. Fired after full teardown below.
    local destroyHooks = {}
    for componentArchetype in pairs(entityComponentIndex) do
        local store = self.components[componentArchetype]
        local comp = store and store.sparse[entityId]
        if comp and type(comp.onDestroy) == "function" then
            destroyHooks[#destroyHooks + 1] = comp
        end
    end

    local parentComp = self:get(entity, ParentComponent)
    if parentComp then
        local parent = parentComp:getParent()
        if parent and self:hasEntity(parent) then
            local parentChildren = self:get(parent, ChildrenComponent)
            if parentChildren then
                parentChildren:removeChild(entity)
            end
        end
    end

    local childrenComp = self:get(entity, ChildrenComponent)
    if childrenComp then
        local kids = { table.unpack(childrenComp.children) } -- copy list
        for _, child in ipairs(kids) do
            if mode == self.DESTROY_MODE.DESTROY_CHILDREN then
                self:destroyEntity(child, mode) -- cascade
            else
                -- just orphan the child
                self:remove(child, ParentComponent)
            end
        end
        -- clean up the now-empty ChildrenComponent
        self:remove(entity, ChildrenComponent)
    end

    for componentArchetype in pairs(entityComponentIndex) do
        local store = self.components[componentArchetype]
        if store then
            local sparse    = store.sparse
            local dense     = store.dense
            local entityMap = store.entityMap

            -- dense swap-remove
            local idx       = entityMap and entityMap[entityId]
            if idx then
                local lastComp    = dense[#dense]
                local lastId      = lastComp:getEntityId()
                dense[idx]        = lastComp
                entityMap[lastId] = idx
                table.remove(dense)
                entityMap[entityId] = nil
            end
            sparse[entityId] = nil
        end
    end

    self.entities[entityId] = nil

    -- Fire lifecycle hooks last: entity is already unreachable through the
    -- registry, so hooks may freely create/destroy other entities.
    for i = 1, #destroyHooks do
        destroyHooks[i]:onDestroy(entityId)
    end

    return true
end

---@param entity Entity
---@return boolean
function Registry:hasEntity(entity)
    return self.entities[entity.id] ~= nil
end

---@param entity Entity
---@return Entity The cloned entity
function Registry:cloneEntity(entity)
    local clonedEntity = self:createEntity()
    for component in self:iterComponents(entity) do
        ---@type Component
        local clonedComponent = DeepClone(component)
        clonedComponent:addGuid()
        self:add(clonedEntity, clonedComponent)
    end

    return clonedEntity
end

---@param parentEntity Entity
---@param childEntity Entity
---@return boolean if successful
function Registry:attachEntity(parentEntity, childEntity)
    if not self:hasEntity(parentEntity) then
        Log.Warn("Registry:attachEntity - parent entity not found: %s", tostring(parentEntity))
        return false
    end
    if not self:hasEntity(childEntity) then
        Log.Warn("Registry:attachEntity - child entity not found: %s", tostring(childEntity))
        return false
    end

    -- Ensure that the parent process is set correctly.
    local parentComponent = self:get(childEntity, ParentComponent)
    if parentComponent then
        local existingParent = parentComponent:getParent()
        if self:hasEntity(existingParent) then
            self:detachEntity(existingParent, childEntity)
        else
            Log.Warn("Registry:attachEntity - existing parent entity not found: %s, skipping", tostring(existingParent))
        end
        parentComponent:setParent(parentEntity)
    else
        self:add(childEntity, ParentComponent(parentEntity))
    end

    local childrenComponent = self:get(parentEntity, ChildrenComponent)
    if not childrenComponent then
        childrenComponent = self:add(parentEntity, ChildrenComponent())
    end
    if childrenComponent then
        childrenComponent:addChild(childEntity)
    end
    return true
end

---@param parentEntity Entity
---@param childEntity Entity
---@return boolean if successful
function Registry:detachEntity(parentEntity, childEntity)
    if not self:hasEntity(parentEntity) then
        Log.Warn("Registry:detachEntity - parent entity not found: %s", tostring(parentEntity))
        return false
    end
    if not self:hasEntity(childEntity) then
        Log.Warn("Registry:detachEntity - child entity not found: %s", tostring(childEntity))
        return false
    end

    local childrenComponent = self:get(parentEntity, ChildrenComponent)
    if childrenComponent then
        childrenComponent:removeChild(childEntity)
        if #childrenComponent.children == 0 then
            self:remove(parentEntity, ChildrenComponent)
        end
    end

    self:remove(childEntity, ParentComponent)
    return true
end

local function ensureDenseStorage(self, componentType)
    local storage = self.components[componentType]
    if not storage then
        storage = { sparse = {}, dense = {}, entityMap = {} }
        self.components[componentType] = storage
        SetLengthMetamethod(storage.sparse)
        SetLengthMetamethod(storage.dense)
        SetLengthMetamethod(storage.entityMap)
    elseif not storage.dense then
        -- Migrate existing sparse → dense
        storage.dense = {}
        storage.entityMap = {}
        local index = 1
        for entityId, comp in pairs(storage.sparse) do
            storage.dense[index] = comp
            storage.entityMap[entityId] = index
            index = index + 1
        end
    end
    return storage
end

---@generic T
---@param entity Entity
---@param component T
---@return T|nil
function Registry:add(entity, component)
    local entityId = entity.id
    -- A component class given where an instance belongs (`add(Empty)` for
    -- `add(Empty())`): made into one, as was meant
    if rawtype(component) == "table" and rawget(component, "__type") == component then
        component = component()
    end
    local archetype = classOf(component)
    if not archetype then
        error(string.format("Registry:add: %s is not a component (an instance of a component class)",
            typeName(component)), 2)
    end

    local entityComponentIndex = self.entities[entityId]
    if not entityComponentIndex then return nil end
    entityComponentIndex[archetype] = true

    local storage = ensureDenseStorage(self, archetype)
    local sparse = storage.sparse
    local dense = storage.dense
    local entityMap = storage.entityMap

    if not sparse[entityId] then
        table.insert(dense, component)
        entityMap[entityId] = #dense
    end

    sparse[entityId] = component
    component:setEntityId(entityId)
    return component
end

---@param entity Entity
---@param componentType any
---@return boolean wasSuccessful
function Registry:remove(entity, componentType)
    local entityId = entity.id
    local storage = self.components[componentType]
    local comp = storage and storage.sparse[entityId]
    if not comp then
        return false
    end

    local sparse = storage.sparse
    local dense = storage.dense
    local entityMap = storage.entityMap

    -- Remove from dense array (swap-remove)
    local index = entityMap[entityId]
    if index then
        local lastComp = dense[#dense]
        local lastEntityId = lastComp:getEntityId()
        dense[index] = lastComp
        entityMap[lastEntityId] = index
        table.remove(dense)
        entityMap[entityId] = nil
    end

    sparse[entityId] = nil

    local entityComponentIndex = self.entities[entityId]
    if entityComponentIndex then
        entityComponentIndex[componentType] = nil
    end

    if type(comp.onDestroy) == "function" then
        comp:onDestroy(entityId)
    end

    return true
end

---@generic T
---@param entity Entity
---@param componentType T
---@return T|nil
function Registry:get(entity, componentType)
    local storage = self.components[componentType]
    if not storage then return nil end
    return storage.sparse[entity.id]
end

---@param entity Entity
---@param componentType any
---@return boolean
function Registry:has(entity, componentType)
    local storage = self.components[componentType]
    return storage and storage.sparse[entity.id] ~= nil
end

---@param entity Entity
---@return fun(): Component|nil
function Registry:iterComponents(entity)
    local entityComponentIndex = self.entities[entity.id]
    if not entityComponentIndex then
        return function() return nil end
    end

    local components = {}
    for componentType in pairs(entityComponentIndex) do
        local comp = self.components[componentType]
        if comp then
            table.insert(components, comp.sparse[entity.id])
        end
    end
    return Iterator(components)
end

---@generic T1, T2, T3, T4, T5
---@param ... T1, T2, T3, T4, T5
---@return fun(): Entity, T1, T2, T3, T4, T5
function Registry:iterEntities(...)
    local componentTypes = { ... }
    if #componentTypes == 0 then
        return function() end
    end

    -- Runs as a coroutine: yields each matching entity and its components
    ---@async
    local function iterate()
        local primaryComponentType = componentTypes[1]
        local primaryStorage = self.components[primaryComponentType]
        if not primaryStorage then return end

        for entityId, primaryComponent in pairs(primaryStorage.sparse) do
            local components = { primaryComponent }
            local hasAll = true

            for i = 2, #componentTypes do
                local ct = componentTypes[i]
                local store = self.components[ct]
                if not store or not store.sparse[entityId] then
                    hasAll = false
                    break
                end
                components[i] = store.sparse[entityId]
            end

            if hasAll then
                coroutine.yield(Entity(entityId), table.unpack(components))
            end
        end
    end

    return coroutine.wrap(iterate)
end

---@generic T
---@param componentType T
---@return fun(): Entity, T
function Registry:view(componentType)
    local storage = self.components[componentType]
    if not storage or not storage.dense then
        return function() end
    end

    local dense = storage.dense
    local i = #dense + 1

    return function()
        i = i - 1
        if i > #dense then
            i = #dense
        end
        if i >= 1 then
            local comp = dense[i]
            return Entity(comp:getEntityId()), comp
        end
    end
end

-- Alias
Registry.iterComponentsByType = Registry.view

---@generic T
---@param componentType T
---@param callback fun(entity: Entity, component: T)
function Registry:each(componentType, callback)
    for entity, comp in self:view(componentType) do
        callback(entity, comp)
    end
end

function Registry:getEntityCount()
    return #self.entities
end

function Registry:getComponentCount()
    local count = 0
    for _, store in pairs(self.components) do
        count = count + #store.dense
    end
    return count
end

function Registry:printHierarchy(entity)
    local function printEntity(ent, prefix, isLast)
        local linePrefix = prefix .. (isLast and "└── " or "├── ")
        Log.Info("%s%s", linePrefix, tostring(ent))

        local childrenComponent = self:get(ent, ChildrenComponent)
        if childrenComponent then
            local children = childrenComponent.children
            for i, childEntity in ipairs(children) do
                local newPrefix = prefix .. (isLast and "    " or "│   ")
                printEntity(childEntity, newPrefix, i == #children)
            end
        end
    end

    Log.Info("Entity Hierarchy for %s:", tostring(entity))
    printEntity(entity, "", true)
end

Registry.Instance = Registry()
Registry.EntityType = Entity

return Registry.Instance
