local Component = require("Core.ECS.Component")

---The doctrine a ship fights by when it has one of its own (a bomber's), apart from its size class
---(`CombatTacticsSystem:doctrineOf`). It stays with the ship between fights, while its
---`CombatTacticsComponent` comes and goes with each fighting job.
---@class DoctrineComponent: Component
---@field doctrine string A doctrine of `CombatDoctrineDefs`
---@overload fun(self: DoctrineComponent, doctrine: string): DoctrineComponent subclass internal
---@overload fun(doctrine: string): DoctrineComponent subclass external
local DoctrineComponent = Subclass("DoctrineComponent", Component, function(self, doctrine)
    self:setComponentName("Doctrine")

    self.doctrine = doctrine
end)

---@return string
function DoctrineComponent:getDoctrine()
    return self.doctrine
end

return DoctrineComponent
