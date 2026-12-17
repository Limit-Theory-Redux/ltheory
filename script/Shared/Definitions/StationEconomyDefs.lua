---Station templates: what a station of each economic kind starts as. Its production modules (each a
---`ProductionModuleDefs` type, running one recipe, of a size), its credits and the stock in its
---inventory. `EconomySetup.equipStation` applies one to a station entity; after that the station is what
---its modules are, and its kind only names it. Saves name a station's kind by its key.
local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")

---A production module a station starts with.
---@class StationModule
---@field module ProductionModuleDefinition
---@field recipe RecipeDefinition
---@field size integer

---@param module string A key of `ProductionModuleDefs`
---@param recipe string A key of `RecipeDefs`, one the module type runs
---@param size integer|nil 1 without one
---@return StationModule
local function M(module, recipe, size)
    local def, r = ProductionModules[module], Recipes[recipe]
    assert(def and r and ProductionModules.runs(def, r), "StationEconomyDefs: no " .. module .. " running " .. recipe)
    return { module = def, recipe = r, size = size or 1 }
end

---@class StationEconomyDefinition
---@field name string
---@field modules StationModule[]
---@field credits number
---@field stock { item: ItemDefinition, count: integer }[]
---@field fence boolean|nil A black market (`FenceComponent`) instead of a producer's market
---@field stockCapCycles number|nil Cycles' worth of output it holds before a line idles (16 without
---one); few for slow, dear goods, whose buyers take one now and then
---@field radiusM { [1]: number, [2]: number } Its radius in metres, from the first to the second, by
---its seed (`SpawnerSystem:stationRadiusM`): an outpost is a few hundred metres, a shipyard that
---builds capital ships kilometres

---@type table<string, StationEconomyDefinition>
local StationEconomies = {
    -- The marauders' den: no production, a fence that buys their loot and sells it on cheap.
    Den = {
        radiusM = { 500, 900 },
        name = "Den",
        modules = {},
        credits = 30000,
        stock = {},
        fence = true,
    },
    PowerPlant = {
        radiusM = { 1200, 2000 },
        name = "Power Plant",
        modules = { M("SolarArray", "SolarArray", 2), M("Reactor", "ThoriumReactor") },
        credits = 20000,
        stock = { { item = Items.Miscellaneous.EnergyCell, count = 60 } },
    },
    Refinery = {
        radiusM = { 900, 1600 },
        name = "Refinery",
        modules = { M("Smelter", "IronRefinery"), M("Smelter", "CopperRefinery") },
        credits = 40000,
        stock = { { item = Items.RawMaterials.IronOre, count = 40 }, { item = Items.Miscellaneous.EnergyCell, count = 10 } },
    },
    Foundry = {
        radiusM = { 900, 1600 },
        name = "Foundry",
        modules = { M("Foundry", "SteelFoundry"), M("Smelter", "ScrapSmelter") },
        credits = 40000,
        stock = { { item = Items.RefinedMaterials.Iron, count = 12 }, { item = Items.Miscellaneous.EnergyCell, count = 10 } },
    },
    OreWorks = {
        radiusM = { 800, 1400 },
        name = "Ore Works",
        modules = { M("Smelter", "SilicateRefinery"), M("Smelter", "AluminumRefinery"), M("Smelter", "BerylRefinery") },
        credits = 40000,
        stock = { { item = Items.RawMaterials.SilicateOre, count = 30 }, { item = Items.RawMaterials.AluminumOre, count = 30 },
            { item = Items.Miscellaneous.EnergyCell, count = 10 } },
    },
    Fabricator = {
        radiusM = { 700, 1200 },
        name = "Fabricator",
        modules = { M("Fabricator", "GlassironWorks"), M("Fabricator", "TransparentAluminumWorks") },
        credits = 40000,
        stockCapCycles = 6,
        stock = { { item = Items.RefinedMaterials.Silicon, count = 15 }, { item = Items.RefinedMaterials.Iron, count = 6 },
            { item = Items.RefinedMaterials.Aluminum, count = 9 }, { item = Items.Miscellaneous.EnergyCell, count = 10 } },
    },
    PartsFactory = {
        radiusM = { 700, 1200 },
        name = "Parts Factory",
        modules = { M("AssemblyHall", "ShipComputerAssembly"), M("AssemblyHall", "ShipSensorAssembly"),
            M("AssemblyHall", "ThrusterAssembly") },
        credits = 60000,
        stockCapCycles = 4,
        stock = { { item = Items.RefinedMaterials.Glassiron, count = 12 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 6 },
            { item = Items.RefinedMaterials.Steel, count = 12 }, { item = Items.Miscellaneous.EnergyCell, count = 20 } },
    },
    Shipyard = {
        radiusM = { 2500, 4000 },
        name = "Shipyard",
        modules = { M("Drydock", "SoloHullDrydock") },
        credits = 120000,
        stockCapCycles = 2,
        stock = { { item = Items.Equipment.ShipComputer, count = 1 }, { item = Items.Equipment.ShipSensor, count = 1 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 1 }, { item = Items.RefinedMaterials.Steel, count = 30 },
            { item = Items.RefinedMaterials.Glassiron, count = 24 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 8 },
            { item = Items.Miscellaneous.EnergyCell, count = 24 } },
    },
    Outpost = {
        radiusM = { 400, 700 },
        name = "Outpost",
        modules = { M("Settlement", "OutpostUpkeep") },
        credits = 20000,
        stock = { { item = Items.Miscellaneous.EnergyCell, count = 6 } },
    },
    Colony = {
        radiusM = { 1500, 2500 },
        name = "Colony",
        -- (Its hydroponics feed the crews: rations from water ice.)
        modules = { M("Settlement", "Colony"), M("Hydroponics", "Hydroponics"), M("Settlement", "ColonyWiring") },
        credits = 60000,
        stock = { { item = Items.RefinedMaterials.Steel, count = 6 }, { item = Items.Miscellaneous.EnergyCell, count = 12 },
            { item = Items.Consumables.WaterIce, count = 10 } },
    },
}

return StationEconomies
