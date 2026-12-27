-- The industry ship (`ShipKindDefs.IndustryShip`): it mines with several lasers, refines its ore on board
-- in timed batches (`OnboardRefining`) and sells the material, and other miners feed it ore. Checks the
-- on-board recipes; the captains' planner from hand-made snapshots (an industry ship's run ends at a
-- buyer of the material, a plain miner's at a buyer of the ore, a miner takes an industry ship's feed bid
-- when it pays more, an industry ship that holds cargo sells it first); a batch on a spawned ship (the ore
-- stays until it is done, then becomes the material at once, and the captain's run hands over to it); a job
-- that ends in the middle of its mining run (the run, the ore feed and the ship's controls end with it); its
-- save record (the batch and its end time come back); and feeding (the job board lists the ship as a
-- buyer of the ore while it mines and not to haulers, a miner flies to it and hands the ore over for pay,
-- and a miner whose ship stopped taking ore, or is gone, ends its job and keeps the ore). Logs each failed
-- check and ends with a failure exit code.
--
--   LTHEORY_INDUSTRY_SHOTS  a folder: after the checks, screenshots of the industry ship mining a rock and a
--                           miner handing it ore
local Registry = require('Core.ECS.Registry')
local Scenarios = require('Config.Scenarios')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local Items = require('Shared.Registries.Items')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local OnboardRefining = require('Modules.Economy.Managers.OnboardRefining')
local OnboardRecipes = require('Shared.Economy.OnboardRecipes')
local JobPlanner = require('Shared.Economy.JobPlanner')
local JobBoardSystem = require('Modules.Economy.Systems.JobBoardSystem')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local SaveSchema = require('Core.Save.SaveSchema')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local MiningSystem = require('Modules.Economy.Systems.MiningSystem')
local ControlOwnerSystem = require('Modules.Constructs.Systems.ControlOwnerSystem')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local Presence = require('Modules.Presence.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Rendering = require('Modules.Rendering.Components')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local FieldRock = require('Modules.CelestialObjects.Components').FieldRock
local Factions = require('Modules.Factions.Components')
local Game = require('States.App.LTheoryRedux')
require('Modules.Economy.Save')

---@class IndustryShipTest: LimitTheoryRedux
local IndustryShipTest = Subclass('IndustryShipTest', Game)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
IndustryShipTest.autostartScenario = scenario
IndustryShipTest.autostartSeed = 7

local State = Enums.EconomyAgentState
local L, Kind, Flag = JobPlanner.Layout, JobPlanner.Kind, JobPlanner.Flag
-- The frame the spawned ships are equipped by; the most frames a hand-over may take.
local EQUIP_FRAME, HANDOVER_FRAMES = 120, 1800
-- The ore a feeder hands over (what a miner's hold takes of iron ore) and the feed price a unit.
local FED, FEED_PRICE = 50, 50
local SHOTS = os.getenv('LTHEORY_INDUSTRY_SHOTS')

function IndustryShipTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function IndustryShipTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("IndustryShipTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("IndustryShipTest: FAILED: " .. what, ...)
    end
end

---Iron ore refines on board into iron, as at a refinery but without energy cells.
function IndustryShipTest:checkRecipes()
    local ore, iron = Items.RawMaterials.IronOre.id, Items.RefinedMaterials.Iron.id
    local recipe = OnboardRecipes.forOre(ore)
    self:check(recipe ~= nil and recipe.output == iron and math.abs(recipe.ratio - 0.8) < 1e-9
        and math.abs(recipe.seconds - 3) < 1e-9, "iron ore refines into iron, %s a unit, %s s a unit",
        tostring(recipe and recipe.ratio), tostring(recipe and recipe.seconds))
    self:check(OnboardRecipes.forOre(iron) == nil, "iron is no ore to refine")
    local kind = ShipKinds.IndustryShip
    self:check(kind and kind.big and kind.miningLaser and (kind.lasers or 1) > 1 and (kind.refineLines or 0) > 0,
        "the industry ship is big, with %s lasers and %s refinery lines", tostring(kind and kind.lasers),
        tostring(kind and kind.refineLines))
end

local function push(flat, layout, fields)
    local base = #flat
    for name, offset in pairs(layout) do
        if name ~= "Stride" then flat[base + offset + 1] = fields[name] or 0 end
    end
end

-- Snapshot ids: a rock of iron ore, the station that bids for the ore, the one that bids for iron, and
-- an industry ship's feed bid.
local ROCK, ORE_BUYER, IRON_BUYER, FEEDER_SHIP = 201, 202, 203, 204

---A snapshot of a rock of iron ore and the stations around it, with one agent: an industry ship
---(`refiner`) or a plain miner, and the bids `opts` gives.
local function snapshot(refiner, opts)
    local ore, iron = Items.RawMaterials.IronOre.id, Items.RefinedMaterials.Iron.id
    local s = { params = { now = 0, dockOverheadS = 40, minProfit = 30, bigShipM = 100, berthRate = 60,
        bulkMinMass = 600, bulkFill = 0.3, miningRunS = 180, refineRunS = 420 } }
    s.stations = {}
    -- The feed bid's industry ship mines nearby.
    for _, place in ipairs({ { ORE_BUYER, 3000 }, { IRON_BUYER, 6000 }, { FEEDER_SHIP, 1500 } }) do
        local id = place[1]
        push(s.stations, L.Station, { Id = id, X = place[2], Y = 0, Z = 0, Safe = 1, Arrival = 1, Radius = 1,
            Ports = id == FEEDER_SHIP and 0 or 4, Berths = id == FEEDER_SHIP and 0 or 550,
            FreeBerth = id == FEEDER_SHIP and 0 or 550 })
    end
    s.rocks = {}
    push(s.rocks, L.Rock, { Id = ROCK, X = 0, Y = 0, Z = 0, Safe = 1, Arrival = 1, Radius = 1 })
    s.bids, s.mining = {}, {}
    push(s.bids, L.Bid, { Station = ORE_BUYER, Item = ore, Price = 30, Demand = 400 })
    push(s.mining, L.Mining, { Rock = ROCK, Station = ORE_BUYER, Item = ore, Sell = 30, Left = 50000, Demand = 400 })
    push(s.bids, L.Bid, { Station = IRON_BUYER, Item = iron, Price = 80, Demand = 6000 })
    if opts.feed then
        push(s.bids, L.Bid, { Station = FEEDER_SHIP, Item = ore, Price = opts.feed, Demand = 5000 })
        push(s.mining, L.Mining, { Rock = ROCK, Station = FEEDER_SHIP, Item = ore, Sell = opts.feed, Left = 50000,
            Demand = 5000 })
    end
    s.itemMasses = {}
    push(s.itemMasses, L.ItemMass, { Item = ore, Mass = 6 })
    push(s.itemMasses, L.ItemMass, { Item = iron, Mass = 5 })
    s.refines = {}
    push(s.refines, L.Refine, { Ore = ore, Output = iron, Ratio = 0.8, Seconds = 3 })
    s.cargo = {}
    if opts.carrying then push(s.cargo, L.Cargo, { Agent = 1, Item = iron, Count = opts.carrying }) end
    s.agents = {}
    local hold = refiner and 10000 or 480
    push(s.agents, L.Agent, { Id = 1, X = 0, Y = 50, Z = 0, MaxSpeed = 100, Drag = 0.1, FreeMass = hold,
        Balance = 1e7, Flags = Flag.Hold + Flag.Laser + (refiner and Flag.Refines or 0), Caution = 0.5,
        Size = refiner and 400 or 30, Hold = hold, MineRate = refiner and 2 or 0.5, Lines = refiner and 4 or 0 })
    return s
end

local function jobOf(s)
    local r, R = JobPlanner.planAll(s), L.Result
    return { kind = r[R.Kind + 1], item = r[R.Item + 1], destination = r[R.Destination + 1],
        source = r[R.Source + 1], quantity = r[R.Quantity + 1] }
end

---An industry ship mines to sell the material; a plain miner sells the ore, to an industry ship when it
---pays more; an industry ship holding a batch's material sells that first.
function IndustryShipTest:checkPlanner()
    local ore = Items.RawMaterials.IronOre.id
    local job = jobOf(snapshot(true, {}))
    self:check(job.kind == Kind.Mining and job.source == ROCK and job.destination == IRON_BUYER and job.item == ore
        and job.quantity > 480, "an industry ship mines %s ore to sell its iron at the iron buyer (%s)",
        tostring(job.quantity), tostring(job.destination))
    local plain = jobOf(snapshot(false, {}))
    self:check(plain.kind == Kind.Mining and plain.destination == ORE_BUYER,
        "a plain miner sells its ore to the ore buyer (%s)", tostring(plain.destination))
    local fed = jobOf(snapshot(false, { feed = 45 }))
    self:check(fed.kind == Kind.Mining and fed.destination == FEEDER_SHIP,
        "a plain miner takes an industry ship's better feed bid (%s)", tostring(fed.destination))
    local refinerFeed = jobOf(snapshot(true, { feed = 45 }))
    self:check(refinerFeed.destination ~= FEEDER_SHIP, "an industry ship does not feed another (%s)",
        tostring(refinerFeed.destination))
    local holding = jobOf(snapshot(true, { carrying = 800 }))
    self:check(holding.kind == Kind.Sale and holding.destination == IRON_BUYER,
        "an industry ship holding iron sells it first (kind %s)", tostring(holding.kind))
end

---The first faction station that is not a marauders', and its faction.
local function firstStation()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) then
            return station, faction
        end
    end
end

function IndustryShipTest:spawnShips()
    local station, faction = firstStation()
    if not station then return end
    self.station, self.faction = station, faction
    self.industry = SpawnerSystem:spawnAgent({ kind = "IndustryShip", owner = faction.leader,
        position = SpawnerSystem:besideStation(station, 70) })
    self.feeders = {}
    for i = 1, 3 do
        self.feeders[i] = SpawnerSystem:spawnAgent({ kind = "Miner", position = SpawnerSystem:besideStation(station, 70 + i) })
    end
end

---The captain of a ship's agent.
local function agentOf(ship)
    local commander = PeopleManager:commanderOf(ship)
    return commander and commander:get(Economy.EconomyAgent)
end

---Holds an agent still: waiting, its job dropped, for the rest of the test.
local function hold(ship)
    local agent = agentOf(ship)
    if not agent then return nil end
    if agent.job then EconomyAgentSystem:endJob(agent) end
    if DockingSystem:phaseOf(ship) then DockingSystem:release(ship) end
    agent.state, agent.waitUntil, agent.resume = State.Waiting, math.huge, false
    return agent
end

---A batch: the ore stays in the hold until it is done, then becomes iron at once; the captain's mining run
---ends in one and in the sale of its iron.
function IndustryShipTest:checkBatch()
    local ship = self.industry
    local refinery = ship and ship:get(Economy.OnboardRefinery)
    local laser = ship and ship:get(Economy.MiningLaser)
    self:check(refinery ~= nil and refinery:getLines() == ShipKinds.IndustryShip.refineLines and laser ~= nil
        and laser:getCount() == ShipKinds.IndustryShip.lasers, "the spawned industry ship has its refinery (%s lines) "
        .. "and lasers (%s)", tostring(refinery and refinery:getLines()), tostring(laser and laser:getCount()))
    if not refinery then return end
    hold(ship)
    local inventory = ship:get(Economy.Inventory)
    local ore, iron = Items.RawMaterials.IronOre.id, Items.RefinedMaterials.Iron.id
    InventoryManager:add(inventory, ore, 1000)
    local batch = OnboardRefining.start(ship, ore, 100)
    local lines = refinery:getLines()
    self:check(batch ~= nil and batch.outCount == 800 and math.abs(batch.doneAt - (100 + 3000 / lines)) < 1e-6,
        "1000 iron ore make 800 iron, done at %s", tostring(batch and batch.doneAt))
    self:check(OnboardRefining.start(ship, ore, 100) == nil, "one batch at a time")
    self:check(OnboardRefining.collect(ship, 100 + 3000 / lines - 1) == 0
        and InventoryManager:count(inventory, ore) == 1000 and InventoryManager:count(inventory, iron) == 0,
        "before it is done the hold keeps its ore")
    self.saved = SaveSchema.record(SaveSchema.of(Economy.OnboardRefinery), refinery, nil)
    local made = OnboardRefining.collect(ship, 100 + 3000 / lines)
    self:check(made == 800 and InventoryManager:count(inventory, ore) == 0 and InventoryManager:count(inventory, iron) == 800
        and refinery:getBatch() == nil, "when done the ore becomes 800 iron (%d made)", made)
    InventoryManager:remove(inventory, iron, 800)

    -- The captain's run: what it mined becomes a batch, and it goes to sell the iron.
    local agent = agentOf(ship)
    InventoryManager:add(inventory, ore, 500)
    local now = MarketplaceSystem:now()
    agent.job = { kind = "mining", stage = "mine", itemId = ore, quantity = 500, source = self.station.id,
        rockId = self.station.id, destination = self.station.id, sellPrice = 80, refine = OnboardRecipes.forOre(ore), claims = {} }
    agent.state = State.Mining
    EconomyAgentSystem:mine(ship, agent, now)
    local running = refinery:getBatch()
    self:check(running ~= nil and running.oreCount == 500 and agent.job and agent.job.stage == "sell"
        and agent.job.itemId == iron and agent.job.quantity == 400,
        "a mining run ends in a batch of %s ore and the sale of %s iron", tostring(running and running.oreCount),
        tostring(agent.job and agent.job.quantity))
    if agent.job then EconomyAgentSystem:endJob(agent) end
    refinery.batch = nil
    InventoryManager:remove(inventory, ore, InventoryManager:count(inventory, ore))
    self:checkJobEndsRun(ship, agent, now)
    hold(ship)
end

---A job that ends in the middle of its mining run (its owner's order, its buyer lost) ends the run and the
---ore feed too: the ship's controls are free, for the next run or a docking to claim.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param now number
function IndustryShipTest:checkJobEndsRun(ship, agent, now)
    local rock
    for entity in Registry:view(Economy.Yield) do
        local rb = entity:get(PhysicsComponents.RigidBody)
        if rb and rb:getRigidBody() and entity:get(Economy.Quantity) and entity:get(Economy.Item) then
            rock = entity
            break
        end
    end
    self:check(rock ~= nil, "the system has a rock to mine")
    if not rock then return end
    local item = rock:get(Economy.Item):getItem()
    agent.job = { kind = "mining", stage = "mine", itemId = item, quantity = 10, source = rock.id,
        rockId = rock.id, destination = self.station.id, sellPrice = 80, claims = {} }
    agent.state = State.Mining
    self:check(MiningSystem:begin(ship, rock, 10, 600, now) and ControlOwnerSystem:isClaimed(ship),
        "a mining run claims the ship's controls")
    OnboardRefining.openFeed(ship, Items.RawMaterials.IronOre.id, 1)
    EconomyAgentSystem:endJob(agent)
    self:check(MiningSystem:runOf(ship) == nil and not ControlOwnerSystem:isClaimed(ship),
        "a job that ends in the middle of its run ends the run and gives the controls back")
    self:check(ship:get(Economy.OnboardRefinery):getFeeding() == nil, "and closes the ore feed")
end

---A save record keeps the batch and its end time on the economy's clock, by item name.
function IndustryShipTest:checkSave()
    local rec = self.saved
    self:check(rec and rec.batch and rec.batch.ore == "RawMaterials.IronOre" and rec.batch.output == "RefinedMaterials.Iron",
        "the record names its items (%s, %s)", tostring(rec and rec.batch and rec.batch.ore),
        tostring(rec and rec.batch and rec.batch.output))
    if not rec then return end
    local copy = Economy.OnboardRefinery(1)
    local ctx = { missingContent = function() end, dropField = function() end }
    SaveSchema.apply(SaveSchema.of(Economy.OnboardRefinery), copy, rec, ctx)
    local b = copy:getBatch()
    self:check(copy:getLines() == ShipKinds.IndustryShip.refineLines and b and b.ore == Items.RawMaterials.IronOre.id
        and b.output == Items.RefinedMaterials.Iron.id and b.oreCount == 1000 and b.outCount == 800
        and b.doneAt == rec.batch.doneAt and copy:getFeeding() == nil,
        "loading it brings the batch back (%s ore, done at %s), not feeding", tostring(b and b.oreCount),
        tostring(b and b.doneAt))
end

---Puts a feeder beside the industry ship with `FED` iron ore and a job to hand it over.
function IndustryShipTest:sendFeeder(feeder, destination)
    local agent = hold(feeder)
    local ore = Items.RawMaterials.IronOre.id
    local inventory = feeder:get(Economy.Inventory)
    InventoryManager:remove(inventory, ore, InventoryManager:count(inventory, ore))
    InventoryManager:add(inventory, ore, FED)
    agent.job = { kind = "mining", stage = "sell", itemId = ore, quantity = FED, source = 0, destination = destination,
        sellPrice = 0, claims = {} }
    EconomyAgentSystem:startStage(feeder, agent, MarketplaceSystem:now())
    return agent
end

---The industry ship mines: the board lists it as a buyer of its ore, to miners only; feeders fly to it.
function IndustryShipTest:startFeeding()
    local ship = self.industry
    if not (ship and self.feeders[3]) then return false end
    local ore = Items.RawMaterials.IronOre.id
    OnboardRefining.openFeed(ship, ore, FEED_PRICE)
    JobBoardSystem:refresh()
    local listed, traded = false, false
    for _, bid in ipairs(JobBoardSystem:getBids(ore)) do
        if bid.feed and bid.station == ship then listed = bid.price == FEED_PRICE and bid.demand > 0 end
    end
    for _, offer in ipairs(JobBoardSystem:getTrades()) do
        if offer.destination == ship then traded = true end
    end
    local mined = false
    for _, offer in ipairs(JobBoardSystem:getMining()) do
        if offer.station == ship then mined = true end
    end
    self:check(listed and mined and not traded, "the board lists the industry ship as a buyer of iron ore at 50 "
        .. "(%s), on mining runs (%s), not on trades (%s)", tostring(listed), tostring(mined), tostring(traded))

    self.feedAgent = self:sendFeeder(self.feeders[1], ship.id)
    self:check(self.feedAgent.state == State.FlyingToHandOver, "a feeder flies to hand its ore over (state %s)",
        tostring(self.feedAgent.state))
    -- The owner's account moves with its faction's trade too: what the hand-over paid is in the totals.
    self.payeeBefore, self.fedPaidBefore = AccountManager:balanceOf(self.feeders[1]), OnboardRefining.totals.fedPaid
    self.ownersDiffer = AccountManager:accountOf(ship) ~= AccountManager:accountOf(self.feeders[1])

    -- One whose ship is gone ends its job at once and keeps its ore.
    local lost = self:sendFeeder(self.feeders[2], 987654321)
    self:check(lost.job == nil and lost.state ~= State.FlyingToHandOver
        and InventoryManager:count(self.feeders[2]:get(Economy.Inventory), ore) == FED,
        "a feeder whose ship is gone ends its job and keeps its ore")
    -- Its ore goes, so that, free again, it doesn't take the ship's feed bid before the feeder checked next.
    InventoryManager:remove(self.feeders[2]:get(Economy.Inventory), ore, FED)
    return true
end

---The feeder handed its ore over and was paid; one sent after the ship stopped taking ore gives up.
function IndustryShipTest:checkHandOver()
    local ship = self.industry
    local ore = Items.RawMaterials.IronOre.id
    local held = InventoryManager:count(ship:get(Economy.Inventory), ore)
    local left = InventoryManager:count(self.feeders[1]:get(Economy.Inventory), ore)
    local paid = AccountManager:balanceOf(self.feeders[1]) - self.payeeBefore
    local spent = OnboardRefining.totals.fedPaid - self.fedPaidBefore
    local price = FED * FEED_PRICE
    self:check(self.ownersDiffer and held == FED and left == 0 and paid == price and spent == price
        and self.feedAgent.job == nil, "the feeder handed over %d ore (ship holds %d, feeder %d) for %d (owner paid %d)",
        FED, held, left, paid, spent)

    -- The ship stops taking ore (its run ended, it left): a feeder on its way ends its job, keeping its ore.
    local late = self:sendFeeder(self.feeders[3], ship.id)
    OnboardRefining.closeFeed(ship)
    JobBoardSystem:refresh()
    local listed = false
    for _, bid in ipairs(JobBoardSystem:getBids(ore)) do
        if bid.feed and bid.station == ship then listed = true end
    end
    EconomyAgentSystem:flyToHandOver(self.feeders[3], late)
    self:check(not listed and late.job == nil and InventoryManager:count(self.feeders[3]:get(Economy.Inventory), ore) == FED,
        "when the ship stops taking ore its bid leaves the board and a feeder on its way keeps its ore")
end

local function body(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

---The rock of a field nearest the industry ship (an entity, not a ring's or belt's rock).
function IndustryShipTest:nearestRock()
    local from = body(self.industry):getPos()
    local best, bestD = nil, math.huge
    for rock in Registry:iterEntities(Economy.Yield) do
        local rb = not rock:get(FieldRock) and body(rock)
        if rb then
            local p = rb:getPos()
            local d = (p.x - from.x) ^ 2 + (p.y - from.y) ^ 2 + (p.z - from.z) ^ 2
            if d < bestD then best, bestD = rock, d end
        end
    end
    return best
end

---Holds the camera (the player's ship, hidden) `distance` from `focus` along `dir`, looking at it.
function IndustryShipTest:look(focus, dir, distance)
    local l = math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
    self.heldPos = Position(focus.x + dir.x / l * distance, focus.y + dir.y / l * distance, focus.z + dir.z / l * distance)
    self.heldRot = Quat.FromLookUp(Vec3f(-dir.x / l, -dir.y / l, -dir.z / l), Vec3f(0, 1, 0))
    self.playerShip:get(Rendering.Render):setVisible(false)
end

---Puts the industry ship at a rock beside the camera, mining it, and sends a miner to hand it ore.
function IndustryShipTest:stageShots()
    local rock = self:nearestRock()
    if not rock then return false end
    self.rock = rock
    for _, ship in ipairs({ self.industry, self.feeders[1] }) do
        if ship:get(Presence.Dormant) then DormantShipSystem:wake(ship) end
        hold(ship)
    end
    local km = ScaleConfig:toGameUnits(1000, "starSystem")
    local c, r = body(rock):getPos(), body(rock):getBoundingRadius()
    body(self.industry):setPos(Position(c.x + r + 3 * km, c.y, c.z))
    body(self.feeders[1]):setPos(Position(c.x + r + 6 * km, c.y + 0.5 * km, c.z + 2 * km))
    self:look(c, Vec3f(1.2, 0.5, 1.6), r + 7 * km)
    local now = MarketplaceSystem:now()
    self:check(MiningSystem:begin(self.industry, rock, 5000, 600, now) == true, "the industry ship starts mining")
    OnboardRefining.openFeed(self.industry, Items.RawMaterials.IronOre.id, FEED_PRICE)
    self.feedAgent = self:sendFeeder(self.feeders[1], self.industry.id)
    self.shotFrame = 0
    return true
end

---The shots: the industry ship on its circle round the rock, then the miner beside it.
function IndustryShipTest:shotsTick()
    self.shotFrame = self.shotFrame + 1
    if self.shotFrame == 880 then
        -- On its circle by now: framed with the rock.
        local a, b = body(self.industry):getPos(), body(self.rock):getPos()
        local mid = Position((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
        local d = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
        self:look(mid, Vec3f(1.2, 0.6, 1.6), d * 1.4 + body(self.rock):getBoundingRadius() * 2)
    elseif self.shotFrame == 900 then
        self.shot = SHOTS .. "/industry-mining.png"
    elseif self.shotFrame > 900 and self.feedAgent.state ~= State.FlyingToHandOver and not self.handShot then
        self.handShot = true
        local p = body(self.industry):getPos()
        self:look(p, Vec3f(1, 0.6, 1.4), body(self.industry):getBoundingRadius() * 4)
        self.shotAt = self.shotFrame + 30
    elseif self.shotAt and self.shotFrame == self.shotAt then
        self.shot = SHOTS .. "/industry-handover.png"
    elseif self.shotFrame > 2400 or (self.shotAt and self.shotFrame > self.shotAt + 5) then
        self.shotFrame = nil
        self:finish()
    end
end

function IndustryShipTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("IndustryShipTest: saved %s", path)
end

function IndustryShipTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.heldPos and self.playerShip then
        local rb = body(self.playerShip)
        rb:setPos(self.heldPos)
        rb:setRot(self.heldRot)
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
end

function IndustryShipTest:finish()
    if SHOTS and not self.shotFrame and not self.shotsTaken then
        self.shotsTaken = true
        if self:stageShots() then return end
    end
    Log.Info("IndustryShipTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function IndustryShipTest:onPostSim(data)
    Game.onPostSim(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    if self.frames == 1 then
        self:checkRecipes()
        self:checkPlanner()
    elseif self.frames == 2 then
        self:spawnShips()
    elseif self.frames == EQUIP_FRAME then
        self:checkBatch()
        self:checkSave()
        if not self:startFeeding() then return self:finish() end
        self.feedFrame = self.frames
    elseif self.shotFrame then
        self:shotsTick()
    elseif self.feedFrame and not self.handedOver then
        if self.feedAgent.state ~= State.FlyingToHandOver or self.frames - self.feedFrame > HANDOVER_FRAMES then
            self.handedOver = true
            self:checkHandOver()
            self:finish()
        end
    end
end

return IndustryShipTest
