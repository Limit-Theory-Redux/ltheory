local Component = require("Core.ECS.Component")

---A ship hired for a job (`Contractors`): an independent's, whose drones count for who hired it while it works.
---Data only.
---@class ContractorComponent: Component
---@field job string A key of `Contractors.Jobs`
---@field employer integer Who hired it (entity id): an account's owner, as a site's owner is
---@field work integer The entity it was hired for: a building site
---@field beside integer The station or site it parks at
---@field spot { x: number, y: number, z: number }|nil Where it parks
---@field state "coming"|"working"|"leaving"
---@field leaveTo { x: number, y: number, z: number }|nil Where it leaves the system
---@field since number When its state began, simulated seconds
---@overload fun(self: ContractorComponent, spec: table): ContractorComponent subclass internal
---@overload fun(spec: table): ContractorComponent subclass external
local ContractorComponent = Subclass("ContractorComponent", Component, function(self, spec)
    self:setComponentName("Contractor")
    self.job = spec.job or "build"
    self.employer = spec.employer or 0
    self.work = spec.work or 0
    self.beside = spec.beside or 0
    self.spot = spec.spot
    self.state = "coming"
    self.leaveTo = nil
    self.since = spec.since or 0
end)

return ContractorComponent
