--[[----------------------------------------------------------------------------
  test-order-book-expiry: unit tests for expiring-order tracking in
  OrderBookComponent and lapse handling in MarketSystem:update.

  Usage (from the repository root):
      luajit tools/tests/test-order-book-expiry.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-order%-book%-expiry%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

---@type string[]
local loggedErrors = {}
HeadlessEnv.setGlobal("Log", {
    Warn = function() end,
    Error = function(fmt, ...)
        loggedErrors[#loggedErrors + 1] = string.format(fmt, ...)
    end,
    Info = function() end,
    Debug = function() end,
})

local ComponentStub = Class("Component", function() end) --[[@as Component]]
---@param name string
function ComponentStub:setComponentName(name) self.componentName = name end
function ComponentStub:getComponentName() return self.componentName end
package.loaded["Core.ECS.Component"] = ComponentStub

HeadlessEnv.setGlobal("Config", { gen = {}, game = {} })
require("Config.General.GameConfig")

require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ProductionDefs")

local SeedStub = Class("SeedComponent", function(self, seed) self.seed = seed end)
function SeedStub:getSeed() return self.seed end
function SeedStub:setComponentName() end
package.loaded["Modules.Core.Components"] = { Seed = SeedStub }

local StockComponent = require("Modules.Economy.Components.StockComponent")
local ProductionComponent = require("Modules.Economy.Components.ProductionComponent")
local WorkforceComponent = require("Modules.Economy.Components.WorkforceComponent")
local OrderBookComponent = require("Modules.Economy.Components.OrderBookComponent")

package.loaded["Modules.Economy.Components"] = {
    Stock = StockComponent,
    Production = ProductionComponent,
    Workforce = WorkforceComponent,
    OrderBook = OrderBookComponent,
}

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")

local passed = 0
local failed = 0

---@param name string
---@param fn fun()
local function test(name, fn)
    loggedErrors = {}
    MarketSystem:resetParked()
    local ok, err = pcall(fn)
    if ok and #loggedErrors > 0 then
        ok = false
        err = "unexpected Log.Error: " .. table.concat(loggedErrors, "; ")
    end
    if ok then
        passed = passed + 1
        print("PASS  " .. name)
    else
        failed = failed + 1
        io.stderr:write("FAIL  " .. name .. ": " .. tostring(err) .. "\n")
    end
end

---@class (exact) MockStationEntity : Entity
---@field marketRefreshedAt number

---@return MockStationEntity
local function makeStation()
    ---@type table<Component, Component>
    local components = {}
    local station = { marketRefreshedAt = 0 }
    function station:isValid() return true end
    ---@param cls Component
    ---@return Component|nil
    function station:get(cls) return components[cls] end
    ---@param comp Component
    ---@return Component
    function station:add(comp)
        components[classOf(comp) --[[@as Component]]] = comp
        return comp
    end
    station:add(StockComponent())
    station:add(ProductionComponent())
    station:add(OrderBookComponent())
    return station --[[@as MockStationEntity]]
end

---@param startingCredits? number
---@return table<string, StockComponent>
local function setupPlayer(startingCredits)
    PlayerWallet:reset()
    PlayerWallet.balance = startingCredits or 100000
    ---@type table<string, StockComponent>
    local hangars = {}
    local cargo = StockComponent()
    MarketSystem:setPlayerAccess({
        ---@param key string
        ---@return StockComponent
        hangar = function(key)
            if not hangars[key] then hangars[key] = StockComponent() end
            return hangars[key]
        end,
        cargo = function() return cargo end,
    })
    return hangars
end

-- Pick two real items from the registry
---@type ItemDefinition[]
local testItems = {}
for _, def in pairs(Items.byName) do
    testItems[#testItems + 1] = def
end
table.sort(testItems, function(a, b) return a.id < b.id end)
local ITEM_A = testItems[1]
local ITEM_B = testItems[2]

------------------------------------------------------------------------------
-- Tests
------------------------------------------------------------------------------

test("non-expiring station orders are not tracked in expiring index", function()
    local station = makeStation()
    local book = station:get(OrderBookComponent)
    assert(book ~= nil)
    assert(#book.expiring == 0)
    assert(book.nextExpiry == math.huge)
    assert(book:collectExpired(0) == nil)

    book:insert({
        side = "buy", itemId = ITEM_A.id, price = 50, units = 10,
        owner = "station", placedAt = 0,
    })
    book:insert({
        side = "sell", itemId = ITEM_A.id, price = 80, units = 10,
        owner = "station", placedAt = 0,
    })

    assert(#book.expiring == 0, "station orders without expiresAt must not be in book.expiring")
    assert(book.nextExpiry == math.huge, "nextExpiry must stay math.huge")
    assert(book:collectExpired(1e9) == nil, "collectExpired must return nil when no orders expire")

    local key = "1:1"
    station.marketRefreshedAt = 1e8
    MarketSystem:update({ station }, { [station] = key }, 1, 1e8 + 1)
    assert(#book:allOrders("buy") == 1)
    assert(#book:allOrders("sell") == 1)
end)

test("expiring player buy and sell limit orders lapse with escrow release", function()
    local hangars = setupPlayer(50000)
    local station = makeStation()
    local key = "1:1"
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    local hangar = assert(hangars[key] or MarketSystem:playerStore(key))
    hangar:add(ITEM_B.id, 15)

    local lifetime = Config.game.market.orderLifetime
    MarketSystem.now = 100

    local buyRes = MarketSystem:placeOrder(station, key, "buy", ITEM_A.id, 10, 200)
    assert(buyRes.resting, "buy order should rest")
    local buyOrder = assert(buyRes.resting)
    local expectedExpiry = 100 + lifetime
    assert(buyOrder.expiresAt == expectedExpiry)
    assert(#book.expiring == 1)
    assert(book.nextExpiry == expectedExpiry)

    local walletAfterBuy = PlayerWallet:get()

    MarketSystem.now = 110
    local sellRes = MarketSystem:placeOrder(station, key, "sell", ITEM_B.id, 5, 500)
    assert(sellRes.resting, "sell order should rest")
    local sellOrder = assert(sellRes.resting)
    assert(sellOrder.expiresAt == 110 + lifetime)
    assert(#book.expiring == 2)
    assert(book.nextExpiry == expectedExpiry, "nextExpiry must stay earliest")
    assert(hangar:count(ITEM_B.id) == 10, "5 units should be in escrow")

    local walletBeforeExpiry = PlayerWallet:get()

    -- Before expiry: nothing lapses
    station.marketRefreshedAt = expectedExpiry - 1
    MarketSystem:update({ station }, { [station] = key }, 1, expectedExpiry - 1)
    assert(buyOrder.state == MarketSystem.OrderState.Open)
    assert(sellOrder.state == MarketSystem.OrderState.Open)
    assert(#book.expiring == 2)

    -- Exactly at buyOrder.expiresAt: only buyOrder lapses
    station.marketRefreshedAt = expectedExpiry
    MarketSystem:update({ station }, { [station] = key }, 1, expectedExpiry)
    assert(buyOrder.state == MarketSystem.OrderState.Expired)
    assert(buyOrder.escrowCredits == 0)
    assert(PlayerWallet:get() == walletBeforeExpiry + 10 * 200, "buy escrow must be refunded")
    assert(sellOrder.state == MarketSystem.OrderState.Open)
    assert(#book.expiring == 1)
    assert(book.nextExpiry == 110 + lifetime, "nextExpiry must advance to remaining order")

    -- At sellOrder.expiresAt: sellOrder lapses and restores hangar units
    station.marketRefreshedAt = 110 + lifetime
    MarketSystem:update({ station }, { [station] = key }, 1, 110 + lifetime)
    assert(sellOrder.state == MarketSystem.OrderState.Expired)
    assert(sellOrder.escrowUnits == 0)
    assert(hangar:count(ITEM_B.id) == 15, "sell escrow units must be restored")
    assert(#book.expiring == 0)
    assert(book.nextExpiry == math.huge)
    assert(walletAfterBuy > 0)
end)

test("multiple orders expiring in the same tick all lapse safely", function()
    local hangars = setupPlayer(100000)
    local station = makeStation()
    local key = "1:2"
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    local hangar = assert(hangars[key] or MarketSystem:playerStore(key))
    hangar:add(ITEM_A.id, 10)
    hangar:add(ITEM_B.id, 10)

    local lifetime = Config.game.market.orderLifetime
    MarketSystem.now = 50
    local o1 = assert(MarketSystem:placeOrder(station, key, "buy", ITEM_A.id, 2, 100).resting)
    local o2 = assert(MarketSystem:placeOrder(station, key, "sell", ITEM_A.id, 3, 400).resting)
    local o3 = assert(MarketSystem:placeOrder(station, key, "sell", ITEM_B.id, 4, 300).resting)
    MarketSystem.now = 200
    local o4 = assert(MarketSystem:placeOrder(station, key, "buy", ITEM_B.id, 2, 50).resting)

    assert(#book.expiring == 4)
    assert(book.nextExpiry == 50 + lifetime)

    -- Advance past o1/o2/o3 expiry but before o4
    local tickNow = 50 + lifetime + 5
    station.marketRefreshedAt = tickNow
    MarketSystem:update({ station }, { [station] = key }, 1, tickNow)

    assert(o1.state == MarketSystem.OrderState.Expired)
    assert(o2.state == MarketSystem.OrderState.Expired)
    assert(o3.state == MarketSystem.OrderState.Expired)
    assert(o4.state == MarketSystem.OrderState.Open)
    assert(#book.expiring == 1)
    assert(book.expiring[1] == o4)
    assert(book.nextExpiry == 200 + lifetime)
end)

test("cancelled and filled orders are cleaned from expiring and recompute nextExpiry", function()
    setupPlayer(100000)
    local station = makeStation()
    local key = "1:3"
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    local lifetime = Config.game.market.orderLifetime

    MarketSystem.now = 10
    local earliest = assert(MarketSystem:placeOrder(station, key, "buy", ITEM_A.id, 5, 1000).resting)
    MarketSystem.now = 20
    local middle = assert(MarketSystem:placeOrder(station, key, "buy", ITEM_B.id, 4, 2000).resting)
    MarketSystem.now = 30
    local latest = assert(MarketSystem:placeOrder(station, key, "buy", ITEM_A.id, 3, 500).resting)

    assert(#book.expiring == 3)
    assert(book.nextExpiry == 10 + lifetime)

    -- Cancel earliest: nextExpiry should recompute to middle's expiresAt
    assert(MarketSystem:cancel(station, key, earliest, false) == true)
    assert(earliest.state == MarketSystem.OrderState.Cancelled)
    assert(#book.expiring == 2)
    assert(book.nextExpiry == 20 + lifetime)

    -- Removing an already-removed order returns false and does not corrupt state
    assert(book:remove(earliest) == false)
    assert(#book.expiring == 2)
    assert(book.nextExpiry == 20 + lifetime)

    -- Partially fill middle: still in expiring with same nextExpiry
    local soldPartial = MarketSystem:npcSell(station, key, ITEM_B.id, 1)
    assert(soldPartial == 1)
    assert(middle.units == 3)
    assert(#book.expiring == 2)
    assert(book.nextExpiry == 20 + lifetime)

    -- Fully fill remaining units of middle: removed from expiring, nextExpiry advances to latest
    local soldRest = MarketSystem:npcSell(station, key, ITEM_B.id, 3)
    assert(soldRest == 3)
    assert(middle.state == MarketSystem.OrderState.Filled)
    assert(#book.expiring == 1)
    assert(book.expiring[1] == latest)
    assert(book.nextExpiry == 30 + lifetime)
end)

test("removeOwner cleans expiring orders and recomputes nextExpiry", function()
    local book = OrderBookComponent()
    book:insert({ side = "buy", itemId = ITEM_A.id, price = 100, units = 10, owner = "station", placedAt = 0 })
    book:insert({ side = "buy", itemId = ITEM_A.id, price = 110, units = 5, owner = "player", placedAt = 0, expiresAt = 500 })
    book:insert({ side = "sell", itemId = ITEM_B.id, price = 120, units = 5, owner = "player", placedAt = 0, expiresAt = 300 })
    book:insert({ side = "sell", itemId = ITEM_A.id, price = 130, units = 5, owner = "npc", placedAt = 0, expiresAt = 700 })

    assert(#book.expiring == 3)
    assert(book.nextExpiry == 300)

    -- Removing station orders (no expiresAt) must leave expiring intact
    local stationRemoved = book:removeOwner("station")
    assert(#stationRemoved == 1)
    assert(#book.expiring == 3)
    assert(book.nextExpiry == 300)

    -- Removing player orders removes both player entries and recomputes nextExpiry to npc's 700
    local playerRemoved = book:removeOwner("player")
    assert(#playerRemoved == 2)
    assert(#book.expiring == 1)
    assert(book.nextExpiry == 700)

    -- Removing npc orders empties expiring and resets nextExpiry to math.huge
    local npcRemoved = book:removeOwner("npc")
    assert(#npcRemoved == 1)
    assert(#book.expiring == 0)
    assert(book.nextExpiry == math.huge)
    assert(book:collectExpired(1000) == nil)
end)

test("park and unpark preserve expiresAt and re-index restored orders", function()
    setupPlayer(100000)
    local oldStation = makeStation()
    local key = "2:1"
    local oldBook = assert(oldStation:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    local lifetime = Config.game.market.orderLifetime

    MarketSystem.now = 40
    local o1 = assert(MarketSystem:placeOrder(oldStation, key, "buy", ITEM_A.id, 4, 250).resting)
    MarketSystem.now = 80
    local o2 = assert(MarketSystem:placeOrder(oldStation, key, "buy", ITEM_B.id, 2, 300).resting)

    assert(#oldBook.expiring == 2)
    assert(oldBook.nextExpiry == 40 + lifetime)

    local parkedCount = MarketSystem:park(oldStation, key)
    assert(parkedCount == 2)
    assert(#oldBook.expiring == 0)
    assert(oldBook.nextExpiry == math.huge)
    assert(o1.state == MarketSystem.OrderState.Parked)
    assert(o2.state == MarketSystem.OrderState.Parked)

    -- New station after jumping back
    local newStation = makeStation()
    local newBook = assert(newStation:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    local restoredCount = MarketSystem:unpark(newStation, key)
    assert(restoredCount == 2)
    assert(#newBook.expiring == 2, "unparked orders must be indexed in expiring")
    assert(newBook.nextExpiry == 40 + lifetime, "nextExpiry must reflect earliest restored expiresAt")
    assert(o1.state == MarketSystem.OrderState.Open)
    assert(o2.state == MarketSystem.OrderState.Open)

    local walletBefore = PlayerWallet:get()

    -- Advance past o1 expiry only
    local t1 = 40 + lifetime
    newStation.marketRefreshedAt = t1
    MarketSystem:update({ newStation }, { [newStation] = key }, 1, t1)
    assert(o1.state == MarketSystem.OrderState.Expired)
    assert(PlayerWallet:get() == walletBefore + 4 * 250)
    assert(o2.state == MarketSystem.OrderState.Open)
    assert(#newBook.expiring == 1)
    assert(newBook.nextExpiry == 80 + lifetime)

    -- Advance past o2 expiry
    local t2 = 80 + lifetime
    newStation.marketRefreshedAt = t2
    MarketSystem:update({ newStation }, { [newStation] = key }, 1, t2)
    assert(o2.state == MarketSystem.OrderState.Expired)
    assert(PlayerWallet:get() == walletBefore + 4 * 250 + 2 * 300)
    assert(#newBook.expiring == 0)
    assert(newBook.nextExpiry == math.huge)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
