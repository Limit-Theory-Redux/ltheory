-- Checks the production chain's content (`RecipeDefs`, `StationEconomyDefs`, `ItemDefs`), so a new
-- recipe or station kind can't leave the chain broken without a test failing:
-- - every item a recipe names has a start price, every count is a whole number above 0 and every
--   duration is above 0;
-- - every input comes from somewhere: mined (raw materials, water ice), salvaged (scrap) or made by a
--   recipe; a recipe the chain counts on (not `optional`) only on what is mined, salvaged or made by
--   another such recipe;
-- - every stage pays: what a cycle makes (its outputs at their start prices, and its income) is worth at
--   least `MIN_RATIO` times what it uses;
-- - everything made is used by a recipe or is an end product (a hull, rations);
-- - every recipe is one key of `RecipeDefs` (saves name a line's recipe by its key) and runs at some
--   station kind;
-- - every station kind runs known recipes, starts with stock its recipes use or make, and has a radius
--   range and a stock cap above 0.
-- Logs each stage's ratio, each failed check, and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/RecipeChainTest
local Application = require("States.Application")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

---@class EconomyRecipeChainTest: Application
local RecipeChainTest = Subclass("EconomyRecipeChainTest", Application)

-- What a stage's outputs (and income) must be worth over its inputs, at the start prices.
local MIN_RATIO = 1.1

function RecipeChainTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyRecipeChainTest: " .. what .. " failed", ...)
    end
end

---Whether an item comes into the economy without a recipe: mined from rocks and fields, or salvaged.
---@param item ItemDefinition
---@return boolean
local function isGathered(item)
    return item.group == "Raw Materials" or item == Items.Consumables.WaterIce or item == Items.Waste.Scrap
end

---Whether an item is an end product: used by the game rather than by another recipe (hulls are bought
---for ships, rations feed crews).
---@param item ItemDefinition
---@return boolean
local function isEndProduct(item)
    return item.group == "Constructs" or item == Items.Consumables.Rations
end

---@param stacks RecipeStack[]
---@return number
local function worth(stacks)
    local sum = 0
    for _, stack in ipairs(stacks) do sum = sum + stack.count * (stack.item.startEquilibriumPrice or 0) end
    return sum
end

---@return string[] keys Sorted, so the log and the checks run in one order
local function sortedKeys(t)
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

function RecipeChainTest:onInit()
    self.passed, self.failed = 0, 0
    local keys = sortedKeys(Recipes)

    -- One key a recipe, and what the chain makes.
    local keyOf, made, madeByChain, used = {}, {}, {}, {}
    for _, key in ipairs(keys) do
        local recipe = Recipes[key]
        self:check(keyOf[recipe] == nil, "recipe %s has one key (also %s)", key, tostring(keyOf[recipe]))
        keyOf[recipe] = key
        for _, stack in ipairs(recipe.outputs) do
            made[stack.item] = true
            if not recipe.optional then madeByChain[stack.item] = true end
        end
        for _, stack in ipairs(recipe.inputs) do used[stack.item] = true end
    end

    for _, key in ipairs(keys) do
        local recipe = Recipes[key]
        self:check(type(recipe.name) == "string" and #recipe.name > 0, "recipe %s has a name", key)
        self:check(type(recipe.duration) == "number" and recipe.duration > 0, "recipe %s takes time", key)
        self:check(#recipe.outputs > 0 or (recipe.income or 0) > 0, "recipe %s makes something or pays", key)
        for _, list in ipairs({ recipe.inputs, recipe.outputs }) do
            for _, stack in ipairs(list) do
                local item = stack.item
                self:check(item ~= nil and item.id ~= nil, "recipe %s names known items", key)
                if item then
                    self:check(stack.count > 0 and stack.count == math.floor(stack.count),
                        "recipe %s takes or makes a whole number of %s", key, item.name)
                    self:check((item.startEquilibriumPrice or 0) > 0, "%s (in recipe %s) has a start price", item.name,
                        key)
                end
            end
        end
        for _, stack in ipairs(recipe.inputs) do
            local item = stack.item
            if recipe.optional then
                self:check(isGathered(item) or made[item], "%s, an input of %s, is mined, salvaged or made", item.name,
                    key)
            else
                self:check(isGathered(item) or madeByChain[item],
                    "%s, an input of %s, is mined, salvaged or made by the chain (not only by a sideline)", item.name,
                    key)
            end
        end
        for _, stack in ipairs(recipe.outputs) do
            self:check(used[stack.item] or isEndProduct(stack.item), "%s, made by %s, is used or an end product",
                stack.item.name, key)
        end
        if #recipe.inputs > 0 then
            local cost, value = worth(recipe.inputs), worth(recipe.outputs) + (recipe.income or 0)
            local ratio = cost > 0 and value / cost or math.huge
            Log.Info("EconomyRecipeChainTest: %-28s uses %7.0f, makes %7.0f: x%.2f", key, cost, value, ratio)
            self:check(ratio >= MIN_RATIO, "recipe %s pays (its cycle makes x%.2f of what it uses, at least x%.2f)",
                key, ratio, MIN_RATIO)
        end
    end

    -- Station kinds: their modules run known recipes, sensible stock, every recipe run somewhere.
    local runs = {}
    for _, kind in ipairs(sortedKeys(StationEconomies)) do
        local def = StationEconomies[kind]
        local handles = {}
        for _, m in ipairs(def.modules) do
            local recipe = m.recipe
            self:check(keyOf[recipe] ~= nil, "station kind %s runs recipes of RecipeDefs", kind)
            runs[recipe] = true
            for _, list in ipairs({ recipe.inputs, recipe.outputs }) do
                for _, stack in ipairs(list) do handles[stack.item] = true end
            end
        end
        for _, stack in ipairs(def.stock or {}) do
            self:check(handles[stack.item], "station kind %s starts with %s, which its recipes use or make", kind,
                stack.item and stack.item.name or "?")
        end
        self:check(def.radiusM and def.radiusM[1] > 0 and def.radiusM[2] >= def.radiusM[1],
            "station kind %s has a radius range", kind)
        self:check(def.stockCapCycles == nil or def.stockCapCycles > 0, "station kind %s has a stock cap above 0", kind)
    end
    for _, key in ipairs(keys) do
        self:check(runs[Recipes[key]], "recipe %s runs at some station kind", key)
    end

    Log.Info("EconomyRecipeChainTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RecipeChainTest
