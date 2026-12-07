local Component = require("Core.ECS.Component")

---A Seek order flies the ship through a point at top speed, braking only as far as `passSpeed` (game
---units a second; infinite for no braking), with no plan: a maneuver's point, moved with
---`Nav.retarget` as the maneuver goes (the revision tells the order system it moved). It never ends
---by itself.
---@class SeekOrderComponent: Component
---@field point Position
---@field passSpeed number
---@field revision integer
---@overload fun(self: SeekOrderComponent, point: Position, passSpeed: number|nil): SeekOrderComponent subclass internal
---@overload fun(point: Position, passSpeed: number|nil): SeekOrderComponent subclass external
local SeekOrderComponent = Subclass("SeekOrderComponent", Component, function(self, point, passSpeed)
    self:setComponentName("SeekOrder")
    assert(point, "a Seek order needs a point")
    self.point = point
    self.passSpeed = passSpeed or math.huge
    self.revision = 1
end)

---@return Position
function SeekOrderComponent:getPoint()
    return self.point
end

---@param point Position
function SeekOrderComponent:setPoint(point)
    self.point = point
    self.revision = self.revision + 1
end

---@return number
function SeekOrderComponent:getPassSpeed()
    return self.passSpeed
end

---@return integer
function SeekOrderComponent:getRevision()
    return self.revision
end

return SeekOrderComponent
