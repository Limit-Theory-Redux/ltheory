---Production recipes: what a station's production consumes and makes in one cycle. `income` is the
---credits a cycle pays the station (a colony's earnings), the economy's source of new credits.
---
---At the items' start prices each stage makes more than its inputs cost (most about a fifth), so a
---station that sells near the market price doesn't lose credits on every cycle; the colonies' income
---pays for the chain.
---
---The production tiers (after Bart Stewart's chains, scaled to the game's fleets): ores refined into
---materials (iron, silicon, aluminum), materials worked into finer ones (steel, glassiron,
---transparent aluminum) and into the hub intermediates (circuitry, structural alloy) that most parts
---take, those made into ship parts (computers, sensors, thrusters), and parts and materials built into
---ship hulls at a shipyard, which the factions buy their ships from: destroyed ships drain the chain,
---not the credits. A shortage of a hub slows every part made from it.
---
---An `optional` recipe is a sideline of its station: it runs on what is brought to it (the ores no
---field of the chain is placed for: copper, beryllium and thorium, which the player mines from the
---belts' rocks; a shipyard's larger hulls, built from what its solo hulls leave), bids for its inputs
---only from what its station's other lines leave of its budget, and never asks for them by contract. The
---planner doesn't count on it, nor does its station's uptime.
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
---@field optional boolean|nil A sideline, run on what is brought (see above)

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
    CopperRefinery = {
        name = "Copper Refinery",
        inputs = { { item = Items.RawMaterials.CopperOre, count = 5 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Copper, count = 4 } },
        duration = 15,
        optional = true,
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
    -- Beryl (beryllium aluminium silicate) broken down for its aluminium and silicon.
    BerylRefinery = {
        name = "Beryl Refinery",
        inputs = { { item = Items.RawMaterials.BerylliumOre, count = 4 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.RefinedMaterials.Aluminum, count = 2 }, { item = Items.RefinedMaterials.Silicon, count = 2 } },
        duration = 15,
        optional = true,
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
    -- Hub intermediates.
    CircuitryWorks = {
        name = "Circuitry Works",
        inputs = { { item = Items.RefinedMaterials.Silicon, count = 3 }, { item = Items.RefinedMaterials.Aluminum, count = 1 },
            { item = Items.Miscellaneous.EnergyCell, count = 2 } },
        outputs = { { item = Items.Intermediates.Circuitry, count = 2 } },
        duration = 20,
    },
    AlloyFoundry = {
        name = "Alloy Foundry",
        inputs = { { item = Items.RefinedMaterials.Steel, count = 2 }, { item = Items.RefinedMaterials.Aluminum, count = 1 },
            { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = { { item = Items.Intermediates.StructuralAlloy, count = 2 } },
        duration = 20,
    },
    ShipComputerAssembly = {
        name = "Ship Computer Assembly",
        inputs = { { item = Items.Intermediates.Circuitry, count = 2 }, { item = Items.RefinedMaterials.Glassiron, count = 1 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 1 }, { item = Items.Miscellaneous.EnergyCell, count = 4 } },
        outputs = { { item = Items.Equipment.ShipComputer, count = 1 } },
        duration = 60,
    },
    ShipSensorAssembly = {
        name = "Ship Sensor Assembly",
        inputs = { { item = Items.Intermediates.Circuitry, count = 1 }, { item = Items.RefinedMaterials.Glassiron, count = 1 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 1 }, { item = Items.Miscellaneous.EnergyCell, count = 3 } },
        outputs = { { item = Items.Equipment.ShipSensor, count = 1 } },
        duration = 60,
    },
    ThrusterAssembly = {
        name = "Thruster Assembly",
        inputs = { { item = Items.Intermediates.StructuralAlloy, count = 6 }, { item = Items.RefinedMaterials.Steel, count = 4 },
            { item = Items.RefinedMaterials.Glassiron, count = 4 }, { item = Items.RefinedMaterials.TransparentAluminum, count = 3 },
            { item = Items.Intermediates.Circuitry, count = 1 }, { item = Items.Miscellaneous.EnergyCell, count = 10 } },
        outputs = { { item = Items.Equipment["ShipEngine,Thruster"], count = 1 } },
        duration = 120,
    },
    SoloHullDrydock = {
        name = "Solo Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 1 }, { item = Items.Equipment.ShipSensor, count = 1 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 1 }, { item = Items.Intermediates.StructuralAlloy, count = 16 },
            { item = Items.RefinedMaterials.Steel, count = 10 }, { item = Items.RefinedMaterials.Glassiron, count = 16 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 8 }, { item = Items.Miscellaneous.EnergyCell, count = 24 } },
        outputs = { { item = Items.Constructs["ShipHull,Solo"], count = 1 } },
        -- (Its parts dear and its bulk light: one foundry's steel keeps it building.)
        duration = 400,
    },
    -- The larger hull classes (`ShipKindDefs`' `hullClass`): a corvette's, a frigate's, a freighter's or destroyer's,
    -- a cruiser's and a capital ship's hull, each about two, three, five, seven and nine times a solo hull's bill,
    -- mostly in bulk (alloy, steel, glassiron).
    -- Sidelines of the shipyard: built from what its solo hulls, which every light ship takes, leave.
    CompactHullDrydock = {
        name = "Compact Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 2 }, { item = Items.Equipment.ShipSensor, count = 2 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 2 },
            { item = Items.Intermediates.StructuralAlloy, count = 32 },
            { item = Items.RefinedMaterials.Steel, count = 20 },
            { item = Items.RefinedMaterials.Glassiron, count = 32 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 16 },
            { item = Items.Miscellaneous.EnergyCell, count = 48 } },
        outputs = { { item = Items.Constructs["ShipHull,Compact"], count = 1 } },
        optional = true,
        duration = 700,
    },
    MediumHullDrydock = {
        name = "Medium Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 2 }, { item = Items.Equipment.ShipSensor, count = 2 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 3 }, { item = Items.Intermediates.StructuralAlloy, count = 48 },
            { item = Items.RefinedMaterials.Steel, count = 30 }, { item = Items.RefinedMaterials.Glassiron, count = 48 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 24 }, { item = Items.Miscellaneous.EnergyCell, count = 72 } },
        outputs = { { item = Items.Constructs["ShipHull,Medium"], count = 1 } },
        optional = true,
        duration = 1000,
    },
    LargeHullDrydock = {
        name = "Large Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 3 }, { item = Items.Equipment.ShipSensor, count = 3 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 5 }, { item = Items.Intermediates.StructuralAlloy, count = 80 },
            { item = Items.RefinedMaterials.Steel, count = 50 }, { item = Items.RefinedMaterials.Glassiron, count = 80 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 40 }, { item = Items.Miscellaneous.EnergyCell, count = 120 } },
        outputs = { { item = Items.Constructs["ShipHull,Large"], count = 1 } },
        optional = true,
        duration = 1600,
    },
    HeavyHullDrydock = {
        name = "Heavy Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 4 }, { item = Items.Equipment.ShipSensor, count = 4 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 7 },
            { item = Items.Intermediates.StructuralAlloy, count = 112 },
            { item = Items.RefinedMaterials.Steel, count = 70 },
            { item = Items.RefinedMaterials.Glassiron, count = 112 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 56 },
            { item = Items.Miscellaneous.EnergyCell, count = 168 } },
        outputs = { { item = Items.Constructs["ShipHull,Heavy"], count = 1 } },
        optional = true,
        duration = 2200,
    },
    VeryLargeHullDrydock = {
        name = "Very Large Hull Drydock",
        inputs = { { item = Items.Equipment.ShipComputer, count = 5 }, { item = Items.Equipment.ShipSensor, count = 5 },
            { item = Items.Equipment["ShipEngine,Thruster"], count = 9 }, { item = Items.Intermediates.StructuralAlloy, count = 144 },
            { item = Items.RefinedMaterials.Steel, count = 90 }, { item = Items.RefinedMaterials.Glassiron, count = 144 },
            { item = Items.RefinedMaterials.TransparentAluminum, count = 72 }, { item = Items.Miscellaneous.EnergyCell, count = 216 } },
        outputs = { { item = Items.Constructs["ShipHull,VeryLarge"], count = 1 } },
        optional = true,
        duration = 2800,
    },
    -- A fission pile: a little thorium ore makes a power plant's cells faster than its arrays.
    ThoriumReactor = {
        name = "Thorium Reactor",
        inputs = { { item = Items.RawMaterials.ThoriumOre, count = 1 } },
        outputs = { { item = Items.Miscellaneous.EnergyCell, count = 7 } },
        duration = 10,
        optional = true,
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
    -- A colony's wiring and appliances: copper it uses up, for an income like its steel's.
    ColonyWiring = {
        name = "Colony Wiring",
        inputs = { { item = Items.RefinedMaterials.Copper, count = 2 }, { item = Items.Miscellaneous.EnergyCell, count = 1 } },
        outputs = {},
        duration = 30,
        income = 170,
        optional = true,
    },
}

return Recipes
