local Component = require("Core.ECS.Component")

---A drone in flight (`DroneSystem`): its carrier, what it does, and the navigation order it flies.
---@class DroneComponent: Component
---@field carrierId integer The carrier's entity id
---@field kind string A `DroneKindDefs` key
---@field slot integer Its place round the carrier while it escorts, and its pick among the targets
---@field state string "launch", "escort", "engage" or "return"
---@field targetId integer|nil Entity id of the hostile it engages
---@field order Entity|nil Its navigation order
---@field orderFor string|nil What the order is for: the state and target it was given for
---@field launchedAt number
---@field nextThinkAt number
---@field handle table Its construct (`ConstructManager`), destroyed with it
---@field battery WeaponBattery|nil Its guns
---@field team string|nil The weapons team it flies for, its carrier's
---@overload fun(self: DroneComponent, spec: table): DroneComponent subclass internal
---@overload fun(spec: table): DroneComponent subclass external
local DroneComponent = Subclass("DroneComponent", Component, function(self, spec)
    self:setComponentName("Drone")
    self.carrierId = spec.carrierId
    self.kind = spec.kind
    self.slot = spec.slot or 0
    self.state = "launch"
    self.targetId = nil
    self.order = nil
    self.orderFor = nil
    self.launchedAt = spec.launchedAt or 0
    self.nextThinkAt = 0
    self.handle = spec.handle
    self.battery = spec.battery
    self.team = spec.team
end)

---@return string
function DroneComponent:getState()
    return self.state
end

return DroneComponent
