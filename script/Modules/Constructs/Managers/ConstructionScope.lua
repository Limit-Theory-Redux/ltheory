---Transaction around one construct build.
---Tracks every entity and rigid body the build creates. commit(metadata)
---returns a handle carrying those resources plus a destroy() that tears the
---whole build down; rollback() is commit's failure path. destroy() detaches
---parent/child links before removing rigid bodies and entities so a build
---never leaves half-registered state behind.
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")

---@param self ConstructionScope
---@param registry? Registry
---@param physicsWorld? Physics
local function initConstructionScope(self, registry, physicsWorld)
    self.registry = registry or Registry
    self.physicsWorld = physicsWorld
    self.entities = {}
    self.entityIds = {}
    self.rigidBodies = {}
    self.rigidBodyIds = {}
    self.root = nil
    self.closed = false
end

---@class (exact) ConstructionScope
---@field registry Registry
---@field physicsWorld Physics|nil
---@field entities Entity[]
---@field entityIds table<EntityId, boolean>
---@field rigidBodies { body: RigidBody, world: Physics|nil }[]
---@field rigidBodyIds table<RigidBody, boolean>
---@field root Entity|nil
---@field closed boolean
---@field committed boolean|nil
---@overload fun(registry?: Registry, physicsWorld?: Physics): ConstructionScope
local ConstructionScope = Class("ConstructionScope", initConstructionScope)

---@param entity Entity
---@param isRoot? boolean
---@return Entity
function ConstructionScope:trackEntity(entity, isRoot)
    assert(entity and entity.id, "construction scope requires an entity")
    if not self.entityIds[entity.id] then
        self.entityIds[entity.id] = true
        table.insert(self.entities, entity)
    end
    if isRoot or not self.root then
        self.root = entity
    end
    return entity
end

---@param body RigidBody
---@param world? Physics
---@return RigidBody
function ConstructionScope:trackRigidBody(body, world)
    assert(body, "construction scope requires a rigid body")
    if not self.rigidBodyIds[body] then
        self.rigidBodyIds[body] = true
        table.insert(self.rigidBodies, {
            body = body,
            world = world or self.physicsWorld,
        })
    end
    return body
end

---@param body RigidBody
---@param world? Physics
---@return RigidBody
function ConstructionScope:addRigidBody(body, world)
    local targetWorld = world or self.physicsWorld
    if targetWorld then
        targetWorld:addRigidBody(body)
    end
    return self:trackRigidBody(body, targetWorld)
end

---@generic T: { root?: Entity, entities?: Entity[], rigidBodies?: { body: RigidBody, world: Physics|nil }[], scope?: ConstructionScope, destroy?: fun(self?: ConstructHandle) }
---@param metadata T
---@return T
function ConstructionScope:commit(metadata)
    assert(not self.closed, "cannot commit a closed construction scope")
    self.committed = true
    local scope = self
    local handle = metadata or {}
    handle.root = handle.root or self.root
    handle.entities = self.entities
    handle.rigidBodies = self.rigidBodies
    handle.scope = self
    handle.destroy = function()
        scope:destroy()
    end
    return handle
end

function ConstructionScope:_detachTrackedRelationships()
    local parentComponent = CoreComponents.Parent
    local childrenComponent = CoreComponents.Children
    for _, entity in ipairs(self.entities) do
        if self.registry:hasEntity(entity) then
            local parent = self.registry:get(entity, parentComponent)
            if parent then
                local parentEntity = parent:getParent()
                if parentEntity and self.registry:hasEntity(parentEntity) then
                    self.registry:detachEntity(parentEntity, entity)
                else
                    self.registry:remove(entity, parentComponent)
                end
            end
        end
    end
    for _, entity in ipairs(self.entities) do
        if self.registry:hasEntity(entity) then
            local children = self.registry:get(entity, childrenComponent)
            if children then
                local snapshot = { table.unpack(children.children) }
                for _, child in ipairs(snapshot) do
                    if self.entityIds[child.id] then
                        self.registry:detachEntity(entity, child)
                    end
                end
            end
        end
    end
end

function ConstructionScope:destroy()
    if self.closed then
        return
    end
    self.closed = true
    for index = #self.rigidBodies, 1, -1 do
        local tracked = self.rigidBodies[index]
        if tracked.world and tracked.body then
            pcall(function()
                tracked.world:removeRigidBody(tracked.body)
            end)
        end
    end
    self:_detachTrackedRelationships()
    for index = #self.entities, 1, -1 do
        local entity = self.entities[index]
        if self.registry:hasEntity(entity) then
            self.registry:destroyEntity(entity, self.registry.DESTROY_MODE.KEEP_CHILDREN)
        end
    end
end

function ConstructionScope:rollback()
    self:destroy()
end

return ConstructionScope
