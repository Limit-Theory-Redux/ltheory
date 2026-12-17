-- Checks the production chain's content (`RecipeDefs`, `StationEconomyDefs`, `ItemDefs`), so a new
-- recipe or station kind can't leave the chain broken without a test failing:
-- - every item a recipe names has a start price (its own, or worked out from its recipe: `StartPrices`, where
--   markets start), every count is a whole number above 0 and every duration is above 0;
-- - every input comes from somewhere: mined (raw materials, water ice), salvaged (scrap) or made by a
--   recipe; a recipe the chain counts on (not `optional`) only on what is mined, salvaged or made by
--   another such recipe;
-- - every stage pays: what a cycle makes (its outputs at the markets' start prices, and its income) is worth
--   at least `MIN_RATIO` times what it uses;
-- - everything made is used by a recipe or is an end product (a hull, rations);
-- - every recipe is one key of `RecipeDefs` (saves name a line's recipe by its key) and runs at some
--   station kind;
-- - every station kind runs known recipes, starts with stock its recipes use or make, and has a radius
--   range and a stock cap above 0;
-- - the chain closes over the station kinds the industry rules plan (`IndustryDefaults`): every input of their
--   counted lines (not `optional`) is an ore the planner places fields for, salvaged scrap, or made by a
--   counted line of a planned kind, and everything such a line makes is used by one or is an end product.
-- Logs each stage's ratio, each failed check, and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/RecipeChainTest
local Application = require("States.Application")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local StartPrices = require("Shared.Economy.StartPrices")
local IndustryDefaults = require("Config.Gen.Rulesets.IndustryDefaults")
local EconomyPlanner = require("Modules.Spawning.Managers.EconomyPlanner")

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
    for _, stack in ipairs(stacks) do sum = sum + stack.count * StartPrices:of(stack.item.id) end
    return sum
end

---@return string[] keys Sorted, so the log and the checks run in one order
local function sortedKeys(t)
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

---The station kinds a rule can give: a Fixed rule's value (a kind or a list), a Weighted rule's values.
---@param rule table|nil
---@param into table<string, boolean>
local function kindsOfRule(rule, into)
    if not rule then return end
    local values = {}
    if rule.type == Enums.Gen.Rule.Weighted then
        for _, v in ipairs(rule.values or {}) do values[#values + 1] = v.value end
    elseif type(rule.value) == "table" then
        values = rule.value
    else
        values = { rule.value }
    end
    for _, v in ipairs(values) do if type(v) == "string" then into[v] = true end end
end

---The chain closes over the planned station kinds (see the top).
function RecipeChainTest:checkClosure()
    local planned = {}
    for _, key in ipairs({ "chain", "tiers", "producers", "consumers", "firstSmall", "restSmall" }) do
        kindsOfRule(IndustryDefaults[key], planned)
    end
    local supplied = { [Items.Waste.Scrap] = true }
    for _, ore in ipairs(EconomyPlanner.ORES) do supplied[ore] = true end
    local made, used = {}, {}
    local kinds = sortedKeys(planned)
    for _, kind in ipairs(kinds) do
        self:check(StationEconomies[kind] ~= nil, "planned kind %s is a station kind", kind)
        for _, m in ipairs(StationEconomies[kind] and StationEconomies[kind].modules or {}) do
            if not m.recipe.optional then
                for _, stack in ipairs(m.recipe.outputs) do made[stack.item] = true end
                for _, stack in ipairs(m.recipe.inputs) do used[stack.item] = true end
            end
        end
    end
    local inputs, outputs = 0, 0
    for _, kind in ipairs(kinds) do
        for _, m in ipairs(StationEconomies[kind] and StationEconomies[kind].modules or {}) do
            if not m.recipe.optional then
                for _, stack in ipairs(m.recipe.inputs) do
                    inputs = inputs + 1
                    self:check(supplied[stack.item] or made[stack.item],
                        "%s, an input of %s at %s, is mined from the planned fields, salvaged or made by a planned kind",
                        stack.item.name, m.recipe.name, kind)
                end
                for _, stack in ipairs(m.recipe.outputs) do
                    outputs = outputs + 1
                    self:check(used[stack.item] or isEndProduct(stack.item),
                        "%s, made by %s at %s, is used by a planned kind or an end product", stack.item.name,
                        m.recipe.name, kind)
                end
            end
        end
    end
    Log.Info("EconomyRecipeChainTest: the chain closes over %d planned kinds (%s): %d inputs, %d outputs", #kinds,
        table.concat(kinds, ", "), inputs, outputs)
end

function RecipeChainTest:onInit()
    self.passed, self.failed = 0, 0
    local keys = sortedKeys(Recipes)
    StartPrices:compute()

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
                    local price = item.startEquilibriumPrice or StartPrices.prices[item.id]
                    self:check((price or 0) > 0, "%s (in recipe %s) has a start price, its own or from a recipe",
                        item.name, key)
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
    self:checkClosure()

    -- The markets' start prices of what the recipes make, against the items' own.
    local priced = {}
    for id in pairs(StartPrices.prices) do priced[#priced + 1] = id end
    table.sort(priced)
    for _, id in ipairs(priced) do
        local item = Items:getDefinition(id)
        Log.Info("EconomyRecipeChainTest: start price %-22s %7d (its own %s)", item.name, StartPrices.prices[id],
            tostring(item.startEquilibriumPrice))
    end

    Log.Info("EconomyRecipeChainTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RecipeChainTest
