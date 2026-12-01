local Component = require("Core.ECS.Component")

---@class LayoutPlace
---@field planet integer Index of the star system's planet the place is by (1 is the first)
---@field angleDeg number In the planet's equatorial plane
---@field radii number From the planet's centre, in planet radii
---@field heightRadii number Over the equatorial plane, in planet radii

---@class LayoutStation: LayoutPlace
---@field kind string A key of `StationEconomyDefs`

---@class LayoutFaction
---@field type integer An `Enums.FactionType`
---@field seed integer Names the faction and its captains
---@field stations LayoutStation[]
---@field haulers integer
---@field miners integer
---@field fighters integer
---@field credits integer|nil Its leader's credits at the start (a history's seeding sets them)

---@class LayoutOreField: LayoutPlace
---@field count integer Rocks
---@field item ItemDefinition|nil The ore its rocks yield (iron ore without one)

---@class EconomyLayout
---@field factions LayoutFaction[]
---@field oreFields LayoutOreField[]
---@field marauders { pirates: integer, place: LayoutPlace }|nil
---@field independents { kind: string, seed: integer }[]|nil Ships their own captains own, of no faction

---A star system's economy as its generation planned it (`EconomyPlanner`): data only, built into the
---scene by `SpawnerSystem:populate`.
---@class EconomyLayoutComponent: Component
---@overload fun(self: EconomyLayoutComponent, layout: EconomyLayout): EconomyLayoutComponent subclass internal
---@overload fun(layout: EconomyLayout): EconomyLayoutComponent subclass external
local EconomyLayoutComponent = Subclass("EconomyLayoutComponent", Component, function(self, layout)
    self:setComponentName("EconomyLayout")

    self.layout = layout
end)

---@return EconomyLayout
function EconomyLayoutComponent:getLayout()
    return self.layout
end

---Replaces the planned economy (a history's seeding does, before the spawner populates it).
---@param layout EconomyLayout
function EconomyLayoutComponent:setLayout(layout)
    self.layout = layout
end

return EconomyLayoutComponent
