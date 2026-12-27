local Registry = require("Core.ECS.Registry")
local Inventory = require("Modules.Economy.Components.InventoryComponent")
local ShipFit = require("Modules.Fitting.ShipFit")

---Keeps each ship's mass by its cargo: once before every simulation step, the ships whose hold has
---changed since the last one get the mass of what is in it (`ShipFit.refreshLoad`).
---Design: doc/script/fitting.md
---@class ShipLoadSystem
---@overload fun(self: ShipLoadSystem): ShipLoadSystem class internal
---@overload fun(): ShipLoadSystem class external
local ShipLoadSystem = Class("ShipLoadSystem", function(self)
    EventBus:subscribe(Event.PreSim, self, self.update)
end)

function ShipLoadSystem:update()
    for inventory in pairs(Inventory.takeChanged()) do
        local holder = Registry:getEntityById(inventory:getEntityId())
        if holder then ShipFit.refreshLoad(holder) end
    end
end

return ShipLoadSystem()
