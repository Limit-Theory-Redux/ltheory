-- The mining laser's one rule (`MiningSystem`): captains and the player work it by the same numbers. In the
-- Mining testbed's ore field, for the same time:
--   - every run takes what the rule gives for its time on the rock and how near a vein it was;
--   - a laser fired by hand, held on a vein, takes what its model's stats say (`sustainedRate`);
--   - captains take less, about the share a planner starts from (`expectedShare`): they fly round the rock,
--     wait for a vein to face them, and a part of their shots ends over a hollow of the rock without meeting it;
--   - with a better laser they take more by about as much as the laser is better;
--   - the largest industry ships take about a third of their laser's best, at the largest rock: from their
--     circles, what a shot of theirs meets is nearly always within their laser's range;
--   - far from the camera (virtual ships) they take about as much as near it.
--     Their lasers draw power as they do.
-- One captain's circle may meet its veins half as well as another's, so the captains' runs are averaged, over
-- some rounds of new circles.
-- Logs each failed check, and what each run took, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Economy/MiningLaserRuleTest
-- Design: doc/script/economy.md
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local MiningSystem = require('Modules.Economy.Systems.MiningSystem')
local ShipPower = require('Modules.Fitting.ShipPower')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local MiningTestbed = require('States.App.Tests.Testbeds.Mining')

---@class MiningLaserRuleTest: MiningTestbed
local MiningLaserRuleTest = Subclass("MiningLaserRuleTest", MiningTestbed)

local SETTLE_STEPS = 100
-- Simulated seconds each run lasts: twenty burns of the first laser and their refills.
local RUN_S = 320
local PLENTY = 1000000
-- Captains with each laser, the rounds they fly, and how far apart two averages of their runs may be: of all of
-- them, and of those with one laser and those with the other.
local CAPTAINS, ROUNDS, WITHIN, LASERS_WITHIN = 5, 20, 0.25, 0.45
-- What the industry ships take of their laser's best: less than a captain at a rock of a captain's size.
local INDUSTRY_SHARE = 1 / 3
-- Of how many designs the industry ships are the largest, and the least part of their shots that meet the rock
-- within range. They are as many as a planner sends to one rock: more take the veins from each other.
local DESIGNS, REACH_LEAST = 40, 0.75
-- Steps between two looks at where an industry ship's shot goes.
local LOOK_STEPS = 20

---The seeds of a kind's designs, the largest ship first.
---@param kind string
---@return integer[]
local function largestDesigns(kind)
    local config, seeds, size = SpawnerSystem.hullConfigOf(ShipKinds[kind], {}), {}, {}
    for seed = 1, DESIGNS do
        seeds[seed], size[seed] = seed, SpawnerSystem.scaleOf(config, seed)
    end
    table.sort(seeds, function(a, b) return size[a] > size[b] end)
    return seeds
end

function MiningLaserRuleTest:onInit()
    MiningTestbed.onInit(self)
    for _, ship in ipairs(SpawnerSystem:spawnAgentsAround(self.refinery, { Miner = 1 + 2 * CAPTAINS - #self.miners })) do
        self.miners[#self.miners + 1] = ship
    end
    self.industry = {}
    local designs = largestDesigns("IndustryShip")
    for i = 1, EconomyAgentSystem.maxMinersPerAsteroid do
        self.industry[i] = SpawnerSystem:spawnAgent({ kind = "IndustryShip", seed = designs[i],
            position = SpawnerSystem:besideStation(self.refinery, #self.miners + i) })
    end
    self.fixedSimStepS = 0.05
    self.simStepsPerFrame = 20
end

function MiningLaserRuleTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MiningLaserRuleTest: FAILED: " .. what, ...)
    end
    return ok
end

function MiningLaserRuleTest:finish()
    Log.Info("MiningLaserRuleTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---An entity's radius in metres.
---@param entity Entity
---@return number
local function metres(entity)
    return ScaleConfig:toRealMeters(bodyOf(entity):getBoundingRadius(), "starSystem")
end

---The testbed's rocks, with ore that lasts.
---@return Entity[]
local function rocks()
    local list = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        if rock:get(Economy.Yield) and #rock:get(Economy.Yield):getSpots() > 0 then
            rock:get(Economy.Yield).maxQuantity = PLENTY
            rock:get(Economy.Quantity):setQuantity(PLENTY)
            list[#list + 1] = rock
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---@param list Entity[]
---@return Entity
local function largest(list)
    local best = list[1]
    for _, rock in ipairs(list) do
        if bodyOf(rock):getBoundingRadius() > bodyOf(best):getBoundingRadius() then best = rock end
    end
    return best
end

---Takes a miner from its captain's own work, with a hold that never fills and the laser `model`.
---@param ship Entity
---@param model string
local function ready(ship, model)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if agent.job then EconomyAgentSystem:endJob(agent) end
    if DockingSystem:phaseOf(ship) then DockingSystem:release(ship) end
    agent.state, agent.waitUntil, agent.resume = Enums.EconomyAgentState.Waiting, math.huge, false
    ship:get(Economy.Inventory):setCapacity(nil)
    ship:get(Economy.MiningLaser):setModel(model)
end

---Holds a ship over the rock's first vein, its laser on it, as a player who aims well does.
---@param ship Entity
---@param rock Entity
local function holdOnVein(ship, rock)
    local rb = bodyOf(rock)
    local out = MiningSystem:worldDirection(rb, rock:get(Economy.Yield):getSpots()[1])
    local c, d = rb:getPos(), rb:getBoundingRadius() * 1.5
    local body = bodyOf(ship)
    body:setPos(Position(c.x + out.x * d, c.y + out.y * d, c.z + out.z * d))
    body:setRot(Quat.FromLookUp(Vec3f(-out.x, -out.y, -out.z),
        math.abs(out.y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Starts a run and what the test counts of it.
---@param group string The runs it is averaged with
---@param ship Entity
---@param rock Entity
---@param byHand boolean
function MiningLaserRuleTest:start(group, ship, rock, byHand)
    local now = MarketplaceSystem:now()
    local begun
    if byHand then
        holdOnVein(ship, rock)
        begun = MiningSystem:beginManual(ship, now)
    else
        local c, d = bodyOf(rock):getPos(), bodyOf(rock):getBoundingRadius() * 2
        bodyOf(ship):setPos(Position(c.x + d, c.y, c.z))
        begun = MiningSystem:begin(ship, rock, PLENTY, RUN_S * 10, now)
    end
    self:check(begun, "a run of '%s' begins", group)
    self.runs[#self.runs + 1] = { group = group, ship = ship, rock = rock, byHand = byHand, onVein = 0, from = now }
end

---Looks where an industry ship's shot goes: whether it meets the rock, and within the laser's range.
---@param run table
function MiningLaserRuleTest:look(run)
    local mining, ship, rock = run.ship:get(Economy.Mining), bodyOf(run.ship), bodyOf(run.rock)
    if not mining or not mining.facing or mining.settle < 1 or mining.recharging then return end
    local at = ship:getPos()
    local spot = MiningSystem:visibleSpot(run.rock, rock, mining, at)
    local nose = MiningSystem:nosePoint(ship, at, mining.facing)
    local surface = spot and MiningSystem:surfaceHit(nose, spot, rock, ship)
    if not surface then return end
    self.met = self.met + 1
    if nose:distance(surface) <= run.ship:get(Economy.MiningLaser):getRange() then self.inReach = self.inReach + 1 end
end

---Ends every run and adds each to its group's. Each took what the laser's rule gives for the time it was on
---the rock.
function MiningLaserRuleTest:stopAll()
    local groups, off = self.groups, 0
    for _, run in ipairs(self.runs) do
        local laser = run.ship:get(Economy.MiningLaser)
        local work = ShipPower.of(run.ship):askedOf("mining-laser")
        local taken = MiningSystem:finish(run.ship)
        local seconds = MarketplaceSystem:now() - run.from
        if run.group == "far" then
            self:check(work == 1, "a run far from the camera works its laser (%.1f)", work)
        else
            off = math.max(off, math.abs(taken - run.onVein * laser:getRate() * laser:getCount()))
        end
        local share = taken / seconds / MiningSystem:sustainedRate(laser)
        groups[run.group] = groups[run.group] or { sum = 0, count = 0, least = share, most = share, units = 0 }
        local g = groups[run.group]
        g.sum, g.count, g.units = g.sum + share, g.count + 1, g.units + taken
        g.least, g.most = math.min(g.least, share), math.max(g.most, share)
    end
    self:check(off <= 2, "each run takes what the one rule gives for its time on the rock (at most %.1f units off)", off)
    self.runs = {}
end

---Each group's mean share of its laser's best, over the rounds so far.
---@return table<string, number> shares By group
function MiningLaserRuleTest:shares()
    local shares = {}
    for name, g in pairs(self.groups) do
        shares[name] = g.sum / g.count
        Log.Info("MiningLaserRuleTest: %s: %d runs, %.0f units each in %d s; %.0f%% of the laser at best (%.0f to %.0f)",
            name, g.count, g.units / g.count, RUN_S, shares[name] * 100, g.least * 100, g.most * 100)
    end
    return shares
end

---Starts a round of every ship's runs near the camera.
function MiningLaserRuleTest:startRound()
    self.round = self.round + 1
    for _, ship in ipairs(self.industry) do self:start("industry", ship, largest(self.rocks), false) end
    self:start("by hand", self.miners[1], self.rocks[1], true)
    for i = 1, 2 * CAPTAINS do
        -- The captains share the other rocks.
        self:start(i <= CAPTAINS and "Mk I" or "Mk II", self.miners[1 + i], self.rocks[2 + i % (#self.rocks - 1)], false)
    end
    self.endsAt = MarketplaceSystem:now() + RUN_S
end

---@param data EventData
function MiningLaserRuleTest:onPreSim(data)
    MiningTestbed.onPreSim(self, data)
    if self.done then return end
    self.steps = (self.steps or 0) + 1
    if self.steps < SETTLE_STEPS then return end

    if not self.runs then
        self.runs = {}
        self.rocks = rocks()
        if not self:check(#self.rocks >= 3 and #self.miners >= 1 + 2 * CAPTAINS, "rocks and miners enough") then
            return self:finish()
        end
        for i, ship in ipairs(self.miners) do ready(ship, i > 1 + CAPTAINS and "MkII" or "MkI") end
        for _, ship in ipairs(self.industry) do ready(ship, "MkI") end
        self.groups, self.round, self.met, self.inReach = {}, 0, 0, 0
        self:startRound()
    end

    for _, run in ipairs(self.runs) do
        if run.byHand then holdOnVein(run.ship, run.rock) end
        -- The last step's cut.
        local mining = run.ship:get(Economy.Mining)
        if mining and mining.lasing then run.onVein = run.onVein + (mining.share or 0) * self.fixedSimStepS end
        if run.group == "industry" and self.steps % LOOK_STEPS == 0 then self:look(run) end
    end
    if MarketplaceSystem:now() < self.endsAt then return end

    self:stopAll()
    if self.round < ROUNDS then return self:startRound() end
    local shares = self:shares()
    if not self.near then
        self.near = (shares["Mk I"] + shares["Mk II"]) / 2
        self:check(math.abs(shares["by hand"] - 1) <= 0.05, "held on a vein, the laser takes what its stats say (%.2f)",
            shares["by hand"])
        self:check(self.near < shares["by hand"] and math.abs(self.near / MiningSystem.expectedShare - 1) <= WITHIN,
            "captains take about the share a planner starts from: %.2f, expected %.2f", self.near,
            MiningSystem.expectedShare)
        self:check(math.abs(shares["Mk II"] / shares["Mk I"] - 1) <= LASERS_WITHIN,
            "with a better laser they take more by about as much as it is better: %.2f and %.2f of its best",
            shares["Mk II"], shares["Mk I"])
        Log.Info("MiningLaserRuleTest: %d of %d shots of industry ships that meet the rock are within range",
            self.inReach, self.met)
        self:check(self.met > 0 and self.inReach / self.met >= REACH_LEAST,
            "industry ships of %.0f m reach a rock of %.0f m: %d of %d shots that meet it are within range",
            metres(self.industry[1]), metres(largest(self.rocks)), self.inReach, self.met)
        self:check(math.abs(shares.industry / INDUSTRY_SHARE - 1) <= WITHIN,
            "industry ships take about their share of the laser's best: %.2f, expected %.2f", shares.industry,
            INDUSTRY_SHARE)
        -- The same captains and rocks again, far from the camera.
        self.isDormant = DormantShipSystem.isDormant
        DormantShipSystem.isDormant = function() return true end
        for i = 1, 2 * CAPTAINS do
            self:start("far", self.miners[1 + i], self.rocks[2 + i % (#self.rocks - 1)], false)
        end
        self.endsAt = MarketplaceSystem:now() + RUN_S
        return
    end
    DormantShipSystem.isDormant = nil
    self:check(math.abs(shares.far / self.near - 1) <= WITHIN,
        "far from the camera they take about as much as near: %.2f and %.2f", shares.far, self.near)
    self:finish()
end

return MiningLaserRuleTest
