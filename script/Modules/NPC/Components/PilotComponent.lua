local Component = require("Core.ECS.Component")

--- An NPC ship's pilot: its faction, how it flies, and its action stack.
---
--- The action stack is the Legacy AI's model (Legacy/GameObjects/Action.lua):
--- the top action runs; an action can push actions above itself (a job pushes
--- "move there", "attack that") and pops itself when it is done. A job is an
--- action that stays at the bottom of the stack; when the stack is empty,
--- Think gives the pilot a new job (NpcSystem).
---
--- Steering is a goal the top action sets each frame (`setGoal`): where to
--- go, how close is close enough, and how fast. NpcSystem flies the ship
--- toward it.
---@class (exact) PilotGoal
---@field x number
---@field y number
---@field z number
---@field range number
---@field speedFactor number

---@class (exact) NpcRoleEscortSpec
---@field min integer
---@field max integer
---@field role string

---@class (exact) NpcRoleStats
---@field faction? string
---@field sizeClass? string
---@field maxHealth? number
---@field maxShield? number
---@field shieldRegen? number
---@field armor? number
---@field archetype? string
---@field offenseTier? integer
---@field hull? integer
---@field sensor? number
---@field maxSpeed? number
---@field accel? number
---@field turnRate? number
---@field escorts? NpcRoleEscortSpec
---@field stops? string
---@field armed? boolean
---@field gunship? boolean
---@field job? string
---@field cargo? integer
---@field cargoCapacity? integer
---@field label? string
---@field weapon? string
---@field flee? string[]
---@field fleeFrom? string[]
---@field engage? string[]
---@field bounty? number
---@field range? number
---@field detectRange? number
---@field leash? number
---@field fireRange? number
---@field orbitRange? number
---@field fleeRange? number
---@field speed? number
---@field drag? number
---@field patrol? boolean
---@field patrolRange? number
---@field mine? boolean
---@field trade? boolean
---@field work? boolean
---@field pirate? boolean
---@field security? boolean
---@field scale? number
---@field thrusterScale? number
---@field color? number[]
---@field fleeThreshold? number
---@field aggroRange? number
---@field pursueRange? number
---@field idleMin? number
---@field idleMax? number
---@field dockTime? number

---@param self PilotComponent
---@param faction string
---@param stats NpcRoleStats
local function initPilotComponent(self, faction, stats)
    self:setComponentName("NPCPilot")
    self.faction = faction
    self.stats = stats -- Config.game.npc.roles[role]
    self.actions = {}
    self.velocity = { x = 0, y = 0, z = 0 }
    self.goal = nil
    self.job = nil
    self.leaving = false -- flew out through a gate: NpcSystem removes it
end

---@class (exact) PilotComponent: Component
---@field faction string
---@field stats NpcRoleStats
---@field actions NpcAction[]
---@field velocity NpcPoint
---@field goal PilotGoal|nil
---@field warp NpcWarpState|nil the travel drive, charging or at warp (NpcWarp)
---@field flown number seconds flown since it last docked (its upkeep, Demand)
---@field job NpcAction|nil
---@field leaving boolean
---@field docked StationDock|nil where it is docked (NpcSystem:dock)
---@overload fun(self: PilotComponent, faction: string, stats: NpcRoleStats): PilotComponent
---@overload fun(faction: string, stats: NpcRoleStats): PilotComponent
local PilotComponent = Subclass("PilotComponent", Component, initPilotComponent)

---@return string
function PilotComponent:getFaction()
    return self.faction
end

--- The action on top of the stack, or nil.
function PilotComponent:currentAction()
    return self.actions[#self.actions]
end

---@param action NpcAction an NPC action (Modules/NPC/Actions)
function PilotComponent:pushAction(action)
    table.insert(self.actions, action)
    action.started = false
end

--- Remove the top action (it calls onStop).
---@param npc NpcRecord the NpcSystem record (entity, body, pilot...)
function PilotComponent:popAction(npc)
    local action = table.remove(self.actions)
    if action and action.onStop then action:onStop(npc) end
end

---@param npc NpcRecord
function PilotComponent:clearActions(npc)
    while #self.actions > 0 do self:popAction(npc) end
end

---@return boolean
function PilotComponent:isIdle()
    return #self.actions == 0
end

--- Fly toward `pos` until within `range`, at up to `speedFactor` of top speed.
---@param pos NpcPoint|Position {x, y, z}
---@param range number
---@param speedFactor number|nil default 1
function PilotComponent:setGoal(pos, range, speedFactor)
    self.goal = self.goal or {}
    self.goal.x, self.goal.y, self.goal.z = pos.x, pos.y, pos.z
    self.goal.range = range
    self.goal.speedFactor = speedFactor or 1
end

--- Stop flying anywhere (the ship slows to a halt).
function PilotComponent:clearGoal()
    self.goal = nil
end

--- What the pilot is doing, for its label ("Patrolling", "Attacking"...).
---@return string
function PilotComponent:getActivity()
    local top = self:currentAction()
    if top and top.getName then return top:getName() end
    return "Idle"
end

return PilotComponent
