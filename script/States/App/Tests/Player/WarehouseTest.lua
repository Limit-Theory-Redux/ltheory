-- The player's warehouse at a station (`PlayerWarehouse`), in a small world of a ship, two stations and
-- a trader. Checks:
-- - goods move from the hold into the warehouse and back, as many as there are and fit, and an empty
--   warehouse that owes nothing is gone;
-- - storing costs its rate a unit and hour at a station of the player's realm, twice that at any other,
--   nothing at the player's own;
-- - it is paid to the station when the bill is due and before goods are taken out, and books as storage;
-- - what the player can't pay stays owed and keeps the goods there, which still sell;
-- - the warehouse sells at once and by an order, unsold goods come back to it, and the ship and the
--   warehouse never trade with each other;
-- - a haul contract pays for what the warehouse sells to the station, as the estimate says, and not
--   for a sale into the ship's own bid;
-- - a mission's delivery counts what the warehouse at its station sells, and not another one's;
-- - the net worth counts its goods;
-- - leaving the system keeps the goods and the fee going, and the return finds the station again; when
--   it isn't there any more the goods are at another station, of its faction when there is one; with none,
--   or when it is destroyed, they are lost;
-- - a save and a load keep the goods, the fee owed and the station, and find one for a warehouse whose
--   station didn't load.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveGame = require("Core.Save.SaveGame")
local CoreComponents = require("Modules.Core.Components")
local CoreEntities = require("Modules.Core.Entities")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Missions = require("Modules.Missions")
local Player = require("Modules.Player.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")
local Finances = require("Modules.Player.Systems.PlayerFinancesSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Items = require("Shared.Registries.Items")
-- Listens for the stations lost.
require("Modules.Player.Systems.PlayerWarehouseSystem")

---@class WarehouseTest: Application
local WarehouseTest = Subclass("WarehouseTest", Application)

-- The seeds that tell the ship and the stations apart after a load.
local SHIP, PORT, OWN = 3001, 3002, 3003
-- The system the stations are in, for the jumps.
local SYSTEM = 7
local CREDITS, HOLD = 1000, 120
local HOUR = 3600

MissionDefs.register({
    id = "WarehouseTestDelivery", source = "lead", title = "Deliver to {buyer}",
    roles = { { name = "buyer", select = { kind = "station" } } },
    steps = { { kind = "Deliver", role = "buyer", item = Items.RefinedMaterials.Iron.id, units = 10 } },
})

function WarehouseTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("WarehouseTest: FAILED: " .. what, ...)
    end
    return ok
end

---A saved entity told apart by its seed.
local function saved(name, seed)
    return Entity.Create(name, CoreComponents.Seed(seed), CoreComponents.Health(100))
end

---A station with a market, a hold and an account of its own, as the game's have, owned by `ownerId`.
local function makeStation(name, seed, ownerId)
    local station = saved(name, seed)
    station:add(Constructs.SpaceStation())
    station:add(Economy.Marketplace())
    station:add(Economy.Inventory(1e6))
    station:add(Economy.PlayerBankAccount())
    station:get(Economy.PlayerBankAccount):setAccountBalance(1e5)
    if ownerId then station:add(Economy.Ownership(ownerId)) end
    return station
end

local function bySeed(seed)
    for entity, cmp in Registry:view(CoreComponents.Seed) do
        if cmp:getSeed() == seed then return entity end
    end
    return nil
end

local function near(a, b) return math.abs(a - b) < 1e-6 end

---A new world: the player with an empty hold, a station of no faction and one of the player's own.
function WarehouseTest:beginWorld()
    Registry:clear()
    SaveGame.begin()
    SaveGame.markGenerated()
    Marketplace.time = 1000
    self.ship = saved("Ship", SHIP)
    self.player = PlayerManager:begin(self.ship, { credits = CREDITS, holdCapacity = HOLD })
    self.port = makeStation("Port Test", PORT)
    self.own = makeStation("Own Port", OWN, self.player.id)
    self.hold = self.ship:get(Economy.Inventory)
    self.item = Items.RefinedMaterials.Iron.id
    Finances:reset(self.player.id)
end

local function held(self) return InventoryManager:count(self.hold, self.item) end

local function stored(self, station)
    return PlayerWarehouse:goodsOf(PlayerWarehouse:at(station or self.port))[self.item] or 0
end

---Stores `units` made for the test at a station: more than the hold carries, in several trips.
function WarehouseTest:stock(units, station)
    local left = units
    while left > 0 do
        local load = math.min(left, InventoryManager:getRoomFor(self.hold, self.item))
        InventoryManager:add(self.hold, self.item, load)
        if load <= 0 or PlayerWarehouse:store(station or self.port, self.item, load) ~= load then
            return self:check(false, "%d units go into the warehouse", units)
        end
        left = left - load
    end
end

---Lets the economy's time pass, with the fee worked out and paid as the game's system does.
local function pass(seconds)
    for _ = 1, math.floor(seconds / 60 + 0.5) do
        Marketplace.time = Marketplace.time + 60
        PlayerWarehouse:update(Marketplace.time)
    end
end

-- Checks -------------------------------------------------------------------------------------------

function WarehouseTest:checkMoves()
    self:beginWorld()
    InventoryManager:add(self.hold, self.item, 20)
    local capacity = PlayerWarehouse:info(self.port).capacity
    self:check(PlayerWarehouse:at(self.port) == nil and capacity == PlayerWarehouse.capacity,
        "there is no warehouse before goods go in, and its room is known")
    self:check(PlayerWarehouse:store(self.port, self.item, 12) == 12 and held(self) == 8 and stored(self) == 12,
        "12 units go into the warehouse (%d held, %d stored)", held(self), stored(self))
    self:check(PlayerWarehouse:store(self.port, self.item, 50) == 8 and held(self) == 0, "no more than the hold has")
    self:check(PlayerWarehouse:store(self.port, self.item, 1) == 0, "nothing from an empty hold")
    local room = InventoryManager:getRoomFor(self.hold, self.item)
    self:stock(30)
    local moved, settled = PlayerWarehouse:take(self.port, self.item, 100)
    self:check(moved == room and settled and stored(self) == 50 - room, "the hold takes what fits (%d of %d)",
        moved, room)
    self:check(stored(self, self.own) == 0, "each station has its own warehouse")
    -- A warehouse full by mass takes no more.
    PlayerWarehouse:at(self.port):get(Economy.Inventory):setCapacity(InventoryManager:getMass(
        PlayerWarehouse:at(self.port):get(Economy.Inventory)) + Items:getDefinition(self.item).mass * 3)
    self:check(PlayerWarehouse:store(self.port, self.item, 10) == 3, "a warehouse takes what fits")
    -- Emptied, it is gone.
    self.hold:setCapacity(1e6)
    PlayerWarehouse:take(self.port, self.item, 1000)
    self:check(PlayerWarehouse:at(self.port) == nil and #PlayerWarehouse:all() == 0, "an empty warehouse is gone")
end

---What storing costs by whose station it is.
function WarehouseTest:checkRates()
    self:beginWorld()
    local function faction(name, seed)
        return FactionManager:create({ type = Enums.FactionType.Kingdom, name = name, seed = seed })
    end
    local function stationOf(owner, seed)
        return makeStation("Port " .. seed, seed, FactionManager:createMember(owner, "Leader " .. seed).id)
    end
    local function asks(station, times, what)
        local rate = PlayerWarehouse:rateAt(station)
        self:check(near(rate, times * PlayerWarehouse.feePerUnitHour), what .. " (%g)", rate)
    end
    local own, liege = faction("Own", 1), faction("Liege", 2)
    local vassal, stranger = faction("Vassal", 3), faction("Other", 4)
    local ownPort, liegePort = stationOf(own, 3011), stationOf(liege, 3012)
    local vassalPort, strangerPort = stationOf(vassal, 3013), stationOf(stranger, 3014)
    vassal:add(Factions.Allegiance(liege.id, "Liege", 0.9))
    asks(liegePort, 2, "a player of no faction pays double at a faction's station")
    asks(self.own, 0, "and nothing at their own")
    self.player:add(Factions.FactionMembership(own.id))
    asks(ownPort, 1, "a station of the player's faction that isn't theirs asks the plain fee")
    asks(liegePort, 2, "one of a faction theirs isn't sworn to asks double")
    own:add(Factions.Allegiance(liege.id, "Liege", 0.9))
    asks(liegePort, 1, "once theirs is sworn to it, the plain fee")
    asks(vassalPort, 1, "as does one of a faction sworn to the same liege")
    asks(strangerPort, 2, "one of another realm still asks double")
    asks(self.own, 0, "the player's own still asks nothing")
end

function WarehouseTest:checkFee()
    self:beginWorld()
    local rate = PlayerWarehouse:rateAt(self.port)
    self:check(near(rate, 2 * PlayerWarehouse.feePerUnitHour),
        "a station of no faction asks double (%g)", rate)
    self:stock(100)
    self:stock(100, self.own)
    local port = AccountManager:balanceOf(self.port)
    pass(HOUR)
    local fee = CREDITS - PlayerManager:credits()
    self:check(math.abs(fee - 100 * rate) <= 1, "100 units cost %g an hour (%g paid)", 100 * rate, fee)
    self:check(AccountManager:balanceOf(self.port) - port == fee, "paid to the station")
    self:check(Finances.book.storage == -fee, "booked as storage (%s)", tostring(Finances.book.storage))
    local info = PlayerWarehouse:info(self.port)
    self:check(near(info.perHour, 100 * rate) and info.owed <= 1, "the info says what it costs (%g, %d owed)",
        info.perHour, info.owed)
    -- Half an hour on, less than a bill: owed, then paid before goods come out.
    PlayerWarehouse.billS = 2 * HOUR
    PlayerWarehouse:bill(PlayerWarehouse:at(self.port), Marketplace.time)
    pass(HOUR / 2)
    local owed, before = PlayerWarehouse:info(self.port).owed, PlayerManager:credits()
    self:check(owed >= 9 and owed <= 10, "between bills the fee is owed (%d)", owed)
    PlayerWarehouse:take(self.port, self.item, 1)
    self:check(before - PlayerManager:credits() == owed and PlayerWarehouse:info(self.port).owed == 0,
        "and paid before goods are taken out (%g)", before - PlayerManager:credits())
    PlayerWarehouse.billS = self.billS
end

function WarehouseTest:checkUnpaid()
    self:beginWorld()
    self:stock(200)
    self.player:get(Economy.PlayerBankAccount):setAccountBalance(5)
    pass(HOUR)
    local info = PlayerWarehouse:info(self.port)
    self:check(PlayerManager:credits() == 0 and info.owed >= 34 and info.owed <= 35,
        "the player pays what they have and owes the rest (%g left, %d owed)", PlayerManager:credits(), info.owed)
    local moved, settled = PlayerWarehouse:take(self.port, self.item, 5)
    self:check(moved == 0 and settled == false and stored(self) == 200, "while they can't pay, the goods stay")
    -- A sale here pays for it.
    Marketplace:postBid(self.port, self.port, self.item, 10, 50)
    local sold = PlayerTrade:sell(self.port, self.item, 10, "warehouse")
    self:check(sold == 10 and stored(self) == 190, "and still sell here (%d)", sold)
    moved, settled = PlayerWarehouse:take(self.port, self.item, 5)
    self:check(moved == 5 and settled, "once it is paid they come out")
end

function WarehouseTest:checkTrade()
    self:beginWorld()
    InventoryManager:add(self.hold, self.item, 10)
    self:stock(30)
    InventoryManager:add(self.hold, self.item, 10 - held(self))
    Marketplace:postBid(self.port, self.port, self.item, 8, 50)
    local row
    for _, r in ipairs(PlayerTrade:rows(self.port)) do if r.itemId == self.item then row = r end end
    self:check(row ~= nil and row.held == held(self) and row.stored == stored(self),
        "the market lists what is stored here")
    local total = stored(self)
    local e = PlayerTrade:estimate(self.port, self.item, "sell", 1000, 40, "warehouse")
    self:check(e.quantity == total and e.cap == "held" and e.now == 8,
        "a sale is kept to what the warehouse has (%d)", e.quantity)
    local inHold, credits = held(self), PlayerManager:credits()
    local order = PlayerTrade:place(self.port, self.item, "sell", 20, 40, nil, "warehouse")
    self:check(order ~= nil and order.filled == 8 and stored(self) == total - 20 and held(self) == inHold,
        "an order sells out of the warehouse, not the hold (%s filled)", order and tostring(order.filled))
    self:check(PlayerManager:credits() > credits, "paid to the player")
    self:check(PlayerWarehouse:unitsOf(PlayerWarehouse:at(self.port)) == total - 8,
        "goods out on an order still count as stored")
    self:checkOwnOrders(order, total)
end

---The warehouse's open sell order `order`, 12 units of the `total` stored: whom it trades with, and
---what comes back of it.
function WarehouseTest:checkOwnOrders(order, total)
    local inHold = held(self)
    local asks = PlayerTrade:detail(self.port, self.item).asks
    self:check(#asks == 1 and asks[1].own,
        "the book marks the warehouse's order as the player's")
    -- The ship bids over the warehouse's ask: the two don't trade.
    PlayerTrade:place(self.port, self.item, "buy", 5, 60)
    Marketplace:matchItem(self.port:get(Economy.Marketplace), self.item)
    self:check(held(self) == inHold and order ~= nil and order.filled == 8, "the ship doesn't buy from the warehouse")
    -- A trader does.
    local trader = CoreEntities.Player("Trader", true)
    trader:get(Economy.PlayerBankAccount):setAccountBalance(1e5)
    local ship = Entity.Create("Trader Ship", Economy.Ownership(trader.id), Economy.Inventory(1e4))
    for _, o in ipairs(PlayerTrade:orders()) do if o.side == "buy" then PlayerTrade:cancel(o) end end
    self:check(Marketplace:buyNow(self.port, ship, self.item, 2, 40) == 2, "another trader does")
    if order then PlayerTrade:cancel(order) end
    self:check(stored(self) == total - 10, "what is left of the order comes back to the warehouse (%d)", stored(self))
    Marketplace:postBid(self.port, self.port, self.item, 5, 50)
    local worth, count = Finances:worth().goods, held(self) + stored(self)
    self:check(worth == 50 * count, "the net worth counts the hold and the warehouse (%g for %d)", worth, count)
end

function WarehouseTest:checkContract()
    self:beginWorld()
    self:stock(30)
    local project = ProjectManager:create({ kind = "Supply", ownerId = self.port.id, budget = 1000,
        target = { station = self.port.id, item = self.item, quantity = 100 } })
    local data = ProjectManager:dataOf(project)
    data.contract = { kind = "haul", station = self.port.id, item = self.item, fee = 5 }
    -- The ship's own bid is the best here: the sale passes it by.
    PlayerTrade:place(self.port, self.item, "buy", 10, 60)
    -- So does a higher bid another of the player's ships left open.
    local other = Entity.Create("Other Ship", Economy.Ownership(self.player.id), Economy.Inventory(1e4))
    local agents = require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()
    agents[#agents + 1] = { entity = other, kind = "Hauler" }
    -- Its bid holds 700 of the player's credits.
    AccountManager:deposit(AccountManager:accountOf(self.player), 700, "test")
    self:check(Marketplace:postBid(self.port, other, self.item, 10, 70) ~= nil, "another ship of the player's bids")
    local fees = data.escrow
    local alone = PlayerTrade:sell(self.port, self.item, 10, "warehouse")
    self:check(alone == 0 and data.escrow == fees, "a sale to the player's own bid pays no contract (%d sold)", alone)
    Marketplace:postBid(self.port, self.port, self.item, 6, 50)
    local shown = PlayerTrade:estimate(self.port, self.item, "sell", 10, 50, "warehouse").fee
    local sold = PlayerTrade:sell(self.port, self.item, 10, "warehouse")
    self:check(sold == 6 and shown == 30 and fees - data.escrow == 30,
        "the contract pays for what the station buys (%d sold, %g shown, %g paid)", sold, shown, fees - data.escrow)
    table.remove(agents)
end

---A mission to deliver 10 units to the port, with goods in the warehouse there and in another.
function WarehouseTest:checkMission()
    self:beginWorld()
    self:stock(30)
    self:stock(30, self.own)
    local mission = Missions.Sources:offer("WarehouseTest", { kind = "WarehouseTestDelivery", key = "delivery",
        given = { buyer = self.port } })
    if not self:check(mission ~= nil, "a mission to deliver to the port is offered") then return end
    Missions.System:listen()
    local data = Missions.Manager:dataOf(mission)
    local step = data.steps[1]
    Marketplace:postBid(self.own, self.own, self.item, 5, 50)
    local elsewhere = PlayerTrade:sell(self.own, self.item, 5, "warehouse")
    self:check(elsewhere == 5 and (step.delivered or 0) == 0, "a sale out of another station's warehouse doesn't count")
    Marketplace:postBid(self.port, self.port, self.item, 6, 50)
    PlayerTrade:sell(self.port, self.item, 6, "warehouse")
    self:check(step.delivered == 6 and data.status == "active", "one out of the warehouse there does (%s of 10)",
        tostring(step.delivered))
    Marketplace:postBid(self.port, self.port, self.item, 4, 50)
    PlayerTrade:place(self.port, self.item, "sell", 4, 50, nil, "warehouse")
    self:check(data.status == "complete", "and an order out of it completes the delivery (%s)", data.status)
    Missions.System:clear()
end

function WarehouseTest:checkJump()
    self:beginWorld()
    self:stock(100)
    PlayerTrade:place(self.port, self.item, "sell", 40, 500, nil, "warehouse")
    PlayerWarehouse:leave(SYSTEM)
    local warehouse = PlayerWarehouse:all()[1]
    self:check(warehouse ~= nil and PlayerWarehouse:unitsOf(warehouse) == 100 and PlayerWarehouse:at(self.port) == nil,
        "leaving, the goods on orders come back and the warehouse lets go of its station")
    -- The station is built anew on the return, as a jump does.
    Registry:destroyEntity(self.port)
    local before = PlayerManager:credits()
    pass(HOUR)
    self:check(math.abs(before - PlayerManager:credits() - 20) <= 1, "the fee goes on while the player is away (%g)",
        before - PlayerManager:credits())
    PlayerWarehouse:enter(SYSTEM + 1)
    self:check(#PlayerWarehouse:all() == 1, "another system's stations are left alone")
    self.port = makeStation("Port Test", PORT)
    PlayerWarehouse:enter(SYSTEM)
    self:check(PlayerWarehouse:at(self.port) == warehouse and stored(self) == 100, "back, it finds its station")
    -- Gone on the next return, with a warehouse at the only other station: none to take the goods.
    self:stock(10, self.own)
    PlayerWarehouse:leave(SYSTEM)
    Registry:destroyEntity(self.port)
    PlayerWarehouse:enter(SYSTEM)
    self:check(#PlayerWarehouse:all() == 1 and stored(self, self.own) == 10,
        "a station that is gone with no other to take them takes the goods with it")
    PlayerWarehouse:close(PlayerWarehouse:at(self.own))
    -- Destroyed while the player is there.
    self:stock(10, self.own)
    WorldEvents:report("StationLost", { station = self.own })
    self:check(#PlayerWarehouse:all() == 0, "and so does one that is destroyed")
end

---The goods of a station that is gone on the player's return, though nothing happened to it: at another of
---its faction, else at any other.
function WarehouseTest:checkRehoused()
    self:beginWorld()
    local faction = FactionManager:create({ type = Enums.FactionType.Kingdom, name = "Holders", seed = 5 })
    local leader = FactionManager:createMember(faction, "Leader")
    self.port:add(Economy.Ownership(leader.id))
    self:stock(40)
    local warehouse = PlayerWarehouse:at(self.port)
    PlayerWarehouse:leave(SYSTEM)
    Registry:destroyEntity(self.port)
    local other = makeStation("Port Renamed", 3021, leader.id)
    PlayerWarehouse:enter(SYSTEM)
    self:check(PlayerWarehouse:at(other) == warehouse and stored(self, other) == 40,
        "the goods of a station that is gone are at another of its faction (%s)",
        warehouse:get(Player.Warehouse).stationName)
    PlayerWarehouse:leave(SYSTEM)
    Registry:destroyEntity(other)
    PlayerWarehouse:enter(SYSTEM)
    self:check(stored(self, self.own) == 40, "with none of its faction, at any other in the system")
end

function WarehouseTest:checkSave()
    self:beginWorld()
    self:stock(60)
    pass(HOUR / 6)
    local before = PlayerWarehouse:at(self.port):get(Player.Warehouse)
    local owed, billAt, rate = before.owed, before.billAt, before.rate
    self:check(owed > 0, "some of the fee is owed at the save (%g)", owed)
    local path = Config.paths.files .. "saves/test/warehouse" .. SaveGame.EXTENSION
    SaveGame.save(path, { info = { name = "warehouse" } })
    local save, err = SaveGame.read(path)
    if not self:check(save ~= nil, "the save reads: %s", tostring(err)) then return end
    Registry:clear()
    SaveGame.begin()
    SaveGame.markGenerated()
    local ctx = SaveGame.restore(save)
    self:check(#ctx:reportLines() == 0, "the load has nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    self.port, self.ship = bySeed(PORT), bySeed(SHIP)
    local warehouse = self.port and PlayerWarehouse:at(self.port)
    local found = warehouse ~= nil and self.ship ~= nil
    if not self:check(found, "the warehouse is at its station after the load") then return end
    self.hold = self.ship:get(Economy.Inventory)
    local after = warehouse:get(Player.Warehouse)
    self:check(stored(self) == 60 and after.stationName == "Port Test", "with its goods (%d)", stored(self))
    self:check(near(after.owed, owed) and near(after.billAt, billAt) and near(after.rate, rate),
        "and what is owed (%g, %g)", after.owed, owed)
    self:check(PlayerWarehouse:take(self.port, self.item, 60) > 0, "and the goods come out")
    -- A station the load doesn't bring back leaves its warehouse with neither station nor system. What the
    -- hold had no room for is still in it.
    local left = stored(self)
    after.station = nil
    PlayerWarehouse:enter(SYSTEM)
    self:check(left > 0 and PlayerWarehouse:at(self.port) == warehouse and stored(self) == left,
        "a warehouse whose station didn't load finds one, with its goods (%d)", left)
end

function WarehouseTest:onInit()
    self.passed, self.failed = 0, 0
    self.billS = PlayerWarehouse.billS
    SaveGame.loadSchemas()
    local checks = { "checkMoves", "checkRates", "checkFee", "checkUnpaid", "checkTrade", "checkContract",
        "checkMission", "checkJump", "checkRehoused", "checkSave" }
    for _, name in ipairs(checks) do
        local ok, err = xpcall(function() self[name](self) end, debug.traceback)
        if not ok then self:check(false, "%s ran: %s", name, tostring(err)) end
    end
    PlayerManager:clear()
    self:check(#PlayerWarehouse:all() == 0, "the end of a game takes the warehouses with it")
    Log.Info("WarehouseTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WarehouseTest
