local Component = require("Core.ECS.Component")
local Registry = require("Core.ECS.Registry")

---@class OwnershipComponent: Component
---@overload fun(self: OwnershipComponent, playerId: integer|nil): OwnershipComponent subclass internal
---@overload fun(playerId: integer|nil): OwnershipComponent subclass external
local OwnershipComponent = Subclass("OwnershipComponent", Component, function(self, playerId)
    self:setComponentName("EconomyOwnership")

    self.owner = playerId
end)

---Gives it another owner, and counts that as a change of the ownerships (`Registry:changesOf`).
---@param playerId integer|nil
function OwnershipComponent:setOwner(playerId)
    self.owner = playerId
    Registry:noteChange(OwnershipComponent)
end

---@return integer playerId
function OwnershipComponent:getOwner()
    return self.owner
end

return OwnershipComponent
