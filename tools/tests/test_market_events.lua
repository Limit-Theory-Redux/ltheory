#!/usr/bin/env luajit
-- Unit tests for the unified weighted MarketEvents director:
--   1. Unified scoring without triggerFromWorld preemption
--   2. Bounded live-system world-state multipliers (raids, boom, famine)
--   3. Preservation of offscreenOnly for raids unless Attrition meets threshold
--   4. Per-system cooldowns and per-kind recency penalties
--   5. Self-correcting boom modifiers (liveRoleBonus & liveSpeedMult)
--   6. Snapshot / restore persistence for both new and legacy saves

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test_market_events%.lua$")
    return dir or "."
end)()

---@type { setup: fun(opts: { repoRoot: string }): HeadlessEconomyEnv }
local HeadlessEconomy = dofile(repoRoot .. "/tools/lib/headless-economy.lua")
---@type HeadlessEconomyEnv
local env = HeadlessEconomy.setup({ repoRoot = repoRoot })

local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local Attrition = require("Modules.Economy.Managers.Attrition")
local Economy = require("Modules.Economy.Components")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local SaveCodec = require("Shared.Save.SaveCodec")

local passed = 0
local failed = 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        print("  FAIL  " .. msg)
    end
end

---@param numSystems integer
---@param hostility integer|nil
---@return Meridian
local function makeGame(numSystems, hostility)
    ---@type { systems: table<integer, { id: integer, name: string, hostility: integer, links: integer[] }>, links: { id: integer, a: integer, b: integer }[] }
    local galaxy = { systems = {}, links = {} }
    for i = 1, numSystems do
        galaxy.systems[i] = {
            id = i,
            name = "Sys-" .. i,
            hostility = hostility or 1,
            links = {},
        }
    end
    for i = 1, numSystems - 1 do
        local linkId = #galaxy.links + 1
        galaxy.links[linkId] = { id = linkId, a = i, b = i + 1 }
        local sysA = galaxy.systems[i]
        local sysB = galaxy.systems[i + 1]
        sysA.links[#sysA.links + 1] = linkId
        sysB.links[#sysB.links + 1] = linkId
    end
    local raw = {
        currentSystemId = 1,
        galaxy = galaxy,
        stations = {},
        currentHostility = function() return nil, hostility or 1 end,
    }
    return raw --[[@as Meridian]]
end

---@param def ItemDefinition
---@param units integer
---@return Entity
local function makeStationWithStock(def, units)
    local st = env.makeEntity("Test Station") --[[@as Entity]]
    local stock = env.StockComponent() --[[@as StockComponent]]
    stock:add(def.id, units)
    st:add(stock)
    return st
end

-- Helper to find a real item by group
---@param group string
---@return ItemDefinition
local function findItemByGroup(group)
    local byName = env.Items.byName --[[@as table<string, ItemDefinition>]]
    for _, def in pairs(byName) do
        if def.group == group and def.startEquilibriumPrice and not def.prize then
            return def
        end
    end
    error("No item found for group: " .. tostring(group))
end

------------------------------------------------------------------------------
-- 1. Self-correcting boom modifiers: liveRoleBonus and liveSpeedMult
------------------------------------------------------------------------------
print("Test 1: Self-correcting boom modifiers (liveRoleBonus & liveSpeedMult)")
do
    MarketEvents:reset()
    local ore = findItemByGroup("Ore")
    local refined = findItemByGroup("Refined Materials")
    MarketEvents.liveSystem = 1
    MarketEvents.now = 500
    MarketEvents.events = {
        {
            id = 1,
            kind = "boom",
            systemId = 1,
            items = { [ore.id] = true },
            factor = 0.55,
            startsAt = 0,
            endsAt = 1000,
            title = "Mining boom in Sys-1",
            text = "Rich strikes",
        },
    }

    check(MarketEvents:liveRoleBonus("miner") == 0, "boom does not spawn extra miner slots")
    check(MarketEvents:liveRoleBonus("trader") == 1, "boom spawns extra trader slot for market clearing")

    local oreOutputRecipe = {
        inputs = {},
        outputs = { { item = ore, count = 10 } },
    }
    local oreInputRecipe = {
        inputs = { { item = ore, count = 10 } },
        outputs = { { item = refined, count = 5 } },
    }
    check(MarketEvents:liveSpeedMult(oreOutputRecipe --[[@as ProductionDefinition]]) == 1.0,
        "boom does not accelerate recipes outputting overstocked boom goods")
    check(MarketEvents:liveSpeedMult(oreInputRecipe --[[@as ProductionDefinition]]) > 1.0,
        "boom accelerates downstream recipes consuming boom raw materials")

    -- Verify fire still slows affected outputs
    MarketEvents.events = {
        {
            id = 2,
            kind = "fire",
            systemId = 1,
            items = { [refined.id] = true },
            factor = 2.0,
            startsAt = 0,
            endsAt = 1000,
            title = "Refinery fire in Sys-1",
            text = "Output halted",
        },
    }
    check(MarketEvents:liveSpeedMult(oreInputRecipe --[[@as ProductionDefinition]]) < 0.5,
        "fire still slows recipes outputting affected refined goods")
end

------------------------------------------------------------------------------
-- 2. offscreenOnly preserved for raids unless Attrition meets threshold
------------------------------------------------------------------------------
print("Test 2: raids offscreenOnly rule and Attrition threshold")
do
    local game = makeGame(1, 1) -- Secure single system
    Attrition:reset()
    local raidsWithoutAttrition = 0
    for i = 1, 60 do
        MarketEvents:reset()
        local e = MarketEvents:start(game, i * 10000)
        if e and e.kind == "raids" then raidsWithoutAttrition = raidsWithoutAttrition + 1 end
    end
    check(raidsWithoutAttrition == 0, "raids never fires in live system without Attrition orders")

    -- Add 1 order in Secure space (below threshold of 2): still offscreenOnly
    local modItem = findItemByGroup("Module")
    local mockStation = env.makeEntity("Mock Station") --[[@as Entity]]
    Attrition.orders = {
        { id = 1, role = "security", station = mockStation, items = { modItem }, needs = { [modItem.id] = 2 }, age = 10, value = 1000 },
    }
    local raidsWithOneSecure = 0
    for i = 1, 60 do
        MarketEvents:reset()
        local e = MarketEvents:start(game, i * 10000)
        if e and e.kind == "raids" then raidsWithOneSecure = raidsWithOneSecure + 1 end
    end
    check(raidsWithOneSecure == 0, "raids stays offscreenOnly in Secure space with only 1 Attrition order")

    -- Add 2nd order in Secure space (meets threshold): raids becomes eligible and fires at elevated rate
    Attrition.orders[2] = {
        id = 2, role = "security", station = mockStation, items = { modItem }, needs = { [modItem.id] = 2 }, age = 20, value = 1000,
    }
    local raidsWithTwoSecure = 0
    local nonRaidsWithTwoSecure = 0
    for i = 1, 120 do
        MarketEvents:reset()
        local e = MarketEvents:start(game, i * 10000)
        if e then
            if e.kind == "raids" then raidsWithTwoSecure = raidsWithTwoSecure + 1
            else nonRaidsWithTwoSecure = nonRaidsWithTwoSecure + 1 end
        end
    end
    check(raidsWithTwoSecure > 0, "raids fires in live system when Attrition orders meet threshold (" .. raidsWithTwoSecure .. "/120)")
    check(nonRaidsWithTwoSecure > 0, "raids boost is bounded and does not preempt other event kinds (" .. nonRaidsWithTwoSecure .. "/120)")

    -- Lawless space (hostility 4): 1 order meets threshold
    local lawlessGame = makeGame(1, 4)
    Attrition.orders = {
        { id = 1, role = "security", station = mockStation, items = { modItem }, needs = { [modItem.id] = 2 }, age = 10, value = 1000 },
    }
    local raidsLawless = 0
    for i = 1, 80 do
        MarketEvents:reset()
        local e = MarketEvents:start(lawlessGame, i * 10000)
        if e and e.kind == "raids" then raidsLawless = raidsLawless + 1 end
    end
    check(raidsLawless > 0, "raids fires in Lawless space with 1 Attrition order (" .. raidsLawless .. "/80)")
    Attrition:reset()
end

------------------------------------------------------------------------------
-- 3. Bounded boom & famine boosts (no hard preemption)
------------------------------------------------------------------------------
print("Test 3: Bounded boom and famine world-state boosts")
do
    local ore = findItemByGroup("Ore")
    local game = makeGame(1, 1)
    local st = makeStationWithStock(ore, 1)
    local target = StationTradeSystem:targetStock(st, ore.id)
    local ceiling = (Config.game.production and Config.game.production.stockCeiling) or 1.5
    st:get(Economy.Stock):add(ore.id, math.ceil(target * (ceiling + 0.5)))
    game.stations = { st }

    local boomCount, otherCount = 0, 0
    for i = 1, 120 do
        MarketEvents:reset()
        local e = MarketEvents:start(game, i * 10000)
        if e then
            if e.kind == "boom" then boomCount = boomCount + 1
            else otherCount = otherCount + 1 end
        end
    end
    check(boomCount > 0 and otherCount > 0,
        string.format("overstocked ore boosts boom without starving other kinds (%d boom, %d other)", boomCount, otherCount))
    check(boomCount < 90, "bounded boom boost cannot preempt 100% of rolls (" .. boomCount .. "/120)")
end

------------------------------------------------------------------------------
-- 4. Per-system cooldown & per-kind recency penalties
------------------------------------------------------------------------------
print("Test 4: Per-system cooldown and per-kind recency penalty")
do
    local game = makeGame(1, 1)
    MarketEvents:reset()
    local c = Config.game.marketEvents
    local e1 = MarketEvents:start(game, 1000)
    assert(e1 ~= nil, "Expected first event to start")

    -- Advance past end of e1 so update() ends it and records cooldowns
    local endTime = e1.endsAt + 1
    MarketEvents:update(game, endTime)
    check(MarketEvents.lastSystemAt[1] == endTime, "ending an event records lastSystemAt[systemId]")
    check(MarketEvents.lastKindAt[e1.kind] == endTime, "ending an event records lastKindAt[kind]")

    -- During systemCooldown, the same system cannot immediately fire again
    local eBlocked = MarketEvents:start(game, endTime + 10)
    check(eBlocked == nil, "system on cooldown cannot re-fire immediately")

    -- Recency multiplier is penalized right after endTime and recovers to 1.0 after kindCooldown
    local multRightAfter = MarketEvents:kindRecencyMult(e1.kind, endTime + 1, c)
    local multMid = MarketEvents:kindRecencyMult(e1.kind, endTime + (c.kindCooldown * 0.5), c)
    local multAfter = MarketEvents:kindRecencyMult(e1.kind, endTime + c.kindCooldown + 1, c)
    check(multRightAfter < 0.3, "kindRecencyMult penalizes recently ended kind (" .. string.format("%.2f", multRightAfter) .. ")")
    check(multMid > multRightAfter and multMid < 1.0, "kindRecencyMult recovers linearly over kindCooldown")
    check(multAfter == 1.0, "kindRecencyMult returns to 1.0 after kindCooldown")

    -- After systemCooldown elapses, system can fire again
    local eAllowed = MarketEvents:start(game, endTime + c.systemCooldown + 1)
    check(eAllowed ~= nil, "system can fire again once systemCooldown elapses")
end

------------------------------------------------------------------------------
-- 5. Snapshot / restore persistence across save/reload (new + legacy)
------------------------------------------------------------------------------
print("Test 5: Snapshot and restore persistence (new and legacy)")
do
    MarketEvents:reset()
    MarketEvents.nextId = 9
    MarketEvents.now = 5000
    MarketEvents.liveSystem = 1
    MarketEvents.lastSystemAt = { [1] = 4800, [2] = 4600 }
    MarketEvents.lastKindAt = { boom = 4800, fire = 4900 }

    local snap = MarketEvents:snapshot()
    local decoded = SaveCodec.decode(SaveCodec.encode(snap))
    MarketEvents:reset()
    MarketEvents:restore(decoded --[[@as MarketEventsSnapshot|nil]])

    check(MarketEvents.lastSystemAt[1] == 4800 and MarketEvents.lastSystemAt[2] == 4600,
        "lastSystemAt survives SaveCodec snapshot/restore")
    check(MarketEvents.lastKindAt.boom == 4800 and MarketEvents.lastKindAt.fire == 4900,
        "lastKindAt survives SaveCodec snapshot/restore")

    -- Verify restored cooldown actually blocks system 1
    local game = makeGame(1, 1)
    check(MarketEvents:start(game, 4850) == nil, "restored system cooldown enforces cooldown after reload")

    -- Legacy snapshot lacking lastSystemAt / lastKindAt
    local legacy = SaveCodec.decode(SaveCodec.encode({
        events = {},
        nextId = 3,
        timer = 200,
        now = 1200,
        liveSystem = 1,
    }))
    MarketEvents:restore(legacy --[[@as MarketEventsSnapshot|nil]])
    check(MarketEvents.nextId == 3 and next(MarketEvents.lastSystemAt) == nil and next(MarketEvents.lastKindAt) == nil,
        "legacy snapshot without cooldown fields restores cleanly with empty history")
    MarketEvents:reset()
end

print(string.format("\ntest_market_events: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
