local Component = require("Core.ECS.Component")

---How a fighting ship maneuvers now (doc/script/battle-ai.md): its doctrine (`CombatDoctrineDefs`),
---the maneuver it flies and since when, the point that maneuver flies to and whether the nose is on
---the target, and what it noticed (its hull and armor at the last look, its last jink). `CombatTacticsSystem`
---keeps it; the order it flies is its `CombatAgentComponent`'s.
---@class CombatTacticsComponent: Component
---@field doctrine string
---@field maneuver string|nil
---@field since number Simulated seconds the maneuver started at
---@field point Position|nil
---@field facesTarget boolean
---@field lastHull number|nil The hull share at the last look
---@field lastArmor number|nil The armor left at the last look
---@field evadedAt number
---@field nextTickAt number
---@field leg integer|nil The leg of a tactical maneuver (`ManeuverDefs`) it flies, nil for none
---@field legUntil number When that leg ends
---@field legPoint Position|nil That leg's point, when it is fixed where the leg started
---@field mirror integer 1, or -1 for a maneuver flown to the other side
---@field leadId integer|nil As a wingman: its lead's entity id
---@field wingIds integer[] As a lead: its wingmen's entity ids (up to three)
---@field slot integer A wingman's place in its wing: 1 and 2 beside its lead, 3 above and behind
---@field side integer A wingman's side of its lead: 1 right, -1 left, 0 above (the third slot)
---@field brokeOff boolean|nil It broke off (its hull low) and stays out until patched up
---@field returnedAt number|nil When it last returned to the fight after breaking off
---@field hitAt number|nil When its armor or hull last took damage
---@field repairedAt number|nil When its damage control last ran
---@field threatenedAt number When it last had an enemy on its tail (a lead's wingman covers it)
---@field offset table|nil A turn-in's point from its target {x, y, z} (game units), held for the maneuver
---@field showsSide boolean|nil Whether it circles its target side on (`GunBearing`); nil until it circles one
---@field speedCapMS number|nil The speed it is held to, in metres a second; nil while it flies as fast as it can
---@field fit FightFigures|nil What its doctrine comes to for it (`FightFit`), nil before its first look
---@field fitName string|nil The doctrine that is of: a wingman's while it follows a lead
---@field fitAt number When it was worked out
---@field reachM number|nil How far its guns reach, once looked up
---@field radiusM number Its hull's radius in metres
---@field skill number How well its captain fights by what they have done, 0 to 1
---@field foughtId integer|nil The target at its last look
---@field facesId integer|nil The target its order keeps the nose on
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
    self.lastArmor = nil
    self.evadedAt = -math.huge
    self.nextTickAt = 0
    self.leg = nil
    self.legUntil = 0
    self.legPoint = nil
    self.mirror = 1
    self.leadId = nil
    self.wingIds = {}
    self.slot = 1
    self.side = 1
    self.threatenedAt = -math.huge
    self.showsSide = nil
    self.speedCapMS = nil
    self.fit, self.fitName, self.fitAt = nil, nil, -math.huge
    self.reachM, self.radiusM, self.skill = nil, 0, 0
    self.foughtId, self.facesId = nil, nil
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
