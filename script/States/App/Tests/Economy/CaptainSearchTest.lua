-- Captains find their ore as the player does (`Prospecting`):
--   - the planner sends a captain to rocks its side knows alone; one known by its signal counts for less than
--     a scanned one, and one known for another ore not at all; with nothing known it goes looking, and it
--     doesn't while good rocks are known near by; one assigned to a project looks for the ore it wants;
--   - in the Mining testbed, miners that know no rock fly over the ore field and pulse, fly to a rock they
--     heard, read it from near by before their laser fires, mine it and sell the ore;
--   - the laser never fires on a rock the miners haven't scanned;
--   - a captain whose rock was found to hold another ore on its way there leaves it alone.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Economy/CaptainSearchTest
-- Design: doc/script/economy.md (Finding rocks)
local Registry = require('Core.ECS.Registry')
local Items = require('Shared.Registries.Items')
local JobPlanner = require('Shared.Economy.JobPlanner')
local Economy = require('Modules.Economy.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local JobBoardSystem = require('Modules.Economy.Systems.JobBoardSystem')
local JobSnapshot = require('Modules.Economy.Managers.JobSnapshot')
local Nav = require('Modules.Navigation')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local Prospecting = require('Modules.Economy.Managers.Prospecting')
local RockKnowledge = require('Modules.Economy.Managers.RockKnowledge')
local MiningTestbed = require('States.App.Tests.Testbeds.Mining')

---@class CaptainSearchTest: MiningTestbed
local CaptainSearchTest = Subclass("CaptainSearchTest", MiningTestbed)

local L, Kind, Flag = JobPlanner.Layout, JobPlanner.Kind, JobPlanner.Flag
local State = Enums.EconomyAgentState
-- Simulated seconds within which a miner that knows nothing has sold ore.
local WITHIN_S = 1800

function CaptainSearchTest:onInit()
    MiningTestbed.onInit(self)
    self.fixedSimStepS = 0.05
    self.simStepsPerFrame = 20
    self:checkPlanner()
end

function CaptainSearchTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("CaptainSearchTest: FAILED: " .. what, ...)
    end
    return ok
end

function CaptainSearchTest:finish()
    Log.Info("CaptainSearchTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function push(flat, layout, fields)
    local base = #flat
    for name, offset in pairs(layout) do
        if name ~= "Stride" then flat[base + offset + 1] = fields[name] or 0 end
    end
end

-- Snapshot ids: two rocks, a search place, the station that buys the ore, two knowers.
local NEAR, FAR, PLACE, BUYER, US, THEM = 201, 202, -4, 203, 11, 12
local PROJECT = 77

---The job a miner of `US` takes with what `known` tells ({ knower, rock, item, units, scanned }) and,
---with `search`, a place to look from, for the ships of the project of that number (0: of none).
---@param known table[]
---@param search integer|nil
---@param project integer|nil The project the miner is assigned to
---@return { kind: integer, source: integer }
local function plan(known, search, project)
    local ore = Items.RawMaterials.IronOre.id
    local s = { params = { now = 0, dockOverheadS = 40, minProfit = 30, bigShipM = 100, miningRunS = 180,
        maxMinersPerAsteroid = 2, sureOre = 0.75, searchShare = 0.5, scanS = 3 },
        stations = {}, rocks = {}, bids = {}, mining = {}, itemMasses = {}, known = {}, search = {}, agents = {} }
    push(s.stations, L.Station, { Id = BUYER, X = 3000, Safe = 1, Arrival = 1, Radius = 1, Ports = 4 })
    for id, x in pairs({ [NEAR] = 0, [FAR] = -40000, [PLACE] = 0 }) do
        push(s.rocks, L.Rock, { Id = id, X = x, Safe = 1, Arrival = 1, Radius = 1 })
    end
    push(s.bids, L.Bid, { Station = BUYER, Item = ore, Price = 30, Demand = 400 })
    for _, rock in ipairs({ NEAR, FAR }) do
        push(s.mining, L.Mining, { Rock = rock, Station = BUYER, Item = ore, Sell = 30, Demand = 400 })
    end
    push(s.itemMasses, L.ItemMass, { Item = ore, Mass = 6 })
    for _, k in ipairs(known) do
        push(s.known, L.Known, { Knower = k[1], Rock = k[2], Item = k[3] or ore, Left = k[4] or 400,
            Scanned = k[5] and 1 or 0 })
    end
    if search then push(s.search, L.Search, { Knower = US, Place = PLACE, Item = ore, Project = search }) end
    push(s.agents, L.Agent, { Id = 1, Y = 50, MaxSpeed = 100, Drag = 0.1, FreeMass = 480, Balance = 1e6,
        Flags = Flag.Hold + Flag.Laser, Caution = 0.5, Size = 15, Hold = 480, MineRate = 0.3, Faction = US,
        Knower = US, Project = project })
    local r, R = JobPlanner.planAll(s), L.Result
    return { kind = r[R.Kind + 1], source = r[R.Source + 1] }
end

function CaptainSearchTest:checkPlanner()
    local job = plan({ { US, NEAR, nil, 400, true } }, 0)
    self:check(job.kind == Kind.Mining and job.source == NEAR, "a scanned rock near by is mined, not searched past (%d)",
        job.kind)
    job = plan({ { THEM, NEAR, nil, 400, true }, { US, FAR, nil, 400, true } })
    self:check(job.kind == Kind.Mining and job.source == FAR, "a rock only another faction knows is not mined (%s)",
        tostring(job.source))
    job = plan({ { THEM, NEAR, nil, 400, true } })
    self:check(job.kind ~= Kind.Mining, "with no rock known there is none to mine")
    job = plan({}, 0)
    self:check(job.kind == Kind.Search and job.source == PLACE, "with none known it goes looking (%d)", job.kind)
    job = plan({ { US, FAR, nil, 400, true } }, 0)
    self:check(job.kind == Kind.Search, "nor does it fly to a far one before it has looked near by (%d)", job.kind)
    job = plan({ { US, NEAR, nil, 60, false } }, 0)
    self:check(job.kind == Kind.Mining and job.source == NEAR, "a rock heard near by is worth flying to (%d)", job.kind)
    job = plan({ { US, NEAR, Items.RawMaterials.SilicateOre.id, 400, true } })
    self:check(job.kind ~= Kind.Mining, "a rock known for another ore isn't mined for this one")
    job = plan({ { US, NEAR, nil, 0, true } })
    self:check(job.kind ~= Kind.Mining, "nor one known to be empty")
    job = plan({}, PROJECT, PROJECT)
    self:check(job.kind == Kind.Search, "a miner on a mining project that knows no rock goes looking (%d)", job.kind)
    job = plan({}, 0, PROJECT)
    self:check(job.kind ~= Kind.Search, "but not for an ore its project doesn't want (%d)", job.kind)
    job = plan({}, PROJECT)
    self:check(job.kind ~= Kind.Search, "and one of no project leaves the project's search to its ships (%d)", job.kind)
end

---The snapshot offers a mining project's ships its ore's search places, as well as everyone else.
function CaptainSearchTest:checkProjectSnapshot()
    self:knowNothing()
    local contract = { fee = 5, project = { id = PROJECT }, data = { ownerId = 0, takers = "Own" } }
    local offers = { { station = self.refinery, itemId = Items.RawMaterials.IronOre.id, sellPrice = 30, demand = 400,
        contract = contract } }
    local board = setmetatable({ getMining = function() return offers end,
        getOreBuyers = function() return { [Items.RawMaterials.IronOre.id] = offers } end }, { __index = JobBoardSystem })
    local ships = {}
    for _, ship in ipairs(self.miners) do
        ships[#ships + 1] = { ship = ship, agent = PeopleManager:commandOf(ship, Economy.EconomyAgent) }
    end
    local search = JobSnapshot.build(ships, board, {}, { now = MarketplaceSystem:now() }).search
    local own, any = 0, 0
    for base = 0, #search - 1, L.Search.Stride do
        local project = search[base + (L.Search.Project or 0) + 1]
        if project == PROJECT then own = own + 1 elseif project == 0 then any = any + 1 end
    end
    self:check(own == 4 and any == 4, "a mining project's ships are offered its field's four search places (%d, %d)", own, any)
end

---A captain on its way to a rock for one ore, when its side has read another in it, thinks again there.
function CaptainSearchTest:checkOtherOre()
    self:knowNothing()
    local ship = self.miners[1]
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    EconomyAgentSystem:endJob(agent)
    local rock
    for entity in Registry:view(Economy.Yield) do rock = rock or (Prospecting.reading(entity) and entity) end
    local reading = Prospecting.reading(rock)
    RockKnowledge:learn(self.knower, RockKnowledge.keyOf(rock), reading)
    agent.job = { kind = "mining", stage = "mine", itemId = Items.RawMaterials.SilicateOre.id, quantity = 10,
        source = rock.id, destination = self.refinery.id, sellPrice = 30, claims = {} }
    agent.order = Nav.order(ship, Nav.Orders.MoveTo { target = rock })
    -- As it arrives.
    local status = Nav.status
    Nav.status = function(order) return order == agent.order and Enums.NavOrderStatus.Done or status(order) end
    EconomyAgentSystem:flyToMine(ship, agent, MarketplaceSystem:now())
    Nav.status = status
    self:check(ship:get(Economy.Mining) == nil and agent.job == nil,
        "a captain leaves a rock alone that was read as another ore on its way there")
    EconomyAgentSystem:endJob(agent)
end

---Nothing of what living here has taught the miners, nor of what they found.
function CaptainSearchTest:knowNothing()
    RockKnowledge:clear()
    RockKnowledge.started[self.knower] = true
end

---What the miners do, noted each step.
function CaptainSearchTest:watch()
    local seen = self.seen
    for _, ship in ipairs(self.miners) do
        local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
        local mining = ship:get(Economy.Mining)
        -- A captain takes up its work a moment after it is spawned.
        local state = agent and agent.state
        if state == State.FlyingToSearch then seen.flying = true end
        if state == State.Searching then seen.listening = true end
        if mining and mining.scan then seen.scanning = true end
        if mining and (mining.lasing or mining.taken > 0) then
            seen.mined = math.max(seen.mined or 0, mining.taken)
            local rock = Registry:alive(mining.rock)
            if rock and RockKnowledge:levelOf(self.knower, RockKnowledge.keyOf(rock)) < RockKnowledge.Level.Scanned then
                seen.blind = true
            end
        end
        if agent and (agent.earnedBy.mining or 0) > 0 then seen.sold = true end
    end
end

---@param data EventData
function CaptainSearchTest:onPreSim(data)
    MiningTestbed.onPreSim(self, data)
    if self.done then return end
    if not self.seen then
        self.seen = {}
        self.knower = Prospecting.knowerOf(self.miners[1])
        self:knowNothing()
        self.from = MarketplaceSystem:now()
    end
    self:watch()
    local seen, seconds = self.seen, MarketplaceSystem:now() - self.from
    if not seen.sold and seconds < WITHIN_S then return end
    self:check(seen.flying and seen.listening, "a miner that knows no rock flies out and pulses")
    self:check(seen.scanning, "it reads a rock it heard before it mines it")
    self:check((seen.mined or 0) > 0, "it mines it (%d units)", seen.mined or 0)
    self:check(seen.sold, "and sells the ore (after %.0f s)", seconds)
    self:check(not seen.blind, "no laser fires on a rock that hasn't been scanned")
    local levels = { [1] = 0, [2] = 0 }
    for _, record in pairs(RockKnowledge:all(self.knower)) do levels[record.level] = levels[record.level] + 1 end
    Log.Info("CaptainSearchTest: after %.0f s they know %d rocks scanned and %d by their signal", seconds, levels[2],
        levels[1])
    self:checkProjectSnapshot()
    self:checkOtherOre()
    self:finish()
end

return CaptainSearchTest
