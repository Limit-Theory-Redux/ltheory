-- Ships under fire defend themselves (#1128, `SelfDefenceSystem`, doc/script/factions.md): starts the
-- Galaxy scenario with a history and, out in space, spawns ships round the player's, an independent's:
-- - hits within the law's tolerance bring no fire; one more, and the fighter that was hit and its escort
--   take the player's ship as their target and hit it, while a fighter of the same faction beside them
--   stays out of it; their fire is no crime, and the realm doesn't hunt the player for an assault;
-- - the fight ends once the player is far away, and, near them, `calmS` after the player's last hit;
-- - an independent fires back past the tolerance, a marauder at the first hit; a shot the player's
--   shield takes whole is told as a hit;
-- - the player may fire back at a fighter whose hits passed the tolerance: it is no crime and starts no
--   second fight, the player's guns take no target by themselves, and the fighter fires back in turn, a
--   crime still, until `calmS` after the player's last hit;
-- - a miner made to run keeps what its run took, and its captain doesn't shun the rock;
-- - an unarmed hauler runs from the player and calls the patrol near it, which fires at the player; its
--   order to run ends with the fight.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/SelfDefenceTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local SelfDefence = require('Modules.Factions.Systems.SelfDefenceSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local Economy = require('Modules.Economy.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Nav = require('Modules.Navigation')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

local SelfDefenceTest = Subclass("SelfDefenceTest", Game)

-- Seconds a step may take, a ship has to fire back, and the ships are watched keeping their peace.
local STEP_S, FIRE_S, CALM_S = 120, 40, 5

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
SelfDefenceTest.autostartScenario = scenario
SelfDefenceTest.autostartSeed = 7

function SelfDefenceTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SelfDefenceTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SelfDefenceTest: FAILED: " .. what, ...)
    end
    return ok
end

function SelfDefenceTest:finish()
    self.done = true
    if self.unsubscribe then self.unsubscribe() end
    Log.Info("SelfDefenceTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function SelfDefenceTest:go(step)
    Log.Info("SelfDefenceTest: step %s", step)
    self.step, self.stepStart, self.firedAt = step, MarketplaceSystem:now(), {}
end

function SelfDefenceTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

---A faction here that is neutral to the player, sworn to no one, with a leader.
local function pickFaction()
    local best
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and not FactionManager:liegeOf(entry.entity) and (not best or entry.entity.id < best.entity.id) then
            best = entry
        end
    end
    return best
end

---@param at Position
---@param dx number Metres
---@param dy number|nil
---@return Position
local function off(at, dx, dy)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"), at.y + ScaleConfig:toGameUnits(dy or 0, "starSystem"), at.z)
end

---A ship that lasts through the test.
function SelfDefenceTest:spawn(kind, owner, at, task, ward)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false, position = at })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
    if task then
        local agent = Factions.CombatAgent(task, { off(at, 500), off(at, -500) })
        agent.ward = ward and ward.id or nil
        ship:add(agent)
    end
    return ship
end

function SelfDefenceTest:hit(victim, times)
    for _ = 1, times do DamageEvents:report(victim.id, self.playerShip, 5) end
end

function SelfDefenceTest:movePlayer(at)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

local function targetOf(ship)
    local agent = ship:get(Factions.CombatAgent)
    return agent and agent.target
end

---Whether every one of the ships has hit the player in this step.
function SelfDefenceTest:haveFired(...)
    for _, ship in ipairs({ ... }) do
        if not self.firedAt[ship.id] then return false end
    end
    return true
end

---Waits for the ships' fire. True once it came; ends the test when it doesn't.
function SelfDefenceTest:awaitFire(what, ...)
    if self:haveFired(...) then return self:check(true, "%s (%.0f s)", what, self:elapsed()) end
    if self:elapsed() > FIRE_S then
        self:check(false, "%s within %d s", what, FIRE_S)
        self:finish()
    end
    return false
end

---Takes the ships of a step away, and puts the player back where the next one is.
function SelfDefenceTest:clearShips(...)
    for _, ship in ipairs({ ... }) do
        ship:get(PhysicsComponents.RigidBody):getRigidBody():setPos(off(self.at, 5e8, 1e6 * (ship.id % 50)))
        if ship:get(Factions.CombatAgent) then
            require('Modules.Factions.Systems.CombatAgentSystem'):release(ship)
        end
    end
    self:movePlayer(self.at)
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    local entry = pickFaction()
    if not self:check(entry ~= nil, "a faction neutral to the player is here") then return self:finish() end
    self.entry = entry
    -- Away from everyone else's guns.
    self.at = off(EntityPosition.Get(self.playerShip), 0, 3e6)
    self:movePlayer(self.at)
    local health = self.playerShip:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
    self.unsubscribe = DamageEvents:subscribe(function(victim, attacker)
        local root = DamageEvents:rootOf(victim)
        if attacker and root and root.id == self.playerShip.id then
            self.firedAt[attacker.id] = self.firedAt[attacker.id] or MarketplaceSystem:now()
        end
    end)
    local Task = Enums.CombatTask
    self.fighter = self:spawn("Fighter", entry.leader, off(self.at, 1500), Task.Patrol)
    self.escort = self:spawn("Fighter", entry.leader, off(self.at, 1500, 400), Task.Escort, self.fighter)
    self.bystander = self:spawn("Fighter", entry.leader, off(self.at, 1500, -600), Task.Patrol)
    local _, law = LawSystem:realmOf(self.fighter)
    self.tolerance = law.toleranceHits
    self:go("stray")
end

function steps.stray(self)
    if not self.hitOnce then
        self.hitOnce = true
        self:hit(self.fighter, self.tolerance)
    end
    if self:elapsed() < CALM_S then return end
    self:check(#SelfDefence.list == 0 and next(self.firedAt) == nil and targetOf(self.fighter) == nil,
        "%d stray hits bring no fire", self.tolerance)
    -- A new window of the tolerance: its hits and one more.
    self:go("window")
end

function steps.window(self)
    if self:elapsed() < 11 then return end
    self:hit(self.fighter, self.tolerance + 1)
    self:check(FactionManager:defends(self.fighter, self.playerShip) and FactionManager:defends(self.escort, self.playerShip),
        "one hit more, and the fighter and its escort defend themselves")
    self:check(not FactionManager:defends(self.bystander, self.playerShip), "the fighter beside them does not")
    self:check(not LawSystem:isCrime(self.fighter, self.playerShip) and LawSystem:isCrime(self.playerShip, self.fighter),
        "their fire is no crime, the player's is")
    self:go("fireBack")
end

function steps.fireBack(self)
    -- Its guns fire at once; whom it flies at, it decides at its next scan.
    if self:haveFired(self.fighter, self.escort) and targetOf(self.fighter) ~= self.playerShip.id
        and self:elapsed() < FIRE_S then return end
    if not self:awaitFire("the fighter and its escort fire back at the player", self.fighter, self.escort) then return end
    self:check(targetOf(self.fighter) == self.playerShip.id, "the fighter engages the player's ship")
    self:check(targetOf(self.bystander) == nil and not self.firedAt[self.bystander.id],
        "the fighter beside them leaves the player alone")
    self:check(not FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_TEAM), "the realm hunts no one for it")
    self:movePlayer(off(self.at, 0, 5e5))
    self:go("far")
end

function steps.far(self)
    if #SelfDefence.list > 0 then
        if self:elapsed() > 10 then self:check(false, "the fight ends with the player far away") return self:finish() end
        return
    end
    self:check(not FactionManager:defends(self.fighter, self.playerShip), "the fight ends with the player far away (%.0f s)",
        self:elapsed())
    self:go("letGo")
end

function steps.letGo(self)
    if self:elapsed() < 4 then return end
    self:check(targetOf(self.fighter) == nil and targetOf(self.escort) == nil, "and they let the player go")
    -- Back, and hit again: this time the fight runs out near them.
    self:movePlayer(off(EntityPosition.Get(self.fighter), -1500))
    self:hit(self.fighter, self.tolerance + 1)
    self:check(#SelfDefence.list == 1, "hit again, the fighter defends itself again")
    self:go("calm")
end

function steps.calm(self)
    local calm = SelfDefence.calmS
    if self:elapsed() < calm - 5 then
        if #SelfDefence.list == 0 then
            self:check(false, "the fight lasts %d s after the last hit (%.0f)", calm, self:elapsed())
            return self:finish()
        end
        -- They stay near, whatever maneuvers they fly.
        return
    end
    if #SelfDefence.list > 0 then
        if self:elapsed() > calm + 5 then
            self:check(false, "the fight ends %d s after the last hit", calm)
            return self:finish()
        end
        return
    end
    self:check(true, "the fight ends %d s after the last hit (%.0f)", calm, self:elapsed())
    self:clearShips(self.fighter, self.escort, self.bystander)
    self:go("quiet")
end

-- The ships taken away may still have a beam or a bolt on its way: those are to be over before the next fight.
function steps.quiet(self)
    if self:elapsed() < 3 then return end
    self.independent = self:spawn("Fighter", nil, off(self.at, 1500), Enums.CombatTask.Patrol)
    self:check(FactionManager:factionOf(self.independent) == nil, "an independent has no faction")
    local _, law = LawSystem:realmOf(self.independent)
    self:hit(self.independent, law.toleranceHits)
    self:check(#SelfDefence.list == 0, "%d stray hits don't provoke the independent", law.toleranceHits)
    -- From here on the player's shield takes every shot: a shot it stops is a hit like any other.
    local defense = self.playerShip:get(ConstructComponents.Defense)
    if not defense then
        defense = ConstructComponents.Defense(1e8, 1e8)
        self.playerShip:add(defense)
    end
    defense:setMaxShield(1e8)
    defense:setShieldRegen(0)
    self.hull = self.playerShip:get(CoreComponents.Health):getCurrentHealth()
    self:hit(self.independent, 1)
    self:go("independent")
end

function steps.independent(self)
    if not self:awaitFire("the independent fires back", self.independent) then return end
    local shield = self.playerShip:get(ConstructComponents.Defense):getCurrentShield()
    local hull = self.playerShip:get(CoreComponents.Health):getCurrentHealth()
    self:check(shield < 1e8 and hull >= self.hull, "its hit is told although the shield took all of it (%.1f of 1e8 "
        .. "left, the hull at %.1f of %.1f)", shield, hull, self.hull)
    self:clearShips(self.independent)
    local marauders
    for _, faction in ipairs(FactionManager:all()) do
        if FactionManager:isMarauders(faction) then marauders = marauders or faction end
    end
    marauders = marauders or FactionManager:create({ type = Enums.FactionType.Marauders, name = "Test Marauders" })
    self.pirate = self:spawn("Fighter", marauders, off(self.at, 1500), Enums.CombatTask.Raid)
    -- It stays here instead of leaving for some prey across the system.
    self.pirate:get(Factions.CombatAgent).cooldownUntil = MarketplaceSystem:now() + 1e6
    self:check(FactionManager:isMarauders(FactionManager:factionOf(self.pirate)), "a marauders' fighter")
    self:go("pirateCalm")
end

function steps.pirateCalm(self)
    if self:elapsed() < CALM_S then return end
    self:check(not self.firedAt[self.pirate.id], "the marauder leaves the player alone")
    self:hit(self.pirate, 1)
    self:go("pirate")
end

function steps.pirate(self)
    if not self:awaitFire("the marauder fires back at the first hit", self.pirate) then return end
    self:clearShips(self.pirate)
    self.stray = self:spawn("Fighter", self.entry.leader, off(self.at, 1500), Enums.CombatTask.Patrol)
    self:go("strayed")
end

function steps.strayed(self)
    if self:elapsed() < 2 then return end
    local player, stray = self.playerShip, self.stray
    local _, law = LawSystem:realmOf(player)
    for _ = 1, law.toleranceHits + 1 do DamageEvents:report(player.id, stray, 5) end
    self:check(#SelfDefence.list == 1 and not LawSystem:isCrime(player, stray) and LawSystem:isCrime(stray, player),
        "after %d hits by a fighter the player's fire at it is no crime, the fighter's is", law.toleranceHits + 1)
    self:check(FactionManager:attackersOf(player.id) == nil, "the player's guns take no target by themselves")
    self:check(FactionManager:attackersOf(stray.id) == nil, "the fighter has none either")
    self:hit(stray, self.tolerance + 1)
    local targets = FactionManager:attackersOf(stray.id)
    self:check(#SelfDefence.list == 1 and targets ~= nil and targets[player.id] == true,
        "the player fires back: no second fight, and the fighter takes the player's ship as its target")
    self:check(not LawSystem:isCrime(player, stray) and LawSystem:isCrime(stray, player),
        "whose fire is a crime is as before")
    -- Only hits from its own guns from here on.
    self:go("strayFires")
end

function steps.strayFires(self)
    if not self:awaitFire("the fighter fires at the player in turn", self.stray) then return end
    local fight = SelfDefence.list[1]
    fight.answeredAt = fight.answeredAt - SelfDefence.calmS
    self:go("strayStops")
end

function steps.strayStops(self)
    if self:elapsed() < 3 then return end
    self:check(FactionManager:attackersOf(self.stray.id) == nil and targetOf(self.stray) == nil,
        "and lets go %d s after the player's last hit", SelfDefence.calmS)
    self:clearShips(self.stray)
    self:go("miner")
end

function steps.miner(self)
    -- The first run here that has taken ore.
    for commander, agent in Registry:iterEntities(Economy.EconomyAgent) do
        local ship = agent.job and not agent.command and PeopleManager:postOf(commander)
        local mining = ship and ship:get(Economy.Mining)
        if mining and not mining:isDone() and mining.taken > 0 then
            self.miner, self.minerAgent, self.rock, self.taken = ship, agent, agent.job.source, mining.taken
            self.minerFight = { victim = ship.id, attacker = self.playerShip.id }
            SelfDefence:run(self.minerFight, MarketplaceSystem:now())
            self:check(mining:isDone() and mining.taken == self.taken and self.minerFight.flight ~= nil,
                "a miner leaves its rock and runs, its %d t still its run's", self.taken)
            return self:go("minerRan")
        end
    end
    if self:elapsed() > STEP_S - 5 then
        self:check(false, "a miner has taken ore")
        self:finish()
    end
end

function steps.minerRan(self)
    if self.miner:get(Economy.Mining) and self:elapsed() < 20 then return end
    self:check(self.miner:get(Economy.Mining) == nil and not (self.minerAgent.badRocks or {})[self.rock],
        "its captain goes on with the ore and doesn't shun the rock")
    Nav.cancelAndRelease(self.minerFight.flight)
    self.hauler = self:spawn("Hauler", self.entry.leader, off(self.at, 1500))
    self.patrol = self:spawn("Fighter", self.entry.leader, off(self.at, 6000), Enums.CombatTask.Patrol)
    self:go("haulerReady")
end

function steps.haulerReady(self)
    -- A moment for the hauler and the patrol to be contacts.
    if self:elapsed() < 2 then return end
    self.gap = EntityPosition.Get(self.hauler):distance(EntityPosition.Get(self.playerShip))
    self:hit(self.hauler, self.tolerance + 1)
    self:check(FactionManager:defends(self.patrol, self.playerShip), "the hauler's call brings the patrol")
    local fight = SelfDefence.list[1]
    self:check(fight ~= nil and fight.flight ~= nil, "the hauler runs")
    self:go("run")
end

function steps.run(self)
    if not self:awaitFire("the patrol fires at the player", self.patrol) then return end
    self:go("away")
end

function steps.away(self)
    local gap = EntityPosition.Get(self.hauler):distance(EntityPosition.Get(self.playerShip))
    local gained = ScaleConfig:toGameUnits(1000, "starSystem")
    if gap < self.gap + gained then
        if self:elapsed() > FIRE_S then self:check(false, "the hauler gets away from the player") return self:finish() end
        return
    end
    self:check(true, "the hauler gets away from the player (%.0f s)", self:elapsed())
    self:movePlayer(off(self.at, 0, 5e7))
    self:go("over")
end

function steps.over(self)
    if #SelfDefence.list > 0 then
        if self:elapsed() > 10 then self:check(false, "the hauler's fight ends") self:finish() end
        return
    end
    if self:elapsed() < 3 then return end
    local queue = self.hauler:get(require('Modules.Navigation.Components').OrderQueue)
    self:check(queue == nil or queue:count() == 0, "the hauler's order to run ends with the fight")
    return self:finish()
end

function SelfDefenceTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    steps[self.step or "start"](self)
end

return SelfDefenceTest
