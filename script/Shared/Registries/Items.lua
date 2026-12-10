---@class Items
local Items = {}
---@private
Items.itemCount = 0
---@private
Items.__index = Items

---@class ItemId

local itemId = 0

---@param name string
---@param itemGroup ItemGroup
function Items:new(name, itemGroup)
    name = name:gsub(" ", "")
    self[name] = {}

    for _, def in ipairs(itemGroup.items) do
        itemId = itemId + 1
        def.id = itemId
        def.name = def.name:gsub(" ", "")
        def.group = itemGroup.name
        self[name][def.name] = def -- for string/hash api e.g. Items.Virtual.Credit
        self[itemId] = def         -- for comp (more memory usage vs string comparison computation)
        self.itemCount = self.itemCount + 1
    end
    SetLengthMetamethod(self[name])
    return self[name]
end

---@return integer
function Items:getItemCount()
    return self.itemCount
end

---@param id integer<ItemId>
---@return ItemDefinition|nil
function Items:getDefinition(id)
    local def = self[id]
    if def then
        return def
    end
    return nil
end

---An item's name as players read it: the registry keeps names without spaces ("IronOre"), this
---spaces them again ("Iron Ore"); the id itself for an unknown item.
---@param id integer
---@return string
function Items:displayName(id)
    local def = self:getDefinition(id)
    if not def then return tostring(id) end
    local spaced = def.name:gsub("(%l)(%u)", "%1 %2"):gsub(",(%S)", ", %1")
    return spaced
end

---@return Items
return Items
