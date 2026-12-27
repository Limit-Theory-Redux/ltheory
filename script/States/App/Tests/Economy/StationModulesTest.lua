-- Checks stations' production modules (`ProductionModuleDefs`, the modules of `StationEconomyDefs`):
-- - every recipe is run by exactly one module type, and every type has a name, recipes and a largest
--   size of 1 to 4;
-- - every station kind's modules are of types that run their recipes, at sizes the types are built in;
-- - every station kind makes and uses at the same rates as the recipe lists the kinds had before modules
--   (a size-2 module where a kind ran a recipe twice);
-- - a module's size scales a cycle: a size-3 module takes three times the inputs, makes three times the
--   outputs and income in the same time as one of size 1, waits when its inventory holds less than three
--   cycles' inputs, and makes as much over an hour as three modules of size 1;
-- - a module's size is clamped to its type's, and a type refuses a recipe it doesn't run;
-- - a station's modules round-trip a save (type, size, recipe, progress, cycles, times); a version-1
--   save's lines load as modules of size 1, of the type that runs each recipe, with their progress; a
--   recipe the game no longer has is reported and dropped; a renamed type loads through its alias.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/StationModulesTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveMigrations = require("Core.Save.SaveMigrations")
local SaveContext = require("Core.Save.SaveContext")
local SaveContent = require("Core.Save.SaveContent")
require("Modules.Economy.Save")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

---@class EconomyStationModulesTest: Application
local StationModulesTest = Subclass("EconomyStationModulesTest", Application)

local STEP_S = 1 / 60

-- The recipes each station kind ran before stations had modules, one line each; since the hub intermediates
-- (M5b), a fabricator also makes circuitry and structural alloy; since hull classes, a shipyard has a
-- drydock for each class.
local KINDS_BEFORE = {
    Den = {},
    PowerPlant = { "SolarArray", "SolarArray", "ThoriumReactor" },
    Refinery = { "IronRefinery", "CopperRefinery" },
    Foundry = { "SteelFoundry", "ScrapSmelter" },
    OreWorks = { "SilicateRefinery", "AluminumRefinery", "BerylRefinery" },
    Fabricator = { "GlassironWorks", "TransparentAluminumWorks", "CircuitryWorks", "AlloyFoundry" },
    PartsFactory = { "ShipComputerAssembly", "ShipSensorAssembly", "ThrusterAssembly" },
    Shipyard = { "SoloHullDrydock", "MediumHullDrydock", "LargeHullDrydock", "VeryLargeHullDrydock",
        "CompactHullDrydock", "HeavyHullDrydock" },
    Outpost = { "OutpostUpkeep" },
    Colony = { "Colony", "Hydroponics", "ColonyWiring" },
}

function StationModulesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyStationModulesTest: " .. what .. " failed", ...)
    end
end

---@return string[] keys Sorted, so the log and the checks run in one order
local function sortedKeys(t)
    local keys = {}
    for key, value in pairs(t) do
        if rawtype(value) == "table" then keys[#keys + 1] = key end
    end
    table.sort(keys)
    return keys
end

---Whether two item-id -> number maps hold the same items at the same values (within a hair).
local function sameRates(a, b)
    for id, v in pairs(a) do
        if math.abs(v - (b[id] or 0)) > 1e-9 then return false end
    end
    for id, v in pairs(b) do
        if math.abs(v - (a[id] or 0)) > 1e-9 then return false end
    end
    return true
end

function StationModulesTest:checkContent()
    local runBy = {}
    for _, key in ipairs(sortedKeys(ProductionModules)) do
        local module = ProductionModules[key]
        self:check(type(module.name) == "string" and #module.name > 0, "module type %s has a name", key)
        self:check(#module.recipes > 0, "module type %s runs a recipe", key)
        self:check(module.maxSize >= 1 and module.maxSize <= 4 and module.maxSize == math.floor(module.maxSize),
            "module type %s is built in sizes 1 to %s, at most 4", key, tostring(module.maxSize))
        for _, recipe in ipairs(module.recipes) do
            self:check(runBy[recipe] == nil, "%s is run by one module type (%s and %s)", recipe.name, key,
                tostring(runBy[recipe]))
            runBy[recipe] = runBy[recipe] or key
        end
    end
    for _, key in ipairs(sortedKeys(Recipes)) do
        local recipe = Recipes[key]
        self:check(runBy[recipe] ~= nil, "recipe %s is run by a module type", key)
        self:check(ProductionModules.forRecipe(recipe) == ProductionModules[runBy[recipe] or ""],
            "forRecipe gives the type that runs %s", key)
    end

    for _, kind in ipairs(sortedKeys(StationEconomies)) do
        local def = StationEconomies[kind]
        for i, m in ipairs(def.modules) do
            self:check(m.module and m.recipe and ProductionModules.runs(m.module, m.recipe),
                "station kind %s's module %d runs its recipe", kind, i)
            self:check(m.size >= 1 and m.size <= (m.module and m.module.maxSize or 0),
                "station kind %s's module %d is a size its type is built in", kind, i)
        end
        -- The same rates as the kind's recipes before modules.
        local before = KINDS_BEFORE[kind]
        self:check(before ~= nil, "station kind %s is listed in KINDS_BEFORE (a kind added since needs no entry: drop this check then)", kind)
        if before then
            local old = {}
            for _, key in ipairs(before) do
                local recipe = Recipes[key]
                for _, stack in ipairs(recipe.inputs) do
                    old[stack.item.id] = (old[stack.item.id] or 0) - stack.count / recipe.duration
                end
                for _, stack in ipairs(recipe.outputs) do
                    old[stack.item.id] = (old[stack.item.id] or 0) + stack.count / recipe.duration
                end
            end
            local inputs, outputs = Economy.Production(def.modules, def.stockCapCycles):getRates()
            local now = {}
            for id, rate in pairs(inputs) do now[id] = (now[id] or 0) - rate end
            for id, rate in pairs(outputs) do now[id] = (now[id] or 0) + rate end
            self:check(sameRates(old, now), "station kind %s makes and uses as it did before modules", kind)
        end
    end
end

---A station entity with the given production modules, ample room and credits.
---@param modules StationModule[]
---@return Entity station, ProductionComponent production, InventoryComponent inventory
local function station(modules)
    local entity = Entity.Create("Works", Economy.Inventory(1e9), Economy.PlayerBankAccount(0),
        Economy.Production(modules, 1e6))
    return entity, entity:get(Economy.Production), entity:get(Economy.Inventory)
end

function StationModulesTest:checkSize()
    local ore, energy, iron = Items.RawMaterials.IronOre.id, Items.Miscellaneous.EnergyCell.id,
        Items.RefinedMaterials.Iron.id
    local recipe = Recipes.IronRefinery
    local oreIn, energyIn, ironOut = 0, 0, 0
    for _, stack in ipairs(recipe.inputs) do
        if stack.item.id == ore then oreIn = stack.count elseif stack.item.id == energy then energyIn = stack.count end
    end
    for _, stack in ipairs(recipe.outputs) do
        if stack.item.id == iron then ironOut = stack.count end
    end

    -- One cycle of a size-3 smelter.
    local entity, production, inventory = station({ { module = ProductionModules.Smelter, recipe = recipe, size = 3 } })
    InventoryManager:add(inventory, ore, oreIn * 3)
    InventoryManager:add(inventory, energy, energyIn * 3)
    ProductionSystem:update(STEP_S)
    local line = production:getLines()[1]
    self:check(line.running, "a size-3 module starts with three cycles' inputs")
    self:check(InventoryManager:count(inventory, ore) == 0, "a size-3 module takes three times the inputs")
    local t = STEP_S
    while line.running and t < recipe.duration * 2 do
        ProductionSystem:update(STEP_S)
        t = t + STEP_S
    end
    self:check(math.abs(t - recipe.duration) < 0.1, "a size-3 cycle takes the recipe's duration (%.2f s of %.2f s)", t,
        recipe.duration)
    self:check(InventoryManager:count(inventory, iron) == ironOut * 3, "a size-3 module makes three times the outputs (%d)",
        InventoryManager:count(inventory, iron))
    Registry:destroyEntity(entity)

    -- Short of a full cycle's inputs, it waits.
    entity, production, inventory = station({ { module = ProductionModules.Smelter, recipe = recipe, size = 3 } })
    InventoryManager:add(inventory, ore, oreIn * 2)
    InventoryManager:add(inventory, energy, energyIn * 2)
    ProductionSystem:update(STEP_S)
    line = production:getLines()[1]
    self:check(not line.running and line.waiting == "starved", "a size-3 module with two cycles' inputs is starved")
    Registry:destroyEntity(entity)

    -- Income scales too.
    local colony = Recipes.Colony
    entity, production, inventory = station({ { module = ProductionModules.Settlement, recipe = colony, size = 2 } })
    for _, stack in ipairs(colony.inputs) do InventoryManager:add(inventory, stack.item.id, stack.count * 2) end
    t = 0
    while t < colony.duration + 1 do
        ProductionSystem:update(STEP_S)
        t = t + STEP_S
    end
    self:check(AccountManager:balanceOf(entity) == (colony.income or 0) * 2, "a size-2 settlement pays twice the income (%s)",
        tostring(AccountManager:balanceOf(entity)))
    Registry:destroyEntity(entity)

    -- An hour, fed amply: one size-3 module makes what three of size 1 make.
    local made = {}
    for run, modules in ipairs({
        { { module = ProductionModules.Smelter, recipe = recipe, size = 3 } },
        { { module = ProductionModules.Smelter, recipe = recipe, size = 1 },
            { module = ProductionModules.Smelter, recipe = recipe, size = 1 },
            { module = ProductionModules.Smelter, recipe = recipe, size = 1 } },
    }) do
        entity, production, inventory = station(modules)
        InventoryManager:add(inventory, ore, 1e6)
        InventoryManager:add(inventory, energy, 1e6)
        for _ = 1, math.floor(3600 / 0.25) do ProductionSystem:update(0.25) end
        made[run] = InventoryManager:count(inventory, iron)
        Registry:destroyEntity(entity)
    end
    self:check(made[1] > 0 and made[1] == made[2], "a size-3 module makes what three of size 1 make in an hour (%d, %d)",
        made[1], made[2])

    -- Sizes are clamped, and a type runs only its recipes.
    local p = Economy.Production()
    self:check(p:addModule(ProductionModules.Smelter, recipe, 99).size == ProductionModules.Smelter.maxSize,
        "a size above its type's largest is clamped")
    self:check(p:addModule(ProductionModules.Smelter, recipe, 0).size == 1, "a size below 1 is clamped")
    self:check(not pcall(p.addModule, p, ProductionModules.Drydock, recipe), "a drydock refuses to refine iron")
    self:check(p:addRecipe(Recipes.SteelFoundry).module == ProductionModules.Foundry,
        "a recipe added alone gets the type that runs it")
end

function StationModulesTest:checkSaves()
    local schema = SaveSchema.of(Economy.Production)
    self:check(schema ~= nil and schema.version == 5, "production saves at version 5")
    if not schema then return end

    -- Round trip.
    local p = Economy.Production({ { module = ProductionModules.Smelter, recipe = Recipes.IronRefinery, size = 3 },
        { module = ProductionModules.SolarArray, recipe = Recipes.SolarArray, size = 2 } }, 5)
    local line = p:getLines()[1]
    line.running, line.progress, line.cycles = true, 4.5, 12
    line.time.running, line.time.starved = 100, 20
    local rec = SaveSchema.record(schema, p, SaveContext("save"))
    local q = Economy.Production()
    SaveSchema.apply(schema, q, rec, SaveContext("load"))
    local a, b = q:getLines()[1], q:getLines()[2]
    self:check(#q:getLines() == 2 and q:getStockCapCycles() == 5, "a station's modules round-trip a save")
    self:check(a and a.module == ProductionModules.Smelter and a.size == 3 and a.recipe == Recipes.IronRefinery,
        "a module keeps its type, size and recipe through a save")
    self:check(a and a.running and a.progress == 4.5 and a.cycles == 12 and a.time.running == 100 and a.time.starved == 20,
        "a module keeps its cycle, count and times through a save")
    self:check(b and b.module == ProductionModules.SolarArray and b.size == 2, "a second module keeps its type and size")

    -- A version-1 save: lines, no modules.
    local old = { stockCapCycles = 4, lines = {
        { recipe = "IronRefinery", running = true, progress = 3, cycles = 7,
            time = { running = 10, stocked = 1, starved = 2, blocked = 0 } },
        { recipe = "SolarArray", running = false, progress = 0, cycles = 2,
            time = { running = 5, stocked = 0, starved = 0, blocked = 0 } },
        { recipe = "NoSuchRecipe", running = false, progress = 0, cycles = 0, time = {} },
    } }
    local ctx = SaveContext("load")
    self:check(SaveMigrations.canMigrate(schema.id, 1, 2), "a version-1 production save migrates")
    local migrated = SaveMigrations.migrate(schema.id, 1, 2, old, ctx)
    local r = Economy.Production()
    SaveSchema.apply(schema, r, migrated, ctx)
    local lines = r:getLines()
    self:check(#lines == 2, "a version-1 save's known lines load (%d)", #lines)
    self:check(lines[1] and lines[1].module == ProductionModules.Smelter and lines[1].size == 1
        and lines[1].recipe == Recipes.IronRefinery, "a version-1 line becomes a size-1 module of the type running it")
    self:check(lines[1] and lines[1].running and lines[1].progress == 3 and lines[1].cycles == 7
        and lines[1].time.running == 10 and lines[1].time.starved == 2, "a version-1 line keeps its cycle and times")
    self:check(lines[2] and lines[2].module == ProductionModules.SolarArray, "a second version-1 line gets its type")
    local reported = (ctx.report.missingContent.recipe or {})["NoSuchRecipe"]
    self:check(reported == 1, "a recipe the game no longer has is reported")

    -- A version-2 fabricator gains the hub modules (v3), at its largest module's size; other stations don't.
    local fabricator = { stockCapCycles = 6, lines = {
        { module = "Fabricator", size = 2, recipe = "GlassironWorks", running = true, progress = 5, cycles = 3, time = {} },
        { module = "Fabricator", size = 1, recipe = "TransparentAluminumWorks", running = false, progress = 0, cycles = 1,
            time = {} },
    } }
    local refinery = { lines = { { module = "Smelter", size = 1, recipe = "IronRefinery", running = false, progress = 0,
        cycles = 0, time = {} } } }
    self:check(SaveMigrations.canMigrate(schema.id, 2, 3), "a version-2 production save migrates")
    local f = Economy.Production()
    SaveSchema.apply(schema, f, SaveMigrations.migrate(schema.id, 2, 3, fabricator, SaveContext("load")), SaveContext("load"))
    local fl = f:getLines()
    self:check(#fl == 4 and fl[1].running and fl[1].progress == 5 and fl[1].size == 2,
        "a version-2 fabricator keeps its modules and their cycles (%d lines)", #fl)
    self:check(fl[3] and fl[3].recipe == Recipes.CircuitryWorks and fl[3].module == ProductionModules.ElectronicsWorks
        and fl[3].size == 2, "a version-2 fabricator gains a circuitry works at its largest module's size")
    self:check(fl[4] and fl[4].recipe == Recipes.AlloyFoundry and fl[4].module == ProductionModules.Foundry
        and fl[4].size == 2, "a version-2 fabricator gains an alloy foundry at its largest module's size")
    local g = Economy.Production()
    SaveSchema.apply(schema, g, SaveMigrations.migrate(schema.id, 2, 3, refinery, SaveContext("load")), SaveContext("load"))
    self:check(#g:getLines() == 1, "a version-2 refinery keeps its modules as they were")
    local twice = SaveMigrations.migrate(schema.id, 2, 3, SaveMigrations.migrate(schema.id, 2, 3, {
        lines = { { module = "Fabricator", size = 1, recipe = "GlassironWorks", time = {} },
            { module = "ElectronicsWorks", size = 1, recipe = "CircuitryWorks", time = {} } } }, SaveContext("load")),
        SaveContext("load"))
    self:check(#twice.lines == 3, "a fabricator that already makes circuitry only gains the alloy foundry (%d lines)",
        #twice.lines)


    -- A version-3 shipyard gains the medium, large and very large hull drydocks (v4) at its solo drydock's size.
    local shipyard = { stockCapCycles = 2, lines = {
        { module = "Drydock", size = 2, recipe = "SoloHullDrydock", running = true, progress = 40, cycles = 2, time = {} },
    } }
    self:check(SaveMigrations.canMigrate(schema.id, 3, 4), "a version-3 production save migrates")
    local y = Economy.Production()
    SaveSchema.apply(schema, y, SaveMigrations.migrate(schema.id, 3, 4, shipyard, SaveContext("load")), SaveContext("load"))
    local yl = y:getLines()
    self:check(#yl == 4 and yl[1].running and yl[1].progress == 40 and yl[1].size == 2,
        "a version-3 shipyard keeps its solo drydock and its cycle (%d lines)", #yl)
    local classes = { Recipes.MediumHullDrydock, Recipes.LargeHullDrydock, Recipes.VeryLargeHullDrydock }
    for i, recipe in ipairs(classes) do
        local line = yl[i + 1]
        self:check(line and line.recipe == recipe and line.module == ProductionModules.Drydock and line.size == 2,
            "a version-3 shipyard gains the %s at its solo drydock's size", recipe.name)
    end
    local h = Economy.Production()
    SaveSchema.apply(schema, h, SaveMigrations.migrate(schema.id, 3, 4, { lines = { { module = "Smelter", size = 1,
        recipe = "IronRefinery", time = {} } } }, SaveContext("load")), SaveContext("load"))
    self:check(#h:getLines() == 1, "a version-3 refinery keeps its modules as they were")

    -- A version-4 one gains the compact and heavy hull drydocks (v5), and one it has already it keeps as it is.
    local older = { lines = { { module = "Drydock", size = 2, recipe = "SoloHullDrydock", time = {} },
        { module = "Drydock", size = 1, recipe = "HeavyHullDrydock", cycles = 3, time = {} } } }
    self:check(SaveMigrations.canMigrate(schema.id, 4, 5), "a version-4 production save migrates")
    local c = Economy.Production()
    older = SaveMigrations.migrate(schema.id, 4, 5, older, SaveContext("load"))
    SaveSchema.apply(schema, c, older, SaveContext("load"))
    local cl = c:getLines()
    self:check(#cl == 3 and cl[2].recipe == Recipes.HeavyHullDrydock and cl[2].size == 1 and cl[2].cycles == 3,
        "a version-4 shipyard keeps the drydock it has (%d lines)", #cl)
    self:check(cl[3] and cl[3].recipe == Recipes.CompactHullDrydock and cl[3].size == 2,
        "and gains the one it lacks at its solo drydock's size")

    -- A renamed module type loads through its alias.
    SaveContent.alias("productionModule", "OreSmelter", "Smelter")
    local s = Economy.Production()
    SaveSchema.apply(schema, s, { lines = { { module = "OreSmelter", size = 2, recipe = "IronRefinery" } } },
        SaveContext("load"))
    self:check(s:getLines()[1] and s:getLines()[1].module == ProductionModules.Smelter and s:getLines()[1].size == 2,
        "a renamed module type loads through its alias")
    SaveContent.aliases.productionModule.OreSmelter = nil
end

function StationModulesTest:onInit()
    self.passed, self.failed = 0, 0
    local spacing = ProductionSystem.waitCheckS
    ProductionSystem.waitCheckS = 0
    self:checkContent()
    self:checkSize()
    self:checkSaves()
    ProductionSystem.waitCheckS = spacing
    Log.Info("EconomyStationModulesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StationModulesTest
