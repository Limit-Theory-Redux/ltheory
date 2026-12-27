local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Traders = require("Modules.Economy.Managers.Traders")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/player.md

---Trading at the market of the station the player's ship is docked at: what it offers (`rows`, one
---item in full with `detail`), buying and selling at once at its best prices
---(`MarketplaceSystem:buyNow`/`sellNow`), and orders at a limit price (`place`) that trade what meets
---the limit at once and wait in the market's book for the rest, until they fill, expire or are
---cancelled (`orders`, `cancel`). Paid out of and into the player's account. What is bought goes into
---the ship's hold; a sale is out of the hold or out of the player's warehouse at the station
---(`PlayerWarehouse`). A sale into a station's bid that a Supply project's haul contract covers earns
---the contract's fee a unit on top, as an AI hauler's would (`ProjectMethods.payHaul`), and so does a
---recovery contract's cargo (`payRecover`).
---@class PlayerTrade
local PlayerTrade = Class("PlayerTrade", function(self)
    ---@type PlayerOrder[] The orders the player placed, oldest first, until cleared
    self.placed = {}
    ---@type integer|nil The player entity the orders are of
    self.placedBy = nil
    self.nextOrderId = 1
    ---@type table<integer, { quantity: integer, cost: number }> What the player paid for the goods they have, by item
    self.paid = {}
    ---@type integer|nil The ship `paid` is of: another ship (or another game's) starts it over
    self.paidShipId = nil
    MarketplaceSystem:onSettle(function(buyer, seller, itemType, quantity, price) self:noteTrade(buyer, seller, itemType, quantity, price) end)
end)

-- How long an order of the player's waits in a market's book, in economy seconds; what is left of it
-- then comes back (its credits or goods).
PlayerTrade.orderTtl = 3600
-- The lifetimes the order form offers, in economy seconds (false: until it fills or is cancelled).
PlayerTrade.orderTtls = { { 3600, "1 h" }, { 6 * 3600, "6 h" }, { 24 * 3600, "1 day" }, { false, "Until filled" } }

---Where the player has goods at a station: the ship's hold, or their warehouse there.
---@alias PlayerStore "hold"|"warehouse"

---Who sells the player's goods out of a store at a station: their ship, or their warehouse.
---@param station Entity
---@param from PlayerStore|nil Nil: the hold
---@return Entity|nil seller Nil when the player has no such store there
local function sellerAt(station, from)
    if from == "warehouse" then return PlayerWarehouse:at(station) end
    return PlayerManager:getShip()
end

---Keeps what the player paid: a purchase by the player's ship adds its price to the item's cost, a
---sale by the ship or a warehouse takes off its share of the average; goods moved between the two keep
---theirs. Called after every settled trade (`MarketplaceSystem:onSettle`).
---@param buyer Entity
---@param seller Entity
---@param itemType integer
---@param quantity integer
---@param price integer
function PlayerTrade:noteTrade(buyer, seller, itemType, quantity, price)
    local ship = PlayerManager:getShip()
    if not ship then return end
    if ship.id ~= self.paidShipId then self.paid, self.paidShipId = {}, ship.id end
    if buyer == ship or buyer.id == ship.id then
        local paid = self.paid[itemType] or { quantity = 0, cost = 0 }
        paid.quantity, paid.cost = paid.quantity + quantity, paid.cost + price * quantity
        self.paid[itemType] = paid
    elseif seller == ship or seller.id == ship.id or PlayerWarehouse:isWarehouse(seller) then
        local paid = self.paid[itemType]
        if not paid or paid.quantity <= 0 then return end
        local share = math.min(1, quantity / paid.quantity)
        paid.quantity, paid.cost = paid.quantity - math.min(quantity, paid.quantity), paid.cost * (1 - share)
        if paid.quantity <= 0 then self.paid[itemType] = nil end
    end
end

---What the player paid a unit, on average, for what they have of an item in the hold and in
---warehouses (before tax), or nil when they have none that this ship bought.
---@param itemId integer
---@return number|nil price, integer quantity
function PlayerTrade:averagePaid(itemId)
    local ship = PlayerManager:getShip()
    if not ship or ship.id ~= self.paidShipId then return nil, 0 end
    local paid = self.paid[itemId]
    if not paid or paid.quantity <= 0 then return nil, 0 end
    return paid.cost / paid.quantity, paid.quantity
end

---@class PlayerTradeRow
---@field itemId integer
---@field name string
---@field ask integer|nil The station's best asking price
---@field supply integer What it asks at that price
---@field bid integer|nil The station's best bid
---@field demand integer What it bids for in all
---@field fee integer A haul contract's fee a unit for delivering it here (0: none)
---@field held integer What the player's ship carries of it
---@field stored integer What the player's warehouse here holds of it
---@field group string The item's group, such as "Refined Materials"
---@field totalSupply integer What it asks for at any price
---@field conditions MarketConditions|nil What the market's orders say about it
---@field history MarketTrade[] The market's recent trades of it, the oldest first (the market's own list)
---@field startPrice number The price its markets start from

---@class PlayerTradeOrder
---@field owner string Who posted it
---@field quantity integer
---@field price integer
---@field station boolean Posted by the market's own station
---@field own boolean Posted by one of the player's ships or warehouses

---@class PlayerOrder
---@field id integer
---@field side "buy"|"sell"
---@field station Entity The station whose market it is on
---@field itemId integer
---@field name string The item's name
---@field quantity integer What was asked for
---@field limit integer The highest price a unit it buys at, or the lowest it sells at
---@field filled integer What has traded
---@field status string "open", "partial" (open, partly filled), "filled", "cancelled", "expired" or "invalid"
---@field order Entity The market's order, until it ends
---@field quantityLeft table The market order's quantity component: what is left of it, kept after it ends
---@field orderStatus table The market order's status component: how it ended, kept after it ends
---@field expiresAt number|nil The economy time it expires at, nil when it waits until it fills

---@class PlayerTradeDetail
---@field itemId integer
---@field name string
---@field group string The item's group, such as "Refined Materials"
---@field mass number Its mass a unit
---@field startPrice number The price its markets start from
---@field conditions MarketConditions|nil What the market's orders say about it
---@field history MarketTrade[] The market's recent trades of it, the oldest first
---@field asks PlayerTradeOrder[] Its asks, the lowest price first
---@field bids PlayerTradeOrder[] Its bids, the highest price first

---@class PlayerTradeEstimate
---@field quantity integer What the order would be for: the quantity asked, or less (`cap`)
---@field now integer What would trade at once
---@field nowValue number What that comes to
---@field rest integer What would wait in the book
---@field restValue number What that comes to at the limit price
---@field value number Both together
---@field limit integer|nil The limit price
---@field taxPercent number
---@field tax number The market tax on all of it
---@field standingPercent number What standing with the market's realm adds to the tax (negative: takes off)
---@field standingTax number That on all of it (`Reputation`)
---@field standing string The standing level with the market's realm
---@field riskPercent number What risk adds to the station's own price for the item (in the price already)
---@field fee number The contract fees on what sells at once
---@field total number What the player's account changes by when all of it trades: negative for a purchase
---@field cap string|nil What keeps the quantity below the one asked for: "credits", "room" (the
---hold's) or "held" (what the store sold from holds)

---An item's name as players read it: the registry takes the spaces out of the names it keys items
---by ("IronOre", "ShipEngine,Thruster"), and they are put back ("Iron Ore", "Ship Engine, Thruster").
---@param itemId integer
---@return string
local function itemName(itemId)
    return Items:displayName(itemId)
end

---@param id integer|nil
---@return string
local function nameOf(id)
    return EntityName.of(id, "Unknown")
end

---@param orders Entity[] An item's orders, sorted
---@param station Entity The market's station
---@return PlayerTradeOrder[]
local function listOrders(orders, station)
    local list = {}
    local ship = PlayerManager:getShip()
    for _, order in ipairs(orders) do
        if Registry:hasEntity(order) then
            local ownerId = order:get(Economy.Ownership):getOwner()
            list[#list + 1] = {
                owner = nameOf(ownerId),
                quantity = order:get(Economy.Quantity):getQuantity(),
                price = order:get(Economy.Price):getPrice(),
                station = ownerId == station.id,
                own = ship ~= nil and Traders:areOne(ownerId, ship.id),
            }
        end
    end
    return list
end

---An item's name as players read it.
---@param itemId integer
---@return string
function PlayerTrade:itemName(itemId)
    return itemName(itemId)
end

---The items a market has orders for, and those of the goods.
---@param market MarketplaceComponent
---@param ... table<integer, integer> Goods: item id -> units
---@return table<integer, boolean>
local function itemsOf(market, ...)
    local items = {}
    for _, set in ipairs({ market:getAsks(), market:getBids() }) do
        for _, order in ipairs(set) do
            if Registry:hasEntity(order) then items[order:get(Economy.Item):getItem()] = true end
        end
    end
    for _, goods in ipairs({ ... }) do
        for itemId in pairs(goods) do items[itemId] = true end
    end
    return items
end

---What a station's market offers and asks for, and what the player carries and stores there, one row
---an item, sorted by name.
---@param station Entity
---@return PlayerTradeRow[]
function PlayerTrade:rows(station)
    local market = station and Registry:hasEntity(station) and station:get(Economy.Marketplace)
    if not market then return {} end
    local ship = PlayerManager:getShip()
    local cargo, stored = PlayerManager:cargo(), PlayerWarehouse:goodsOf(PlayerWarehouse:at(station))
    local contracts = ProjectMethods.contracts("haul")
    local rows = {}
    for itemId in pairs(itemsOf(market, cargo, stored)) do
        local quote = MarketplaceSystem:quote(station, itemId, ship)
        local contract = contracts[station.id .. ":" .. itemId]
        local definition = Items:getDefinition(itemId)
        rows[#rows + 1] = {
            itemId = itemId, name = itemName(itemId), ask = quote.bestAsk, supply = quote.askQuantity,
            bid = quote.bestBid, demand = quote.demand, held = cargo[itemId] or 0, stored = stored[itemId] or 0,
            fee = (contract and ship and ProjectMethods.mayTake(contract.data, ship)) and contract.fee or 0,
            group = definition and definition.group or "", totalSupply = quote.supply,
            conditions = market:getConditions(itemId), history = market:getHistory(itemId),
            startPrice = MarketplaceSystem:getStartPrice(itemId),
        }
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows
end

---One item at a station's market in full: what it is, the market's conditions for it, its recent
---trades and its order book.
---@param station Entity
---@param itemId integer
---@return PlayerTradeDetail
function PlayerTrade:detail(station, itemId)
    local definition = Items:getDefinition(itemId)
    local detail = {
        itemId = itemId, name = itemName(itemId), group = definition and definition.group or "",
        mass = definition and definition.mass or 0, startPrice = MarketplaceSystem:getStartPrice(itemId),
        history = {}, asks = {}, bids = {},
    }
    local market = station and Registry:hasEntity(station) and station:get(Economy.Marketplace)
    if not market then return detail end
    detail.conditions = market:getConditions(itemId)
    detail.history = market:getHistory(itemId)
    detail.asks = listOrders(MarketplaceSystem:sortAsks(market:getAsks(), itemId), station)
    detail.bids = listOrders(MarketplaceSystem:sortBids(market:getBids(), itemId), station)
    return detail
end

---A limit price to start an order from: for a purchase the best ask, for a sale the best bid; else
---the best price on the other side, else the item's start price.
---@param station Entity
---@param itemId integer
---@param side "buy"|"sell"
---@return integer
function PlayerTrade:startingLimit(station, itemId, side)
    local quote = MarketplaceSystem:quote(station, itemId, PlayerManager:getShip())
    local first, second = quote.bestAsk, quote.bestBid
    if side == "sell" then first, second = quote.bestBid, quote.bestAsk end
    return first or second or math.floor(MarketplaceSystem:getStartPrice(itemId))
end

---What the haul and recovery contracts pay the ship for `units` of an item sold at a station.
---@param ship Entity
---@param station Entity
---@param itemId integer
---@param units integer
---@return number
local function contractFees(ship, station, itemId, units)
    local fee, key = 0, station.id .. ":" .. itemId
    local haul = ProjectMethods.contracts("haul")[key]
    if haul and ProjectMethods.mayTake(haul.data, ship) then fee = haul.fee * units end
    local recover = ProjectMethods.contracts("recover", ship)[key]
    if recover then
        local t = recover.data.target
        fee = fee + recover.fee * math.max(0, math.min(units, t.quantity - (t.recovered or 0)))
    end
    return fee
end

---What an order (`side` "buy" or "sell") of `quantity` at `limit` would come to now, as `place` makes
---it: the market's orders on the other side that meet the limit trade at once, each at the middle of
---the two prices (as the market settles), the best first; the rest waits in the book at the limit.
---The quantity is kept to what the player's credits pay for at the limit and the hold has room for
---(buying), or to what the store sold from holds (selling).
---@param station Entity
---@param itemId integer
---@param side "buy"|"sell"
---@param quantity integer
---@param limit integer
---@param from PlayerStore|nil Where a sale's goods are; nil: the hold
---@return PlayerTradeEstimate
function PlayerTrade:estimate(station, itemId, side, quantity, limit, from)
    local estimate = { quantity = 0, now = 0, nowValue = 0, rest = 0, restValue = 0, value = 0, taxPercent = 0,
        tax = 0, standingPercent = 0, standingTax = 0, riskPercent = 0, fee = 0, total = 0 }
    local ship = PlayerManager:getShip()
    local inventory = ship and ship:get(Economy.Inventory)
    local market = station and Registry:hasEntity(station) and station:get(Economy.Marketplace)
    if not inventory or not market or not limit or limit < 1 then return estimate end
    limit = math.floor(limit)
    estimate.limit = limit
    estimate.taxPercent = MarketplaceSystem:taxPercentFor(station, ship)
    estimate.standingPercent = MarketplaceSystem:standingPercentFor(station, ship)
    estimate.standing = require("Modules.Factions.Managers.Reputation"):levelAt(station).name
    local maker = station:get(Economy.MarketMaker)
    if maker then estimate.riskPercent = maker:getRisk(side == "buy" and "ask" or "bid", itemId) * 100 end

    local q = math.max(0, math.floor(quantity))
    local caps
    if side == "buy" then
        caps = {
            { "credits", math.floor(PlayerManager:credits() / limit) },
            { "room", InventoryManager:getRoomFor(inventory, itemId) },
        }
    else
        local seller = sellerAt(station, from)
        caps = { { "held", seller and InventoryManager:count(seller:get(Economy.Inventory), itemId) or 0 } }
    end
    for _, cap in ipairs(caps) do
        if cap[2] < q then q, estimate.cap = math.max(0, cap[2]), cap[1] end
    end
    estimate.quantity = q

    -- The other side's orders that meet the limit, best first; the player's own don't trade with it.
    local others
    if side == "buy" then
        others = MarketplaceSystem:sortAsks(market:getAsks(), itemId)
    else
        others = MarketplaceSystem:sortBids(market:getBids(), itemId)
    end
    local left = q
    for _, order in ipairs(others) do
        if left <= 0 then break end
        local price = order:get(Economy.Price):getPrice()
        if (side == "buy" and price > limit) or (side == "sell" and price < limit) then break end
        if not Traders:areOne(order:get(Economy.Ownership):getOwner(), ship.id) then
            local take = math.min(left, order:get(Economy.Quantity):getQuantity())
            local bid, ask = math.max(price, limit), math.min(price, limit)
            estimate.now = estimate.now + take
            estimate.nowValue = estimate.nowValue + take * MarketplaceSystem:calculateTradePrice(bid, ask)
            left = left - take
        end
    end
    estimate.rest = left
    estimate.restValue = left * limit
    estimate.value = estimate.nowValue + estimate.restValue
    estimate.tax = math.floor(estimate.value * estimate.taxPercent / 100)
    -- The standing markup or discount, a line of its own (it is levied with the tax).
    local levied = estimate.taxPercent + estimate.standingPercent
    estimate.standingTax = math.floor(estimate.value * levied / 100) - estimate.tax
    if side == "buy" then
        estimate.total = -(estimate.value + estimate.tax + estimate.standingTax)
    else
        estimate.fee = contractFees(ship, station, itemId, estimate.now)
        estimate.total = estimate.value - estimate.tax - estimate.standingTax + estimate.fee
    end
    return estimate
end

---How many more units of an item the player's hold has room for.
---@param itemId integer
---@return integer
function PlayerTrade:roomFor(itemId)
    local ship = PlayerManager:getShip()
    local inventory = ship and ship:get(Economy.Inventory)
    return inventory and InventoryManager:getRoomFor(inventory, itemId) or 0
end

---Buys up to `quantity` of an item at the station's best ask. Returns what was bought and spent.
---@param station Entity
---@param itemId integer
---@param quantity integer
---@return integer bought, number spent
function PlayerTrade:buy(station, itemId, quantity)
    local ship = PlayerManager:getShip()
    if not ship or not station then return 0, 0 end
    local quote = MarketplaceSystem:quote(station, itemId, ship)
    if not quote.bestAsk then return 0, 0 end
    local bought, spent = MarketplaceSystem:buyNow(station, ship, itemId, quantity, quote.bestAsk)
    if bought > 0 then Log.Info("Player: bought %d %s for %d", bought, itemName(itemId), spent) end
    return bought, spent
end

---Sells up to `quantity` of an item at the station's best bid, with a haul or recovery contract's
---fee on top where one covers it. Returns what was sold and earned (the fee included).
---@param station Entity
---@param itemId integer
---@param quantity integer
---@param from PlayerStore|nil Where the goods are; nil: the hold
---@return integer sold, number earned
function PlayerTrade:sell(station, itemId, quantity, from)
    local ship = PlayerManager:getShip()
    local seller = station and sellerAt(station, from)
    if not ship or not seller then return 0, 0 end
    local quote = MarketplaceSystem:quote(station, itemId, ship)
    if not quote.bestBid then return 0, 0 end
    local held = InventoryManager:count(seller:get(Economy.Inventory), itemId)
    local sold, earned = MarketplaceSystem:sellNow(station, seller, itemId, math.min(quantity, held), quote.bestBid)
    local fee = ProjectMethods.payHaul(ship, station.id, itemId, sold) + ProjectMethods.payRecover(ship, station.id, itemId, sold)
    if sold > 0 then Log.Info("Player: sold %d %s for %d (contract fee %d)", sold, itemName(itemId), earned, fee) end
    return sold, earned + fee
end

-- Orders ---------------------------------------------------------------------------------------

local ENDED = {
    [Enums.OrderStatus.Filled] = "filled",
    [Enums.OrderStatus.Cancelled] = "cancelled",
    [Enums.OrderStatus.Expired] = "expired",
}

---Reads an order's state from its market order. A market order is destroyed when it ends, so the
---record keeps the order's quantity and status components: they hold what was left and how it ended.
---@param record PlayerOrder
local function refresh(record)
    record.filled = record.quantity - record.quantityLeft:getQuantity()
    if Registry:hasEntity(record.order) then
        if record.filled > 0 then record.status = "partial" else record.status = "open" end
    else
        record.status = ENDED[record.orderStatus:getStatus()] or "invalid"
    end
end

---The player's orders, the oldest first: what each asked for and has traded, and where it stands.
---A new player starts with none.
---@return PlayerOrder[]
function PlayerTrade:orders()
    local player = PlayerManager:getPlayer()
    local playerId = player and player.id or nil
    if playerId ~= self.placedBy then self.placed, self.placedBy = {}, playerId end
    for _, record in ipairs(self.placed) do refresh(record) end
    return self.placed
end

---Places an order at a station's market: a bid (`side` "buy") for up to `quantity` at `limit` or
---less, out of the player's credits, or an ask ("sell") of the goods in the hold or the warehouse at
---`limit` or more. What meets the limit trades at once; the rest waits in the book for `orderTtl`
---economy seconds, filling as other traders meet it (bought goods go into the ship's hold, unsold ones
---back to where they were). What sells at once earns the fee of a haul or recovery contract that covers
---it. Nil when the player can't pay for it or doesn't hold the goods.
---@param station Entity
---@param itemId integer
---@param side "buy"|"sell"
---@param quantity integer
---@param limit integer
---@param ttl number|false|nil Economy seconds it waits in the book; false until it fills or is cancelled; nil `orderTtl`
---@param from PlayerStore|nil Where a sale's goods are; nil: the hold
---@return PlayerOrder|nil order, number fee The order, and the contract fees on what sold at once
function PlayerTrade:place(station, itemId, side, quantity, limit, ttl, from)
    local ship = PlayerManager:getShip()
    local market = station and Registry:hasEntity(station) and station:get(Economy.Marketplace)
    if not ship or not market then return nil, 0 end
    local order
    if ttl == nil then ttl = self.orderTtl end
    local lifetime = ttl or nil
    if side == "buy" then
        order = MarketplaceSystem:postBid(station, ship, itemId, quantity, limit, lifetime)
    else
        local seller = sellerAt(station, from)
        order = seller and MarketplaceSystem:postAsk(station, seller, itemId, quantity, limit, lifetime)
    end
    if not order then return nil, 0 end
    self:orders() -- forgets the orders of an earlier player
    local record = {
        id = self.nextOrderId, side = side, station = station, itemId = itemId, name = itemName(itemId),
        quantity = order:get(Economy.Quantity):getQuantity(), limit = order:get(Economy.Price):getPrice(),
        filled = 0, status = "open", order = order, expiresAt = lifetime and MarketplaceSystem.time + lifetime or nil,
        quantityLeft = order:get(Economy.Quantity), orderStatus = order:get(Economy.OrderStatus),
    }
    self.nextOrderId = self.nextOrderId + 1
    self.placed[#self.placed + 1] = record
    MarketplaceSystem:matchItem(market, itemId)
    refresh(record)
    local fee = 0
    if side == "sell" and record.filled > 0 then
        fee = ProjectMethods.payHaul(ship, station.id, itemId, record.filled)
            + ProjectMethods.payRecover(ship, station.id, itemId, record.filled)
    end
    Log.Info("Player: %s order for %d %s at %d, %d traded at once", side, record.quantity, record.name, record.limit,
        record.filled)
    return record, fee
end

---Cancels one of the player's open orders: what is left of it comes back.
---@param record PlayerOrder
---@return boolean
function PlayerTrade:cancel(record)
    if not Registry:hasEntity(record.order) or not Registry:hasEntity(record.station) then return false end
    local cancelled = MarketplaceSystem:cancelOrder(record.station, record.order)
    refresh(record)
    return cancelled
end

---Forgets the player's orders that have ended.
function PlayerTrade:clearEnded()
    for i = #self.placed, 1, -1 do
        refresh(self.placed[i])
        local status = self.placed[i].status
        if status ~= "open" and status ~= "partial" then table.remove(self.placed, i) end
    end
end

return PlayerTrade()
