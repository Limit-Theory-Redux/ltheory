-- What lawlessness does to prices, pay and defense (#884 step L9; `MarketMakerSystem`, `PeopleManager`,
-- `SpawnerSystem`, doc/script/law.md): starts the Galaxy scenario with a history and checks that:
-- - the same station, with the same stock, asks and bids more when it is lawless than when it is safe,
--   its asks by more than its bids;
-- - the trade panel's estimate names the premium that is in the price (with LTHEORY_RISK_SHOTS=<dir>, a
--   screenshot of the panel);
-- - the same shortage pays a hauler more at a lawless station than at a safe one, and the project screen
--   names that fee;
-- - crew hired in a lawless system are paid a larger share than those hired in a safe one, for good;
-- - a faction whose stations are lawless keeps more fighters than the 3 % of its earnings pay for, and
--   one whose stations are safe spends the least;
-- - once a patrol has cleared the raiders, a raided station's level and prices fall within five minutes;
-- - a frame's part of the lawlessness pass stays under a millisecond at the 99th percentile.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Economy/RiskPricingTest
local Scenarios = require('Config.Scenarios')
local LawlessnessConfig = require('Config.Economy.LawlessnessConfig')
local Lawlessness = require('Shared.Law.Lawlessness')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Economy = require('Modules.Economy.Components')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local Items = require('Shared.Registries.Items')
local ProjectMethods = require('Modules.Projects.Managers.ProjectMethods')
local PlayerOperations = require('Modules.Player.Managers.PlayerOperations')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local MarketMakerSystem = require('Modules.Economy.Systems.MarketMakerSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local ThreatSystem = require('Modules.Factions.Systems.ThreatSystem')
local LawlessnessSystem = require('Modules.Factions.Systems.LawlessnessSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local CrewRoles = require('Shared.Definitions.CrewRoleDefs')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerTrade = require('Modules.Player.Managers.PlayerTrade')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Commodities = require('UI.HmGui.Views.Gameplay.Docked.Commodities')
local Game = require('States.App.LTheoryRedux')

---@class RiskPricingTest: LimitTheoryRedux
local RiskPricingTest = Subclass("RiskPricingTest", Game)

-- Economy seconds the economy runs before the checks, so stations hold goods to sell.
local SETTLE_S = 60
-- Economy seconds the premium has to fall in once the raiders are gone, and the sim's speed meanwhile.
local FALL_S, FALL_SPEED = 300, 4
local DOCK_FRAMES, SCREEN_FRAMES = 1800, 40
-- The defense share every faction had before it followed lawlessness.
local OLD_SHARE = 0.03
local SHOTS = os.getenv('LTHEORY_RISK_SHOTS')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
scenario.knowledge = "everything"
RiskPricingTest.autostartScenario = scenario
RiskPricingTest.autostartSeed = 7

function RiskPricingTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RiskPricingTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RiskPricingTest: FAILED: " .. what, ...)
    end
    return ok
end

function RiskPricingTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function RiskPricingTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/risk-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

function RiskPricingTest:finish()
    if self.done then return end
    self.done = true
    GameState.timeScale = 1
    Log.Info("RiskPricingTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The best price of each item among a station's own orders, by side: item id -> price.
---@param station Entity
---@return table<integer, number> asks, table<integer, number> bids
local function ownPrices(station)
    local market = station:get(Economy.Marketplace)
    local function prices(orders)
        local out = {}
        for _, order in ipairs(orders) do
            if Registry:hasEntity(order) and order:get(Economy.Ownership):getOwner() == station.id then
                local itemId = order:get(Economy.Item):getItem()
                out[itemId] = math.max(out[itemId] or 0, order:get(Economy.Price):getPrice())
            end
        end
        return out
    end
    return prices(market:getAsks()), prices(market:getBids())
end

---A station's prices when its lawlessness is `level`.
local function pricesAt(station, level)
    LawlessnessSystem.levels[station.id] = level
    MarketMakerSystem:repost(station, station:get(Economy.MarketMaker))
    return ownPrices(station)
end

---The economy's stations that make a market, by id.
local function makers()
    local out = {}
    for station in Registry:view(Economy.MarketMaker) do out[#out + 1] = station end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

---Compares two price lists: how many items cost more in `high`, how many less, and the mean rise.
local function compare(low, high)
    local up, down, sum, count = 0, 0, 0, 0
    for itemId, price in pairs(low) do
        local other = high[itemId]
        if other then
            if other > price then up = up + 1 elseif other < price then down = down + 1 end
            sum, count = sum + other / price - 1, count + 1
        end
    end
    return up, down, sum, count
end

function RiskPricingTest:prices()
    local askUp, askDown, askSum, asks = 0, 0, 0, 0
    local bidUp, bidDown, bidSum, bids = 0, 0, 0, 0
    for _, station in ipairs(makers()) do
        local safeAsks, safeBids = pricesAt(station, 0)
        local wildAsks, wildBids = pricesAt(station, 1)
        local up, down, sum, count = compare(safeAsks, wildAsks)
        askUp, askDown, askSum, asks = askUp + up, askDown + down, askSum + sum, asks + count
        up, down, sum, count = compare(safeBids, wildBids)
        bidUp, bidDown, bidSum, bids = bidUp + up, bidDown + down, bidSum + sum, bids + count
        if not self.shop then
            for itemId, ask in pairs(wildAsks) do
                if station:get(Economy.MarketMaker):getRisk("ask", itemId) >= 0.05 then
                    self.shop = { station = station, item = itemId, ask = ask }
                end
            end
        end
    end
    self:check(askUp > 0 and askDown == 0, "lawless, %d of %d goods on sale cost more and %d less", askUp, asks,
        askDown)
    self:check(bidUp > 0 and bidDown == 0, "and %d of %d wanted goods are bid higher, %d lower", bidUp, bids, bidDown)
    local askRise, bidRise = askSum / math.max(1, asks), bidSum / math.max(1, bids)
    self:check(askRise > bidRise, "the spread widens: asks up %.1f %%, bids %.1f %%", askRise * 100, bidRise * 100)
end

---The same shortage, with money enough behind it, pays a hauler more where the station is lawless.
function RiskPricingTest:haul()
    local station = makers()[1]
    local item = Items.RefinedMaterials.Steel.id
    local have = InventoryManager:count(station:get(Economy.Inventory), item)
    local data = { target = { station = station.id, item = item, quantity = have + 100 }, escrow = 1e9 }
    local task = { item = item, station = station.id, amount = 100, budget = 1e9 }
    local function fee(level)
        LawlessnessSystem.levels[station.id] = level
        return ProjectMethods.haulFee(data), PlayerOperations:haulFeeFor(task)
    end
    local safe, safeShown = fee(0)
    local wild, wildShown = fee(1)
    self:check(safe > 0 and wild > safe, "lawless, a haul pays more a unit (%d cr, %d cr safe)", wild, safe)
    self:check(safeShown == safe and wildShown == wild, "the project screen names the same fees")
end

---The estimate the trade panel draws names the premium.
function RiskPricingTest:panel()
    local shop = self.shop
    if not self:check(shop ~= nil, "a good on sale carries a premium") then return end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    local estimate = PlayerTrade:estimate(shop.station, shop.item, "buy", 1, shop.ask)
    self:check(estimate.riskPercent >= 5 and estimate.riskPercent <= LawlessnessConfig.askPremium * 100 + 5,
        "the trade panel shows the risk premium (+%.1f %%)", estimate.riskPercent)
    pricesAt(shop.station, 0)
    self:check(PlayerTrade:estimate(shop.station, shop.item, "buy", 1, shop.ask).riskPercent == 0,
        "and none at a safe station")
end

function RiskPricingTest:hazard()
    local employer = SpawnerSystem.factions[1].leader
    local rng, mean = RNG.Create(7), LawlessnessSystem.mean
    local veteran = PeopleManager:create({ rng = rng, employer = employer })
    local recruit = PeopleManager:create({ rng = rng, employer = employer })
    LawlessnessSystem.mean = 1
    local risky = PeopleManager:shareOf(veteran, "Captain")
    LawlessnessSystem.mean = 0
    local safe = PeopleManager:shareOf(recruit, "Captain")
    self:check(safe == CrewRoles.Captain.share and risky > safe,
        "hired in lawless space, a captain asks %.3f, not %.3f", risky, safe)
    self:check(PeopleManager:shareOf(veteran, "Captain") == risky, "and keeps it once the system is safe")
    LawlessnessSystem.mean = mean
    Registry:destroyEntity(veteran)
    Registry:destroyEntity(recruit)
end

function RiskPricingTest:defense()
    local entry
    for _, faction in ipairs(SpawnerSystem.factions) do
        if not FactionManager:isMarauders(faction.entity) and #faction.stations > 0 then entry = entry or faction end
    end
    if not self:check(entry ~= nil, "a faction with stations is here") then return end
    -- It earns what pays for two fighters at the old share.
    local account = AccountManager:accountOf(entry.leader)
    local wanted = 2.5 * SpawnerSystem.fighterUpkeepPerHour / OLD_SHARE
    local short = wanted / 3600 - AccountManager:earningRate(entry.leader)
    if short > 0 then AccountManager:deposit(account, short * AccountManager.earningsS, "income") end
    entry.defenseShare = OLD_SHARE
    local before = SpawnerSystem:defenseFleetOf(entry.leader, 0)
    local function weighAt(level)
        for _, station in ipairs(entry.stations) do LawlessnessSystem.levels[station.id] = level end
        for _ = 1, 60 do SpawnerSystem:weighDefense(entry) end
        return SpawnerSystem:defenseFleetOf(entry.leader, 0)
    end
    local wild = weighAt(1)
    local wildShare = entry.defenseShare
    local safe = weighAt(0)
    self:check(before >= 1 and wild > before, "lawless trade pays for %d fighters, not the old share's %d (%.1f %%)",
        wild, before, wildShare * 100)
    self:check(safe < before and entry.defenseShare < LawlessnessConfig.defenseFloor * 1.2,
        "safe trade for %d (%.1f %%)", safe, entry.defenseShare * 100)
end

---The time a frame's part of the pass takes, in milliseconds at the 99th percentile.
function RiskPricingTest:cost()
    local times = {}
    for _ = 1, 400 do
        LawlessnessSystem:begin()
        while LawlessnessSystem.passing do
            local start = TimeStamp.Now()
            LawlessnessSystem:step(LawlessnessConfig.stationsPerFrame)
            times[#times + 1] = start:getElapsed() * 1000
        end
    end
    table.sort(times)
    local p99 = times[math.max(1, math.ceil(#times * 0.99))]
    self:check(p99 < 1, "a frame's part of the pass takes %.3f ms, at the 99th percentile %.3f, at most %.3f (%d)",
        times[math.ceil(#times / 2)], p99, times[#times], #times)
end

---Raids a station's faction, and has a patrol clear every raider.
function RiskPricingTest:raidAndClear()
    local hauler
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ship = entry.entity
        if not hauler and entry.kind == "Hauler" and Registry:hasEntity(ship)
            and LiveHistory:historyFaction(ship) > 0 then
            hauler = ship
        end
    end
    if not self:check(hauler ~= nil, "a hauler to raid is here") then return self:finish() end
    for _ = 1, 2 do ThreatSystem:reportRaid(hauler) end
    LawlessnessSystem:pass()
    for _, station in ipairs(makers()) do
        if not self.raided or ThreatSystem:threatOf(station) > ThreatSystem:threatOf(self.raided) then
            self.raided = station
        end
    end
    self.high = LawlessnessSystem:levelOf(self.raided)
    self:check(self.high > LawlessnessSystem:base(), "raids raise a station's level (%.2f over %.2f)", self.high,
        LawlessnessSystem:base())
    local cleared = 0
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ship = entry.entity
        if Registry:hasEntity(ship) and FactionManager:isMarauders(FactionManager:factionOf(ship)) then
            DamageEvents:report(ship.id, hauler, 5)
            ship:get(CoreComponents.Health):setCurrentHealth(0)
            cleared = cleared + 1
        end
    end
    Log.Info("RiskPricingTest: %d raiders cleared", cleared)
    GameState.timeScale = FALL_SPEED
    self.phase, self.clearedAt = "fall", MarketplaceSystem:now()
end

function RiskPricingTest:checkFall()
    local took = MarketplaceSystem:now() - self.clearedAt
    if not Registry:hasEntity(self.raided) then
        self:check(false, "the raided station still stands")
        return self:finish()
    end
    local level, base = LawlessnessSystem:levelOf(self.raided), LawlessnessSystem:base()
    local ask, bid = Lawlessness.premiums(level)
    local wasAsk, wasBid = Lawlessness.premiums(self.high)
    if level < base + (self.high - base) * 0.6 then
        self:check(ask < wasAsk and bid < wasBid,
            "%d s after the raiders are gone its premium is down (asks +%.1f %% to +%.1f %%, level %.2f to %.2f)", took,
            (wasAsk - 1) * 100, (ask - 1) * 100, self.high, level)
        self:finish()
    elseif took > FALL_S then
        self:check(false, "the premium falls within %d s (level %.2f, %.2f before)", FALL_S, level, self.high)
        self:finish()
    end
end

---Docks at the shop and shoots its trade panel.
function RiskPricingTest:dockAndShoot()
    local station = self.shop.station
    self.frames = (self.frames or 0) + 1
    if self.phase == "dock" then
        if PlayerDockingSystem:isDocked() then
            -- Its prices are lawless again for the picture.
            pricesAt(station, 1)
            DockedScreen.show("Commodities")
            Commodities.choose(self.shop.item)
            self.phase, self.frames = "shot", 0
        elseif PlayerDockingSystem.inReach == station and not PlayerDockingSystem.docking then
            PlayerDockingSystem:dock()
        elseif self.frames > DOCK_FRAMES then
            self:check(false, "the player docks for the picture")
            self.phase = "raid"
        end
    elseif self.frames == SCREEN_FRAMES then
        self.shotPending = "panel"
    elseif self.frames > SCREEN_FRAMES * 2 then
        PlayerDockingSystem:undock()
        self.phase = "raid"
    else
        LawlessnessSystem.levels[station.id] = 1
    end
end

function RiskPricingTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    if self.phase == "dock" or self.phase == "shot" then self:dockAndShoot() end
end

function RiskPricingTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if not LiveHistory.system then return end
    local now = MarketplaceSystem:now()
    self.startedAt = self.startedAt or now
    if not self.phase then
        if now - self.startedAt < SETTLE_S then return end
        self:prices()
        self:haul()
        self:panel()
        self:hazard()
        self:defense()
        self:cost()
        if SHOTS and self.shop then
            local body = self.shop.station:get(PhysicsComponents.RigidBody):getRigidBody()
            local p, r = body:getPos(), body:getBoundingRadius()
            self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
                :setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
            self.phase = "dock"
        else
            self.phase = "raid"
        end
    elseif self.phase == "raid" then
        self:raidAndClear()
    elseif self.phase == "fall" then
        self:checkFall()
    end
end

return RiskPricingTest
