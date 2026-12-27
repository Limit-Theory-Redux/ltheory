-- Checks how stations are built (doc/script/construction.md), stepping the systems by hand in one frame: a new
-- station is founded only with the credits for it, in a clear place, one building an owner at a time; its goods are
-- bid for at the depot beside it, once that is open, with a haul contract each that pays who brings them, and those
-- nobody makes come from outside; raiders take some of what lies there, and a depot that is destroyed leaves half of
-- it adrift and is replaced; without one a site takes its goods itself; the drones of its owner's stations build no
-- more than has been brought; finished, it is a working station with its kind's modules, its working capital and an
-- owner's guns and drones, its project is done, and no credits came or went but what the goods from outside cost.
-- Then a station grows by a module size and gets a new module out of goods sold at its own market; a site bids more
-- for a good that doesn't come, enough for its last unit to be worth a trip, within what its owner set aside; a site
-- given up pays its owner back and leaves its goods; a destroyed one ends its project; and one whose scene ends pays
-- its owner back and leaves nothing behind. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/ConstructionTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Nav = require("Modules.Navigation")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local Construction = require("Modules.Construction")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Constructs = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Drones = require("Modules.Drones.Components")
local Salvage = require("Modules.Salvage.Components")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local EconomyAgentSystem = require("Modules.Economy.Systems.EconomyAgentSystem")
local MarketMakerSystem = require("Modules.Economy.Systems.MarketMakerSystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local ProjectSystem = require("Modules.Projects.Systems.ProjectSystem")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local Items = require("Shared.Registries.Items")
local WorldEvents = require("Shared.Helpers.WorldEvents")

local Contractors = Construction.Managers.Contractors
local LateGoods = Construction.Managers.LateGoods
local Depots = Construction.Managers.Depots
local Sites, System = Construction.Managers.ConstructionSites, Construction.Systems.ConstructionSystem

-- Nothing flies in here, so the checks put a site's depot there themselves (`Depots.raise`) where its ship would. After
-- this long it is open and the goods are ordered.
local OPEN_S = ConstructionConfig.depot.unfoldS + 20

---@class EconomyConstructionTest: Application
local ConstructionTest = Subclass("EconomyConstructionTest", Application)

function ConstructionTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("EconomyConstructionTest: FAILED: " .. what, ...)
    end
    return ok
end

---Runs the economy, the projects and the sites on by `seconds`.
local function run(seconds)
    for _ = 1, math.ceil(seconds / ConstructionConfig.stepS) do
        MarketplaceSystem:update(ConstructionConfig.stepS)
        ProjectSystem:check()
        System:step(ConstructionConfig.stepS)
    end
end

---The bids of a holder on a market, item id to units.
local function bidsOf(market, holder)
    local bids = {}
    for _, order in ipairs(MarketplaceSystem:getOrdersOf(market, holder)) do
        local item = order:get(Economy.Item):getItem()
        bids[item] = (bids[item] or 0) + order:get(Economy.Quantity):getQuantity()
    end
    return bids
end

---A trader sells a share of what a site misses at its market, and is paid its haul contracts.
---@return integer sold, number fees
function ConstructionTest:bring(site, market, share)
    local sold, fees = 0, 0
    local inventory = self.trader:get(Economy.Inventory)
    for _, g in ipairs(Sites.stateOf(site).missing) do
        local count = math.ceil(g.count * share)
        InventoryManager:add(inventory, g.item, count)
        local units = MarketplaceSystem:sellNow(market, self.trader, g.item, count, 1)
        sold = sold + units
        fees = fees + ProjectMethods.payHaul(self.trader, market.id, g.item, units)
        InventoryManager:remove(inventory, g.item, count - units)
    end
    return sold, fees
end

function ConstructionTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    self.constructs = ConstructManager(Registry, self.world)
    SpawnerSystem:attach(self.world, self.constructs, { weaponCombat = WeaponCombatSystem(self.world) })

    local faction, leader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Empire, name = "Test Empire",
        seed = 1, credits = 1000 })
    self.leader = leader
    -- It makes steel and alloy; the rest of a refinery's goods come from outside.
    self.home = SpawnerSystem:spawnStation({ kind = "Refinery", position = Position(0, 0, 0), owner = leader,
        seed = 1 })
    self.home:get(Economy.Production):addRecipe(Recipes.SteelFoundry)
    self.home:get(Economy.Production):addRecipe(Recipes.AlloyFoundry)
    self.home:remove(Economy.MarketMaker)
    self.trader = Entity.Create("Trader", NameComponent("Trader"), Economy.Inventory(), Economy.PlayerBankAccount(0))

    self:checkFounding(faction)
    self:checkExtension()
    self:checkLate()
    self:checkAbandoned()
    self:checkWithoutDepot()
    self:checkDepotLost()
    self:checkDestroyed()
    self:checkLeft()
    Log.Info("EconomyConstructionTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The open ports of a station that take a ship of `radiusM`, a small one's without.
---@return integer
local function portsOf(station, radiusM)
    local _, total = DockingSystem:countPorts(station, radiusM)
    return total
end

---@return RigidBody
local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---A new site waits for the ship that brings its depot, its own docks closed. The depot stands off its hull, and opens
---once it has unfolded; then its ship is paid.
function ConstructionTest:checkDepot(site)
    local config, _, hire = ConstructionConfig.depot, Sites.hireOf(site)
    self:check(hire ~= nil and hire.target.job == "depot" and hire.escrow == config.credits,
        "a ship is hired to bring its depot (%d credits)", hire and hire.escrow or 0)
    run(ConstructionConfig.stepS)
    self:check(portsOf(site) == 0 and Sites.marketOf(site) == nil and next(bidsOf(site, site)) == nil,
        "until then its docks are closed and it orders nothing")
    local depot = Depots.raise(site)
    if not self:check(depot ~= nil and #SpawnerSystem.depots == 1, "the depot is there") then return end
    local hull, own = bodyOf(site), bodyOf(depot)
    local unit = ScaleConfig:toGameUnits(1, "starSystem")
    local gapM = (hull:getPos():distance(own:getPos()) - hull:getBoundingRadius() - own:getBoundingRadius()) / unit
    self:check(gapM > config.gapM - 1, "its depot stands off its hull (%.0f m)", gapM)
    self:check(portsOf(depot) == 0 and portsOf(site) == 0 and Sites.marketOf(site) == nil, "both are closed while it unfolds")
    local racks, loads = 0, 0
    for _, part in Registry:view(Constructs.StationPart) do
        if part.station == depot and part.fold then racks = racks + 1 end
        if part.station == depot and part.load then loads = loads + 1 end
    end
    local unfolded = depot:get(Construction.Components.Depot):getUnfolded(MarketplaceSystem:now())
    self:check(racks > 0 and loads > 0 and unfolded < 0.1, "it stands there folded (%d racks, %d loads of crates)",
        racks, loads)
    run(ConstructionConfig.stepS)
    self:check(site:get(Construction.Components.ConstructionSite) ~= nil and hire.spent == 0,
        "its ship is not paid before it is open")
    run(OPEN_S)
    self:check(hire.spent == config.credits and hire.status == "done", "then it is paid and may go (%d, %s)", hire.spent,
        hire.status)
    self:check(Sites.marketOf(site) == depot and portsOf(depot) > 0 and portsOf(site) == 0, "then its depot is open")
    self:check(depot:get(Construction.Components.Depot):getUnfolded(MarketplaceSystem:now()) == 1,
        "its racks are open")
    self:check(portsOf(depot, config.berthLengthM / 2) == 2, "and has two berths for the longest ships (%d)",
        portsOf(depot, config.berthLengthM / 2))
end

---A depot whose site ended closes, folds up, and waits for a ship to take it away. (None comes here: it is taken out.)
---@param depot Entity
---@param what string
function ConstructionTest:checkFolded(depot, what)
    run(ConstructionConfig.depot.unfoldS + ConstructionConfig.stepS)
    self:check(Registry:alive(depot.id) ~= nil and portsOf(depot) == 0 and Depots.isFolded(depot), "%s, its depot folds up",
        what)
    self:check(Contractors.isTaken(depot), "and a ship is to fetch it")
    SpawnerSystem:removeDepot(depot)
    run(ConstructionConfig.stepS)
    self:check(#SpawnerSystem.depots == 0 and not Registry:alive(depot.id), "then it is gone")
end

function ConstructionTest:checkFounding(faction)
    local leader, home = self.leader, self.home
    local place = Sites.placeBeside(home, "Refinery")
    if not self:check(place ~= nil, "a clear place beside a station") then return end
    self:check(ConstructionConfig.placeM * ConstructionConfig.placeRings < ConstructionConfig.drone.reachM,
        "the drones of the station it is built beside reach it on every ring")
    local none, why = Sites.found({ kind = "Refinery", position = place, owner = leader })
    self:check(none == nil and why == "funds", "no site without its credits (%s)", tostring(why))
    AccountManager:deposit(AccountManager:accountOf(leader), 2e6, "test")
    none, why = Sites.found({ kind = "Refinery", position = Position(0.1, 0, 0), owner = leader })
    self:check(none == nil and why == "no room", "no site in a station (%s)", tostring(why))

    local budget = Sites.budgetOf({ kind = "Refinery" }) + ConstructionConfig.depot.credits
    local before = AccountManager:balanceOf(leader)
    local homeBefore = AccountManager:balanceOf(home)
    local site = Sites.found({ kind = "Refinery", position = place, owner = leader, seed = 5 })
    if not self:check(site ~= nil, "a site is founded") then return end
    self:check(AccountManager:balanceOf(leader) == before - budget, "its project holds its budget (%d of %d)",
        before - AccountManager:balanceOf(leader), budget)
    none, why = Sites.found({ kind = "Refinery", position = Sites.placeBeside(home, "Refinery"), owner = leader })
    self:check(none == nil and why == "building already", "one building at a time (%s)", tostring(why))
    self:check(#SpawnerSystem:getStations() == 1 and #SpawnerSystem.sites == 1, "a site is no station yet")

    -- Its goods: bids and haul contracts for what is made here, the rest from outside.
    local goods = Sites.stateOf(site).missing
    self:checkDepot(site)
    local project = Registry:alive(site:get(Construction.Components.ConstructionSite).projectId)
    local data = ProjectManager:dataOf(project)
    self:check(data.method == "BuildWithDrones", "its project is under way (%s)", tostring(data.method))
    local depot = Depots.of(site)
    -- What goes abroad: the goods from outside, and what the ship was paid.
    local made, bids, imported, wanted = Sites.madeHere(), bidsOf(depot, site), ConstructionConfig.depot.credits, 0
    for _, g in ipairs(goods) do
        if made[g.item] then
            wanted = wanted + 1
            self:check(bids[g.item] == g.count, "it bids for its %s (%s of %d)", Items:getDefinition(g.item).name,
                tostring(bids[g.item]), g.count)
        else
            imported = imported + g.count * MarketplaceSystem:getStartPrice(g.item) * ConstructionConfig.importFactor
            self:check(InventoryManager:count(site:get(Economy.Inventory), g.item) == g.count,
                "its %s comes from outside", Items:getDefinition(g.item).name)
        end
    end
    local contracts = 0
    for key in pairs(ProjectMethods.contracts("haul", self.trader)) do
        if tostring(key):find("^" .. depot.id .. ":") then contracts = contracts + 1 end
    end
    self:check(wanted > 0 and contracts == wanted, "each has a haul contract (%d of %d)", contracts, wanted)

    -- The drones build what is there, and no more.
    local sold, fees = self:bring(site, Sites.marketOf(site), 0.5)
    self:check(sold > 0 and fees > 0, "a trader sells it goods and is paid to bring them (%d, %d)", sold, fees)
    run(5)
    local racks = depot:get(Construction.Components.Depot)
    self:check(racks.filled > 0 and racks.filled <= 1, "its racks show them (%.2f full)", racks.filled)
    local state = Sites.stateOf(site)
    self:check(state.built > 0 and state.built <= state.delivered, "its owner's drones build (%.1f of %.1f)",
        state.built, state.delivered)
    run(3000)
    state = Sites.stateOf(site)
    self:check(math.abs(state.built - state.delivered) < 1e-6 and state.delivered < state.total,
        "they build in all that was brought (%.1f of %.1f), and wait for the rest of %.1f", state.built,
        state.delivered, state.total)
    self:check(site:get(Construction.Components.ConstructionSite) ~= nil, "it is not finished without all its goods")
    self:check(racks.filled < 1e-6, "its racks are empty again (%.2f full)", racks.filled)

    -- The rest: a station.
    local heard = nil
    local forget = WorldEvents:subscribe("StationBuilt", function(e) heard = e end)
    self:bring(site, Sites.marketOf(site), 1)
    run(3000)
    forget()
    local definition = StationEconomies.Refinery
    self:check(#SpawnerSystem:getStations() == 2 and #SpawnerSystem.sites == 0
        and site:get(Construction.Components.ConstructionSite) == nil, "with all of it built in it is a station")
    self:check(portsOf(site) > 0, "its own docks are open")
    self:checkFolded(depot, "finished")
    self:check(heard ~= nil and heard.station.id == site.id and heard.extension == false, "the world hears of it")
    local lines = site:get(Economy.Production):getLines()
    self:check(#lines == #definition.modules and site:get(Economy.MarketMaker) ~= nil, "it runs its modules (%d)",
        #lines)
    self:check(site:get(Drones.DroneBay) ~= nil, "it has its own drones")
    self:check(site:get(CoreComponents.Health):getMaxHealth() == SpawnerSystem.stationHullHealth,
        "and a station's hull")
    self:check(AccountManager:balanceOf(site) == definition.credits, "it opens with its working capital (%d)",
        AccountManager:balanceOf(site))
    self:check(data.status == "done", "its project is done (%s)", data.status)
    local entry = SpawnerSystem:factionEntryOf(leader)
    self:check(entry ~= nil and #entry.stations == 2 and entry.entity.id == faction.id,
        "it is one of its faction's stations")
    -- No credits from nowhere: what the owner is out of went to the station, the trader and abroad.
    local out = before - AccountManager:balanceOf(leader)
    local got = AccountManager:balanceOf(site) + AccountManager:balanceOf(self.trader)
        + AccountManager:balanceOf(home) - homeBefore
    self:check(math.abs(out - got - imported) < 1, "the credits add up (%.1f out, %.1f in, %.1f abroad)", out, got,
        imported)
    self.built = site
end

function ConstructionTest:checkExtension()
    local leader, station = self.leader, self.home
    local lines = station:get(Economy.Production):getLines()
    local size, count = lines[1].size, #lines
    -- The station's own steel is not what the site has.
    InventoryManager:add(station:get(Economy.Inventory), Items.RefinedMaterials.Steel.id, 500)
    local site, why = Sites.expand({ station = station, recipe = lines[1].recipe, owner = leader })
    if not self:check(site ~= nil, "a station's extension is founded (%s)", tostring(why)) then return end
    run(20)
    self:check(next(bidsOf(station, site)) ~= nil, "it bids at its station's market")
    self:bring(site, station, 1)
    run(3000)
    self:check(not Registry:alive(site.id) and lines[1].size == size + 1 and #lines == count,
        "its module is a size larger (%d -> %d)", size, lines[1].size)
    local steel = InventoryManager:count(station:get(Economy.Inventory), Items.RefinedMaterials.Steel.id)
    self:check(steel == 500, "its station's own goods are untouched (%d)", steel)

    site, why = Sites.expand({ station = station, recipe = Recipes.CircuitryWorks, owner = leader })
    if not self:check(site ~= nil, "a new module is founded (%s)", tostring(why)) then return end
    run(20)
    self:bring(site, station, 1)
    run(3000)
    self:check(#lines == count + 1 and lines[#lines].recipe == Recipes.CircuitryWorks, "a station gets a new module")
    -- Up to its most.
    while #lines < ConstructionConfig.maxModules do station:get(Economy.Production):addRecipe(Recipes.Hydroponics) end
    site, why = Sites.expand({ station = station, recipe = Recipes.GlassironWorks, owner = leader })
    self:check(site == nil and why == "full", "a full station gets none (%s)", tostring(why))
end

---What a site bids for an item, and what it would without a raise.
local function bidFor(site, item)
    local market = Sites.marketOf(site)
    local usual = math.ceil(MarketMakerSystem:referencePrice(market:get(Economy.Marketplace), item)
        * ConstructionConfig.bidFactor)
    for _, order in ipairs(MarketplaceSystem:getOrdersOf(market, site)) do
        if order:get(Economy.Item):getItem() == item then return order:get(Economy.Price):getPrice(), usual end
    end
    return 0, usual
end

---A site bids more for its steel when that doesn't come, and most for its last unit.
function ConstructionTest:checkLate()
    local leader, late, steel = self.leader, ConstructionConfig.late, Items.RefinedMaterials.Steel.id
    self:check(late.share * ConstructionConfig.bidFactor < ProjectMethods.feeShare,
        "the raise is less than a haul contract pays anyway")
    local before = AccountManager:balanceOf(leader)
    local budget = Sites.budgetOf({ kind = "Refinery" }) + ConstructionConfig.depot.credits
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "a site is founded whose steel is late") then return end
    local depot = Depots.raise(site)
    run(OPEN_S)
    local price, usual = bidFor(site, steel)
    self:check(price == usual, "it bids as usual at first (%d, %d)", price, usual)
    run(late.afterS)
    price, usual = bidFor(site, steel)
    self:check(price > usual and price <= usual * (1 + late.share) + late.trip / late.steps,
        "it bids more once its steel hasn't come for a while (%d over %d)", price, usual)

    -- All of it but one unit of steel, at what the site bids.
    local inventory = self.trader:get(Economy.Inventory)
    for _, g in ipairs(Sites.stateOf(site).missing) do
        local count = g.item == steel and g.count - 1 or g.count
        InventoryManager:add(inventory, g.item, count)
        local units = MarketplaceSystem:sellNow(Sites.marketOf(site), self.trader, g.item, count, (bidFor(site, g.item)))
        self:check(units == count, "its %s is brought (%d of %d)", Items:getDefinition(g.item).name, units, count)
        ProjectMethods.payHaul(self.trader, Sites.marketOf(site).id, g.item, units)
    end
    run(2 * late.endAfterS)
    price, usual = bidFor(site, steel)
    -- As in a game: steel asked at 88 where a site bids 95 and pays a fee of 13.
    local contract = ProjectMethods.contracts("haul", self.trader)[Sites.marketOf(site).id .. ":" .. steel]
    local fee, ask, least = contract and contract.fee or 0, usual - 7, EconomyAgentSystem.minProfit
    self:check(usual + fee - ask < least and price + fee - ask >= least,
        "its last unit is worth a trip (%d credits, %d without the raise, %d at least)", price + fee - ask,
        usual + fee - ask, least)
    run((late.steps + 2) * late.endAfterS)
    price, usual = bidFor(site, steel)
    local extra = price - usual
    self:check(extra > late.trip / 2 and extra <= late.trip + late.share * usual,
        "the raise ends at its most (%d)", extra)
    run(late.afterS)
    self:check(bidFor(site, steel) == price, "and stays there")
    local own = { item = steel, count = 1, missing = 1, steps = late.steps }
    self:check(LateGoods.extra(own, usual, 0) == 0 and LateGoods.extra(own, usual, 5) == 5,
        "it never bids more than it has to spare")
    self:check(AccountManager:balanceOf(leader) >= before - budget, "its owner paid no more than was said (%d of %d)",
        before - AccountManager:balanceOf(leader), budget)

    self:bring(site, Sites.marketOf(site), 1)
    run(3000)
    local credits = StationEconomies.Refinery.credits
    self:check(site:get(Construction.Components.ConstructionSite) == nil
        and AccountManager:balanceOf(site) == credits and AccountManager:balanceOf(leader) > before - budget,
        "finished, it has its working capital, and its owner what was left (%d of %d)",
        AccountManager:balanceOf(leader) - before + budget, budget)
    self:checkFolded(depot, "finished late")
end

---The canisters of building material adrift.
local function material()
    local units = 0
    for canister, data in Registry:view(Salvage.Canister) do
        if canister:get(NameComponent):getName() == "Building material" then
            for _, count in pairs(data.cargo) do units = units + count end
        end
    end
    return units
end

function ConstructionTest:checkAbandoned()
    local leader = self.leader
    local before = AccountManager:balanceOf(leader)
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "another site is founded") then return end
    Depots.raise(site)
    run(OPEN_S)
    local sold = self:bring(site, Sites.marketOf(site), 0.5)
    local data = ProjectManager:dataOf(Registry:alive(site:get(Construction.Components.ConstructionSite).projectId))
    local held, depot = InventoryManager:getMass(site:get(Economy.Inventory)), Depots.of(site)
    ProjectManager:finish(Registry:alive(site:get(Construction.Components.ConstructionSite).projectId), "cancelled")
    run(5)
    self:check(not Registry:alive(site.id) and #SpawnerSystem.sites == 0, "a cancelled site is taken down")
    self:check(sold > 0 and held > 0 and material() >= sold, "its goods are left adrift (%d of %d)", material(), sold)
    self:check(data.escrow == 0 and AccountManager:balanceOf(leader) > before * 0.9
        and AccountManager:balanceOf(leader) < before, "its owner gets back what it had not spent (%d of %d)",
        AccountManager:balanceOf(leader), before)
    self:check(#ProjectManager:openOf(leader.id, "Supply") == 0, "nothing is ordered for it any more")
    self:checkFolded(depot, "cancelled")
end

---A site of a save from before there were depots takes its goods itself.
function ConstructionTest:checkWithoutDepot()
    local leader = self.leader
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "a site without a depot is founded") then return end
    ProjectManager:finish((Sites.bringerOf(site)), "cancelled")
    site:get(Construction.Components.ConstructionSite).awaitsDepot = nil
    Depots.setDocks(site)
    run(20)
    self:check(#SpawnerSystem.depots == 0 and Sites.marketOf(site) == site and portsOf(site) > 0,
        "its own docks are open")
    self:check(next(bidsOf(site, site)) ~= nil, "and it bids at its own market")
    self:bring(site, site, 1)
    run(3000)
    self:check(site:get(Construction.Components.ConstructionSite) == nil, "and is finished")
end

---The units of a table of items.
local function unitsOf(goods)
    local units = 0
    for _, count in pairs(goods) do units = units + count end
    return units
end

---Raiders take some of what lies at a depot, and not again soon. One that is destroyed leaves half of it adrift; what is
---built in stays, and another depot is paid for and brought.
function ConstructionTest:checkDepotLost()
    local leader, config = self.leader, ConstructionConfig.depot
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "a site is founded that loses its depot") then return end
    local depot = Depots.raise(site)
    run(OPEN_S)
    self:bring(site, Sites.marketOf(site), 0.8)
    local data = site:get(Construction.Components.ConstructionSite)
    data.built = Sites.stateOf(site).delivered / 2
    local built, held = data.built, unitsOf(Sites.looseOf(site))
    self:check(held > 0 and Sites.canRob(depot, 0.3), "goods lie at its depot (%d)", held)
    local raider = Entity.Create("Raider", NameComponent("Raider"), Economy.Inventory())
    local taken = Sites.rob(depot, raider, 0.3)
    self:check(taken > 0 and taken <= 0.3 * held and unitsOf(Sites.looseOf(site)) <= held - taken + 1,
        "raiders take some of them (%d of %d)", taken, held)
    self:check(not Sites.canRob(depot, 0.3), "and don't come again at once")

    held = unitsOf(Sites.looseOf(site))
    local before, adrift = bodyOf(depot):getPos(), material()
    depot:get(CoreComponents.Health):setCurrentHealth(0)
    SpawnerSystem:loseStations()
    adrift = material() - adrift
    self:check(math.abs(adrift - held / 2) <= #data.goods, "its depot destroyed, half of them drift (%d of %d)", adrift,
        held)
    local state = Sites.stateOf(site)
    self:check(data.built == built and state.delivered >= built and unitsOf(Sites.looseOf(site)) == 0,
        "the rest is burnt, and what was built in stays (%.0f of %.0f)", state.delivered, built)
    self:check(#SpawnerSystem.depots == 0 and #SpawnerSystem.sites == 1 and Sites.marketOf(site) == nil
        and portsOf(site) == 0, "it waits for another, its own docks closed")
    run(5)
    local _, hire = Sites.bringerOf(site)
    self:check(hire ~= nil and hire.escrow == config.credits, "a ship is hired to bring one (%d credits)",
        hire and hire.escrow or 0)
    local other = Depots.raise(site)
    if not self:check(other ~= nil and #SpawnerSystem.depots == 1, "it comes") then return end
    self:check(bodyOf(other):getPos():distance(before) > 2 * bodyOf(other):getBoundingRadius(),
        "and stands clear of the first one's hulk")
    run(OPEN_S)
    self:check(hire.spent == config.credits and hire.status == "done", "it is paid for (%d, %s)", hire.spent,
        hire.status)
    self:bring(site, Sites.marketOf(site), 1)
    run(3000)
    self:check(site:get(Construction.Components.ConstructionSite) == nil, "and the site is finished")
    self:checkFolded(other, "finished after a loss")
end

function ConstructionTest:checkDestroyed()
    local leader = self.leader
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "a last site is founded") then return end
    Depots.raise(site)
    run(OPEN_S)
    local data = ProjectManager:dataOf(Registry:alive(site:get(Construction.Components.ConstructionSite).projectId))
    local before = AccountManager:balanceOf(leader)
    local depot = Depots.of(site)
    site:get(CoreComponents.Health):setCurrentHealth(0)
    SpawnerSystem:loseStations()
    self:check(#SpawnerSystem.sites == 0 and data.status == "failed",
        "a destroyed site ends its project (%s)",
        data.status)
    self:check(AccountManager:balanceOf(leader) > before, "and what was set aside for it goes back")
    run(20)
    self:check(#Sites.openOf(leader) == 0, "its owner can build again")
    self:checkFolded(depot, "its site destroyed")
end

function ConstructionTest:checkLeft()
    local leader = self.leader
    local before = AccountManager:balanceOf(leader)
    local site = Sites.found({ kind = "Refinery", position = Sites.placeBeside(self.home, "Refinery"), owner = leader })
    if not self:check(site ~= nil, "a site is founded before its scene ends") then return end
    local project = ProjectManager:dataOf(Registry:alive(site:get(Construction.Components.ConstructionSite).projectId))
    self:check(AccountManager:balanceOf(leader) < before, "with credits set aside for it")
    Sites.clear()
    self:check(math.abs(AccountManager:balanceOf(leader) - before) < 1, "its owner has them back (%d of %d)",
        AccountManager:balanceOf(leader), before)
    self:check(project.status == "cancelled" and project.escrow == 0, "its project is cancelled (%s)", project.status)
    SpawnerSystem:clear()
    local left = 0
    for _ in Registry:view(Construction.Components.ConstructionSite) do left = left + 1 end
    self:check(left == 0 and not Registry:alive(site.id), "nothing of it outlives the scene (%d)", left)
end

return ConstructionTest
