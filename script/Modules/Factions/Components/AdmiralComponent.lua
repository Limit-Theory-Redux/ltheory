local Component = require("Core.ECS.Component")

---The command of a faction's war fleet, on the person who has it (`AdmiralSystem`): a captain of the fleet, who
---leads it from their own ship. It passes to another captain when they lose theirs.
---@class AdmiralComponent: Component
---@field leaderId integer The faction's leader, who owns the fleet and employs them
---@field ships table<integer, number> The fleet: ship id -> its worth in solo hulls
---@field plan string|nil "attack", "defend", "hold" or "withdraw" (`AdmiralPlan`)
---@field targetId integer|nil What the plan is about: a station, a gate or a ship
---@field since number When they took it, in simulated seconds
---@overload fun(self: AdmiralComponent, leaderId: integer): AdmiralComponent subclass internal
---@overload fun(leaderId: integer): AdmiralComponent subclass external
local AdmiralComponent = Subclass("AdmiralComponent", Component, function(self, leaderId)
    self:setComponentName("Admiral")

    self.leaderId = leaderId
    self.ships = {}
    self.plan = nil
    self.targetId = nil
    self.since = 0
end)

return AdmiralComponent
