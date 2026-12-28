local Registry            = require("Core.ECS.Registry")
local Entity              = require("Core.ECS.Entity")
local QuickProfiler       = require("Shared.Tools.QuickProfiler")
local Items               = require("Shared.Registries.Items")
local ApproachSpec        = require("Shared.Types.ApproachSpec")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local RaiderConfig        = require("Config.Economy.RaiderConfig")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local Nav                 = require("Modules.Navigation")
local ArrivalFacing       = require("Shared.Helpers.ArrivalFacing")
local PhysicsComponents   = require("Modules.Physics.Components")
local DockingSystem       = require("Modules.Docking.Systems.DockingSystem")
local ShipRepair          = require("Modules.Docking.Managers.ShipRepair")
local MiningSystem        = require("Modules.Economy.Systems.MiningSystem")
local Prospecting         = require("Modules.Economy.Managers.Prospecting")
local Presence            = require("Modules.Presence")
local JobBoardSystem      = require("Modules.Economy.Systems.JobBoardSystem")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy             = require("Modules.Economy.Components")
local InventoryManager    = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem   = require("Modules.Economy.Systems.MarketplaceSystem")
local OnboardRefining     = require("Modules.Economy.Managers.OnboardRefining")
local OnboardRecipes      = require("Shared.Economy.OnboardRecipes")
local Why                 = require("Modules.Economy.Managers.AgentReasons").Why
local SubscriberProfile   = require("Shared.Tools.SubscriberProfile")

-- The sections' clock: read only while subscribers are profiled (which can start after this loads).
local function clock()
    return SubscriberProfile.enabled and Engine:getTime() or 0
end
local DockingComponents = require("Modules.Docking.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local JobPlanner = require("Shared.Economy.JobPlanner")
local JobSnapshot = require("Modules.Economy.Managers.JobSnapshot")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local ConvoyMember = require("Modules.Convoys.Components").Member
local EntityName = require("Shared.Helpers.EntityName")

-- The agent is the decision-making of a ship's commander: it lives on the person and moves with command.
PeopleManager:registerCommandComponent(Economy.EconomyAgent)

-- Design: doc/script/economy.md

local function RaiderSystem() return require("Modules.Factions.Systems.RaiderSystem") end
local function CombatAgentSystem() return require("Modules.Factions.Systems.CombatAgentSystem") end

local State = Enums.EconomyAgentState
local Phase = Enums.DockingPhase

-- The states of a leg: flying, or docking at the end of a flight.
local LEG_STATES = { [State.DockingToBuy] = true, [State.DockingToSell] = true, [State.FlyingToMine] = true,
    [State.FlyingToSalvage] = true, [State.FlyingToHandOver] = true, [State.FlyingToSearch] = true,
    [State.FlyingHome] = true }

-- The economy clock's time this update, for the states' start times.
local currentNow = 0

-- The claims of this update, once someone has asked for them (`claimsNow`): a job's claims count at
-- once, so that agents planning in the same update don't take the same lot or crowd one rock.
---@type table<string, integer>|nil
local liveClaims = nil

---Runs the economic agents (`EconomyAgentComponent`): the commanders of ships, people who pick a job
---for the ship they command from the markets and fly it (the agent lives on the person and passes
---with command, `PeopleManager`). A trader buys an item at the station that asks least for it and sells it to one that
---bids more; a miner flies to an asteroid that yields an item some station bids for, fills its hold
---and sells there. A ship with cargo first sells it where it is bid for best. Jobs are scored by
---profit over the time they take, from navigation estimates of the legs; the quantities a job
---plans to buy, sell or mine are held against the other agents, so two agents don't chase one lot.
---The choosing is the captains' thinking: the captains that need work think together, off the main
---thread (`JobPlanner` on a worker, from a `JobSnapshot`), and their answers are applied when they come.
---The flights are navigation orders and dockings (`DockingSystem`); trades happen docked, at once
---(`MarketplaceSystem:buyNow`/`sellNow`), after a service time.
---@class EconomyAgentSystem
local EconomyAgentSystem = Class("EconomyAgentSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function EconomyAgentSystem:registerVars()
    self.profiler = QuickProfiler("EconomyAgentSystem", false, false)
    -- A docked ship whose captain has no job (it waits there for work, or is parked) gives its port up to a ship
    -- that comes to trade: otherwise waiting ships fill a station's ports and shut its trade out.
    DockingSystem:setYieldRule(function(ship)
        local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
        return agent ~= nil and agent.job == nil and not AgentCommands:keepsPort(ship, agent)
            and not ShipRepair:isMending(ship)
    end)
    -- How long an escort under standing orders follows before it renews (it renews at once).
    self.followEscortS = 600
    self.rng = require("Shared.Helpers.SimRandom").get("EconomyAgentSystem")
    -- Seconds docked before a trade is done, and before an agent without a job looks again.
    self.serviceS = 6
    self.idleRetryS = 8
    ---@type Entity[] The ships of the agents stepped this frame, beside `stepAgents`
    -- Agents are stepped in turn: at most about `stepsPerFrame` a frame, each at least every
    -- `maxStepStride` frames, with the time since its own last step. A step only checks a wait, a
    -- docking phase or an arrival and gives orders, so a few frames late is never seen; a salvaging
    -- ship aims its laser and steps every frame.
    self.stepsPerFrame = 150
    self.maxStepStride = 8
    self.stepFrame = 0
    self.nextStepSlot = 0
    self.allAgents, self.agentSlots = {}, {}
    ---@type table|nil, integer|nil The agents' store and its count of changes when they were listed
    self.agentsFrom, self.agentChanges = nil, nil
    self.stepShips = {}
    ---@type EconomyAgentComponent[]
    self.stepAgents = {}
    -- A ship guarding a station that engages nothing looks this often for security work beyond it
    -- (an escort, a defense, a sweep), and leaves its guard for one.
    self.guardRethinkS = 20
    -- The least profit a job is taken for, in credits.
    self.minProfit = 30
    -- The captains that need work think together every `thinkPeriodS`: one snapshot of the job board
    -- goes to the thinking worker (`JobPlannerWorker.lua`), or with `thinkInWorker` off, to the
    -- planner on the main thread, spread over frames (`FrameScheduler`; LTHEORY_THINK_INLINE sets it).
    self.thinkPeriodS = 0.5
    self.thinkInWorker = os.getenv("LTHEORY_THINK_INLINE") == nil
    -- Seconds added to a job's time for each docking.
    self.dockOverheadS = 40
    -- At a large berth the station's drones move a big ship's cargo, this much mass a second: the trade
    -- waits for them, and the planner counts that time.
    self.berthRate = 60
    -- A big ship takes only trades of more than a light hold's mass (a hauler's), or of `bulkFill` of its
    -- hold if that is less (the planner's `bulkMinMass`, `bulkFill`): spot trade is the haulers'.
    self.bulkMinMass = require("Shared.Definitions.ShipKindDefs").Hauler.capacity
    self.bulkFill = 0.3
    -- An industry ship pays feeding miners `feedShare` of what their ore is worth refined, at the
    -- material's price where it sells, and never less than the best station bid for the ore. They hand
    -- it over `handOverGapM` off its hull.
    self.feedShare = 0.7
    self.handOverGapM = 200
    -- A miner's run lasts at most `maxMiningS`; it flies to `mineGapM` off the rock's hull first,
    -- and the mining run's glide takes it onto its circle from there.
    self.maxMiningS = 600
    -- A salvager cuts this much scrap a second out of a wreck, with its mining laser, from this far
    -- off the wreck's centre (in metres: clear of its hulk).
    self.salvageRate = 0.5
    self.salvageGapM = 300
    -- A run is planned to take about `miningRunS` at the rate its lasers take (`MiningSystem:expectedRate`),
    -- so a station's demand goes to several miners at once rather than one hold that takes many minutes.
    self.miningRunS = 180
    -- An industry ship's run is longer: feeding miners have the time to reach it while it mines.
    self.refineRunS = 420
    self.mineGapM = 1500
    self.maxMinersPerAsteroid = 2
    -- A trade may pay this much over the planned buy price, or take this much under the planned sell price.
    self.priceSlack = 0.1
    -- A flight or docking leg that hasn't ended after this many seconds is given up, with its job.
    self.maxLegS = 900
    -- A miner whose run took nothing leaves that rock alone for this many seconds.
    self.badRockS = 300
    -- A raider lies in wait for `raidS`; a raid is reckoned worth `raidValue` while there are victims about.
    self.raidS = RaiderConfig.waitS
    self.raidValue = 1500
    self.raidPatrolRadius = ScaleConfig:toGameUnits(RaiderConfig.circleM, "starSystem")
    -- The circle a defense flies round where the attacker was seen, and a sweep round its hotspot.
    self.defenseRadius = ScaleConfig:toGameUnits(10e3, "starSystem")
    self.sweepRadius = ScaleConfig:toGameUnits(50e3, "starSystem")
    -- An escort ends when its ward docks, or after this long, unless its contract runs longer.
    self.escortMaxS = 600
    ---@type table<integer, { ship: Entity, agent: EconomyAgentComponent }> Captains waiting for a thought, by ship id
    self.awaiting = {}
    self.nextThinkAt = 0
    self.thinkTaskId = nil
    ---@type FrameTask|nil The thinking on the main thread, while it runs
    self.thinkTask = nil
    ---@type FrameTask|nil The snapshot the next thinking works on, while it is built
    self.snapshotTask = nil
    self.thinkWorker = nil
end

function EconomyAgentSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function EconomyAgentSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---Lists every agent there is, with its slot: a new one gets the next.
function EconomyAgentSystem:listAgents()
    local all, slots = self.allAgents, self.agentSlots
    local kept, count = Registry:arraysOf(Economy.EconomyAgent)
    for i = 1, count do
        local agent = kept[i]
        local slot = agent.stepSlot
        if not slot then
            slot = self.nextStepSlot
            self.nextStepSlot = slot + 1
            agent.stepSlot = slot
        end
        all[i], slots[i] = agent, slot
    end
    for i = #all, count + 1, -1 do all[i], slots[i] = nil, nil end
end

---@param dt number Seconds
function EconomyAgentSystem:update(dt)
    self.profiler:start()
    -- The agents are people who command a ship; the ship is what they decide for. The lists are
    -- kept from frame to frame (no table per agent each frame), the one of all the agents until one comes or goes.
    -- This frame's share: the agents whose slot comes up (by last frame's count), and every salvaging
    -- one; and all of them, for the claims (`claimsNow`).
    local all, slots = self.allAgents, self.agentSlots
    local stride = math.max(1, math.min(self.maxStepStride, math.ceil(#all / self.stepsPerFrame)))
    self.stepFrame = self.stepFrame + 1
    local phase = self.stepFrame % stride
    local ships, agents, n = self.stepShips, self.stepAgents, 0
    local store, changes = Registry:changesOf(Economy.EconomyAgent)
    if store ~= self.agentsFrom or changes ~= self.agentChanges then
        self.agentsFrom, self.agentChanges = store, changes
        self:listAgents()
    end
    for i = 1, #all do
        local agent = all[i]
        if slots[i] % stride == phase or agent.state == State.Salvaging then
            local ship = PeopleManager:postOf(Registry:handleOf(agent.entityId))
            if ship then
                n = n + 1
                ships[n], agents[n] = ship, agent
            end
        end
    end
    for i = n + 1, #ships do ships[i], agents[i] = nil, nil end
    liveClaims = nil
    local t = clock()
    local now = MarketplaceSystem:now()
    currentNow = now
    local _, _, bodies = Registry:arraysOf(PhysicsComponents.RigidBody)
    local _, _, holds = Registry:arraysOf(Economy.Inventory)
    for i = 1, n do
        local ship, agent = ships[i], agents[i]
        if bodies[ship.id] and holds[ship.id] then
            -- The time since its own last step (a frame's on its first).
            local since = agent.steppedAt and math.max(0, now - agent.steppedAt) or dt
            agent.steppedAt = now
            agent.joined = agent.joined or now
            self:step(ship, agent, now, since)
        end
    end
    SubscriberProfile:mark("agents: step", t)
    t = clock()
    self:think(now)
    SubscriberProfile:mark("agents: think", t)
    self.profiler:stop()
end

-- Claims -----------------------------------------------------------------------------------------

---@param kind string "ask", "bid" or "rock"
---@param entityId integer
---@param itemId integer
---@return string
local function claimKey(kind, entityId, itemId)
    return kind .. ":" .. entityId .. ":" .. itemId
end

---What the agents' jobs hold, so that a job is planned on what the others leave: summed when it is first
---asked for in an update, as most updates plan nothing.
---@return table<string, integer>
function EconomyAgentSystem:claimsNow()
    if liveClaims then return liveClaims end
    local t = clock()
    local claims = {}
    for _, agent in ipairs(self.allAgents) do
        local held = agent.job and agent.job.claims
        for i = 1, held and #held or 0 do
            local claim = held[i]
            claims[claim.key] = (claims[claim.key] or 0) + claim.quantity
        end
    end
    for _, claim in pairs(self.externalClaims or {}) do
        claims[claim.key] = (claims[claim.key] or 0) + claim.quantity
    end
    liveClaims = claims
    SubscriberProfile:mark("agents: claims", t)
    return claims
end

---Holds (or with nil `key`, lets go of) a claim of someone who is no agent, such as the player on a
---contract, so the captains count it as taken: `source` names whose it is.
---@param source string
---@param key string|nil
---@param quantity integer|nil
function EconomyAgentSystem:setExternalClaim(source, key, quantity)
    self.externalClaims = self.externalClaims or {}
    self.externalClaims[source] = key and { key = key, quantity = quantity or 1 } or nil
end

---@param key string
---@return integer
function EconomyAgentSystem:claimed(key)
    return self:claimsNow()[key] or 0
end

---@param job EconomyJob
---@param key string
---@param quantity integer
local function claim(job, key, quantity)
    job.claims[#job.claims + 1] = { key = key, quantity = quantity }
    if liveClaims then liveClaims[key] = (liveClaims[key] or 0) + quantity end
end

---Notes a share the job will hold if it is chosen (see `commitClaims`).
---@param job EconomyJob
---@param key string
---@param quantity integer
local function plan(job, key, quantity)
    job.planned = job.planned or {}
    job.planned[#job.planned + 1] = { key = key, quantity = quantity }
end

---Holds the shares of the job that was chosen.
---@param job EconomyJob
local function commitClaims(job)
    for _, c in ipairs(job.planned or {}) do claim(job, c.key, c.quantity) end
    job.planned = nil
end

---@param job EconomyJob
---@param prefix string Drops the claims whose key starts with it
local function dropClaims(job, prefix)
    local kept = {}
    for _, c in ipairs(job.claims) do
        if c.key:sub(1, #prefix) ~= prefix then kept[#kept + 1] = c end
    end
    job.claims = kept
end

-- Orders -----------------------------------------------------------------------------------------

---Ends the agent's navigation order (`Nav.cancelAndRelease`).
---@param agent EconomyAgentComponent
function EconomyAgentSystem:dropOrder(agent)
    local order = agent.order
    agent.order = nil
    Nav.cancelAndRelease(order)
end

-- Estimates --------------------------------------------------------------------------------------

-- Thinking ---------------------------------------------------------------------------------------

---A captain needs work: its ship waits for the next thought (`think`).
---@param ship Entity
---@param agent EconomyAgentComponent
function EconomyAgentSystem:awaitThought(ship, agent)
    self.awaiting[ship.id] = { ship = ship, agent = agent }
end

---Gives out the answers that have come, and sends the captains waiting for one off to think when
---none is under way and `thinkPeriodS` has passed.
---@param now number
function EconomyAgentSystem:think(now)
    self:collectThoughts()
    -- The snapshot is built over frames (`FrameScheduler`, within its budget), then thought over.
    local building = self.snapshotTask
    if building then
        if not building:isDone() then return end
        self.snapshotTask = nil
        local snapshot = building:getResult()
        if not snapshot then
            -- Logged, and the captains think again at the next period.
            Log.Error("EconomyAgentSystem: the captains' snapshot failed: %s", tostring(building:getError()))
            return
        end
        return self:startThinking(snapshot)
    end
    if self.thinkTaskId or self.thinkTask or now < self.nextThinkAt or not next(self.awaiting) then return end
    self.nextThinkAt = now + self.thinkPeriodS

    local ships = {}
    for id, entry in pairs(self.awaiting) do
        if Registry:hasEntity(entry.ship) and entry.ship:get(Economy.Inventory) then
            ships[#ships + 1] = entry
        else
            self.awaiting[id] = nil
        end
    end
    if #ships == 0 then return end
    table.sort(ships, function(a, b) return a.ship.id < b.ship.id end)
    SubscriberProfile:count("think: ships a snapshot", #ships)
    self.snapshotTask = FrameScheduler:spawn("captains' snapshot", JobSnapshot.build, ships, JobBoardSystem, self:claimsNow(), {
        now = now, dockOverheadS = self.dockOverheadS, minProfit = self.minProfit, berthRate = self.berthRate,
        bulkMinMass = self.bulkMinMass, bulkFill = self.bulkFill,
        miningRunS = self.miningRunS, refineRunS = self.refineRunS, mineGapM = self.mineGapM,
        salvageRate = self.salvageRate,
        maxMinersPerAsteroid = self.maxMinersPerAsteroid, raidS = self.raidS, raidValue = self.raidValue,
    })
end

---Hands a built snapshot to the thinking: the worker, or a scheduler task.
---@param snapshot table
function EconomyAgentSystem:startThinking(snapshot)
    if self.thinkInWorker then
        if not self.thinkWorker then
            self.thinkWorker = TaskQueue:startWorker("JobPlanner", "script/Shared/Economy/JobPlannerWorker.lua", 1)
            assert(self.thinkWorker, "EconomyAgentSystem: the thinking worker did not start")
        end
        self.thinkTaskId = TaskQueue:sendTask(self.thinkWorker, snapshot)
    else
        self.thinkTask = FrameScheduler:spawn("captains think", JobPlanner.planAll, snapshot,
            function() FrameScheduler:checkpoint() end)
    end
end

---Takes the answers of the thinking under way, when they have come.
function EconomyAgentSystem:collectThoughts()
    local values = nil
    if self.thinkTaskId then
        while true do
            local taskId, payload, err = TaskQueue:nextTaskResult(self.thinkWorker)
            if not taskId then break end
            if taskId == self.thinkTaskId then
                assert(not err, "EconomyAgentSystem: the thinking worker failed: " .. tostring(err))
                values = payload.values or {}
                self.thinkTaskId = nil
            end
        end
    elseif self.thinkTask and self.thinkTask:isDone() then
        values = self.thinkTask:getResult() or {}
        self.thinkTask = nil
    end
    if values then
        local t = clock()
        self:applyThoughts(values)
        SubscriberProfile:mark("think: apply", t)
    end
end

---Turns each answer into its captain's job: its shares are claimed, and its ship sets off. An
---answer whose places are gone since is dropped, and its captain thinks again.
---@param values number[] `JobPlanner.Layout.Result` records
function EconomyAgentSystem:applyThoughts(values)
    local R, Kind = JobPlanner.Layout.Result, JobPlanner.Kind
    local now = currentNow
    for base = 1, #values, R.Stride do
        local shipId = values[base + R.Agent]
        local entry = self.awaiting[shipId]
        self.awaiting[shipId] = nil
        local ship, agent = entry and entry.ship, entry and entry.agent
        if ship and Registry:hasEntity(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent) == agent then
            local job = self:jobOf(values, base)
            local answer = values[base + R.Kind]
            if agent.state == State.Idle or job and job.kind ~= "park" then
                local none = (answer == Kind.None or answer == Kind.Park) and not (job and job.home)
                agent.why, agent.whyAbout = none and Why.NoWork or nil, nil
            end
            if job and job.kind == "park" and not job.home and Presence.DormantShips:isDormant(ship) then
                -- Asleep, it waits where it is.
                if agent.state == State.Idle then self:wait(agent, now, self.idleRetryS, false) end
            elseif job and (job.kind ~= "park" or agent.state == State.Idle) then
                commitClaims(job)
                if agent.state == State.Idle then
                    agent.job = job
                    self:startStage(ship, agent, now)
                elseif job.kind ~= "park" and agent.job and agent.job.stage == "park" then
                    -- Work for a ship on its way to wait: it takes it at once.
                    DockingSystem:release(ship)
                    agent.job = job
                    self:startStage(ship, agent, now)
                elseif (job.kind == "escort" or job.kind == "sweep" or job.kind == "rescue")
                    and agent.state == State.Fighting and agent.job and agent.job.kind == "patrol" then
                    -- A guard leaves its station for security work beyond it, paid for the time it guarded.
                    local guard = agent.job
                    local served = 1 - math.max(0, agent.waitUntil - now) / math.max(1, guard.duration)
                    guard.payout, guard.cutShort = math.floor(guard.payout * served), true
                    self:endFight(ship, agent)
                    agent.job = job
                    self:startStage(ship, agent, now)
                end
            elseif agent.state == State.Idle then
                -- With no way home, it raids on from where it is.
                agent.homeward = nil
                self:wait(agent, now, self.idleRetryS, false)
            end
        end
    end
end

---The job an answer describes, with the shares it plans to hold; nil for no job or one whose places
---are gone.
---@param values number[]
---@param base integer
---@return EconomyJob|nil
function EconomyAgentSystem:jobOf(values, base)
    local R, Kind = JobPlanner.Layout.Result, JobPlanner.Kind
    local kind = values[base + R.Kind]
    local item, quantity = values[base + R.Item], values[base + R.Quantity]
    local source, destination = values[base + R.Source], values[base + R.Destination]
    local job = { claims = {}, score = values[base + R.Score], fee = values[base + R.Fee] or 0 }
    if kind == Kind.Sale then
        job.kind, job.stage = "sale", "sell"
        job.itemId, job.quantity, job.destination, job.sellPrice = item, quantity, destination, values[base + R.Sell]
        plan(job, claimKey("bid", destination, item), quantity)
    elseif kind == Kind.Trade then
        job.kind, job.stage = "trade", "buy"
        job.itemId, job.quantity, job.source, job.destination = item, quantity, source, destination
        job.buyPrice, job.sellPrice = values[base + R.Buy], values[base + R.Sell]
        plan(job, claimKey("ask", source, item), quantity)
        plan(job, claimKey("bid", destination, item), quantity)
    elseif kind == Kind.Mining then
        job.kind, job.stage = "mining", "mine"
        job.itemId, job.quantity, job.source, job.destination, job.sellPrice = item, quantity, source, destination, values[base + R.Sell]
        plan(job, claimKey("rock", source, item), quantity)
        plan(job, "miners:" .. source, 1)
        job.rockId = source
        -- A belt's or ring's rock is made an entity as the ship sets out for it (`holdRock`).
        job.site = Prospecting.bandSite(source)
        if job.site then job.source, source = nil, nil end
        -- An industry ship's run ends in the material it refines the ore into: that is what it sells.
        local ship = Registry:alive(values[base + R.Agent])
        local recipe = ship and ship:get(Economy.OnboardRefinery) and OnboardRecipes.forOre(item)
        if recipe then
            job.refine = recipe
            plan(job, claimKey("bid", destination, recipe.output), math.floor(quantity * recipe.ratio))
        else
            plan(job, claimKey("bid", destination, item), quantity)
        end
    elseif kind == Kind.Search then
        -- Its place is no entity: it is looked up when the flight starts.
        job.kind, job.stage, job.itemId, job.placeId = "search", "search", item, source
        job.site = Prospecting.bandSite(source)
        source, destination = nil, nil
        plan(job, "search:" .. job.placeId, 1)
    elseif kind == Kind.Salvage then
        job.kind, job.stage = "salvage", "salvage"
        job.itemId, job.quantity, job.source, job.destination, job.sellPrice = item, quantity, source, destination, values[base + R.Sell]
        plan(job, claimKey("wreck", source, item), quantity)
        plan(job, claimKey("bid", destination, item), quantity)
    elseif kind == Kind.Patrol then
        job.kind, job.stage = "patrol", "fight"
        job.destination, job.payout, job.duration = destination, values[base + R.Payout], values[base + R.Duration]
        plan(job, "patrol:" .. destination, 1)
    elseif kind == Kind.Sweep and values[base + R.Item] == 2 then
        -- An escort: the source is the ship to escort.
        job.kind, job.stage, job.wardId = "escort", "fight", source
        job.payout, job.duration = values[base + R.Payout], math.max(self.escortMaxS, values[base + R.Duration] or 0)
        source = nil
        plan(job, "sweep:" .. job.wardId, 1)
    elseif kind == Kind.Sweep and values[base + R.Item] == 3 then
        -- A rescue: the source is the ship under attack. Whoever saves it is paid by its project.
        local contract = JobBoardSystem:securityContract("sweep:" .. source)
        if not contract or contract.contract.kind ~= "rescue" then return nil end
        job.kind, job.stage, job.wardId = "rescue", "fight", source
        job.payout, job.duration = values[base + R.Payout], self.escortMaxS
        source = nil
        plan(job, "sweep:" .. job.wardId, 1)
    elseif kind == Kind.Sweep then
        -- Its hotspot is no entity: it is looked up when the fight begins.
        job.kind, job.stage, job.spotId, job.defense = "sweep", "fight", source, values[base + R.Item] == 1
        job.payout, job.duration = values[base + R.Payout], values[base + R.Duration]
        source = nil
        plan(job, "sweep:" .. job.spotId, 1)
    elseif kind == Kind.Raid then
        -- The place it lies in wait at is no source: it is looked up when the raid begins. 0: where it is.
        job.kind, job.stage, job.duration = "raid", "fight", values[base + R.Duration]
        if source ~= 0 then
            job.placeId = source
            plan(job, "raid:" .. source, 1)
        end
        source, destination = nil, nil
    elseif kind == Kind.Park then
        job.kind, job.stage, job.destination, job.score = "park", "park", destination, 0
        local ship, station = Registry:alive(values[base + R.Agent]), Registry:alive(destination)
        job.home = ship ~= nil and station ~= nil and RaiderSystem():isHomeOf(station, ship)
    else
        return nil
    end
    if (job.source and not Registry:alive(job.source)) or (job.destination and not Registry:alive(job.destination)) then return nil end
    -- A security job is a project's contract: it is paid out of that project's escrow, or by the
    -- project's owner once the project has ended.
    local key = job.kind == "patrol" and "patrol:" .. job.destination
        or (job.wardId and "sweep:" .. job.wardId) or (job.kind == "sweep" and "sweep:" .. job.spotId) or nil
    local contract = key and JobBoardSystem:securityContract(key)
    if contract then job.projectId, job.payerId = contract.project.id, contract.data.ownerId end
    return job
end

-- Steps ------------------------------------------------------------------------------------------

---@param agent EconomyAgentComponent
---@param state EconomyAgentState
---@param activity string
local function enter(agent, state, activity)
    if agent.state ~= state then agent.stateSince = currentNow end
    agent.state = state
    agent.activity = activity
end

---@param itemId integer
---@return string
local function itemName(itemId)
    return Items:displayName(itemId)
end

---@param entityId integer|nil
---@return string
local function nameOf(entityId)
    return EntityName.within(entityId, tostring(entityId))
end

---@param agent EconomyAgentComponent
---@param now number
---@param seconds number
---@param resume boolean Whether the job goes on after the wait
function EconomyAgentSystem:wait(agent, now, seconds, resume)
    agent.waitUntil = now + seconds * self.rng:getUniformRange(0.75, 1.25)
    agent.resume = resume
    enter(agent, State.Waiting, resume and agent.activity or "looking for work")
end

---Notes why the job's leg doesn't go on, with the station it flies to (none: a flight into space). One that
---only looks for a place to wait keeps the reason it waits for.
---@param agent EconomyAgentComponent
---@param why AgentWhy
function EconomyAgentSystem:noteWhy(agent, why)
    local job = agent.job
    if not job or job.stage == "park" then return end
    agent.why = why
    agent.whyAbout = job.stage == "buy" and job.source or job.stage == "sell" and job.destination or nil
end

---Ends the job, whatever is left of it (a mining run ends with it); the agent looks for the next.
---@param agent EconomyAgentComponent
function EconomyAgentSystem:endJob(agent)
    -- The agent is its captain's: the run and the ore feed are the ship's.
    local ship = PeopleManager:postOf(Entity(agent:getEntityId()))
    if ship then
        MiningSystem:finish(ship)
        OnboardRefining.closeFeed(ship)
    end
    self:dropOrder(agent)
    if ship and agent.job then self:releaseRock(ship, agent.job) end
    -- A salvage laser left on (a job ended mid-run) comes down with it.
    local job = agent.job
    if job and job.beam and Registry:hasEntity(job.beam) then Registry:destroyEntity(job.beam) end
    if job and job.emitter and Registry:hasEntity(job.emitter) then Registry:destroyEntity(job.emitter) end
    agent.job = nil
    agent.resume = false
    enter(agent, State.Idle, "idle")
end

---A ship under attack beside a station leaves its work and docks there. It looks for other work once it is in port,
---or after `seconds`.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param station Entity
---@param now number
---@param seconds number
---@return boolean docks False when no port is free: it goes on with its work
function EconomyAgentSystem:shelter(ship, agent, station, now, seconds)
    if not DockingSystem:requestDock(ship, station, false) then return false end
    self.awaiting[ship.id] = nil
    self:endJob(agent)
    agent.job = { kind = "park", stage = "park", destination = station.id, payout = 0, duration = 0, claims = {},
        score = 0, fee = 0 }
    agent.nextLookAt = now + seconds
    enter(agent, State.DockingToSell, "running for a port of " .. nameOf(station.id))
    return true
end

---Starts the leg the job is at: docking at the station to buy or sell at, or the flight to the
---asteroid. A ship docked elsewhere leaves its port first.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
function EconomyAgentSystem:startStage(ship, agent, now)
    local job = agent.job
    if not job then return self:endJob(agent) end
    -- A virtual ship (`DormantShipSystem`) does its job as data: its legs, docking and mining go on
    -- without it in the scene.
    local stage = job.stage
    if not self:holdRock(ship, job) then return self:endJob(agent) end
    local target = (stage == "sell" or stage == "park" or stage == "fight") and job.destination or job.source
    local targetEntity = Registry:alive(target)
    if not targetEntity and stage ~= "fight" and stage ~= "search" then return self:endJob(agent) end

    local phase = DockingSystem:phaseOf(ship)
    if phase == Phase.Failed then
        DockingSystem:release(ship)
        phase = nil
    end
    if phase then
        local docking = ship:get(DockingComponents.Docking)
        local inSpace = stage == "mine" or stage == "fight" or stage == "salvage" or stage == "search"
        if not inSpace and phase == Phase.Docked and docking:getStation() == target then
            agent.waitUntil = now + self.serviceS + self:handlingS(ship, job, stage)
            -- An industry ship sells its material once the batch that makes it is done.
            local doneAt = stage == "sell" and OnboardRefining.doneAt(ship)
            if doneAt then agent.waitUntil = math.max(agent.waitUntil, doneAt) end
            if stage == "park" then
                if job.home then return self:rest(agent, now) end
                agent.job = nil
                return self:wait(agent, now, self.idleRetryS, false)
            elseif stage == "buy" then
                enter(agent, State.Buying, "buying " .. itemName(job.itemId) .. " at " .. nameOf(target))
            else
                enter(agent, State.Selling, "selling " .. itemName(job.itemId) .. " at " .. nameOf(target))
            end
            return
        end
        -- Its captain stays for a repair (`ShipRepair`).
        local mendS = ShipRepair:secondsLeft(ship)
        if phase == Phase.Docked and mendS > 0 then
            agent.activity = "under repair at " .. nameOf(docking:getStation())
            return self:wait(agent, now, mendS, true)
        end
        DockingSystem:undock(ship)
        agent.resume = true
        enter(agent, State.Undocking, "undocking")
        return
    end

    if stage == "fight" then return self:beginFight(ship, agent, targetEntity, now) end

    if stage == "search" then
        local place = targetEntity or Prospecting.fieldPlace(job.placeId)
        if not place then return self:endJob(agent) end
        agent.order = Nav.order(ship, Nav.Orders.MoveTo(targetEntity
            and { target = targetEntity, approach = ApproachSpec.Of { kind = Enums.ApproachKind.StandOff, gapM = self.mineGapM } }
            or { target = place.pos }))
        enter(agent, State.FlyingToSearch, "flying to look for " .. itemName(job.itemId))
        return
    end

    if stage == "salvage" then
        -- To where the wreck drifts now (it is data unless someone sees it).
        local virtual = targetEntity:get(Presence.Components.VirtualBody)
        if not virtual then return self:endJob(agent) end
        -- Short of it on the ship's side: a seen wreck is a hulk in the way.
        local at, from = virtual:getPosition(), EntityPosition.Get(ship)
        local dx, dy, dz = from.x - at.x, from.y - at.y, from.z - at.z
        local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
        local gap = math.min(d, ScaleConfig:toGameUnits(self.salvageGapM, "starSystem"))
        agent.order = Nav.order(ship, Nav.Orders.MoveTo {
            target = Position(at.x + dx / d * gap, at.y + dy / d * gap, at.z + dz / d * gap) })
        enter(agent, State.FlyingToSalvage, "flying to salvage " .. nameOf(target))
        return
    end

    if stage == "mine" then
        agent.order = Nav.order(ship, Nav.Orders.MoveTo {
            target = targetEntity,
            approach = ApproachSpec.Of { kind = Enums.ApproachKind.StandOff, gapM = self.mineGapM },
            arriveFacing = ArrivalFacing.ToTarget(targetEntity),
        })
        enter(agent, State.FlyingToMine, "flying to mine " .. itemName(job.itemId))
        return
    end

    -- Ore for an industry ship is handed over in space, off its hull: it has no port.
    if stage == "sell" and targetEntity:get(Economy.OnboardRefinery) then
        agent.order = Nav.order(ship, Nav.Orders.MoveTo {
            target = targetEntity,
            approach = ApproachSpec.Of { kind = Enums.ApproachKind.StandOff, gapM = self.handOverGapM },
        })
        enter(agent, State.FlyingToHandOver, "flying to hand " .. itemName(job.itemId) .. " to " .. nameOf(target))
        return
    end

    -- A ship that comes to trade may send one that only waits there out of its port; one that comes
    -- to wait may not.
    if not DockingSystem:requestDock(ship, targetEntity, stage ~= "park") then
        if job.home then return self:flyHome(ship, agent, targetEntity) end
        if not DockingSystem:canTake(ship, targetEntity) then
            -- No port of the station takes a ship this size (a big one at a base's cave berths).
            Log.Debug("[EconomyAgent] %s fits no port of %s", tostring(ship), nameOf(target))
            self:noteWhy(agent, Why.NoFit)
            self:endJob(agent)
            return self:wait(agent, now, self.idleRetryS, false)
        end
        -- Every port is taken: try again shortly, keeping the job.
        job.setback = "no free port at " .. nameOf(target)
        self:noteWhy(agent, Why.NoPort)
        return self:wait(agent, now, self.idleRetryS * 0.5, true)
    end
    if stage == "buy" then
        enter(agent, State.DockingToBuy, "flying to buy " .. itemName(job.itemId) .. " at " .. nameOf(target))
    elseif stage == "park" then
        enter(agent, State.DockingToSell, job.home and "flying home to " .. nameOf(target)
            or "docking at " .. nameOf(target) .. " to wait")
    else
        enter(agent, State.DockingToSell, "flying to sell " .. itemName(job.itemId) .. " at " .. nameOf(target))
    end
end

-- Raiders at home --------------------------------------------------------------------------------

---Flies a raider to where it waits beside its home, whose ports are taken or don't take it.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param home Entity
function EconomyAgentSystem:flyHome(ship, agent, home)
    local beside = ApproachSpec.Of { kind = Enums.ApproachKind.Point,
        offsetRadii = RaiderSystem():holdOffset(ship, home) }
    agent.order = Nav.order(ship, Nav.Orders.MoveTo { target = home, approach = beside })
    enter(agent, State.FlyingHome, "flying home to " .. nameOf(home.id))
end

---A raider is home, in port or beside it: it rests there, then looks for its next raid.
---@param agent EconomyAgentComponent
---@param now number
function EconomyAgentSystem:rest(agent, now)
    local home = agent.job and agent.job.destination
    agent.homeward, agent.job = nil, nil
    self:wait(agent, now, RaiderConfig.restS, false)
    agent.restUntil = agent.waitUntil
    agent.activity = home and "resting at " .. nameOf(home) or "resting"
end

---Sends a raider that rests at home out to defend it (`RaiderSystem:callOut`), until `seconds` from now; one
---that is out for it already stays that much longer. Not one that is about something else.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param home Entity
---@param now number
---@param seconds number
---@return boolean defends
function EconomyAgentSystem:defend(ship, agent, home, now, seconds)
    local job = agent.job
    if job and job.defends and job.destination == home.id then
        if agent.state == State.Fighting then agent.waitUntil = now + seconds end
        return true
    end
    if job and job.kind ~= "park" then return false end
    if agent.state == State.DockingToSell and DockingSystem:phaseOf(ship) == Phase.Approaching then
        DockingSystem:release(ship)
    elseif agent.state ~= State.Waiting and agent.state ~= State.Idle and agent.state ~= State.FlyingHome then
        return false
    end
    self.awaiting[ship.id] = nil
    self:dropOrder(agent)
    agent.restUntil = nil
    agent.job = { kind = "patrol", stage = "fight", destination = home.id, defends = true, payout = 0,
        duration = seconds, claims = {}, score = 0, fee = 0 }
    self:startStage(ship, agent, now)
    return true
end

---A raider's raid as it goes on: its time runs from when it reaches the place it lies in wait at, and is over
---once it took cargo, fled, or its time is up and it is after nobody; then it goes home, if it has one.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
function EconomyAgentSystem:raidOn(ship, agent, now)
    local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
    if combat and not combat.leaveAt and CombatAgentSystem():atPlace(ship, combat) then
        combat.leaveAt = now + agent.job.duration
        agent.waitUntil = combat.leaveAt
    end
    local chases = combat and combat.target and now < agent.waitUntil + RaiderConfig.chaseS
    if combat and not combat.over and (now < agent.waitUntil or chases) then return end
    agent.homeward = RaiderSystem():homeOf(ship) ~= nil or nil
    local robbed = combat and combat.over == "robbed"
    self:endFight(ship, agent)
    -- One with no home to go to rests where it is, or it would rob the same ship again at once.
    if robbed and not agent.homeward then self:rest(agent, now) end
end

---Takes a raid up again that was under way when the game was saved: its place and its time left are the
---`CombatAgent`'s.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param combat CombatAgentComponent
---@param now number
function EconomyAgentSystem:resumeRaid(ship, agent, combat, now)
    local at = combat.patrol[1]
    local place = at and RaiderSystem():placeAt(at)
    agent.job = { kind = "raid", stage = "fight", duration = self.raidS, placeId = place and place.id, claims = {},
        score = 0, fee = 0 }
    if place then claim(agent.job, "raid:" .. place.id, 1) end
    self:beginFight(ship, agent, nil, now)
    agent.waitUntil = combat.leaveAt or agent.waitUntil
end

---What a raider with no job does before it looks for one: it rests at home, or takes up what it was at when
---the game was saved, its rest or its raid; one that was out to defend its home goes back there.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
---@return boolean busy
function EconomyAgentSystem:raiderIdles(ship, agent, now)
    if agent.restUntil and now < agent.restUntil then
        agent.waitUntil = agent.restUntil
        enter(agent, State.Waiting, "resting")
        return true
    end
    agent.restUntil = nil
    -- The base it was flying home to may be gone since.
    if agent.homeward and not RaiderSystem():homeOf(ship) then agent.homeward = nil end
    if agent.homeward and RaiderSystem():inHomePort(ship) then
        self:rest(agent, now)
        return true
    end
    local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
    if not combat or not RaiderSystem():isRaider(ship) then return false end
    if combat.task == Enums.CombatTask.Raid then
        self:resumeRaid(ship, agent, combat, now)
        return true
    end
    CombatAgentSystem():release(ship)
    agent.homeward = RaiderSystem():homeOf(ship) ~= nil or nil
    return false
end

---Seconds the station's drones take to move the stage's cargo, for a ship held at a large berth (0 at
---another port), and starts them: what it buys into the ship, what it carries out of it.
---@param ship Entity
---@param job table
---@param stage string
---@return number
function EconomyAgentSystem:handlingS(ship, job, stage)
    if (stage ~= "buy" and stage ~= "sell") or not DockingSystem:atBerth(ship) then return 0 end
    local quantity = stage == "buy" and job.quantity or InventoryManager:count(ship:get(Economy.Inventory), job.itemId)
    local definition = Items:getDefinition(job.itemId)
    local seconds = quantity * (definition and definition.mass or 1) / self.berthRate
    DockingSystem:startTransfer(ship, self.serviceS + seconds, stage == "buy")
    return seconds
end

---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
---@param dt number
function EconomyAgentSystem:step(ship, agent, now, dt)
    -- Its owner's direct order goes first: its captain doesn't think of work while it stands.
    if agent.command then return AgentCommands:step(ship, agent) end
    -- Still on its way out of a gate or a wormhole: work, and its drive, wait until it is.
    if require("Modules.Travel.Systems.GatePassageSystem"):isComing(ship) then return end
    local state = agent.state
    local inventory = ship:get(Economy.Inventory)

    -- A leg's time runs from its first try, through its waits for a port and its retries: a ship that
    -- can't make it gives the job up.
    local job = agent.job
    if job and (LEG_STATES[state] or (state == State.Waiting and agent.resume)) then
        job.legSince = job.legSince or now
        if now - job.legSince > self.maxLegS then
            local docking = ship:get(DockingComponents.Docking)
            Log.Debug("[EconomyAgent] %s gave up %s after %.0f s: %s (docking phase %s, %s order)", tostring(ship),
                agent.activity, now - job.legSince, job.setback or "it never arrived",
                tostring(docking and docking:getPhase() or "none"), docking and docking.order and "with an" or "no")
            self:noteWhy(agent, Why.GaveUp)
            if DockingSystem:phaseOf(ship) then DockingSystem:release(ship) end
            self:endJob(agent)
            return self:wait(agent, now, self.idleRetryS, false)
        end
    elseif job then
        job.legSince, job.setback = nil, nil
    end

    if state == State.Idle and self:raiderIdles(ship, agent, now) then return end
    if state == State.Idle then
        -- Under "escort" orders it escorts its owner's ship (`escortWardId`) for as long as the orders
        -- stand and it isn't assigned to a project, paid nothing; else its captain thinks with the
        -- others (`think`): the answer sets the ship off, or, when nothing pays, a ship out in space
        -- docks to wait and a docked one waits.
        local ward = self:standingWard(agent)
        local armed = ship:get(require("Modules.Constructs.Components").WeaponControl) ~= nil
        if ward and armed then
            agent.why, agent.whyAbout = nil, nil
            agent.job = { kind = "escort", stage = "fight", wardId = ward.id, follow = true, payout = 0,
                duration = self.followEscortS, claims = {}, score = 0, fee = 0 }
            self:startStage(ship, agent, now)
        elseif not self.awaiting[ship.id] then
            self:awaitThought(ship, agent)
        end
    elseif state == State.Waiting then
        if now >= agent.waitUntil then
            -- A ship asleep (`DormantShipSystem`) has no port to wait in: it looks for work instead.
            local asleep = Presence.DormantShips:isDormant(ship)
            if agent.restUntil then
                agent.restUntil = nil
                require("Modules.Factions.Systems.CombatTacticsSystem"):patch(ship, RaiderConfig.restS)
            end
            if agent.resume and agent.job and not (asleep and agent.job.kind == "park" and not agent.job.home) then
                self:startStage(ship, agent, now)
            else
                self:endJob(agent)
            end
        end
    elseif state == State.Undocking then
        if DockingSystem:phaseOf(ship) == nil then
            if agent.resume and agent.job then self:startStage(ship, agent, now) else self:endJob(agent) end
        end
    elseif state == State.DockingToBuy or state == State.DockingToSell then
        local phase = DockingSystem:phaseOf(ship)
        -- A ship on its way to park keeps looking for work, and takes it as soon as there is some.
        if agent.job and agent.job.stage == "park" and phase == Phase.Approaching
            and now >= (agent.nextLookAt or 0) and not self.awaiting[ship.id] then
            agent.nextLookAt = now + self.idleRetryS
            self:awaitThought(ship, agent)
        end
        if phase == Phase.Docked then
            self:startStage(ship, agent, now)
        elseif phase == Phase.Failed or phase == nil then
            -- Why the flight to the port failed is in the docking's own log line.
            if agent.job then agent.job.setback = phase and "its docking failed" or "its docking ended" end
            self:noteWhy(agent, Why.DockingFailed)
            DockingSystem:release(ship)
            self:wait(agent, now, self.idleRetryS * 0.5, true)
        end
    elseif state == State.FlyingHome then
        local status = agent.order and Nav.status(agent.order)
        if not status or status == Enums.NavOrderStatus.Done or status == Enums.NavOrderStatus.Failed
            or status == Enums.NavOrderStatus.Cancelled then
            self:dropOrder(agent)
            self:rest(agent, now)
        end
    elseif state == State.Fighting and agent.job and agent.job.kind == "raid" then
        self:raidOn(ship, agent, now)
    elseif state == State.Fighting then
        local job = agent.job
        local guarded = job and job.kind == "patrol" and Registry:alive(job.destination)
        local ward = job and job.kind == "escort" and Registry:alive(job.wardId)
        -- An escort under standing orders follows its ward while the orders stand; a hired one ends
        -- when its ward is past the leg it covers.
        local escortOver = job and job.kind == "escort" and (not ward
            or (job.follow and (self:standingWard(agent) or {}).id ~= job.wardId)
            or (not job.follow and not self:escortable(ward)))
        if job and job.kind == "rescue" then escortOver = not self:rescueOpen(job) end
        if now >= agent.waitUntil or (job and job.kind == "patrol" and not guarded) or escortOver then
            self:endFight(ship, agent)
        elseif guarded and not job.defends and now >= (agent.nextLookAt or 0) and not self.awaiting[ship.id] then
            local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
            agent.nextLookAt = now + self.guardRethinkS
            if combat and not combat.target then self:awaitThought(ship, agent) end
        end
    elseif state == State.Buying then
        if now >= agent.waitUntil then self:buy(ship, agent, now) end
    elseif state == State.Selling then
        if now >= agent.waitUntil then self:sell(ship, agent) end
    elseif state == State.FlyingToSearch then
        self:flyToSearch(ship, agent, now)
    elseif state == State.Searching then
        if now >= agent.waitUntil then self:endJob(agent) end
    elseif state == State.FlyingToMine then
        self:flyToMine(ship, agent, now)
    elseif state == State.Mining then
        self:mine(ship, agent, now)
    elseif state == State.FlyingToSalvage then
        self:flyToSalvage(ship, agent)
    elseif state == State.Salvaging then
        self:salvage(ship, agent, now, dt)
    elseif state == State.FlyingToHandOver then
        self:flyToHandOver(ship, agent)
    end
end

-- Points round a centre for a patrol: `count` of them on a circle of `radius`, tilted a little.
---@param centre Position
---@param radius number
---@param count integer
---@return Position[]
local function circleRound(centre, radius, count)
    local points = {}
    for i = 1, count do
        local angle = (i - 1) * 2 * math.pi / count
        points[i] = Position(centre.x + math.cos(angle) * radius, centre.y + math.sin(angle * 2) * radius * 0.2,
            centre.z + math.sin(angle) * radius)
    end
    return points
end

---Hands the ship to `CombatAgentSystem` for its fighting job: a patrol round the station it guards,
---or a raid from where it is.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param station Entity|nil The station a patrol guards
---@param now number
function EconomyAgentSystem:beginFight(ship, agent, station, now)
    local job = agent.job
    local CombatAgent = require("Modules.Factions.Components").CombatAgent
    local centre, radius, task, postId, points = nil, nil, nil, nil, 4
    if job.kind == "escort" or job.kind == "rescue" then
        local ward, rescue = Registry:alive(job.wardId), job.kind == "rescue"
        if not ward then return self:endJob(agent) end
        if rescue and not self:rescueOpen(job) then return self:endJob(agent) end
        if not rescue and not job.follow and not self:escortable(ward) then return self:endJob(agent) end
        -- Its escort follows it in the scene.
        Presence.DormantShips:wake(ward)
        centre, radius, task, points = EntityPosition.Get(ward), self.defenseRadius, Enums.CombatTask.Escort, 4
        agent.activity = (rescue and "answering the call of " or "escorting ") .. nameOf(job.wardId)
        Log.Debug("[EconomyAgent] %s took %s %s for %d", tostring(ship), rescue and "a rescue of" or "an escort of",
            tostring(ward), job.payout)
    elseif job.kind == "sweep" then
        local threats = require("Modules.Factions.Systems.ThreatSystem")
        local spot = threats:getHotspot(job.spotId)
        if not spot then return self:endJob(agent) end
        -- A defense goes to where the attacker was seen last; a sweep searches round the hotspot.
        local seen = job.defense and threats:lastAttacker(spot) or spot
        job.payerId = job.payerId or (spot.payer and spot.payer.id)
        centre = Position(seen.x, seen.y, seen.z)
        radius = (job.defense and self.defenseRadius or self.sweepRadius)
        task, points = Enums.CombatTask.Patrol, 8
        agent.activity = job.defense and "defending traffic" or "sweeping for raiders"
        Log.Debug("[EconomyAgent] %s took a %s job at hotspot %d (danger %.1f) for %d", tostring(ship),
            job.defense and "defense" or "sweep", spot.id, spot.danger, job.payout)
    elseif job.kind == "patrol" then
        if not station then return self:endJob(agent) end
        local body = station:get(PhysicsComponents.RigidBody):getRigidBody()
        centre, radius, task = body:getPos(), body:getBoundingRadius() * 8, Enums.CombatTask.Patrol
        -- The guards of a station fly its route as a wing: many points, so its turns are gentle.
        postId, points = station.id, 16
        agent.activity = (job.defends and "defending " or "patrolling at ") .. nameOf(station.id)
    else
        -- Where it lies in wait: at its place, beside another raider there, else where it is.
        local place = RaiderSystem():place(job.placeId)
        local at = place or EntityPosition.Get(ship)
        centre = Position(at.x, at.y, at.z)
        if place then
            local angle, aside = (ship.id % 1024) * 2.4, self.raidPatrolRadius
            centre.x, centre.z = centre.x + math.cos(angle) * aside, centre.z + math.sin(angle) * aside
        end
        radius, task = self.raidPatrolRadius, Enums.CombatTask.Raid
        agent.activity = "raiding"
    end
    if not ship:get(CombatAgent) then
        local combat = CombatAgent(task, circleRound(centre, radius, points), postId)
        combat.ward = job.wardId
        combat.armedOnly = combat.armedOnly or job.defends == true
        ship:add(combat)
    end
    -- A raid's time runs from when it reaches its place (`raidOn`), which takes no longer than any leg.
    agent.waitUntil = now + (job.kind == "raid" and self.maxLegS or job.duration)
    enter(agent, State.Fighting, agent.activity)
end

---Whether the call for help a rescue answers still stands: its project is open.
---@param job EconomyJob
---@return boolean
function EconomyAgentSystem:rescueOpen(job)
    local project = Registry:alive(job.projectId)
    local data = project and project:get(require("Modules.Projects.Components.ProjectComponent"))
    return data ~= nil and data:isOpen() and Registry:alive(job.wardId) ~= nil
end

---The ship the agent escorts under standing "escort" orders (`escortWardId`), or nil: none while it
---is assigned to an open project (`projectId`), which it works instead.
---@param agent EconomyAgentComponent
---@return Entity|nil
function EconomyAgentSystem:standingWard(agent)
    if agent.orders ~= "escort" then return nil end
    local project = Registry:alive(agent.projectId)
    local data = project and project:get(require("Modules.Projects.Components.ProjectComponent"))
    if data and data:isOpen() then return nil end
    return Registry:alive(agent.escortWardId)
end

---Whether a ship is on, or about to start, the leg an escort protects (cargo to its buyer): loading
---it, leaving port with it, or on its way and not yet in its buyer's port; for a miner also the way
---out to its rock and the mining there.
---@param ward Entity
---@param wardAgent EconomyAgentComponent|nil Its captain's agent (looked up when not given)
---@return boolean
function EconomyAgentSystem:escortable(ward, wardAgent)
    wardAgent = wardAgent or PeopleManager:commandOf(ward, Economy.EconomyAgent)
    -- A ship with no captain's job (the player's) is escorted while its Escort project lasts.
    if not wardAgent and ward:get(require("Modules.Constructs.Components").ControlInput) then return true end
    -- A convoy's ship is escorted until the convoy is where it was to bring it (`ConvoySystem`).
    local convoy = ward:get(ConvoyMember)
    if convoy then return convoy.underWay end
    local job = wardAgent and wardAgent.job
    if not job then return false end
    local state = wardAgent.state
    if state == State.Buying or (state == State.Undocking and job.stage == "sell") then return true end
    if state == State.FlyingToMine or state == State.Mining then return true end
    if state ~= State.DockingToSell then return false end
    local phase = DockingSystem:phaseOf(ward)
    return phase == nil or phase == Enums.DockingPhase.Approaching
end

---Whether an escorted ship made it to its buyer: it is docking there or docked, or trading. A ward
---that gave its leg up, or is still on the way when the escort's time runs out, didn't. A ward with no
---trade leg (the player's ship, escorted for a time) makes it by being there.
---@param ward Entity
---@return boolean
function EconomyAgentSystem:wardArrived(ward)
    local wardAgent = PeopleManager:commandOf(ward, Economy.EconomyAgent)
    if not wardAgent then return true end
    local convoy = ward:get(ConvoyMember)
    if convoy then return convoy.arrived end
    if wardAgent.state == State.Selling then return true end
    local phase = DockingSystem:phaseOf(ward)
    return wardAgent.state == State.DockingToSell and (phase == Phase.Entering or phase == Phase.Docked)
end

---Ends the fighting job: the ship leaves `CombatAgentSystem`, and a security job is paid: out of its
---project's escrow while the project is open, else by the project's owner (a patrol's station, a
---hotspot's payer, an escorted ship). A rescue pays whoever saved the ship, when it is saved
---(`RescueProjectSystem`), not here.
---@param ship Entity
---@param agent EconomyAgentComponent
function EconomyAgentSystem:endFight(ship, agent)
    require("Modules.Factions.Systems.CombatAgentSystem"):release(ship)
    local job = agent.job
    local payer = nil
    if job and (job.kind == "patrol" or job.kind == "sweep" or job.kind == "escort") then
        payer = Registry:alive(job.payerId) or (job.kind == "patrol" and Registry:alive(job.destination))
            or (job.kind == "escort" and Registry:alive(job.wardId)) or nil
    end
    -- An escort earns its pay when its ward made it to its buyer with the escort near: within the
    -- defense radius, twice over for the ward's approach to the port.
    local earned = job ~= nil and job.kind ~= "rescue"
    if job and job.kind == "escort" then
        local ward = Registry:alive(job.wardId)
        local near = ward and EntityPosition.Get(ward):distance(EntityPosition.Get(ship)) <= 2 * self.defenseRadius
        local arrived = ward and self:wardArrived(ward)
        earned = (arrived and near) and true or false
        local wardAgent = ward and PeopleManager:commandOf(ward, Economy.EconomyAgent)
        Log.Debug("[EconomyAgent] %s ends its escort of %s (ward state %s, docking %s; %s)", tostring(ship),
            tostring(ward), tostring(wardAgent and wardAgent.state), tostring(ward and DockingSystem:phaseOf(ward)),
            earned and "paid" or (arrived and "too far to be paid" or "the ward didn't make it"))
    end
    local paid = 0
    if earned and job then
        local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
        paid = ProjectManager:payContract(Registry:alive(job.projectId), ship, job.payout, "patrol", payer,
            not job.cutShort)
    end
    if paid > 0 then
        agent:addEarnings("patrol", paid)
        PeopleManager:reportEarnings(ship, "patrol", paid)
    end
    -- Only one with a base left is on its way back: without one it raids on.
    if job and job.defends then agent.homeward = RaiderSystem():homeOf(ship) ~= nil or nil end
    agent:finishTrip()
    self:endJob(agent)
end

---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
function EconomyAgentSystem:buy(ship, agent, now)
    local job = agent.job
    local station = Registry:alive(job.source)
    if not station then return self:endJob(agent) end
    local bought, spent = MarketplaceSystem:buyNow(station, ship, job.itemId, job.quantity,
        math.ceil(job.buyPrice * (1 + self.priceSlack)))
    agent.spent = agent.spent + spent
    dropClaims(job, "ask:")
    if bought <= 0 then return self:endJob(agent) end
    Log.Debug("[EconomyAgent] %s bought %d %s at %s for %d", tostring(ship), bought, itemName(job.itemId),
        nameOf(job.source), spent)
    job.quantity = bought
    job.stage = "sell"
    self:startStage(ship, agent, now)
end

---@param ship Entity
---@param agent EconomyAgentComponent
function EconomyAgentSystem:sell(ship, agent)
    local job = agent.job
    local station = Registry:alive(job.destination)
    -- A batch done by now becomes its material first (`OnboardRefining`).
    OnboardRefining.collect(ship, MarketplaceSystem:now())
    if station then
        local held = InventoryManager:count(ship:get(Economy.Inventory), job.itemId)
        local sold, earned = MarketplaceSystem:sellNow(station, ship, job.itemId, held,
            math.max(1, math.floor(job.sellPrice * (1 - self.priceSlack))))
        local activity = (job.kind == "mining" or job.kind == "salvage") and job.kind or (job.kind == "sale" and "sale" or "trade")
        -- A Supply project's haul contract pays its fee a unit out of the project's escrow, to a ship
        -- it lets take it: the only fee there is. A contract that ended (or pays less) since the job was
        -- planned pays what it pays now; the station never makes the difference up.
        local fee = require("Modules.Projects.Managers.ProjectMethods").payHaul(ship, job.destination, job.itemId,
            sold)
        if fee > 0 then agent:addEarnings("contract", fee) end
        agent:addEarnings(activity, earned)
        PeopleManager:reportEarnings(ship, activity, earned + fee)
        if sold > 0 then
            agent:finishTrip()
            Log.Debug("[EconomyAgent] %s sold %d %s at %s for %d (contract fee %d)", tostring(ship), sold,
                itemName(job.itemId), nameOf(job.destination), earned, fee)
        end
    end
    -- Whatever didn't sell is sold elsewhere by the next job; the agent stays docked till then.
    self:endJob(agent)
end

---Flies a feeding miner to the industry ship it sells its ore to, and hands it over there. The job ends
---with no sale when the ship is gone or takes that ore no more (its run ended): the miner keeps its
---ore, and its next job sells it.
---@param ship Entity
---@param agent EconomyAgentComponent
function EconomyAgentSystem:flyToHandOver(ship, agent)
    local job = agent.job
    local buyer = Registry:alive(job.destination)
    local refinery = buyer and buyer:get(Economy.OnboardRefinery)
    if not refinery or refinery:getFeeding() ~= job.itemId then return self:endJob(agent) end
    local status = agent.order and Nav.status(agent.order)
    if status == Enums.NavOrderStatus.Done then
        self:dropOrder(agent)
        local units, paid = OnboardRefining.handOver(ship, buyer, job.itemId)
        if units > 0 then
            agent:addEarnings("mining", paid)
            PeopleManager:reportEarnings(ship, "mining", paid)
            agent.trips = agent.trips + 1
            Log.Debug("[EconomyAgent] %s handed %d %s to %s for %d", tostring(ship), units, itemName(job.itemId),
                nameOf(job.destination), paid)
        end
        self:endJob(agent)
    elseif not status or status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
        self:endJob(agent)
    end
end

---@param ship Entity
---@param agent EconomyAgentComponent
function EconomyAgentSystem:flyToSalvage(ship, agent)
    if not Registry:alive(agent.job.source) then return self:endJob(agent) end
    local status = agent.order and Nav.status(agent.order)
    if status == Enums.NavOrderStatus.Done then
        self:dropOrder(agent)
        agent.job.cut = 0
        enter(agent, State.Salvaging, "salvaging " .. nameOf(agent.job.source))
    elseif not status or status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
        self:endJob(agent)
    end
end

---Cuts the job's item out of the wreck into the hold at `salvageRate` (scrap from its hull, or
---cargo and parts from its hold), until the job's quantity, a full hold or none of it left in the
---wreck; then sells it.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
---@param dt number
function EconomyAgentSystem:salvage(ship, agent, now, dt)
    local job = agent.job
    local wreck = Registry:alive(job.source)
    local data = wreck and wreck:get(require("Modules.Salvage.Components").Wreck)
    local inventory = ship:get(Economy.Inventory)
    local done = not data
    if data then
        job.cut = (job.cut or 0) + self.salvageRate * dt
        local whole = math.floor(job.cut)
        if whole > 0 then
            job.cut = job.cut - whole
            local take = math.min(whole, InventoryManager:getRoomFor(inventory, job.itemId),
                job.quantity - InventoryManager:count(inventory, job.itemId))
            take = data:take(job.itemId, take)
            if take > 0 then InventoryManager:add(inventory, job.itemId, take) end
        end
        done = InventoryManager:count(inventory, job.itemId) >= job.quantity or data:countOf(job.itemId) < 1
            or InventoryManager:getRoomFor(inventory, job.itemId) <= 0
    end
    require("Modules.Salvage.Systems.WreckSystem"):salvageLaser(ship, job, wreck, not done)
    if not done then return end
    dropClaims(job, "wreck:")
    local held = InventoryManager:count(inventory, job.itemId)
    if held <= 0 then return self:endJob(agent) end
    job.quantity = held
    job.full = InventoryManager:getRoomFor(inventory, job.itemId) <= 0
    job.stage = "sell"
    self:startStage(ship, agent, now)
end

-- Looking for ore and mining it.
require("Modules.Economy.Systems.EconomyAgentMining")(EconomyAgentSystem,
    { enter = enter, itemName = itemName, dropClaims = dropClaims })

return EconomyAgentSystem()
