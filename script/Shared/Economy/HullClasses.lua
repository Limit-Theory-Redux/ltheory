local Items = require("Shared.Registries.Items")

---The shipyard hull a ship kind is built from: the item `ShipHull,<class>` of its `hullClass` (`ShipKindDefs`,
---"Solo" by default), made by that class's drydock recipe. It also sets the hull size its ships are built at
---(`sizeOf`), for a kind with no size of its own (`HullStyleDefs.radiusOf`); how long they are is the kind's size
---tier (`tierOf`), which its icon shows. A class's `weight` is its hull's start
---price in solo hulls, rounded: what a ship of the kind costs where there is no shipyard (in solo hulls'
---prices) and what it counts for in the history's fleets.
---@class HullClasses
local HullClasses = Class("HullClasses", function(self)
    ---@type table<string, RecipeDefinition|false> Class -> its drydock recipe, once looked up
    self.recipes = {}
    ---@type table<string, integer> Kind -> its size tier, once looked up
    self.tiers = {}
end)

---@param kind string|nil A `ShipKindDefs` key
---@return string
function HullClasses:classOf(kind)
    local def = require("Shared.Definitions.ShipKindDefs")[kind or ""]
    return def and def.hullClass or "Solo"
end

---The hull size of the kind (`Enums.ShipHulls`): its class's.
---@param kind string|nil
---@return integer
function HullClasses:sizeOf(kind)
    return Enums.ShipHulls[self:classOf(kind)] or Enums.ShipHulls.Solo
end

---How long a ship of the kind is, in metres: the middle of its kind's own sizes, else its hull class's size.
---@param kind string|nil
---@return number
function HullClasses:lengthOf(kind)
    local radiusM = kind and require("Shared.Definitions.HullStyleDefs").radiusOf(kind)
    if radiusM then return radiusM[1] + radiusM[2] end
    local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
    return 2 * Config.game.shipHulls.scale[self:sizeOf(kind)] / ScaleConfig:toGameUnits(1, "starSystem")
end

---The size tier of the kind's ships (`ShipTierDefs`), 1 to 7.
---@param kind string|nil
---@return integer
function HullClasses:tierOf(kind)
    kind = kind or ""
    if not self.tiers[kind] then
        self.tiers[kind] = require("Shared.Definitions.ShipTierDefs").ofLength(self:lengthOf(kind))
    end
    return self.tiers[kind]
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
    return self:recipeOfClass(self:classOf(kind))
end

---The drydock recipe that makes hulls of a size, or nil when none does.
---@param size integer `Enums.ShipHulls`
---@return RecipeDefinition|nil
function HullClasses:recipeOfSize(size)
    for class, value in pairs(Enums.ShipHulls) do
        if value == size then return Items.Constructs["ShipHull," .. class] and self:recipeOfClass(class) or nil end
    end
    return nil
end

---@param class string
---@return RecipeDefinition|nil
function HullClasses:recipeOfClass(class)
    if self.recipes[class] == nil then
        local itemId = Items.Constructs["ShipHull," .. class].id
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
