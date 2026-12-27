-- Captains mine the rocks of the belts and rings, by the same rules as those of the ore fields, in a running
-- game with its economy. Its captains know no rock at the start, and have looked over the ore fields already:
--   1. nobody has found a belt or ring rock, so the job board lists none; a captain flies to one it knows
--      nothing of, pulses there, and what it hears goes on the board;
--   2. far from the player: the rock is an entity while the captain works it, and only then; it is scanned
--      before the laser fires; what the hold gained is gone from the field's data; the ore is sold;
--   3. near the player: the ship is flown and its laser cuts the same rock the player sees;
--   4. the player leaves in the middle of the run: it goes on with the same rock and what was taken stays taken;
--   5. what it costs is bounded: the rocks a captain weighs, the entities held, the rocks a pulse looks at;
--   6. every circle round the largest rock is within the close scan's reach; a rock two sides know is on the
--      board by the better record; with discovery off the player's captains know what they heard; and the search
--      places can be made over several frames, a field at a time.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Economy/BeltMinerTest
--   LTHEORY_BELT_SHOTS=<folder>  writes a picture of the flown run there
-- Design: doc/script/economy.md (Finding rocks)
local Registry = require('Core.ECS.Registry')
local JobPlanner = require('Shared.Economy.JobPlanner')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local Economy = require('Modules.Economy.Components')
local JobBoardSystem = require('Modules.Economy.Systems.JobBoardSystem')
local JobSnapshot = require('Modules.Economy.Managers.JobSnapshot')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local Prospecting = require('Modules.Economy.Managers.Prospecting')
local RockKnowledge = require('Modules.Economy.Managers.RockKnowledge')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local DormantShips = require('Modules.Presence').DormantShips
local MiningSystem = require('Modules.Economy.Systems.MiningSystem')
local Knowledge = require('Modules.Discovery.Managers.Knowledge')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local EconomyGame = require('States.App.Tests.Testbeds.EconomyGame')

---@class BeltMinerTest: EconomyGameTestbed
local BeltMinerTest = Subclass("BeltMinerTest", EconomyGame)

local State = Enums.EconomyAgentState
local SHOTS = os.getenv('LTHEORY_BELT_SHOTS')
-- Simulated seconds each step may take.
local STEP_S = 3600
-- How far off the rock's surface the player waits near by, and how far away far is (metres).
local NEAR_M, FAR_M = 4000, 3e6

function BeltMinerTest:onInit()
    EconomyGame.onInit(self)
    self.fixedSimStepS = 0.05
    self.simStepsPerFrame = 20
    if SHOTS then self.captureMode = true end
    self.cost = { snapshots = 0, captains = 0, known = 0, offers = 0, places = 0, mostKnown = 0, mostOffers = 0, pulses = 0, looked = 0,
        held = 0, workers = 0 }
    self:countCosts()
end

function BeltMinerTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function BeltMinerTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BeltMinerTest: FAILED: " .. what, ...)
    end
    return ok
end

function BeltMinerTest:finish()
    if self.done then return end
    self.done = true
    local c = self.cost
    local n = math.max(1, c.snapshots)
    Log.Info("BeltMinerTest: a snapshot has %.1f captains, %.1f known rocks, %.1f places to look, %.1f offers; "
        .. "%d pulses looked at %.0f of a field's rocks each; at most %d rocks held, by %d ships", c.captains / n,
        c.known / n, c.places / n, c.offers / n, c.pulses, c.looked / math.max(1, c.pulses), c.held, c.workers)
    Log.Info("BeltMinerTest: at most %d rocks known to a side, %d offers in a snapshot", c.mostKnown, c.mostOffers)
    Log.Info("BeltMinerTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Counts what the captains weigh (`JobSnapshot.build`) and what their pulses look at.
function BeltMinerTest:countCosts()
    local L, c = JobPlanner.Layout, self.cost
    local build, within = JobSnapshot.build, AsteroidFieldSystem.eachWithin
    ---@diagnostic disable-next-line: duplicate-set-field
    JobSnapshot.build = function(...)
        local s = build(...)
        c.snapshots = c.snapshots + 1
        c.captains = c.captains + #s.agents / L.Agent.Stride
        c.known, c.offers = c.known + #s.known / L.Known.Stride, c.offers + #s.mining / L.Mining.Stride
        c.places = c.places + #s.search / L.Search.Stride
        c.mostOffers = math.max(c.mostOffers, #s.mining / L.Mining.Stride)
        local byKnower = {}
        for base = 1, #s.known, L.Known.Stride do
            local knower = s.known[base + L.Known.Knower]
            byKnower[knower] = (byKnower[knower] or 0) + 1
            c.mostKnown = math.max(c.mostKnown, byKnower[knower])
        end
        return s
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    AsteroidFieldSystem.eachWithin = function(...)
        local looked = within(...)
        if looked > 0 then c.pulses, c.looked = c.pulses + 1, c.looked + looked end
        return looked
    end
end

---@param entity Entity|nil
---@return RigidBody|nil
local function body(entity)
    local rbCmp = entity and entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody()
end

---The captains at work on a belt's or ring's rock: ship, agent.
---@return table[]
function BeltMinerTest:workers()
    local list = {}
    for commander, agent in Registry:iterEntities(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and agent.job and agent.job.site then
            list[#list + 1] = { ship = ship, agent = agent }
        end
    end
    table.sort(list, function(a, b) return a.ship.id < b.ship.id end)
    return list
end

---How many belt and ring rocks are entities far from the player.
---@return integer
function BeltMinerTest:farRocks()
    local at, n = body(self.playerShip):getPos(), 0
    for rock in Registry:view(CelestialComponents.FieldRock) do
        local rb = body(rock)
        if rb and rb:getPos():distance(at) > ScaleConfig:toGameUnits(1e5, "starSystem") then n = n + 1 end
    end
    return n
end

---Puts the player's ship `gapM` off the rock's surface, still, its nose at the rock's centre.
---@param site RockSite
---@param gapM number
function BeltMinerTest:putPlayer(site, gapM)
    local c = AsteroidFieldSystem.rockPosition(site.field, site.index)
    local d = AsteroidFieldSystem.rockOf(site.field, site.index).scale + ScaleConfig:toGameUnits(gapM, "starSystem")
    local rb = body(self.playerShip)
    rb:setPos(Position(c.x + d * 0.8, c.y + d * 0.6, c.z))
    rb:setRot(Quat.FromLookUp(Vec3f(-0.8, -0.6, 0), Vec3f(0, 1, 0)))
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function BeltMinerTest:go(step)
    Log.Info("BeltMinerTest: step '%s' at %.0f s", step, MarketplaceSystem:now())
    self.step, self.stepAt = step, MarketplaceSystem:now()
end

---The belt or ring rock with ore that is the largest.
---@return Entity field, integer index, number radius Game units
local function largestRock()
    local field, index, most = nil, 0, 0
    for candidate in Registry:view(CelestialComponents.AsteroidBeltData) do
        for i, a in ipairs(candidate:get(CelestialComponents.AsteroidBeltData):getAsteroidData()) do
            if a.ore and not a.cleared and a.scale > most then field, index, most = candidate, i, a.scale end
        end
    end
    return field, index, most
end

---From every circle a run may fly round the largest rock, the close scan reaches its surface.
function BeltMinerTest:checkCircles()
    local field, index, radius = largestRock()
    local ship
    for candidate in Registry:view(Economy.MiningLaser) do
        if candidate.id ~= self.playerShip.id and body(candidate) and not candidate:get(Economy.Mining) then
            ship = ship or candidate
        end
    end
    local rock = AsteroidFieldSystem:hold(field, index, ship)
    local reach, furthest = Config.game.mining.prospect.scan.rangeM, 0
    for _ = 1, 100 do
        if MiningSystem:begin(ship, rock, 1, 600, MarketplaceSystem:now()) then
            local gap = ship:get(Economy.Mining).radius - body(rock):getBoundingRadius() - body(ship):getBoundingRadius()
            furthest = math.max(furthest, ScaleConfig:toRealMeters(gap, "starSystem"))
        end
        MiningSystem:finish(ship)
    end
    AsteroidFieldSystem:release(field, index, ship)
    self:check(furthest > 0 and furthest < reach,
        "the close scan reaches the largest rock from every circle (%.0f m of %d, a rock of %.0f m)", furthest, reach,
        ScaleConfig:toRealMeters(radius, "starSystem"))
end

---A rock that several sides know is listed by what tells most of it, whoever is asked first.
function BeltMinerTest:checkBestRecord()
    local field, index = largestRock()
    local key = RockKnowledge.fieldRockKey(field, index)
    local ore, right = AsteroidFieldSystem.rockOf(field, index).ore, 0
    local at, Level = MarketplaceSystem:now(), RockKnowledge.Level
    local function record(level, when, units)
        return { level = level, itemId = ore, bars = 3, units = units, radiusM = 100, at = when }
    end
    -- Each order of the sides' numbers, as their tables' order goes by them.
    for shift = 0, 11 do
        RockKnowledge:clear()
        local tells = { record(Level.Signal, at, nil), record(Level.Scanned, at - 100, 1), record(Level.Scanned, at, 7) }
        for i, reading in ipairs(tells) do RockKnowledge:learn(900 + (i * 5 + shift * 7) % 12, key, reading) end
        for _, found in ipairs(Prospecting.foundInBands()) do
            if found.units == 7 then right = right + 1 end
        end
    end
    RockKnowledge:clear()
    self:check(right == 12, "a rock is on the board by its latest scan (%d of 12)", right)
end

---With discovery off the player's captains know what the rocks they heard hold.
function BeltMinerTest:checkDiscoveryOff()
    local field, index = largestRock()
    local key, a = RockKnowledge.fieldRockKey(field, index), AsteroidFieldSystem.rockOf(field, index)
    local mode = Knowledge.mode
    Knowledge.mode = "everything"
    RockKnowledge:learn(RockKnowledge.Player, key,
        { level = RockKnowledge.Level.Signal, itemId = 0, bars = 1, radiusM = 100, at = MarketplaceSystem:now() })
    local known = not Knowledge:enabled() and Prospecting.knownTo(RockKnowledge.Player)[key]
    self:check(known and known.level == RockKnowledge.Level.Scanned and known.itemId == a.ore and known.units > 0,
        "with discovery off the player's captains know what a rock they heard holds")
    Knowledge.mode = mode
    RockKnowledge:clear()
end

---The places to look from are made a field at a time: a task out of its frame's budget waits before each.
function BeltMinerTest:checkSpread()
    local fields = 0
    for _ in Registry:view(CelestialComponents.AsteroidBeltData) do fields = fields + 1 end
    local deadline, yields = FrameScheduler.deadline, 0
    FrameScheduler.deadline = 0
    local task = coroutine.create(function() return Prospecting.searchPlaces({ [0] = RockKnowledge.Independents }) end)
    local ok, places = coroutine.resume(task)
    while ok and coroutine.status(task) ~= "dead" do
        yields = yields + 1
        ok, places = coroutine.resume(task)
    end
    FrameScheduler.deadline = deadline
    self:check(ok and #places[0] > 0 and yields >= fields,
        "the search places take a turn a belt or ring (%d, %d of them)", yields, fields)
end

---The captains start with nothing known, the ore fields looked over.
function BeltMinerTest:begin()
    self:checkCircles()
    self:checkBestRecord()
    self:checkDiscoveryOff()
    self:checkSpread()
    local knowers = { [RockKnowledge.Independents] = true }
    for _, faction in ipairs(SpawnerSystem:getFactions()) do knowers[faction.entity.id] = true end
    RockKnowledge:clear()
    for knower in pairs(knowers) do
        RockKnowledge.started[knower] = true
        for index = 1, #SpawnerSystem.fields do
            for quarter = 0, 3 do Prospecting.markSearched(knower, -(index * 4 + quarter)) end
        end
    end
    JobBoardSystem:refresh()
    local listed = 0
    for _, offer in ipairs(JobBoardSystem:getMining()) do
        if offer.rock.id < 0 then listed = listed + 1 end
    end
    self:check(listed == 0, "a rock no faction has found is not on the board (%d)", listed)
    -- Far from every rock the captains may go to.
    self.farAt = Position(0, ScaleConfig:toGameUnits(1e9, "starSystem"), 0)
end

---Keeps the camera on the player's ship, or on the ship it watches: ships are data or flown by how far
---the camera is, which is where the player is, as in play.
function BeltMinerTest:look()
    local target = self.watched and Registry:hasEntity(self.watched) and self.watched or self.playerShip
    if self.directorTarget == target then return end
    self.directorTarget = target
    self:setOrbitFocus(target, self:orbitDistances(body(target):getBoundingRadius() * 3))
end

---Keeps the player where the step has them.
function BeltMinerTest:park()
    self:look()
    if self.near then return self:putPlayer(self.near, NEAR_M) end
    local rb = body(self.playerShip)
    rb:setPos(self.farAt)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---@param worker table
---@return string key
local function keyOf(worker)
    return RockKnowledge.fieldRockKey(worker.agent.job.site.field, worker.agent.job.site.index)
end

---Checks that hold at all times; what a pulse and a run do to the rocks.
function BeltMinerTest:watch()
    local workers, c = self:workers(), self.cost
    local held = {}
    for _, w in ipairs(workers) do
        local site, mining = w.agent.job.site, w.ship:get(Economy.Mining)
        held[RockKnowledge.fieldRockKey(site.field, site.index)] = true
        if w.agent.state == State.FlyingToSearch then self.searched = true end
        if mining and mining.taken > 0 and RockKnowledge:levelOf(Prospecting.knowerOf(w.ship), keyOf(w))
            < RockKnowledge.Level.Scanned then
            self.blind = true
        end
    end
    local n = 0
    for _ in pairs(held) do n = n + 1 end
    c.held, c.workers = math.max(c.held, n), math.max(c.workers, #workers)
    return workers
end

---@param data EventData
function BeltMinerTest:onPreSim(data)
    EconomyGame.onPreSim(self, data)
    if self.done or not self.playerShip or self.directorFrames < 60 then return end
    if not self.step then
        self:begin()
        return self:go("far")
    end
    self:park()
    local now = MarketplaceSystem:now()
    if now - self.stepAt > STEP_S then
        self:check(false, "step '%s' in time", self.step)
        return self:finish()
    end
    local workers = self:watch()
    self["step_" .. self.step](self, workers, now)
end

---Whether no other ship is at work on a captain's rock.
---@param worker table
---@param workers table[]
---@return boolean
function BeltMinerTest:alone(worker, workers)
    for _, w in ipairs(workers) do
        if w.ship.id ~= worker.ship.id and keyOf(w) == keyOf(worker) then return false end
    end
    return true
end

---A captain finds a rock and mines it with the player far away.
function BeltMinerTest:step_far(workers)
    if not self.run then
        for _, w in ipairs(workers) do
            local mining = w.ship:get(Economy.Mining)
            if mining and not mining.scan and mining.taken == 0 and self:alone(w, workers) then
                local rock = Registry:alive(w.agent.job.source)
                self.run = { ship = w.ship, agent = w.agent, site = w.agent.job.site, key = keyOf(w), rock = rock,
                    mining = mining, before = rock:get(Economy.Quantity):getQuantity(), at = MarketplaceSystem:now() }
                if self.begun then return end
                self.begun = true
                self:check(self.searched, "the captains looked for rocks in the belts and rings")
                self:check(DormantShips:isDormant(w.ship), "far from the player the ship is data")
                local listed = false
                for _, offer in ipairs(JobBoardSystem:getMining()) do
                    if offer.rock.id == w.agent.job.rockId then listed = true end
                end
                self:check(listed, "the rock it found is on the board")
                self:check(self:farRocks() <= #workers, "far rocks are entities for the ships at them alone (%d, %d ships)",
                    self:farRocks(), #workers)
                break
            end
        end
        return
    end
    local run = self.run
    -- Another ship took from it too: what is left says nothing of this run. The next one tells.
    for _, w in ipairs(workers) do
        if w.ship.id ~= run.ship.id and keyOf(w) == run.key and w.agent.job.stage == "mine" then
            self.run = nil
            return
        end
    end
    if not run.mining.done or run.agent.job and run.agent.job.site then return end
    if not run.goneAt then
        run.goneAt = MarketplaceSystem:now() + 3
        self:check(run.mining.taken > 0, "it took ore (%d units in %.0f s)", run.mining.taken, run.goneAt - run.at)
        return
    end
    if MarketplaceSystem:now() < run.goneAt then return end
    local a = AsteroidFieldSystem.rockOf(run.site.field, run.site.index)
    local left = AsteroidFieldSystem.leftOf(a, MarketplaceSystem:now())
    local grown = run.site.regrow * (MarketplaceSystem:now() - run.at) + 1
    if not run.left then
        run.left = left
        self:check(not Registry:hasEntity(run.rock), "the rock is data again once the ship has left it")
        self:check(left >= run.before - run.mining.taken and left <= run.before - run.mining.taken + grown,
            "what the ship took is gone from the field (%d, held %d, took %d)", left, run.before, run.mining.taken)
    end
    if (run.agent.earnedBy.mining or 0) > 0 then
        self:check(true, "it sold the ore")
        self:check(not self.blind, "no laser fires on a rock that hasn't been scanned")
        self.run = nil
        self:go("near")
    end
end

---The player waits at the rock a captain flies to, and watches it cut.
function BeltMinerTest:step_near(workers)
    if not self.near then
        for _, w in ipairs(workers) do
            if w.agent.state == State.FlyingToMine then
                self.near = w.agent.job.site
                self.run = { ship = w.ship, agent = w.agent, site = self.near, key = keyOf(w), rock = Registry:alive(w.agent.job.source) }
                Log.Info("BeltMinerTest: near: waits for %s at %s, %.0f s", tostring(w.ship), self.run.key, MarketplaceSystem:now())
                return
            end
        end
        return
    end
    local run = self.run
    if not run.agent.job or run.agent.job.site ~= self.near then
        -- It thought better of it (another ore than the signal told): the next one that comes.
        Log.Info("BeltMinerTest: near: %s let go of %s: %s, %.0f s", tostring(run.ship), run.key, tostring(run.last),
            MarketplaceSystem:now())
        self.near, self.run, self.watched = nil, nil, nil
        self.simStepsPerFrame = 20
        return
    end
    local mining = run.ship:get(Economy.Mining)
    run.last = string.format("%s, dormant %s, %s", tostring(run.agent.state), tostring(DormantShips:isDormant(run.ship)),
        mining and string.format("scan %s, lasing %s, took %d", tostring(mining.scan ~= nil), tostring(mining.lasing), mining.taken)
        or "no run")
    if not mining then return end
    if mining.lasing and mining.taken > 0 and not run.seen then
        run.seen = MarketplaceSystem:now()
        run.taken = mining.taken
        self:check(not DormantShips:isDormant(run.ship), "near the player the ship is flown")
        self:check(AsteroidFieldSystem:rockEntity(run.site.field, run.site.index).id == run.rock.id,
            "it cuts the rock the player sees")
        self.simStepsPerFrame = 1
        self.watched = run.ship
    end
    if SHOTS and run.seen and not run.shown and mining.lasing and MarketplaceSystem:now() - run.seen > 2 then
        run.shown = true
        self.shot = SHOTS .. "/belt-miner.png"
    end
    if run.seen and MarketplaceSystem:now() - run.seen > 5 then
        self.simStepsPerFrame = 20
        run.taken = mining.taken
        self.near, self.watched = nil, nil
        self:go("leave")
    end
end

---The player is gone: the run goes on.
function BeltMinerTest:step_leave()
    local run = self.run
    local mining = run.ship:get(Economy.Mining)
    if mining and mining.taken > run.taken + 5 and DormantShips:isDormant(run.ship) and not run.on then
        run.on = true
        self:check(mining.rock == run.rock.id and Registry:hasEntity(run.rock), "the run goes on at the same rock")
    end
    if mining and not mining.done then return end
    self:check(run.on, "the ship mines on as data once the player has left")
    local c = self.cost
    local most = Config.game.mining.prospect.factionRocks
    self:check(c.mostKnown <= most, "a captain weighs at most %d rocks (%d)", most, c.mostKnown)
    self:check(c.held <= c.workers, "no more rocks are held than ships work them (%d, %d)", c.held, c.workers)
    self:finish()
end

return BeltMinerTest
