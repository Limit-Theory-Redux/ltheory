-- Checks that production lines which wait (stocked, starved or blocked) look at their inventory only
-- every `ProductionSystem.waitCheckS` and still make what they made when they looked every step: the
-- same station is run for a simulated hour, fed and sold from on a fixed schedule, once looking every
-- step and once at the default spacing. Each line's cycles must match within a few, each line's time
-- must add up to the hour in both runs, and the spaced run must look at its stock far less often.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/ProductionWaitTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")

---@class EconomyProductionWaitTest: Application
local ProductionWaitTest = Subclass("EconomyProductionWaitTest", Application)

local STEP_S = 1 / 60
local HOUR_S = 3600

function ProductionWaitTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyProductionWaitTest: " .. what .. " failed", ...)
    end
end

---Runs a refinery and foundry for an hour with the given spacing between a waiting line's looks:
---ore and energy come in on a schedule, and steel and some iron are taken out as if sold. Ore comes
---in bursts with gaps between, so the lines go starved, stocked and running in turn.
---@param waitCheckS number
---@return { cycles: integer[], time: ProductionTime[], looks: integer }
function ProductionWaitTest:run(waitCheckS)
    local ore, energy = Items.RawMaterials.IronOre.id, Items.Miscellaneous.EnergyCell.id
    local iron, steel = Items.RefinedMaterials.Iron.id, Items.RefinedMaterials.Steel.id
    local station = Entity.Create("Works", Economy.Inventory(1e9),
        Economy.Production({ { module = ProductionModules.Smelter, recipe = Recipes.IronRefinery, size = 1 },
            { module = ProductionModules.Foundry, recipe = Recipes.SteelFoundry, size = 1 } }, 4))
    local inventory = station:get(Economy.Inventory)
    local production = station:get(Economy.Production)

    local looks = 0
    local isStocked = ProductionSystem.isStocked
    ProductionSystem.isStocked = function(...)
        looks = looks + 1
        return isStocked(...)
    end
    local spacing = ProductionSystem.waitCheckS
    ProductionSystem.waitCheckS = waitCheckS

    local t, nextFeed, nextSale = 0, 0, 0
    while t < HOUR_S do
        if t >= nextFeed then
            -- Bursts: plenty for ten minutes of every twenty, nothing in between.
            if t % 1200 < 600 then
                InventoryManager:add(inventory, ore, 3)
                InventoryManager:add(inventory, energy, 2)
            end
            nextFeed = nextFeed + 7
        end
        if t >= nextSale then
            -- Steel sells in lots now and then, so the foundry stocks up between them.
            if t % 900 < 300 then InventoryManager:remove(inventory, steel, math.min(6, InventoryManager:count(inventory, steel))) end
            InventoryManager:remove(inventory, iron, math.min(1, InventoryManager:count(inventory, iron)))
            nextSale = nextSale + 30
        end
        ProductionSystem:update(STEP_S)
        t = t + STEP_S
    end

    ProductionSystem.isStocked = isStocked
    ProductionSystem.waitCheckS = spacing
    local result = { cycles = {}, time = {}, looks = looks }
    for i, line in ipairs(production:getLines()) do
        result.cycles[i] = line.cycles
        result.time[i] = { running = line.time.running, stocked = line.time.stocked,
            starved = line.time.starved, blocked = line.time.blocked }
    end
    Registry:destroyEntity(station)
    return result
end

function ProductionWaitTest:onInit()
    self.passed, self.failed = 0, 0
    local spacing = ProductionSystem.waitCheckS
    self:check(spacing > 0, "waiting lines look at their stock less often than every step (%s s)", spacing)

    local everyStep = self:run(0)
    local spaced = self:run(spacing)

    for i, cycles in ipairs(everyStep.cycles) do
        local other = spaced.cycles[i]
        Log.Info("EconomyProductionWaitTest: line %d made %d cycles looking every step, %d every %s s", i, cycles,
            other, spacing)
        self:check(cycles > 3, "line %d ran in the hour (%d cycles)", i, cycles)
        self:check(math.abs(cycles - other) <= math.max(2, 0.03 * cycles),
            "line %d makes as much with spaced looks (%d against %d cycles)", i, other, cycles)
        for name, result in pairs({ everyStep = everyStep, spaced = spaced }) do
            local time = result.time[i]
            local all = time.running + time.stocked + time.starved + time.blocked
            self:check(math.abs(all - HOUR_S) < 1, "line %d's time adds up to the hour (%s: %.2f s)", i, name, all)
        end
        local states = 0
        for _, state in ipairs({ "stocked", "starved" }) do
            if everyStep.time[i][state] > 60 then states = states + 1 end
        end
        self:check(states > 0, "line %d waited a while, so the spacing was tried", i)
    end
    Log.Info("EconomyProductionWaitTest: %d stock looks every step, %d spaced", everyStep.looks, spaced.looks)
    self:check(spaced.looks * 10 < everyStep.looks, "spaced looks are far fewer (%d against %d)", spaced.looks,
        everyStep.looks)

    Log.Info("EconomyProductionWaitTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ProductionWaitTest
