-- Repairs at stations (`ShipRepair`), in a small world of a station, the player's ship and a captain's. Checks:
-- - mending a whole fighter costs half its hull's alloy and steel at the station's asking price and a quarter of that
--   metal's start price in labour, which doubles where there is no order; a third of the damage costs a third;
-- - metal the station lacks comes from the player's hold, then their warehouse, else from outside at twice its price,
--   which the station pays for; a larger hull takes the metal of its own drydock recipe;
-- - the work takes 1 % of the hull a second, bills what the quote says to the credit, books it as repairs, uses the
--   metal up, and mends armor with the hull;
-- - a ship that leaves half-way has paid for what was mended, one that runs out of credits stops there, and a player
--   with none still flies;
-- - an owner pays nothing for their own station's work;
-- - a captain has a ship under 80 % of its hull mended on docking when the owner can pay for all of it, not a less
--   damaged one, and not one of the player's; a ship at anchor is mended by its base without a port.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Docking/ShipRepairTest
-- Design: doc/script/docking.md

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local CoreEntities = require("Modules.Core.Entities")
local Constructs = require("Modules.Constructs.Components")
local DockingComponents = require("Modules.Docking.Components")
local ShipRepair = require("Modules.Docking.Managers.ShipRepair")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
local LawlessnessSystem = require("Modules.Factions.Systems.LawlessnessSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")
local HullClasses = require("Shared.Economy.HullClasses")
local StartPrices = require("Shared.Economy.StartPrices")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Items = require("Shared.Registries.Items")

---@class ShipRepairTest: Application
local ShipRepairTest = Subclass("ShipRepairTest", Application)

local CREDITS, HULL = 100000, 200
local ALLOY, STEEL = Items.Intermediates.StructuralAlloy.id, Items.RefinedMaterials.Steel.id

function ShipRepairTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ShipRepairTest: FAILED: " .. what, ...)
    end
    return ok
end

---Units of a metal in a kind's hull.
local function inHull(kind, itemId)
    for _, input in ipairs(HullClasses:recipeOf(kind).inputs) do
        if input.item.id == itemId then return input.count end
    end
    return 0
end

local function setHull(ship, share)
    local health = ship:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth() * share)
end

local function hullOf(ship)
    local health = ship:get(CoreComponents.Health)
    return health:getCurrentHealth() / health:getMaxHealth()
end

---A ship with a hold, a hull and no armor.
local function makeShip(name, size, ownerId)
    local ship = Entity.Create(name, CoreComponents.Health(HULL), Constructs.ShipData(),
        Constructs.Defense(HULL, 0, 0, 0))
    ship:get(Constructs.ShipData):setHull(size)
    if ownerId then
        ship:add(Economy.Ownership(ownerId))
        ship:add(Economy.Inventory(1e4))
    end
    return ship
end

local function dock(ship, station)
    ship:add(DockingComponents.Docking(station.id, 1))
    ship:get(DockingComponents.Docking):setPhase(Enums.DockingPhase.Docked)
end

local function leave(ship) ship:remove(DockingComponents.Docking) end

---Lets the work go on for `seconds`.
local function work(seconds)
    for _ = 1, seconds do ShipRepair:update(1) end
end

---A new world: the player's fighter docked at a peaceful station with metal to spare, and a captain's ship.
function ShipRepairTest:beginWorld()
    Registry:clear()
    ShipRepair:clear()
    self.ship = makeShip("Ship", Enums.ShipHulls.Solo)
    self.player = PlayerManager:begin(self.ship, { credits = CREDITS, holdCapacity = 1000 })
    self.port = Entity.Create("Port", Constructs.SpaceStation(), Economy.Marketplace(), Economy.Inventory(1e6),
        Economy.PlayerBankAccount())
    self.port:get(Economy.PlayerBankAccount):setAccountBalance(CREDITS)
    self.stock = self.port:get(Economy.Inventory)
    InventoryManager:add(self.stock, ALLOY, 1000)
    InventoryManager:add(self.stock, STEEL, 1000)
    LawlessnessSystem.levels[self.port.id] = 0
    self.trader = CoreEntities.Player("Trader", true)
    self.trader:get(Economy.PlayerBankAccount):setAccountBalance(CREDITS)
    self.other = makeShip("Other", Enums.ShipHulls.Solo, self.trader.id)
    dock(self.ship, self.port)
end

---Half the metal of a kind's hull at the station's prices and at the start prices.
function ShipRepairTest:metalWorth(kind)
    local cost, worth = 0, 0
    for _, id in ipairs({ ALLOY, STEEL }) do
        local units = inHull(kind, id) / 2
        cost = cost + units * Marketplace:getSuggestedAskPrice(self.port, id)
        worth = worth + units * StartPrices:of(id)
    end
    return cost, worth
end

local function near(a, b) return math.abs(a - b) <= 1 end

function ShipRepairTest:checkPrice()
    self:beginWorld()
    self:check(ShipRepair:offer(self.ship) == nil and ShipRepair:begin(self.ship) == nil, "a whole ship needs nothing")
    setHull(self.ship, 1e-6)
    local cost, worth = self:metalWorth("Fighter")
    local safe = ShipRepair:quote(self.ship, self.port)
    self:check(near(safe.total, cost + worth / 4), "a whole fighter's repair costs half its metal and labour (%d, %d)",
        safe.total, cost + worth / 4)
    self:check(near(safe.seconds, 100), "and takes 100 s (%g)", safe.seconds)
    LawlessnessSystem.levels[self.port.id] = 1
    local lawless = ShipRepair:quote(self.ship, self.port)
    self:check(near(lawless.total, cost + worth / 2), "the labour doubles where there is no order (%d)", lawless.total)
    LawlessnessSystem.levels[self.port.id] = 0
    setHull(self.ship, 0.7)
    local part = ShipRepair:quote(self.ship, self.port)
    self:check(near(part.total, safe.total * 0.3), "30 %% of the hull costs 30 %% of it (%d of %d)", part.total,
        safe.total)
    self.ship:get(Constructs.ShipData):setHull(HullClasses:sizeOf("Frigate"))
    setHull(self.ship, 1e-6)
    cost, worth = self:metalWorth("Frigate")
    local frigate = ShipRepair:quote(self.ship, self.port)
    self:check(near(frigate.total, cost + worth / 4) and frigate.total > safe.total * 2.5,
        "a frigate's costs its own metal (%d)", frigate.total)
    leave(self.ship)
    self:check(ShipRepair:offer(self.ship) == nil, "nobody mends a ship in space")
end

function ShipRepairTest:checkWork()
    self:beginWorld()
    self.ship:get(Constructs.Defense):setMaxArmor(50)
    self.ship:get(Constructs.Defense):setCurrentArmor(20)
    setHull(self.ship, 0.5)
    local quote, station = ShipRepair:offer(self.ship)
    self:check(quote ~= nil and station == self.port, "docked, the station offers a repair")
    local credits, till = PlayerManager:credits(), AccountManager:balanceOf(self.port)
    local steel = InventoryManager:count(self.stock, STEEL)
    ShipRepair:begin(self.ship)
    self:check(ShipRepair:offer(self.ship) == nil and ShipRepair:isMending(self.ship),
        "once begun it isn't offered again")
    work(10)
    self:check(math.abs(hullOf(self.ship) - 0.6) < 1e-6, "10 s mend 10 %% of the hull (%g)", hullOf(self.ship))
    self:check(near(credits - PlayerManager:credits(), quote.total * 20 / quote.points),
        "and are billed (%d of %d)", credits - PlayerManager:credits(), quote.total)
    work(100)
    self:check(hullOf(self.ship) == 1 and self.ship:get(Constructs.Defense):getArmor() == 50,
        "then the hull and the armor are whole")
    self:check(not ShipRepair:isMending(self.ship) and ShipRepair:offer(self.ship) == nil, "and the work is over")
    local paid = credits - PlayerManager:credits()
    self:check(paid == quote.total and AccountManager:balanceOf(self.port) - till == paid,
        "the station got what it asked (%d of %d)", paid, quote.total)
    local used = steel - InventoryManager:count(self.stock, STEEL)
    self:check(used == math.floor(quote.metals[1].item == STEEL and quote.metals[1].units or quote.metals[2].units),
        "out of its stock (%d steel)", used)
end

---Metal the station has none of.
function ShipRepairTest:checkMetal()
    self:beginWorld()
    InventoryManager:remove(self.stock, ALLOY, 1000)
    InventoryManager:remove(self.stock, STEEL, 1000)
    setHull(self.ship, 1e-6)
    local _, worth = self:metalWorth("Fighter")
    local outside = ShipRepair:quote(self.ship, self.port)
    self:check(near(outside.total, worth * 2.25), "metal from outside costs twice its price (%d)", outside.total)
    local hold = self.ship:get(Economy.Inventory)
    local alloy, steel = inHull("Fighter", ALLOY) / 2, inHull("Fighter", STEEL) / 2
    InventoryManager:add(hold, ALLOY, alloy + 3)
    InventoryManager:add(hold, STEEL, steel)
    PlayerWarehouse:store(self.port, STEEL, steel)
    local own = ShipRepair:quote(self.ship, self.port)
    self:check(near(own.total, worth / 4), "with the player's own only the labour (%d)", own.total)
    ShipRepair:begin(self.ship)
    work(101)
    self:check(hullOf(self.ship) == 1 and InventoryManager:count(hold, ALLOY) == 3,
        "the hold's is used up (%d left)", InventoryManager:count(hold, ALLOY))
    self:check(PlayerWarehouse:at(self.port) == nil, "and the warehouse's, which closes")
    -- The station pays for what it had brought.
    setHull(self.ship, 0.5)
    InventoryManager:remove(hold, ALLOY, 3)
    local quote = ShipRepair:begin(self.ship)
    local till = AccountManager:balanceOf(self.port)
    work(51)
    self:check(quote ~= nil and near(AccountManager:balanceOf(self.port) - till, quote.total - quote.imported),
        "a station keeps the labour of a repair with metal from outside (%d)",
        AccountManager:balanceOf(self.port) - till)
    -- What it has up for sale is its stock too.
    InventoryManager:add(self.stock, STEEL, 20)
    Marketplace:postAsk(self.port, self.port, STEEL, 20, 500)
    setHull(self.ship, 1e-6)
    for _, metal in ipairs(ShipRepair:quote(self.ship, self.port).metals) do
        if metal.item == STEEL then
            self:check(near(metal.stock, steel), "metal up for sale is stock (%g)", metal.stock)
        end
    end
    ShipRepair:begin(self.ship)
    work(101)
    self:check(near(InventoryManager:count(self.stock, STEEL), 20 - steel), "and is used up (%d left)",
        InventoryManager:count(self.stock, STEEL))
end

function ShipRepairTest:checkLeaving()
    self:beginWorld()
    setHull(self.ship, 0.4)
    local quote = ShipRepair:begin(self.ship)
    work(30)
    leave(self.ship)
    work(10)
    local paid = CREDITS - PlayerManager:credits()
    self:check(math.abs(hullOf(self.ship) - 0.7) < 1e-6 and near(paid, quote.total / 2),
        "a ship that leaves half-way has half of it for half the price (%g, %d of %d)", hullOf(self.ship), paid,
        quote.total)
    self:check(not ShipRepair:isMending(self.ship), "and the work is over")
    -- Out of credits.
    dock(self.ship, self.port)
    setHull(self.ship, 1e-6)
    local account = self.player:get(Economy.PlayerBankAccount)
    account:setAccountBalance(math.floor(ShipRepair:quote(self.ship, self.port).total / 4))
    ShipRepair:begin(self.ship)
    work(100)
    self:check(hullOf(self.ship) > 0.22 and hullOf(self.ship) < 0.27 and not ShipRepair:isMending(self.ship),
        "the credits for a quarter mend a quarter (%g)", hullOf(self.ship))
    account:setAccountBalance(0)
    local before = hullOf(self.ship)
    ShipRepair:begin(self.ship)
    work(5)
    self:check(hullOf(self.ship) - before < 0.02 and PlayerManager:credits() == 0, "with none nothing is mended")
    -- At the player's own station.
    self.port:remove(Economy.PlayerBankAccount)
    self.port:add(Economy.Ownership(self.player.id))
    local own = ShipRepair:quote(self.ship, self.port)
    ShipRepair:begin(self.ship)
    work(101)
    self:check(own.total == 0 and hullOf(self.ship) == 1, "at the player's own station it costs nothing (%d)",
        own.total)
end

function ShipRepairTest:checkCaptain()
    self:beginWorld()
    local account = self.trader:get(Economy.PlayerBankAccount)
    local function docks(ship, share)
        ShipRepair:stop(ship)
        leave(ship)
        setHull(ship, share)
        dock(ship, self.port)
        WorldEvents:report("Docked", { ship = ship, station = self.port })
        return ShipRepair:isMending(ship)
    end
    self:check(not docks(self.other, 0.85), "a captain with 85 %% of the hull goes on")
    self:check(docks(self.other, 0.75), "one with 75 %% has it mended")
    self:check(near(ShipRepair:secondsLeft(self.other), 25), "and stays for it (%g s)",
        ShipRepair:secondsLeft(self.other))
    local quote = ShipRepair:quote(self.other, self.port)
    work(26)
    self:check(hullOf(self.other) == 1 and CREDITS - account:getAccountBalance() == quote.total,
        "the owner pays as the player does (%d of %d)", CREDITS - account:getAccountBalance(), quote.total)
    account:setAccountBalance(quote.total - 10)
    self:check(not docks(self.other, 0.75), "an owner who can't pay for all of it has nothing mended")
    account:setAccountBalance(CREDITS)
    self:check(not docks(self.ship, 0.5), "the player's ship waits for their word")
    self:check(not docks(makeShip("Fleet", Enums.ShipHulls.Solo, self.player.id), 0.5), "and so do their others")
    -- At anchor.
    ShipRepair:stop(self.other)
    leave(self.other)
    setHull(self.other, 0.5)
    self:check(ShipRepair:begin(self.other) == nil, "a ship in space has nowhere to be mended")
    self:check(ShipRepair:begin(self.other, self.port) ~= nil and ShipRepair:isAnchored(self.other),
        "but by its base at anchor it has")
    work(51)
    self:check(hullOf(self.other) == 1, "and is whole again")
end

function ShipRepairTest:onInit()
    self.passed, self.failed = 0, 0
    for _, name in ipairs({ "checkPrice", "checkWork", "checkMetal", "checkLeaving", "checkCaptain" }) do
        local ok, err = xpcall(function() self[name](self) end, debug.traceback)
        if not ok then self:check(false, "%s ran: %s", name, tostring(err)) end
    end
    PlayerManager:clear()
    ShipRepair:clear()
    Log.Info("ShipRepairTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ShipRepairTest
