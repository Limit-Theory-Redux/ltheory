-- Whom an AI ship goes for (`CombatAgentSystem:chooseEnemy`, `reconsider`; doc/script/battle-ai.md), in the Battle
-- testbed's scene, asked of the system without a fight:
-- - of two alike the nearer one; one nearly finished, or one that shot at the ship or at its ward, from farther off;
-- - a frigate takes the fighters its light guns can bring down before a sound destroyer at the same distance, and a
--   bomber the destroyer;
-- - others engaging one still make it seem farther;
-- - a ship keeps its target against one a little better, and leaves it for a clearly better one; not before it looks
--   again, but at once when its own is destroyed;
-- - a target it was ordered on is kept.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/TargetChoiceTest

local BattleTestbed = require("States.App.Tests.Testbeds.Battle")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local BattleSystem = require("Modules.Factions.Systems.BattleSystem")
local CombatAgentSystem = require("Modules.Factions.Systems.CombatAgentSystem")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class TargetChoiceTest: BattleTestbed
local TargetChoiceTest = Subclass("TargetChoiceTest", BattleTestbed)

local SEED = 20261228
-- Where a ship that has no part in a check waits, past anybody's range, in metres.
local AWAY_M = 400e3

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function TargetChoiceTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("TargetChoiceTest: ok - " .. what, ...)
    else
        self.failed = self.failed + 1
        Log.Warn("TargetChoiceTest: FAILED: " .. what, ...)
    end
end

---@return Entity
function TargetChoiceTest:spawn(kind, side)
    self.count = (self.count or 0) + 1
    return SpawnerSystem:spawnAgent({ kind = kind, owner = self.leaders[side], economy = false, lead = false,
        position = Position(metres(AWAY_M), metres(20e3) * self.count, 0) })
end

function TargetChoiceTest:onInit()
    self.passed, self.failed = 0, 0
    self:createScene()
    local teams = {}
    self.leaders = {}
    for i = 1, 2 do
        teams[i], self.leaders[i] = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild,
            seed = SEED + i, credits = 0 })
    end
    FactionManager:setBaseline(teams[1], teams[2], -1)
    FactionManager:setRelation(teams[1], teams[2], -1)
    self.ships = { fighter = self:spawn("Fighter", 1), frigate = self:spawn("Frigate", 1),
        bomber = self:spawn("Bomber", 1), ward = self:spawn("Hauler", 1),
        a = self:spawn("Fighter", 2), b = self:spawn("Fighter", 2), large = self:spawn("Destroyer", 2) }
    self.sides, self.twinSides, self.hits, self.damage = {}, {}, 0, 0
    self.simTime, self.logClock, self.frames = 0, 0, 0
    self.realClock, self.lastLogReal = TimeStamp.Now(), 0
    self:createCamera()
    self.followed = self.ships.fighter
    self.camera:setTarget(self.followed)
end

---Puts ships so many metres ahead of the middle, where the one that chooses is; the others wait far away.
---@param chooser string
---@param places table<string, number>
function TargetChoiceTest:place(chooser, places)
    local i = 0
    for name, ship in pairs(self.ships) do
        i = i + 1
        local x = name == chooser and 0 or places[name]
        ship:get(PhysicsComponents.RigidBody):getRigidBody():setPos(x and Position(metres(x), 0, 0)
            or Position(metres(AWAY_M), metres(20e3) * i, 0))
    end
    BattleSystem:clear()
    CombatAgentSystem.engagers = {}
    ContactIndex:invalidate()
end

---@return Entity|nil
function TargetChoiceTest:chosenBy(chooser)
    local ship = self.ships[chooser]
    return (CombatAgentSystem:chooseEnemy(ship, Position(0, 0, 0), FactionManager:factionOf(ship),
        CombatAgentSystem.guardRange, false, MarketplaceSystem:now()))
end

---Sets what share of its hull and shield a ship has left.
local function leave(ship, share)
    local health, defense = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Defense)
    health:setCurrentHealth(health:getMaxHealth() * share)
    if defense then
        defense:setCurrentShield(defense:getMaxShield() * share)
        defense:setCurrentArmor(defense:getMaxArmor() * share)
    end
end

function TargetChoiceTest:checkChoice()
    local s = self.ships
    self:place("fighter", { a = 5000, b = 6500 })
    self:check(self:chosenBy("fighter") == s.a, "of two alike the nearer one")
    leave(s.b, 0.05)
    self:check(self:chosenBy("fighter") == s.b, "one nearly finished, a little farther off")
    leave(s.b, 1)
    BattleSystem:onHit(s.fighter, s.b)
    self:check(self:chosenBy("fighter") == s.b, "the one that shoots at it")
    self:place("fighter", { a = 5000, b = 6500 })
    CombatAgentSystem.engagers = { [s.a.id] = 2 }
    self:check(self:chosenBy("fighter") == s.b, "the one nobody engages yet")

    self:place("fighter", { a = 5000, b = 6500 })
    local agent = s.fighter:add(Factions.CombatAgent(Enums.CombatTask.Escort, {}))
    agent.ward = s.ward.id
    BattleSystem:onHit(s.ward, s.b)
    self:check(self:chosenBy("fighter") == s.b, "the one that shoots at its ward")
    s.fighter:remove(Factions.CombatAgent)

    s.frigate:add(Factions.CombatAgent(Enums.CombatTask.Patrol, {}))
    self:place("frigate", { a = 9000, large = 9000 })
    self:check(self:chosenBy("frigate") == s.a, "a frigate goes for the fighter its light guns can bring down")
    s.frigate:remove(Factions.CombatAgent)
    self:place("bomber", { a = 5000, large = 9000 })
    self:check(self:chosenBy("bomber") == s.large, "a bomber goes for the large one")
end

function TargetChoiceTest:checkSwitch()
    local s, now = self.ships, MarketplaceSystem:now()
    local own, here = FactionManager:factionOf(s.fighter), Position(0, 0, 0)
    local agent = s.fighter:add(Factions.CombatAgent(Enums.CombatTask.Patrol, {}))
    local function goesOn(places)
        self:place("fighter", places)
        agent.target = s.a.id
        CombatAgentSystem.engagers = { [s.a.id] = 1 }
        return CombatAgentSystem:reconsider(s.fighter, agent, s.a, here, own, now)
    end
    agent.lookAgainAt = nil
    self:check(goesOn({ a = 6000, b = 5000 }) == s.a, "it keeps its target against one a little nearer")
    agent.lookAgainAt = nil
    self:check(goesOn({ a = 12000, b = 3000 }) == s.b, "it leaves it for one much nearer")
    self:check(goesOn({ a = 12000, b = 3000 }) == s.a, "but not before it looks again")
    s.a:get(CoreComponents.Health):setCurrentHealth(0)
    self:check(goesOn({ a = 3000, b = 12000 }) == s.b, "and at once when its own is destroyed")
    leave(s.a, 1)

    agent.forcedTarget, agent.lookAgainAt = s.a.id, nil
    self:place("fighter", { a = 12000, b = 3000 })
    CombatAgentSystem:decide(s.fighter, agent, now)
    self:check(agent.target == s.a.id, "a target it was ordered on is kept")
    CombatAgentSystem:release(s.fighter)
end

---@param data EventData
function TargetChoiceTest:onPostSim(data)
    BattleTestbed.onPostSim(self, data)
    if self.done then return end
    self.done = true
    self:checkChoice()
    self:checkSwitch()
    Log.Info("TargetChoiceTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TargetChoiceTest
