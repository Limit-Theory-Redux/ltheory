local Component = require("Core.ECS.Component")
local Item = require("Modules.Economy.Components.ItemComponent")

---Item stacks held by an entity: item entities (`ItemComponent` + `QuantityComponent`), by item id.
---A capacity limits the total mass of the stacks; an inventory without one holds any amount. The
---stacks are destroyed with the inventory. Change the contents through `InventoryManager`, which
---keeps one stack per item and the capacity.
---@class InventoryComponent: Component
---@field items table<integer, table<integer, Entity>> Item id -> entity id -> item entity
---@field capacity number|nil Most total mass held; nil for no limit
---@field accepts table<string, boolean>|nil What it takes, by item group or item name; anything when nil
---@overload fun(self: InventoryComponent, capacity: number|nil): InventoryComponent subclass internal
---@overload fun(capacity: number|nil): InventoryComponent subclass external
local InventoryComponent = Subclass("InventoryComponent", Component, function(self, capacity)
    self:setComponentName("EconomyInventory")

    self:init(capacity)
end)

-- The inventories changed since they were last taken (`takeChanged`); one that is gone meanwhile is let go.
local changed = setmetatable({}, { __mode = "k" })

---Marks its contents as changed. `InventoryManager` does so for a stack's quantity.
function InventoryComponent:touch()
    changed[self] = true
end

---The inventories whose contents have changed since the last call.
---@return table<InventoryComponent, boolean>
function InventoryComponent.takeChanged()
    local taken = changed
    if next(taken) then changed = setmetatable({}, { __mode = "k" }) end
    return taken
end

---@param capacity number|nil
function InventoryComponent:init(capacity)
    self.items = {}
    self.capacity = capacity
    -- Mass kept free for goods out on open asks, by order id (`InventoryManager:reserve`).
    self.reserved = {}
    SetLengthMetamethod(self.items)
end

function InventoryComponent:getInventory()
    return self.items
end

---@return number|nil capacity
function InventoryComponent:getCapacity()
    return self.capacity
end

---@return table<integer, number> reserved Mass kept free for goods out on open asks, by order id
function InventoryComponent:getReserved()
    return self.reserved
end

---@param capacity number|nil
function InventoryComponent:setCapacity(capacity)
    self.capacity = capacity
end

---What it takes (a tanker's hold: gases and liquids), by item group or item name (`Items`' names, without
---spaces); anything when nil.
---@param accepts string[]|nil
function InventoryComponent:setAccepts(accepts)
    if not accepts then
        self.accepts = nil
        return
    end
    self.accepts = {}
    for _, name in ipairs(accepts) do self.accepts[name] = true end
end

---@return string[]|nil accepts Sorted, or nil for anything
function InventoryComponent:getAccepts()
    if not self.accepts then return nil end
    local list = {}
    for name in pairs(self.accepts) do list[#list + 1] = name end
    table.sort(list)
    return list
end

---@param itemEntity Entity
function InventoryComponent:addItem(itemEntity)
    local itemId = itemEntity:get(Item):getItem()

    if not self.items[itemId] then
        self.items[itemId] = {}
    end
    self.items[itemId][itemEntity.id] = itemEntity
    self:touch()
end

---@param itemEntity Entity
function InventoryComponent:removeItem(itemEntity)
    local itemId = itemEntity:get(Item):getItem()

    if self.items[itemId] and self.items[itemId][itemEntity.id] then
        local removed = self.items[itemId][itemEntity.id]
        self.items[itemId][itemEntity.id] = nil
        self:touch()
        if next(self.items[itemId]) == nil then
            self.items[itemId] = nil
        end
        return removed
    end
    return nil
end

---@param id integer<ItemId>
function InventoryComponent:getItems(id)
    return self.items[id] or {}
end

---Destroys the stacks with the entity that held them.
function InventoryComponent:onDestroy()
    local Registry = require("Core.ECS.Registry")
    for _, stacks in pairs(self.items) do
        for _, itemEntity in pairs(stacks) do
            if Registry:hasEntity(itemEntity) then Registry:destroyEntity(itemEntity) end
        end
    end
    self.items = {}
end

return InventoryComponent
