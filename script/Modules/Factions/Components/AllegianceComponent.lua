local Component = require("Core.ECS.Component")

---A faction's allegiance: the faction it is sworn to (its liege) and how loyal it is to it, from the
---history (`Shared/History/Seeder`). A liege that holds nothing in the system has no live faction here,
---so only its name is kept. A faction sworn to no one has no allegiance.
---@class AllegianceComponent: Component
---@overload fun(self: AllegianceComponent, liegeId: integer|nil, liegeName: string|nil, loyalty: number): AllegianceComponent subclass internal
---@overload fun(liegeId: integer|nil, liegeName: string|nil, loyalty: number): AllegianceComponent subclass external
local AllegianceComponent = Subclass("AllegianceComponent", Component, function(self, liegeId, liegeName, loyalty)
    self:setComponentName("Allegiance")

    self.liege = liegeId
    self.liegeName = liegeName
    self.loyalty = loyalty or 0.5
end)

---@return integer|nil liegeId The liege's faction entity, when it has one here
function AllegianceComponent:getLiege()
    return self.liege
end

---Binds the liege to its live faction in this system (a system the liege holds stations in).
---@param liegeId integer|nil
function AllegianceComponent:setLiege(liegeId)
    self.liege = liegeId
end

---@return string|nil name The liege's name
function AllegianceComponent:getLiegeName()
    return self.liegeName
end

---@return number loyalty 0..1
function AllegianceComponent:getLoyalty()
    return self.loyalty
end

---@param loyalty number
function AllegianceComponent:setLoyalty(loyalty)
    self.loyalty = math.max(0, math.min(1, loyalty))
end

return AllegianceComponent
