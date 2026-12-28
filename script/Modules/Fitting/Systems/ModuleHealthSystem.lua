local Registry = require("Core.ECS.Registry")
local Docking = require("Modules.Docking.Components")
local ModuleDamage = require("Modules.Fitting.ModuleDamage")
local ShipFit = require("Modules.Fitting.ShipFit")
local Defs = require("Shared.Definitions.ModuleDamageDefs")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")

---Keeps ships by their modules' health: gives a ship whose modules were hit what they come to now
---(`ModuleDamage`), and mends the modules of the ships that lie docked, a little each second and for nothing
---(`ShipFit.repairModules`). Their hulls and armor are left as they are.
---Design: doc/script/fitting.md
---@class ModuleHealthSystem
---@overload fun(self: ModuleHealthSystem): ModuleHealthSystem class internal
---@overload fun(): ModuleHealthSystem class external
local ModuleHealthSystem = Class("ModuleHealthSystem", function(self)
    self.sinceMend = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param e EventData
function ModuleHealthSystem:onPreSim(e)
    local t = Engine:getTime()
    self:update(e:deltaTime())
    SubscriberProfile:mark("module health", t)
end

---@param dt number
function ModuleHealthSystem:update(dt)
    if dt <= 0 then return end
    for _, id in ipairs(ModuleDamage.takeDue(dt)) do
        local ship = Registry:getEntityById(id)
        if ship then ShipFit.refresh(ship) end
    end
    self.sinceMend = self.sinceMend + dt
    if self.sinceMend < Defs.mendEveryS then return end
    self:mend(self.sinceMend)
    self.sinceMend = 0
end

---Mends the modules of every docked ship for `seconds`.
---@param seconds number
function ModuleHealthSystem:mend(seconds)
    local docked = {}
    for ship, docking in Registry:view(Docking.Docking) do
        if docking:getPhase() == Enums.DockingPhase.Docked then docked[#docked + 1] = ship end
    end
    for _, ship in ipairs(docked) do ShipFit.repairModules(ship, Defs.mendPerS * seconds) end
end

return ModuleHealthSystem()
