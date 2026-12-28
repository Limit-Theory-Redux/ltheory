local Component = require("Core.ECS.Component")
local Registry = require("Core.ECS.Registry")

---Makes a player a member of a faction. A ship or a station belongs to its owner's faction (its
---`OwnershipComponent`), so only players carry this.
---@class FactionMembershipComponent: Component
---@overload fun(self: FactionMembershipComponent, factionId: integer): FactionMembershipComponent subclass internal
---@overload fun(factionId: integer): FactionMembershipComponent subclass external
local FactionMembershipComponent = Subclass("FactionMembershipComponent", Component, function(self, factionId)
    self:setComponentName("FactionMembership")

    self.faction = factionId
end)

---@return integer factionId
function FactionMembershipComponent:getFaction()
    return self.faction
end

---Moves the player to another faction, and counts that as a change of the memberships (`Registry:changesOf`).
---@param factionId integer
function FactionMembershipComponent:setFaction(factionId)
    self.faction = factionId
    Registry:noteChange(FactionMembershipComponent)
end

return FactionMembershipComponent
