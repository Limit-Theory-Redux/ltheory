-- Checks how a faction buys ships for unfilled work (`SpawnerSystem:upkeepFleets`) in a system with a
-- shipyard: with no hull built at the yard it buys a ship from outside at `shipCost` (a yard starved of
-- the ore its miners bring would otherwise never get the miners that feed it); with a hull built it buys
-- that hull at the yard's asking price, paid to the yard. It buys for the work furthest over its own
-- `fleetDemand` (trade's lower than mining's), of a kind it has fewer than `maxFleetPerKind` of: a hauler
-- when its miners are at the cap. It buys nothing for work under `fleetDemand`, with every wanted kind
-- at the cap, or without the credits. The job board's unfilled work is set by the test.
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

    board.unfilledValue = realUnfilled
    Log.Info("EconomyFleetBuyingTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FleetBuyingTest
