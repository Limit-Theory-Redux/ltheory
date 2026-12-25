local Component = require("Core.ECS.Component")

---Where an entity is while it stands for an item kept in a field rather than in the physics world: the
---field and the item's handle there (its slot and the slot's generation). The item moves with the
---field; the entity only reads it. Once the field has removed the item, or reused its slot, the handle
---is stale and reads nothing.
---
---A field must offer `isCurrent(slot, generation)`, `getPos(slot)` and `getVelocity(slot)` (`ShotField`
---does).
---@class FieldBodyComponent: Component
---@field field ShotField
---@field slot integer
---@field generation integer
---@field radius number How large the item is, in game units
---@overload fun(self: FieldBodyComponent, field: ShotField, slot: integer, generation: integer, radius: number|nil): FieldBodyComponent subclass internal
---@overload fun(field: ShotField, slot: integer, generation: integer, radius: number|nil): FieldBodyComponent subclass external
local FieldBodyComponent = Subclass("FieldBodyComponent", Component, function(self, field, slot, generation, radius)
    self:setComponentName("FieldBody")

    self.field = field
    self.slot = slot
    self.generation = generation
    self.radius = radius or 0
end)

---Whether the item is still in its field.
---@return boolean
function FieldBodyComponent:isCurrent()
    return (self.field:isCurrent(self.slot, self.generation))
end

---Where the item is, or nil once its handle is stale. Written into `out` if given, else into a new
---position.
---@param out Position|nil
---@return Position|nil
function FieldBodyComponent:getPosition(out)
    if not self:isCurrent() then return nil end
    out = out or Position(0, 0, 0)
    self.field:getPos(self.slot, out)
    return out
end

---The item's velocity (game units a second), or nil once its handle is stale. Written into `out` if
---given, else into a new vector.
---@param out Vec3f|nil
---@return Vec3f|nil
function FieldBodyComponent:getVelocity(out)
    if not self:isCurrent() then return nil end
    out = out or Vec3f(0, 0, 0)
    self.field:getVelocity(self.slot, out)
    return out
end

---@return number
function FieldBodyComponent:getRadius()
    return self.radius
end

return FieldBodyComponent
