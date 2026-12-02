-- Runs the economy demo (`States/App/EconomyDemo.lua`) on its own and checks its work:
--   * every ship docks at a station (a ship without a job docks to wait), and ships leave their ports;
--   * a trade run buys at one station and sells at another; ore that was mined is sold;
--   * every station's market trades, and every station's production finishes cycles;
--   * credits are kept: the stations' and people's balances, the credits held in open bids and in
--     the projects' escrow add up to the start's plus the income the colonies were paid;
--   * escrow comes back: a bid's credits to the owner that paid them when the ship is gone, and an
--     ask's goods to a hold that was filled meanwhile.
-- The run ends when the work has been seen, not after a time; a simulated-time limit turns a hang into
-- a failure, and a ship that flies one leg for STUCK_S ends the run early with its flight state logged.
-- Logs each failed check and ends with a failure exit code.

local Registry          = require("Core.ECS.Registry")
local EconomyDemo       = require("States.App.EconomyDemo")
local Economy           = require("Modules.Economy.Components")
local AccountManager    = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local InventoryManager  = require("Modules.Economy.Managers.InventoryManager")
local Items             = require("Shared.Registries.Items")
local Entity            = require("Core.ECS.Entity")
local DockingSystem     = require("Modules.Docking.Systems.DockingSystem")
local PeopleManager     = require("Modules.People.Managers.PeopleManager")
local People            = require("Modules.People.Components")
local Nav               = require("Modules.Navigation")
local DormantShips      = require("Modules.Presence").DormantShips
local PhysicsComponents = require("Modules.Physics.Components")
local EntityPosition    = require("Shared.Helpers.EntityPosition")

---@class EconomyDemoTest: EconomyDemo
local DemoTest = Subclass("EconomyDemoTest", EconomyDemo)

-- A wait that never ends becomes a failure after this many seconds of simulated time.
local MAX_WAIT_S = 1500
-- A ship whose agent flies the same leg this many seconds of simulated time is stuck (a whole passing
-- run takes less).
local STUCK_S = 600
-- Simulated seconds between the stuck checks.
local STUCK_CHECK_S = 30
-- Simulated seconds per second of the clock, at most.
local TIME_SCALE = 8
-- The simulated time a frame advances, at most: navigation and the agents act once a frame, so a
-- longer step changes how ships fly. The run lowers its time scale while frames are slower than this
-- needs (and raises it again after), so a slow machine makes the run slower, not different.
DemoTest.maxStepS = TIME_SCALE / 60
-- Credits may be off by this much in all, for the rounding of trade prices.
local CREDIT_TOLERANCE = 0

function DemoTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("EconomyDemoTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---Waits, a frame at a time, until `done()` holds.
---@param done fun(): boolean
---@param what string Named in the failure when the wait runs out
---@param detail (fun(): string)|nil Tells, when the wait runs out, what it was waiting on
---@return boolean reached
function DemoTest:waitUntil(done, what, detail)
    local start = MarketplaceSystem:now()
    while not done() do
        if self:checkStuck() then
            Log.Info("EconomyDemoTest: %.0f s of simulated time, %d checks passed, %d failed (ended early)",
                MarketplaceSystem:now(), self.passed, self.failed)
            self:quit(Core.ExitCode.Failure)
            coroutine.yield()
            return false
        end
        if MarketplaceSystem:now() - start > MAX_WAIT_S then
            self:check(false, what, "ran out of time" .. (detail and ("; " .. detail()) or ""))
            return false
        end
        coroutine.yield()
    end
    Log.Info("EconomyDemoTest: %s at %.0f s", what, MarketplaceSystem:now())
    return true
end

---Every credit in the economy: the balances of the stations and of every person (a ship's account is
---its owner-captain's wallet; its crew's wallets hold their pay), and the credits open bids hold.
---@return number
function DemoTest:totalCredits()
    local total = 0
    for _, station in ipairs(self.scene.stations) do total = total + AccountManager:balanceOf(station.entity) end
    for person in Registry:view(People.Person) do total = total + AccountManager:balanceOf(person) end
    for _, market in Registry:view(Economy.Marketplace) do
        for _, bid in ipairs(market:getBids()) do
            if Registry:hasEntity(bid) then
                total = total + bid:get(Economy.Quantity):getQuantity() * bid:get(Economy.Price):getPrice()
            end
        end
    end
    -- What projects hold in escrow (an ended project's is back in an account, at 0).
    for _, project in Registry:view(require("Modules.Projects.Components.ProjectComponent")) do
        total = total + project.escrow
    end
    return total
end

---The credits the stations' production has paid them, all told.
---@return number
function DemoTest:incomePaid()
    local paid = 0
    for _, station in ipairs(self.scene.stations) do
        for _, line in ipairs(station.entity:get(Economy.Production):getLines()) do
            paid = paid + line.cycles * (line.recipe.income or 0)
        end
    end
    return paid
end

function DemoTest:onInit()
    self.passed, self.failed = 0, 0
    self.timeScale = TIME_SCALE
    EventBus:setTimeScale(TIME_SCALE)
    EconomyDemo.onInit(self)
    self.docked, self.undocked = {}, {}
    self.legs, self.nextStuckCheck, self.frames = {}, 0, 0
    self.cases = coroutine.create(function() self:runCases() end)
end

---Notes the ships that have docked, and those that have left a port since.
function DemoTest:noteDockings()
    for _, ship in ipairs(self.ships) do
        local id = ship.entity.id
        local docked = DockingSystem:isDocked(ship.entity)
        if docked then self.docked[id] = true end
        if self.docked[id] and not docked and DockingSystem:phaseOf(ship.entity) == nil then self.undocked[id] = true end
    end
end

---@param jobKind string "trade" or "mining"
---@return boolean
function DemoTest:someoneEarned(jobKind)
    for _, ship in ipairs(self.ships) do
        local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
        if agent and (agent.earnedBy[jobKind] or 0) > 0 then return true end
    end
    return false
end

---The ships not in `set`, with what each is doing.
---@param set table<integer, boolean>
---@return string
function DemoTest:shipsMissing(set)
    local parts = {}
    for _, ship in ipairs(self.ships) do
        if not set[ship.entity.id] then
            local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
            local phase = DockingSystem:phaseOf(ship.entity)
            parts[#parts + 1] = string.format("%s (%s, state %s, docking phase %s)", ship.name,
                agent and agent:getActivity() or "no agent", agent and tostring(agent:getState()) or "-", tostring(phase))
        end
    end
    return table.concat(parts, "; ")
end

---What a ship's flight is doing now: dormant, the order's status and flight, where it is and where it
---goes.
---@param ship table
---@param agent EconomyAgentComponent
---@return string
function DemoTest:flightOf(ship, agent)
    local entity = ship.entity
    local pos = EntityPosition.Get(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    local v = body and body:getVelocity()
    local speed = v and math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) or -1
    local parts = { string.format("dormant %s, control %s, at (%.0f, %.0f, %.0f), speed %.1f",
        tostring(DormantShips:isDormant(entity)), tostring(Nav.controlOwner(entity)), pos.x, pos.y, pos.z, speed) }
    local order = agent.order
    if order and Registry:hasEntity(order) then
        local flight = order:get(Nav.Components.OrderFlight)
        parts[#parts + 1] = string.format("order %s (failure %s)", tostring(Nav.status(order)),
            tostring(Nav.failure(order)))
        if flight then
            parts[#parts + 1] = string.format("begun %s, tracking %s, plan %s, pending %s, elapsed %.0f, adopted %d",
                tostring(flight.begun), tostring(flight.tracking), flight.plan and "yes" or "no",
                flight.pending and "yes" or "no", flight.elapsed or -1, flight.adopted or 0)
        end
        local moveTo = order:get(Nav.Components.MoveToOrder)
        local targetId = moveTo and moveTo:getTargetEntityId()
        local target = targetId and Entity(targetId)
        local at = (target and Registry:hasEntity(target) and EntityPosition.Get(target)) or (moveTo and moveTo:getTargetPos())
        if at then
            local dx, dy, dz = at.x - pos.x, at.y - pos.y, at.z - pos.z
            parts[#parts + 1] = string.format("target (%.0f, %.0f, %.0f), %.0f away, route %d points", at.x, at.y, at.z,
                math.sqrt(dx * dx + dy * dy + dz * dz), #Nav.route(order))
        end
    else
        parts[#parts + 1] = "no order"
    end
    return table.concat(parts, "; ")
end

---Notes how long each ship's agent has flown its leg, and ends the run when one has flown it for
---STUCK_S: logs every such ship's flight first.
---@return boolean stuck
function DemoTest:checkStuck()
    local now = MarketplaceSystem:now()
    if now < self.nextStuckCheck then return false end
    -- The mean simulated step since the last check: flight is checked at the steps the run takes.
    local meanStep = self.frames > 0 and STUCK_CHECK_S / self.frames or 0
    self.nextStuckCheck, self.frames = now + STUCK_CHECK_S, 0
    local stuck = {}
    for _, ship in ipairs(self.ships) do
        local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
        local activity = agent and agent:getActivity() or ""
        local order = agent and agent.order
        local id = ship.entity.id
        local leg = self.legs[id]
        if not leg or leg.activity ~= activity or leg.order ~= order then
            self.legs[id] = { activity = activity, order = order, since = now }
        elseif activity:find("^flying") and now - leg.since > STUCK_S then
            stuck[#stuck + 1] = string.format("%s (%s for %.0f s; %s)", ship.name, activity, now - leg.since,
                self:flightOf(ship, agent))
        end
    end
    if #stuck == 0 then return false end
    for _, line in ipairs(stuck) do Log.Warn("EconomyDemoTest: STUCK %s", line) end
    Log.Warn("EconomyDemoTest: STUCK mean simulated step %.3f s (cap %.3f s), time scale %.2f", meanStep,
        DemoTest.maxStepS, self.timeScale)
    self:check(false, "no ship is stuck", string.format("%d stuck at %.0f s", #stuck, now))
    return true
end

---@return boolean
function DemoTest:everyShip(set)
    for _, ship in ipairs(self.ships) do
        if not set[ship.entity.id] then return false end
    end
    return true
end

---@return string|nil missing The first station whose market hasn't traded or whose lines haven't cycled
function DemoTest:idleStation()
    for _, station in ipairs(self.scene.stations) do
        local market = station.entity:get(Economy.Marketplace)
        local traded = false
        for _ in pairs(market.history) do traded = true end
        local cycled = false
        for _, line in ipairs(station.entity:get(Economy.Production):getLines()) do
            if line.cycles > 0 then cycled = true end
        end
        if not traded or not cycled then return station.name end
    end
    return nil
end

---Escrow coming back, on a ship made for it that pays from its owner's account: a bid's credits when
---the ship is destroyed, and an ask's goods when the ship has filled its hold since posting it.
function DemoTest:escrowCases()
    local market = self.scene.stations[1].entity
    local item
    for id = 1, Items:getItemCount() do
        local definition = Items:getDefinition(id)
        if definition and (definition.mass or 0) > 0 then item = definition break end
    end
    local owner = Entity.Create("EscrowTestOwner", Economy.PlayerBankAccount(1000))
    local function newShip()
        return Entity.Create("EscrowTestShip", Economy.Inventory(item.mass * 10), Economy.Ownership(owner.id))
    end

    local ship = newShip()
    local bid = MarketplaceSystem:postBid(market, ship, item.id, 5, 1)
    self:check(bid ~= nil and AccountManager:balanceOf(owner) == 995, "a ship's bid is paid from its owner")
    Registry:destroyEntity(ship)
    MarketplaceSystem:removeEndedOrders(market:get(Economy.Marketplace))
    self:check(AccountManager:balanceOf(owner) == 1000, "a destroyed ship's bid refunds its owner",
        string.format("owner's balance %d", AccountManager:balanceOf(owner)))

    ship = newShip()
    local inventory = ship:get(Economy.Inventory)
    InventoryManager:add(inventory, item.id, 6)
    local ask = MarketplaceSystem:postAsk(market, ship, item.id, 6, 1e6)
    local filled = InventoryManager:getRoomFor(inventory, item.id)
    InventoryManager:add(inventory, item.id, filled)
    MarketplaceSystem:cancelOrder(market, ask)
    self:check(ask ~= nil and filled == 4 and InventoryManager:count(inventory, item.id) == 10,
        "an ask's goods come back to a hold filled since",
        string.format("room while asked %d, held after %d", filled, InventoryManager:count(inventory, item.id)))
    Registry:destroyEntity(ship)
    Registry:destroyEntity(owner)
end

function DemoTest:runCases()
    self:waitUntil(function() return self.started end, "the ships become agents")
    -- The income paid before now (the long first frames run whole cycles) is in the start's credits.
    self.startCredits, self.startIncome = self:totalCredits(), self:incomePaid()
    self:waitUntil(function() return next(self.docked) ~= nil end, "a ship docks")
    self:waitUntil(function() return self:someoneEarned("trade") end, "a trade run sells")
    self:waitUntil(function() return self:someoneEarned("mining") end, "mined ore sells")
    self:waitUntil(function() return self:idleStation() == nil end, "every station trades and produces")
    self:waitUntil(function() return self:everyShip(self.docked) end, "every ship docks",
        function() return self:shipsMissing(self.docked) end)
    self:waitUntil(function() return next(self.undocked) ~= nil end, "a ship leaves a port")

    local expected = self.startCredits + self:incomePaid() - self.startIncome
    local total = self:totalCredits()
    self:check(math.abs(total - expected) <= CREDIT_TOLERANCE, "credits are kept",
        string.format("%.0f in the economy, %.0f expected", total, expected))
    local idle = self:idleStation()
    self:check(idle == nil, "every station trades and produces", idle)
    self:escrowCases()

    for _, ship in ipairs(self.ships) do
        local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
        local trips, earned, spent = agent:getStats()
        Log.Info("EconomyDemoTest: %s: %d trips, earned %.0f, spent %.0f, balance %.0f", ship.name, trips, earned,
            spent, AccountManager:balanceOf(ship.entity))
    end
    Log.Info("EconomyDemoTest: %.0f s of simulated time, %d checks passed, %d failed", MarketplaceSystem:now(),
        self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param data EventData
function DemoTest:onPreSim(data)
    EconomyDemo.onPreSim(self, data)
    self.frames = self.frames + 1
    self:noteDockings()
    local ok, err = coroutine.resume(self.cases)
    if not ok then
        Log.Warn("EconomyDemoTest: %s", tostring(err))
        self:quit(Core.ExitCode.Failure)
    end
end

---Fits the time scale to the frame rate, so a frame's step stays within `maxStepS` and the simulated
---clock and the flight advance together, then steps the simulation.
---@param data EventData
function DemoTest:onSim(data)
    local dt = data:deltaTime()
    if dt > self.maxStepS * 1.05 then
        self.timeScale = math.max(1, self.timeScale * self.maxStepS / dt)
    elseif dt < self.maxStepS * 0.8 and self.timeScale < TIME_SCALE then
        self.timeScale = math.min(TIME_SCALE, self.timeScale * 1.05)
    end
    EconomyDemo.onSim(self, data)
end

---The app's input handling sets the clock to real time each frame: the run takes it back after.
---@param data EventData
function DemoTest:onInput(data)
    EconomyDemo.onInput(self, data)
    EventBus:setTimeScale(self.timeScale)
end

return DemoTest
