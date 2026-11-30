local Items = require("Shared.Registries.Items")

---The items' start prices: where a market's price for an item starts (`MarketplaceSystem:getStartPrice`).
---An item no recipe makes from inputs (an ore, a gas, an energy cell) keeps its definition's
---`startEquilibriumPrice`. An item a recipe makes is priced from that recipe's inputs: their start
---prices for one unit of output, raised by `margin`, so each stage of a chain pays its maker over its
---inputs' cost at the start prices. Made by several recipes, the cheapest prices it. The prices are
---worked out once, through the chain from its raw goods, the first time one is asked for.
---@class StartPrices
local StartPrices = Class("StartPrices", function(self)
    -- What a stage adds over its inputs' cost.
    self.margin = 0.2
    -- An item with neither a recipe nor a price of its own.
    self.defaultPrice = 100
    ---@type table<integer, number>|nil Item id -> start price, once worked out
    self.prices = nil
end)

---The item's definition's own price, or nil.
---@param itemId integer
---@return number|nil
local function ownPrice(itemId)
    local definition = Items:getDefinition(itemId)
    return definition and definition.startEquilibriumPrice or nil
end

---Works the prices out: every item a recipe with inputs makes, from its inputs, in passes until no
---price changes (a chain is priced from its raw goods up).
function StartPrices:compute()
    local Recipes = require("Shared.Definitions.RecipeDefs")
    local prices, made = {}, {}
    for _, recipe in pairs(Recipes) do
        if #recipe.inputs > 0 then
            for _, stack in ipairs(recipe.outputs) do made[stack.item.id] = true end
        end
    end
    ---The price of an input now: its own (raw) or worked out so far.
    local function priceOf(itemId)
        if made[itemId] then return prices[itemId] end
        return ownPrice(itemId) or self.defaultPrice
    end
    -- A chain is at most as long as there are recipes.
    local names = {}
    for name in pairs(Recipes) do names[#names + 1] = name end
    table.sort(names)
    for _ = 1, #names do
        local changed = false
        for _, name in ipairs(names) do
            local recipe = Recipes[name]
            if #recipe.inputs > 0 and #recipe.outputs > 0 then
                local cost, known = 0, true
                for _, stack in ipairs(recipe.inputs) do
                    local price = priceOf(stack.item.id)
                    if not price then known = false break end
                    cost = cost + price * stack.count
                end
                if known then
                    local units = 0
                    for _, stack in ipairs(recipe.outputs) do units = units + stack.count end
                    local price = math.ceil(cost / units * (1 + self.margin))
                    for _, stack in ipairs(recipe.outputs) do
                        local id = stack.item.id
                        if not prices[id] or price < prices[id] then
                            prices[id], changed = price, true
                        end
                    end
                end
            end
        end
        if not changed then break end
    end
    self.prices = prices
    local ids = {}
    for id in pairs(prices) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        Log.Debug("[StartPrices] %s: %d from its inputs (its own %s)", Items:getDefinition(id).name, prices[id],
            tostring(ownPrice(id)))
    end
end

---The item's start price.
---@param itemId integer
---@return number
function StartPrices:of(itemId)
    if not self.prices then self:compute() end
    return self.prices[itemId] or ownPrice(itemId) or self.defaultPrice
end

return StartPrices()
