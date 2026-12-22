-- Docked screens testbed: starts the game into the default scenario with its economy, docks the player's
-- ship at the shipyard with credits to spend, buys a hauler and a fighter (the test stocks the yard's
-- hulls) and some cargo, then opens each built docked screen in turn (Commodities, Cargo hold, Fleets,
-- Projects, Contracts, Shipyard, Factions, Finances, Ship overview, Loadout, Global market, Data &
-- intel, Cartographic Agency), drawing each for a while, and checks that each draws (no Lua error ends
-- the run), fits the window at the layout's scale (so the docked frame keeps one scale from screen to
-- screen) and shows what it should; the Contracts screen is drawn with a patrol taken, so its panel
-- shows over the list, and a long message in the top strip; the Factions screen with more factions than
-- it has room for, one with a long name; the Loadout screen draws a mount's card, the reactor's and the
-- mining laser's; the Ship overview reads the power, the capacitor's banks, each gun's weapon group and
-- what the hold sells for; the Shipyard prices each ship as its hull plus its modules, charges that,
-- names a fighter's guns (the fighter bought carries them), offers the kind's next design after a sale,
-- counts the yard's hulls, asks before a Buy and works a design out again for another player. An
-- operation whose step names the hauler assigns it while it runs, the ledger books the ships bought, the
-- finances add up the net worth, book the period and keep the moves, the price history samples the
-- markets and a course plotted while docked is kept; the Cargo hold's sale sells part of a stack (the
-- hold, the credits and the ledger follow); the operation's project report books its escrow as funds,
-- and a harbour fee its ship paid, a contractor its step paid and a hit on its ship as its own; an
-- Escort task fails when the ship is lost, and an emptied operations library isn't seeded again. Last,
-- both ships are ordered in to the yard (the hauler with the Shipyard's own button) and sold, at their
-- hull and parts less damage and wear, and never while a ship is away, its cargo doesn't fit the
-- player's hold or the yard can't pay: the hauler checked to the credit (the credits, the ledger, the
-- fleet, its cargo, its crew and the yard's stock follow), the fighter with Sell and Confirm. With
-- LTHEORY_DOCKED_SHOTS=<dir> it saves a screenshot of each screen there (and of the reactor's card).
--
--   LTHEORY_BACKGROUND=1 LTHEORY_DOCKED_SHOTS=/tmp/docked ./bin/ltr.exe Testbeds/DockedScreens
--
-- Design: doc/script/docked-screens.md

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local Scenarios           = require('Config.Scenarios')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local Economy             = require('Modules.Economy.Components')
local Items               = require('Shared.Registries.Items')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipyard      = require('Modules.Player.Managers.PlayerShipyard')
local PlayerShipSales     = require('Modules.Player.Managers.PlayerShipSales')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local ConstructComponents = require('Modules.Constructs.Components')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerOperations    = require('Modules.Player.Managers.PlayerOperations')
local PlayerFinances      = require('Modules.Player.Systems.PlayerFinancesSystem')
local PlayerReports       = require('Modules.Player.Systems.PlayerReportsSystem')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local FactionComponents   = require('Modules.Factions.Components')
local ProjectManager      = require('Modules.Projects.Managers.ProjectManager')
local ProjectSystem       = require('Modules.Projects.Systems.ProjectSystem')
local DamageEvents        = require('Shared.Helpers.DamageEvents')
local PlayerShipInfo      = require('Modules.Player.Managers.PlayerShipInfo')
local PlayerIntel         = require('Modules.Player.Managers.PlayerIntel')
local PriceHistory        = require('Modules.Economy.Systems.PriceHistorySystem')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Loadout             = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local CargoHold           = require('UI.HmGui.Views.Gameplay.Docked.CargoHold')
local ShipOverviewHold    = require('UI.HmGui.Views.Gameplay.Docked.ShipOverviewHold')
local Finances            = require('UI.HmGui.Views.Gameplay.Docked.Finances')
local Fleets              = require('UI.HmGui.Views.Gameplay.Docked.Fleets')
local Shipyard            = require('UI.HmGui.Views.Gameplay.Docked.Shipyard')
local ShipyardSell        = require('UI.HmGui.Views.Gameplay.Docked.ShipyardSell')
local Style               = require('UI.HmGui.Views.Gameplay.Docked.Style')
local FleetsLook          = require('UI.HmGui.Views.Gameplay.Docked.FleetsLook')
local HullIconDefs        = require('Shared.Definitions.HullIconDefs')
local HullClasses         = require('Shared.Economy.HullClasses')
local SensorHudStyle      = require('UI.HmGui.Components.Hud.Sensor.SensorHudStyle')
local Game                = require('States.App.LTheoryRedux')

---@class DockedScreensTestbed: LimitTheoryRedux
local DockedScreensTest = Subclass("DockedScreensTestbed", Game)

local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')
-- Simulated seconds a step may take; frames each screen is drawn before the next.
local STEP_S = 300
local SCREEN_FRAMES = 40
local SCREENS = { "Commodities", "Cargo hold", "Fleets", "Projects", "Contracts", "Shipyard", "Shipyard sell",
    "Factions", "Finances", "Project reports", "Ship overview", "Loadout", "Global market", "Data & intel",
    "Cartographic Agency" }
-- The test's own moves for the operation's report: a harbour fee its ship pays, a contractor its step pays.
local FEE, CONTRACTOR = 25, 40
-- The factions the test adds for the Factions screen: more than its list and relations have room for,
-- the first with a long name and three sworn to it.
local EXTRA_FACTIONS = 24
local LONG_NAME = "The Most Serene and Ever-Expanding Mercantile Consortium of the Outer Reaches"

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
DockedScreensTest.autostartScenario = scenario
DockedScreensTest.autostartSeed = 1

function DockedScreensTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("DockedScreens: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("DockedScreens: %s failed", what)
    end
end

---The Loadout screen's cards, in turn: the first row's (a mount's), the reactor's, then the mining
---laser's with its models; each selected only when the screen lists its row.
function DockedScreensTest:loadoutCards(frame)
    if frame == 12 then Loadout.select("internal.1") end
    if frame == 22 and SHOTS then self.shotPending = "Loadout module" end
    if frame == 23 then self:check(Loadout.selected() == "internal.1", "the loadout lists the reactor") end
    if frame == 24 then Loadout.select("mining-laser") end
    if frame == 34 then self:check(Loadout.selected() == "mining-laser", "the loadout lists the mining laser") end
end

---A patrol open to the player, or nil.
local function openPatrol()
    for _, row in ipairs(PlayerContracts:open()) do
        if row.kind == "patrol" then return row end
    end
end

---The Contracts screen with a contract taken, so the panel for it shows over the list: a patrol (the
---yard's Guard posts one once the project clock has planned and stepped it, so the test runs the clock
---when none is open yet), given up again before the next screen.
function DockedScreensTest:takenContract(frame)
    if frame == 2 then
        -- A message as long as a contract's, in the top strip beside the prices: the prices give way to it.
        DockedScreen.notify("Contract taken: Deliver Transparent Aluminum to Parts Factory 1: +13 a unit")
        for _ = 1, 2 do
            if not openPatrol() then ProjectSystem:check() end
        end
        local patrol = openPatrol()
        self:check(patrol ~= nil and PlayerContracts:accept(patrol), "a patrol is taken")
    end
    if frame == SCREEN_FRAMES - 2 then PlayerContracts:abandon() end
end

---The Factions screen with more factions than it has room for: its lists scroll and the long name is
---cut, so it still fits the window (checked on its last frames, as every screen is).
function DockedScreensTest:manyFactions(frame)
    if frame ~= 2 then return end
    local before = #FactionManager:all()
    local liege
    for i = 1, EXTRA_FACTIONS do
        local name = i == 1 and LONG_NAME or string.format("Test Kingdom %d", i)
        local faction = FactionManager:create({ type = Enums.FactionType.Kingdom, name = name, seed = i })
        if i == 1 then
            liege = faction
        elseif i <= 4 then
            faction:add(FactionComponents.Allegiance(liege.id, LONG_NAME, 0.6))
        end
    end
    self:check(#FactionManager:all() == before + EXTRA_FACTIONS, "the test's factions are added")
end

---The screen fits the window at the scale the layout asks for, so the docked frame doesn't shrink for
---it: every screen shows at the same scale.
---@param name string
function DockedScreensTest:checkFits(name)
    local fits, w, h = DockedScreen.fits()
    if not fits then Log.Warn("DockedScreens: the %s screen asks for %.0f x %.0f design pixels", name, w, h) end
    self:check(fits, "the " .. name .. " screen fits the window")
end

---The Fleets screen: the two ships put in groups (1 both, 3 the fighter), then the popup for an order the
---hauler lacks the equipment for (Mine), shot and closed.
function DockedScreensTest:fleetsPopup(frame)
    local hauler, fighter = PlayerFleet:ships()[1], PlayerFleet:ships()[2]
    if frame == 2 and fighter then
        PlayerFleet:setInGroup(hauler.ship, 1, true)
        PlayerFleet:setInGroup(fighter.ship, 1, true)
        PlayerFleet:setInGroup(fighter.ship, 3, true)
    end
    if frame == 12 and hauler then
        Fleets.state().selected = hauler.ship.id
        Fleets.state().popup = { ship = hauler.ship, name = hauler.name, order = "mine" }
    end
    if frame == 22 and SHOTS then self.shotPending = "Fleets popup" end
    if frame == 24 then
        self:check(Fleets.state().popup ~= nil, "the fleets screen asks before Mine orders for a ship without a laser")
        Fleets.state().popup = nil
    end
end

---The Shipyard screen: a hull put in stock, then the miner's Buy, which asks first; shot and closed.
function DockedScreensTest:shipyardAsk(frame)
    if frame == 2 then
        InventoryManager:add(self.yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
    end
    if frame == 12 then Shipyard.state().asking = "Miner" end
    if frame == 22 and SHOTS then self.shotPending = "Shipyard confirm" end
    if frame == 24 then
        self:check(Shipyard.state().asking == "Miner", "the shipyard asks before a ship is bought")
        Shipyard.state().asking = nil
    end
end

---A hauler bought at the shipyard: it costs its offer's price (its hull and its modules), is built on
---the design shown, takes a hull from the yard's stock, and the next is offered on the kind's next design.
---@return Entity|nil hauler
function DockedScreensTest:buyHauler()
    local offer = PlayerShipyard.offerOf(self.yard, "Hauler", true)
    local credits = PlayerManager:credits()
    local hauler = PlayerFleet:buy(self.yard, "Hauler")
    self:check(hauler ~= nil, "a hauler is bought")
    local paid = credits - PlayerManager:credits()
    self:check(offer.price ~= nil and offer.price > offer.hull.price and paid == offer.price,
        "a hauler costs its offer's price: its hull and its modules")
    local built = nil
    for _, agent in ipairs(SpawnerSystem.agents) do
        if agent.entity == hauler then built = agent.seed end
    end
    self:check(built == offer.design.seed, "the hauler bought is built on the design its offer showed")
    local next = PlayerShipyard.offerOf(self.yard, "Hauler")
    self:check(next.stock == offer.stock - 1 and next.design.index == offer.design.index % offer.design.of + 1,
        "a sale takes a hull from the yard's stock, and the next hauler is offered on the kind's next design")
    return hauler
end

---A fighter bought at the shipyard carries the guns its offer named: a design fixes its guns.
function DockedScreensTest:buyFighter()
    local offer = PlayerShipyard.offerOf(self.yard, "Fighter", true)
    local named = {}
    for _, part in ipairs(offer and offer.parts or {}) do
        if part.type == "weapon" then named[part.name] = true end
    end
    local fighter = PlayerFleet:buy(self.yard, "Fighter")
    self:check(fighter ~= nil, "a fighter is bought")
    local battery = fighter and require("Modules.Presence").DormantShips:batteryOf(fighter)
    local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
    local carries = battery ~= nil and #battery.turrets > 0 and next(named) ~= nil
    for _, turret in ipairs(battery and battery.turrets or {}) do
        local weapon = turret.component and WeaponSystem:resolveWeapon(turret.component)
        carries = carries and weapon ~= nil and named[weapon.name] == true
    end
    self:check(carries, "a fighter bought carries the guns its offer named")
end

---The Shipyard's offers: each priced as its hull plus its parts, a miner's mining laser and a fighter's
---guns among them, each kind at its own price.
function DockedScreensTest:checkShipyard()
    local offers, byKind = PlayerShipyard:offers(self.yard), {}
    local summed = #offers == 3
    for _, offer in ipairs(offers) do
        byKind[offer.kind] = offer
        local total = offer.hull.price
        for _, part in ipairs(offer.parts or {}) do total = total + part.price end
        summed = summed and offer.parts ~= nil and offer.price == total
    end
    self:check(summed, "the shipyard prices each ship as its hull plus its modules")
    local function has(offer, partType)
        for _, part in ipairs(offer and offer.parts or {}) do
            if part.type == partType then return true end
        end
        return false
    end
    self:check(has(byKind.Miner, "mining-laser") and has(byKind.Fighter, "weapon") and not has(byKind.Hauler, "weapon"),
        "a miner comes with its mining laser and a fighter with its guns")
    self:check(byKind.Hauler and byKind.Fighter and byKind.Hauler.price ~= byKind.Fighter.price,
        "each kind costs its own price")
    self:checkDesignOwner()
end

---A design worked out for one player is not another's: a new or loaded game's player, whose hull config
---may differ, gets the design worked out again, even on the same seed.
function DockedScreensTest:checkDesignOwner()
    local mine = PlayerShipyard.designOf("Hauler", true)
    local player, other = PlayerManager.player, Registry:createEntity()
    -- The other player's one hauler design is the player's, its hull made when asked.
    local key = other.id .. ":Hauler"
    SpawnerSystem.designs[key], SpawnerSystem.designHulls[key] = { mine.seed }, {}
    PlayerManager.player = other
    local theirs = PlayerShipyard.designOf("Hauler", true)
    PlayerManager.player = player
    SpawnerSystem.designs[key], SpawnerSystem.designHulls[key] = nil, nil
    Registry:destroyEntity(other)
    self:check(theirs ~= nil and theirs.seed == mine.seed and theirs ~= mine,
        "another player's design is worked out again, even on the same seed")
end

---The Fleets screen's data: each ship's hull icon and what it carries (read from the ship, not its
---kind), the warning for orders it lacks the equipment for, an agent's payouts per job, and the hull
---icons the HUD and the docked screens share.
function DockedScreensTest:checkFleets()
    local hauler, fighter = PlayerFleet:ships()[1], PlayerFleet:ships()[2]
    if not (hauler and fighter) then return end
    self:check(hauler.hull == HullClasses:sizeOf("Hauler") and fighter.armed and not hauler.armed and not hauler.mines,
        "the fleet reads each ship's hull and what it carries")
    local onMine = setmetatable({ orders = "mine", command = nil }, { __index = hauler })
    self:check(not FleetsLook.can(hauler, FleetsLook.order("mine")) and FleetsLook.doing(onMine).icon
        == FleetsLook.GLYPH.warn, "the fleet warns of a hauler on Mine orders without a mining laser")
    self:check(not PlayerFleet:setOrders(hauler.ship, "escort"), "an unarmed ship can't escort")
    local agent = Economy.EconomyAgent("Test")
    agent:addEarnings("trade", 100)
    agent:finishTrip()
    agent:addEarnings("trade", 50)
    agent:addEarnings("contract", 5)
    agent:finishTrip()
    local first = agent.payouts[1] == 100 and agent.payouts[2] == 55
    for _ = 1, Economy.EconomyAgent.PAYOUTS do agent:finishTrip() end
    self:check(first and #agent.payouts == Economy.EconomyAgent.PAYOUTS and agent.trips == 2 + agent.PAYOUTS,
        "an agent keeps what each of its last jobs earned")
    local large = Enums.ShipHulls.Large
    self:check(HullIconDefs.of(large).count == 5 and SensorHudStyle.hullIcon({ kind = "ship", hull = large })
        == HullIconDefs.byHull[large], "the HUD and the docked screens share the hull icons")
end

function DockedScreensTest:finishTest()
    Log.Info("DockedScreens: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function DockedScreensTest:go(step)
    self.step, self.stepFrames = step, 0
    self.stepStart = require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

---The amount the ledger books under a category.
---@param category string
---@return number
local function booked(category)
    for _, row in ipairs(PlayerFinances:categories()) do
        if row.category == category then return row.amount end
    end
    return 0
end

---Sells part of a stack the yard bids for, as the Cargo hold's Sell on the exchange does: the hold,
---the credits, the message and the ledger follow.
function DockedScreensTest:checkCargoSale()
    if not self.sellItem then return self:check(false, "a stack the yard bids for is in the hold") end
    local inventory = self.playerShip:get(Economy.Inventory)
    local held = InventoryManager:count(inventory, self.sellItem)
    local credits, sales = PlayerManager:credits(), booked("sales")
    local told = nil
    local ctx = { station = self.yard, notify = function(text) told = text end, refresh = function() end }
    local sold = CargoHold.sell(ctx, self.sellItem, 2)
    self:check(sold > 0 and InventoryManager:count(inventory, self.sellItem) == held - sold
        and PlayerManager:credits() > credits, "the cargo hold sells part of a stack: the hold and the credits follow")
    self:check(told ~= nil and told:find("^Sold") ~= nil, "the sale is told")
    self:check(booked("sales") > sales, "the ledger books the sale")
end

function DockedScreensTest:onInit()
    Game.onInit(self)
    -- Each screen's shot is saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then self.captureMode = true end
end

function DockedScreensTest:captureTick()
    if not self.shotPending then return end
    local name = self.shotPending
    self.shotPending = nil
    self:captureSave(string.format("%s/%s.png", SHOTS, name:gsub("[^%w]", "_")))
end

---Step "place": finds the shipyard, gives the player credits and puts the ship in its docking reach.
function DockedScreensTest:placeShip()
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then self.yard = station.entity end
    end
    if not self.yard then return end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(100000)
    local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    local shipBody = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    shipBody:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    self:go("reach")
end

---Step "reach": docks at the yard once it is in reach.
function DockedScreensTest:dockInReach()
    if PlayerDockingSystem.inReach == self.yard then
        PlayerDockingSystem:dock()
        self:go("docking")
    end
end

---Puts cargo in the hold for its screen: bought here when the yard sells something, else stocked; and a
---stack the yard bids for, for the Cargo hold's sale.
function DockedScreensTest:stockHold()
    local inventory = self.playerShip:get(Economy.Inventory)
    local bought = false
    for _, row in ipairs(PlayerTrade:rows(self.yard)) do
        if row.ask and row.ask > 0 and PlayerTrade:buy(self.yard, row.itemId, 3) > 0 then bought = true break end
    end
    self.boughtCargo = bought
    if not bought then InventoryManager:add(inventory, Items.RefinedMaterials.Steel.id, 5) end
    for _, row in ipairs(PlayerTrade:rows(self.yard)) do
        if row.bid and row.bid > 0 then
            InventoryManager:add(inventory, row.itemId, 4)
            self.sellItem = row.itemId
            break
        end
    end
end

---Step "docking": once docked, buys a hauler and a fighter, stocks the hold, starts an operation whose
---step names the hauler (starting it assigns the hauler to its project) and has the yard post a patrol
---for anyone, for the Contracts screen's Take.
function DockedScreensTest:setUpDocked()
    if not PlayerDockingSystem:isDocked() then return end
    local hull = Items.Constructs["ShipHull,Solo"].id
    InventoryManager:add(self.yard:get(Economy.Inventory), hull, 2)
    self:buyHauler()
    self:buyFighter()
    -- Each kind's design made now, for the Shipyard screen's shot.
    for _, kind in ipairs(PlayerShipyard.Kinds) do PlayerShipyard.designOf(kind, true) end
    self:stockHold()
    local hauler = PlayerFleet:ships()[1]
    local task = PlayerOperations:newTask("Guard")
    task.station, task.budget = self.yard.id, 500
    if hauler then PlayerOperations:toggleShip(task, hauler.ship) end
    self.run = PlayerOperations:start(PlayerOperations:newOperation(task))
    ProjectManager:create({ kind = "Guard", ownerId = self.yard.id,
        takers = "anyone", target = { station = self.yard.id } })
    self:check(self.run ~= nil and hauler ~= nil, "an operation naming the hauler starts")
    self.screenIndex = 0
    self:go("screens")
end

---What the screens read: the fleet, the hold, the contracts, the ledger, the cargo sale, the finances,
---the operation's project report, the ship overview, the global market and the intel.
function DockedScreensTest:checkScreenData()
    self:check(#PlayerFleet:ships() == 2, "the fleet lists the two ships")
    self:checkFleets()
    local cargo = PlayerManager:cargo()
    self:check(next(cargo) ~= nil, "the hold has the cargo bought")
    local patrol = false
    for _, row in ipairs(PlayerContracts:open()) do patrol = patrol or row.kind == "patrol" end
    self:check(patrol, "the contracts open to the player list a patrol to take")
    self:check(booked("ships") < 0, "the ledger books the ships bought")
    self:check(#PlayerFinances:history() >= 1, "the finances keep samples of the balance")
    self:checkCargoSale()
    self:checkFinances()
    self:checkReports()
    self:checkShipOverview()
    self:checkShipyard()
    local priced = 0
    for _, row in ipairs(PlayerIntel:market()) do
        if row.bestBid and row.bestAsk then priced = priced + 1 end
    end
    self:check(priced > 0, "the global market lists items bid and asked across markets")
    self:checkGlobalMarket()
    local stations = PlayerIntel:stations()
    self:check(#stations > 0 and stations[1].distance < math.huge, "the intel lists the stations by distance")
end

---The Ship overview's data: the ship, the power its modules supply and draw, the capacitor's banks
---(the guns draw on one), each gun's weapon group, and the hold's goods with what they sell for here
---and at the best bids known.
function DockedScreensTest:checkShipOverview()
    local summary = PlayerShipInfo:summary()
    self:check(summary ~= nil and summary.maxSpeed > 0 and summary.cargoCapacity > 0,
        "the ship overview reads the ship")
    if not summary then return end
    self:check(summary.power ~= nil and summary.power.output > 0 and #summary.power.draws > 0,
        "the ship overview reads the reactor's output and what the modules draw")
    local drawn = 0
    for _, bank in ipairs(summary.banks) do
        if bank.used then drawn = drawn + 1 end
    end
    self:check(drawn > 0 and drawn < #summary.banks, "the ship overview marks the capacitor bank the guns draw on")
    local grouped = 0
    for _, mount in ipairs(summary.mounts) do
        if mount.weapon and summary.groups[mount.group or 0] and summary.groups[mount.group].kind == "guns" then
            grouped = grouped + 1
        end
    end
    self:check(grouped > 0, "the ship overview puts each gun in the guns' weapon group")
    local goods = ShipOverviewHold.goods(PlayerTrade:rows(self.yard))
    local here, best = ShipOverviewHold.worth(goods)
    self:check(#goods > 0 and best >= here and best > 0,
        "the ship overview's hold sells for at least as much at the best bids known as here")
end

---The operations: a run assigns the ship its step names and stopping it frees the ship, an Escort task
---fails when the escorted ship is lost (as `escortMe` does), and the example library is seeded once,
---so a library the player empties stays empty.
function DockedScreensTest:checkOperations()
    if self.run then
        -- Its captain came aboard after the run started: the running step assigns it then.
        self:check(PlayerFleet:assignedTo(PlayerFleet:ships()[1].ship) == self.run.project.id,
            "an operation's step assigns the ship it names")
        PlayerOperations:stop(self.run)
        self:check(PlayerFleet:assignedTo(PlayerFleet:ships()[1].ship) == nil, "stopping the run frees the ship")
    end
    local failIf = PlayerOperations:specOf(PlayerOperations:newTask("Escort")).failIf
    self:check(failIf ~= nil and failIf[1] == "Gone" and failIf.entity == self.playerShip.id,
        "an Escort task fails when the ship is lost")
    self:check(PlayerOperations.seeded, "the library was seeded")
    for i = #PlayerOperations.operations, 1, -1 do
        PlayerOperations:deleteOperation(PlayerOperations.operations[i])
    end
    for i = #PlayerOperations.tasks, 1, -1 do PlayerOperations:deleteTask(PlayerOperations.tasks[i]) end
    PlayerOperations:seed()
    self:check(#PlayerOperations.tasks == 0 and #PlayerOperations.operations == 0, "an emptied library stays empty")
end

---Step "screens": opens each screen in turn for SCREEN_FRAMES frames (asking for its shot near the
---end), then checks what they read and finishes.
function DockedScreensTest:showScreens()
    if SCREENS[self.screenIndex] == "Loadout" then self:loadoutCards(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Fleets" then self:fleetsPopup(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Contracts" then self:takenContract(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Factions" then self:manyFactions(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Shipyard" then self:shipyardAsk(self.stepFrames % SCREEN_FRAMES) end
    if self.stepFrames % SCREEN_FRAMES ~= 1 then
        if self.stepFrames % SCREEN_FRAMES == SCREEN_FRAMES - 5 then
            if SHOTS then self.shotPending = SCREENS[self.screenIndex] end
            self:checkFits(SCREENS[self.screenIndex])
        end
        return
    end
    self.screenIndex = self.screenIndex + 1
    local name = SCREENS[self.screenIndex]
    if name == "Project reports" then
        -- The Finances screen's reports tab, after moves for the operation's report
        self:makeReportMoves()
        Finances.show("reports")
        return
    elseif name == "Shipyard sell" then
        Shipyard.state().tab = "sell"
        return
    elseif name then
        if name == "Finances" then Finances.show("overview") end
        self:check(DockedScreen.show(name), "the " .. name .. " screen opens")
        return
    end
    self:checkScreenData()
    self:checkOperations()
    self:orderIn()
end

---Clicks a button of the docked screens by its text, in the next frame drawn (one shown dim takes no
---click, as ever).
---@param title string
local function click(title)
    local button = Style.button
    Style.button = function(text, width, height, look, size)
        local clicked = button(text, width, height, look, size)
        if text ~= title or look == Style.Button.Off then return clicked end
        Style.button = button
        return true
    end
end

---Neither ship can be sold while it is away; both are ordered in to the yard (step "sale").
function DockedScreensTest:orderIn()
    local hauler, fighter = PlayerFleet:ships()[1], PlayerFleet:ships()[2]
    local sale = PlayerShipSales.saleOf(self.yard, hauler)
    self:check(sale ~= nil and PlayerShipSales.blocker(self.yard, sale) == "away"
        and PlayerShipSales:sell(self.yard, hauler.ship) == nil, "a ship that isn't docked at the yard can't be sold")
    self.hauler, self.fighter = hauler.ship, fighter.ship
    DockedScreen.show("Shipyard")
    Shipyard.state().tab, ShipyardSell.state().selected = "sell", self.hauler.id
    click("ORDER IT TO DOCK HERE")
    self.told = {}
    local notify = DockedScreen.notify
    DockedScreen.notify = function(text)
        self.told[#self.told + 1] = text
        notify(text)
    end
    PlayerFleet:command({ self.fighter }, "dock", self.yard)
    self:go("sale")
end

---The fleet's row of a ship.
---@param ship Entity
---@return PlayerFleetRow|nil
local function rowOf(ship)
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.ship == ship then return row end
    end
    return nil
end

---A used ship fetches its hull and parts less wear, a damaged one less its damage too, and less than a
---new one costs at the same yard.
function DockedScreensTest:checkSalePrice()
    local defense = self.hauler:get(ConstructComponents.Defense)
    defense:setCurrentHealth(defense:getMaxHealth())
    local whole = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    defense:setCurrentHealth(defense:getMaxHealth() * 0.5)
    local worn = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    self:check(whole.damage == 0 and #whole.parts > 0
        and whole.price == whole.hull.price + whole.modules - whole.wear,
        "a ship sells for its hull and parts less wear")
    self:check(math.abs(worn.damage - worn.hull.price / 2) <= 1 and worn.price < whole.price,
        "a ship at half its hull's health loses half its hull's price")
    local offer = PlayerShipyard.offerOf(self.yard, "Hauler", true)
    self:check(whole.price < offer.price, "a hauler sells for less than a new one costs")
    local guns = 0
    for _, part in ipairs(PlayerShipSales.saleOf(self.yard, rowOf(self.fighter)).parts) do
        if part.type == "weapon" then guns = guns + 1 end
    end
    self:check(guns > 0, "a fighter's price counts its guns")
end

---The yard buys no ship whose cargo the player's hold has no room for, or that it can't pay for.
---@param steel integer
function DockedScreensTest:checkSaleBlocked(steel)
    local cargo = self.hauler:get(Economy.Inventory)
    local much = InventoryManager:getRoomFor(cargo, steel)
    InventoryManager:add(cargo, steel, much)
    local price, why = PlayerShipSales:sell(self.yard, self.hauler)
    self:check(price == nil and why == "hold", "a ship whose cargo doesn't fit the player's hold isn't sold")
    InventoryManager:remove(cargo, steel, much)
    local account = AccountManager:accountOf(self.yard)
    Log.Info("DockedScreens: the yard has %d credits", account:getAccountBalance())
    account:setAccountBalance(0)
    price, why = PlayerShipSales:sell(self.yard, self.hauler)
    self:check(price == nil and why == "funds" and Registry:hasEntity(self.hauler),
        "a yard that can't pay buys no ship")
    account:setAccountBalance(100000)
end

---The hauler sold, with cargo aboard: what it leaves behind, to the credit.
function DockedScreensTest:sellHauler()
    local ship, yard, player = self.hauler, self.yard, PlayerManager:getPlayer()
    local steel, hullItem = Items.RefinedMaterials.Steel.id, PlayerShipyard.hullItemOf("Hauler").id
    self:checkSalePrice()
    self:checkSaleBlocked(steel)
    local hold, stock = self.playerShip:get(Economy.Inventory), yard:get(Economy.Inventory)
    InventoryManager:add(ship:get(Economy.Inventory), steel, 2)
    local aboard = PlayerShipSales.cargoOf(ship)[steel]
    local crew, ashore = #PeopleManager:membersOf(ship), #PeopleManager:unassigned(player)
    local credits, ships = PlayerManager:credits(), booked("ships")
    local held, hulls = InventoryManager:count(hold, steel), InventoryManager:count(stock, hullItem)
    local price, why = PlayerShipSales:sell(yard, ship)
    self:check(price ~= nil and PlayerManager:credits() == credits + price,
        "the yard pays what the ship is worth (" .. tostring(price or why) .. ")")
    self:check(price ~= nil and booked("ships") == ships + price, "the ledger books the ship sold")
    self:check(#PlayerFleet:ships() == 1 and not Registry:hasEntity(ship), "a ship sold leaves the fleet and the scene")
    self:check(InventoryManager:count(hold, steel) == held + aboard, "its cargo goes into the player's hold")
    self:check(crew > 0 and #PeopleManager:unassigned(player) == ashore + crew, "its crew stays on the player's books")
    self:check(InventoryManager:count(stock, hullItem) == hulls + 1, "its hull goes into the yard's stock")
end

-- What the sale step does at each frame once both ships are docked.
local SALE = {
    [2] = function(self) ShipyardSell.state().selected = self.hauler.id end,
    [4] = function(self)
        local defense = self.hauler:get(ConstructComponents.Defense)
        defense:setCurrentHealth(defense:getMaxHealth() * 0.82)
        InventoryManager:add(self.hauler:get(Economy.Inventory), Items.RefinedMaterials.Steel.id, 2)
    end,
    [40] = function(self) if SHOTS then self.shotPending = "Shipyard sell docked" end end,
    [42] = function(self)
        self:checkFits("Shipyard sell")
        self:sellHauler()
        ShipyardSell.state().selected = self.fighter.id
    end,
    [70] = function() click("SELL") end,
    [74] = function(self)
        self:check(ShipyardSell.state().asking == self.fighter.id, "Sell asks before a ship is sold")
        if SHOTS then self.shotPending = "Shipyard sell confirm" end
    end,
    [78] = function() click("CONFIRM") end,
    [82] = function(self)
        self:check(#PlayerFleet:ships() == 0 and not Registry:hasEntity(self.fighter), "Confirm sells the ship")
        local sold = 0
        for _, move in ipairs(PlayerFinances:moves()) do
            if move.category == "ships" and move.amount > 0 and move.party == self.yard.id then sold = sold + 1 end
        end
        self:check(sold == 2, "the finances list both ships sold to the yard")
    end,
    -- The game goes on without the ships, and the tab without any to sell.
    [130] = function(self)
        self:checkFits("empty Shipyard sell")
        if SHOTS then self.shotPending = "Shipyard sell none" end
    end,
    [134] = function(self) self:finishTest() end,
}

---Step "sale": once both ships are docked, checks and sells the hauler, then the fighter on the screen.
function DockedScreensTest:sellShips()
    if not self.saleFrame then
        if self.stepFrames == 10 then
            self:check(PlayerShipSales.isCalledTo(self.yard, self.hauler), "the Shipyard orders a ship in to dock")
            local told = 0
            for _, text in ipairs(self.told) do
                if text:find("^Hauler.*docking at") then told = told + 1 end
            end
            self:check(told == 1, "the top strip tells the player of the order, once")
            if SHOTS then self.shotPending = "Shipyard sell ordered" end
        end
        local docked = PlayerShipSales.isDockedAt(self.yard, self.hauler)
            and PlayerShipSales.isDockedAt(self.yard, self.fighter)
        if not docked then return end
        self:check(not DockingSystem.yieldRule(self.hauler) and not DockingSystem.yieldRule(self.fighter),
            "ships ordered in keep their ports while the player is docked there")
        self.saleFrame = 0
    end
    self.saleFrame = self.saleFrame + 1
    local act = SALE[self.saleFrame]
    if act then act(self) end
end

-- Each step's method, by the step's name.
local STEPS = {
    place = DockedScreensTest.placeShip,
    reach = DockedScreensTest.dockInReach,
    docking = DockedScreensTest.setUpDocked,
    screens = DockedScreensTest.showScreens,
    sale = DockedScreensTest.sellShips,
}

---The Global market's data: the price history has each market's prices, and a course plotted while
---docked is kept for undocking.
function DockedScreensTest:checkGlobalMarket()
    local sampled = false
    for _, row in ipairs(PlayerIntel:market()) do
        for _, price in ipairs(row.prices) do
            sampled = sampled or PriceHistory:priceSince(price.station.id, row.itemId, 3600) ~= nil
        end
    end
    self:check(sampled, "the price history samples the markets' prices")
    local target = PlayerIntel:stations()[1]
    PlayerDockingSystem:setCourse(target and target.station)
    self:check(target ~= nil and PlayerDockingSystem:getCourse() == target.station,
        "a course plotted while docked is kept")
    PlayerDockingSystem:setCourse(nil)
end

---Books moves for the operation's report through the game's own paths: a harbour fee its ship pays,
---a contractor its step pays out of escrow, and a hit on its ship.
function DockedScreensTest:makeReportMoves()
    local hauler = PlayerFleet:ships()[1]
    if not (self.run and self.run.project and hauler) then return end
    self.feePaid = AccountManager:payUpTo(hauler.ship, self.yard, FEE, "harbour")
    -- Guards may have spent the step's escrow: topped up first, as Add funds does.
    ProjectManager:fund(self.run.project, CONTRACTOR)
    self.contractorPaid = ProjectManager:pay(self.run.project, self.yard, CONTRACTOR, "contract")
    DamageEvents:report(hauler.ship.id, self.yard, 5)
    PlayerReports:flush()
end

---The operation's project report: its escrow as funds, the fee and the contractor as its lines, the hit
---in its log, and today's result.
function DockedScreensTest:checkReports()
    local report
    for _, r in ipairs(PlayerReports:list("projects")) do
        if r.kind == "operation" and self.run and r.operation == self.run.operation then report = r end
    end
    self:check(report ~= nil, "the operation has a project report")
    if not report then return end
    local funds, fee, contractor, hit = false, false, false, false
    for _, e in ipairs(report.entries) do
        funds = funds or (e.type == "funds" and e.amount > 0)
        fee = fee or (e.type == "money" and e.category == "harbour" and e.amount <= -FEE)
        contractor = contractor or (e.type == "money" and e.category == "contractors" and e.amount <= -CONTRACTOR)
        hit = hit or e.type == "attacked"
    end
    self:check(funds, "the report logs the step's escrow as funds put in")
    self:check(self.feePaid == FEE and fee, "the report books the harbour fee its ship paid")
    self:check(self.contractorPaid == CONTRACTOR and contractor, "the report books the contractor its step paid")
    self:check(hit and PlayerReports:underThreat(report), "the report logs the hit on its ship")
    local day = PlayerReports.dayOf(require('Modules.Economy.Systems.MarketplaceSystem'):now())
    local _, expenses, result = PlayerReports:totals(report, day)
    self:check(expenses >= FEE + CONTRACTOR and result <= -(FEE + CONTRACTOR),
        "today's result counts the fee and the contractor, not the escrow")
end

---The Finances screen's data: the net worth is its parts' sum, this period books the ships bought,
---and the book keeps the moves with what they were for.
function DockedScreensTest:checkFinances()
    local worth = PlayerFinances:worth()
    self:check(worth.credits == PlayerManager:credits()
        and worth.total == worth.credits + worth.goods + worth.orders, "the net worth adds up its parts")
    self:check((PlayerFinances:period(0).ships or 0) < 0, "this period books the ships bought")
    local shipMove, tradeMove = false, false
    for _, move in ipairs(PlayerFinances:moves()) do
        shipMove = shipMove or (move.category == "ships" and move.amount < 0 and move.party == self.yard.id)
        tradeMove = tradeMove or (move.category == "purchases" and move.item ~= nil and (move.quantity or 0) > 0)
    end
    self:check(shipMove, "the book keeps the ship bought, paid to the yard")
    self:check(tradeMove or not self.boughtCargo, "the book keeps the cargo bought, with the item and how many")
end

---@param data EventData
function DockedScreensTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.testDone or not self.playerShip then return end
    self.stepFrames = (self.stepFrames or 0) + 1
    local now = require('Modules.Economy.Systems.MarketplaceSystem'):now()
    self.stepStart = self.stepStart or now
    if now - self.stepStart > STEP_S then
        self:check(false, "step '" .. tostring(self.step) .. "' in time")
        return self:finishTest()
    end
    STEPS[self.step or "place"](self)
end

return DockedScreensTest
