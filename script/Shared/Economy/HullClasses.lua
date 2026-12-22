local Items = require("Shared.Registries.Items")

---The shipyard hull a ship kind is built from: the item `ShipHull,<class>` of its `hullClass` (`ShipKindDefs`,
---"Solo" by default), made by that class's drydock recipe. A kind's class is its one hull value: it also
---sets the hull size its ships are built at and shown by (`sizeOf`). A class's `weight` is its hull's start
---price in solo hulls, rounded: what a ship of the kind costs where there is no shipyard (in solo hulls'
---prices) and what it counts for in the history's fleets.
---@class HullClasses
local HullClasses = Class("HullClasses", function(self)
    ---@type table<string, RecipeDefinition|false> Class -> its drydock recipe, once looked up
    self.recipes = {}
end)

---@param kind string|nil A `ShipKindDefs` key
---@return string
function HullClasses:classOf(kind)
    local def = require("Shared.Definitions.ShipKindDefs")[kind or ""]
    return def and def.hullClass or "Solo"
end

---The hull size a ship of the kind is built at and its icon shows (`Enums.ShipHulls`): its class's.
---@param kind string|nil
---@return integer
function HullClasses:sizeOf(kind)
    return Enums.ShipHulls[self:classOf(kind)] or Enums.ShipHulls.Solo
end

---The hull item a ship of the kind is built from.
---@param kind string|nil
---@return integer itemId
function HullClasses:itemOf(kind)
    return Items.Constructs["ShipHull," .. self:classOf(kind)].id
end

---The drydock recipe that makes the kind's hull, or nil when none does.
---@param kind string|nil
---@return RecipeDefinition|nil
function HullClasses:recipeOf(kind)
    local class = self:classOf(kind)
    if self.recipes[class] == nil then
        local itemId = self:itemOf(kind)
        self.recipes[class] = false
        for _, recipe in pairs(require("Shared.Definitions.RecipeDefs")) do
            for _, output in ipairs(type(recipe) == "table" and recipe.outputs or {}) do
                if output.item.id == itemId then self.recipes[class] = recipe end
            end
        end
    end
    return self.recipes[class] or nil
end

---What the kind's hull is worth in solo hulls, at their start prices (1 at least).
---@param kind string|nil
---@return integer
function HullClasses:weightOf(kind)
    local StartPrices = require("Shared.Economy.StartPrices")
    local solo = StartPrices:of(Items.Constructs["ShipHull,Solo"].id)
    return math.max(1, math.floor(StartPrices:of(self:itemOf(kind)) / solo + 0.5))
end

return HullClasses()
