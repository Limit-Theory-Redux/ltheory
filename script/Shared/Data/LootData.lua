local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
-- The drops name items, so the item registry has to be filled first
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")

--- What a destroyed ship drops, by its role, from `res/data/loot.toml`. Read
--- once, on first use.
---@class (exact) LootData
---@field roles fun(): string[]
---@field drops fun(role: string): LootDrop[]|nil
---@field roll fun(role: string, rng: RNG): ItemStack[]
local LootData = {}

--- What a wreck may leave of one item (loot.toml)
---@class (exact) LootDrop
---@field id integer the item's id
---@field chance number 0..1
---@field min integer units, at least 1
---@field max integer

local FILE = "loot.toml"
local ROLE_FIELDS = { "drops" }
local DROP_FIELDS = { "item", "chance", "min", "max" }
---@type table<string, LootDrop[]>|nil
local tables

---@return table<string, LootDrop[]>
local function load()
    if tables then return tables end
    local raw = Fields.of(Toml.load(FILE), FILE)
    local t = {} ---@type table<string, LootDrop[]>
    tables = t
    for role, f in pairs(raw:optSubMap("role", ROLE_FIELDS) or {}) do
        local drops = {} ---@type LootDrop[]
        for i, df in ipairs(f:subList("drops", "loot for role '" .. tostring(role) .. "'", DROP_FIELDS)) do
            local itemName = df:str("item")
            local item = Items:getByName(itemName)
            if not item then
                f:fail("drop %d names no item '%s' (names are as in items.toml)", i, itemName)
            end
            local chance = df:num("chance")
            if chance < 0 or chance > 1 then
                f:fail("drop %d (%s) needs a `chance` from 0 to 1", i, itemName)
            end
            local minVal = df:optInt("min") or 1
            local maxVal = df:optInt("max") or minVal
            if minVal < 1 or maxVal < minVal then
                f:fail("drop %d (%s): `min` and `max` must be whole numbers, 1 <= min <= max", i, itemName)
            end
            assert(item)
            drops[#drops + 1] = { id = item.id, chance = chance, min = minVal, max = maxVal }
        end
        t[role] = drops
    end
    return t
end

--- Every role with a loot table, sorted (for tools).
---@return string[]
function LootData.roles()
    ---@type string[]
    local list = {}
    for role in pairs(load()) do list[#list + 1] = role end
    table.sort(list)
    return list
end

--- A role's drops (nil: it drops nothing).
---@param role string
---@return LootDrop[]|nil
function LootData.drops(role)
    return load()[role]
end

--- Roll what a wreck of `role` leaves, possibly nothing.
---@param role string
---@param rng RNG
---@return ItemStack[]
function LootData.roll(role, rng)
    local contents = {} ---@type ItemStack[]
    for _, drop in ipairs(load()[role] or {}) do
        if rng:getUniform() < drop.chance then
            contents[#contents + 1] = { id = drop.id, units = rng:getInt(drop.min, drop.max) }
        end
    end
    return contents
end

return LootData
