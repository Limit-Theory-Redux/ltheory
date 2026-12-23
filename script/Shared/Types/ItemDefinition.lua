---One item of the game's economy. `name` is the key the registry files it
---under: the plain letters of the name (`Siderite`, `ShipEngineThruster`).
---`displayName` is the name as it was written ("Siderite", "Ship Engine,
---Thruster") and is what the UI and the logs show. `id` is
---written by hand in `res/data/items.toml` and must never change:
---see the note in `Shared/Registries/Items.lua`.
--- So many units of one item (cargo, loot, a manifest)
---@class (exact) ItemStack
---@field id integer the item's id
---@field units integer

---@class (exact) ItemDefinitionConstructor
---@field id integer
---@field name string
---@field mass number
---@field volume number|nil
---@field startEquilibriumPrice number|nil
---@field displayName string|nil
---@field description string|nil

local itemDefClass = Class("ItemDefinition")
---@class (exact) ItemDefinition
---@field id integer
---@field group string
---@field name string
---@field displayName string
---@field mass number
---@field volume number
---@field startEquilibriumPrice number|nil
---@field description string|nil
---@field prize boolean|nil
---@field new? fun(args: ItemDefinitionConstructor): ItemDefinition|nil
---@overload fun(args: ItemDefinitionConstructor): ItemDefinition
local ItemDefinition = itemDefClass

---@param args ItemDefinitionConstructor
---@return ItemDefinition|nil
function ItemDefinition.new(args)
    if not args.name then
        Log.Warn("No name Set for ItemDefinition")
        return nil
    end

    ---@class (exact) ItemDefinition
    local self = setmetatable({}, itemDefClass)
    self.id = args.id
    self.name = args.name
    self.displayName = args.displayName or args.name
    self.mass = args.mass
    self.volume = args.volume ~= nil and args.volume or args.mass
    self.startEquilibriumPrice = args.startEquilibriumPrice or nil
    self.description = args.description or nil
    return self
end

return ItemDefinition
