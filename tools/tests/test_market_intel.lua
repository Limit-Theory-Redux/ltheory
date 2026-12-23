--[[----------------------------------------------------------------------------
  test_market_intel.lua: Equivalence tests, Nearby cache invalidation tests,
  and before-and-after benchmark for MarketIntel and StationTabs/Nearby.

  Usage (from the repository root):
      luajit tools/tests/test_market_intel.lua           -- run all unit tests
      luajit tools/tests/test_market_intel.lua --bench   -- run tests + benchmark
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test_market_intel%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Minimal engine globals required by Items / MarketIntel / Nearby
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

HeadlessEnv.setGlobal("Config", {
    game = {
        market = { remoteJumps = 4 },
        marketEvents = { newsRange = 4 },
    },
})

local defs = require("Shared.Definitions")
local Items = defs.Items
local MarketIntel = require("Modules.Economy.Managers.MarketIntel")

---@param actual number|string|boolean|nil
---@param expected number|string|boolean|nil
---@param msg? string
local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assertion failed", tostring(expected), tostring(actual)), 2)
    end
end

---@param actual number
---@param expected number
---@param eps? number
---@param msg? string
local function assertNear(actual, expected, eps, msg)
    if math.abs(actual - expected) > (eps or 1e-9) then
        error(string.format("%s: expected %.12g, got %.12g", msg or "assertion failed", expected, actual), 2)
    end
end

--- Collect all defined item IDs from res/data/items.toml
---@return integer[]
local function loadAllItemIds()
    ---@type integer[]
    local ids = {}
    for id = 1, 10000 do
        if Items:getDefinition(id) then
            ids[#ids + 1] = id
        end
    end
    return ids
end

local ALL_ITEM_IDS = loadAllItemIds()
assert(#ALL_ITEM_IDS >= 250, "expected at least 250 items in res/data/items.toml, got " .. #ALL_ITEM_IDS)

--- Build a connected galaxy of `numSystems` systems.
---@param numSystems integer
---@return Galaxy
local function buildGalaxy(numSystems)
    ---@type { id: integer, name: string, links: integer[] }[]
    local systems = {}
    ---@type { a: integer, b: integer }[]
    local links = {}
    for i = 1, numSystems do
        systems[i] = { id = i, name = "System " .. i, links = {} }
    end
    ---@param a integer
    ---@param b integer
    local function addLink(a, b)
        local id = #links + 1
        links[id] = { a = a, b = b }
        systems[a].links[#systems[a].links + 1] = id
        systems[b].links[#systems[b].links + 1] = id
    end
    for i = 1, numSystems - 1 do
        addLink(i, i + 1)
    end
    -- Cross-links so BFS visits multiple depths realistically
    if numSystems >= 5 then addLink(1, 5) end
    if numSystems >= 7 then addLink(2, 7) end
    if numSystems >= 10 then addLink(4, 10) end
    if numSystems >= 12 then addLink(6, 12) end
    if numSystems >= 14 then addLink(8, numSystems) end
    local raw = { systems = systems, links = links }
    return raw --[[@as Galaxy]]
end

--- Minimal mock OrderBookComponent for MarketIntel:record.
---@param quoteMap table<integer, { ask?: number, bid?: number, last?: number }>
---@return OrderBookComponent
local function makeBook(quoteMap)
    ---@type integer[]
    local itemIds = {}
    for id in pairs(quoteMap) do itemIds[#itemIds + 1] = id end
    table.sort(itemIds)
    local raw = {
        items = function() return itemIds end,
        bid = function(_, id) return quoteMap[id] and quoteMap[id].bid end,
        ask = function(_, id) return quoteMap[id] and quoteMap[id].ask end,
        last = function(_, id) return quoteMap[id] and quoteMap[id].last end,
    }
    return raw --[[@as OrderBookComponent]]
end

---@class (exact) TestSpreadEntry
---@field item ItemDefinition
---@field buyAt { key: string }
---@field sellAt { key: string }
---@field buyPrice number
---@field sellPrice number
---@field margin number
---@field roi number
---@field units integer
---@field tripProfit number
---@field jumps integer
---@field age number

---@class (exact) TestSpreadOpts
---@field maxBudget? number
---@field cargoCapacity? number
---@field affordableOnly? boolean
---@field sortBy? string
---@field uniqueItems? boolean

--- Reference brute-force O(S^2 * I) implementation matching the original MarketIntel:bestSpreads.
---@param intel MarketIntel
---@param galaxy Galaxy
---@param fromId integer
---@param now number
---@param limit? integer
---@param opts? TestSpreadOpts
---@return TestSpreadEntry[]
local function bruteForceBestSpreads(intel, galaxy, fromId, now, limit, opts)
    opts = opts or {}
    local nearby = intel:nearby(galaxy, fromId, now)
    local maxBudget = opts.maxBudget
    local cargoCap = opts.cargoCapacity
    local affordableOnly = opts.affordableOnly == true
    local sortBy = opts.sortBy or "margin"
    local uniqueItems = opts.uniqueItems ~= false

    ---@type TestSpreadEntry[]
    local best = {}
    ---@type table<integer, TestSpreadEntry>
    local bestByItem = {}

    for _, from in ipairs(nearby) do
        for itemId, quote in pairs(from.quotes) do
            if quote.ask and quote.ask > 0 then
                if not (affordableOnly and maxBudget and quote.ask > maxBudget) then
                    for _, to in ipairs(nearby) do
                        local other = to.quotes[itemId]
                        if to.key ~= from.key and other and other.bid and other.bid > quote.ask then
                            local def = Items:getDefinition(itemId)
                            if def then
                                local margin = other.bid - quote.ask
                                local roi = margin / quote.ask
                                ---@type integer
                                local units = 1
                                if maxBudget and maxBudget > 0 then
                                    units = math.max(1, math.floor(maxBudget / quote.ask))
                                end
                                local mass = def.mass or 1
                                if cargoCap and cargoCap > 0 and mass > 0 then
                                    local maxByHold = math.max(1, math.floor(cargoCap / mass))
                                    if maxByHold < units then units = maxByHold end
                                end
                                local tripProfit = units * margin
                                ---@type TestSpreadEntry
                                local entry = {
                                    item = def,
                                    buyAt = from, buyPrice = quote.ask,
                                    sellAt = to, sellPrice = other.bid,
                                    margin = margin,
                                    roi = roi,
                                    units = units,
                                    tripProfit = tripProfit,
                                    jumps = math.max(from.jumps or 0, to.jumps or 0),
                                    age = math.max(from.age or 0, to.age or 0),
                                }
                                if uniqueItems then
                                    local prev = bestByItem[itemId]
                                    local better = not prev
                                    if prev then
                                        if sortBy == "trip" then
                                            better = tripProfit > prev.tripProfit
                                        elseif sortBy == "roi" then
                                            better = roi > prev.roi
                                        else
                                            better = margin > prev.margin
                                        end
                                    end
                                    if better then bestByItem[itemId] = entry end
                                else
                                    best[#best + 1] = entry
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if uniqueItems then
        for _, entry in pairs(bestByItem) do
            best[#best + 1] = entry
        end
    end

    table.sort(best, function(a, b)
        if sortBy == "trip" then
            if a.tripProfit ~= b.tripProfit then return a.tripProfit > b.tripProfit end
            return a.roi > b.roi
        elseif sortBy == "roi" then
            if a.roi ~= b.roi then return a.roi > b.roi end
            return a.tripProfit > b.tripProfit
        end
        return a.margin > b.margin
    end)
    while #best > (limit or 6) do table.remove(best) end
    return best
end

--- Compare two spread lists for exact per-item equivalence and sort-key order.
---@param actual TestSpreadEntry[]
---@param expected TestSpreadEntry[]
---@param sortBy string
---@param ctx string
local function assertSpreadsEquivalent(actual, expected, sortBy, ctx)
    assertEq(#actual, #expected, ctx .. " count")
    -- Verify sort order keys match at every position
    for i = 1, #expected do
        local a, e = actual[i], expected[i]
        if sortBy == "trip" then
            assertNear(a.tripProfit, e.tripProfit, 1e-9, ctx .. " tripProfit[" .. i .. "]")
            assertNear(a.roi, e.roi, 1e-9, ctx .. " roi[" .. i .. "]")
        elseif sortBy == "roi" then
            assertNear(a.roi, e.roi, 1e-9, ctx .. " roi[" .. i .. "]")
            assertNear(a.tripProfit, e.tripProfit, 1e-9, ctx .. " tripProfit[" .. i .. "]")
        else
            assertNear(a.margin, e.margin, 1e-9, ctx .. " margin[" .. i .. "]")
        end
    end
    -- When limit is large enough to include all items, verify exact item -> route match
    ---@type table<integer, TestSpreadEntry>
    local byId = {}
    for _, e in ipairs(expected) do byId[e.item.id] = e end
    for _, a in ipairs(actual) do
        local e = byId[a.item.id]
        if e then
            assertEq(a.buyAt.key, e.buyAt.key, ctx .. " item " .. a.item.id .. " buyAt.key")
            assertEq(a.sellAt.key, e.sellAt.key, ctx .. " item " .. a.item.id .. " sellAt.key")
            assertNear(a.buyPrice, e.buyPrice, 1e-9, ctx .. " item " .. a.item.id .. " buyPrice")
            assertNear(a.sellPrice, e.sellPrice, 1e-9, ctx .. " item " .. a.item.id .. " sellPrice")
            assertNear(a.margin, e.margin, 1e-9, ctx .. " item " .. a.item.id .. " margin")
            assertNear(a.roi, e.roi, 1e-9, ctx .. " item " .. a.item.id .. " roi")
            assertEq(a.units, e.units, ctx .. " item " .. a.item.id .. " units")
            assertNear(a.tripProfit, e.tripProfit, 1e-9, ctx .. " item " .. a.item.id .. " tripProfit")
            assertEq(a.jumps, e.jumps, ctx .. " item " .. a.item.id .. " jumps")
            assertNear(a.age, e.age, 1e-9, ctx .. " item " .. a.item.id .. " age")
        end
    end
end

--------------------------------------------------------------------------------
-- 1. Equivalence tests (edge cases + randomized stress)
--------------------------------------------------------------------------------
local function testEquivalenceEdgeCases()
    local galaxy = buildGalaxy(4)
    local itemA, itemB, itemC, itemD = ALL_ITEM_IDS[1], ALL_ITEM_IDS[2], ALL_ITEM_IDS[3], ALL_ITEM_IDS[4]

    -- Edge case 1: Same station holds both lowest ask AND highest bid (minAsk1 == maxBid1)
    -- Plus tie-breaking where (minAsk2, maxBid1) and (minAsk1, maxBid2) have identical margin:
    -- S1 (idx 1): ask=100, bid=150
    -- S2 (idx 2): ask=90,  bid=160
    -- margin(S1->S2)=60, margin(S2->S1)=60; S1 is earlier so S1->S2 must win in margin mode.
    -- In roi mode, S2->S1 has 60/90 > 60/100 so S2->S1 must win.
    MarketIntel:reset()
    MarketIntel:setRange(4)
    MarketIntel:record("st_1", 1, "Alpha", makeBook({
        [itemA] = { ask = 100, bid = 150 },
        [itemB] = { ask = 50, bid = 200 },  -- single-station only (no other station quotes itemB)
        [itemC] = { ask = 80, bid = 120 },  -- tie on ask with st_2
        [itemD] = { ask = 200, bid = 210 }, -- affordableOnly boundary test
    }), 100)
    MarketIntel:record("st_2", 1, "Beta", makeBook({
        [itemA] = { ask = 90, bid = 160 },
        [itemC] = { ask = 80, bid = 120 },
        [itemD] = { ask = 500, bid = 700 },
    }), 120)
    MarketIntel:record("st_3", 2, "Gamma", makeBook({
        [itemC] = { ask = 80, bid = 120 },
        [itemD] = { ask = 190, bid = 350 },
    }), 150)

    local now = 300
    for _, sortBy in ipairs({ "trip", "roi", "margin" }) do
        for _, opts in ipairs({
            { sortBy = sortBy, uniqueItems = true },
            { sortBy = sortBy, uniqueItems = true, maxBudget = 250, cargoCapacity = 100, affordableOnly = true },
            { sortBy = sortBy, uniqueItems = true, maxBudget = 10000, cargoCapacity = 50, affordableOnly = false },
            { sortBy = sortBy, uniqueItems = true, maxBudget = 0, cargoCapacity = 100, affordableOnly = true },
        }) do
            local expected = bruteForceBestSpreads(MarketIntel, galaxy, 1, now, 100, opts)
            local actual = MarketIntel:bestSpreads(galaxy, 1, now, 100, opts)
            assertSpreadsEquivalent(actual, expected, sortBy, "edge-" .. sortBy)
        end
    end

    -- Edge case 2: uniqueItems = false must preserve all-pairs behavior
    local allExpected = bruteForceBestSpreads(MarketIntel, galaxy, 1, now, 100, {
        sortBy = "margin", uniqueItems = false,
    })
    local allActual = MarketIntel:bestSpreads(galaxy, 1, now, 100, {
        sortBy = "margin", uniqueItems = false,
    })
    assertEq(#allActual, #allExpected, "uniqueItems=false count")
    assert(#allActual > 3, "uniqueItems=false should return multiple routes per item")

    -- Edge case 3: opts.nearby avoids calling MarketIntel:nearby
    local nearbyRows = MarketIntel:nearby(galaxy, 1, now)
    local origNearby = MarketIntel.nearby
    local nearbyCalls = 0
    rawset(MarketIntel, "nearby", function(...)
        nearbyCalls = nearbyCalls + 1
        return origNearby(...)
    end)
    local viaPrecomputed = MarketIntel:bestSpreads(galaxy, 1, now, 100, {
        nearby = nearbyRows, sortBy = "trip", maxBudget = 5000, cargoCapacity = 200,
    })
    rawset(MarketIntel, "nearby", origNearby)
    assertEq(nearbyCalls, 0, "opts.nearby should bypass MarketIntel:nearby")
    local viaDirect = MarketIntel:bestSpreads(galaxy, 1, now, 100, {
        sortBy = "trip", maxBudget = 5000, cargoCapacity = 200,
    })
    assertSpreadsEquivalent(viaPrecomputed, viaDirect, "trip", "opts.nearby equivalence")
end

local function testEquivalenceRandomized()
    local galaxy = buildGalaxy(8)
    ---@type integer[]
    local sampleItems = {}
    for i = 1, 40 do sampleItems[i] = ALL_ITEM_IDS[i] end

    for seed = 1, 15 do
        math.randomseed(seed * 1009)
        MarketIntel:reset()
        MarketIntel:setRange(3)
        for s = 1, 12 do
            local sysId = ((s - 1) % 8) + 1
            ---@type table<integer, { ask?: number, bid?: number }>
            local quotes = {}
            for _, itemId in ipairs(sampleItems) do
                if math.random() < 0.75 then
                    -- Intentionally use small discrete price buckets to trigger frequent ties
                    local base = math.random(5, 40) * 10
                    local ask = math.random() < 0.9 and base or nil
                    local bid = math.random() < 0.9 and (base + math.random(-4, 6) * 10) or nil
                    if bid and bid <= 0 then bid = nil end
                    quotes[itemId] = { ask = ask, bid = bid }
                end
            end
            MarketIntel:record(string.format("s_%02d", s), sysId, "Station " .. s, makeBook(quotes), 100 + s * 7)
        end

        local now = 500
        local budgets = { nil, 150, 1200, 50000 }
        local holds = { nil, 25, 200 }
        for _, sortBy in ipairs({ "trip", "roi", "margin" }) do
            local maxBudget = budgets[(seed % #budgets) + 1]
            local cargoCap = holds[(seed % #holds) + 1]
            local affordableOnly = (seed % 2 == 0)
            local opts = {
                sortBy = sortBy,
                maxBudget = maxBudget,
                cargoCapacity = cargoCap,
                affordableOnly = affordableOnly,
                uniqueItems = true,
            }
            local expected = bruteForceBestSpreads(MarketIntel, galaxy, 1, now, 100, opts)
            local actual = MarketIntel:bestSpreads(galaxy, 1, now, 100, opts)
            assertSpreadsEquivalent(actual, expected, sortBy, "rand-seed-" .. seed .. "-" .. sortBy)
        end
    end
end

--------------------------------------------------------------------------------
-- 2. Nearby.lua cache invalidation & live age tests
--------------------------------------------------------------------------------
local function testNearbyCachingAndInvalidation()
    -- Stub UI globals and dependencies needed by StationTabs/Nearby.lua
    HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
    HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
    HeadlessEnv.setGlobal("FocusType", { Scroll = 1 })
    HeadlessEnv.setGlobal("MouseControl", { ScrollY = 1 })
    HeadlessEnv.setGlobal("Color", function(r, g, b, a) return { r, g, b, a } end)
    local mockCache = { Font = function() return {} end }
    HeadlessEnv.setGlobal("Cache", mockCache)
    package.loaded["Render.Cache"] = mockCache
    HeadlessEnv.setGlobal("Input", { mouse = function() return { value = function() return 0 end } end })
    HeadlessEnv.setGlobal("Gui", setmetatable({}, {
        __index = function(_, k)
            if k == "isMouseOver" then return function() return false end end
            if k == "containerPos" then return function() return { x = 0, y = 0 } end end
            if k == "containerSize" then return function() return { x = 100, y = 100 } end end
            if k == "containerScale" then return function() return 1 end end
            return function() end
        end,
    }))

    ---@type string[]
    local renderedAges = {}
    ---@type string[]
    local renderedGoods = {}
    ---@type string|nil
    local nextPickedMode = nil
    local mockState = {
        galaxy = buildGalaxy(6),
        currentSystemId = 1,
        simTime = 1000,
        wallet = 5000,
        cargoCap = 200,
    }

    local mockStationFrame = {
        type = { caption = 12, label = 12, mono = 12, body = 13, title = 14, value = 15, display = 18 },
        MIN_EFFECTIVE_PX = 11,
        C = { TEXT = 1, SUB = 2, DIM = 3, VALUE = 4, ACCENT = 5, GAIN = 6, WARN = 7 },
        F = { BODY = 1, BODY_SEMI = 2, MONO = 3, MONO_MED = 4 },
        CARD = 48,
        px = function(x) return x end,
        txt = function() end,
        truncate = function(s) return tostring(s or "") end,
        truncateAffix = function(prefix, s, suffix) return tostring(prefix or "") .. tostring(s or "") .. tostring(suffix or "") end,
        cell = function(w, text)
            if w == 68 then renderedGoods[#renderedGoods + 1] = text end
            if w == 116 then renderedAges[#renderedAges + 1] = text end
        end,
        query = function() return "" end,
        matches = function() return true end,
        sorter = function() return { key = "dist", asc = true } end,
        ---@param rows table<string, number|string|boolean>[]
        ---@param sort { key: string, asc: boolean }
        ---@param by table<string, fun(row: table<string, number|string|boolean>): number|string>
        ---@param tie? fun(row: table<string, number|string|boolean>): number|string
        ---@return table<string, number|string|boolean>[]
        sortRows = function(rows, sort, by, tie)
            local get = by[sort.key]
            if not get then return rows end
            ---@param a table<string, number|string|boolean>
            ---@param b table<string, number|string|boolean>
            ---@return boolean
            table.sort(rows, function(a, b)
                local va, vb = get(a), get(b)
                if va == vb then return tie and tie(a) < tie(b) or false end
                if sort.asc then return va < vb end
                return va > vb
            end)
            return rows
        end,
        panel = function() end,
        endPanel = function() end,
        titleBar = function() end,
        columns = function() end,
        list = function(_, count, vis) return 1, math.min(count, vis) end,
        endList = function() end,
        empty = function() end,
        row = function() end,
        endRow = function() end,
        twoLine = function() end,
        more = function() end,
        credits = function(n) return tostring(n) end,
        creditsSigned = function(n) return tostring(n) end,
        filters = function()
            local picked = nextPickedMode
            nextPickedMode = nil
            return picked
        end,
    }

    package.loaded["Render.Cache"] = mockCache
    package.loaded["UI.HmGui.Views.Gameplay.StationTabs.Shared"] = {
        PlayerWallet = { get = function() return mockState.wallet end },
        PlayerCargo = { getLoad = function() return 0, mockState.cargoCap end },
        BountyBoard = { jumpsBetween = function() return 0 end },
        MarketEvents = { events = {} },
        MarketIntel = MarketIntel,
        StationFrame = mockStationFrame,
        game = function() return mockState end,
    }
    package.loaded["Render.Cache"] = mockCache
    package.loaded["UI.HmGui.Components.Hud.ItemTooltip"] = { link = function() end }
    package.loaded["Modules.Economy.Managers.MarketNews"] = { near = function() return {} end }
    package.loaded["UI.HmGui.Components.Hud.RichText"] = { layout = function() return {} end, renderLine = function() end }
    package.loaded["UI.HmGui.Components.ScrollBar"] = {
        drag = function() return nil end,
        draw = function() end,
        dragging = function() return false end,
        hovered = function() return false end,
    }
    rawset(package.loaded, "UI.HmGui.Views.Gameplay.StationTabs.Nearby", nil)
    local nearbyTab = require("UI.HmGui.Views.Gameplay.StationTabs.Nearby")

    MarketIntel:reset()
    MarketIntel:setRange(4)
    local item1, item2 = ALL_ITEM_IDS[1], ALL_ITEM_IDS[2]
    MarketIntel:record("st_local", 1, "Local Hub", makeBook({
        [item1] = { ask = 100, bid = 95 },
        [item2] = { ask = 300, bid = 280 },
    }), 1000)
    MarketIntel:record("st_remote", 2, "Remote Outpost", makeBook({
        [item1] = { ask = 150, bid = 180 },
    }), 940) -- 60s old at simTime=1000

    local nearbyCalls, spreadCalls, passedNearbyCount = 0, 0, 0
    local origNearby = MarketIntel.nearby
    local origBestSpreads = MarketIntel.bestSpreads
    rawset(MarketIntel, "nearby", function(self, ...)
        nearbyCalls = nearbyCalls + 1
        return origNearby(self, ...)
    end)
    rawset(MarketIntel, "bestSpreads", function(self, galaxy, fromId, now, limit, opts)
        spreadCalls = spreadCalls + 1
        if opts and opts.nearby then passedNearbyCount = passedNearbyCount + 1 end
        return origBestSpreads(self, galaxy, fromId, now, limit, opts)
    end)

    local noStation = rawget({}, "none") --[[@as Entity]]
    local function drawFrame()
        renderedAges = {}
        renderedGoods = {}
        nearbyTab(noStation, 1280, 800)
    end

    -- Frame 1: initial population (1 nearby call, 1 bestSpreads call using opts.nearby)
    drawFrame()
    assertEq(nearbyCalls, 1, "frame 1 nearbyCalls")
    assertEq(spreadCalls, 1, "frame 1 spreadCalls")
    assertEq(passedNearbyCount, 1, "frame 1 passed opts.nearby")
    assertEq(renderedGoods[1], "2", "frame 1 local quoteCount")
    assertEq(renderedGoods[2], "1", "frame 1 remote quoteCount")
    assertEq(renderedAges[1], "Live", "frame 1 local age")
    assertEq(renderedAges[2], "60s ago", "frame 1 remote age at t=1000")

    -- Frame 2 & 3: simTime advances, no state changes -> 0 recomputations, but age updates live!
    mockState.simTime = 1120 -- remote is now 180s = 3m ago
    drawFrame()
    mockState.simTime = 1240 -- remote is now 300s = 5m ago
    drawFrame()
    assertEq(nearbyCalls, 1, "cached frames should not call nearby")
    assertEq(spreadCalls, 1, "cached frames should not call bestSpreads")
    assertEq(renderedAges[2], "5m ago", "remote display age should update live without cache rebuild")

    -- Wallet change: invalidates spreads only, keeps nearby cached
    mockState.wallet = 2500
    drawFrame()
    assertEq(nearbyCalls, 1, "wallet change should keep nearby cached")
    assertEq(spreadCalls, 2, "wallet change should invalidate spreads")

    -- Cargo capacity change: invalidates spreads only
    mockState.cargoCap = 500
    drawFrame()
    assertEq(nearbyCalls, 1, "cargoCap change should keep nearby cached")
    assertEq(spreadCalls, 3, "cargoCap change should invalidate spreads")

    -- Spread mode change: StationFrame.filters picks "roi" on this frame, next frame invalidates spreads
    nextPickedMode = "roi"
    drawFrame()
    assertEq(spreadCalls, 3, "mode pick happens during draw")
    drawFrame()
    assertEq(nearbyCalls, 1, "mode change should keep nearby cached")
    assertEq(spreadCalls, 4, "mode change should invalidate spreads on next frame")

    -- MarketIntel:record invalidates both
    MarketIntel:record("st_remote", 2, "Remote Outpost", makeBook({
        [item1] = { ask = 140, bid = 190 },
    }), 1240)
    drawFrame()
    assertEq(nearbyCalls, 2, "record should invalidate nearby")
    assertEq(spreadCalls, 5, "record should invalidate spreads")

    -- MarketIntel:setRange invalidates both
    MarketIntel:setRange(2)
    drawFrame()
    assertEq(nearbyCalls, 3, "setRange should invalidate nearby")
    assertEq(spreadCalls, 6, "setRange should invalidate spreads")

    -- MarketIntel:markDirty (e.g., SaveGame.restoreManagers) invalidates both
    MarketIntel:markDirty()
    drawFrame()
    assertEq(nearbyCalls, 4, "markDirty should invalidate nearby")
    assertEq(spreadCalls, 7, "markDirty should invalidate spreads")

    -- MarketIntel:reset invalidates both
    MarketIntel:reset()
    drawFrame()
    assertEq(nearbyCalls, 5, "reset should invalidate nearby")
    assertEq(spreadCalls, 8, "reset should invalidate spreads")

    -- System change invalidates both
    mockState.currentSystemId = 2
    drawFrame()
    assertEq(nearbyCalls, 6, "systemId change should invalidate nearby")
    assertEq(spreadCalls, 9, "systemId change should invalidate spreads")

    rawset(MarketIntel, "nearby", origNearby)
    rawset(MarketIntel, "bestSpreads", origBestSpreads)
end

--------------------------------------------------------------------------------
-- 3. Benchmark (16 systems, all items from res/data/items.toml)
--------------------------------------------------------------------------------
local function runBenchmark()
    local numSystems = 16
    local stationsPerSystem = 3
    local galaxy = buildGalaxy(numSystems)

    MarketIntel:reset()
    MarketIntel:setRange(16) -- all 16 systems within reach
    math.randomseed(42)
    for sysId = 1, numSystems do
        for k = 1, stationsPerSystem do
            local key = string.format("sys%02d_st%d", sysId, k)
            ---@type table<integer, { ask?: number, bid?: number, last?: number }>
            local quotes = {}
            for _, itemId in ipairs(ALL_ITEM_IDS) do
                local def = Items:getDefinition(itemId)
                local base = (def and (rawget(def, "baseValue") --[[@as number?]])) or 100
                local ask = math.max(1, math.floor(base * (0.85 + math.random() * 0.35)))
                local bid = math.max(1, math.floor(base * (0.75 + math.random() * 0.45)))
                quotes[itemId] = { ask = ask, bid = bid, last = base }
            end
            MarketIntel:record(key, sysId, string.format("Station %d-%d", sysId, k), makeBook(quotes), 1000 - sysId * 10)
        end
    end

    local now = 1200
    local spreadOpts = {
        maxBudget = 25000,
        cargoCapacity = 400,
        affordableOnly = true,
        sortBy = "trip",
        uniqueItems = true,
    }

    ---@param label string
    ---@param iters integer
    ---@param fn fun()
    ---@return number, number
    local function measure(label, iters, fn)
        -- Warmup
        for _ = 1, 3 do fn() end
        collectgarbage("collect")
        collectgarbage("stop")
        local memBefore = collectgarbage("count")
        local t0 = os.clock()
        for _ = 1, iters do fn() end
        local dt = os.clock() - t0
        local memAfter = collectgarbage("count")
        collectgarbage("restart")
        collectgarbage("collect")
        local msPerFrame = (dt / iters) * 1000
        local kbPerFrame = (memAfter - memBefore) / iters
        print(string.format("  %-42s %8.3f ms/frame | %9.1f KB/frame", label, msPerFrame, kbPerFrame))
        return msPerFrame, kbPerFrame
    end

    print(string.format("\nBenchmark: %d systems, %d stations, %d items",
        numSystems, numSystems * stationsPerSystem, #ALL_ITEM_IDS))
    print(string.rep("-", 78))

    -- 1. Before: duplicate nearby() + O(S^2 * I) brute-force bestSpreads() + per-row quote counting
    local beforeMs, beforeKb = measure("BEFORE: uncached nearby + O(S^2*I) spreads", 20, function()
        local nearby = MarketIntel:nearby(galaxy, 1, now)
        for _, rec in ipairs(nearby) do
            local n = 0
            for _ in pairs(rec.quotes) do n = n + 1 end
        end
        bruteForceBestSpreads(MarketIntel, galaxy, 1, now, 20, spreadOpts)
    end)

    -- 2. After (cache miss): single nearby() + O(S * I) bestSpreads(opts.nearby)
    local afterMissMs, afterMissKb = measure("AFTER (cache miss): nearby + O(S*I) spreads", 100, function()
        local nearby = MarketIntel:nearby(galaxy, 1, now)
        MarketIntel:bestSpreads(galaxy, 1, now, 20, {
            nearby = nearby,
            maxBudget = spreadOpts.maxBudget,
            cargoCapacity = spreadOpts.cargoCapacity,
            affordableOnly = spreadOpts.affordableOnly,
            sortBy = spreadOpts.sortBy,
            uniqueItems = true,
        })
    end)

    -- 3. After (cache hit / steady-state docked frame): cached nearby + cached spreads + live age
    local cachedNearby = MarketIntel:nearby(galaxy, 1, now)
    local cachedSpreads = MarketIntel:bestSpreads(galaxy, 1, now, 20, {
        nearby = cachedNearby,
        maxBudget = spreadOpts.maxBudget,
        cargoCapacity = spreadOpts.cargoCapacity,
        affordableOnly = spreadOpts.affordableOnly,
        sortBy = spreadOpts.sortBy,
        uniqueItems = true,
    })
    local afterHitMs, afterHitKb = measure("AFTER (cache hit): steady-state frame", 5000, function()
        local sum = 0
        for i = 1, #cachedNearby do
            local rec = cachedNearby[i]
            sum = sum + (rec.quoteCount or 0) + math.max(0, now - rec.at)
        end
        assert(sum + #cachedSpreads >= 0)
    end)

    print(string.rep("-", 78))
    print(string.format("  Cache-miss speedup: %.1fx faster, %.1fx less allocation",
        beforeMs / math.max(afterMissMs, 1e-6), beforeKb / math.max(afterMissKb, 1e-6)))
    print(string.format("  Cache-hit  speedup: %.1fx faster, %.1f KB -> %.3f KB/frame",
        beforeMs / math.max(afterHitMs, 1e-6), beforeKb, afterHitKb))
end

--------------------------------------------------------------------------------
-- Main
--------------------------------------------------------------------------------
testEquivalenceEdgeCases()
print("PASS: testEquivalenceEdgeCases")
testEquivalenceRandomized()
print("PASS: testEquivalenceRandomized")
testNearbyCachingAndInvalidation()
print("PASS: testNearbyCachingAndInvalidation")

for i = 1, #arg do
    if arg[i] == "--bench" then
        runBenchmark()
        break
    end
end
