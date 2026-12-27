-- Docked screens testbed: starts the game into the default scenario with its economy, docks the player's
-- ship at the shipyard with credits to spend, buys a hauler and a fighter (the test stocks the yard's
-- hulls) and some cargo, then opens each built docked screen in turn (Commodities, Cargo hold, Fleets,
-- Projects, Contracts, Shipyard, Factions, Finances, Ship overview, Loadout, Global market, Data &
-- intel, Cartographic Agency), drawing each for a while (Data & intel with a danger hotspot and a new
-- mission, told in the top strip), and checks that each draws (no Lua error ends
-- the run), fits the window at the layout's scale (so the docked frame keeps one scale from screen to
-- screen) and shows what it should; the Contracts screen is drawn with a patrol taken, so its panel
-- shows over the list, and a long message in the top strip; the Factions screen with more factions than
-- it has room for, one with a long name; the Fleets screen and the Ship overview with a ship's name as
-- long as one gets; a click on the ship's name types in it, and what was typed is its name once the
-- screen changes; while a text field is typed in, the keys that undock, build the world again and open
-- photo mode wait; the Cargo hold moves goods to the warehouse at the yard, which sell from it and come
-- back; the Loadout screen draws a mount's card, the reactor's and the
-- mining laser's; the Ship overview reads the power, the capacitor's charge, each gun's weapon group and
-- what the hold sells for; the Shipyard prices each ship as its hull plus its modules, charges that,
-- names a fighter's guns (the fighter bought carries them), offers the kind's next design after a sale,
-- counts the yard's hulls, asks before a Buy and works a design out again for another player. An
-- operation whose step names the hauler assigns it while it runs, the ledger books the ships bought, the
-- finances add up the net worth, book the period and keep the moves, and the price history samples the
-- markets; the Global market is drawn with a course plotted to where a good in the hold sells best, one
-- course takes the place of another, plotting it again clears it, none is plotted to a station that turns
-- the player away, and undocking at the end flies it; the Cargo hold's sale sells part of a stack
-- (the hold, the credits and the ledger follow); the operation's project report books its escrow as
-- funds, and a harbour fee its ship paid, a contractor its step paid and a hit on its ship as its
-- own; an Escort task fails when the ship is lost, and an emptied operations library isn't seeded
-- again. With LTHEORY_DOCKED_SHOTS=<dir> it saves a screenshot of each screen there (and of the
-- reactor's card). Before the ship undocks, the player's other two are ordered in to the yard and sold
-- (`Support/DockedSaleSteps.lua`). The Ship overview is shot with a damaged hull and what its repair costs.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_DOCKED_SHOTS=/tmp/docked ./bin/ltr.exe Testbeds/DockedScreens
--
-- Design: doc/script/docked-screens.md

local Registry            = require('Core.ECS.Registry')
local PhysicsComponents   = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Scenarios           = require('Config.Scenarios')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local Economy             = require('Modules.Economy.Components')
local Items               = require('Shared.Registries.Items')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipyard      = require('Modules.Player.Managers.PlayerShipyard')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local PlayerWarehouse     = require('Modules.Player.Managers.PlayerWarehouse')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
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
local ShipRepair          = require('Modules.Docking.Managers.ShipRepair')
local CoreComponents      = require('Modules.Core.Components')
local PlayerIntel         = require('Modules.Player.Managers.PlayerIntel')
local PriceHistory        = require('Modules.Economy.Systems.PriceHistorySystem')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Loadout             = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local CargoHold           = require('UI.HmGui.Views.Gameplay.Docked.CargoHold')
local Commodities         = require('UI.HmGui.Views.Gameplay.Docked.Commodities')
local ShipOverviewHold    = require('UI.HmGui.Views.Gameplay.Docked.ShipOverviewHold')
local Finances            = require('UI.HmGui.Views.Gameplay.Docked.Finances')
local Fleets              = require('UI.HmGui.Views.Gameplay.Docked.Fleets')
local GlobalMarket        = require('UI.HmGui.Views.Gameplay.Docked.GlobalMarket')
local Shipyard            = require('UI.HmGui.Views.Gameplay.Docked.Shipyard')
local FleetsLook          = require('UI.HmGui.Views.Gameplay.Docked.FleetsLook')
local Style               = require('UI.HmGui.Views.Gameplay.Docked.Style')
local TextField           = require('UI.HmGui.Views.Gameplay.Docked.TextField')
local GeneralActions      = require('Input.ActionBindings.GeneralActions')
local PhotoActions        = require('Input.ActionBindings.PhotoActions')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local PhotoModeSystem     = require('Modules.Cameras.Systems.PhotoModeSystem')
local HullIconDefs        = require('Shared.Definitions.HullIconDefs')
local HullClasses         = require('Shared.Economy.HullClasses')
local Reputation          = require('Modules.Factions.Managers.Reputation')
local SensorHudStyle      = require('UI.HmGui.Components.Hud.Sensor.SensorHudStyle')
local DockedSaleSteps     = require('States.App.Tests.Support.DockedSaleSteps')
local Game                = require('States.App.LTheoryRedux')

---@class DockedScreensTestbed: LimitTheoryRedux
local DockedScreensTest = Subclass("DockedScreensTestbed", Game)
for name, step in pairs(DockedSaleSteps) do DockedScreensTest[name] = step end

local booked = DockedSaleSteps.booked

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
-- A ship's name as long and as wide as one gets.
local WIDE_NAME = ("W"):rep(PlayerFleet.NAME_LENGTH)
-- What the test types over it.
local TYPED_NAME = "The Wandering Merchant I"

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
---hauler lacks the equipment for (Mine), shot and closed. The hauler has the longest name; the screen's
---own shot is of the fighter, with a short one.
function DockedScreensTest:fleetsPopup(frame)
    local hauler, fighter = PlayerFleet:ships()[1], PlayerFleet:ships()[2]
    if frame == 2 and fighter then
        PlayerFleet:setInGroup(hauler.ship, 1, true)
        PlayerFleet:setInGroup(fighter.ship, 1, true)
        PlayerFleet:setInGroup(fighter.ship, 3, true)
        self:check(PlayerFleet:rename(hauler.ship, WIDE_NAME) == WIDE_NAME, "a ship takes the longest name")
    end
    if frame == 12 and hauler then
        Fleets.state().selected = hauler.ship.id
        Fleets.state().popup = { ship = hauler.ship, name = hauler.name, order = "mine" }
    end
    if frame == 22 then
        if SHOTS then self.shotPending = "Fleets popup" end
        self:checkFits("Fleets with the longest name")
    end
    if frame == 24 then
        Fleets.state().selected = fighter.ship.id
        self:check(Fleets.state().popup ~= nil, "the fleets screen asks before Mine orders for a ship without a laser")
        Fleets.state().popup = nil
    end
end

---The market's rows and estimates with a contract's fee and a standing in them, or as they are again.
---@param on boolean
function DockedScreensTest:tallestOrder(on)
    PlayerTrade.rows, PlayerTrade.estimate = nil, nil -- the class's
    if not on then return end
    local rows, estimate = PlayerTrade.rows, PlayerTrade.estimate
    PlayerTrade.rows = function(...)
        local list = rows(...)
        for _, row in ipairs(list) do row.fee = math.max(row.fee, 2) end
        return list
    end
    PlayerTrade.estimate = function(...)
        local e = estimate(...)
        e.fee, e.standingPercent, e.standing = math.max(e.fee, 8), 2, "Neutral"
        return e
    end
end

---The Commodities screen: the buy form shot, then a sale out of the warehouse here, as the Cargo hold's
---Order on Commodities opens it, with the order form at its tallest: a delivery contract for the item and a
---standing that changes the tax (`tallestOrder`).
function DockedScreensTest:warehouseOrder(frame)
    if frame == 2 then self:tallestOrder(true) end
    if frame == SCREEN_FRAMES - 2 then self:tallestOrder(false) end
    if frame == 22 and SHOTS then self.shotPending = "Commodities buy" end
    if frame == 24 and self.sellItem then Commodities.choose(self.sellItem, "warehouse") end
end

---Runs `act` with `binding` read as pressed this frame.
---@param binding table
---@param act fun()
local function pressing(binding, act)
    binding.isPressed = function() return true end
    local ok, err = pcall(act)
    binding.isPressed = nil -- the class's again
    if not ok then error(err, 0) end
end

---The next text field drawn reads the mouse as pressed on it, and is kept as `self.clicked`.
function DockedScreensTest:clickField()
    local draw, hover, pressed = TextField.draw, Style.hover, Style.pressed
    local function yes() return true end
    TextField.draw = function(field, args)
        self.clicked = field
        TextField.draw, Style.hover, Style.pressed = draw, yes, yes
        draw(field, args)
        Style.hover, Style.pressed = hover, pressed
    end
end

---The Ship overview with the longest name on the ship flown and its hull damaged, with the repair's price;
---then with its name clicked and typed over,
---which is left at that when the next screen opens (`checkScreenData` reads the name).
function DockedScreensTest:typesName(frame)
    if frame == 2 then
        self:check(PlayerFleet:rename(self.playerShip, WIDE_NAME) == WIDE_NAME
            and PlayerShipInfo:summary().name == WIDE_NAME, "the ship flown takes the longest name")
    end
    local health = self.playerShip:get(CoreComponents.Health)
    if frame == 2 then
        health:setCurrentHealth(health:getMaxHealth() * 0.6)
        local quote, station = ShipRepair:offer(self.playerShip)
        self:check(quote ~= nil and quote.total > 0 and station == self.yard,
            "its damaged hull has a repair on offer (" .. tostring(quote and quote.total) .. ")")
    end
    if frame == 12 then self:keysWait() end
    if frame == SCREEN_FRAMES - 4 then self:clickField() end
    if frame == SCREEN_FRAMES - 2 then
        self:check(self.clicked ~= nil and self:capturesText(), "a click on the ship's name types in it")
        self.clicked.view.state.textData():setText(TYPED_NAME)
    end
    if frame == SCREEN_FRAMES - 1 then
        health:setCurrentHealth(health:getMaxHealth())
        if SHOTS then self.shotPending = "Ship overview typed" end
    end
end

---With a text field typed in (the test says so in the field's place), the letters that undock, build the
---world again and open photo mode are the field's, and so are the scenario's own keys: the ship stays
---docked, in the same world, with the camera as it was.
function DockedScreensTest:keysWait()
    self:check(not self:capturesText(), "nothing is typed in until a field is clicked")
    local isTyping, onInput, rebuilt, read = TextField.isTyping, self.scenario.onInput, false, false
    TextField.isTyping = function() return true end
    self.regenerateScenario = function() rebuilt = true end
    self.scenario.onInput = function() read = true end
    pressing(ShipActions.Dock, function() self:updateDocking() end)
    pressing(ShipActions.Undock, function() self:updateDocking() end)
    pressing(GeneralActions.Regenerate, function() self:handleGameKeys(0) end)
    pressing(PhotoActions.Toggle, function() self:handleFilmingInput(0) end)
    TextField.isTyping, self.regenerateScenario = isTyping, nil -- the class's again
    self.scenario.onInput = onInput
    self:check(PlayerDockingSystem:isDocked(), "typing F or J into a field doesn't undock")
    self:check(not rebuilt, "typing B into a field doesn't build the world again")
    self:check(not read, "typing into a field doesn't press the scenario's own keys")
    self:check(not PhotoModeSystem:isActive(), "typing O into a field doesn't open photo mode")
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

---The Global market screen, on a good that sells best at another station: one of it is put in the hold
---and the course to that station plotted, as its button does.
function DockedScreensTest:sellCourse(frame)
    if frame ~= 2 then return end
    for _, row in ipairs(PlayerIntel:market()) do
        local buy, sell = GlobalMarket.tradeOf(row, self.yard)
        if sell and not sell.here then
            self.buyStop, self.sellStop = buy, sell
            InventoryManager:add(self.playerShip:get(Economy.Inventory), row.itemId, 1)
            GlobalMarket.choose(row.itemId)
            GlobalMarket.toggleCourse(DockedScreen, sell)
            break
        end
    end
    self:check(self.sellStop ~= nil and PlayerDockingSystem:getCourse() == self.sellStop.station,
        "a course is plotted to the station a good sells best at")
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
    self:check(hauler.sizeTier == HullClasses:tierOf("Hauler") and fighter.armed and not hauler.armed
        and not hauler.mines, "the fleet reads each ship's hull and what it carries")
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
    local large = HullClasses:tierOf("Freighter")
    self:check(HullIconDefs.of(large).count == large and SensorHudStyle.hullIcon({ kind = "ship", sizeTier = large })
        == HullIconDefs.byTier[large], "the HUD and the docked screens share the hull icons")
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

---Moves goods to the warehouse at the yard as the Cargo hold's Move does, sells one from there and
---takes one back.
function DockedScreensTest:checkCargoMoves()
    if not self.sellItem then return end
    local item, inventory = self.sellItem, self.playerShip:get(Economy.Inventory)
    local function stored() return PlayerWarehouse:info(self.yard).goods[item] or 0 end
    local held, before = InventoryManager:count(inventory, item), stored()
    local told = nil
    local ctx = { station = self.yard, notify = function(text) told = text end, refresh = function() end }
    local moved = CargoHold.move(ctx, item, 1, "hold")
    self:check(moved == 1 and InventoryManager:count(inventory, item) == held - 1 and stored() == before + 1
        and told ~= nil and told:find("^Moved") ~= nil, "goods move from the hold to the warehouse, and it is told")
    local credits = PlayerManager:credits()
    self:check(CargoHold.sell(ctx, item, 1, "warehouse") == 1 and stored() == before
        and InventoryManager:count(inventory, item) == held - 1 and PlayerManager:credits() > credits,
        "the warehouse sells here, and the hold keeps its goods")
    self:check(CargoHold.move(ctx, item, 1, "warehouse") == 1 and InventoryManager:count(inventory, item) == held,
        "goods move back to the hold")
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
---stack the yard bids for, for the Cargo hold's sale, with as many in the warehouse.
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
            PlayerWarehouse:store(self.yard, row.itemId, 4)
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
    self:check(not self:capturesText() and PlayerShipInfo:summary().name == TYPED_NAME,
        "a name being typed is kept when the screen changes")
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
    self:checkCargoMoves()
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

---The Ship overview's data: the ship, the power its modules supply and draw, the capacitor's charge,
---each gun's weapon group, and the hold's goods with what they sell for here
---and at the best bids known.
function DockedScreensTest:checkShipOverview()
    local summary = PlayerShipInfo:summary()
    self:check(summary ~= nil and summary.maxSpeed > 0 and summary.cargoCapacity > 0,
        "the ship overview reads the ship")
    if not summary then return end
    self:check(summary.power ~= nil and summary.power.output > 0 and #summary.power.draws > 0,
        "the ship overview reads the reactor's output and what the modules draw")
    local pool = summary.capacitor
    self:check(pool ~= nil and pool.maxCharge > 0 and pool.rate > 0, "the ship overview reads the capacitor's charge")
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

---A danger hotspot at the yard and a new mission's notice, for the Data & intel screen.
function DockedScreensTest:dangerAndNews()
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    require('Modules.Factions.Systems.ThreatSystem'):addDanger(body:getPos(), 5)
    require('Modules.UI.Systems.MissionRenderSystem').card = nil
    require('Modules.Missions.Systems.MissionSystem').notices = { { kind = "new", title = "A lead", text = "" } }
end

---Step "screens": opens each screen in turn for SCREEN_FRAMES frames (asking for its shot near the
---end), then checks what they read and orders the first ship in to be sold.
function DockedScreensTest:showScreens()
    if SCREENS[self.screenIndex] == "Loadout" then self:loadoutCards(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Global market" then self:sellCourse(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Fleets" then self:fleetsPopup(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Contracts" then self:takenContract(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Factions" then self:manyFactions(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Commodities" then self:warehouseOrder(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Shipyard" then self:shipyardAsk(self.stepFrames % SCREEN_FRAMES) end
    if SCREENS[self.screenIndex] == "Ship overview" then self:typesName(self.stepFrames % SCREEN_FRAMES) end
    if self.stepFrames % SCREEN_FRAMES ~= 1 then
        if self.stepFrames % SCREEN_FRAMES == SCREEN_FRAMES - 5 then
            if SHOTS then self.shotPending = SCREENS[self.screenIndex] end
            self:checkFits(SCREENS[self.screenIndex])
            if SCREENS[self.screenIndex] == "Data & intel" then
                local told = DockedScreen.message(0)
                self:check(told == "NEW MISSION: A lead",
                    "a new mission is told in the top strip (" .. tostring(told) .. ")")
            end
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
        if name == "Data & intel" then self:dangerAndNews() end
        self:check(DockedScreen.show(name), "the " .. name .. " screen opens")
        return
    end
    self:checkScreenData()
    self:checkOperations()
    self:orderIn()
end

---Undocks on the course to the selling station, once the ships are sold (`DockedSaleSteps`).
function DockedScreensTest:undockOnCourse()
    if not self.sellStop then return self:finishTest() end
    GlobalMarket.toggleCourse(DockedScreen, self.sellStop)
    self:check(PlayerDockingSystem:undock(), "the player undocks")
    self:go("undocking")
end

---Step "undocking": once the ship is out of its port, the autopilot flies the course plotted.
function DockedScreensTest:flyCourse()
    if PlayerDockingSystem.docking then return end
    local autoPilot = self.playerShip:get(ConstructComponents.AutoPilot)
    self:check(autoPilot:isActive() and autoPilot:getTargetEntity() == self.sellStop.station,
        "undocking flies the course to the selling station")
    self:finishTest()
end

-- Each step's method, by the step's name.
local STEPS = {
    place = DockedScreensTest.placeShip,
    reach = DockedScreensTest.dockInReach,
    docking = DockedScreensTest.setUpDocked,
    screens = DockedScreensTest.showScreens,
    sale = DockedScreensTest.sellOne,
    ask = DockedScreensTest.sellOnScreen,
    undocking = DockedScreensTest.flyCourse,
}

---The Global market's data: the price history has each market's prices; the course plotted on the
---screen is kept, another station's takes its place, and plotting that one again clears it. A station
---that turns the player away gets no course, says why, and leaves the one plotted.
function DockedScreensTest:checkGlobalMarket()
    local sampled = false
    for _, row in ipairs(PlayerIntel:market()) do
        for _, price in ipairs(row.prices) do
            sampled = sampled or PriceHistory:priceSince(price.station.id, row.itemId, 3600) ~= nil
        end
    end
    self:check(sampled, "the price history samples the markets' prices")
    if not self.sellStop then return end
    self:check(PlayerDockingSystem:getCourse() == self.sellStop.station, "a course plotted while docked is kept")
    GlobalMarket.toggleCourse(DockedScreen, self.buyStop)
    self:check(PlayerDockingSystem:getCourse() == self.buyStop.station, "another course takes its place")
    -- Every station made to refuse the player, for this one call.
    local refusal, told = Reputation.refusal, nil
    Reputation.refusal = function() return "your standing is Hostile" end
    GlobalMarket.toggleCourse({ notify = function(text) told = text end }, self.sellStop)
    Reputation.refusal = refusal
    self:check(PlayerDockingSystem:getCourse() == self.buyStop.station and told ~= nil
        and told:find("your standing is Hostile", 1, true) ~= nil,
        "no course is plotted to a station that turns the player away, and the message says why")
    GlobalMarket.toggleCourse(DockedScreen, self.buyStop)
    self:check(PlayerDockingSystem:getCourse() == nil, "plotting the same course again clears it")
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
        and worth.total == worth.credits + worth.goods + worth.orders + worth.stations, "the net worth adds up its parts")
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
