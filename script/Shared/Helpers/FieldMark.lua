---A contact with no rigid body, an item kept in a field (a missile in flight: `FieldBodyComponent`), as
---weapons see a target's body: where it is and how fast it goes, read from its item at each call, the
---radius it is struck within, no turn and no spin. Batteries key their targets by body, so a contact
---keeps one mark while it is a target. Once its item has left the field the mark stays where the item
---was last read, at rest.
---
---Weapons tell a mark from a `RigidBody` by `FieldMark.is`.
---@class FieldMark
---@field fieldBody FieldBodyComponent
---@field radius number
---@overload fun(self: FieldMark, fieldBody: FieldBodyComponent): FieldMark class internal
---@overload fun(fieldBody: FieldBodyComponent): FieldMark class external
local FieldMark = Class("FieldMark", function(self, fieldBody)
    self.fieldBody = fieldBody
    self.radius = fieldBody:getRadius()
    self.position = Position(0, 0, 0)
    self.velocity = Vec3f(0, 0, 0)
    self:read()
end)

FieldMark.isFieldMark = true

---Whether `value` is a mark (not a `RigidBody`, cdata). (`type` names a class instance by its class: the
---built-in `rawtype` says "table".)
---@param value any
---@return boolean
function FieldMark.is(value)
    return rawtype(value) == "table" and value.isFieldMark == true
end

---Reads its item again, if it is still in its field.
function FieldMark:read()
    local fieldBody = self.fieldBody
    if fieldBody:isCurrent() then
        fieldBody:getPosition(self.position)
        fieldBody:getVelocity(self.velocity)
    else
        self.velocity.x, self.velocity.y, self.velocity.z = 0, 0, 0
    end
end

---Whether its item is still in its field.
---@return boolean
function FieldMark:isCurrent()
    return self.fieldBody:isCurrent()
end

---Where its item is now: written into `out` if given, else into a new position (a caller may keep it).
---@param out Position|nil
---@return Position
function FieldMark:getPos(out)
    self:read()
    local p = self.position
    if out then
        out.x, out.y, out.z = p.x, p.y, p.z
        return out
    end
    return (Position(p.x, p.y, p.z))
end

---How fast its item goes now (game units a second): written into `out` if given, else into a new vector.
---@param out Vec3f|nil
---@return Vec3f
function FieldMark:getVelocity(out)
    self:read()
    local v = self.velocity
    if out then
        out.x, out.y, out.z = v.x, v.y, v.z
        return out
    end
    return (Vec3f(v.x, v.y, v.z))
end

---@param out Quat|nil Written to if given, else a new one is returned
---@return Quat
function FieldMark:getRot(out)
    if out then
        out.x, out.y, out.z, out.w = 0, 0, 0, 1
        return out
    end
    return Quat.Identity()
end

---@return number
function FieldMark:getScale()
    return 1
end

---@return number
function FieldMark:getBoundingRadius()
    return self.radius
end

return FieldMark
