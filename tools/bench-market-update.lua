--[[----------------------------------------------------------------------------
  bench-market-update: benchmark 10,000 ticks of MarketSystem:update across
  populated stations, measuring elapsed time and LuaJIT GC memory delta.

  Usage (from the repository root):
      luajit tools/bench-market-update.lua
----------------------------------------------------------------------------]]

local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]bench%-market%-update%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

dofile(repoRoot .. "/script/Core/Structures/Class.lua")
require("Shared.Data.Toml").addSearchPath(repoRoot .. "/res/data/")

Log = {
    Warn = function(fmt, ...) io.stderr:write("WARN  " .. string.format(fmt, ...) .. "\n") end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
}
Math = { Round = function(x) return math.floor(x + 0.5) end }
rawtype = type
function SetLengthMetamethod(_) end
function Color(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function Vec3f(x, y, z) return { x = x, y = y, z = z } end
function Vec2f(x, y) return { x = x, y = y } end
Enums = setmetatable({}, {
    __index = function(t, k)
        local v = setmetatable({}, { __index = function() return 1 end })
        t[k] = v
        return v
    end
})

local ComponentStub = Class("Component", function() end)
function ComponentStub:setComponentName(name) self.componentName = name end
function ComponentStub:getComponentName() return self.componentName end
package.loaded["Core.ECS.Component"] = ComponentStub

Config = { gen = {}, game = {} }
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

local function makeStation()
    local components = {}
    local station = { marketRefreshedAt = 0 }
    function station:isValid() return true end
    function station:get(cls) return components[cls] end
    function station:add(comp)
        components[classOf(comp)] = comp
        return comp
    end
    station:add(StockComponent())
    station:add(ProductionComponent())
    station:add(OrderBookComponent())
    return station
end

local function buildPopulatedStations(stationCount, itemCount, depth, withPlayerOrders)
    local stations = {}
    local keys = {}
    local allItems = {}
    for _, def in pairs(Items.byName) do
        allItems[#allItems + 1] = def
    end
    table.sort(allItems, function(a, b) return a.id < b.id end)
    local totalOrders = 0

    PlayerWallet:reset()
    PlayerWallet:add(1e9, "benchmark")
    local hangars = {}
    MarketSystem:setPlayerAccess({
        hangar = function(key)
            if not hangars[key] then hangars[key] = StockComponent() end
            return hangars[key]
        end,
        cargo = function() return StockComponent() end,
    })

    for s = 1, stationCount do
        local station = makeStation()
        local key = string.format("1:%d", s)
        stations[s] = station
        keys[station] = key
        local book = station:get(OrderBookComponent)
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
            local res = MarketSystem:placeOrder(station, key, "buy", allItems[1].id, 5, 1)
            if res.resting then totalOrders = totalOrders + 1 end
        end
        station.marketRefreshedAt = 0
    end
    return stations, keys, totalOrders
end

local function stepTicks(stations, keys, dt, startTick, count)
    for i = 1, count do
        MarketSystem:update(stations, keys, dt, (startTick + i) * dt)
    end
end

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
