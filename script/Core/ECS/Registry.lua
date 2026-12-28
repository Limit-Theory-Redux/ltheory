local ChildrenComponent = require("Modules.Core.Components.ChildrenComponent")
local ParentComponent   = require("Modules.Core.Components.ParentComponent")
local NameComponent     = require("Modules.Core.Components.NameComponent")

-- Entity and Registry are so tightly coupled that they need to be defined together in the same file.

---@alias EntityId integer

---@class Entity A non-owning handle to an entity in the ECS.
---@field id EntityId
---@overload fun(self: Entity, id: EntityId): Entity class internal
---@overload fun(id: EntityId): Entity class external
local Entity            = Class("Entity", function(self, id)
    rawset(self, "id", id)
end)

---@class ComponentStorage
---@field sparse table<EntityId, Component>
---@field dense  Component[]
---@field entityMap table<EntityId, integer>  -- entityId -> dense index

---@class Registry
---@field entities table<EntityId, table<any, true>>
---@field entityCount integer How many those are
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

-- A live entity has one handle, made at its first lookup and kept until it is destroyed (`handleOf`),
-- so iterating a thousand entities makes no table. `==` compares the entities handles refer to (a
-- handle kept past its entity's end, and one made for the same id later, are two tables); key a table
-- by `id` to outlive the entity.
function Entity.__eq(a, b)
    return a.id == b.id
end

-- A handle is shared by everyone who looks the entity up: what is written on it would be seen by all.
-- Writing a field on one is a mistake, told once per field (keep such state in a component).
local toldFields = {}
function Entity.__newindex(self, key, value)
    if not toldFields[key] then
        toldFields[key] = true
        Log.Warn("Entity handle %s: field '%s' written on a shared handle\n%s", tostring(rawget(self, "id")),
            tostring(key), debug.traceback("", 2))
    end
    rawset(self, key, value)
end

---@generic T
---@param component T
---@return T|nil
function Entity:add(component)
    return (Registry.Instance:add(self, component))
end

---Its component of a type, nil without one. An entity destroyed has none left in any store, so asking for one also
---tells whether it still exists.
---@generic T
---@param componentType T
---@return T|nil
function Entity:get(componentType)
    -- JIT note: thousands of these run each frame, so the store is read here, with no calls in between.
    local storage = Registry.Instance.components[componentType]
    if not storage then return nil end
    return storage.sparse[self.id]
end

---@generic T
---@param componentType T
---@return T|nil
function Entity:remove(componentType)
    return (Registry.Instance:remove(self, componentType))
end

-- This function constructs a new entity with the specified name and list of components.
---@param name string|nil its name as players read it
---@param ... any
---@return Entity
function Entity.Create(name, ...)
    local entity = Registry.Instance:createEntity()
    entity:add(NameComponent(name))
    for _, component in ipairs({ ... }) do
        entity:add(component)
    end
    return entity
end

-- Constructs a new entity of a kind ("PlanetEntity") that nothing has named yet: its `NameComponent`
-- holds the kind for logs and no name of its own until one is set (`NameComponent:setName`).
---@param kind string
---@param ... any
---@return Entity
function Entity.CreateKind(kind, ...)
    local entity = Registry.Instance:createEntity()
    entity:add(NameComponent(nil, kind))
    for _, component in ipairs({ ... }) do
        entity:add(component)
    end
    return entity
end

function Entity:isValid()
    return (Registry.Instance:hasEntity(self))
end

function Registry:clear()
    -- The handle of each live entity looked up so far (`handleOf`).
    self.handles = {}
    self.entities = {}
    self.entityCount = 0
    SetLengthMetamethod(self.entities)
    self.components = {}
    SetLengthMetamethod(self.components)
    -- The lists of `listOf`, by their types.
    self.lists = {}

    Log.Info("Initialized Registry")
end

-- Largest integer a Lua number holds exactly.
local MAX_EXACT_ID = 2 ^ 53

---@return Entity A new unique entity
function Registry:createEntity()
    -- Ids are Lua numbers, not the uint64 cdata `Guid.Create` returns: tables key cdata by
    -- object, so an equal id coming back from the engine would never find its entity.
    local id = tonumber(Guid.Create())
    assert(id < MAX_EXACT_ID, "entity id is too large to be exact as a Lua number")
    self.entities[id] = {}
    self.entityCount = self.entityCount + 1
    return (self:handleOf(id))
end

---The live entity's one handle (made at its first lookup).
---@param id EntityId
---@return Entity
function Registry:handleOf(id)
    local handle = self.handles[id]
    if not handle then
        handle = Entity(id)
        self.handles[id] = handle
    end
    return handle
end

---Finds an entity by its id, as a number or as the uint64 an engine query returns.
---@param id EntityId|ffi.cdata*
---@return Entity|nil A new handle to the entity, or nil if no entity has this id
function Registry:getEntityById(id)
    id = tonumber(id)
    if self.entities[id] == nil then
        return nil
    end
    return (self:handleOf(id))
end

---The entity, while it exists: from a handle to it or its id (`getEntityById`); nil for nil or an
---entity destroyed.
---@param entityOrId Entity|EntityId|ffi.cdata*|nil
---@return Entity|nil
function Registry:alive(entityOrId)
    if entityOrId == nil then return nil end
    if rawtype(entityOrId) == "table" then return self.entities[entityOrId.id] ~= nil and entityOrId or nil end
    return (self:getEntityById(entityOrId))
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
                local last        = rawlen(dense)
                local lastComp    = dense[last]
                local lastId      = lastComp:getEntityId()
                dense[idx]        = lastComp
                entityMap[lastId] = idx
                dense[last]       = nil
                entityMap[entityId] = nil
            end
            sparse[entityId] = nil
            store.changes = (store.changes or 0) + 1
        end
    end

    self.entities[entityId] = nil
    self.entityCount = self.entityCount - 1
    self.handles[entityId] = nil

    -- Fire lifecycle hooks last: entity is already unreachable through the
    -- registry, so hooks may freely create/destroy other entities.
    for i = 1, #destroyHooks do
        destroyHooks[i]:onDestroy(entityId)
    end

    return true
end

---A count that changes whenever a component of `componentType` is added, replaced or removed (its
---entity destroyed too), and with the registry's clearing: a cache of a component's entities is
---stale once it differs.
---@param componentType any
---@return table|nil storage The store it counts in (another after a clear)
---@return integer changes
function Registry:changesOf(componentType)
    local storage = self.components[componentType]
    return storage, storage and storage.changes or 0
end

---Counts a change made in a component where it is (`changesOf`), for what is remembered of its type.
---@param componentType any
function Registry:noteChange(componentType)
    local storage = self.components[componentType]
    if storage then storage.changes = (storage.changes or 0) + 1 end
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
    childrenComponent:addChild(childEntity)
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

---Adds `component` to `entity`. An entity holds one component per type:
---adding a type it already has replaces the old component for `get`,
---`view` and every other lookup.
---@generic T
---@param entity Entity
---@param component T
---@return T|nil component, or nil when the entity doesn't exist
function Registry:add(entity, component)
    local entityId = entity.id
    local archetype = component:getArchetype()

    local entityComponentIndex = self.entities[entityId]
    if not entityComponentIndex then return nil end
    entityComponentIndex[archetype] = true

    local storage = ensureDenseStorage(self, archetype)
    local sparse = storage.sparse
    local dense = storage.dense
    local entityMap = storage.entityMap

    -- `view` iterates `dense` while `get` reads `sparse`: a replacement takes
    -- over the old component's dense slot so both return the same object.
    -- `rawlen`: the dense array is a sequence, and its length metamethod (`SetLengthMetamethod`)
    -- counts every key, which would make each add cost as much as the store is large.
    local index = entityMap[entityId]
    if index then
        dense[index] = component
    else
        local n = rawlen(dense) + 1
        dense[n] = component
        entityMap[entityId] = n
    end
    storage.changes = (storage.changes or 0) + 1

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
    if not storage or not storage.sparse[entityId] then
        return false
    end

    local sparse = storage.sparse
    local dense = storage.dense
    local entityMap = storage.entityMap

    -- Remove from dense array (swap-remove)
    local index = entityMap[entityId]
    if index then
        local last = rawlen(dense)
        local lastComp = dense[last]
        local lastEntityId = lastComp:getEntityId()
        dense[index] = lastComp
        entityMap[lastEntityId] = index
        dense[last] = nil
        entityMap[entityId] = nil
    end

    sparse[entityId] = nil
    storage.changes = (storage.changes or 0) + 1

    local entityComponentIndex = self.entities[entityId]
    if entityComponentIndex then
        entityComponentIndex[componentType] = nil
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

-- What a `for` loop over entities is given calls once a turn, with its state: plain functions with a table, not closures.
-- LuaJIT can't compile the making of a closure, and such loops are begun all over the frame.
local function nothing() end

local function nextOfType(state)
    local id, comp = next(state.sparse, state.id)
    state.id = id
    if id ~= nil then return state.registry:handleOf(id), comp end
end

-- JIT note: the loop over the other types in `nextOfTypes` breaks off the compiled code of the loop it is called from,
-- so two types and three have a function of their own.
local function nextOfTwo(state)
    local sparse, second = state.sparse, state.second
    local id, comp = next(sparse, state.id)
    while id ~= nil do
        local b = second[id]
        if b ~= nil then
            state.id = id
            return state.registry:handleOf(id), comp, b
        end
        id, comp = next(sparse, id)
    end
end

local function nextOfThree(state)
    local sparse, second, third = state.sparse, state.second, state.third
    local id, comp = next(sparse, state.id)
    while id ~= nil do
        local b = second[id]
        local c = b ~= nil and third[id] or nil
        if c ~= nil then
            state.id = id
            return state.registry:handleOf(id), comp, b, c
        end
        id, comp = next(sparse, id)
    end
end

local function nextOfTypes(state)
    local sparse, others, found, n = state.sparse, state.others, state.found, state.n
    while true do
        local id, comp = next(sparse, state.id)
        state.id = id
        if id == nil then return nil end
        local hasAll = true
        for i = 1, n do
            local c = others[i][id]
            if c == nil then
                hasAll = false
                break
            end
            found[i] = c
        end
        if hasAll then
            return state.registry:handleOf(id), comp, table.unpack(found, 1, n)
        end
    end
end

---@generic T1, T2, T3, T4, T5
---@param ... T1, T2, T3, T4, T5
---@return fun(): Entity, T1, T2, T3, T4, T5
function Registry:iterEntities(...)
    local count = select("#", ...)
    local primary = count > 0 and self.components[(...)]
    if not primary then return nothing end
    local sparse = primary.sparse
    -- One type: its entities, in its storage's order (no coroutine).
    if count == 1 then return nextOfType, { registry = self, sparse = sparse, id = nil } end
    -- More: the entities of the first type that have all the others too.
    if count <= 3 then
        local _, secondType, thirdType = ...
        local b, c = self.components[secondType], count == 3 and self.components[thirdType] or nil
        if not b or count == 3 and not c then return nothing end
        return c and nextOfThree or nextOfTwo,
            { registry = self, sparse = sparse, id = nil, second = b.sparse, third = c and c.sparse }
    end
    local others = {}
    for i = 2, count do
        local store = self.components[(select(i, ...))]
        if not store then return nothing end
        others[i - 1] = store.sparse
    end
    return nextOfTypes, { registry = self, sparse = sparse, id = nil, others = others, n = count - 1, found = {} }
end

-- The next entity of a `view`.
local function nextInView(state)
    local i = state.i + 1
    state.i = i
    if i <= state.n then
        local comp = state.dense[i]
        return state.registry:handleOf(comp:getEntityId()), comp
    end
end

---The entities with a component, for a `for` loop: `for entity, component in Registry:view(Type) do`.
---@generic T
---@param componentType T
---@return fun(state: table|nil): Entity, T
---@return table|nil state what the iterator is called with
function Registry:view(componentType)
    local storage = self.components[componentType]
    if not storage or not storage.dense then return nothing end

    local dense = storage.dense
    return nextInView, { registry = self, dense = dense, i = 0, n = rawlen(dense) }
end

-- Alias
Registry.iterComponentsByType = Registry.view

local NONE = {}

---The components of a type as they are kept, to read only: for a loop over thousands of them each frame, which a
---`view` with a `get` for each would make several times as dear. Each tells its entity by `entityId`.
---@param componentType any
---@return Component[] dense One after the other, as `view` gives them
---@return integer n How many
---@return table<EntityId, Component> sparse The same by their entity's id
function Registry:arraysOf(componentType)
    local storage = self.components[componentType]
    if not storage or not storage.dense then return NONE, 0, NONE end
    return storage.dense, rawlen(storage.dense), storage.sparse
end

---@class EntityList
---@field n integer
---@field entities Entity[]
---@field first Component[]
---@field second Component[]
---@field a integer The first type's count of changes when it was made
---@field b integer The second's

---The entities that have both of two types of components, one after the other in the order `view` gives the first
---type's, kept until a component of one of the types is added or removed (`changesOf`): for a loop, each frame,
---over the few of many that have the second. A list is not changed once made, so a loop may add and
---remove entities; one removed meanwhile is still in the list it goes through.
---@param firstType any
---@param secondType any
---@return integer n How many
---@return Entity[] entities
---@return Component[] first Their components of the first type
---@return Component[] second And of the second
function Registry:listOf(firstType, secondType)
    local a, b = self.components[firstType], self.components[secondType]
    if not a or not b then return 0, NONE, NONE, NONE end
    local ofFirst = self.lists[firstType]
    if not ofFirst then
        ofFirst = {}
        self.lists[firstType] = ofFirst
    end
    local list = ofFirst[secondType]
    if list and list.a == a.changes and list.b == b.changes then
        return list.n, list.entities, list.first, list.second
    end
    local n, entities, first, second = 0, {}, {}, {}
    local dense, others = a.dense, b.sparse
    for i = 1, rawlen(dense) do
        local component = dense[i]
        local id = component.entityId
        local other = others[id]
        if other ~= nil then
            n = n + 1
            entities[n], first[n], second[n] = self:handleOf(id), component, other
        end
    end
    ofFirst[secondType] = { n = n, entities = entities, first = first, second = second, a = a.changes, b = b.changes }
    return n, entities, first, second
end

---@generic T
---@param componentType T
---@param callback fun(entity: Entity, component: T)
function Registry:each(componentType, callback)
    for entity, comp in self:view(componentType) do
        callback(entity, comp)
    end
end

---@return integer count How many entities there are
function Registry:getEntityCount()
    return self.entityCount
end

function Registry:getComponentCount()
    local count = 0
    for _, store in pairs(self.components) do
        count = count + rawlen(store.dense)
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
