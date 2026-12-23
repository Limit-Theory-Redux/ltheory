-- Headless deterministic tests for economy loot, salvage, relief, research, and price history:
--   Modules.Economy.Systems.LootSystem
--   Modules.Economy.Managers.ItemSalvage
--   Modules.Economy.Managers.Relief
--   Modules.Economy.Managers.DataResearch
--   Modules.Economy.Managers.PriceHistory
--
-- Usage: luajit tools/tests/test-economy-loot-salvage-relief.lua

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-economy%-loot%-salvage%-relief%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessWorld = require("lib.headless-world")
HeadlessWorld.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })
require("Shared.Definitions")
local HeadlessEnv = require("lib.headless_env")

HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return {
        play = function() end,
    }
end)

local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local EconomyComponents = require("Modules.Economy.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Polities = require("Modules.NPC.Polities")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")

-- Direct requires of target modules under test
local LootSystem   = require("Modules.Economy.Systems.LootSystem")
local ItemSalvage  = require("Modules.Economy.Managers.ItemSalvage")
local Relief       = require("Modules.Economy.Managers.Relief")
local DataResearch = require("Modules.Economy.Managers.DataResearch")
local PriceHistory = require("Modules.Economy.Managers.PriceHistory")

local passed, failed = 0, 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

---@param a number
---@param b number
---@param eps number
---@param msg string
local function checkNear(a, b, eps, msg)
    if math.abs(a - b) <= eps then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s (got %.6f, expected %.6f +- %.6f)\n", msg, a, b, eps))
    end
end

--------------------------------------------------------------------------------
-- 1. LootSystem
--------------------------------------------------------------------------------
do
    ---@class (exact) LootMockBody
    ---@field _pos Position
    ---@field getPos fun(self: LootMockBody): Position
    ---@field setPos fun(self: LootMockBody, p: Position)
    local LootMockBodyMethods = {}
    local LootMockBodyMt = { __index = LootMockBodyMethods }

    ---@param self LootMockBody
    ---@return Position
    function LootMockBodyMethods:getPos() return self._pos end
    ---@param self LootMockBody
    ---@param p Position
    function LootMockBodyMethods:setPos(p) self._pos = Position(p.x, p.y, p.z) end

    ---@class (exact) LootMockEntity
    ---@field _valid boolean
    ---@field _transform TransformComponent
    ---@field isValid fun(self: LootMockEntity): boolean
    ---@field get fun(self: LootMockEntity, cls: table<string, unknown>): TransformComponent|nil
    local LootMockEntityMethods = {}
    local LootMockEntityMt = { __index = LootMockEntityMethods }

    ---@param self LootMockEntity
    ---@return boolean
    function LootMockEntityMethods:isValid() return self._valid end
    ---@param self LootMockEntity
    ---@param cls table<string, unknown>
    ---@return TransformComponent|nil
    function LootMockEntityMethods:get(cls)
        if cls == PhysicsComponents.Transform then return self._transform end
        return nil
    end

    local origCreate = LootSystem.createEntity
    local origDestroy = LootSystem.destroyEntity
    local destroyedCount = 0

    ---@param pos Position|{ x: number, y: number, z: number }
    ---@param _seed GameSeed
    ---@return Entity, RigidBody
    LootSystem.createEntity = function(pos, _seed)
        local t = PhysicsComponents.Transform()
        t:setPos(Position(pos.x, pos.y, pos.z))
        local e = setmetatable({ _valid = true, _transform = t }, LootMockEntityMt)
        local b = setmetatable({ _pos = Position(pos.x, pos.y, pos.z) }, LootMockBodyMt)
        return e --[[@as Entity]], b --[[@as RigidBody]]
    end
    ---@param canister LootCanister
    LootSystem.destroyEntity = function(canister)
        (canister.entity --[[@as LootMockEntity]])._valid = false
        destroyedCount = destroyedCount + 1
    end

    local rawMockGame = { labeledEntities = {} }
    local mockGame = rawMockGame --[[@as Meridian]]
    LootSystem:attach(nil, mockGame)
    LootSystem:clear()

    local siderite = assert(Items:getByName("Siderite"), "Items:getByName('Siderite') exists")
    check(siderite ~= nil, "Items:getByName('Siderite') exists")

    -- Empty drop returns nil
    check(LootSystem:drop(Position(0, 0, 0), {}) == nil, "LootSystem:drop returns nil for empty contents")
    check(LootSystem:drop(Position(0, 0, 0), { { id = siderite.id, units = 0 } }) == nil,
        "LootSystem:drop returns nil when all units are 0")

    -- Describe formats quantities
    local desc = LootSystem.describe({ { id = siderite.id, units = 5 } })
    check(desc:find(siderite.displayName, 1, true) ~= nil and desc:find("5", 1, true) ~= nil,
        "LootSystem.describe includes item name and quantity")

    -- Drop with pickupDelay
    local c = Config.game.loot
    local canister = assert(LootSystem:drop(
        Position(c.tractorRange * 0.5, 0, 0),
        { { id = siderite.id, units = 4 } },
        true,
        2.0
    ))
    check(canister ~= nil, "LootSystem:drop creates canister")
    check(#LootSystem.canisters == 1 and #mockGame.labeledEntities == 1, "LootSystem:drop registers canister and label")

    local hold = EconomyComponents.Stock(10000)
    local startX = canister.body:getPos().x

    -- Before pickupDelay expires, canister is not pulled
    LootSystem:update(1.0, Position(0, 0, 0), hold, 1.0)
    checkNear(canister.body:getPos().x, startX, 1e-6, "LootSystem:update respects pickupDelay")

    -- After pickupDelay, tractor beam pulls canister toward ship
    LootSystem:update(1.5, Position(0, 0, 0), hold, 2.5)
    check(canister.body:getPos().x < startX, "LootSystem:update pulls canister within tractorRange")

    -- Place inside collectRange: collects into hold and removes canister
    canister.body:setPos(Position(c.collectRange * 0.5, 0, 0))
    local events = LootSystem:update(0.1, Position(0, 0, 0), hold, 2.6)
    check(hold:count(siderite.id) == 4, "LootSystem:update collects canister contents into hold")
    check(#events == 1 and events[1].hot == true, "LootSystem:update emits hot loot event")
    check(#LootSystem.canisters == 0 and #mockGame.labeledEntities == 0, "Empty canister and label are removed")
    check(destroyedCount == 1, "LootSystem.destroyEntity called on removal")

    -- Partial collection when hold is too small
    local tinyHold = EconomyComponents.Stock(siderite.mass * 2)
    local c2 = assert(LootSystem:drop(Position(0, 0, 0), { { id = siderite.id, units = 5 } }, false, nil))
    local ev2 = LootSystem:update(0.1, Position(0, 0, 0), tinyHold, 10.0)
    local takenUnits = tinyHold:count(siderite.id)
    check(takenUnits > 0 and takenUnits < 5, "LootSystem collects only what fits in hold")
    check(#LootSystem.canisters == 1 and c2.contents[1].units == (5 - takenUnits),
        "Uncollected remainder stays in canister")
    check(c2.full ~= nil and #ev2 >= 1, "Partial collect records full hold state and emits event")

    -- Lifetime expiry removes canister
    LootSystem:update(c.lifetime + 1.0, Position(c.tractorRange * 10, 0, 0), tinyHold, 100.0)
    check(#LootSystem.canisters == 0, "LootSystem:update expires canisters past lifetime")

    LootSystem:clear()
    LootSystem.createEntity = origCreate
    LootSystem.destroyEntity = origDestroy
end

--------------------------------------------------------------------------------
-- 2. ItemSalvage
--------------------------------------------------------------------------------
do
    math.randomseed(12345)

    local hullScrap = assert(Items:getByName("Hull Scrap"))
    check(ItemSalvage.can(hullScrap) == false, "ItemSalvage.can rejects waste/scrap items")

    -- Find a Factory recipe item that can be salvaged
    ---@type ItemDefinition|nil
    local craftedItem = nil
    local craftedRecipe = nil
    for _, def in ipairs(Productions:getAll()) do
        if def.class == "Factory" and def.outputs[1] and ItemSalvage.can(def.outputs[1].item) then
            craftedItem = def.outputs[1].item
            craftedRecipe = def
            break
        end
    end
    local item = assert(craftedItem, "Found a salvageable Factory output item")
    check(ItemSalvage.recipeFor(item.id) ~= nil, "ItemSalvage.recipeFor returns Factory recipe")

    local store = EconomyComponents.Stock(100000)
    local overflow = EconomyComponents.Stock(100000)
    store:add(item.id, 10)
    local parts = assert(ItemSalvage.salvage(store, item, 10, overflow))
    check(#parts > 0, "ItemSalvage.salvage returns recovered input parts")
    check(store:count(item.id) == 0, "ItemSalvage.salvage removes salvaged units from store")
    local totalReturned = 0
    for _, p in ipairs(parts) do
        totalReturned = totalReturned + store:count(p.item.id) + overflow:count(p.item.id)
    end
    check(totalReturned > 0, "Recovered parts are placed into store/overflow")

    -- Describe formats parts and empty list
    local desc = ItemSalvage.describe(parts)
    check(desc ~= "nothing usable" and #desc > 0, "ItemSalvage.describe formats recovered parts")
    check(ItemSalvage.describe({}) == "nothing usable", "ItemSalvage.describe handles empty list")

    -- Salvaging 0 units or waste item returns nil
    check(ItemSalvage.salvage(store, item, 0, overflow) == nil, "ItemSalvage.salvage rejects 0 units")
    check(ItemSalvage.salvage(store, hullScrap, 5, overflow) == nil, "ItemSalvage.salvage rejects waste items")
    check(craftedRecipe ~= nil, "Recipe reference remained valid")
end

--------------------------------------------------------------------------------
-- 3. Relief
--------------------------------------------------------------------------------
do
    math.randomseed(99)
    local galaxy = GalaxyGenerator:generate(
        777,
        { position = Position(0, 0, 0), name = "Solis" },
        UniverseScaleConfig.universe,
        Config.game.galaxy
    )
    Polities:generate(galaxy, 777)
    Relief:reset()
    PlayerWallet:reset()
    PlayerWallet:add(1000000, "test seed")

    -- Find a system owned by a non-player polity
    ---@type integer|nil
    local foundSysId = nil
    for i = 1, #galaxy.systems do
        local owner = Polities:ownerOf(i)
        if owner and not owner.isPlayer then
            foundSysId = i
            break
        end
    end
    local targetSysId = assert(foundSysId, "Found a non-player-owned system for Relief test")
    check(targetSysId ~= nil, "Found a non-player-owned system for Relief test")

    local notifications = {}
    local rawGame = {
        galaxy = galaxy,
        currentSystemId = 1,
        simTime = 100,
        notify = function(_self, msg)
            notifications[#notifications + 1] = msg
        end,
    }
    local game = rawGame --[[@as Meridian]]

    local food = assert(Items:getByName("Siderite"))
    local appeal = assert(Relief:post(game, {
        kind = "shortage",
        systemId = targetSysId,
        key = "test_station_1",
        label = "Aurelia Prime",
        itemId = food.id,
        need = 20,
        severity = 1.5,
    }))
    check(appeal ~= nil, "Relief:post creates shortage appeal")
    check(#Relief:board() == 1, "Relief:board returns active appeals")
    check(Relief.title(appeal):find("Shortage", 1, true) ~= nil, "Relief.title formats shortage appeal")
    checkNear(Relief.progress(appeal), 0, 1e-6, "Initial Relief.progress is 0")
    check(Relief.outstanding(appeal) == 20, "Initial Relief.outstanding equals need")
    check(Relief.influenceOf(appeal) > 0, "Relief.influenceOf is positive")

    -- Quote and fund convoy
    local q, qErr = Relief:quote(game, appeal)
    check(q ~= nil and qErr == nil and q.units == 20 and q.cost > 0, "Relief:quote prices convoy")
    local okFund, fundErr = Relief:fund(game, appeal)
    check(okFund == true and fundErr == nil, "Relief:fund dispatches convoy")
    check(Relief.outstanding(appeal) == 0, "Relief.outstanding drops to 0 once convoy covers all units")
    check(#appeal.convoys == 1, "Convoy enqueued on appeal")

    -- Force guaranteed delivery (loss = 0) and advance time past convoy arrival
    appeal.convoys[1].loss = 0
    game.simTime = appeal.convoys[1].arriveAt + 1
    Relief:update(game, 1.0)
    check(Relief.progress(appeal) == 1.0, "Convoy arrival completes appeal progress")
    check(Relief.credit(appeal) > 0, "Player earns convoy credit on appeal")
    check(#Relief.appeals == 0, "Completed appeal is closed and removed from board")
    check(Relief:isGrateful(targetSysId) == true, "System becomes grateful after player meets appeal")

    -- Snapshot / restore round-trip
    local snap = Relief:snapshot()
    Relief:reset()
    check(Relief:isGrateful(targetSysId) == false, "Relief:reset clears gratitude")
    Relief:restore(snap)
    Relief.now = game.simTime
    check(Relief:isGrateful(targetSysId) == true, "Relief:restore preserves gratitude state")
end

--------------------------------------------------------------------------------
-- 4. DataResearch
--------------------------------------------------------------------------------
do
    PlayerCargo:reset()
    PlayerBlueprints:reset()
    ProfessionTracks:reset()

    -- Deterministic RNG.FromTime for DataResearch.decode
    local origFromTime = RNG.FromTime
    rawset(RNG, "FromTime", function()
        return RNG.Create(54321)
    end)

    check(#DataResearch.PROGRAMS >= 3, "DataResearch.PROGRAMS defines decode programs")
    local prog = DataResearch.PROGRAMS[1]
    local itemDef = assert(Items:getByName(prog.item), "First DataResearch program item exists in Items registry")
    check(itemDef ~= nil, "First DataResearch program item exists in Items registry")

    local hold = assert(PlayerCargo:get())
    check(DataResearch.available(nil, itemDef.id) == 0, "DataResearch.available is 0 before adding items")

    local rawGame = {
        galaxy = nil,
        currentSystemId = 1,
        simTime = 0,
        notify = function() end,
    }
    local game = rawGame --[[@as Meridian]]

    -- Insufficient items fails cleanly
    local okFail, msgFail = DataResearch.decode(game, nil, prog)
    check(okFail == false and msgFail:find("Need", 1, true) ~= nil, "DataResearch.decode fails when short on items")

    -- Add required items and decode
    hold:add(itemDef.id, prog.cost + 1)
    check(DataResearch.available(nil, itemDef.id) == prog.cost + 1, "DataResearch.available counts ship hold items")

    local list = DataResearch.list(nil)
    check(#list == #DataResearch.PROGRAMS, "DataResearch.list returns all programs")
    check(list[1].have == prog.cost + 1, "DataResearch.list reports available counts")

    local okDec, msgDec = DataResearch.decode(game, nil, prog)
    check(okDec == true and msgDec:find("Decoded", 1, true) ~= nil, "DataResearch.decode succeeds with required items")
    check(DataResearch.available(nil, itemDef.id) == 1, "DataResearch.decode consumes program cost")
    check((ProfessionTracks.xp.explorer or 0) >= prog.xp, "DataResearch.decode grants Explorer profession XP")

    rawset(RNG, "FromTime", origFromTime)
end

--------------------------------------------------------------------------------
-- 5. PriceHistory
--------------------------------------------------------------------------------
do
    PriceHistory:reset()
    local siderite = assert(Items:getByName("Siderite"))
    check(PriceHistory:get("st_alpha", siderite.id) == nil, "PriceHistory:get returns nil before sampling")

    PriceHistory:sample("st_alpha", siderite.id, 12.34, 10)
    PriceHistory:sample("st_alpha", siderite.id, nil, 20)
    PriceHistory:sample("st_alpha", siderite.id, 15.66, 30)

    local s, at = PriceHistory:get("st_alpha", siderite.id)
    local sList = assert(s)
    check(#sList == 3, "PriceHistory:sample records entries in order")
    checkNear(sList[1] --[[@as number]], 12.3, 1e-6, "PriceHistory:sample rounds prices to 0.1")
    check(sList[2] == false, "PriceHistory:sample records missing quotes as false")
    checkNear(sList[3] --[[@as number]], 15.7, 1e-6, "PriceHistory:sample rounds up to 0.1")
    check(at == 30, "PriceHistory:get returns timestamp of last sample")

    -- Rolling cap enforcement and multi-wrap ring buffer ordering with gaps
    local cap = Config.game.priceHistory.samples
    local totalWrites = cap * 2 + 13
    for i = 1, totalWrites do
        local price = (i % 7 == 0) and nil or (100 + i + 0.04)
        PriceHistory:sample("st_beta", siderite.id, price, 100 + i)
    end
    local sCap, atCap = PriceHistory:get("st_beta", siderite.id)
    local sCapList = assert(sCap)
    check(#sCapList == cap, "PriceHistory:sample enforces Config.game.priceHistory.samples cap")
    check(atCap == 100 + totalWrites, "PriceHistory:get returns latest timestamp after rolling cap")

    local firstIdx = totalWrites - cap + 1
    local allMatch = true
    for i = 1, cap do
        local writeIdx = firstIdx + i - 1
        local expected = (writeIdx % 7 == 0) and false or (math.floor((100 + writeIdx + 0.04) * 10 + 0.5) / 10)
        if sCapList[i] ~= expected then
            allMatch = false
            break
        end
    end
    check(allMatch, "PriceHistory ring buffer preserves exact oldest-first ordering and false gaps across multiple wraps")

    -- Cached view reuse when unchanged, and refresh on new sample
    local sCapAgain = PriceHistory:get("st_beta", siderite.id)
    check(sCapAgain == sCapList, "PriceHistory:get reuses cached oldest-first view when series version is unchanged")
    PriceHistory:sample("st_beta", siderite.id, 999.9, 5000)
    local sAfter, atAfter = PriceHistory:get("st_beta", siderite.id)
    local sAfterList = assert(sAfter)
    check(#sAfterList == cap and atAfter == 5000, "PriceHistory:get reflects new sample after wrap")
    checkNear(sAfterList[cap] --[[@as number]], 999.9, 1e-6, "PriceHistory:get places newest sample at end of view")
    local expectedOldestAfter = ((firstIdx + 1) % 7 == 0) and false or (100 + firstIdx + 1)
    check(sAfterList[1] == expectedOldestAfter, "PriceHistory:get shifts oldest entry by one after new write")

    -- Snapshot & restore preserves numeric samples, false gaps, and wrapped ring buffers
    local snap = PriceHistory:snapshot()
    PriceHistory:reset()
    check(PriceHistory:get("st_alpha", siderite.id) == nil, "PriceHistory:reset clears all series")
    PriceHistory:restore(snap)
    local rs, rat = PriceHistory:get("st_alpha", siderite.id)
    local rsList = assert(rs)
    check(#rsList == 3 and rsList[2] == false and rat == 30, "PriceHistory:restore round-trips series and gaps")
    checkNear(rsList[1] --[[@as number]], 12.3, 1e-6, "PriceHistory:restore preserves rounded values")

    local rsBeta, ratBeta = PriceHistory:get("st_beta", siderite.id)
    local rsBetaList = assert(rsBeta)
    check(#rsBetaList == cap and ratBeta == 5000, "PriceHistory:restore round-trips wrapped full-capacity series")
    local wrappedRoundTripOk = true
    for i = 1, cap do
        if rsBetaList[i] ~= sAfterList[i] then
            wrappedRoundTripOk = false
            break
        end
    end
    check(wrappedRoundTripOk, "PriceHistory:restore matches pre-snapshot wrapped ring buffer element-for-element")
    PriceHistory:sample("st_beta", siderite.id, 1234.5, 5060)
    local rsBetaNext = assert(PriceHistory:get("st_beta", siderite.id))
    check(#rsBetaNext == cap and rsBetaNext[1] == sAfterList[2] and rsBetaNext[cap] == 1234.5,
        "PriceHistory:sample continues FIFO wrap cleanly after restore")

    -- Restore saves with more samples than cfg().samples (keeps newest `cap`)
    ---@type number[]
    local overVals = {}
    for i = 1, cap + 15 do
        overVals[i] = (i % 5 == 0) and -1 or (200 + i)
    end
    PriceHistory:restore({
        series = {
            st_over = {
                { id = siderite.id, at = 777, values = overVals },
            },
        },
    })
    local overList, overAt = PriceHistory:get("st_over", siderite.id)
    local overChecked = assert(overList)
    check(#overChecked == cap and overAt == 777, "PriceHistory:restore trims oversized saved series to cfg().samples")
    local overOk = true
    for i = 1, cap do
        local src = overVals[15 + i]
        local expected = src >= 0 and src or false
        if overChecked[i] ~= expected then
            overOk = false
            break
        end
    end
    check(overOk, "PriceHistory:restore keeps newest cfg().samples entries from oversized save")

    -- Staggered multi-frame sweep in PriceHistory:update + mid-sweep edge cases
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")

    local origGalaxyStations = GalaxyEconomy.stations
    local origGalaxyQuote = GalaxyEconomy.quote
    local origMarketQuote = MarketSystem.quote
    local origMarketListing = MarketSystem.listing
    local origTradeListing = StationTradeSystem.listing

    ---@class (exact) MockPriceStation
    ---@field key string
    ---@field valid boolean
    ---@field price number
    ---@field isValid fun(self: MockPriceStation): boolean

    ---@param key string
    ---@param price number
    ---@return MockPriceStation
    local function makeStation(key, price)
        return {
            key = key,
            valid = true,
            price = price,
            isValid = function(self) return self.valid end,
        }
    end

    local live1 = makeStation("live_1", 110)
    local live2 = makeStation("live_2", 120)
    local live3 = makeStation("live_3", 130)

    ---@type MockPriceStation[]
    local activeLive = { live1, live2, live3 }

    ---@type table<string, GalaxyLedger>
    local mockLedgers = {
        off_1 = {
            systemId = 2, label = "Off 1", at = 0, stock = {}, seed = 1, recipes = {},
            target = { [siderite.id] = 10 },
        },
        off_2 = {
            systemId = 2, label = "Off 2", at = 0, stock = {}, seed = 2, recipes = {},
            target = { [siderite.id] = 10 },
        },
        off_3 = {
            systemId = 3, label = "Off 3", at = 0, stock = {}, seed = 3, recipes = {},
            target = { [siderite.id] = 10 },
        },
    }
    ---@type table<string, number>
    local ledgerPrices = { off_1 = 210, off_2 = 220, off_3 = 230, live_3 = 135 }

    GalaxyEconomy.stations = mockLedgers
    rawset(GalaxyEconomy, "quote", function(_self, ledger, _itemId)
        for k, l in pairs(GalaxyEconomy.stations) do
            if l == ledger then
                local p = ledgerPrices[k] or 200
                return p - 5, p + 5
            end
        end
        return nil, nil
    end)
    rawset(StationTradeSystem, "listing", function(_self, _station)
        return { { item = siderite } }
    end)
    rawset(MarketSystem, "quote", function(_self, station, _itemId)
        local st = station --[[@as MockPriceStation]]
        return { bid = st.price - 2, ask = st.price + 2, last = st.price }
    end)
    rawset(MarketSystem, "listing", function(_self, _station)
        return {}
    end)

    ---@class (exact) MockPriceGame
    ---@field currentSystemId integer
    ---@field marketStations fun(self: MockPriceGame): Entity[], table<Entity, string>
    local mockGame = {
        currentSystemId = 1,
        marketStations = function(_self)
            ---@type Entity[]
            local list = {}
            ---@type table<Entity, string>
            local keys = {}
            for _, st in ipairs(activeLive) do
                if st:isValid() then
                    local ent = st --[[@as Entity]]
                    list[#list + 1] = ent
                    keys[ent] = st.key
                end
            end
            return list, keys
        end,
    }

    local allKeys = { "live_1", "live_2", "live_3", "off_1", "off_2", "off_3" }
    ---@return integer
    local function countSampled()
        local n = 0
        for _, k in ipairs(allKeys) do
            if PriceHistory:get(k, siderite.id) ~= nil then n = n + 1 end
        end
        return n
    end

    -- Multi-frame staggered sweep: 6 stations at 2/tick => 3 ticks to complete
    PriceHistory:reset()
    PriceHistory:sample("stale_gone", siderite.id, 50, 1)

    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 100)
    check(PriceHistory.sweepActive == true, "PriceHistory:update keeps sweep active when more stations remain")
    check(countSampled() == 2, "PriceHistory:update samples bounded budget (2 stations) on first tick")
    check(PriceHistory:get("stale_gone", siderite.id) ~= nil,
        "PriceHistory:update defers pruning until sweep completes")

    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 101)
    check(PriceHistory.sweepActive == true, "PriceHistory:update stays active on second tick")
    check(countSampled() == 4, "PriceHistory:update samples 2 more stations on second tick")

    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 102)
    check(PriceHistory.sweepActive == false, "PriceHistory:update finishes sweep on third tick")
    check(countSampled() == 6, "PriceHistory:update completes all 6 live and offscreen stations across frames")
    check(PriceHistory:get("stale_gone", siderite.id) == nil,
        "PriceHistory:update prunes removed station series when sweep completes")

    -- No extra samples taken while interval timer is still counting down
    local beforeQuiet = assert(PriceHistory:get("live_1", siderite.id))
    local countBeforeQuiet = #beforeQuiet
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 103)
    check(#assert(PriceHistory:get("live_1", siderite.id)) == countBeforeQuiet,
        "PriceHistory:update does not re-sample before interval elapses")

    -- Edge case: PriceHistory:reset() clears an in-flight sweep
    PriceHistory:reset()
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 200)
    check(PriceHistory.sweepActive == true, "in-flight sweep active before reset")
    PriceHistory:reset()
    check(PriceHistory.sweepActive == false and PriceHistory.queueCount == 0,
        "PriceHistory:reset clears in-flight sweep queue and state")

    -- Edge case: station removed mid-sweep is skipped and pruned at sweep end
    PriceHistory:reset()
    PriceHistory:sample("live_3", siderite.id, 99, 10)
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 300)
    live3.valid = false
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 301)
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 302)
    check(PriceHistory.sweepActive == false, "sweep completes cleanly after mid-sweep station removal")
    check(PriceHistory:get("live_3", siderite.id) == nil,
        "station invalidated mid-sweep is pruned at sweep end")
    live3.valid = true

    -- Edge case: player jumps systems mid-sweep
    PriceHistory:reset()
    PriceHistory:sample("sys2_new", siderite.id, 77, 10)
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 400)
    -- Jump from system 1 to system 2 mid-sweep: live_3 moves to GalaxyEconomy, sys2_new becomes live
    mockGame.currentSystemId = 2
    live3.valid = false
    mockLedgers.live_3 = {
        systemId = 1, label = "Live 3 Ledger", at = 400, stock = {}, seed = 4, recipes = {},
        target = { [siderite.id] = 10 },
    }
    local sys2New = makeStation("sys2_new", 310)
    activeLive = { sys2New }
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 401)
    PriceHistory:update(mockGame --[[@as Meridian]], 0.016, 402)
    check(PriceHistory.sweepActive == false, "sweep completes cleanly after mid-sweep system jump")
    local jumpedLive3 = PriceHistory:get("live_3", siderite.id)
    check(jumpedLive3 ~= nil and jumpedLive3[1] == 135,
        "station moved to offscreen ledger mid-sweep falls back to ledger sampling")
    check(PriceHistory:get("sys2_new", siderite.id) ~= nil,
        "new current system live station is preserved after mid-sweep jump")

    -- Restore global modules
    GalaxyEconomy.stations = origGalaxyStations
    rawset(GalaxyEconomy, "quote", origGalaxyQuote)
    rawset(MarketSystem, "quote", origMarketQuote)
    rawset(MarketSystem, "listing", origMarketListing)
    rawset(StationTradeSystem, "listing", origTradeListing)
    PriceHistory:reset()
end

--------------------------------------------------------------------------------
-- Station lines: none run on goods too scarce to keep them fed
--------------------------------------------------------------------------------
do
    local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
    ---@type table<integer, boolean>
    local scarce = {}
    for _, name in ipairs(Config.game.production.noStationLines) do
        scarce[assert(Items:getByName(name), name).id] = true
    end
    ---@class (exact) LineMockStation
    ---@field production ProductionComponent|nil
    ---@field get fun(self: LineMockStation, cls: ProductionComponent|StockComponent): ProductionComponent|nil
    ---@field add fun(self: LineMockStation, component: ProductionComponent): ProductionComponent

    ---@return StationEntity
    local function lineStation()
        ---@type LineMockStation
        local station = {
            get = function(self, cls) return cls == EconomyComponents.Production and self.production or nil end,
            add = function(self, component)
                self.production = component
                return component
            end,
        }
        return station --[[@as StationEntity]]
    end

    local lines, starved = 0, 0
    for seed = 1, 200 do
        for _, archetype in ipairs({ "tradeHub", "shipyard", "refinery", "hideout", "outpost" }) do
            local station = lineStation()
            local production = ProductionSystem:assign(station, assert(RNG.Create(seed)), true, {}, archetype)
            for _, line in ipairs(production.lines) do
                lines = lines + 1
                for _, entry in ipairs(assert(Productions:getDefinition(line.id)).inputs) do
                    if scarce[entry.item.id] then starved = starved + 1 end
                end
            end
        end
    end
    check(lines > 2000, "stations are given lines (" .. lines .. ")")
    check(starved == 0, "no station line takes a scarce good (" .. starved .. " do)")

    -- ...while the player has a recipe for each of them
    for id in pairs(scarce) do
        local takes = 0
        for _, recipe in ipairs(Productions:getAll()) do
            for _, entry in ipairs(recipe.inputs) do
                if entry.item.id == id then takes = takes + 1 end
            end
        end
        check(takes > 0, assert(Items:getDefinition(id)).displayName .. " has a use")
    end
end

print(string.format("test-economy-loot-salvage-relief: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
