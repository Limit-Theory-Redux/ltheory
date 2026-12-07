local Component = require("Core.ECS.Component")
local SimClock = require("Shared.Helpers.SimClock")

---A hull in its last seconds (`DestructionSystem`): secondary explosions going off round it until its
---final blast, and how it ends then.
---@class DyingComponent: Component
---@field sizeClass string Its death explosion's (`Config.weapons.deathExplosion`)
---@field startedAt number `SimClock`
---@field blastAt number When the final blast comes
---@field nextAt number When the next secondary explosion goes off
---@field secondaries integer Secondary explosions still to go off
---@field breaksUp boolean Whether it breaks into a debris field at the blast (else its hull stays, burnt)
---@field seed integer
---@field blasted boolean Whether the final blast has come
---@overload fun(self: DyingComponent, spec: table): DyingComponent subclass internal
---@overload fun(spec: table): DyingComponent subclass external
local DyingComponent = Subclass("DyingComponent", Component, function(self, spec)
    self:setComponentName("Dying")
    self.sizeClass = spec.sizeClass
    self.startedAt = spec.startedAt or SimClock:now()
    self.blastAt = spec.blastAt
    self.nextAt = self.startedAt
    self.secondaries = spec.secondaries or 0
    self.breaksUp = spec.breaksUp
    self.seed = spec.seed
    self.blasted = false
end)

return DyingComponent
