---Production module types: the parts of a station that run recipes. A station's production is a set of
---modules (`ProductionComponent`), each of a type here, of a size, running one recipe the type can run.
---Size multiplies a cycle's inputs, outputs and income at the same duration, so a size-3 smelter makes
---what three size-1 smelters make, as one line. A type runs only its own recipes: a smelter refines ores,
---an assembly hall makes ship parts; switching what a module makes stays within its type.
---
---Every recipe of `RecipeDefs` is run by exactly one type (`Economy/StationModulesTest` checks it), so a
---recipe names the module it needs (`ProductionModules.forRecipe`). Saves name a module's type by its key.
---What a module draws and the heat it gives off is heard by sensors (`FittedSignature`); nothing feeds or
---limits it yet.
local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")

-- What modules are built of (their `kit`).
local Parts = {
    Alloy = Items.Intermediates.StructuralAlloy, Steel = Items.RefinedMaterials.Steel,
    Glassiron = Items.RefinedMaterials.Glassiron, ClearAluminum = Items.RefinedMaterials.TransparentAluminum,
    Circuitry = Items.Intermediates.Circuitry, Computer = Items.Equipment.ShipComputer,
}

---@class ProductionModuleDefinition
---@field name string
---@field recipes RecipeDefinition[] The recipes a module of this type can run
---@field maxSize integer The largest size a module of this type is built in
---@field power { idle: number, full: number } MW that one size of it draws, idle and running
---@field heat number What one size of it gives off, running
---@field kit { item: ItemDefinition, count: integer }[] The goods one size of it is built of (`ConstructionSites`)

---@type table<string, ProductionModuleDefinition>
local ProductionModules = {
    SolarArray = {
        name = "Solar Array",
        recipes = { Recipes.SolarArray },
        maxSize = 4,
        power = { idle = 2, full = 10 },
        heat = 2,
        kit = { { item = Parts.Alloy, count = 10 }, { item = Parts.Glassiron, count = 12 },
            { item = Parts.Circuitry, count = 4 } },
    },
    Reactor = {
        name = "Reactor",
        recipes = { Recipes.ThoriumReactor },
        maxSize = 4,
        power = { idle = 10, full = 60 },
        heat = 40,
        kit = { { item = Parts.Alloy, count = 16 }, { item = Parts.Steel, count = 12 },
            { item = Parts.Circuitry, count = 6 } },
    },
    -- Ores into refined materials, and scrap back into iron.
    Smelter = {
        name = "Smelter",
        recipes = { Recipes.IronRefinery, Recipes.CopperRefinery, Recipes.SilicateRefinery, Recipes.AluminumRefinery,
            Recipes.BerylRefinery, Recipes.ScrapSmelter },
        maxSize = 4,
        power = { idle = 8, full = 90 },
        heat = 90,
        kit = { { item = Parts.Steel, count = 20 }, { item = Parts.Alloy, count = 8 },
            { item = Parts.Circuitry, count = 4 } },
    },
    -- Steel, and the structural alloy hulls and engines are framed with.
    Foundry = {
        name = "Foundry",
        recipes = { Recipes.SteelFoundry, Recipes.AlloyFoundry },
        maxSize = 4,
        power = { idle = 8, full = 100 },
        heat = 100,
        kit = { { item = Parts.Steel, count = 24 }, { item = Parts.Alloy, count = 8 },
            { item = Parts.Circuitry, count = 4 } },
    },
    -- Circuitry, the hub of every electronic part.
    ElectronicsWorks = {
        name = "Electronics Works",
        recipes = { Recipes.CircuitryWorks },
        maxSize = 4,
        power = { idle = 6, full = 50 },
        heat = 15,
        kit = { { item = Parts.Alloy, count = 8 }, { item = Parts.ClearAluminum, count = 8 },
            { item = Parts.Circuitry, count = 12 } },
    },
    -- Refined materials into finer ones.
    Fabricator = {
        name = "Fabricator",
        recipes = { Recipes.GlassironWorks, Recipes.TransparentAluminumWorks },
        maxSize = 4,
        power = { idle = 8, full = 70 },
        heat = 50,
        kit = { { item = Parts.Alloy, count = 10 }, { item = Parts.Steel, count = 8 },
            { item = Parts.Circuitry, count = 8 } },
    },
    -- Materials into ship parts.
    AssemblyHall = {
        name = "Assembly Hall",
        recipes = { Recipes.ShipComputerAssembly, Recipes.ShipSensorAssembly, Recipes.ThrusterAssembly },
        maxSize = 4,
        power = { idle = 6, full = 50 },
        heat = 20,
        kit = { { item = Parts.Alloy, count = 14 }, { item = Parts.Steel, count = 10 },
            { item = Parts.Circuitry, count = 8 }, { item = Parts.Computer, count = 1 } },
    },
    -- Parts and materials into hulls, of a hull class each.
    Drydock = {
        name = "Drydock",
        recipes = { Recipes.SoloHullDrydock, Recipes.CompactHullDrydock, Recipes.MediumHullDrydock,
            Recipes.LargeHullDrydock, Recipes.HeavyHullDrydock, Recipes.VeryLargeHullDrydock },
        maxSize = 4,
        power = { idle = 10, full = 120 },
        heat = 60,
        kit = { { item = Parts.Alloy, count = 40 }, { item = Parts.Steel, count = 24 },
            { item = Parts.Circuitry, count = 10 }, { item = Parts.Computer, count = 1 } },
    },
    -- Rations from water ice, for crews and colonists.
    Hydroponics = {
        name = "Hydroponics",
        recipes = { Recipes.Hydroponics },
        maxSize = 4,
        power = { idle = 4, full = 30 },
        heat = 10,
        kit = { { item = Parts.Glassiron, count = 10 }, { item = Parts.Alloy, count = 4 },
            { item = Parts.Circuitry, count = 2 } },
    },
    -- Where people live: their upkeep, and a colony's earnings.
    Settlement = {
        name = "Settlement",
        recipes = { Recipes.Colony, Recipes.ColonyWiring, Recipes.OutpostUpkeep },
        maxSize = 4,
        power = { idle = 10, full = 25 },
        heat = 8,
        kit = { { item = Parts.Alloy, count = 12 }, { item = Parts.ClearAluminum, count = 10 },
            { item = Parts.Glassiron, count = 6 }, { item = Parts.Circuitry, count = 4 } },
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

---Recipe -> its key in `RecipeDefs`, built on first use.
---@type table<RecipeDefinition, string>|nil
local recipeKeys = nil

---Whether recipe `b` makes everything recipe `a` makes (so it can stand in for it).
---@param a RecipeDefinition
---@param b RecipeDefinition
---@return boolean
local function makesWhat(a, b)
    for _, want in ipairs(a.outputs) do
        local found = false
        for _, have in ipairs(b.outputs) do
            if have.item == want.item then found = true break end
        end
        if not found then return false end
    end
    return true
end

---A station's modules with alternate recipes in place of the ones they run: `alternates` maps a
---recipe's key to the key of the recipe to run instead. A module whose type doesn't run the alternate
---becomes the type that does, at the same size. An alternate that doesn't exist, makes less than the
---recipe it replaces or is run by no type is logged and left out. Gives `modules` itself when nothing
---changes.
---@param modules StationModule[]
---@param alternates table<string, string>|nil
---@return StationModule[]
function ProductionModules.withAlternates(modules, alternates)
    if not alternates or next(alternates) == nil then return modules end
    if not recipeKeys then
        recipeKeys = {}
        for key, recipe in pairs(Recipes) do recipeKeys[recipe] = key end
    end
    local out = nil
    for i, m in ipairs(modules) do
        local key = recipeKeys[m.recipe]
        local altKey = key and alternates[key]
        if altKey and altKey ~= key then
            local alt = Recipes[altKey]
            local module = alt and (ProductionModules.runs(m.module, alt) and m.module or ProductionModules.forRecipe(alt))
            if not alt or not module or not makesWhat(m.recipe, alt) then
                Log.Warn("ProductionModules: %s can't stand in for %s; the module keeps it", tostring(altKey), key)
            else
                out = out or { table.unpack(modules) }
                out[i] = { module = module, recipe = alt, size = math.min(m.size, module.maxSize) }
            end
        end
    end
    return out or modules
end

---A module's size at a station that starts `step` times as large as its template: the template's size
---times the step, at most its type's `maxSize`.
---@param m StationModule
---@param step integer|nil 1 without one
---@return integer
function ProductionModules.sizeAt(m, step)
    return math.min(m.size * math.max(1, step or 1), m.module.maxSize)
end

---A station's modules at `step` times their sizes (`sizeAt`). Gives `modules` itself at step 1.
---@param modules StationModule[]
---@param step integer|nil
---@return StationModule[]
function ProductionModules.sized(modules, step)
    if not step or step <= 1 then return modules end
    local out = {}
    for i, m in ipairs(modules) do
        out[i] = { module = m.module, recipe = m.recipe, size = ProductionModules.sizeAt(m, step) }
    end
    return out
end

return ProductionModules
