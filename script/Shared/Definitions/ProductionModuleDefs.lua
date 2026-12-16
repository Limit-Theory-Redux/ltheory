---Production module types: the parts of a station that run recipes. A station's production is a set of
---modules (`ProductionComponent`), each of a type here, of a size, running one recipe the type can run.
---Size multiplies a cycle's inputs, outputs and income at the same duration, so a size-3 smelter makes
---what three size-1 smelters make, as one line. A type runs only its own recipes: a smelter refines ores,
---an assembly hall makes ship parts; switching what a module makes stays within its type.
---
---Every recipe of `RecipeDefs` is run by exactly one type (`Economy/StationModulesTest` checks it), so a
---recipe names the module it needs (`ProductionModules.forRecipe`). Saves name a module's type by its key.
local Recipes = require("Shared.Definitions.RecipeDefs")

---@class ProductionModuleDefinition
---@field name string
---@field recipes RecipeDefinition[] The recipes a module of this type can run
---@field maxSize integer The largest size a module of this type is built in

---@type table<string, ProductionModuleDefinition>
local ProductionModules = {
    SolarArray = {
        name = "Solar Array",
        recipes = { Recipes.SolarArray },
        maxSize = 4,
    },
    Reactor = {
        name = "Reactor",
        recipes = { Recipes.ThoriumReactor },
        maxSize = 4,
    },
    -- Ores into refined materials, and scrap back into iron.
    Smelter = {
        name = "Smelter",
        recipes = { Recipes.IronRefinery, Recipes.CopperRefinery, Recipes.SilicateRefinery, Recipes.AluminumRefinery,
            Recipes.BerylRefinery, Recipes.ScrapSmelter },
        maxSize = 4,
    },
    Foundry = {
        name = "Foundry",
        recipes = { Recipes.SteelFoundry },
        maxSize = 4,
    },
    -- Refined materials into finer ones.
    Fabricator = {
        name = "Fabricator",
        recipes = { Recipes.GlassironWorks, Recipes.TransparentAluminumWorks },
        maxSize = 4,
    },
    -- Materials into ship parts.
    AssemblyHall = {
        name = "Assembly Hall",
        recipes = { Recipes.ShipComputerAssembly, Recipes.ShipSensorAssembly, Recipes.ThrusterAssembly },
        maxSize = 4,
    },
    -- Parts and materials into hulls.
    Drydock = {
        name = "Drydock",
        recipes = { Recipes.SoloHullDrydock },
        maxSize = 4,
    },
    -- Rations from water ice, for crews and colonists.
    Hydroponics = {
        name = "Hydroponics",
        recipes = { Recipes.Hydroponics },
        maxSize = 4,
    },
    -- Where people live: their upkeep, and a colony's earnings.
    Settlement = {
        name = "Settlement",
        recipes = { Recipes.Colony, Recipes.ColonyWiring, Recipes.OutpostUpkeep },
        maxSize = 4,
    },
}

---Recipe -> the type that runs it, built on first use.
---@type table<RecipeDefinition, ProductionModuleDefinition>|nil
local byRecipe = nil

---The module type that runs a recipe, or nil for a recipe no type runs.
---@param recipe RecipeDefinition
---@return ProductionModuleDefinition|nil
function ProductionModules.forRecipe(recipe)
    if not byRecipe then
        byRecipe = {}
        for _, module in pairs(ProductionModules) do
            if rawtype(module) == "table" then
                for _, r in ipairs(module.recipes) do byRecipe[r] = byRecipe[r] or module end
            end
        end
    end
    return byRecipe[recipe]
end

---Whether a module type runs a recipe.
---@param module ProductionModuleDefinition
---@param recipe RecipeDefinition
---@return boolean
function ProductionModules.runs(module, recipe)
    for _, r in ipairs(module.recipes) do
        if r == recipe then return true end
    end
    return false
end

return ProductionModules
