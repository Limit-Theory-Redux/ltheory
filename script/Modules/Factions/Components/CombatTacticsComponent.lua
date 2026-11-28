local Component = require("Core.ECS.Component")

---How a fighting ship maneuvers now (doc/script/battle-ai.md): its doctrine (`CombatDoctrineDefs`),
---the maneuver it flies and since when, the point that maneuver flies to and whether the nose is on
---the target, and what it noticed (its hull at the last look, its last jink). `CombatTacticsSystem`
---keeps it; the order it flies is its `CombatAgentComponent`'s.
---@class CombatTacticsComponent: Component
---@field doctrine string
---@field maneuver string|nil
---@field since number Simulated seconds the maneuver started at
---@field point Position|nil
---@field facesTarget boolean
---@field lastHull number|nil The hull share at the last look
---@field evadedAt number
---@field nextTickAt number
---@overload fun(self: CombatTacticsComponent, doctrine: string): CombatTacticsComponent subclass internal
---@overload fun(doctrine: string): CombatTacticsComponent subclass external
local CombatTacticsComponent = Subclass("CombatTacticsComponent", Component, function(self, doctrine)
    self:setComponentName("CombatTactics")

    self.doctrine = doctrine
    self.maneuver = nil
    self.since = 0
    self.point = nil
    self.facesTarget = false
    self.lastHull = nil
    self.evadedAt = -math.huge
    self.nextTickAt = 0
end)

---@return string
function CombatTacticsComponent:getDoctrine()
    return self.doctrine
end

---@return string|nil
function CombatTacticsComponent:getManeuver()
    return self.maneuver
end

return CombatTacticsComponent
