local Component = require("Core.ECS.Component")

---The entity whose account paid an escrow (an order's credits), so a refund still finds the account
---when the entity that placed it is gone: a ship pays from its own account or its owner's
---(`AccountManager:payerOf`), and the owner outlives the ship.
---@class PayerComponent: Component
---@overload fun(self: PayerComponent, payerId: integer|nil): PayerComponent subclass internal
---@overload fun(payerId: integer|nil): PayerComponent subclass external
local PayerComponent = Subclass("PayerComponent", Component, function(self, payerId)
    self:setComponentName("EconomyPayer")

    self:setPayer(payerId)
end)

---@param payerId integer|nil
function PayerComponent:setPayer(payerId)
    self.payer = payerId
end

---@return integer|nil payerId
function PayerComponent:getPayer()
    return self.payer
end

return PayerComponent
