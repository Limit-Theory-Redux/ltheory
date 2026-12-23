local Items = require("Shared.Registries.Items")

---@class (exact) ItemGroupConstructor
---@field name string
---@field items ItemDefinition[]

local itemGroupClass = Class("ItemGroup")
---@class (exact) ItemGroup: ItemGroupConstructor
---@field new? fun(args: ItemGroupConstructor): ItemGroup|nil
---@overload fun(args: ItemGroupConstructor): ItemGroup
local ItemGroup = itemGroupClass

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

    ---@class (exact) ItemGroup
    local self = setmetatable({
        name = args.name,
        items = args.items
    }, itemGroupClass)

    -- Add New ItemDef to Item Registery
    Items:new(args.name, self)

    return self
end

return ItemGroup
