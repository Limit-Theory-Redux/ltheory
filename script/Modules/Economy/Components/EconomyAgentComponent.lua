local Component = require("Core.ECS.Component")

---@class EconomyJob
---@field kind string "sale", "trade", "mining", "search", "patrol", "raid" or "park"
---@field home boolean|nil Whether it parks at home, a raider: in a port, or beside it
---@field defends boolean|nil Whether a patrol is a raider's defence of its home (`RaiderSystem:callOut`)
---@field stage string What the job is at: "buy", "mine", "sell", "search", "fight" or "park"
---@field itemId integer|nil
---@field quantity integer|nil What the job plans to carry
---@field source integer|nil Entity id of the station it buys at, or the asteroid it mines
---@field destination integer|nil Entity id of the station it sells at, guards or parks at
---@field placeId integer|nil The place it looks for ore from (`SearchPlace.id`), or lies in wait at (`RaidPlace.id`)
---@field rockId integer|nil The rock it mines, by its number to the captains (`RockSite.id`)
---@field site RockSite|nil The belt's or ring's rock it goes to, while it holds it (`EconomyAgentSystem:holdRock`)
---@field buyPrice integer|nil The price it plans to pay per unit
---@field sellPrice integer|nil The price it plans to get per unit
---@field payout number|nil What a patrol pays when it ends
---@field duration number|nil Seconds a patrol or a raid lasts
---@field full boolean|nil Whether its mining or salvage filled the hold
---@field score number Profit per second, which the AI chose the job by
---@field claims table[] The market, asteroid and patrol shares it holds against other agents

---The economic decision-making of a ship's commander (a person: it lives on them and moves with
---command), earning the ship's living. The ship has no fixed role: its equipment (its hold, a mining
---laser, weapons) decides which jobs it can do, and `EconomyAgentSystem` chooses among them by profit
---per second each time it is free. `kind` is the ship's kind, for display.
---@class EconomyAgentComponent: Component
---@field kind string A key of `ShipKindDefs`, or any name
---@field state EconomyAgentState
---@field job EconomyJob|nil
---@field order Entity|nil The navigation order the agent flies, outside docking and fights
---@field waitUntil number|nil Simulated seconds, while waiting, docked or fighting
---@field resume boolean Whether the job goes on after an undocking or a wait
---@field trips integer Jobs finished
---@field joined number|nil Economy seconds it first worked at (`EconomyAgentSystem`): its rates are over the time since
---@field earned number Credits earned, all told
---@field spent number Credits spent on purchases, all told
---@field earnedBy table<string, number> Credits earned per job kind
---@field payouts number[] What its last jobs earned, the latest last (at most `PAYOUTS`)
---@field earnedAtTrip number What it had earned, all told, when its last job ended
---@field activity string What the agent does now, for display
---@field why AgentWhy|nil Why it waits, or waited last (`AgentReasons`)
---@field whyAbout integer|nil Entity id of the station that is about
---@overload fun(self: EconomyAgentComponent, kind: string|nil): EconomyAgentComponent subclass internal
---@overload fun(kind: string|nil): EconomyAgentComponent subclass external
local EconomyAgentComponent = Subclass("EconomyAgentComponent", Component, function(self, kind)
    self:setComponentName("EconomyAgent")

    self.kind = kind or "Ship"
    self.state = Enums.EconomyAgentState.Idle
    self.job = nil
    self.order = nil
    self.waitUntil = nil
    self.resume = false
    self.trips = 0
    self.earned = 0
    self.spent = 0
    self.earnedBy = {}
    self.payouts = {}
    self.earnedAtTrip = 0
    self.activity = "idle"
    self.why, self.whyAbout = nil, nil
    -- Its owner's standing orders (`EconomyAgentComponent.Orders`): which work its captain takes.
    self.orders = "any"
    ---@type integer|nil The ship it escorts under "escort" orders
    self.escortWardId = nil
    ---@type integer|nil The project its owner assigned it to: while that project is open, its captain
    ---takes the project's contracts only (`JobPlanner`), whatever the standing orders
    self.projectId = nil
    ---@type string|nil Its owner's direct order (`AgentCommands`), over the standing orders: "hold",
    ---"follow", "attack", "assault", "guard", "dock" or "jump"; nil when it has none
    self.command = nil
    ---@type integer|nil What the order is about: the ship it follows or attacks, what it guards, where it docks,
    ---what the place of its "hold" moves with
    self.commandTargetId = nil
    ---@type integer|nil The galaxy's system a "jump" goes to
    self.commandSystem = nil
    ---@type { x: number, y: number, z: number }|nil Where the ship was when ordered, or its place in a "hold" (from
    ---what that moves with, if anything)
    self.commandAt = nil
    ---@type boolean|nil Whether a hold picks no fight
    self.commandHoldsFire = nil
    ---@type integer|nil The wing of its fleet it patrols in under the order (`FleetOrders`)
    self.commandWing = nil
    ---@type number|nil When it was ordered (economy seconds)
    self.commandIssuedAt = nil
    ---@type boolean|nil Whether the order flies yet (a docked ship leaves its port first)
    self.commandApplied = nil
    ---@type boolean|nil The player left this ship docked to fly another (`PlayerShipSwap`): on its dock
    ---order it keeps its port and stays through a jump, earning nothing, until ordered again
    self.moored = nil
    ---@type boolean|nil A raider back from a raid: it goes home and rests before the next
    self.homeward = nil
    ---@type number|nil Until when a raider rests at home, in economy seconds
    self.restUntil = nil
    ---@type integer|nil Its turn among the agents `EconomyAgentSystem` steps in turn
    self.stepSlot = nil
    ---@type number|nil When it was last stepped, in simulated seconds
    self.steppedAt = nil
end)

---@return string kind
function EconomyAgentComponent:getKind()
    return self.kind
end

---@return EconomyAgentState
function EconomyAgentComponent:getState()
    return self.state
end

---@param state EconomyAgentState
function EconomyAgentComponent:setState(state)
    self.state = state
end

---@return EconomyJob|nil
function EconomyAgentComponent:getJob()
    return self.job
end

---@return string
function EconomyAgentComponent:getActivity()
    return self.activity
end

---Books credits the agent earned on a job of `kind`.
---@param kind string
---@param credits number
function EconomyAgentComponent:addEarnings(kind, credits)
    self.earned = self.earned + credits
    self.earnedBy[kind] = (self.earnedBy[kind] or 0) + credits
end

---Ends a job: counts the trip, and keeps what it earned since the last one (its sale, a contract's
---fee, a bounty) among the last `PAYOUTS`.
function EconomyAgentComponent:finishTrip()
    self.trips = self.trips + 1
    local payouts = self.payouts
    payouts[#payouts + 1] = self.earned - self.earnedAtTrip
    self.earnedAtTrip = self.earned
    while #payouts > EconomyAgentComponent.PAYOUTS do table.remove(payouts, 1) end
end

---@return integer trips, number earned, number spent
function EconomyAgentComponent:getStats()
    return self.trips, self.earned, self.spent
end

-- How many of its last jobs' earnings an agent keeps (`payouts`).
EconomyAgentComponent.PAYOUTS = 8

---The standing orders an owner can give its ship's captain, and the planner's code for each (`JobPlanner`
---`Agent.Orders`): any work, trade (sales and trade routes), mining (mining, salvage and sales of what it
---mined), security (patrols, sweeps, escorts) or escorting one ship (`escortWardId`, the owner's own).
EconomyAgentComponent.Orders = { any = 0, trade = 1, mine = 2, security = 3, escort = 4 }

return EconomyAgentComponent
