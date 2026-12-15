-- Allegiance in a running game (`Shared/History/Seeder`, `Modules/Factions`, doc/script/factions.md):
-- starts the Galaxy scenario with its history and, in a system where a sub-faction and its liege both
-- hold stations (jumping to one when the start has none), checks that:
-- - each live faction of the history's carries its allegiance: its liege's live faction when that is
--   here, else its liege's name, and its loyalty;
-- - a sub-faction and its liege at peace start from a disposition its loyalty gives;
-- - the system's governor is the history's owner of it, and every planet a governor has is another
--   faction;
-- - a trader of a sub-faction pays its liege's markets the domestic tax, one of another realm the
--   foreign;
-- - in space another faction governs, the governor's levy of a market's tax goes to it;
-- - the territory and the allegiances go into the save.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Strategy/LiveAllegianceTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local TerritoryManager = require('Modules.Factions.Managers.TerritoryManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SaveGame = require('Core.Save.SaveGame')
local DevTools = require('Shared.Tools.DevTools')
local Seeder = require('Shared.History.Seeder')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local Genesis = require('Modules.History.Managers.Genesis')
local Game = require('States.App.LTheoryRedux')

---@class LiveAllegianceTest: LimitTheoryRedux
local LiveAllegianceTest = Subclass("LiveAllegianceTest", Game)

local SETTLE_FRAMES = 240

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 600
-- A galaxy large enough for factions to charter sub-factions.
scenario.galaxySettings = { count = 100 }
scenario.economyDensity = 1
scenario.knowledge = "everything"
LiveAllegianceTest.autostartScenario = scenario
LiveAllegianceTest.autostartSeed = 7

function LiveAllegianceTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("LiveAllegianceTest: FAILED: " .. what, ...)
    end
    return ok
end

function LiveAllegianceTest:finish()
    Log.Info("LiveAllegianceTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function model() return Genesis.last and Genesis.last.model end

---A system where a sub-faction and its liege both hold stations, the most developed such; nil if none.
local function swornSystem(m)
    local best, bestStations
    for _, s in ipairs(m.systems) do
        local held = {}
        for _, h in ipairs(s.holdings) do if h.stations >= 1 then held[h.faction] = true end end
        for _, h in ipairs(s.holdings) do
            local f = m.factions[h.faction]
            local sworn = held[h.faction] and f.alive and f.liege and held[f.liege]
            if sworn and (not best or s.stations > bestStations) then
                best, bestStations = s, s.stations
            end
        end
    end
    return best
end

function LiveAllegianceTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local m = model()
    if not self:check(m ~= nil, "the game has a history") then return self:finish() end
    local here = m.systems[self.galaxySystem]
    if not self.jumped then
        self.jumped = true
        local sworn = swornSystem(m)
        if sworn and sworn ~= here then
            Log.Info("LiveAllegianceTest: jumping to %s, where a sub-faction and its liege hold stations", sworn.name)
            DevTools:jumpTo(sworn.id)
            self.frames = 0
            return
        end
    end
    self:checkAllegiances(m, here)
    self:checkTerritory(m, here)
    self:checkTaxes()
    self:checkSave()
    self:finish()
end

function LiveAllegianceTest:checkAllegiances(m, here)
    local sworn, linked = 0, 0
    for id, entry in pairs(LiveHistory.liveOf) do
        linked = linked + 1
        local f = m.factions[id]
        local allegiance = entry.entity:get(Factions.Allegiance)
        local liege = f and f.liege and m.factions[f.liege]
        if liege and liege.alive then
            sworn = sworn + 1
            if self:check(allegiance ~= nil, "%s, sworn in the history, has an allegiance", f.name) then
                local liegeEntry = LiveHistory.liveOf[liege.id]
                if liegeEntry then
                    self:check(allegiance:getLiege() == liegeEntry.entity.id, "%s's liege is its liege's live faction",
                        f.name)
                    self:check(FactionManager:sameRealm(entry.entity, liegeEntry.entity), "they are one realm")
                    if not m:atWar(f.id, liege.id) then
                        local d = Seeder.disposition(m, f.id, liege.id)
                        self:check(math.abs(FactionManager:relation(entry.entity, liegeEntry.entity) - d) < 0.05,
                            "%s starts from the disposition its loyalty gives (%.2f, loyalty %.2f)", f.name, d,
                            f.loyalty)
                    end
                end
                self:check(allegiance:getLiegeName() ~= nil, "it keeps its liege's name")
                self:check(math.abs(allegiance:getLoyalty() - f.loyalty) < 1e-9, "its loyalty is the history's (%.2f)",
                    allegiance:getLoyalty())
            end
        else
            self:check(allegiance == nil, "%s, sworn to no one, has no allegiance", f and f.name or "?")
        end
    end
    Log.Info("LiveAllegianceTest: %d linked factions here, %d sworn", linked, sworn)
    self:check(sworn > 0, "a sub-faction is here to check (%d)", sworn)
    self:check(linked > 0, "the system's factions are the history's (%d)", linked)
end

function LiveAllegianceTest:checkTerritory(m, here)
    local owner = here and here.owner and LiveHistory.liveOf[here.owner]
    local governor = TerritoryManager:systemGovernor()
    if owner then
        self:check(governor == owner.entity, "the system's governor is the history's owner of it")
    else
        self:check(governor == nil, "a system no one owns has no governor")
    end
    local planets = 0
    for _, factionId in pairs(TerritoryManager.planets) do
        planets = planets + 1
        self:check(factionId ~= (governor and governor.id), "a planet's governor is another than the system's")
    end
    Log.Info("LiveAllegianceTest: %d planets with a governor of their own", planets)
end

---A station of the system with a market, and its faction.
local function marketStation()
    for _, marketplace in Registry:view(Economy.Marketplace) do
        local station = Registry:getEntityById(marketplace:getEntityId())
        local faction = station and FactionManager:factionOf(station)
        if faction then return station, faction, marketplace end
    end
end

function LiveAllegianceTest:checkTaxes()
    local station, faction, marketplace = marketStation()
    if not self:check(station ~= nil, "the system has a market") then return end
    local base = marketplace:getTax() or MarketplaceSystem.defaultTaxPercent
    -- A sub-faction sworn to the station's faction, and a faction of another realm.
    local sub = FactionManager:create({ type = Enums.FactionType.Kingdom, name = "Testvassal", seed = 1 })
    sub:add(Factions.Allegiance(faction.id, "liege", 0.9))
    local stranger = FactionManager:create({ type = Enums.FactionType.Kingdom, name = "Teststranger", seed = 2 })
    local vassalTrader = FactionManager:createMember(sub, "vassal trader", 1e6)
    local strangerTrader = FactionManager:createMember(stranger, "stranger trader", 1e6)
    self:check(MarketplaceSystem:taxPercentFor(marketplace, vassalTrader) == base,
        "a sub-faction's trader pays its liege's market the domestic tax (%.2f%%)", base)
    local foreign = base * MarketplaceSystem.foreignTaxFactor
    self:check(MarketplaceSystem:taxPercentFor(marketplace, strangerTrader) == foreign,
        "one of another realm pays the foreign tax")

    -- The levy: an empire governs the space the station is in.
    local saved = { system = TerritoryManager.system, station = TerritoryManager.stations[station.id] }
    local empire = FactionManager:create({ type = Enums.FactionType.Empire, name = "Testempire", seed = 3 })
    FactionManager:setBaseline(empire, faction, 0.3)
    FactionManager:setRelation(empire, faction, 0.3)
    TerritoryManager.stations[station.id] = nil
    TerritoryManager:setSystemGovernor(empire)
    local value = 1e5
    local tax = math.floor(value * MarketplaceSystem:taxPercentFor(marketplace, strangerTrader) / 100)
    local levy = TerritoryManager:levyOf(empire)
    local before = { trader = AccountManager:balanceOf(strangerTrader), empire = AccountManager:balanceOf(empire),
        station = AccountManager:balanceOf(station) }
    MarketplaceSystem:levyTax(marketplace, strangerTrader, value)
    local toEmpire = AccountManager:balanceOf(empire) - before.empire
    local toStation = AccountManager:balanceOf(station) - before.station
    self:check(levy == 0.3, "an empire's levy is its kind of state's (%.2f)", levy)
    self:check(math.abs(toEmpire - tax * levy) <= 1, "the governor takes its levy of the tax (%d of %d)", toEmpire, tax)
    self:check(math.abs(toEmpire + toStation - tax) <= 2, "the station the rest (%d)", toStation)
    self:check(math.abs(before.trader - AccountManager:balanceOf(strangerTrader) - tax) <= 2,
        "the trader pays the tax once")
    -- A station of the governor's own faction pays it none.
    local share = MarketplaceSystem:levyFor(station)
    TerritoryManager:setSystemGovernor(faction)
    self:check(share > 0 and MarketplaceSystem:levyFor(station) == 0, "a governor takes no levy of its own markets")
    TerritoryManager.system, TerritoryManager.stations[station.id] = saved.system, saved.station
end

function LiveAllegianceTest:checkSave()
    SaveGame.loadSchemas()
    local path = string.format("%s/live-allegiance-test.save", os.getenv("TMPDIR") or "/tmp")
    SaveGame.save(path)
    local save, err = SaveGame.read(path)
    os.remove(path)
    if not self:check(save ~= nil, "the save reads back (%s)", tostring(err)) then return end
    local territory = SaveGame.sectionData(save, "factions.territory")
    self:check(territory ~= nil and (territory.system ~= nil) == (TerritoryManager.system ~= nil),
        "the territory goes into the save")
end

return LiveAllegianceTest
