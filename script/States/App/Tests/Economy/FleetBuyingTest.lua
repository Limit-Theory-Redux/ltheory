-- Checks how a faction buys ships for unfilled work (`SpawnerSystem:upkeepFleets`) in a system with a
-- shipyard: with no hull built at the yard it buys a ship from outside at `shipCost` (a yard starved of
-- the ore its miners bring would otherwise never get the miners that feed it); with a hull built it buys
-- that hull at the yard's asking price, paid to the yard. It buys for the work furthest over its own
-- `fleetDemand` (trade's lower than mining's), of a kind it has fewer than `maxFleetPerKind` of: a hauler
-- when its miners are at the cap. It buys nothing for work under `fleetDemand`, with every wanted kind
-- at the cap, or without the credits. The job board's unfilled work is set by the test.
-- Hull classes (`HullClasses`): every kind is built from a hull its class's drydock at the shipyard makes,
-- the classes' weights grow with their size, and a frigate's hull is a medium hull, bought at its ask.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/FleetBuyingTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Nav = require("Modules.Navigation")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local EconomySystems = require("Modules.Economy.Systems")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Items = require("Shared.Registries.Items")
local HullClasses = require("Shared.Economy.HullClasses")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

---@class EconomyFleetBuyingTest: Application
local FleetBuyingTest = Subclass("EconomyFleetBuyingTest", Application)

function FleetBuyingTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyFleetBuyingTest: " .. what .. " failed", ...)
    end
end

---The spawner's ships of `kind`.
local function count(kind)
    local n = 0
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        if ship.kind == kind and Registry:hasEntity(ship.entity) then n = n + 1 end
    end
    return n
end

---One round of the factions' fleet buying, now.
local function upkeep()
    SpawnerSystem.nextFleetAt = -math.huge
    SpawnerSystem:upkeepFleets()
end

function FleetBuyingTest:onInit()
    self.passed, self.failed = 0, 0
    -- Every round here is one frame: no waiting for hulls made over frames.
    SpawnerSystem.designsReady = function() return true end
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    self.constructs = ConstructManager(Registry, self.world)
    SpawnerSystem:attach(self.world, self.constructs, { weaponCombat = WeaponCombatSystem(self.world) })

    local _, leader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Empire, name = "Test Empire", seed = 1 })
    local yard = SpawnerSystem:spawnStation({
        kind = "Shipyard", position = Position(0, 0, 0), owner = leader, seed = 1,
    })
    -- The shipyard's template stock may hold no hull; the test decides.
    local hullId = Items.Constructs["ShipHull,Solo"].id
    local inventory = yard:get(Economy.Inventory)
    local held = InventoryManager:count(inventory, hullId)
    if held > 0 then InventoryManager:remove(inventory, hullId, held) end

    -- The job board's unfilled work, set here: mining only.
    local board = EconomySystems.JobBoard
    local unfilled = { trade = 0, mining = 0 }
    local realUnfilled = board.unfilledValue
    board.unfilledValue = function(_, kind) return unfilled[kind] or 0 end

    local cost = SpawnerSystem.shipCost
    local stats = SpawnerSystem.fleetStats

    -- Work under the threshold buys nothing.
    local demand = SpawnerSystem.fleetDemand
    unfilled.mining, unfilled.trade = demand.mining - 1, demand.trade - 1
    local before = AccountManager:balanceOf(leader)
    upkeep()
    self:check(count("Miner") == 0 and count("Hauler") == 0 and AccountManager:balanceOf(leader) == before,
        "work under fleetDemand buys no ship (%d miners, %d haulers)", count("Miner"), count("Hauler"))
    unfilled.trade = 0

    -- No hull built: a miner from outside, at shipCost; the yard is not paid.
    unfilled.mining = demand.mining * 3
    before = AccountManager:balanceOf(leader)
    local yardBefore = AccountManager:balanceOf(yard)
    upkeep()
    self:check(count("Miner") == 1, "an empty yard: a miner is bought (%d)", count("Miner"))
    self:check(AccountManager:balanceOf(leader) == before - cost, "it costs shipCost (%d, paid %d)", cost,
        before - AccountManager:balanceOf(leader))
    self:check(AccountManager:balanceOf(yard) == yardBefore, "the yard is not paid for it")
    self:check(stats.imported == 1, "it counts as bought from outside (%d)", stats.imported)

    -- A hull built: the faction buys it, at the yard's asking price, paid to the yard.
    InventoryManager:add(inventory, hullId, 1)
    local ask = EconomySystems.Marketplace:getSuggestedAskPrice(yard, hullId)
    before, yardBefore = AccountManager:balanceOf(leader), AccountManager:balanceOf(yard)
    upkeep()
    self:check(count("Miner") == 2, "a built hull: a miner is bought (%d)", count("Miner"))
    self:check(InventoryManager:count(inventory, hullId) == 0, "the yard's hull is used up")
    self:check(AccountManager:balanceOf(leader) == before - ask, "it costs the yard's ask (%d, paid %d)", ask,
        before - AccountManager:balanceOf(leader))
    self:check(AccountManager:balanceOf(yard) == yardBefore + ask, "the yard is paid its ask")
    self:check(stats.imported == 1, "the yard's hull is not counted as from outside (%d)", stats.imported)

    -- Trade further over its threshold than mining: a hauler, though mining's credits are higher.
    unfilled.mining, unfilled.trade = demand.mining * 1.1, demand.trade * 1.5
    upkeep()
    self:check(count("Hauler") == 1 and count("Miner") == 2, "trade further over its threshold buys a hauler (%d)",
        count("Hauler"))

    -- Miners at the kind's cap: no miner, but a hauler for the trade over its threshold.
    local cap = SpawnerSystem.maxFleetPerKind
    SpawnerSystem.maxFleetPerKind = 2
    unfilled.mining, unfilled.trade = demand.mining * 3, demand.trade * 1.1
    upkeep()
    self:check(count("Miner") == 2 and count("Hauler") == 2, "with miners at the cap a hauler is bought (%d miners, "
        .. "%d haulers)", count("Miner"), count("Hauler"))
    -- Every wanted kind at the cap: nothing, and the round is counted.
    local capped = stats.capped
    upkeep()
    self:check(count("Miner") == 2 and count("Hauler") == 2 and stats.capped == capped + 1,
        "with every wanted kind at the cap no ship is bought (%d miners, %d haulers)", count("Miner"), count("Hauler"))
    SpawnerSystem.maxFleetPerKind = cap

    -- Without the credits, nothing.
    AccountManager:withdraw(AccountManager:accountOf(leader), AccountManager:balanceOf(leader) - (cost - 1), "test")
    local noMoney = stats.noMoney
    upkeep()
    self:check(count("Miner") == 2 and stats.noMoney == noMoney + 1, "under shipCost no miner is bought (%d)",
        count("Miner"))
    self:check(stats.imported == 3, "two haulers and a miner came from outside (%d)", stats.imported)

    -- A station pays its realm part of what it holds above its starting money.
    unfilled.mining, unfilled.trade = 0, 0
    local over = AccountManager:balanceOf(yard) - require("Shared.Definitions.StationEconomyDefs").Shipyard.credits
    local due = math.floor(over * SpawnerSystem.surplusPerMinute * SpawnerSystem.fleetIntervalS / 60)
    before = AccountManager:balanceOf(leader)
    upkeep()
    self:check(due > 0 and AccountManager:balanceOf(leader) == before + due,
        "the yard pays its realm part of what it holds over its start (%d of %d, %d paid)", due, over,
        AccountManager:balanceOf(leader) - before)

    -- What the four working ships keep back is not spent on a ship.
    local surplus = SpawnerSystem.surplusPerMinute
    SpawnerSystem.surplusPerMinute = 0
    local least = cost + 4 * SpawnerSystem.reservePerShip
    local account = AccountManager:accountOf(leader)
    AccountManager:withdraw(account, AccountManager:balanceOf(leader), "test")
    AccountManager:deposit(account, least - cost, "test")
    local Methods = require("Modules.Projects.Managers.ProjectMethods")
    self:check(Methods.shipBudget(leader.id, 100) == nil, "with only its reserve a realm opens no ship order")
    AccountManager:deposit(account, cost - 1, "test")
    unfilled.mining = demand.mining * 3
    upkeep()
    self:check(count("Miner") == 2, "a ship that would take from the reserve is not bought (%d)", count("Miner"))
    AccountManager:deposit(account, 1, "test")
    upkeep()
    self:check(count("Miner") == 3, "with the reserve left over it is (%d)", count("Miner"))
    SpawnerSystem.surplusPerMinute = surplus
    unfilled.mining = 0

    board.unfilledValue = realUnfilled
    self:checkQuietPrice(yard)
    self:checkHullClasses(leader, yard)
    Log.Info("EconomyFleetBuyingTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The price of a good with no open order goes back to its start price.
---@param station Entity
function FleetBuyingTest:checkQuietPrice(station)
    local Marketplace = EconomySystems.Marketplace
    local market = station:get(Economy.Marketplace)
    local item = Items.RawMaterials.IronOre.id
    local start = Marketplace:getStartPrice(item)
    market:setMarketPrice(item, 1)
    market:setLastUpdated(Marketplace.time)
    Marketplace.time = Marketplace.time + 100 * Marketplace.quietRelaxS
    Marketplace:updateMarketplace(market)
    self:check(math.abs(market:getMarketPrice(item) - start) < 1,
        "a good without orders is back at its start price (%s of %d)", tostring(market:getMarketPrice(item)), start)
end

---Every kind's hull is made by a drydock of the shipyard's template; the classes' weights grow with size;
---a frigate is built from a medium hull, which the shipyard sells at its asking price.
---@param leader Entity
---@param yard Entity
function FleetBuyingTest:checkHullClasses(leader, yard)
    local made = {}
    for _, m in ipairs(StationEconomies.Shipyard.modules) do made[m.recipe] = true end
    local kinds = {}
    for kind in pairs(ShipKinds) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        local recipe = HullClasses:recipeOf(kind)
        self:check(recipe ~= nil and made[recipe], "a %s's %s hull is made at a shipyard (%s)", kind,
            HullClasses:classOf(kind), recipe and recipe.name or "no recipe")
    end
    local weights = {}
    for _, class in ipairs({ "Fighter", "Corvette", "Frigate", "Destroyer", "Cruiser", "Battleship" }) do
        weights[#weights + 1] = HullClasses:weightOf(class)
    end
    local told = table.concat(weights, ", ")
    self:check(told == "1, 2, 3, 5, 7, 9", "a warship's hull costs more solo hulls the larger it is: %s", told)
    self:check(HullClasses:weightOf("Freighter") == weights[4], "a freighter's hull is of a destroyer's class")

    local inventory = yard:get(Economy.Inventory)
    local solo, medium = HullClasses:itemOf("Fighter"), HullClasses:itemOf("Frigate")
    self:check(medium == Items.Constructs["ShipHull,Medium"].id, "a frigate is built from a medium hull")
    InventoryManager:add(inventory, solo, 1)
    local solos = InventoryManager:count(inventory, solo)
    self:check(not SpawnerSystem:hullInStock("Frigate"), "a solo hull is no frigate's hull")
    InventoryManager:add(inventory, medium, 1)
    AccountManager:deposit(AccountManager:accountOf(leader), 1e6, "test")
    local ask = EconomySystems.Marketplace:getSuggestedAskPrice(yard, medium)
    local yardBefore = AccountManager:balanceOf(yard)
    local price = SpawnerSystem:buyHull(leader, "Frigate")
    self:check(price == ask and InventoryManager:count(inventory, medium) == 0
        and InventoryManager:count(inventory, solo) == solos,
        "a frigate's medium hull is bought at the yard's ask (%s of %s), the solo hulls stay", tostring(price), ask)
    self:check(AccountManager:balanceOf(yard) - yardBefore == ask, "the yard is paid for the medium hull")
end

return FleetBuyingTest
