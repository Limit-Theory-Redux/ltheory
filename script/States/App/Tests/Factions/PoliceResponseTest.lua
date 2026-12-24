-- Police and fines (#884 step L3, `LawSystem`'s response, doc/script/law.md): starts the Galaxy scenario
-- with a history, near a station of a realm the history knows (a guild's, whose law covers its stations
-- and the ships by them, when there is one), with a hauler and a patrol of that realm beside it, and
-- checks that:
-- - before any crime the patrol leaves the player alone;
-- - the player's hits on the hauler bring a fine, which its stations ask for on docking (a due at
--   its sum there), and no hunt;
-- - destroying the hauler brings a bounty past `wantedBounty`: the realm hunts the player (the
--   owner-level override), the HUD says "Wanted by ...", the patrol engages the player's ship, a
--   hunter's fire is no crime and the player's fire back is, and the realm's stations take no bounty;
-- - paying the bounty off outside the realm, at its `payoffFactor`, takes those credits and clears the
--   books, the hunt and the notice, and the patrol lets the player go.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/PoliceResponseTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Factions = require('Modules.Factions.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Reputation = require('Modules.Factions.Managers.Reputation')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local SelfDefence = require('Modules.Factions.Systems.SelfDefenceSystem')
local LawLedger = require('Shared.Law.LawLedger')
local Game = require('States.App.LTheoryRedux')

local PoliceResponseTest = Subclass("PoliceResponseTest", Game)

local STEP_S = 120
-- Seconds the patrol has to engage the wanted player, and to let them go once they paid: it came to the
-- hauler's help, and that fight lasts `calmS` after the player's last hit, paid or not.
local ENGAGE_S, RELEASE_S = 40, SelfDefence.calmS + 20
-- Seconds the patrol is watched leaving a player who has done nothing.
local CALM_S = 10

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
PoliceResponseTest.autostartScenario = scenario
PoliceResponseTest.autostartSeed = 7

function PoliceResponseTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("PoliceResponseTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PoliceResponseTest: FAILED: " .. what, ...)
    end
    return ok
end

function PoliceResponseTest:finish()
    self.done = true
    Log.Info("PoliceResponseTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PoliceResponseTest:go(step)
    Log.Info("PoliceResponseTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function PoliceResponseTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

---A live station of a faction's entry.
local function stationOf(entry)
    for _, station in ipairs(entry.stations or {}) do
        local e = station.entity or station
        if Registry:hasEntity(e) then return e end
    end
end

---A realm the history knows, sworn to no one and not marauders, with a station here and a law that
---covers the ships by it: a guild's first. Its history id, entry and station.
local function pickRealm()
    local best
    for id, entry in pairs(LiveHistory.liveOf) do
        local station = entry.entity and stationOf(entry)
        if station and not FactionManager:isMarauders(entry.entity) and not FactionManager:liegeOf(entry.entity) then
            local enforces = LawSystem:lawOfRealm(id).enforces
            if enforces == "stations" then return id, entry, station end
            if enforces == "realm" and not best then best = { id, entry, station } end
        end
    end
    if best then return best[1], best[2], best[3] end
end

---A live station outside the realm, or nil.
local function outsideStation(realm)
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local e = station.entity or station
        if Registry:hasEntity(e) then
            local _, _, key = Reputation:realmOf(e)
            if key ~= realm then return e end
        end
    end
end

local function near(at, dx, dy)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"), at.y + ScaleConfig:toGameUnits(dy or 0, "starSystem"), at.z)
end

function PoliceResponseTest:hit(times)
    for _ = 1, times do DamageEvents:report(self.victim.id, self.playerShip, 5) end
end

function PoliceResponseTest:patrolTarget()
    local agent = Registry:hasEntity(self.patrol) and self.patrol:get(Factions.CombatAgent)
    return agent and agent.target
end

function PoliceResponseTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "start"
    if step == "start" then
        if not LiveHistory.system or not LiveHistory:model() then return end
        local realm, entry, station = pickRealm()
        if not self:check(realm ~= nil, "a realm the history knows with a station here (%s)", tostring(realm)) then
            return self:finish()
        end
        self.realm, self.entry, self.station = realm, entry, station
        self.law = LawSystem:lawOfRealm(realm)
        local at = EntityPosition.Get(station)
        self.victim = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = entry.leader, economy = false,
            position = near(at, 2000) })
        self.patrol = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = entry.leader, economy = false,
            position = near(at, 2000, 1500) })
        self.patrol:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { near(at, 2000, 1500), near(at, -2000, 1500) }))
        local victimAt = EntityPosition.Get(self.victim)
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(near(victimAt, 300))
        -- A ship that lasts while the patrol fires on it, and the credits to pay off the bounty.
        local health = self.playerShip:get(CoreComponents.Health)
        health:setMaxHealth(1e7)
        health:setCurrentHealth(1e7)
        AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), 100000, "income")
        Log.Info("PoliceResponseTest: realm %d (%s law, enforces %s), station %s, patrol %s, victim %s", realm,
            tostring(self.law.kind), self.law.enforces, tostring(station), tostring(self.patrol), tostring(self.victim))
        self:check(FactionManager:teamOf(self.playerShip) == FactionManager.PLAYER_TEAM
            and self.playerShip:get(require('Modules.Constructs.Components').Targetable) ~= nil,
            "the ship the independent player flies is a target of its own team (%s)", tostring(FactionManager:teamOf(self.playerShip)))
        self:go("calm")
    elseif step == "calm" then
        if self:elapsed() < CALM_S then
            if self:patrolTarget() == self.playerShip.id then
                self:check(false, "the patrol leaves a player who has done nothing alone")
                return self:finish()
            end
            return
        end
        self:check(true, "the patrol leaves a player who has done nothing alone (%d s)", CALM_S)
        self:check(not FactionManager:teamsHostile(FactionManager:teamOf(self.patrol), FactionManager.PLAYER_TEAM),
            "the patrol's guns don't take the player's ship")
        self:hit(self.law.toleranceHits + 1)
        self:go("fined")
    elseif step == "fined" then
        if self:elapsed() < self.law.reportDelayS + 1 then return end
        local row = LawSystem:rowOf("player", self.realm)
        local status = LawLedger.status(row, self.law)
        self:check(row ~= nil and row.fine == self.law.crimes.assault.fine and status == "fined",
            "the assault on the hauler brings a fine (%s, %s)", row and row.fine or "none", status)
        self:check(not FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_TEAM) and LawSystem.notice == nil,
            "a fine is no hunt, and the HUD says nothing")
        local dues = LawSystem:duesAt(self.station)
        self:check(#dues == 1 and dues[1].factor == 1 and dues[1].credits == (row and row.fine or -1),
            "its station asks for the fine on docking, at its sum (%s)", dues[1] and dues[1].credits or "none")
        self:hit(1)
        self.victim:get(CoreComponents.Health):setCurrentHealth(0)
        self:go("wanted")
    elseif step == "wanted" then
        local row = LawSystem:rowOf("player", self.realm)
        if not (row and row.bounty > 0) then return end
        local status = LawLedger.status(row, self.law)
        self:check(status == "wanted" and row.bounty >= self.law.wantedBounty,
            "destroying the hauler brings a bounty past %d (%d, %s)", self.law.wantedBounty, math.floor(row.bounty), status)
        self:check(FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_TEAM)
            and FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_FLEET_TEAM),
            "the realm hunts the player's ships")
        self:check(FactionManager:teamsHostile(FactionManager:teamOf(self.patrol), FactionManager.PLAYER_TEAM),
            "the patrol's guns take the player's ship now")
        self:check(LawSystem.notice ~= nil and LawSystem.notice:find("^Wanted by") ~= nil,
            "the HUD says it (%s)", tostring(LawSystem.notice))
        self:check(not LawSystem:isCrime(self.patrol, self.playerShip) and LawSystem:isCrime(self.playerShip, self.patrol),
            "a hunter's fire is no crime, and the player's fire back is")
        self:check(#LawSystem:duesAt(self.station) == 0, "the realm's own stations take no bounty")
        self:go("engage")
    elseif step == "engage" then
        if self:patrolTarget() ~= self.playerShip.id then
            if self:elapsed() > ENGAGE_S then
                self:check(false, "the patrol engages the wanted player within %d s (target %s)", ENGAGE_S,
                    tostring(self:patrolTarget()))
                return self:finish()
            end
            return
        end
        self:check(true, "the patrol engages the wanted player (%.0f s)", self:elapsed())
        local outside = outsideStation(self.realm)
        local row = LawSystem:rowOf("player", self.realm)
        local owed = math.floor((row.fine + row.bounty) * self.law.payoffFactor + 0.5)
        local before = PlayerManager:credits()
        local paid, why = LawSystem:settle(self.realm, outside)
        self:check(paid == owed, "the bounty is paid off outside the realm at ×%.1f (%s of %d, %s; at %s)",
            self.law.payoffFactor, tostring(paid), owed, tostring(why), tostring(outside))
        self:check(math.abs(before - PlayerManager:credits() - owed) < 1, "it takes those credits (%d -> %d)",
            math.floor(before), math.floor(PlayerManager:credits()))
        self:check(LawSystem:rowOf("player", self.realm) == nil and LawSystem.notice == nil
            and not FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_TEAM),
            "the books, the hunt and the notice are clear")
        self:go("release")
    elseif step == "release" then
        if self:patrolTarget() == self.playerShip.id then
            if self:elapsed() > RELEASE_S then
                self:check(false, "the patrol lets the player go within %d s", RELEASE_S)
                return self:finish()
            end
            return
        end
        self:check(true, "the patrol lets the player go (%.0f s)", self:elapsed())
        return self:finish()
    end
end

return PoliceResponseTest
