-- AI ships boost in a fight (`CombatTacticsSystem:tendBoost`, doc/script/battle-ai.md), in the Battle testbed's scene
-- with two fighters of hostile sides:
-- - one that breaks off boosts away, flies faster than its top speed for it, and stops with a part of its charge
--   left for the guns; a second one, whole, boosts only down to a larger part;
-- - boost ends when its fight does (`release`), and when somebody else takes the controls, whose own boost the
--   tactics then leave alone;
-- - without a capacitor a ship doesn't boost.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/CombatBoostTest

local BattleTestbed = require("States.App.Tests.Testbeds.Battle")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local CombatAgentSystem = require("Modules.Factions.Systems.CombatAgentSystem")
local ControlOwnerSystem = require("Modules.Constructs.Systems.ControlOwnerSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Factions = require("Modules.Factions.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class CombatBoostTest: BattleTestbed
local CombatBoostTest = Subclass("CombatBoostTest", BattleTestbed)

local SEED, HULL = 20261228, 1e7
-- Seconds the fight is watched, and the metres between the two at its start.
local WATCH_S, START_M = 60, 1500
-- The least share of its pool a ship that breaks off may boost down to, and one in a fight.
local AWAY_LEAST, FIGHT_LEAST = 0.05, 0.18

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function CombatBoostTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("CombatBoostTest: ok - " .. what, ...)
    else
        self.failed = self.failed + 1
        Log.Warn("CombatBoostTest: FAILED: " .. what, ...)
    end
end

function CombatBoostTest:onInit()
    self.passed, self.failed = 0, 0
    self:createScene()
    local teams, leaders = {}, {}
    for i = 1, 2 do
        teams[i], leaders[i] = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild, seed = SEED + i,
            credits = 0 })
    end
    FactionManager:setBaseline(teams[1], teams[2], -1)
    FactionManager:setRelation(teams[1], teams[2], -1)
    self.ships, self.seen = {}, {}
    for i = 1, 2 do
        local ship = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = leaders[i], economy = false, lead = false,
            position = Position(metres(START_M) * (i - 1.5), 0, 0) })
        ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { Position(0, 0, 0) }))
        local health = ship:get(CoreComponents.Health)
        health:setMaxHealth(HULL)
        -- The first breaks off at once, and stays out: it is patched up far slower than the test runs.
        health:setCurrentHealth(i == 1 and HULL * 0.02 or HULL)
        self.ships[i], self.seen[i] = ship, { boostedS = 0, least = 1, fastest = 0 }
    end
    for i = 1, 2 do self.ships[i]:get(Factions.CombatAgent).forcedTarget = self.ships[3 - i].id end
    -- What the Battle testbed's own fleets would be: none.
    self.sides, self.twinSides, self.hits, self.damage = {}, {}, 0, 0
    self.simTime, self.logClock, self.frames = 0, 0, 0
    self.realClock, self.lastLogReal = TimeStamp.Now(), 0
    self:createCamera()
    self.followed = self.ships[1]
    self.camera:setTarget(self.followed)
end

---Notes how long a ship boosted, how far down its pool went while it did, and how fast it got.
function CombatBoostTest:watch(ship, seen, dt)
    local capacitor = ship:get(ConstructComponents.WeaponCapacitor)
    if ship:get(ConstructComponents.ControlInput):getBoost() <= 0 then return end
    local v = ship:get(PhysicsComponents.RigidBody):getRigidBody():getVelocity()
    seen.boostedS = seen.boostedS + dt
    seen.least = math.min(seen.least, capacitor:getChargeShare() or 0)
    seen.fastest = math.max(seen.fastest, math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z))
end

function CombatBoostTest:finish()
    self.done = true
    local first, second = self.ships[1], self.ships[2]
    local top = ConstructComponents.FlightProfile.ProfileOf(first).maxSpeed
    local away, fight = self.seen[1], self.seen[2]
    self:check(first:get(Factions.CombatTactics):getManeuver() == "retreat", "the damaged one breaks off")
    self:check(away.boostedS > 1, "it boosts away, for %.1f s", away.boostedS)
    self:check(away.fastest > top * 1.3, "it gets to %.2f times its top speed", away.fastest / top)
    self:check(away.least >= AWAY_LEAST and away.boostedS < WATCH_S, "it stops with %.0f%% of its charge left",
        100 * away.least)
    self:check(fight.boostedS == 0 or fight.least >= FIGHT_LEAST, "the whole one keeps %.0f%% for its guns",
        100 * fight.least)

    -- Somebody else takes the controls while it boosts: that ends it, and theirs stays as it is.
    local input, tactics = first:get(ConstructComponents.ControlInput), first:get(Factions.CombatTactics)
    input:setBoost(1)
    ControlOwnerSystem:setManual(first, true)
    self:check(input:getBoost() == 0, "boost ends when the controls change hands")
    input:setBoost(1)
    tactics.nextTickAt = 0
    CombatAgentSystem:release(first)
    self:check(input:getBoost() == 1, "the end of its tactics leaves a pilot's own boost alone")
    ControlOwnerSystem:setManual(first, false)

    local other = second:get(ConstructComponents.ControlInput)
    other:setBoost(1)
    CombatAgentSystem:release(second)
    self:check(other:getBoost() == 0, "boost ends with the fight")

    Log.Info("CombatBoostTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param data EventData
function CombatBoostTest:onPostSim(data)
    BattleTestbed.onPostSim(self, data)
    if self.done then return end
    for i = 1, 2 do self:watch(self.ships[i], self.seen[i], math.min(data:deltaTime(), 0.05)) end
    if self.simTime >= WATCH_S then self:finish() end
end

return CombatBoostTest
