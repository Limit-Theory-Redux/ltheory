--- Salvaging an item for parts: what no market will take can still be
--- broken down at a station. A made item gives back a random share of what
--- its recipe put in (Config.game.factory.salvage); anything else, scrap by
--- its mass.
local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")

---@class (exact) ItemSalvage
---@field recipeFor fun(itemId: integer): ProductionDefinition|nil
---@field can fun(item: ItemDefinition): boolean
---@field salvage fun(store: StockComponent, item: ItemDefinition, units: integer, overflow: StockComponent|nil): { item: ItemDefinition, units: integer }[]|nil
---@field describe fun(parts: { item: ItemDefinition, units: integer }[]): string
local ItemSalvage = {}

-- The recipe classes an item is broken back down from (not refined ore:
-- steel does not come apart into rock)
local CLASSES = { Factory = true, Hullworks = true }

---@type table<integer, ProductionDefinition|false>|nil
local byOutput = nil

--- The recipe that makes an item (its first output), or nil.
---@param itemId integer
---@return ProductionDefinition|nil
function ItemSalvage.recipeFor(itemId)
    if not byOutput then
        byOutput = {}
        for _, def in ipairs(Productions:getAll()) do
            local out = def.outputs[1]
            if CLASSES[def.class] and out and byOutput[out.item.id] == nil then
                byOutput[out.item.id] = def
            end
        end
    end
    return byOutput[itemId] or nil
end

-- What is not made but mined or refined does not come apart
local RAW = { ["Waste"] = true, ["Raw Materials"] = true, ["Refined Materials"] = true, ["Gases"] = true }

--- Whether an item can be salvaged at all (not waste or materials, not a hull).
---@param item ItemDefinition
---@return boolean
function ItemSalvage.can(item)
    if RAW[item.group or ""] then return false end
    local Hulls = require("Shared.Registries.Hulls")
    return Hulls:forItem(item.id) == nil
end

--- Break `units` of an item in `store` down; the parts go back into the
--- same store, and what does not fit into `overflow` (the station storage
--- for a ship's hold). Returns the parts given, `{ item, units }`, or nil
--- when nothing was taken.
---@param store StockComponent
---@param item ItemDefinition
---@param units integer
---@param overflow StockComponent|nil
---@return { item: ItemDefinition, units: integer }[]|nil
function ItemSalvage.salvage(store, item, units, overflow)
    if units <= 0 or not ItemSalvage.can(item) then return nil end
    local taken = store:remove(item.id, units)
    if taken <= 0 then return nil end
    local cfg = Config.game.factory.salvage
    local share = cfg.minShare + math.random() * (cfg.maxShare - cfg.minShare)

    ---@type { item: ItemDefinition, units: integer }[]
    local parts = {}
    local recipe = ItemSalvage.recipeFor(item.id)
    if recipe then
        local made = recipe.outputs[1].count
        for _, input in ipairs(recipe.inputs) do
            local n = math.floor(input.count * taken / made * share + math.random())
            if n > 0 then parts[#parts + 1] = { item = input.item, units = n } end
        end
    else
        local scrap = Items:getByName("Hull Scrap")
        if scrap then
            local n = math.max(1, math.floor((item.mass or 0) * taken * share / math.max(1, scrap.mass or 1)))
            parts[#parts + 1] = { item = scrap, units = n }
        end
    end

    for _, p in ipairs(parts) do
        local added = store:add(p.item.id, p.units)
        if added < p.units and overflow then overflow:add(p.item.id, p.units - added) end
    end
    return parts
end

--- "3 Steel, 12 Glassiron" for a notice.
---@param parts { item: ItemDefinition, units: integer }[]
---@return string
function ItemSalvage.describe(parts)
    ---@type string[]
    local bits = {}
    for _, p in ipairs(parts) do
        bits[#bits + 1] = string.format("%d %s", p.units, p.item.displayName)
    end
    return #bits > 0 and table.concat(bits, ", ") or "nothing usable"
end

return ItemSalvage
