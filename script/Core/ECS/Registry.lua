local ChildrenComponent = require("Modules.Core.Components.ChildrenComponent")
local ParentComponent   = require("Modules.Core.Components.ParentComponent")
local NameComponent     = require("Modules.Core.Components.NameComponent")

-- Entity and Registry are so tightly coupled that they need to be defined together in the same file.

---@alias EntityId uint64 a Guid: boxed 64-bit cdata, not a Lua number

--- A non-owning handle to an entity in the ECS.
---@class (exact) Entity
---@field id EntityId
---@field stationArchetype string|nil
---@field isTradeHub boolean|nil
---@field lunarMineral integer|nil the moon mineral a lunar operation supplies it with (a capital's trade hub: LunarOps)
---@field isHideout boolean|nil
---@field systemHostility integer|nil
---@field systemRuleset string|nil
---@field _baseRenderMeshes MeshWithMaterial[]|nil
---@field turretHandles WeaponMount[]|nil
---@field turrets WeaponMount[]|nil
---@field turretHardpoints StationTurretHardpoint[]|nil
---@field weaponBattery WeaponBattery|nil
---@field marketRefreshedAt number|nil
---@field new fun(id: EntityId): Entity
---@field Create fun(name: string, ...: Component): Entity
---@field is fun(...): boolean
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
---@type table<EntityId, Entity>
local handles = setmetatable({}, { __mode = "v" })
---@type fun(id: EntityId): Entity
local newHandle = Entity.new
---@param id EntityId
---@return Entity
function Entity.new(id)
    local handle = handles[id]
    if handle then return handle end
    handle = newHandle(id)
    handles[id] = handle
    return handle
end

---@class (exact) ComponentStorage
---@field sparse table<EntityId, Component>
---@field dense  Component[]
---@field entityMap table<EntityId, integer>  -- entityId -> dense index

---@alias ComponentType unknown

---@class (exact) Registry
---@field entities table<EntityId, table<ComponentType, true>>
---@field components table<ComponentType, ComponentStorage>
---@field DESTROY_MODE { KEEP_CHILDREN: integer, DESTROY_CHILDREN: integer }
---@field iterComponentsByType fun(self: Registry, componentType: ComponentType): (fun(): Entity, Component)
---@field Instance Registry
---@field EntityType Entity|(fun(self: Entity, id: EntityId): Entity)|(fun(id: EntityId): Entity)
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
---@param ... Component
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
---@param v TableVal|nil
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
    -- resources (Mesh/Tex2D engine cdata - which the Lua GC does not finalize)
    -- declare `onDestroy(self, entityId)` for deterministic release. Fired
    -- after full teardown below.
    ---@type Component[]
    local destroyHooks = {}
    for componentArchetype in pairs(entityComponentIndex --[[@as table<TableVal, true>]]) do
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

    for componentArchetype in pairs(entityComponentIndex --[[@as table<TableVal, true>]]) do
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

---@param self Registry
---@param componentType table<string, unknown>
---@return ComponentStorage
local function ensureDenseStorage(self, componentType)
    local storage = self.components[componentType]
    if not storage then
        storage = { sparse = {}, dense = {}, entityMap = {} }
        self.components[componentType] = storage
        SetLengthMetamethod(storage.sparse)
        -- storage.dense is a contiguous 1-indexed array (mutated only via
        -- table.insert / swap-remove), so native `#storage.dense` is exact and
        -- JIT-compilable. Attaching SetLengthMetamethod here makes `#dense`
        -- run an O(N) pairs() scan under LUA52COMPAT (mlua luajit52 / CI),
        -- turning iteration into O(N^2) and aborting LuaJIT traces.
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

--- Attach a component to an entity. If the entity already has a component of
--- the same type, it is replaced in place so every lookup (`get`, `view`, `each`)
--- returns the new instance.
---@generic T: Component
---@param entity Entity
---@param component T
---@return T|nil
function Registry:add(entity, component)
    local entityId = entity.id
    -- A component class given where an instance belongs (`add(Empty)` for
    -- `add(Empty())`): made into one, as was meant
    local inst = component
    if rawtype(inst) == "table" and rawget(inst --[[@as table<string, TableVal>]], "__type") == inst then
        inst = (inst --[[@as fun(): Component]])()
    end
    local archetype = classOf(inst)
    if not archetype then
        error(string.format("Registry:add: %s is not a component (an instance of a component class)",
            typeName(inst)), 2)
    end

    local entityComponentIndex = self.entities[entityId]
    if not entityComponentIndex then return nil end
    entityComponentIndex[archetype] = true

    local storage = ensureDenseStorage(self, archetype)
    local sparse = storage.sparse
    local dense = storage.dense
    local entityMap = storage.entityMap

    local index = entityMap[entityId]
    if index then
        dense[index] = inst
    else
        table.insert(dense, inst)
        entityMap[entityId] = #dense
    end

    sparse[entityId] = inst
    inst:setEntityId(entityId)
    return inst
end

---@generic T
---@param entity Entity
---@param componentType T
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

---@generic T
---@param entity Entity
---@param componentType T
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
    for componentType in pairs(entityComponentIndex --[[@as table<TableVal, true>]]) do
        local comp = self.components[componentType]
        if comp then
            table.insert(components, comp.sparse[entity.id])
        end
    end
    return Iterator(components)
end

local function noopIterator() end

local unpackTable = table.unpack or unpack

---@generic T1, T2, T3, T4, T5
---@param t1? T1
---@param t2? T2
---@param t3? T3
---@param t4? T4
---@param t5? T5
---@param ... ComponentType
---@return fun(): Entity, T1, T2, T3, T4, T5
function Registry:iterEntities(t1, t2, t3, t4, t5, ...)
    if t1 == nil then
        return noopIterator
    end

    if t2 == nil then
        return self:view(t1)
    end

    local storages = self.components

    if t3 == nil then
        local s1, s2 = storages[t1], storages[t2]
        if not s1 or not s2 or not s1.dense or not s2.dense then
            return noopIterator
        end
        local d1, d2 = s1.dense, s2.dense
        local len1, len2 = #d1, #d2
        if len1 == 0 or len2 == 0 then
            return noopIterator
        end

        if len1 <= len2 then
            local sp2 = s2.sparse
            local i = len1 + 1
            local function step()
                i = i - 1
                local len = #d1
                if i > len then i = len end
                if i < 1 then return nil end
                local c1 = d1[i]
                local id = c1:getEntityId()
                local c2 = sp2[id]
                if c2 then
                    return Entity(id), c1, c2
                end
                return step()
            end
            return step
        else
            local sp1 = s1.sparse
            local i = len2 + 1
            local function step()
                i = i - 1
                local len = #d2
                if i > len then i = len end
                if i < 1 then return nil end
                local c2 = d2[i]
                local id = c2:getEntityId()
                local c1 = sp1[id]
                if c1 then
                    return Entity(id), c1, c2
                end
                return step()
            end
            return step
        end
    end

    if t4 == nil then
        local s1, s2, s3 = storages[t1], storages[t2], storages[t3]
        if not s1 or not s2 or not s3 or not s1.dense or not s2.dense or not s3.dense then
            return noopIterator
        end
        local d1, d2, d3 = s1.dense, s2.dense, s3.dense
        local len1, len2, len3 = #d1, #d2, #d3
        if len1 == 0 or len2 == 0 or len3 == 0 then
            return noopIterator
        end

        local dense, minLen = d1, len1
        if len2 < minLen then dense, minLen = d2, len2 end
        if len3 < minLen then dense, minLen = d3, len3 end

        local sp1, sp2, sp3 = s1.sparse, s2.sparse, s3.sparse
        local i = minLen + 1
        local function step()
            i = i - 1
            local len = #dense
            if i > len then i = len end
            if i < 1 then return nil end
            local id = dense[i]:getEntityId()
            local c1 = sp1[id]
            if c1 then
                local c2 = sp2[id]
                if c2 then
                    local c3 = sp3[id]
                    if c3 then
                        return Entity(id), c1, c2, c3
                    end
                end
            end
            return step()
        end
        return step
    end

    if t5 == nil then
        local s1, s2, s3, s4 = storages[t1], storages[t2], storages[t3], storages[t4]
        if not s1 or not s2 or not s3 or not s4
            or not s1.dense or not s2.dense or not s3.dense or not s4.dense then
            return noopIterator
        end
        local d1, d2, d3, d4 = s1.dense, s2.dense, s3.dense, s4.dense
        local len1, len2, len3, len4 = #d1, #d2, #d3, #d4
        if len1 == 0 or len2 == 0 or len3 == 0 or len4 == 0 then
            return noopIterator
        end

        local dense, minLen = d1, len1
        if len2 < minLen then dense, minLen = d2, len2 end
        if len3 < minLen then dense, minLen = d3, len3 end
        if len4 < minLen then dense, minLen = d4, len4 end

        local sp1, sp2, sp3, sp4 = s1.sparse, s2.sparse, s3.sparse, s4.sparse
        local i = minLen + 1
        local function step()
            i = i - 1
            local len = #dense
            if i > len then i = len end
            if i < 1 then return nil end
            local id = dense[i]:getEntityId()
            local c1 = sp1[id]
            if c1 then
                local c2 = sp2[id]
                if c2 then
                    local c3 = sp3[id]
                    if c3 then
                        local c4 = sp4[id]
                        if c4 then
                            return Entity(id), c1, c2, c3, c4
                        end
                    end
                end
            end
            return step()
        end
        return step
    end

    local extraCount = select("#", ...)
    if extraCount == 0 then
        local s1, s2, s3, s4, s5 = storages[t1], storages[t2], storages[t3], storages[t4], storages[t5]
        if not s1 or not s2 or not s3 or not s4 or not s5
            or not s1.dense or not s2.dense or not s3.dense or not s4.dense or not s5.dense then
            return noopIterator
        end
        local d1, d2, d3, d4, d5 = s1.dense, s2.dense, s3.dense, s4.dense, s5.dense
        local len1, len2, len3, len4, len5 = #d1, #d2, #d3, #d4, #d5
        if len1 == 0 or len2 == 0 or len3 == 0 or len4 == 0 or len5 == 0 then
            return noopIterator
        end

        local dense, minLen = d1, len1
        if len2 < minLen then dense, minLen = d2, len2 end
        if len3 < minLen then dense, minLen = d3, len3 end
        if len4 < minLen then dense, minLen = d4, len4 end
        if len5 < minLen then dense, minLen = d5, len5 end

        local sp1, sp2, sp3, sp4, sp5 = s1.sparse, s2.sparse, s3.sparse, s4.sparse, s5.sparse
        local i = minLen + 1
        local function step()
            i = i - 1
            local len = #dense
            if i > len then i = len end
            if i < 1 then return nil end
            local id = dense[i]:getEntityId()
            local c1 = sp1[id]
            if c1 then
                local c2 = sp2[id]
                if c2 then
                    local c3 = sp3[id]
                    if c3 then
                        local c4 = sp4[id]
                        if c4 then
                            local c5 = sp5[id]
                            if c5 then
                                return Entity(id), c1, c2, c3, c4, c5
                            end
                        end
                    end
                end
            end
            return step()
        end
        return step
    end

    -- General fallback for 6+ component queries: dense backwards scan,
    -- no coroutine, no pairs, and a single iterator-scoped result buffer.
    local n = 5 + (extraCount --[[@as integer]])
    local types = { t1, t2, t3, t4, t5, ... }
    ---@type table<EntityId, Component>[]
    local sparses = {}
    ---@type Component[]
    local dense
    local minLen = math.huge
    for k = 1, n do
        local s = storages[types[k]]
        if not s or not s.dense then
            return noopIterator
        end
        local d = s.dense
        local dLen = #d
        if dLen == 0 then
            return noopIterator
        end
        sparses[k] = s.sparse
        if dLen < minLen then
            dense = d
            minLen = dLen
        end
    end

    ---@type Component[]
    local results = {}
    local i = minLen + 1
    local function step()
        i = i - 1
        local len = #dense
        if i > len then i = len end
        if i < 1 then return nil end
        local id = dense[i]:getEntityId()
        local matched = true
        for k = 1, n do
            local comp = sparses[k][id]
            if not comp then
                matched = false
                break
            end
            results[k] = comp
        end
        if matched then
            return Entity(id), unpackTable(results, 1, n)
        end
        return step()
    end
    return step
end

---@generic T
---@param componentType T
---@return fun(): Entity, T
function Registry:view(componentType)
    local storage = self.components[componentType]
    if not storage or not storage.dense or #storage.dense == 0 then
        return noopIterator
    end

    local dense = storage.dense
    local i = #dense + 1

    return function()
        i = i - 1
        local len = #dense
        if i > len then
            i = len
        end
        if i >= 1 then
            local comp = dense[i]
            return Entity(comp:getEntityId()), comp
        end
    end
end

-- Alias
Registry.iterComponentsByType = Registry.view

---@generic T: Component
---@param componentType T
---@param callback fun(entity: Entity, component: T)
function Registry:each(componentType, callback)
    ---@type fun(): Entity|nil, Component|nil
    local iter = self:view(componentType)
    for entity, comp in iter do
        callback(entity, comp)
    end
end

---@return integer
function Registry:getEntityCount()
    return #self.entities
end

---@return integer
function Registry:getComponentCount()
    local count = 0
    for _, store in pairs(self.components --[[@as table<TableVal, ComponentStorage>]]) do
        count = count + #store.dense
    end
    return count
end

---@param entity Entity
function Registry:printHierarchy(entity)
    ---@param ent Entity
    ---@param prefix string
    ---@param isLast boolean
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
