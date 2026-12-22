-- Headless deterministic tests for economy loot, salvage, relief, research, and price history:
--   Modules.Economy.Systems.LootSystem
--   Modules.Economy.Managers.ItemSalvage
--   Modules.Economy.Managers.Relief
--   Modules.Economy.Managers.DataResearch
--   Modules.Economy.Managers.PriceHistory
--
-- Usage: luajit tools/test-economy-loot-salvage-relief.lua

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-economy%-loot%-salvage%-relief%.lua$")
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

    -- Rolling cap enforcement
    local cap = Config.game.priceHistory.samples
    for i = 1, cap + 5 do
        PriceHistory:sample("st_beta", siderite.id, 100 + i, 100 + i)
    end
    local sCap, atCap = PriceHistory:get("st_beta", siderite.id)
    local sCapList = assert(sCap)
    check(#sCapList == cap, "PriceHistory:sample enforces Config.game.priceHistory.samples cap")
    checkNear(sCapList[1] --[[@as number]], 106, 1e-6, "PriceHistory:sample drops oldest samples FIFO")
    check(atCap == 100 + cap + 5, "PriceHistory:get returns latest timestamp after rolling cap")

    -- Snapshot & restore preserves numeric samples and false gaps
    local snap = PriceHistory:snapshot()
    PriceHistory:reset()
    check(PriceHistory:get("st_alpha", siderite.id) == nil, "PriceHistory:reset clears all series")
    PriceHistory:restore(snap)
    local rs, rat = PriceHistory:get("st_alpha", siderite.id)
    local rsList = assert(rs)
    check(#rsList == 3 and rsList[2] == false and rat == 30, "PriceHistory:restore round-trips series and gaps")
    checkNear(rsList[1] --[[@as number]], 12.3, 1e-6, "PriceHistory:restore preserves rounded values")
end

print(string.format("test-economy-loot-salvage-relief: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
