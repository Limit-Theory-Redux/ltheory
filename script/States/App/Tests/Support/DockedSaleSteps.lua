-- The steps of the docked screens testbed before it undocks (`Testbeds/DockedScreens.lua`, whose
-- methods these become): the test's two ships are ordered in to the shipyard with the Sell tab's own
-- button and sold, at their hull and parts less damage (their modules' too) and wear, and never while a
-- ship is away, its cargo doesn't fit the player's hold or the yard can't pay, nor for more than its
-- usual worth when the player drove a price up: the hauler checked to the credit (the credits, the
-- ledger, the fleet, its cargo, its crew and the yard's stock follow), the fighter with Sell and
-- Confirm. The one picked keeps its port from the traders.

local Registry            = require('Core.ECS.Registry')
local Economy             = require('Modules.Economy.Components')
local Items               = require('Shared.Registries.Items')
local StartPrices         = require('Shared.Economy.StartPrices')
local CoreComponents      = require('Modules.Core.Components')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local AgentCommands       = require('Modules.Economy.Managers.AgentCommands')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local Fitting             = require('Modules.Fitting.Components')
local ShipFit             = require('Modules.Fitting.ShipFit')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local ShipPrices          = require('Modules.Spawning.Managers.ShipPrices')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerFinances      = require('Modules.Player.Systems.PlayerFinancesSystem')
local PlayerShipSales     = require('Modules.Player.Managers.PlayerShipSales')
local PlayerShipyard      = require('Modules.Player.Managers.PlayerShipyard')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Shipyard            = require('UI.HmGui.Views.Gameplay.Docked.Shipyard')
local ShipyardSell        = require('UI.HmGui.Views.Gameplay.Docked.ShipyardSell')
local Style               = require('UI.HmGui.Views.Gameplay.Docked.Style')

local SHOTS = os.getenv('LTHEORY_DOCKED_SHOTS')

---@class DockedSaleSteps
local DockedSaleSteps = {}

---The amount the ledger books under a category.
---@param category string
---@return number
function DockedSaleSteps.booked(category)
    for _, row in ipairs(PlayerFinances:categories()) do
        if row.category == category then return row.amount end
    end
    return 0
end
local booked = DockedSaleSteps.booked

---Clicks a button of the docked screens by its text, in the next frame drawn (one shown dim takes no
---click, as ever).
---@param title string
function DockedSaleSteps.click(title)
    local button = Style.button
    Style.button = function(text, width, height, look, size)
        local clicked = button(text, width, height, look, size)
        if text ~= title or look == Style.Button.Off then return clicked end
        Style.button = button
        return true
    end
end
local click = DockedSaleSteps.click

---Orders the ship picked on the Sell tab in to the yard with the tab's own button.
---@param ship Entity
local function orderPicked(ship)
    ShipyardSell.state().selected = ship.id
    click("ORDER IT TO DOCK HERE")
end

---A ship can't be sold while it is away; the hauler is ordered in to the yard (step "sale").
function DockedSaleSteps:orderIn()
    local hauler, fighter = PlayerFleet:ships()[1], PlayerFleet:ships()[2]
    local sale = PlayerShipSales.saleOf(self.yard, hauler)
    self:check(sale ~= nil and PlayerShipSales.blocker(self.yard, sale) == "away"
        and PlayerShipSales:sell(self.yard, hauler.ship) == nil, "a ship that isn't docked at the yard can't be sold")
    self.hauler, self.fighter = hauler.ship, fighter.ship
    DockedScreen.show("Shipyard")
    Shipyard.state().tab = "sell"
    orderPicked(self.hauler)
    self.told = {}
    local notify = DockedScreen.notify
    DockedScreen.notify = function(text)
        self.told[#self.told + 1] = text
        notify(text)
    end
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

---The hauler's modules at half their health take half their price off it, besides what its hull's damage does.
---@param before ShipSale With its modules whole
function DockedSaleSteps:checkModuleDamage(before)
    local halves, modules = {}, 0
    for _, slot in ipairs(self.hauler:get(Fitting.Slots):getSlots()) do halves[slot.id] = 0.5 end
    ShipFit.setWear(self.hauler, halves)
    local sale = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    for _, part in ipairs(sale.parts) do modules = modules + (part.type == "weapon" and 0 or part.price) end
    self:check(before.moduleDamage == 0 and modules > 0 and math.abs(sale.moduleDamage - modules / 2) <= 1
        and sale.modules == before.modules and sale.price < before.price,
        "modules at half their health lose half their price")
    ShipFit.repairModules(self.hauler, 1)
end

---A used ship fetches its hull and parts less wear, a damaged one less its damage too, and less than a
---new one costs at the same yard.
function DockedSaleSteps:checkSalePrice()
    local health = self.hauler:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth())
    ShipFit.repairModules(self.hauler, 1)
    local whole = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    health:setCurrentHealth(health:getMaxHealth() * 0.5)
    local worn = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    self:check(whole.damage == 0 and #whole.parts > 0
        and whole.price == whole.hull.price + whole.modules - whole.wear,
        "a ship sells for its hull and parts less wear")
    self:check(math.abs(worn.damage - worn.hull.price / 2) <= 1 and worn.price < whole.price,
        "a ship at half its hull's health loses half its hull's price")
    self:checkModuleDamage(worn)
    local offer = PlayerShipyard.offerOf(self.yard, "Hauler", true)
    self:check(whole.price < offer.price, "a hauler sells for less than a new one costs")
    local guns = 0
    for _, part in ipairs(PlayerShipSales.saleOf(self.yard, rowOf(self.fighter)).parts) do
        if part.type == "weapon" then guns = guns + 1 end
    end
    self:check(guns > 0, "a fighter's price counts its guns")
end

---The yard pays for a used ship by its usual worth at most (`PlayerShipSales.MOST_FACTOR`): not by a price
---the player drove up with a bid of their own and took back, for its parts or for its hull.
function DockedSaleSteps:checkPriceDriven()
    local market, circuitry = self.yard:get(Economy.Marketplace), Items.Intermediates.Circuitry
    local hull, most = PlayerShipyard.hullItemOf("Hauler").id, PlayerShipSales.MOST_FACTOR
    local before = { [circuitry.id] = market:getMarketPrice(circuitry.id), [hull] = market:getMarketPrice(hull) }
    local bid = PlayerTrade:place(self.yard, circuitry.id, "buy", 1, StartPrices:of(circuitry.id) * 10)
    MarketplaceSystem:updateMarketplace(market)
    self:check(bid ~= nil and PlayerTrade:cancel(bid), "a high bid for circuitry is placed and taken back")
    market:setMarketPrice(hull, StartPrices:of(hull) * 10)
    self:check(ShipPrices.marketFactor(self.yard, circuitry) > 2 * most,
        "the price of circuitry stays where the bid put it")
    local sale = PlayerShipSales.saleOf(self.yard, rowOf(self.hauler))
    local usual = ShipPrices.partsOf(self.hauler:get(Fitting.Slots), {})
    local capped = #sale.parts == #usual
    for i, part in ipairs(usual) do capped = capped and sale.parts[i].price <= part.price * most + 1 end
    self:check(capped, "the parts of a used ship don't sell for more than they are usually worth")
    self:check(sale.hull.price <= StartPrices:of(hull) * most, "nor does its hull")
    for _, id in ipairs({ circuitry.id, hull }) do market:setMarketPrice(id, before[id]) end
end

---The yard buys no ship whose cargo the player's hold has no room for, or that it can't pay for.
---@param steel integer
function DockedSaleSteps:checkSaleBlocked(steel)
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
function DockedSaleSteps:sellHauler()
    local ship, yard, player = self.hauler, self.yard, PlayerManager:getPlayer()
    local steel, hullItem = Items.RefinedMaterials.Steel.id, PlayerShipyard.hullItemOf("Hauler").id
    self:checkSalePrice()
    self:checkPriceDriven()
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

---A ship docked at one station and ordered to dock at another leaves its port for it; ordered to dock where
---it is, it stays.
function DockedSaleSteps:checkLeavesPort()
    local agent, left = PeopleManager:commandOf(self.hauler, Economy.EconomyAgent), 0
    local yard, activity = agent.commandTargetId, agent.activity
    DockingSystem.undock = function() left = left + 1 end
    agent.commandApplied = false
    AgentCommands:apply(self.hauler, agent)
    self:check(left == 0 and agent.commandApplied, "a ship ordered to dock where it is docked stays")
    agent.commandTargetId, agent.commandApplied = self.playerShip.id, false -- any id but the yard's
    AgentCommands:apply(self.hauler, agent)
    self:check(left == 1 and not agent.commandApplied, "a ship docked at another station leaves it to dock at this one")
    DockingSystem.undock = nil -- the class's again
    agent.commandTargetId, agent.commandApplied, agent.activity = yard, true, activity
end

-- What the steps do at each frame once their ship is docked: the hauler sold (step "sale"), and the
-- fighter on the screen (step "ask").
local SALE = {
    [2] = function(self)
        self:checkPortKept()
        self:checkLeavesPort()
    end,
    [4] = function(self)
        local health = self.hauler:get(CoreComponents.Health)
        health:setCurrentHealth(health:getMaxHealth() * 0.82)
        InventoryManager:add(self.hauler:get(Economy.Inventory), Items.RefinedMaterials.Steel.id, 2)
    end,
    [40] = function(self) if SHOTS then self.shotPending = "Shipyard sell docked" end end,
    [42] = function(self)
        self:checkFits("Shipyard sell")
        self:sellHauler()
        orderPicked(self.fighter)
        self.dockedFrame = nil
        self:go("ask")
    end,
}
local ASK = {
    -- (What it carries by now depends on how long the test took; the player's hold may have no room for it.)
    [2] = function(self)
        for itemId, quantity in pairs(PlayerShipSales.cargoOf(self.fighter)) do
            InventoryManager:remove(self.fighter:get(Economy.Inventory), itemId, quantity)
        end
    end,
    -- The Loadout screen shows it first (`DockedShipSteps`), and comes back here.
    [4] = function(self) self:go("loadout") end,
    [28] = function() click("SELL") end,
    [32] = function(self)
        self:check(ShipyardSell.state().asking == self.fighter.id, "Sell asks before a ship is sold")
        if SHOTS then self.shotPending = "Shipyard sell confirm" end
    end,
    [36] = function() click("CONFIRM") end,
    [40] = function(self)
        self:check(#PlayerFleet:ships() == 0 and not Registry:hasEntity(self.fighter), "Confirm sells the ship")
        local sold = 0
        for _, move in ipairs(PlayerFinances:moves()) do
            if move.category == "ships" and move.amount > 0 and move.party == self.yard.id then sold = sold + 1 end
        end
        self:check(sold == 2, "the finances list both ships sold to the yard")
        self:checkShownSold()
    end,
    -- The game goes on without the ships, and the tab without any to sell.
    [88] = function(self)
        self:checkFits("empty Shipyard sell")
        if SHOTS then self.shotPending = "Shipyard sell none" end
    end,
    [92] = function(self) self:undockOnCourse() end,
}

---Runs what a step does at each frame since its ship docked at the yard.
---@param test table
---@param ship Entity
---@param acts table<integer, fun(test: table)>
local function onceDocked(test, ship, acts)
    if not test.dockedFrame then
        if not PlayerShipSales.isDockedAt(test.yard, ship) then return end
        test.dockedFrame = 0
    end
    test.dockedFrame = test.dockedFrame + 1
    local act = acts[test.dockedFrame]
    if act then act(test) end
end

---A ship ordered in keeps its port from the traders while it is the one picked on the Sell tab, and only
---that one: a fleet ordered in doesn't shut out the yard's trade.
function DockedSaleSteps:checkPortKept()
    self:check(not DockingSystem.yieldRule(self.hauler),
        "the ship picked keeps its port while the player is docked there")
    PlayerShipSales.pick(self.fighter)
    self:check(DockingSystem.yieldRule(self.hauler), "a ship ordered in that isn't picked gives its port up")
    PlayerShipSales.pick(self.hauler)
end

---Step "sale": the hauler ordered in, then checked and sold.
function DockedSaleSteps:sellOne()
    if self.stepFrames == 10 then
        self:check(PlayerShipSales.isCalledTo(self.yard, self.hauler), "the Shipyard orders a ship in to dock")
        local told, name = 0, rowOf(self.hauler).name
        for _, text in ipairs(self.told) do
            if text:find(name, 1, true) == 1 and text:find("docking at", 1, true) then told = told + 1 end
        end
        self:check(told == 1, "the top strip tells the player of the order, once")
        if SHOTS then self.shotPending = "Shipyard sell ordered" end
    end
    onceDocked(self, self.hauler, SALE)
end

---Step "ask": the fighter ordered in, then sold on the screen.
function DockedSaleSteps:sellOnScreen()
    onceDocked(self, self.fighter, ASK)
end

return DockedSaleSteps
