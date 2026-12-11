local Component = require("Core.ECS.Component")

--- A rock of a belt or ring that is an entity while the player is near it (`AsteroidFieldSystem`):
--- the field it belongs to and its index in the field's asteroid data. The entity comes and goes
--- with the player; what was mined from it is kept on its entry in the field's data, and saved
--- with the field (`celestial.fieldOre`).
---@class FieldRockComponent: Component
---@overload fun(self: FieldRockComponent, field: Entity, index: integer): FieldRockComponent subclass internal
---@overload fun(field: Entity, index: integer): FieldRockComponent subclass external
local FieldRockComponent = Subclass("FieldRockComponent", Component, function(self, field, index)
    self:setComponentName("CelestialFieldRock")
    self.field = field
    self.index = index
end)

---@return Entity field The belt or ring
function FieldRockComponent:getField()
    return self.field
end

---@return integer
function FieldRockComponent:getIndex()
    return self.index
end

return FieldRockComponent
