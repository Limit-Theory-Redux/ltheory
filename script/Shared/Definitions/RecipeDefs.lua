---Production recipes: what a station's production consumes and makes in one cycle. `income` is the
---credits a cycle pays the station (a colony's earnings), the economy's source of new credits.
---
---At the items' start prices each stage makes more than its inputs cost (most about a fifth), so a
---station that sells near the market price doesn't lose credits on every cycle; the colonies' income
---pays for the chain.
---
---The production tiers (after Bart Stewart's chains, scaled to the game's fleets): ores refined into
---materials (iron, silicon, aluminum), materials worked into finer ones (steel, glassiron,
---transparent aluminum), those made into ship parts (computers, sensors, thrusters), and parts and
---materials built into ship hulls at a shipyard, which the factions buy their ships from: destroyed
---ships drain the chain, not the credits.
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")

---@class RecipeStack
---@field item ItemDefinition
---@field count integer

---@class RecipeDefinition
---@field name string
---@field inputs RecipeStack[]
---@field outputs RecipeStack[]
---@field duration number Simulated seconds per cycle
---@field income number|nil Credits paid to the station per cycle

---@type table<string, RecipeDefinition>
local Recipes = {
    SolarArray = {
        name = "Solar Array",
        inputs = {},
        outputs = { { item = Items.Miscellaneous.EnergyCell, count = 6 } },
        duration = 10,
    },
    IronRefinery = {
        name = "Iron Refinery",
        inputs = { { item = Items.RawMaterials.IronOre, count = 5 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Iron, count = 4 } },
        duration = 15,
    },
    SteelFoundry = {
        name = "Steel Foundry",
        inputs = { { item = Items.RefinedMaterials.Iron, count = 2 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Steel, count = 2 } },
        duration = 20,
    },
    ScrapSmelter = {
        name = "Scrap Smelter",
        -- Salvaged hulls melted down: lost ships go back into the chain as iron.
        inputs = { { item = Items.Waste.Scrap, count = 4 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Iron, count = 2 } },
        duration = 20,
    },
    SilicateRefinery = {
        name = "Silicate Refinery",
        inputs = { { item = Items.RawMaterials.SilicateOre, count = 5 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Silicon, count = 3 } },
        duration = 15,
    },
    AluminumRefinery = {
        name = "Aluminum Refinery",
        inputs = { { item = Items.RawMaterials.AluminumOre, count = 5 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Aluminum, count = 3 } },
        duration = 15,
    },
    GlassironWorks = {
        name = "Glassiron Works",
        inputs = { { item = Items.RefinedMaterials.Silicon, count = 3 }, { item = Items.RefinedMaterials.Iron, count = 1 },
            { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Glassiron, count = 3 } },
        duration = 20,
    },
    TransparentAluminumWorks = {
        name = "Transparent Aluminum Works",
        inputs = { { item = Items.RefinedMaterials.Silicon, count = 2 }, { item = Items.RefinedMaterials.Aluminum, count = 3 },
            { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.TransparentAluminum, count = 4 } },
        duration = 20,
    },
    ShipComputerAssembly = {
        name = "Ship Computer Assembly",
        inputs = { { item = Items.RefinedMaterials.Glassiron, count = 2 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 1 },
            { item = Items.RefinedMaterials.Steel, count = 1 }, { item = Items.Miscellaneous.EnergyCell, count = 4 } },
        outputs = { { item = Items.Equipment.ShipComputer, count = 1 } },
        duration = 60,
    },
    ShipSensorAssembly = {
        name = "Ship Sensor Assembly",
        inputs = { { item = Items.RefinedMaterials.Glassiron, count = 2 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 1 },
            { item = Items.Miscellaneous.EnergyCell, count = 3 } },
        outputs = { { item = Items.Equipment.ShipSensor, count = 1 } },
        duration = 60,
    },
    ThrusterAssembly = {
        name = "Thruster Assembly",
        inputs = { { item = Items.RefinedMaterials.Steel, count = 10 }, { item = Items.RefinedMaterials.Glassiron, count = 6 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 3 }, { item = Items.Miscellaneous.EnergyCell, count = 10 } },
        outputs = { { item = Items.Equipment["ShipEngine,Thruster"], count = 1 } },
        duration = 120,
    },
    SoloHullDrydock = {
        name = "Solo Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 1 }, { item = Items.Equipment.ShipSensor, count = 1 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 1 }, { item = Items.RefinedMaterials.Steel, count = 30 },
            { item = Items.RefinedMaterials.Glassiron, count = 24 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 8 },
            { item = Items.Miscellaneous.EnergyCell, count = 24 } },
        outputs = { { item = Items.Constructs["ShipHull,Solo"], count = 1 } },
        -- (Its parts dear and its bulk light: one foundry's steel keeps it building.)
        duration = 400,
    },
    OutpostUpkeep = {
        name = "Outpost Upkeep",
        inputs = { { item = Items.Miscellaneous.EnergyCell, count = 3 } },
        outputs = {},
        duration = 15,
        income = 150,
    },
    Hydroponics = {
        name = "Hydroponics",
        inputs = { { item = Items.Consumables.WaterIce, count = 1 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.Consumables.Rations, count = 4 } },
        duration = 60,
    },
    Colony = {
        name = "Colony",
        inputs = { { item = Items.RefinedMaterials.Steel, count = 2 }, { item = Items.Miscellaneous.EnergyCell, count = 4 } },
        outputs = {},
        duration = 30,
        -- About a quarter over what its steel and energy cost: a colony that earns much more piles
        -- the economy's new credits up in its account instead of passing them on.
        income = 330,
    },
}

return Recipes
