---One item of the game's economy. `name` is the key the registry files it
---under: the plain letters of the name (`Siderite`, `ShipEngineThruster`).
---`displayName` is the name as it was written ("Siderite", "Ship Engine,
---Thruster") and is what the UI and the logs show. `id` is
---written by hand in `res/data/items.toml` and must never change:
---see the note in `Shared/Registries/Items.lua`.
--- So many units of one item (cargo, loot, a manifest)
---@class ItemStack
---@field id integer the item's id
---@field units integer

---@class ItemDefinition
---@field id integer
---@field group string
---@field name string
---@field displayName string
---@field mass number
---@field volume number
---@field startEquilibriumPrice number|nil
---@field description string|nil
---@field prize boolean|nil
---@overload fun(args: {id: integer, name: string, mass: number, volume: number|nil, startEquilibriumPrice: number|nil, displayName: string|nil, description: string|nil}): ItemDefinition
local ItemDefinition = Class("ItemDefinition")

function ItemDefinition.new(args)
    if not args.name then
        Log.Warn("No name Set for ItemDefinition")
        return nil
    end

    ---@class ItemDefinition
    local self = setmetatable({}, ItemDefinition --[[@as table]])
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
