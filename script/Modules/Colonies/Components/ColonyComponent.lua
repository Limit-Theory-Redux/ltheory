local Component = require("Core.ECS.Component")

---The colony a port serves: the people on the planet below, from the history (`LayoutColony`). Its size
---sets what the port's market asks for (`ColonyPortSystem:settle`).
---@class ColonyComponent: Component
---@overload fun(self: ColonyComponent, world: integer, people: number, size: string, founded: number): ColonyComponent subclass internal
---@overload fun(world: integer, people: number, size: string, founded: number): ColonyComponent subclass external
local ColonyComponent = Subclass("ColonyComponent", Component, function(self, world, people, size, founded)
    self:setComponentName("Colony")
    self.world = world or 1
    self.people = people or 0
    ---"outpost", "settlement" or "city"
    self.size = size or "settlement"
    self.founded = founded or 0
end)

---@return integer world The system's world it is on, 1 the most habitable
function ColonyComponent:getWorld()
    return self.world
end

---@return number people Millions
function ColonyComponent:getPeople()
    return self.people
end

---@return string size "outpost", "settlement" or "city"
function ColonyComponent:getSize()
    return self.size
end

---@return number year The history's year it was founded
function ColonyComponent:getFounded()
    return self.founded
end

return ColonyComponent
