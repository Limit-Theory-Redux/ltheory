local Component = require("Core.ECS.Component")

---A colony's orbital port: the station ships dock at for the colony on the planet below, tied to the
---surface by shuttle lanes (`ColonyPortSystem`).
---@class ColonyPortComponent: Component
---@overload fun(self: ColonyPortComponent, planetId: integer): ColonyPortComponent subclass internal
---@overload fun(planetId: integer): ColonyPortComponent subclass external
local ColonyPortComponent = Subclass("ColonyPortComponent", Component, function(self, planetId)
    self:setComponentName("ColonyPort")
    self.planet = planetId
end)

---@return integer planetId
function ColonyPortComponent:getPlanet()
    return self.planet
end

return ColonyPortComponent
