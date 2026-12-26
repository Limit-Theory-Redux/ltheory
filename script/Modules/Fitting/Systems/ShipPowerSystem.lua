local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local ShipPower = require("Modules.Fitting.ShipPower")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")

---Shares each ship's power out before every simulation step, by what the systems that run its modules asked
---of them (`ShipPower`), and gives the ship what its modules come to when that has changed
---(`ShipFit.refresh`). Only the ships that fly take part, those with a control input: a ship that leaves the
---scene (a virtual one) is left as it flies on, under way, and costs nothing from then on.
---Design: doc/script/power.md
---@class ShipPowerSystem
---@overload fun(self: ShipPowerSystem): ShipPowerSystem class internal
---@overload fun(): ShipPowerSystem class external
local ShipPowerSystem = Class("ShipPowerSystem", function(self)
    ---@type table<integer, integer> Ship id -> the step it last took part in
    self.flying = {}
    self.step = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param e EventData
function ShipPowerSystem:onPreSim(e)
    local t = Engine:getTime()
    self:update(e:deltaTime())
    SubscriberProfile:mark("ship power", t)
end

---@param dt number
function ShipPowerSystem:update(dt)
    if dt <= 0 then return end
    self.step = self.step + 1
    for ship in Registry:iterEntities(Constructs.ControlInput) do
        local power = ShipPower.of(ship)
        if power then
            power:fly()
            self.flying[ship.id] = self.step
            if power:balance(dt) then ShipFit.refresh(ship) end
        end
    end
    for id, step in pairs(self.flying) do
        if step ~= self.step then
            self.flying[id] = nil
            self:leave(Registry:getEntityById(id))
        end
    end
end

---Leaves a ship that no longer flies with what it has under way.
---@param ship Entity|nil Nil when it is gone
function ShipPowerSystem:leave(ship)
    local power = ship and ShipPower.of(ship)
    if power and power:rest() then ShipFit.refresh(ship) end
end

return ShipPowerSystem()
