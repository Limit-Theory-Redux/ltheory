local Component = require("Core.ECS.Component")

---A ship's part in a convoy (`ConvoySystem`), while it is in the scene: which convoy, and as what. One of
---its cargo ships ("cargo"), one of its guards ("guard"), or a raider that gathers for it ("raider").
---@class ConvoyMemberComponent: Component
---@field convoy string The convoy's key
---@field role "cargo"|"guard"|"raider"
---@field slot integer Its place in the convoy; the cargo ship with the lowest leads
---@field underWay boolean An escort's work on it goes on (`EconomyAgentSystem:escortable`)
---@field arrived boolean It is where its escort was to bring it: at the gate, or at its station
---@field station integer|nil The station it calls at next (entity id)
---@field lines ConvoyLine[]|nil What it is to buy there
---@field stops integer Stations it called at in this system
---@field done boolean Its trading in this part of the way is over
---@overload fun(self: ConvoyMemberComponent, convoy: string, role: string, slot: integer): ConvoyMemberComponent subclass internal
---@overload fun(convoy: string, role: string, slot: integer): ConvoyMemberComponent subclass external
local ConvoyMemberComponent = Subclass("ConvoyMemberComponent", Component, function(self, convoy, role, slot)
    self:setComponentName("ConvoyMember")

    self.convoy = convoy
    self.role = role
    self.slot = slot
    self.underWay = false
    self.arrived = false
    self.station = nil
    self.lines = nil
    self.stops = 0
    self.done = false
end)

return ConvoyMemberComponent
