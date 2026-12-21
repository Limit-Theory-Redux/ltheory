# Introduction to the Meridian Entity Component System

## Basics

### General Promise

The Entity Component System (ECS) is an architectural pattern commonly used in game development and data-driven applications. It emphasizes composition over inheritance, providing flexibility, scalability, and performance benefits. This guide will walk you through the core concepts of ECS.

ECS is a design pattern that separates data (components) from behavior (systems), making it easier to manage complex applications. It consists of three main parts:

**Entities**: Unique identifiers representing objects or concepts in the system.

**Components**: Data containers that define the properties or state of an entity.

**Systems**: Logic that operates on entities with specific components.

This separation ensures that data is not tied to behavior, enabling high modularity and reusability.

In Meridian all entities & components are stored in the Registry. This allows us to use one single access point to all relevant objects in the game. E.g. this also helps when you only want to access components of a specific type. You gain performance by not requesting all entities with all their components at once but rather accessing the components you want directly from the storage.

### Modules

See [modules documentation](modules.md).

### Entities

An entity is a unique identifier that acts as a container for components. It does not have any data or behavior on its own. Think of entities as empty shells that become meaningful when associated with components.

In Meridian entity definition files operate a little bit (but not quite) like blueprints which you might know from other game engines.

Entity definitions are created as functions that return an Entity instance with the appropriate components.

Here is how you create a simple entity:

```lua
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")
local Physics = require("Modules.Physics.Components")

---@param definition ItemDefinition
---@param quantity number
---@return Entity
return function(definition, quantity)
    return Entity.Create(
        definition.name,
        Physics.Mass(definition.mass),
        Economy.Quantity(quantity)
    )
end
```

As you can see, first the Entity module is imported, followed by the relevant component modules. `Entity.Create` constructs an entity with the specified components.

### Components

Components are plain data structures that define the properties or state of an entity. They are small and focused on a single responsibility. By attaching different combinations of components to entities, you can represent diverse behaviors and characteristics.

They hold minimal game logic, only the most basic data related methods should be provided. Everything else should be defined in a system that handles the specific data.

Here's how you define a component from the component class:

```lua
local Component = require("Core.ECS.Component")

---@class NameComponent: Component
---@overload fun(self: NameComponent, name: string): NameComponent subclass internal
---@overload fun(name: string|nil): NameComponent subclass external
local NameComponent = Subclass("NameComponent", Component, function(self, name)
    self:setComponentName("NameComponent")

    self:setName(name)
end)

---@param name string
function NameComponent:setName(name)
    self.name = name
end

---@return string
function NameComponent:getName()
    return self.name
end

return NameComponent
```

As you can see a component is very simple in logic. It only provides the necessary data operation methods, usually getters and setters.

An entity holds at most one component of each type. Re-adding a component of a type the entity already has replaces the previous instance across all lookups (`entity:get`, `Registry:get`, `Registry:view`, and `Registry:each`).

### Systems

Systems contain the logic that processes entities with specific components. They query entities with a particular set of components, perform operations on their data, and update the system’s state as necessary.

Let's have a deeper look at an active system: `SensorSystem` (`script/Modules/Sensors/Systems/SensorSystem.lua`).

#### First, the system imports `Registry`, the component modules it reads, and any domain helpers:

```lua
local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local SensorComponents    = require("Modules.Sensors.Components")
local SensorModel         = require("Modules.Sensors.SensorModel")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class SensorSystem
local SensorSystem = {}

-- Module-level scratch list and entry pool for `SensorSystem:update`, reused tick to tick.
---@type { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
local signaturePool = {}
---@type { entity: Entity, signature: SensorSignatureComponent, pos: Position }[]
local signaturesScratch = {}
```

Notice the module-level scratch tables (`signaturePool` and `signaturesScratch`). Reusing tables across ticks avoids per-frame garbage collection in hot systems.

#### Helper methods read specific components from an entity with `entity:get(...)`:

```lua
--- The position of an entity: its rigid body's, or its transform's.
---@param entity Entity
---@return Position|nil
function SensorSystem:positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then return rb:getPos() end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getPos() or nil
end
```

This keeps component access explicit and lets a system work with any entity that carries the required components (for example, either a `PhysicsComponents.RigidBody` or a `PhysicsComponents.Transform`), without caring what kind of ship, station, or planet the entity is.

#### In `update(dt)`, the system queries the `Registry` with `Registry:view(...)`:

Instead of iterating over every entity in the world and checking whether it has a component, `Registry:view(ComponentType)` yields only the `(entity, component)` pairs that carry that component.

```lua
---@param dt number seconds
function SensorSystem:update(dt)
    local count = 0
    for entity, signature in Registry:view(SensorComponents.SensorSignature) do
        ---@cast signature SensorSignatureComponent
        if signature:getRadius() == nil then
            signature:setRadius(self:radiusOf(entity))
        end
        SensorModel.stepObjectHeat(signature:getObject(), dt)
        local pos = self:positionOf(entity)
        if pos then
            count = count + 1
            local entry = signaturePool[count]
            if not entry then
                entry = { entity = entity, signature = signature, pos = pos }
                signaturePool[count] = entry
            else
                entry.entity = entity
                entry.signature = signature
                entry.pos = pos
            end
            signaturesScratch[count] = entry
        end
    end
    for i = #signaturesScratch, count + 1, -1 do
        signaturesScratch[i] = nil
    end

    for entity, sensor in Registry:view(SensorComponents.Sensor) do
        ---@cast sensor SensorComponent
        self:updateSensor(entity, sensor, signaturesScratch, dt)
    end

    -- Clear references so destroyed entities are not retained between ticks.
    for i = count, 1, -1 do
        local entry = signaturesScratch[i]
        if entry then
            rawset(entry, "entity", nil)
            rawset(entry, "signature", nil)
            rawset(entry, "pos", nil)
        end
        signaturesScratch[i] = nil
    end
end
```

A few conventions shown here are worth following in your own systems:
- Add `---@cast <var> <ComponentType>` inside `Registry:view` loops so the Lua Language Server knows the concrete component type and can type-check method calls.
- Keep pure math and simulation rules in a dedicated module (`SensorModel`) separate from ECS plumbing, so the model can be tested without a full scene.
- Clear pooled entity references at the end of the tick so destroyed entities are not kept alive by scratch tables.

#### Delegating per-entity updates and managing entity lifecycles:

`SensorSystem:updateSensor` uses the `SensorComponent` state and `SensorModel` to evaluate readings, fire pulses, and remember where each contact was last seen:

```lua
if pulse or changed or retarget or not sensor:getReadings() or sensor.pendingDt >= evaluateEvery() then
    if pulse then
        SensorModel.firePulse(state)
        sensor:clearPulseRequest()
    end
    local readings = SensorModel.evaluate(state)
    SensorModel.step(state, readings, sensor.pendingDt)
    sensor:setReadings(readings)
    sensor.pendingDt = 0
    sensor.evaluatedTarget = state.target
end
```

When a system creates or destroys entities at runtime, it does so through the entity factory and `Registry:destroyEntity`. For example, `LootSystem` (`script/Modules/Economy/Systems/LootSystem.lua`) spawns cargo canisters using `PhysicalEntity(...)` with `PhysicsComponents.RigidBody` and `Rendering` components, and removes them cleanly when collected or expired:

```lua
function LootSystem.destroyEntity(canister)
    if LootSystem.world and canister.inWorld then
        LootSystem.world:removeRigidBody(canister.body)
    end
    if canister.entity and canister.entity:isValid() then
        Registry:destroyEntity(canister.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
end
```

Always check `entity:isValid()` before destroying an entity, and clean up any external engine handles (such as physics rigid bodies in the `Physics` world) alongside `Registry:destroyEntity`, which removes the entity and all of its attached components from the `Registry`.
