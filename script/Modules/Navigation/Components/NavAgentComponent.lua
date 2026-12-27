local Component = require("Core.ECS.Component")

---@class NavAgentComponent: Component
---@overload fun(self: NavAgentComponent, slot: integer, revision: integer|nil): NavAgentComponent subclass internal
---@overload fun(slot: integer, revision: integer|nil): NavAgentComponent subclass external
--- The ship's agent in the navigation world: its slot, and the revision of the flight limits
--- (`FlightProfileComponent:getRevision`) it was made with. The component is on the ship while the
--- ship has an order to fly, and the slot may be handed to another agent after it is removed.
local NavAgentComponent = Subclass("NavAgentComponent", Component, function(self, slot, revision)
    self:setComponentName("NavAgent")
    self._slot = slot
    self._limitsRevision = revision or 0
end)

---@return integer
function NavAgentComponent:getSlot() return self._slot end

---@return integer
function NavAgentComponent:getLimitsRevision() return self._limitsRevision end

return NavAgentComponent
