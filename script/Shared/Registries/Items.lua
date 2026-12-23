--- The item registry: every `ItemDefinition` of every `ItemGroup`, reachable
--- by key (`Items.RawMaterials.Siderite`) or by id (`Items:getDefinition(6)`).
---
--- Ids are **written in `res/data/items.toml`, not assigned here**.
--- They are the only part of an item that is allowed to end up in saved games,
--- so they must never change or be reused: adding an item means giving it the
--- next free number, and removing one means leaving its number unused. The
--- registry refuses a missing or duplicate id, so a mistake fails at load
--- rather than silently renaming someone's cargo.
---@class (exact) Items
local Items = {}
---@private
Items.itemCount = 0
---@private
Items.__index = Items
--- Items by their key (the plain letters of the name), for `getByName`
---@type table<string, ItemDefinition>
Items.byName = {}

---@class (exact) ItemId

--- The key an item or a group is filed under: its name with the spaces and
--- the punctuation taken out, so "CMT-20 Drive" is reached as
--- `Items.Equipment.CMT20Drive`.
---@param name string
---@return string
local function keyOf(name)
    return (name:gsub("[^%w]", ""))
end

---@param name string
---@param itemGroup ItemGroup
---@return table<string, ItemDefinition> group the group's items, by name
function Items:new(name, itemGroup)
    name = keyOf(name)
    ---@type table<string, ItemDefinition>
    local group = {}
    local byGroup = self --[[@as table<string, table<string, ItemDefinition>>]]
    byGroup[name] = group
    local byId = self --[[@as table<integer, ItemDefinition>]]

    for _, def in ipairs(itemGroup.items) do
        assert(type(def.id) == "number" and def.id > 0 and def.id % 1 == 0,
            "item '" .. tostring(def.name) .. "' has no id: give it the next free one in res/data/items.toml")
        assert(byId[def.id] == nil,
            "item id " .. def.id .. " is used twice ('" .. tostring(def.name)
            .. "' and '" .. tostring(byId[def.id] and byId[def.id].name) .. "')")
        -- The key and `name` are the plain letters of the name
        -- (Items.RawMaterials.Siderite); `displayName` keeps the spaces and
        -- the punctuation, and is what the UI and the logs show.
        def.name = keyOf(def.name)
        def.group = itemGroup.name
        group[def.name] = def -- for string/hash api e.g. Items.Currency.Credit
        byId[def.id] = def    -- for comp (more memory usage vs string comparison computation)
        self.byName[def.name] = def
        self.itemCount = self.itemCount + 1
    end
    SetLengthMetamethod(group)
    return group
end

---@return integer
function Items:getItemCount()
    return self.itemCount
end

---@param id integer<ItemId>
---@return ItemDefinition|nil
function Items:getDefinition(id)
    local byId = self --[[@as table<integer, ItemDefinition>]]
    local def = byId[id]
    if def then
        return def
    end
    return nil
end

--- An item by name, as written or as a key ("CMT-20 Drive" and
--- "ShipEngineThruster" both find it). The way config and save data should
--- name an item.
---@param name string
---@return ItemDefinition|nil
function Items:getByName(name)
    if type(name) ~= "string" then return nil end
    return self.byName[name] or self.byName[keyOf(name)]
end

--- Whether `item` is a waste/salvage byproduct (group `"Waste"`).
---@param item ItemDefinition|nil
---@return boolean
function Items.isWaste(item)
    return item ~= nil and item.group == "Waste"
end

---@return Items
return Items
