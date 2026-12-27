local Component = require("Core.ECS.Component")

---A ship hired for a job (`Contractors`): an independent's, that works for who hired it. Data only.
---@class ContractorComponent: Component
---@field project integer The `HireShip` project it was hired by: whose, for what and where
---@field spot { x: number, y: number, z: number }|nil Where it parks
---@field state "coming"|"working"|"leaving"
---@field leaveTo { x: number, y: number, z: number }|nil Where it leaves the system
---@field takes integer|nil The folded depot it takes along when it leaves
---@field since number When its state began, simulated seconds
---@overload fun(self: ContractorComponent, spec: table): ContractorComponent subclass internal
---@overload fun(spec: table): ContractorComponent subclass external
local ContractorComponent = Subclass("ContractorComponent", Component, function(self, spec)
    self:setComponentName("Contractor")
    self.project = spec.project or 0
    self.spot = spec.spot
    self.state = "coming"
    self.leaveTo = nil
    self.takes = nil
    self.since = spec.since or 0
end)

return ContractorComponent
