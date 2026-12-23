--[[----------------------------------------------------------------------------
  test-market-tab-cache: unit and regression tests for OrderBookComponent,
  StockComponent, and ShoppingList version counters, layered caching in
  StationTabs.Market, and direct sorted order-book rendering.

  Usage (from the repository root):
      luajit tools/tests/test-market-tab-cache.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-market%-tab%-cache%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEconomy = require("lib.headless-economy")
local env = HeadlessEconomy.setup({ repoRoot = repoRoot, quietWarn = true })
local HeadlessEnv = env.HeadlessEnv

-- Capture rendered UI output from StationTabs.Market
---@type { itemRows: { id: integer, name: string, subNote: string|nil }[], headers: string[], cells: string[], tiles: { label: string, value: string }[], filterLabels: string[] }
local uiLog = { itemRows = {}, headers = {}, cells = {}, tiles = {}, filterLabels = {} }
local function resetUiLog()
    uiLog.itemRows = {}
    uiLog.headers = {}
    uiLog.cells = {}
    uiLog.tiles = {}
    uiLog.filterLabels = {}
end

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
    return {
        ownerOf = function() return nil end,
        gain = function() return 0 end,
        influence = noop,
        taken = {},
        byId = {},
    }
end)
HeadlessEnv.setPreload("Modules.NPC.Reputation", function()
    return { isHostile = function() return false end, get = function() return 0 end, gain = noop }
end)
HeadlessEnv.setPreload("Modules.NPC.Factions", function()
    return { name = function(id) return tostring(id or "") end }
end)
HeadlessEnv.setPreload("Modules.Progression.ProfessionTracks", function()
    return { discountMultiplier = function() return 1.0 end }
end)

---@type table<string, string>
local searchQueries = {}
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
        ---@param s string
        txt = function(s)
            local str = tostring(s)
            if str:match("^[%+%-]  ") then
                uiLog.headers[#uiLog.headers + 1] = str
            end
        end,
        ---@param _w number
        ---@param s string
        cell = function(_w, s)
            uiLog.cells[#uiLog.cells + 1] = tostring(s)
        end,
        grouped = function(n) return tostring(n) end,
        credits = function(n) return tostring(n) .. " cr" end,
        creditsExact = function(n) return tostring(n) .. " cr" end,
        volume = function(n) return tostring(n) .. " m³" end,
        figureTxt = noop,
        truncate = function(s) return tostring(s or "") end,
        truncateAffix = function(prefix, s, suffix) return tostring(prefix or "") .. tostring(s or "") .. tostring(suffix or "") end,
        button = function() return false end,
        rule = noop,
        gap = noop,
        label = noop,
        ---@param _w number
        ---@param lbl string
        ---@param val string
        tile = function(_w, lbl, val)
            uiLog.tiles[#uiLog.tiles + 1] = { label = tostring(lbl), value = tostring(val) }
        end,
        para = noop,
        panel = noop,
        endPanel = noop,
        titleBar = noop,
        columns = noop,
        empty = noop,
        row = function() return false, false end,
        endRow = noop,
        ---@param _w number
        ---@param item ItemDefinition
        ---@param subNote string|nil
        itemTwoLine = function(_w, item, subNote)
            uiLog.itemRows[#uiLog.itemRows + 1] = {
                id = item.id,
                name = item.displayName or "",
                subNote = subNote,
            }
        end,
        ---@param _id string
        ---@param total integer|nil
        ---@param visible integer|nil
        ---@return integer first, integer last
        list = function(_id, total, visible) return 1, math.min(total or 0, visible or 0) end,
        endList = noop,
        more = noop,
        navSlot = function() return false, false end,
        ---@param tabs { id: string, label: string }[]
        ---@return nil
        filters = function(tabs)
            for _, t in ipairs(tabs) do
                uiLog.filterLabels[#uiLog.filterLabels + 1] = t.label
            end
            return nil
        end,
        stepper = function(v) return v end,
        textField = noop,
        failed = noop,
        iconKind = function() return "cargo" end,
        query = function(id) return searchQueries[id] or "" end,
        search = noop,
    }
end)

local Items = env.Items
local Productions = env.Productions
local StockComponent = env.StockComponent
local ProductionComponent = env.ProductionComponent
local OrderBookComponent = env.OrderBookComponent

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local ShoppingList = require("Modules.Economy.Managers.ShoppingList")
local StationShared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local MarketTab = require("UI.HmGui.Views.Gameplay.StationTabs.Market")

local meridianState = {
    docked = { key = "1:1", hideout = false },
    currentSystemId = 1,
    simTime = 100.0,
    notify = noop,
}
HeadlessEnv.setGlobal("Meridian", meridianState)

MarketSystem:setPlayerAccess({
    ---@param key string
    ---@return StockComponent
    hangar = function(key) return PlayerFactories:hangar(key) end,
    ---@return StockComponent
    cargo = function() return PlayerCargo:get() end,
})

-- Pick real items across distinct kinds (Ore, Refined Materials, Goods/Equipment)
---@type ItemDefinition[]
local allItems = {}
for _, def in pairs(Items.byName) do
    allItems[#allItems + 1] = def
end
---@param a ItemDefinition
---@param b ItemDefinition
---@return boolean
table.sort(allItems, function(a, b) return a.id < b.id end)

---@type ItemDefinition|nil, ItemDefinition|nil, ItemDefinition|nil
local oreItem, refinedItem, otherItem = nil, nil, nil
for _, def in ipairs(allItems) do
    if not oreItem and def.group == "Ore" then oreItem = def end
    if not refinedItem and def.group == "Refined Materials" then refinedItem = def end
    if not otherItem and def.group ~= "Ore" and def.group ~= "Refined Materials" then otherItem = def end
end
local ITEM_ORE = assert(oreItem, "expected an Ore item in registry")
local ITEM_REFINED = assert(refinedItem, "expected a Refined Materials item in registry")
local ITEM_OTHER = assert(otherItem, "expected a non-ore/refined item in registry")

-- Find a production recipe whose first input is a real item
---@type ProductionDefinition|nil
local sampleRecipe = nil
for _, r in ipairs(Productions:getAll()) do
    if r.inputs and r.inputs[1] and r.inputs[1].item then
        sampleRecipe = r
        break
    end
end
local SAMPLE_RECIPE = assert(sampleRecipe, "expected at least one production recipe with inputs")
local RECIPE_INPUT_ITEM = assert(SAMPLE_RECIPE.inputs[1].item)

---@param name string
---@return HeadlessEntity
local function makeStation(name)
    local st = env.makeEntity(name)
    st:add(StockComponent())
    st:add(ProductionComponent())
    st:add(OrderBookComponent())
    return st
end

local passed, failed = 0, 0
---@param name string
---@param fn fun()
local function test(name, fn)
    ShoppingList:reset()
    PlayerWallet:reset()
    PlayerWallet:add(1000000, "test")
    PlayerCargo:reset()
    StationShared.state.market.itemId = nil
    StationShared.state.market.side = "buy"
    StationShared.state.market.qty = 1
    StationShared.state.market.price = nil
    StationShared.state.market.view = "book"
    StationShared.state.market.kinds = {}
    StationShared.state.market.collapsed = {}
    StationShared.state.market.shoppingOnly = false
    searchQueries["market"] = ""
    meridianState.docked = { key = "1:1", hideout = false }

    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("PASS  " .. name)
    else
        failed = failed + 1
        io.stderr:write("FAIL  " .. name .. ": " .. tostring(err) .. "\n")
    end
end

------------------------------------------------------------------------------
-- 1. OrderBookComponent.version counter tests
------------------------------------------------------------------------------
test("OrderBookComponent.version increments on insert, remove, removeOwner, recordTrade, and partial fills", function()
    local station = makeStation("VersionStation")
    local key = "1:1"
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    assert(book.version == 0, "initial version should be 0")

    local o1 = book:insert({ side = "buy", itemId = ITEM_ORE.id, price = 100, units = 10, owner = "station", placedAt = 0 })
    assert(book.version == 1, "insert should increment version")

    local o2 = book:insert({ side = "sell", itemId = ITEM_ORE.id, price = 150, units = 10, owner = "station", placedAt = 0 })
    assert(book.version == 2, "second insert should increment version")

    -- Removing an order that exists increments version
    assert(book:remove(o2) == true)
    assert(book.version == 3, "remove of existing order should increment version")

    -- Removing an order that is not in the book does not increment version
    assert(book:remove(o2) == false)
    assert(book.version == 3, "remove of missing order must not increment version")

    -- removeOwner with no matching orders does not increment version
    local noneRemoved = book:removeOwner("npc")
    assert(#noneRemoved == 0)
    assert(book.version == 3, "removeOwner removing 0 orders must not increment version")

    -- removeOwner with matching orders increments version
    local removed = book:removeOwner("station")
    assert(#removed == 1 and removed[1] == o1)
    assert(book.version == 4, "removeOwner removing orders should increment version")

    -- recordTrade increments version
    book:recordTrade(ITEM_ORE.id, 120, 5, 50)
    assert(book.version == 5, "recordTrade should increment version")

    -- Partial fill via MarketSystem:submit increments version via recordTrade
    local stock = assert(station:get(StockComponent)) --[[@as StockComponent]]
    stock:add(ITEM_ORE.id, 100)
    local restingSell = book:insert({ side = "sell", itemId = ITEM_ORE.id, price = 120, units = 10, owner = "station", placedAt = 0 })
    local verBeforePartial = book.version
    local partialRes = MarketSystem:submit(station, key, "buy", ITEM_ORE.id, 4, nil, "player", false)
    assert(partialRes.filled == 4, "expected 4 units filled")
    assert(restingSell.units == 6, "resting order should have 6 units left")
    assert(book.version > verBeforePartial, "partial fill via MarketSystem:submit must increment version")

    -- Full fill via MarketSystem:submit increments version (recordTrade + remove)
    local verBeforeFull = book.version
    local fullRes = MarketSystem:submit(station, key, "buy", ITEM_ORE.id, 6, nil, "player", false)
    assert(fullRes.filled == 6, "expected remaining 6 units filled")
    assert(book.version > verBeforeFull, "full fill via MarketSystem:submit must increment version")
end)

------------------------------------------------------------------------------
-- 2. StockComponent.version and ShoppingList.version counter tests
------------------------------------------------------------------------------
test("StockComponent.version and ShoppingList.version increment on mutations", function()
    local stock = StockComponent(10000)
    assert(stock.version == 0)
    assert(stock:add(ITEM_ORE.id, 5) == 5)
    assert(stock.version == 1)
    assert(stock:add(ITEM_ORE.id, 0) == 0)
    assert(stock.version == 1, "no-op add(0) must not increment version")
    assert(stock:remove(ITEM_ORE.id, 2) == 2)
    assert(stock.version == 2)
    assert(stock:restore(ITEM_ORE.id, 2) == 2)
    assert(stock.version == 3)
    stock:set(ITEM_ORE.id, 10)
    assert(stock.version == 4)
    stock:add(ITEM_REFINED.id, 3)
    assert(stock.version == 5)
    local listed = stock:list()
    assert(#listed == 2, "list should return 2 items")
    assert(listed[1].item.id < listed[2].item.id, "list must be sorted by item.id ascending")
    stock:clear()
    assert(stock.version == 6)
    stock:clear()
    assert(stock.version == 6, "clear on empty stock must not increment version")

    ShoppingList:reset()
    local sl0 = ShoppingList.version
    ShoppingList:addRecipe(SAMPLE_RECIPE.id, 1)
    assert(ShoppingList.version == sl0 + 1)
    ShoppingList:addRecipe(SAMPLE_RECIPE.id, 2)
    assert(ShoppingList.version == sl0 + 2)
    ShoppingList:setQty(SAMPLE_RECIPE.id, 5)
    assert(ShoppingList.version == sl0 + 3)
    ShoppingList:removeRecipe(SAMPLE_RECIPE.id)
    assert(ShoppingList.version == sl0 + 4)
    ShoppingList:clear()
    assert(ShoppingList.version == sl0 + 5)
end)

------------------------------------------------------------------------------
-- 3. Steady-state frames reuse caches with zero sorts/items/depth/requirements
------------------------------------------------------------------------------
test("steady-state MarketTab frames reuse caches with zero items/depth/sort/requirements calls", function()
    local station = makeStation("SteadyStation")
    local key = "1:1"
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]

    for _, def in ipairs({ ITEM_ORE, ITEM_REFINED, ITEM_OTHER }) do
        book:insert({ side = "sell", itemId = def.id, price = 200, units = 10, owner = "station", placedAt = 0 })
        book:insert({ side = "sell", itemId = def.id, price = 150, units = 5, owner = "station", placedAt = 0 })
        book:insert({ side = "buy", itemId = def.id, price = 90, units = 8, owner = "station", placedAt = 0 })
        book:insert({ side = "buy", itemId = def.id, price = 110, units = 4, owner = "station", placedAt = 0 })
    end
    MarketSystem:placeOrder(station, key, "buy", ITEM_ORE.id, 2, 50)

    -- Cold frame populates caches
    MarketTab(station, 1600, 900)

    -- Instrument hot functions on steady-state frames
    local counts = {
        items = 0,
        depth = 0,
        listing = 0,
        quote = 0,
        playerOrders = 0,
        requirements = 0,
        sort = 0,
    }
    local origItems = OrderBookComponent.items
    local origDepth = OrderBookComponent.depth
    local origListing = MarketSystem.listing
    local origQuote = MarketSystem.quote
    local origPlayerOrders = MarketSystem.playerOrders
    local origReqs = ShoppingList.requirements
    local origSort = table.sort

    OrderBookComponent.items = function(self)
        counts.items = counts.items + 1
        return origItems(self)
    end
    ---@param id integer
    OrderBookComponent.depth = function(self, id)
        counts.depth = counts.depth + 1
        return origDepth(self, id)
    end
    ---@param st Entity
    MarketSystem.listing = function(self, st)
        counts.listing = counts.listing + 1
        return origListing(self, st)
    end
    ---@param st Entity
    ---@param id integer
    MarketSystem.quote = function(self, st, id)
        counts.quote = counts.quote + 1
        return origQuote(self, st, id)
    end
    ---@param st Entity
    MarketSystem.playerOrders = function(self, st)
        counts.playerOrders = counts.playerOrders + 1
        return origPlayerOrders(self, st)
    end
    ---@param k string|nil
    ShoppingList.requirements = function(self, k)
        counts.requirements = counts.requirements + 1
        return origReqs(self, k)
    end
    rawset(table, "sort", function(t, cmp)
        counts.sort = counts.sort + 1
        return origSort(t, cmp)
    end)

    local ok, err = pcall(function()
        for _ = 1, 10 do
            MarketTab(station, 1600, 900)
        end
    end)

    OrderBookComponent.items = origItems
    OrderBookComponent.depth = origDepth
    MarketSystem.listing = origListing
    MarketSystem.quote = origQuote
    MarketSystem.playerOrders = origPlayerOrders
    ShoppingList.requirements = origReqs
    rawset(table, "sort", origSort)

    assert(ok, err)
    assert(counts.items == 0, "expected 0 book:items() calls on steady frames, got " .. counts.items)
    assert(counts.depth == 0, "expected 0 book:depth() calls on steady frames, got " .. counts.depth)
    assert(counts.listing == 0, "expected 0 MarketSystem:listing() calls, got " .. counts.listing)
    assert(counts.quote == 0, "expected 0 MarketSystem:quote() calls, got " .. counts.quote)
    assert(counts.playerOrders == 0, "expected 0 MarketSystem:playerOrders() calls on steady frames, got " .. counts.playerOrders)
    assert(counts.requirements == 0, "expected 0 ShoppingList:requirements() calls when empty, got " .. counts.requirements)
    assert(counts.sort == 0, "expected 0 table.sort() calls on steady frames, got " .. counts.sort)
end)

------------------------------------------------------------------------------
-- 4. Cache invalidation on book mutation, filters, collapse, shopping list, station switch
------------------------------------------------------------------------------
test("cache layers immediately invalidate on book mutation, search, kinds, collapse, shopping list, and station switch", function()
    local stationA = makeStation("StationA")
    local keyA = "1:1"
    local bookA = assert(stationA:get(OrderBookComponent)) --[[@as OrderBookComponent]]

    bookA:insert({ side = "sell", itemId = ITEM_ORE.id, price = 200, units = 10, owner = "station", placedAt = 0 })
    bookA:insert({ side = "sell", itemId = ITEM_REFINED.id, price = 300, units = 10, owner = "station", placedAt = 0 })
    bookA:insert({ side = "sell", itemId = RECIPE_INPUT_ITEM.id, price = 250, units = 10, owner = "station", placedAt = 0 })

    -- Initial render: all items present
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    local initialCount = #uiLog.itemRows
    assert(initialCount >= 2, "expected at least 2 rendered items")

    -- Order book mutation (better ask price) updates displayed quote immediately
    bookA:insert({ side = "sell", itemId = ITEM_ORE.id, price = 175, units = 5, owner = "station", placedAt = 1 })
    StationShared.state.market.itemId = ITEM_ORE.id
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    local buyAtTile = nil
    for _, t in ipairs(uiLog.tiles) do
        if t.label == "Buy at" then buyAtTile = t.value end
    end
    assert(buyAtTile == "175 cr", "expected updated best ask 175 cr after insert, got " .. tostring(buyAtTile))

    -- Player order placement updates "Your orders N" tab label immediately
    local orderRes = MarketSystem:placeOrder(stationA, keyA, "buy", ITEM_ORE.id, 2, 50)
    assert(orderRes.resting ~= nil)
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    local foundYourOrders = false
    for _, lbl in ipairs(uiLog.filterLabels) do
        if lbl == "Your orders  1" then foundYourOrders = true end
    end
    assert(foundYourOrders, "expected 'Your orders  1' after placing player order")

    -- Search query invalidates filtered/sorted list immediately
    searchQueries["market"] = (ITEM_ORE.displayName or ""):lower()
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    assert(#uiLog.itemRows >= 1, "search should match ITEM_ORE")
    for _, r in ipairs(uiLog.itemRows) do
        assert(r.name:lower():find(searchQueries["market"], 1, true) ~= nil, "non-matching row shown under search")
    end
    searchQueries["market"] = ""

    -- Kind filter invalidates shown list immediately
    StationShared.state.market.kinds = { ore = true }
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    for _, r in ipairs(uiLog.itemRows) do
        assert(r.id ~= ITEM_ORE.id, "ore item should be hidden when kinds.ore is switched off")
    end
    StationShared.state.market.kinds = {}

    -- Collapsing a section hides its rows immediately without breaking header
    StationShared.state.market.collapsed = { ["Ore"] = true }
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    for _, r in ipairs(uiLog.itemRows) do
        assert(r.id ~= ITEM_ORE.id, "collapsed Ore section should hide ore rows")
    end
    StationShared.state.market.collapsed = {}

    -- ShoppingList mutation + StockComponent mutation invalidate build-list badge immediately
    ShoppingList:addRecipe(SAMPLE_RECIPE.id, 1)
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    local needNoteBefore = nil
    for _, r in ipairs(uiLog.itemRows) do
        if r.id == RECIPE_INPUT_ITEM.id then needNoteBefore = r.subNote end
    end
    assert(needNoteBefore and needNoteBefore:find("NEED", 1, true) ~= nil,
        "expected BUILD LIST NEED badge after adding recipe, got " .. tostring(needNoteBefore))

    -- Satisfy requirement in player hangar -> StockComponent.version increments -> badge flips to READY
    local hangar = PlayerFactories:hangar(keyA)
    hangar:add(RECIPE_INPUT_ITEM.id, 10000)
    resetUiLog()
    MarketTab(stationA, 1600, 1200)
    local needNoteAfter = nil
    for _, r in ipairs(uiLog.itemRows) do
        if r.id == RECIPE_INPUT_ITEM.id then needNoteAfter = r.subNote end
    end
    assert(needNoteAfter and needNoteAfter:find("READY", 1, true) ~= nil,
        "expected BUILD LIST READY badge after adding stock, got " .. tostring(needNoteAfter))

    -- Switching to another station resets/replaces cached listing and playerOrders
    local stationB = makeStation("StationB")
    local bookB = assert(stationB:get(OrderBookComponent)) --[[@as OrderBookComponent]]
    bookB:insert({ side = "sell", itemId = ITEM_OTHER.id, price = 999, units = 3, owner = "station", placedAt = 0 })
    meridianState.docked = { key = "1:2", hideout = false }
    resetUiLog()
    MarketTab(stationB, 1600, 1200)
    assert(#uiLog.itemRows == 1 and uiLog.itemRows[1].id == ITEM_OTHER.id,
        "switching station must replace cached listing with new station's items")
    local foundZeroOrders = false
    for _, lbl in ipairs(uiLog.filterLabels) do
        if lbl == "Your orders  0" then foundZeroOrders = true end
    end
    assert(foundZeroOrders, "switching station must refresh playerOrders cache to 0")
end)

------------------------------------------------------------------------------
-- 5. Trade pane renders sellers ascending and buyers descending directly from book:orders
------------------------------------------------------------------------------
test("trade pane displays sellers lowest-first and buyers highest-first without mutating book:orders", function()
    local station = makeStation("OrderSortStation")
    local book = assert(station:get(OrderBookComponent)) --[[@as OrderBookComponent]]

    -- Insert out of order
    local sellPrices = { 300, 120, 250, 120, 180 }
    local buyPrices = { 50, 110, 80, 110, 95 }
    for i, p in ipairs(sellPrices) do
        book:insert({ side = "sell", itemId = ITEM_ORE.id, price = p, units = i * 10, owner = "station", placedAt = i })
    end
    for i, p in ipairs(buyPrices) do
        book:insert({ side = "buy", itemId = ITEM_ORE.id, price = p, units = i * 5, owner = "station", placedAt = i })
    end

    local origSellOrders = book:orders("sell", ITEM_ORE.id)
    local origBuyOrders = book:orders("buy", ITEM_ORE.id)
    local sellCountBefore = #origSellOrders
    local buyCountBefore = #origBuyOrders

    StationShared.state.market.itemId = ITEM_ORE.id
    StationShared.state.market.view = "book"
    resetUiLog()
    MarketTab(station, 1600, 1200)

    -- Extract the rendered SELLERS and BUYERS price columns from uiLog.cells
    -- Each side emits: header(3 cells: SELLERS/BUYERS, UNITS, cr) then per row(3 cells: owner, units, price)
    ---@type integer[]
    local renderedSells = {}
    ---@type integer[]
    local renderedBuys = {}
    ---@type string|nil
    local mode = nil
    local i = 1
    while i <= #uiLog.cells do
        local c = uiLog.cells[i]
        if c == "SELLERS" then
            mode = "sell"
            i = i + 3
        elseif c == "BUYERS" then
            mode = "buy"
            i = i + 3
        elseif mode == "sell" and c == "this station" then
            renderedSells[#renderedSells + 1] = tonumber(uiLog.cells[i + 2]) --[[@as integer]]
            i = i + 3
        elseif mode == "buy" and c == "this station" then
            renderedBuys[#renderedBuys + 1] = tonumber(uiLog.cells[i + 2]) --[[@as integer]]
            i = i + 3
        else
            i = i + 1
        end
    end

    assert(#renderedSells == 5, "expected 5 rendered sell rows, got " .. #renderedSells)
    assert(#renderedBuys == 5, "expected 5 rendered buy rows, got " .. #renderedBuys)
    local expectedSells = { 120, 120, 180, 250, 300 }
    local expectedBuys = { 110, 110, 95, 80, 50 }
    for idx = 1, 5 do
        assert(renderedSells[idx] == expectedSells[idx],
            string.format("sell row %d: expected %d, got %s", idx, expectedSells[idx], tostring(renderedSells[idx])))
        assert(renderedBuys[idx] == expectedBuys[idx],
            string.format("buy row %d: expected %d, got %s", idx, expectedBuys[idx], tostring(renderedBuys[idx])))
    end

    -- Verify book:orders arrays were not mutated
    assert(#book:orders("sell", ITEM_ORE.id) == sellCountBefore)
    assert(#book:orders("buy", ITEM_ORE.id) == buyCountBefore)
    assert(book:orders("sell", ITEM_ORE.id) == origSellOrders)
    assert(book:orders("buy", ITEM_ORE.id) == origBuyOrders)
end)

print(string.format("\ntest-market-tab-cache: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
