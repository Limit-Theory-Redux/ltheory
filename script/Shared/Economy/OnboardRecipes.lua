local Items = require("Shared.Registries.Items")
local Recipes = require("Shared.Definitions.RecipeDefs")

-- Design: doc/script/economy.md (Industry ships)

---The refining a ship can do on board (`OnboardRefineryComponent`): each recipe of `RecipeDefs` that
---refines one ore (an item of Raw Materials) into one material, without the energy cells it takes at a
---station, because the ship's own plant powers it. Kept by ore.
---@class OnboardRecipes
local OnboardRecipes = {}

---@class OnboardRecipe
---@field key string The recipe's key in `RecipeDefs`
---@field ore integer The ore's item id
---@field output integer The material's item id
---@field ratio number Units of material a unit of ore makes
---@field seconds number Simulated seconds a unit of ore takes on one line

---@type table<integer, OnboardRecipe>|nil
local byOre = nil

---@param itemId integer
---@return boolean
local function isOre(itemId)
    local definition = Items:getDefinition(itemId)
    return definition ~= nil and definition.group == "Raw Materials"
end

---@return table<integer, OnboardRecipe>
local function build()
    local cell = Items.Miscellaneous.EnergyCell.id
    local keys = {}
    for key in pairs(Recipes) do keys[#keys + 1] = key end
    table.sort(keys)
    local list = {}
    for _, key in ipairs(keys) do
        local recipe = Recipes[key]
        local ore, count = nil, 0
        for _, stack in ipairs(recipe.inputs or {}) do
            if stack.item.id ~= cell then
                if ore or not isOre(stack.item.id) then
                    ore = false
                    break
                end
                ore, count = stack.item.id, stack.count
            end
        end
        local outputs = recipe.outputs or {}
        -- The first recipe for an ore (by key) is the one its ships run.
        if ore and count > 0 and #outputs == 1 and not list[ore] then
            list[ore] = { key = key, ore = ore, output = outputs[1].item.id, ratio = outputs[1].count / count,
                seconds = recipe.duration / count }
        end
    end
    return list
end

---The recipe a ship runs on board for an ore; nil for an item it doesn't refine.
---@param oreId integer
---@return OnboardRecipe|nil
function OnboardRecipes.forOre(oreId)
    byOre = byOre or build()
    return byOre[oreId]
end

---Every on-board recipe, by ore.
---@return table<integer, OnboardRecipe>
function OnboardRecipes.all()
    byOre = byOre or build()
    return byOre
end

return OnboardRecipes
