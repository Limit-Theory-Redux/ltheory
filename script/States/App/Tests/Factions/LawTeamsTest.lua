-- Whom the law's hunters and everyone's weapons take for an enemy (#884 step L3, doc/script/law.md), for an
-- independent and for a chartered player, and through a save. Starts the Galaxy scenario with its history,
-- gives the player a second, armed ship, and checks that:
-- - fire between ships of one owner or one faction is no crime, and at a neutral realm's ship is;
-- - marauders and the player's ship are each other's enemies in a line of fire, though their guns don't
--   pick that ship, a neutral realm holds its fire for it, and any faction may shoot its missiles down;
-- - a save made while the player is wanted, without the flown ship as a target (as games before the law
--   saved it), loads with that ship a target of its own team and the fleet's guns firing for the
--   fleet's team, and the realm hunts both from the first frames on, though the clock went back;
-- - once the player charters a faction sworn to the realm that wants them, the realm hunts it and its own
--   faction doesn't; a hunter's hits don't sour the two factions, so settling ends the chase;
-- - a law with a clock ahead of the world's ticks at once.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/LawTeamsTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local TerritoryManager = require('Modules.Factions.Managers.TerritoryManager')
local FactionSystem = require('Modules.Factions.Systems.FactionSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFaction = require('Modules.Player.Managers.PlayerFaction')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class LawTeamsTest: LimitTheoryRedux
local LawTeamsTest = Subclass("LawTeamsTest", Game)

local SLOT = "test-law-teams"
-- Frames run before the first checks, and after the load.
local SETTLE_FRAMES, LOADED_FRAMES = 60, 30

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
LawTeamsTest.autostartScenario = scenario
LawTeamsTest.autostartSeed = 7

function LawTeamsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("LawTeamsTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("LawTeamsTest: FAILED: " .. what, ...)
    end
    return ok
end

function LawTeamsTest:finish()
    self.phase = "done"
    os.remove(GameSave.path(SLOT))
    Log.Info("LawTeamsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function teamOfFaction(faction) return faction:get(Factions.Faction):getTeam() end

---A realm the history knows, sworn to no one, whose law is enforced and which governs the space of a station
---of its own here: its history id, entry and station.
local function pickRealm()
    for id, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and not FactionManager:isMarauders(entry.entity) and not FactionManager:liegeOf(entry.entity)
            and LawSystem:lawOfRealm(id).enforces ~= "none" then
            for _, station in ipairs(entry.stations or {}) do
                local e = station.entity or station
                if Registry:hasEntity(e) and TerritoryManager:governorOf(e) == entry.entity then return id, entry, e end
            end
        end
    end
end

---The player's armed ship besides the one they fly, and its battery.
local function fleetShip()
    local player = PlayerManager:getPlayer()
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ownership = Registry:hasEntity(entry.entity) and entry.entity:get(Economy.Ownership)
        if ownership and player and ownership:getOwner() == player.id and entry.battery then
            return entry.entity, entry.battery
        end
    end
end

---Writes a murder against the realm into the player's row.
function LawTeamsTest:makeWanted()
    LawSystem:commit({ owner = "player", lasting = true, realm = self.realm, realmId = self.entry.entity.id,
        crime = "murder", at = MarketplaceSystem:now(), system = LiveHistory.system or 0 })
end

function LawTeamsTest:checkIndependent()
    local flown, player = PlayerManager:getShip(), PlayerManager:getPlayer()
    local fighter = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = player, economy = false,
        position = SpawnerSystem:besideStation(self.station, 40) })
    local guards = {}
    for i = 1, 2 do
        guards[i] = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = self.entry.leader, economy = false,
            position = SpawnerSystem:besideStation(self.station, 40 + i) })
    end
    self:check(not LawSystem:isCrime(flown, fighter) and not LawSystem:isCrime(fighter, flown),
        "fire between the player's own ships is no crime")
    self:check(not LawSystem:isCrime(guards[1], guards[2]), "nor between two ships of a faction")
    self:check(LawSystem:isCrime(flown, guards[1]), "but at a neutral realm's ship it is")

    local flownTeam, realmTeam = FactionManager.PLAYER_TEAM, teamOfFaction(self.entry.entity)
    local marauders
    for _, faction in ipairs(FactionManager:all()) do
        if FactionManager:isMarauders(faction) then marauders = marauders or faction end
    end
    marauders = marauders or FactionManager:create({ type = Enums.FactionType.Marauders, name = "Test Marauders" })
    local raiders = teamOfFaction(marauders)
    self:check(FactionManager:teamsHostile(raiders, flownTeam) and not FactionManager:teamsEngage(raiders, flownTeam),
        "marauders shoot past the player's ship as an enemy's, and don't pick it as a target")
    self:check(not FactionManager:teamsHostile(realmTeam, flownTeam), "a neutral realm holds its fire for it")
    local shot = FactionManager:shotTeam(flownTeam)
    self:check(FactionManager:teamsEngage(raiders, shot) and FactionManager:teamsEngage(realmTeam, shot)
        and not FactionManager:teamsEngage(FactionManager.PLAYER_FLEET_TEAM, shot),
        "the factions' point defense takes the player's missiles, their fleet's doesn't (%s)", shot)
    self:check(FactionManager:shotTeam(realmTeam) == realmTeam, "another ship's missiles fly on its own team")

    self:makeWanted()
    self:check(FactionManager:teamsEngage(realmTeam, flownTeam), "the realm that wants the player picks it as a target")
    -- As a game from before the law saved it: the ship the player flies is no target.
    flown:remove(ConstructComponents.Targetable)
    self.savedAt = MarketplaceSystem:now()
end

function LawTeamsTest:checkLoaded()
    local flown = PlayerManager:getShip()
    local targetable = flown and flown:get(ConstructComponents.Targetable)
    self:check(targetable ~= nil and targetable:getTeam() == FactionManager.PLAYER_TEAM,
        "the ship the player flies is a target of its own team after the load (%s)",
        targetable and targetable:getTeam() or "none")
    local fighter, battery = fleetShip()
    if self:check(fighter ~= nil, "the player's armed ship is there after the load") then
        self:check(battery.team == FactionManager.PLAYER_FLEET_TEAM and FactionManager:teamOf(fighter) == battery.team,
            "its guns fire for the fleet's team (%s)", tostring(battery.team))
        self:check(FactionManager:teamsEngage(battery.team, teamOfFaction(self.entry.entity)),
            "and take the realm's hunters")
    end
    self:check(FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_TEAM)
        and FactionManager:hunting(self.entry.entity, FactionManager.PLAYER_FLEET_TEAM) and LawSystem.notice ~= nil,
        "the realm hunts the player soon after the load (%s)", tostring(LawSystem.notice))
end

function LawTeamsTest:checkChartered()
    local player, realm = PlayerManager:getPlayer(), self.entry.entity
    AccountManager:deposit(AccountManager:accountOf(player), 500000, "income")
    local faction, why = PlayerFaction:charter(self.station, "Test Charter")
    if not self:check(faction ~= nil, "the player charters a faction (%s)", tostring(why)) then return end
    local liege = FactionManager:liegeOf(faction)
    self:check(liege ~= nil and liege.id == realm.id, "it is sworn to the realm that wants the player")
    LawSystem:refreshHunts()
    local team = teamOfFaction(faction)
    self:check(FactionManager:hunting(realm, team), "the realm hunts the player's faction")
    self:check(not FactionManager:hunting(faction, team) and not FactionManager:teamsHostile(team, team),
        "the player's own faction doesn't hunt itself")
    local fighter, battery = fleetShip()
    self:check(fighter ~= nil and battery.team == team, "the fleet's guns fire for the faction now (%s)",
        battery and tostring(battery.team))

    local hunter = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = self.entry.leader, economy = false,
        position = SpawnerSystem:besideStation(self.station, 44) })
    local before = FactionManager:relation(faction, realm)
    FactionSystem.lastHit = {}
    FactionSystem:onHit(PlayerManager:getShip(), hunter)
    self:check(FactionManager:relation(faction, realm) == before,
        "a hunter's hit doesn't sour the two factions (%.3f)", before)
    self:check(FactionManager:engages(realm, PlayerManager:getShip()),
        "the realm's ships fight the player's while it hunts")
    LawSystem:settle(self.realm, nil)
    self:check(LawSystem:rowOf("player", self.realm) == nil
        and not FactionManager:engages(realm, PlayerManager:getShip()), "and let them go once the bounty is paid")
    FactionSystem:onHit(PlayerManager:getShip(), hunter)
    self:check(FactionManager:relation(faction, realm) < before, "a hit with no hunt on sours them (%.3f -> %.3f)",
        before, FactionManager:relation(faction, realm))

    -- The clock behind the last tick's, as an earlier save's is.
    local now = MarketplaceSystem:now()
    LawSystem.lastTick = now + 1000
    LawSystem:onPreSim(nil)
    self:check(LawSystem.lastTick == now, "the law ticks at once when the clock went back")
end

---The realm's live entry and station, by its history id (their entities are others after a load).
function LawTeamsTest:findRealm()
    if not self.realm then
        self.realm, self.entry, self.station = pickRealm()
    else
        self.entry = LiveHistory.liveOf[self.realm]
        for _, station in ipairs(self.entry and self.entry.stations or {}) do
            local e = station.entity or station
            if Registry:hasEntity(e) and TerritoryManager:governorOf(e) == self.entry.entity then self.station = e end
        end
    end
    return self:check(self.entry ~= nil and self.station ~= nil and Registry:hasEntity(self.station),
        "a realm the history knows governs a station of its own here (%s)", tostring(self.realm))
end

---Saves and loads the way the menus do, through the frame loop.
function LawTeamsTest:onInput(data)
    Game.onInput(self, data)
    if self.phase == "done" or not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    if self.phase == nil then
        if self.frames < SETTLE_FRAMES or self.loadJob or not LiveHistory.system then return end
        if not self:findRealm() then return self:finish() end
        self:checkIndependent()
        self.phase = "saving"
        if not self:check(self:saveGame(SLOT, { name = "LawTeamsTest" }), "the game starts saving") then
            return self:finish()
        end
    elseif self.phase == "saving" and not self.saveJob then
        self.phase = "loading"
        -- Ticked just before the load, on a clock past the save's.
        LawSystem.lastTick = self.savedAt + 5
        if not self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading") then
            return self:finish()
        end
    elseif self.phase == "loading" and not self.loadJob then
        if not self:check(self.loadError == nil, "the save loads (%s)", tostring(self.loadError)) then
            return self:finish()
        end
        self.phase, self.frames = "loaded", 0
    elseif self.phase == "loaded" and self.frames >= LOADED_FRAMES then
        if not self:findRealm() then return self:finish() end
        self:checkLoaded()
        self:checkChartered()
        self:finish()
    end
end

return LawTeamsTest
