-- The mining laser's one rule (`MiningSystem`): captains and the player work it by the same numbers. In the
-- Mining testbed's ore field, for the same time:
--   - every run takes what the rule gives for its time on the rock and how near a vein it was;
--   - a laser fired by hand, held on a vein, takes what its model's stats say (`sustainedRate`);
--   - captains take less, about the share a planner starts from (`expectedShare`): they fly round the rock and
--     meet its veins from the side, where the ship by hand hangs still over one;
--   - with a better laser they take more by about as much as the laser is better;
--   - the largest industry ships reach the largest rock from their circles, each of them, and take about the
--     same share;
--   - far from the camera (virtual ships) they take about as much as near it.
-- One captain's circle may meet its veins half as well as another's, so the captains' runs are averaged.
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
-- Captains with each laser, and how far apart two averages of their runs may be.
local CAPTAINS, WITHIN = 5, 0.2
-- Industry ships, the largest of so many designs, and the least share of their lasers each takes, and all on
-- average.
local INDUSTRY, DESIGNS, EACH_LEAST, INDUSTRY_LEAST = 3, 40, 0.1, 0.3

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
    for i, seed in ipairs(largestDesigns("IndustryShip")) do
        if i > INDUSTRY then break end
        self.industry[i] = SpawnerSystem:spawnAgent({ kind = "IndustryShip", seed = seed,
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

---Ends every run, and gives each group's mean share of its laser's best. Each took what the laser's rule
---gives for the time it was on the rock.
---@return table<string, number> shares By group
function MiningLaserRuleTest:stopAll()
    local groups, off = {}, 0
    for _, run in ipairs(self.runs) do
        local laser = run.ship:get(Economy.MiningLaser)
        local taken = MiningSystem:finish(run.ship)
        local seconds = MarketplaceSystem:now() - run.from
        if run.group ~= "far" then
            off = math.max(off, math.abs(taken - run.onVein * laser:getRate() * laser:getCount()))
        end
        local share = taken / seconds / MiningSystem:sustainedRate(laser)
        if run.group == "industry" then
            Log.Info("MiningLaserRuleTest: an industry ship of %.0f m at a rock of %.0f m: %.0f%% of its lasers at best",
                metres(run.ship), metres(run.rock), share * 100)
            self:check(share >= EACH_LEAST, "an industry ship of %.0f m reaches a rock of %.0f m: %.2f of its lasers' best",
                metres(run.ship), metres(run.rock), share)
        end
        groups[run.group] = groups[run.group] or { sum = 0, count = 0, least = share, most = share, units = 0 }
        local g = groups[run.group]
        g.sum, g.count, g.units = g.sum + share, g.count + 1, g.units + taken
        g.least, g.most = math.min(g.least, share), math.max(g.most, share)
    end
    local shares = {}
    for name, g in pairs(groups) do
        shares[name] = g.sum / g.count
        Log.Info("MiningLaserRuleTest: %s: %d ships, %.0f units each in %d s; %.0f%% of the laser at best (%.0f to %.0f)",
            name, g.count, g.units / g.count, RUN_S, shares[name] * 100, g.least * 100, g.most * 100)
    end
    self:check(off <= 2, "each run takes what the one rule gives for its time on the rock (at most %.1f units off)", off)
    self.runs = {}
    return shares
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
        for _, ship in ipairs(self.industry) do
            ready(ship, "MkI")
            self:start("industry", ship, largest(self.rocks), false)
        end
        self:start("by hand", self.miners[1], self.rocks[1], true)
        for i = 1, 2 * CAPTAINS do
            -- The captains share the other rocks.
            self:start(i <= CAPTAINS and "Mk I" or "Mk II", self.miners[1 + i], self.rocks[2 + i % (#self.rocks - 1)],
                false)
        end
        self.endsAt = MarketplaceSystem:now() + RUN_S
    end

    for _, run in ipairs(self.runs) do
        if run.byHand then holdOnVein(run.ship, run.rock) end
        -- The last step's cut.
        local mining = run.ship:get(Economy.Mining)
        if mining and mining.lasing then run.onVein = run.onVein + (mining.share or 0) * self.fixedSimStepS end
    end
    if MarketplaceSystem:now() < self.endsAt then return end

    local shares = self:stopAll()
    if not self.near then
        self.near = (shares["Mk I"] + shares["Mk II"]) / 2
        self:check(math.abs(shares["by hand"] - 1) <= 0.05, "held on a vein, the laser takes what its stats say (%.2f)",
            shares["by hand"])
        self:check(self.near < shares["by hand"] and math.abs(self.near / MiningSystem.expectedShare - 1) <= WITHIN,
            "captains take about the share a planner starts from: %.2f, expected %.2f", self.near,
            MiningSystem.expectedShare)
        self:check(math.abs(shares["Mk II"] / shares["Mk I"] - 1) <= WITHIN,
            "with a better laser they take more by about as much as it is better: %.2f and %.2f of its best",
            shares["Mk II"], shares["Mk I"])
        self:check(shares.industry >= INDUSTRY_LEAST, "industry ships take about as much: %.2f of their lasers' best",
            shares.industry)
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
