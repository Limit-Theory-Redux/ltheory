local Component = require("Core.ECS.Component")

---A ship that serves under another than its owner (`Commissions`): the ship of a captain in a realm's service, which
---takes the realm's orders, or one the realm lent to a captain, who has it in their wing.
---@class ServiceComponent: Component
---@field ordersFrom integer Whose orders its captain takes: the realm's leader, or the player for a ship lent to them
---@field wing integer The captain in whose wing it flies
---@overload fun(self: ServiceComponent, ordersFrom: integer, wing: integer): ServiceComponent subclass internal
---@overload fun(ordersFrom: integer, wing: integer): ServiceComponent subclass external
local ServiceComponent = Subclass("ServiceComponent", Component, function(self, ordersFrom, wing)
    self:setComponentName("Service")

    self.ordersFrom = ordersFrom
    self.wing = wing
end)

return ServiceComponent
