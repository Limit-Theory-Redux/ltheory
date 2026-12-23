---One thing a station can do with its stock: take the inputs, wait, hand back
---the outputs. The port of Legacy's `Systems/Economy/Production.lua` and the
---recipes of `Legacy/GameObjects/Elements/Economy/Content.lua`.
---
---`id` is written by hand in `res/data/recipes.toml` and must
---never change or be reused, for the same reason item ids must not: a station
---records which recipes it runs. `name` is the lookup key, the plain letters
---of the name; `displayName` is the name as written.
--- So many of an item a recipe takes or makes
---@class (exact) RecipeEntry
---@field item ItemDefinition
---@field count integer

---@class (exact) ProductionDefinitionArgs
---@field id integer
---@field name string
---@field displayName? string
---@field class string
---@field duration number
---@field inputs RecipeEntry[]|nil
---@field outputs RecipeEntry[]|nil

local productionClass = Class("ProductionDefinition")
---@class (exact) ProductionDefinition
---@field id integer
---@field name string
---@field displayName string
---@field class string one of the ProductionClass values ("Powerplant", ...)
---@field inputs RecipeEntry[]
---@field outputs RecipeEntry[]
---@field duration number seconds for one run at Legacy's pace
---@field Class { Powerplant: string, Refinery: string, Factory: string, Hullworks: string, Misc: string }
---@field new? fun(args: ProductionDefinitionArgs): ProductionDefinition
---@overload fun(args: ProductionDefinitionArgs): ProductionDefinition
local ProductionDefinition = productionClass

--- What kind of place runs a recipe (Legacy's P0..P4).
ProductionDefinition.Class = {
    Powerplant = "Powerplant", -- P0: makes energy out of fuel or sunlight
    Refinery   = "Refinery",   -- P1: ore and ice into elements
    Factory    = "Factory",    -- P2: elements into parts and goods
    Hullworks    = "Hullworks",    -- P3: parts into hulls and stations
    Misc       = "Misc",       -- P4: everything else
}

---@param args ProductionDefinitionArgs
---@return ProductionDefinition
function ProductionDefinition.new(args)
    assert(args.name, "ProductionDefinition needs a name")
    assert(args.class, "production '" .. args.name .. "' needs a class")
    ---@class (exact) ProductionDefinition
    local self = setmetatable({}, productionClass)
    self.id = args.id
    self.displayName = args.displayName or args.name
    self.name = (args.name:gsub("[^%w]", ""))
    self.class = args.class
    self.inputs = args.inputs or {}
    self.outputs = args.outputs or {}
    self.duration = args.duration or 1
    return self
end

--- The recipe in one line, e.g. "Iron Refinery: Energy Cell x5, Siderite x7 -> Iron x1, Waste x4".
---@return string
function ProductionDefinition:describe()
    ---@param entries RecipeEntry[]
    ---@return string
    local function list(entries)
        if #entries == 0 then return "nothing" end
        ---@type string[]
        local parts = {}
        for _, entry in ipairs(entries) do
            parts[#parts + 1] = string.format("%s ×%d", entry.item.displayName, entry.count)
        end
        return table.concat(parts, ", ")
    end
    return string.format("%s: %s -> %s", self.displayName, list(self.inputs), list(self.outputs))
end

return ProductionDefinition
