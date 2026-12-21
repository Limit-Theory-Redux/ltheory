local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
-- The drops name items, so the item registry has to be filled first
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")

--- What a destroyed ship drops, by its role, from `res/data/loot.toml`. Read
--- once, on first use.
---@class LootData
local LootData = {}

--- What a wreck may leave of one item (loot.toml)
---@class LootDrop
---@field id integer the item's id
---@field chance number 0..1
---@field min integer units, at least 1
---@field max integer

local FILE = "loot.toml"
---@type table<string, LootDrop[]>|nil
local tables

---@return table<string, LootDrop[]>
local function load()
    if tables then return tables end
    local raw = Toml.load(FILE)
    local t = {} ---@type table<string, LootDrop[]>
    tables = t
    for role, entry in pairs((raw.role or {}) --[[@as table<string, table<string, TableVal>>]]) do
        local f = Fields.of(entry, "loot for role '" .. tostring(role) .. "'", { "drops" })
        local drops = {} ---@type LootDrop[]
        for i, drop in ipairs(f:tbl("drops") --[[@as { item: string, chance: number, min?: integer, max?: integer }[] ]]) do
            -- Inline tables carry no line of their own: errors name the role's
            if type(drop) ~= "table" then f:fail("drop %d is not { item = ..., chance = ... }", i) end
            for k in pairs(drop --[[@as table<string, TableVal>]]) do
                if k ~= "item" and k ~= "chance" and k ~= "min" and k ~= "max" then
                    f:fail("drop %d has an unknown field '%s' (item, chance, min, max)", i, tostring(k))
                end
            end
            local item = Items:getByName(drop.item)
            if not item then
                f:fail("drop %d names no item '%s' (names are as in items.toml)", i, tostring(drop.item))
            end
            local chance = drop.chance
            if type(chance) ~= "number" or chance < 0 or chance > 1 then
                f:fail("drop %d (%s) needs a `chance` from 0 to 1", i, drop.item)
            end
            local min = drop.min == nil and 1 or drop.min
            local max = drop.max == nil and min or drop.max
            if type(min) ~= "number" or type(max) ~= "number" or min < 1 or max < min
                or min % 1 ~= 0 or max % 1 ~= 0 then
                f:fail("drop %d (%s): `min` and `max` must be whole numbers, 1 <= min <= max", i, drop.item)
            end
            assert(item)
            -- (whole numbers, checked above)
            drops[#drops + 1] = { id = item.id, chance = chance, min = math.floor(min --[[@as number]]), max = math.floor(max --[[@as number]]) }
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
