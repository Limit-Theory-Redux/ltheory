-- The player's faction (`Modules/Player/Managers/PlayerFaction`, doc/script/player.md): starts the Galaxy
-- scenario with its history, goes to a system a faction governs, and checks that:
-- - the player can't charter without the fee, and charters at a station for it;
-- - the faction is the player's: their membership, their ship's weapons team;
-- - chartered in governed space, it swears to the governor, starts friendly with it and its traders pay
--   the governor's markets the domestic tax;
-- - it pays the liege its levy of what the player earned;
-- - a liege takes its side: a hit on the player turns the liege against the attacker too;
-- - it can declare its independence: a cold split for a faction far weaker than its liege;
-- - it goes into the save, and goes with the player through a jump.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Player/PlayerFactionTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local TerritoryManager = require('Modules.Factions.Managers.TerritoryManager')
local FactionSystem = require('Modules.Factions.Systems.FactionSystem')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFaction = require('Modules.Player.Managers.PlayerFaction')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local SaveGame = require('Core.Save.SaveGame')
local DevTools = require('Shared.Tools.DevTools')
local Genesis = require('Modules.History.Managers.Genesis')
local Game = require('States.App.LTheoryRedux')

---@class PlayerFactionTest: LimitTheoryRedux
local PlayerFactionTest = Subclass("PlayerFactionTest", Game)

local SETTLE_FRAMES = 240
local WAIT_FRAMES = 3600

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 600
scenario.galaxySettings = { count = 100 }
scenario.economyDensity = 1
scenario.knowledge = "everything"
PlayerFactionTest.autostartScenario = scenario
PlayerFactionTest.autostartSeed = 7

function PlayerFactionTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PlayerFactionTest: FAILED: " .. what, ...)
    end
    return ok
end

function PlayerFactionTest:finish()
    Log.Info("PlayerFactionTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The most developed system a faction governs with another faction's stations in it too.
local function governedSystem(m)
    local best, bestStations
    for _, s in ipairs(m.systems) do
        local held = 0
        for _, h in ipairs(s.holdings) do if h.stations >= 1 then held = held + 1 end end
        if s.owner and held >= 2 and (not best or s.stations > bestStations) then best, bestStations = s, s.stations end
    end
    return best
end

---A station of `faction` with a market, and one of another faction.
local function stations(governor)
    local own, other
    for _, marketplace in Registry:view(Economy.Marketplace) do
        local station = Registry:getEntityById(marketplace:getEntityId())
        local faction = station and FactionManager:factionOf(station)
        if faction == governor and not own then own = { station = station, market = marketplace } end
        if faction and faction ~= governor and not other then other = { station = station, faction = faction } end
    end
    return own, other
end

function PlayerFactionTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local m = Genesis.last and Genesis.last.model
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        if not self:check(m ~= nil, "the game has a history") then return self:finish() end
        local target = governedSystem(m)
        self.phase, self.frames = "arrive", 0
        if target and target.id ~= self.galaxySystem then
            Log.Info("PlayerFactionTest: jumping to %s, governed and shared", target.name)
            DevTools:jumpTo(target.id)
        end
    elseif self.phase == "arrive" then
        if self.frames < SETTLE_FRAMES then return end
        self:charterChecks()
        self.away = m.systems[self.galaxySystem].links[1]
        DevTools:jumpTo(self.away)
        self.phase, self.frames = "away", 0
    elseif self.phase == "away" then
        if self.galaxySystem ~= self.away and self.frames < WAIT_FRAMES then return end
        if self.frames < SETTLE_FRAMES then return end
        local faction = PlayerFaction:get()
        self:check(faction ~= nil and faction.id == self.factionId, "the faction goes with the player through a jump")
        self:check(FactionManager:factionOf(PlayerManager:getPlayer()) == faction, "and the player is still its member")
        self:finish()
    end
end

function PlayerFactionTest:charterChecks()
    local governor = TerritoryManager:systemGovernor()
    if not self:check(governor ~= nil, "the system has a governor") then return end
    local own, other = stations(governor)
    if not self:check(own ~= nil and other ~= nil, "it has the governor's market and another faction's station") then
        return
    end
    local player = PlayerManager:getPlayer()
    local account = AccountManager:accountOf(player)
    -- Without the fee.
    local balance = AccountManager:balanceOf(player)
    if balance > 0 then AccountManager:withdraw(account, balance, "test") end
    self:check(PlayerFaction:whyNot(own.station) == "not enough credits", "no charter without the fee (%s)",
        tostring(PlayerFaction:whyNot(own.station)))
    AccountManager:deposit(account, 200000, "test")

    -- Chartered at the governor's station.
    TerritoryManager.stations[own.station.id] = nil
    local stationBefore = AccountManager:balanceOf(own.station)
    local faction, why = PlayerFaction:charter(own.station, "Testers' Company")
    if not self:check(faction ~= nil, "the player charters a faction (%s)", tostring(why)) then return end
    self.factionId = faction.id
    self:check(AccountManager:balanceOf(own.station) - stationBefore == PlayerFaction.charterFee,
        "the fee goes to the station")
    self:check(FactionManager:factionOf(player) == faction, "the player is its member")
    self:check(FactionManager:factionOf(self.playerShip) == faction, "their ship is its")
    local targetable = self.playerShip:get(ConstructComponents.Targetable)
    self:check(targetable and targetable:getTeam() == faction:get(Factions.Faction):getTeam(),
        "their ship fights for it (%s)", targetable and tostring(targetable:getTeam()) or "no team")
    self:check(PlayerFaction:whyNot(own.station) == "you have a faction", "one faction only")

    -- Sworn to the governor.
    self:check(PlayerFaction:liege() == governor, "chartered in governed space, it swears to the governor")
    self:check(math.abs(FactionManager:relation(faction, governor) - 0.8 * PlayerFaction.startLoyalty) < 1e-6,
        "and starts friendly with it (%.2f)", FactionManager:relation(faction, governor))
    local base = own.market:getTax() or MarketplaceSystem.defaultTaxPercent
    self:check(MarketplaceSystem:taxPercentFor(own.market, player) == base,
        "its traders pay the governor's markets the domestic tax")

    -- The levy of what the player earned.
    local now = MarketplaceSystem:now()
    PlayerFaction.lastBalance = AccountManager:balanceOf(player)
    AccountManager:deposit(account, 10000, "test")
    local liegeBefore = AccountManager:balanceOf(governor)
    local paid = PlayerFaction:payLevy(now)
    local levy = TerritoryManager:levyOf(governor)
    self:check(math.abs(paid - 10000 * levy) <= 1 and AccountManager:balanceOf(governor) - liegeBefore == paid,
        "it pays the liege its levy of what the player earned (%d at %.2f)", paid, levy)
    self:check(PlayerFaction:payLevy(now) == 0, "nothing more until the player earns more")

    -- The liege takes its side.
    local attacker
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local f = Registry:hasEntity(entry.entity) and FactionManager:factionOf(entry.entity)
        if f and f ~= governor and f ~= faction then attacker = entry.entity break end
    end
    if self:check(attacker ~= nil, "another faction's ship to hit the player") then
        local attackerFaction = FactionManager:factionOf(attacker)
        local before = FactionManager:relation(governor, attackerFaction)
        FactionSystem.lastHit = {}
        FactionSystem:onHit(self.playerShip, attacker)
        local after = FactionManager:relation(governor, attackerFaction)
        self:check(after < before - 1e-6, "a hit on the player turns its liege against the attacker (%.3f -> %.3f)",
            before, after)
    end

    -- Its independence: far weaker than its liege, a cold split.
    local war = PlayerFaction:declareIndependence()
    self:check(war == false, "a faction far weaker than its liege splits coldly")
    self:check(faction:get(Factions.Allegiance) == nil and PlayerFaction:liege() == nil, "it is sworn to no one")
    self:check(math.abs(FactionManager:relation(faction, governor) + 0.1) < 1e-6
        and not FactionManager:isHostile(faction, governor), "the split is cold, not war")
    self:check(MarketplaceSystem:taxPercentFor(own.market, player) == base * MarketplaceSystem.foreignTaxFactor,
        "it pays the foreign tax now")

    -- The save.
    SaveGame.loadSchemas()
    local path = string.format("%s/player-faction-test.save", os.getenv("TMPDIR") or "/tmp")
    SaveGame.save(path)
    local save, err = SaveGame.read(path)
    os.remove(path)
    if self:check(save ~= nil, "the save reads back (%s)", tostring(err)) then
        self:check(SaveGame.sectionData(save, "player.faction") ~= nil, "the player's faction goes into the save")
    end
end

return PlayerFactionTest
