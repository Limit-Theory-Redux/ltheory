--[[----------------------------------------------------------------------------
  bench-market-update: benchmark 10,000 ticks of MarketSystem:update across
  populated stations, measuring elapsed time and LuaJIT GC memory delta.

  Usage (from the repository root):
      luajit tools/benchmarks/bench-market-update.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]benchmarks[/\\]bench%-market%-update%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEconomy = require("lib.headless-economy")
local env = HeadlessEconomy.setup({ repoRoot = repoRoot })

local Items = env.Items
local StockComponent = env.StockComponent
local ProductionComponent = env.ProductionComponent
local OrderBookComponent = env.OrderBookComponent

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")

---@return HeadlessEntity
local function makeStation()
    local station = env.makeEntity("BenchStation")
    station.marketRefreshedAt = 0
    station:add(StockComponent())
    station:add(ProductionComponent())
    station:add(OrderBookComponent())
    return station
end

---@param stationCount integer
---@param itemCount integer
---@param depth integer
---@param withPlayerOrders boolean
---@return HeadlessEntity[], table<HeadlessEntity, string>, integer
local function buildPopulatedStations(stationCount, itemCount, depth, withPlayerOrders)
    ---@type HeadlessEntity[]
    local stations = {}
    ---@type table<HeadlessEntity, string>
    local keys = {}
    ---@type ItemDefinition[]
    local allItems = {}
    for _, def in pairs(Items.byName) do
        allItems[#allItems + 1] = def
    end
    ---@param a ItemDefinition
    ---@param b ItemDefinition
    ---@return boolean
    table.sort(allItems, function(a, b) return a.id < b.id end)
    ---@type integer
    local totalOrders = 0

    PlayerWallet:reset()
    PlayerWallet:add(1e9, "benchmark")
    ---@type table<string, StockComponent>
    local hangars = {}
    MarketSystem:setPlayerAccess({
        ---@param key string
        ---@return StockComponent
        hangar = function(key)
            if not hangars[key] then hangars[key] = StockComponent() end
            return hangars[key]
        end,
        ---@return StockComponent
        cargo = function() return StockComponent() end,
    })

    for s = 1, stationCount do
        local station = makeStation()
        local key = string.format("1:%d", s)
        stations[s] = station
        keys[station] = key
        local book = assert(station:get(OrderBookComponent))
        local count = math.min(itemCount, #allItems)
        for i = 1, count do
            local item = allItems[i]
            local basePrice = math.max(10, math.floor(item.startEquilibriumPrice or 100))
            for step = 1, depth do
                book:insert({
                    side = "buy",
                    itemId = item.id,
                    price = math.max(1, basePrice - step * 2),
                    units = 20 * step,
                    owner = "station",
                    placedAt = 0,
                })
                book:insert({
                    side = "sell",
                    itemId = item.id,
                    price = basePrice + step * 2,
                    units = 20 * step,
                    owner = "station",
                    placedAt = 0,
                })
                totalOrders = totalOrders + 2
            end
        end
        if withPlayerOrders and count >= 2 then
            MarketSystem.now = 0
            local res = MarketSystem:placeOrder(station, key, "buy", allItems[1].id, 5, 1) --[[@as { resting?: boolean }|nil]]
            if res and res.resting then totalOrders = (totalOrders --[[@as integer]]) + 1 end
        end
        station.marketRefreshedAt = 0
    end
    return stations, keys, totalOrders
end

---@param stations HeadlessEntity[]
---@param keys table<HeadlessEntity, string>
---@param dt number
---@param startTick integer
---@param count integer
local function stepTicks(stations, keys, dt, startTick, count)
    for i = 1, count do
        MarketSystem:update(stations, keys, dt, (startTick + i) * dt)
    end
end

---@param label string
---@param stations HeadlessEntity[]
---@param keys table<HeadlessEntity, string>
---@param totalOrders integer
---@param ticks integer
---@return number, number
local function runBench(label, stations, keys, totalOrders, ticks)
    local refreshInterval = Config.game.market.refreshInterval or 60
    -- Keep `now` strictly below `refreshInterval` so we isolate the per-tick
    -- expiration check without triggering station order refreshes.
    local dt = (refreshInterval * 0.5) / (ticks + 500)

    -- Warm up LuaJIT traces on the exact loop used for measurement
    stepTicks(stations, keys, dt, 0, 200)

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")

    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    stepTicks(stations, keys, dt, 200, ticks)
    local elapsed = os.clock() - t0
    local memAfter = collectgarbage("count")

    collectgarbage("restart")
    collectgarbage("collect")

    local memDeltaKB = memAfter - memBefore
    local bytesPerTick = (memDeltaKB * 1024) / ticks
    print(string.format(
        "[%s] stations=%d totalOrders=%d ticks=%d | elapsed=%.3f ms (%.3f us/tick) | gcDelta=%.3f KB (%.2f B/tick)",
        label, #stations, totalOrders, ticks,
        elapsed * 1000, (elapsed * 1e6) / ticks,
        memDeltaKB, bytesPerTick
    ))
    return elapsed, memDeltaKB
end

local TICKS = 10000
local STATIONS = 6
local ITEMS_PER_STATION = 40
local DEPTH = 3

local stationsA, keysA, ordersA = buildPopulatedStations(STATIONS, ITEMS_PER_STATION, DEPTH, false)
runBench("station-only (no expiring)", stationsA, keysA, ordersA, TICKS)

local stationsB, keysB, ordersB = buildPopulatedStations(STATIONS, ITEMS_PER_STATION, DEPTH, true)
runBench("with resting player orders (not lapsed)", stationsB, keysB, ordersB, TICKS)
