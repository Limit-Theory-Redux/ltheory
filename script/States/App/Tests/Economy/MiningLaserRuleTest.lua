-- The mining laser's one rule (`MiningSystem`): captains and the player work it by the same numbers. In the
-- Mining testbed's ore field, for the same time:
--   - a laser fired by hand, held on a vein, takes what its model's stats say (`sustainedRate`);
--   - a captain's run with the same laser takes ore by the same rule, and less, about as much as a planner
--     reckons with before it has seen a run (`expectedShare`): it flies round the rock and meets its veins
--     from the side, where the ship by hand hangs still over one;
--   - a captain with a better laser takes more by as much as the laser is better;
--   - a captain far from the camera (a virtual ship) takes as much as one near it, within 10%.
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
local MiningTestbed = require('States.App.Tests.Testbeds.Mining')

---@class MiningLaserRuleTest: MiningTestbed
local MiningLaserRuleTest = Subclass("MiningLaserRuleTest", MiningTestbed)

local SETTLE_STEPS = 100
-- Simulated seconds each run lasts: twenty burns of the first laser and their refills.
local RUN_S = 320
local PLENTY = 1000000
-- How far a captain's share of its laser's best may be off the expected one, as a factor.
local SHARE_WITHIN = 1.4

function MiningLaserRuleTest:onInit()
    MiningTestbed.onInit(self)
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
---@param name string
---@param ship Entity
---@param rock Entity
---@param byHand boolean
function MiningLaserRuleTest:start(name, ship, rock, byHand)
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
    self:check(begun, "%s begins", name)
    self.runs[name] = { ship = ship, rock = rock, byHand = byHand, onVein = 0, from = now }
end

---Ends a run: the units it took, and what the laser's rule gives for the time it was on the rock.
---@param name string
---@return number taken, number byRule
function MiningLaserRuleTest:stop(name)
    local run = self.runs[name]
    local laser = run.ship:get(Economy.MiningLaser)
    local taken = MiningSystem:finish(run.ship)
    local seconds = MarketplaceSystem:now() - run.from
    local byRule = run.onVein * laser:getRate() * laser:getCount()
    Log.Info("MiningLaserRuleTest: %s: %d units in %.0f s (%.2f a second; %.0f%% of its laser at best)", name, taken,
        seconds, taken / seconds, 100 * taken / seconds / MiningSystem:sustainedRate(laser))
    self.runs[name] = nil
    return taken, byRule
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
        if not self:check(#self.rocks >= 3 and #self.miners >= 3, "three rocks and three miners") then
            return self:finish()
        end
        ready(self.miners[1], "MkI")
        ready(self.miners[2], "MkI")
        ready(self.miners[3], "MkII")
        self:start("by hand", self.miners[1], self.rocks[1], true)
        self:start("captain", self.miners[2], self.rocks[2], false)
        self:start("captain, better laser", self.miners[3], self.rocks[3], false)
        self.endsAt = MarketplaceSystem:now() + RUN_S
    end

    for _, run in pairs(self.runs) do
        if run.byHand then holdOnVein(run.ship, run.rock) end
        -- The last step's cut.
        local mining = run.ship:get(Economy.Mining)
        if mining and mining.lasing then run.onVein = run.onVein + (mining.share or 0) * self.fixedSimStepS end
    end
    if MarketplaceSystem:now() < self.endsAt then return end

    if not self.near then
        local hand, handRule = self:stop("by hand")
        local captain, captainRule = self:stop("captain")
        local better = self:stop("captain, better laser")
        local laser = self.miners[2]:get(Economy.MiningLaser)
        local best = MiningSystem:sustainedRate(laser)
        self:check(math.abs(hand - best * RUN_S) <= 0.05 * best * RUN_S,
            "held on a vein, the laser takes what its stats say: %d units, %.0f by them", hand, best * RUN_S)
        self:check(math.abs(hand - handRule) <= 2 and math.abs(captain - captainRule) <= 2,
            "both take ore by one rule: by hand %d (%.1f), the captain %d (%.1f)", hand, handRule, captain, captainRule)
        local share, expected = captain / RUN_S / best, MiningSystem.expectedShare
        self:check(share <= expected * SHARE_WITHIN and share >= expected / SHARE_WITHIN and captain < hand,
            "the captain takes about its expected share of the laser's best: %.2f, expected %.2f", share, expected)
        local gain = MiningSystem:sustainedRate(self.miners[3]:get(Economy.MiningLaser)) / best
        self:check(math.abs(better / captain / gain - 1) <= 0.15,
            "a better laser takes more by as much as it is better: %.2f times, by its stats %.2f", better / captain,
            gain)
        self.near = captain
        -- The same captain and rock again, far from the camera.
        self.isDormant = DormantShipSystem.isDormant
        DormantShipSystem.isDormant = function(system, ship)
            return ship.id == self.miners[2].id or self.isDormant(system, ship)
        end
        self:start("captain, far", self.miners[2], self.rocks[2], false)
        self.endsAt = MarketplaceSystem:now() + RUN_S
        return
    end
    local far = self:stop("captain, far")
    DormantShipSystem.isDormant = nil
    self:check(math.abs(far / self.near - 1) <= 0.1, "far from the camera it takes as much as near: %d against %d", far,
        self.near)
    self:finish()
end

return MiningLaserRuleTest
