local Component = require("Core.ECS.Component")

---What a ship's running repair modules can do together, and whether they are at it (`RepairSystem`). A ship has it
---while one of them runs (`ShipFit`).
---Design: doc/script/fitting.md
---@class RepairWorkComponent: Component
---@field rate number Health they restore a second, by their own health and the power they get
---@field working boolean Whether they mended since their last turn: they draw power for it
---@field nextAt number|nil When their next turn is, in the system's time; nil before their first
---@field turnAt number|nil When their last one was
---@overload fun(self: RepairWorkComponent, rate: number): RepairWorkComponent subclass internal
---@overload fun(rate: number): RepairWorkComponent subclass external
local RepairWorkComponent = Subclass("RepairWorkComponent", Component, function(self, rate)
    self:setComponentName("RepairWork")
    self.rate = rate
    self.working = false
end)

return RepairWorkComponent
