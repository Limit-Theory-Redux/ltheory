local Component = require("Core.ECS.Component")

---A colony's orbital port: the station ships dock at for the colony on the planet below, and how it
---is tied to the surface, by a space elevator or by shuttle lanes (`ColonyPortSystem`).
---@class ColonyPortComponent: Component
---@overload fun(self: ColonyPortComponent, planetId: integer, link: string): ColonyPortComponent subclass internal
---@overload fun(planetId: integer, link: string): ColonyPortComponent subclass external
local ColonyPortComponent = Subclass("ColonyPortComponent", Component, function(self, planetId, link)
    self:setComponentName("ColonyPort")
    self.planet = planetId
    ---"elevator" or "shuttles"
    self.link = link
end)

---@return integer planetId
function ColonyPortComponent:getPlanet()
    return self.planet
end

---@return string link "elevator" or "shuttles"
function ColonyPortComponent:getLink()
    return self.link
end

return ColonyPortComponent
