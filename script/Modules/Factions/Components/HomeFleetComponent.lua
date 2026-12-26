local Component = require("Core.ECS.Component")

---A ship of a faction's home fleet in the system (`HomeFleetSystem`): which of its battle groups it is of.
---@class HomeFleetComponent: Component
---@field group integer Its group's place among the holding's (`CivHomeFleet.groups`)
---@field kind string A key of `ShipKindDefs`
---@overload fun(self: HomeFleetComponent, group: integer, kind: string): HomeFleetComponent subclass internal
---@overload fun(group: integer, kind: string): HomeFleetComponent subclass external
local HomeFleetComponent = Subclass("HomeFleetComponent", Component, function(self, group, kind)
    self:setComponentName("HomeFleet")

    self.group = group
    self.kind = kind
end)

return HomeFleetComponent
