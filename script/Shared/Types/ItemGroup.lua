local Items = require("Shared.Registries.Items")

---@class ItemGroupConstructor
---@field name string
---@field items ItemDefinition[]

---@class ItemGroup: ItemGroupConstructor
---@overload fun(args: ItemGroupConstructor): ItemGroup
local ItemGroup = Class("ItemGroup")

---@param args ItemGroupConstructor
---@return ItemGroup|nil
function ItemGroup.new(args)
    if not args.name then
        Log.Warn("No name set for ItemGroup")
        return nil
    elseif Items[args.name] then
        Log.Warn("Attempting to Recreate ItemGroup: " .. args.name)
        return Items[args.name]
    end

    ---@class ItemGroup
    local self = setmetatable({
        name = args.name,
        items = args.items
    }, ItemGroup --[[@as table<string, unknown>]])

    -- Add New ItemDef to Item Registery
    Items:new(args.name, self)

    return self
end

return ItemGroup
