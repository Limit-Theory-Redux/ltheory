local Component = require("Core.ECS.Component")

---What rebuilds an entity when a save is loaded: the name of a `SaveArchetypes` archetype (a ship,
---a station), whose recipe recreates the entity's engine side (meshes, rigid body, render) before
---the saved components are set on it. An entity without one is recreated from its saved components
---alone.
---@class ArchetypeComponent: Component
---@field name string
---@overload fun(self: ArchetypeComponent, name: string): ArchetypeComponent subclass internal
---@overload fun(name: string): ArchetypeComponent subclass external
local ArchetypeComponent = Subclass("ArchetypeComponent", Component, function(self, name)
    self:setComponentName("Archetype")
    self.name = name
end)

---@return string
function ArchetypeComponent:getName()
    return self.name
end

return ArchetypeComponent
