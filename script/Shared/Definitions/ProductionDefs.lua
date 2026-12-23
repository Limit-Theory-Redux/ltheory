-- Types --
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local Productions = require("Shared.Registries.Productions")
-- The recipes name items, so the item registry has to be filled first.
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")

-- What a station can make out of what it holds: the production chains of the
-- game, from res/data/recipes.toml (its header explains every field). Read
-- doc/items.md for the chains as a whole.
--
-- A recipe's id is permanent: a station records which recipes it runs, so
-- renumbering would change what every station in a saved game produces.
--
-- `duration` is Legacy's seconds for one run; the production system scales
-- them by `Config.game.production.timeScale`.

local FIELDS = { "id", "name", "class", "duration", "inputs", "outputs" }
local ENTRY_FIELDS = { "item", "count" }

local file = Toml.load("recipes.toml")
if type(file.recipe) ~= "table" or #file.recipe == 0 then
    error("res/data/recipes.toml has no [[recipe]] entries", 0)
end

--- A recipe's `inputs` or `outputs`, checked.
---@param f Fields
---@param key string
---@return RecipeEntry[]
local function entries(f, key)
    local list = f:subList(key, f.kind .. "." .. key, ENTRY_FIELDS)
    local out = {} ---@type RecipeEntry[]
    for i, ef in ipairs(list) do
        local itemName = ef:str("item")
        local item = Items:getByName(itemName)
        if not item then
            f:fail("%s, entry %d names no item '%s' (names are as in items.toml)", key, i, itemName)
        end
        local count = ef:int("count", 1)
        assert(item)
        out[#out + 1] = { item = item, count = count }
    end
    return out
end

---@type table<integer, string>
local ids = {}
---@type table<string, string>
local names = {}
for _, f in ipairs(Fields.of(file, "recipes.toml"):subList("recipe", "recipe", FIELDS)) do
    local id = f:id()
    f:unique(ids, id)
    local name = f:str("name")
    local key = name:gsub("[^%w]", "")
    if names[key] then f:fail("has the same name as '%s'", names[key]) end
    names[key] = name
    local outputs = entries(f, "outputs")
    if #outputs == 0 then f:fail("makes nothing: `outputs` is empty") end
    Productions:add(ProductionDefinition {
        id = id,
        name = name,
        class = f:oneOf("class", ProductionDefinition.Class),
        duration = f:num("duration", 0.001),
        inputs = entries(f, "inputs"),
        outputs = outputs,
    })
end

return Productions
