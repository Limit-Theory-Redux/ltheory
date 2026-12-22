-- The player's faction (`Modules/Player/Managers/PlayerFaction`, doc/script/player.md): starts the Galaxy
-- scenario with its history, goes to a system a faction governs, and checks that:
-- - the player can't charter without the fee, and charters at a station for it;
-- - the faction is the player's: their membership, their ship's weapons team;
-- - chartered in governed space, it swears to the governor, starts friendly with it and its traders pay
--   the governor's markets the domestic tax;
-- - it pays the liege its levy of what the player earned;
-- - a liege takes its side: a hit on the player turns the liege against the attacker too;
-- - it can declare its independence: a cold split for a faction far weaker than its liege;
-- - it goes into the save, and goes with the player through a jump; sworn again, in another system its
--   liege holds stations in it is bound to the liege's faction there;
-- - the player is told of the charter, each levy paid, a war the liege enters (as taking their side when
--   the enemy is theirs) and the independence;
-- - the docked Factions screen draws, before the charter and once sworn, and fits the window at the
--   layout's scale with the liege, its colonies and the player's faction (with LTHEORY_DOCKED_SHOTS=<dir>
--   it saves a screenshot of each).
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
local PhysicsComponents = require('Modules.Physics.Components')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Game = require('States.App.LTheoryRedux')

---@class PlayerFactionTest: LimitTheoryRedux
local PlayerFactionTest = Subclass("PlayerFactionTest", Game)

local SETTLE_FRAMES = 240
local WAIT_FRAMES = 3600
local SCREEN_FRAMES = 40
local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')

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

function PlayerFactionTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function PlayerFactionTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/factions-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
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

---The Factions screen as drawn: it fits the window at the layout's scale (the docked frame doesn't
---shrink for it), and its shot when asked for.
---@param when string
function PlayerFactionTest:screenChecks(when)
    if SHOTS then self.shotPending = when end
    local fits, w, h = DockedScreen.fits()
    Log.Info("PlayerFactionTest: the Factions screen (%s, %d factions) asks for %.0f x %.0f", when,
        #FactionManager:all(), w, h)
    self:check(fits, "the Factions screen fits the window (%s)", when)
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
        local governor = TerritoryManager:systemGovernor()
        if not self:check(governor ~= nil, "the system has a governor") then return self:finish() end
        self.own, self.other = stations(governor)
        if not self:check(self.own ~= nil and self.other ~= nil,
                "it has the governor's market and another faction's station") then
            return self:finish()
        end
        -- The station counted in the system governor's space (not a planet's), for the charter to swear there.
        TerritoryManager.stations[self.own.station.id] = nil
        -- Docked at the governor's station, for its Factions screen.
        local body = self.own.station:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        local shipBody = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        shipBody:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        self.phase, self.frames = "dock", 0
    elseif self.phase == "dock" then
        if PlayerDockingSystem.inReach == self.own.station and not PlayerDockingSystem:isDocked() then
            PlayerDockingSystem:dock()
        end
        if not PlayerDockingSystem:isDocked() then
            if self.frames > WAIT_FRAMES then
                self:check(false, "the player docks at the governor's station")
                return self:finish()
            end
            return
        end
        self:check(DockedScreen.show("Factions"), "the Factions screen opens")
        self.phase, self.frames = "independent", 0
    elseif self.phase == "independent" then
        if self.frames == SCREEN_FRAMES - 5 then self:screenChecks("independent") end
        if self.frames < SCREEN_FRAMES then return end
        if not self:charterChecks() then return self:finish() end
        self.phase, self.frames = "sworn", 0
    elseif self.phase == "sworn" then
        if self.frames == SCREEN_FRAMES - 5 then self:screenChecks("sworn") end
        if self.frames < SCREEN_FRAMES then return end
        self:swornChecks()
        PlayerDockingSystem:undock()
        -- Sworn again, for the jump: to a system its liege holds stations in, when there is one.
        local governor = TerritoryManager:systemGovernor()
        local name = governor:get(Factions.Faction):getName()
        PlayerFaction:get():add(Factions.Allegiance(governor.id, name, PlayerFaction.startLoyalty))
        self.liegeName = name
        local liegeHistory
        for _, f in ipairs(m.factions) do
            if f.alive and f.name:gsub("^the ", "") == name then liegeHistory = f.id end
        end
        for _, s in ipairs(m.systems) do
            if s.id ~= self.galaxySystem and not self.away then
                for _, h in ipairs(s.holdings) do
                    if h.faction == liegeHistory and h.stations >= 1 then self.away = s.id end
                end
            end
        end
        self.rebinds = self.away ~= nil
        self.away = self.away or m.systems[self.galaxySystem].links[1]
        DevTools:jumpTo(self.away)
        self.phase, self.frames = "away", 0
    elseif self.phase == "away" then
        if self.galaxySystem ~= self.away and self.frames < WAIT_FRAMES then return end
        if self.frames < SETTLE_FRAMES then return end
        local faction = PlayerFaction:get()
        self:check(faction ~= nil and faction.id == self.factionId, "the faction goes with the player through a jump")
        self:check(FactionManager:factionOf(PlayerManager:getPlayer()) == faction, "and the player is still its member")
        if self.rebinds then
            local liege = PlayerFaction:liege()
            self:check(liege ~= nil and liege:get(Factions.Faction):getName() == self.liegeName,
                "in a system its liege holds stations in, it is bound to the liege's faction there")
            local expected = 0.8 * PlayerFaction.startLoyalty
            self:check(liege ~= nil and math.abs(FactionManager:relation(faction, liege) - expected) < 1e-6,
                "and starts from the disposition its loyalty gives")
        else
            Log.Warn("PlayerFactionTest: no other system of the liege's to jump to; the rebinding is not checked")
        end
        self:finish()
    end
end

---The charter, and the faction it makes; whether it was chartered.
function PlayerFactionTest:charterChecks()
    local governor = TerritoryManager:systemGovernor()
    local own = self.own
    local player = PlayerManager:getPlayer()
    local account = AccountManager:accountOf(player)
    -- Without the fee.
    local balance = AccountManager:balanceOf(player)
    if balance > 0 then AccountManager:withdraw(account, balance, "test") end
    self:check(PlayerFaction:whyNot(own.station) == "not enough credits", "no charter without the fee (%s)",
        tostring(PlayerFaction:whyNot(own.station)))
    AccountManager:deposit(account, 200000, "test")

    -- The notices the faction gives, by kind: { title, text }.
    self.notices = {}
    local notify = PlayerFaction.notify
    PlayerFaction.notify = function(pf, kind, eyebrow, title, text)
        self.notices[kind] = self.notices[kind] or {}
        table.insert(self.notices[kind], { eyebrow = eyebrow, title = title, text = text or "" })
        return notify(pf, kind, eyebrow, title, text)
    end

    -- Chartered at the governor's station.
    local stationBefore = AccountManager:balanceOf(own.station)
    local faction, why = PlayerFaction:charter(own.station, "Testers' Company")
    if not self:check(faction ~= nil, "the player charters a faction (%s)", tostring(why)) then return false end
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
    local charter = self.notices.charter and self.notices.charter[1]
    self:check(charter ~= nil and charter.title == "Testers' Company" and charter.text:find("Sworn to", 1, true) ~= nil,
        "the player is told of the charter and the liege (%s)", charter and charter.text or "none")
    self:check(math.abs(FactionManager:relation(faction, governor) - 0.8 * PlayerFaction.startLoyalty) < 1e-6,
        "and starts friendly with it (%.2f)", FactionManager:relation(faction, governor))
    local base = own.market:getTax() or MarketplaceSystem.defaultTaxPercent
    self:check(MarketplaceSystem:taxPercentFor(own.market, player) == base,
        "its traders pay the governor's markets the domestic tax")
    return true
end

---What the sworn faction does: its levy, its liege's protection, its independence; the save.
function PlayerFactionTest:swornChecks()
    local governor = TerritoryManager:systemGovernor()
    local own = self.own
    local player = PlayerManager:getPlayer()
    local account = AccountManager:accountOf(player)
    local faction = PlayerFaction:get()
    local base = own.market:getTax() or MarketplaceSystem.defaultTaxPercent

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
    self:check(self.notices.levy ~= nil and #self.notices.levy == 1, "the player is told of the levy paid, once")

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
        -- At war with the attacker, a foe of the player's too: the player is told it takes their side.
        PlayerFaction:watchLiege()
        FactionManager:setRelation(faction, attackerFaction, -1)
        FactionManager:setRelation(governor, attackerFaction, -1)
        PlayerFaction:watchLiege()
        local told = self.notices.war and self.notices.war[#self.notices.war]
        self:check(told ~= nil and told.text:find("Takes your side", 1, true) ~= nil,
            "a war the liege enters against the player's enemy is told as taking their side (%s)",
            told and told.text or "none")
    end

    -- Its independence: far weaker than its liege, a cold split.
    local war = PlayerFaction:declareIndependence()
    self:check(war == false, "a faction far weaker than its liege splits coldly")
    self:check(self.notices.independence ~= nil, "the player is told of the independence")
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
