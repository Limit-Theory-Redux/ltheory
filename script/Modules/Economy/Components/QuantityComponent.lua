local Component = require("Core.ECS.Component")

---@class (exact) QuantityComponent: Component
---@field quantity integer
---@field lockedQuantity table<Entity, integer> amounts held back, by who holds them
---@overload fun(self: QuantityComponent, quantity: integer|nil): QuantityComponent subclass internal
---@overload fun(quantity: integer|nil): QuantityComponent subclass external
local QuantityComponent = Subclass("QuantityComponent", Component, function(self, quantity)
    self:setComponentName("EconomyQuantity")

    self:init(quantity)
end)

---@param quantity integer|nil
function QuantityComponent:init(quantity)
    self.quantity = quantity or 0
    self.lockedQuantity = {}
end

---@param quantity integer
function QuantityComponent:setQuantity(quantity)
    self.quantity = quantity
end

---@return integer quantity
function QuantityComponent:getQuantity()
    return self.quantity
end

---@return integer availableQuantity
function QuantityComponent:getAvailableQuantity()
    return self.quantity - self:getLockedQuantity()
end

---@param owner Entity
---@param amount integer
function QuantityComponent:setLockedQuantity(owner, amount)
    self.lockedQuantity[owner] = (self.lockedQuantity[owner] or 0) + amount
end

--- How much is held back: by one owner, or (no owner) by all of them.
---@param owner Entity|nil
---@return integer
function QuantityComponent:getLockedQuantity(owner)
    if owner then return self.lockedQuantity[owner] or 0 end
    local total = 0
    for _, amount in pairs(self.lockedQuantity) do total = total + amount end
    return total
end

---@param owner Entity
---@param amount integer|nil
function QuantityComponent:unlockQuantity(owner, amount)
    local held = self.lockedQuantity[owner]
    if not held then return end
    if not amount then
        self.lockedQuantity[owner] = nil
        return
    end

    self.lockedQuantity[owner] = held - amount

    if self.lockedQuantity[owner] <= 0 then
        self.lockedQuantity[owner] = nil
    end
end

return QuantityComponent
