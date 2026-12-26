local Component = require("Core.ECS.Component")

---@class LayoutPlace
---@field planet integer Index of the star system's planet the place is by (1 is the first)
---@field angleDeg number In the planet's equatorial plane
---@field radii number From the planet's centre, in planet radii
---@field heightRadii number Over the equatorial plane, in planet radii

---@class LayoutStation: LayoutPlace
---@field kind string A key of `StationEconomyDefs`
---@field colony LayoutColony|nil The colony a colony station is the port of (a history's seeding gives it)
---@field name string|nil Its own name (its faction's founder's, in a history); its kind's with a number without one
---@field legend integer|nil The history's legend it is named for
---@field size integer|nil How many times its template's size it starts at (the industry rules'
---`moduleSize`); 1 without one

---A colony on a planet: a history's (`CivColony`), as seeded.
---@class LayoutColony
---@field world integer Its world, 1 the system's most habitable planet
---@field people number Millions
---@field size string "outpost", "settlement" or "city"
---@field founded number The history's year it was founded

---@class LayoutFaction
---@field type integer An `Enums.FactionType`
---@field seed integer Names the faction and its captains
---@field stations LayoutStation[]
---@field haulers integer
---@field miners integer
---@field fighters integer
---@field bigShips table<string, integer>|nil Big working ships by kind (`ShipKindDefs`' big kinds)
---@field warships { kind: string, count: integer }[]|nil Its war fleet here (a history's at war), the largest first
---@field groups table[]|nil Its home fleet here: { id, slot, ships } each (`HomeFleets.split`)
---@field credits integer|nil Its leader's credits at the start (a history's seeding sets them)
---@field name string|nil Its name (a history's faction's); drawn from its seed without one
---@field history integer|nil The history's faction it is (`CivFaction.id`)
---@field defenseShare number|nil The share of its earnings its defense budget starts at (a history's)
---@field place LayoutPlace|nil Where its ships gather when it has no stations
---@field recipes table<string, string>|nil Alternate recipes its stations' modules run, by the key of the
---recipe each replaces (`RecipeDefs`; the industry rules' `recipes`); none without one

---@class LayoutOreField: LayoutPlace
---@field count integer Rocks
---@field item ItemDefinition|nil The ore its rocks yield (iron ore without one)
---@field seed integer|nil What its rocks are made from; drawn as it is built without one

---@class EconomyLayout
---@field factions LayoutFaction[]
---@field oreFields LayoutOreField[]
---@field marauders { pirates: integer, place: LayoutPlace }|nil
---@field independents { kind: string, seed: integer }[]|nil Ships their own captains own, of no faction
---@field relations { a: integer, b: integer, disposition: number, baseline: number, war: boolean }[]|nil
---Between two of its factions (indices into `factions`); neutral without one
---@field history { system: integer, name: string|nil, year: number }|nil The history's system it took its present from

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
