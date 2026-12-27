local Component = require("Core.ECS.Component")

---A jump gate in the live star system: which of the galaxy's gates it is (`GalaxyGates`), where its
---mouth is and the queue's slots on its approach, in the gate's radii along its own axes (right, up,
---forward: the front faces the system, a ship leaving flies through the mouth backward).
---@class GateComponent: Component
---@field gateId integer The galaxy gate's id (`GalaxyGates.list`)
---@field toward integer The galaxy system its link leads to
---@field mouth { right: number, up: number, forward: number, radius: number, ring: number } In gate radii: `radius` the clear way through, `ring` where a wormhole's rim lies, inside the solid ring round it
---@field slots { right: number, up: number, forward: number }[] In gate radii, nearest the mouth first
---@overload fun(self: GateComponent, gateId: integer, toward: integer, mouth: table, slots: table): GateComponent subclass internal
---@overload fun(gateId: integer, toward: integer, mouth: table, slots: table): GateComponent subclass external
local GateComponent = Subclass("GateComponent", Component, function(self, gateId, toward, mouth, slots)
    self:setComponentName("Gate")
    self.gateId = gateId
    self.toward = toward
    self.mouth = mouth
    self.slots = slots or {}
end)

return GateComponent
