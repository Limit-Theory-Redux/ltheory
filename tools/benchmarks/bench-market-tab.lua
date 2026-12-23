--[[----------------------------------------------------------------------------
  bench-market-tab: benchmark 600 frames of StationTabs.market on a populated
  station (200+ traded items, 5 orders per side), measuring elapsed time and
  LuaJIT GC allocation delta.

  Usage (from the repository root):
      luajit tools/benchmarks/bench-market-tab.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]benchmarks[/\\]bench%-market%-tab%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEconomy = require("lib.headless-economy")
local env = HeadlessEconomy.setup({ repoRoot = repoRoot, quietWarn = true })
local HeadlessEnv = env.HeadlessEnv

-- Minimal UI / engine shims required by StationTabs.Market
local nowClock = 100.0
HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        local captured = nowClock
        return {
            ---@param other { _t?: number }
            ---@return number
            getDifference = function(_, other) return captured - (other._t or 0) end,
            ---@return number
            getElapsed = function() return nowClock - captured end,
            _t = captured,
        }
    end,
})
HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})
HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1 })
HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            isPressed = function() return false end,
            isDown = function() return false end,
            position = function() return { x = 0, y = 0 } end,
        }
    end,
    isPressed = function() return false end,
    isDown = function() return false end,
    isKeyboardAltDown = function() return false end,
    isKeyboardShiftDown = function() return false end,
})
HeadlessEnv.setGlobal("Gui", {
    beginStackContainer = function() end,
    beginHorizontalContainer = function() end,
    beginVerticalContainer = function() end,
    endContainer = function() end,
    setFixedWidth = function() end,
    setFixedHeight = function() end,
    setFixedSize = function() end,
    setPadding = function() end,
    setPaddingEx = function() end,
    setMarginEx = function() end,
    setSpacing = function() end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBorderWidth = function() end,
    setAlpha = function() end,
    setBackgroundColor = function() end,
    setBorderColor = function() end,
    arc = function() end,
    isMouseOver = function() return false end,
})

local noop = function() end
local emptyTbl = function() return {} end

HeadlessEnv.setPreload("Render.Cache", function()
    return { Font = function(name, size) return { name = name, size = size } end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.RichText", function()
    return { text = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        number = function() return {} end,
        text = function() return {} end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.LineIcon", function()
    return { draw = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return {
        now = function() return nowClock end,
        press = function() return 0 end,
        mix = function(a) return a end,
        key = function(base) return base end,
        flash = function() return 0 end,
        appear = function() return 1 end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.UIJuice", function()
    return { gain = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return { anyHovered = function() return false end, draw = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function()
    return { link = noop, show = noop }
end)
HeadlessEnv.setPreload("Shared.Audio.FeedbackCue", function()
    return { play = noop }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFittingSystem", emptyTbl)
HeadlessEnv.setPreload("Modules.Constructs.Managers.PlayerFleet", emptyTbl)
HeadlessEnv.setPreload("Shared.Registries.Hulls", function()
    return { forItem = function() return nil end }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerForces", emptyTbl)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerBlueprints", emptyTbl)
HeadlessEnv.setPreload("Modules.Economy.Managers.BountyBoard", emptyTbl)
HeadlessEnv.setPreload("Modules.Economy.Managers.ContractBoard", emptyTbl)
HeadlessEnv.setPreload("Modules.Economy.Managers.MarketIntel", emptyTbl)
HeadlessEnv.setPreload("Modules.Economy.Managers.PriceHistory", function()
    return { get = function() return nil, nil end }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.MarketEvents", function()
    return { affecting = function() return {} end, weight = function() return 0 end, now = 0 }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.StationEquity", function()
    return { isMajority = function() return false end }
end)
HeadlessEnv.setPreload("Modules.NPC.Polities", function()
    return { ownerOf = function() return nil end, taken = {}, byId = {} }
end)
HeadlessEnv.setPreload("Modules.NPC.Reputation", function()
    return { isHostile = function() return false end, get = function() return 0 end }
end)
HeadlessEnv.setPreload("Modules.NPC.Factions", function()
    return { name = function(id) return tostring(id or "") end }
end)
HeadlessEnv.setPreload("Modules.Progression.ProfessionTracks", function()
    return { discountMultiplier = function() return 1.0 end }
end)

-- Lightweight StationFrame shim that mirrors the real list/search/widget contract
local searchQueries = {} ---@type table<string, string>
local C = {
    TEXT = Color(1, 1, 1, 1),
    SUB = Color(0.8, 0.8, 0.8, 1),
    DIM = Color(0.5, 0.5, 0.5, 1),
    ACCENT = Color(0.25, 0.82, 0.75, 1),
    VALUE = Color(0.95, 0.8, 0.36, 1),
    WARN = Color(1, 0.78, 0.28, 1),
    GAIN = Color(0.32, 0.84, 0.58, 1),
    RULE = Color(1, 1, 1, 0.1),
    ROW_RULE = Color(1, 1, 1, 0.06),
    TILE = Color(0.03, 0.04, 0.055, 0.94),
    SELECT = Color(0.25, 0.82, 0.75, 0.12),
    HOVER = Color(1, 1, 1, 0.05),
}
local F = { BODY = "body", BODY_SEMI = "body_semi", MONO = "mono", HEAD_SEMI = "head_semi" }
HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationFrame", function()
    return {
        C = C,
        F = F,
        STEP_H = 34,
        STEP_VALUE_W = 120,
        type = { label = 12, mono = 12, body = 13 },
        px = function(n) return n end,
        txt = noop,
        cell = noop,
        grouped = function(n) return tostring(n) end,
        truncate = function(s) return tostring(s or "") end,
        truncateAffix = function(prefix, s, suffix) return tostring(prefix or "") .. tostring(s or "") .. tostring(suffix or "") end,
        button = function() return false end,
        rule = noop,
        gap = noop,
        label = noop,
        tile = noop,
        para = noop,
        panel = noop,
        endPanel = noop,
        titleBar = noop,
        columns = noop,
        empty = noop,
        row = function() return false, false end,
        endRow = noop,
        itemTwoLine = noop,
        list = function() return 1 end,
        endList = noop,
        more = noop,
        navSlot = function() return false, false end,
        filters = function() return nil end,
        stepper = function(v) return v end,
        textField = noop,
        failed = noop,
        iconKind = function() return "cargo" end,
        query = function(id) return searchQueries[id] or "" end,
        search = noop,
    }
end)

local Items = env.Items
local StockComponent = env.StockComponent
local ProductionComponent = env.ProductionComponent
local OrderBookComponent = env.OrderBookComponent

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local MarketTab = require("UI.HmGui.Views.Gameplay.StationTabs.Market")

local STATION_KEY = "1:1"
HeadlessEnv.setGlobal("Meridian", {
    docked = { key = STATION_KEY, hideout = false },
    currentSystemId = 1,
    simTime = 100.0,
    notify = noop,
})

PlayerWallet:reset()
PlayerWallet:add(1e9, "bench")
PlayerCargo:reset()

local station = env.makeEntity("BenchMarketStation")
station:add(StockComponent())
station:add(ProductionComponent())
local book = assert(station:add(OrderBookComponent())) --[[@as OrderBookComponent]]

MarketSystem:setPlayerAccess({
    ---@param key string
    ---@return StockComponent
    hangar = function(key) return PlayerFactories:hangar(key) end,
    ---@return StockComponent
    cargo = function() return PlayerCargo:get() end,
})

---@type ItemDefinition[]
local allItems = {}
for _, def in pairs(Items.byName) do
    allItems[#allItems + 1] = def
end
---@param a ItemDefinition
---@param b ItemDefinition
---@return boolean
table.sort(allItems, function(a, b) return a.id < b.id end)

local ITEM_COUNT = math.min(220, #allItems)
local ORDERS_PER_SIDE = 5

for i = 1, ITEM_COUNT do
    local item = allItems[i]
    local basePrice = math.max(20, math.floor(item.startEquilibriumPrice or 100))
    for step = 1, ORDERS_PER_SIDE do
        book:insert({
            side = "buy",
            itemId = item.id,
            price = math.max(1, basePrice - step * 3),
            units = 10 * step,
            owner = "station",
            placedAt = 0,
        })
        book:insert({
            side = "sell",
            itemId = item.id,
            price = basePrice + step * 3,
            units = 10 * step,
            owner = "station",
            placedAt = 0,
        })
    end
end
-- Add a few player orders so playerOrders has realistic work
MarketSystem.now = 100
MarketSystem:placeOrder(station, STATION_KEY, "buy", allItems[1].id, 5, 1)
MarketSystem:placeOrder(station, STATION_KEY, "buy", allItems[2].id, 3, 1)

local FRAMES = 600
local W, H = 1600, 900

-- Warm up
for _ = 1, 20 do
    MarketTab(station, W, H)
end

collectgarbage("collect")
collectgarbage("collect")
collectgarbage("stop")

local memBefore = collectgarbage("count")
local t0 = os.clock()
for _ = 1, FRAMES do
    MarketTab(station, W, H)
end
local elapsed = os.clock() - t0
local memAfter = collectgarbage("count")

collectgarbage("restart")
collectgarbage("collect")

local memDeltaKB = memAfter - memBefore
print(string.format(
    "[market-tab-steady] items=%d ordersPerSide=%d frames=%d | elapsed=%.3f ms (%.3f ms/frame) | gcDelta=%.1f KB (%.2f KB/frame)",
    ITEM_COUNT, ORDERS_PER_SIDE, FRAMES,
    elapsed * 1000, (elapsed * 1000) / FRAMES,
    memDeltaKB, memDeltaKB / FRAMES
))
