local Component = require("Core.ECS.Component")

---A ship on a fighting job (`Enums.CombatTask`): its patrol points, what it engages, and its navigation
---order. The agent system adds it for the job's length; `CombatAgentSystem` flies it.
---@class CombatAgentComponent: Component
---@field task CombatTask
---@field patrol Position[] The points it patrols when it engages nothing
---@field postId integer|nil The station a patrol guards: the ships guarding one fly as a wing
---@field wingKey string|nil The wing it flies in instead of its post's (a battle group's own)
---@field ward integer|nil Entity id of the ship an escort flies with
---@field target integer|nil Entity id of the ship it engages
---@field lookAgainAt number|nil When it next looks whether another enemy is a better target, in economy seconds
---@field gunRate number|nil The damage a second its guns deal when every shot hits, nil until it is asked for
---@field gunLight number|nil The part of it from its light guns
---@field lightGun LightGun|nil The strongest of those
---@field gunsAt number|nil When that was added up, in economy seconds
---@field forcedTarget integer|nil Entity id of a ship its owner ordered it to attack (`AgentCommands`): kept while it lives, however far
---@field order Entity|nil Its navigation order
---@field orderKind string|nil "patrol", "follow", "escort", "wing" or "tactics"
---@field closeSince number|nil Simulated seconds it has been within raid range of its target since
---@field armedOnly boolean Whether it fights armed ships only: a raider, and one that defends its home
---@field raids integer Cargo taken by raids, in units
---@field leaveAt number|nil Until when a raider lies in wait at its place, in economy seconds; nil until it is there
---@field over string|nil Why a raider's raid is over: "fled" or "robbed"; nil while it goes on
---@field foe integer|nil Entity id of whoever shot at the raider last
---@field foeAt number|nil When that was, in economy seconds
---@field fights boolean|nil Whether the raider's target is one that shot at it, not prey
---@field activity string What it does now, for display
---@overload fun(self: CombatAgentComponent, task: CombatTask, patrol: Position[], postId: integer|nil): CombatAgentComponent subclass internal
---@overload fun(task: CombatTask, patrol: Position[], postId: integer|nil): CombatAgentComponent subclass external
local CombatAgentComponent = Subclass("CombatAgentComponent", Component, function(self, task, patrol, postId)
    self:setComponentName("CombatAgent")

    self.task = task
    self.patrol = patrol or {}
    self.postId = postId
    self.wingKey = nil
    self.ward = nil
    self.target = nil
    self.forcedTarget = nil
    self.lookAgainAt = nil
    self.gunRate, self.gunLight, self.lightGun, self.gunsAt = nil, nil, nil, nil
    self.order = nil
    self.orderKind = nil
    self.closeSince = nil
    self.armedOnly = task == Enums.CombatTask.Raid
    self.raids = 0
    self.leaveAt = nil
    self.over = nil
    self.foe, self.foeAt = nil, nil
    self.fights = nil
    self.activity = "idle"
end)

---@return CombatTask
function CombatAgentComponent:getTask()
    return self.task
end

---@return string
function CombatAgentComponent:getActivity()
    return self.activity
end

---@return integer|nil targetId
function CombatAgentComponent:getTarget()
    return self.target
end

return CombatAgentComponent
