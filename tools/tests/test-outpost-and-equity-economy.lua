--[[----------------------------------------------------------------------------
  test-outpost-and-equity-economy.lua

  Verifies activity-linked outpost docking bonuses, recurring outpost upkeep,
  diminishing returns, global caps, non-negative wallet handling, scarcity-
  adjusted capped station equity valuation (live & offscreen), global hourly
  dividend caps, and save/restore backward compatibility.

  Run:
      luajit tools/tests/test-outpost-and-equity-economy.lua
----------------------------------------------------------------------------]]

---@return string
local function resolveRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\][^/\\]+$") or "."
end

local repoRoot = resolveRepoRoot()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEconomy = require("lib.headless-economy")
local env = HeadlessEconomy.setup({ repoRoot = repoRoot })

local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local StationEquity = require("Modules.Economy.Managers.StationEquity")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local Economy = require("Modules.Economy.Components")

local passed, failed = 0, 0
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

---@param idx integer
---@return OutpostAnchor
local function makeAnchor(idx)
    return ({ id = "o:1:" .. tostring(idx), kind = "orbit", position = { x = idx * 100, y = 0, z = 0 } }) --[[@as OutpostAnchor]]
end

---@param name string
---@param seed integer
---@return HeadlessEntity
local function makeLiveStation(name, seed)
    local st = env.makeEntity(name)
    local SeedStub = env.SeedStub --[[@as fun(seed: integer): unknown]]
    local StockComponent = env.StockComponent --[[@as fun(): unknown]]
    local ProductionComponent = env.ProductionComponent --[[@as fun(): unknown]]
    local WorkforceComponent = env.WorkforceComponent --[[@as fun(workers: integer): unknown]]
    local OrderBookComponent = env.OrderBookComponent --[[@as fun(): unknown]]
    st:add(SeedStub(seed))
    st:add(StockComponent())
    st:add(ProductionComponent())
    st:add(WorkforceComponent(40))
    st:add(OrderBookComponent())
    local rng = RNG.Create(seed)
    -- Seed a few traded items via StationTradeSystem:stock
    ---@type integer[]
    local oreIds = {}
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def and def.group == "Ore" then
            oreIds[#oreIds + 1] = def.id
            if #oreIds >= 3 then break end
        end
    end
    local prod = st:get(Economy.Production) --[[@as ProductionComponent]]
    local added = 0
    for _, recipe in ipairs(Productions:getAll()) do
        if #recipe.inputs > 0 and #recipe.outputs > 0 then
            prod:addRecipe(recipe.id)
            added = added + 1
            if added >= 3 then break end
        end
    end
    StationTradeSystem:stock(st, rng, oreIds)
    return st
end

local function setupPolity()
    local polity = {
        id = "test_polity",
        name = "Test Concord",
        short = "Test",
        color = { 0.5, 0.6, 0.8 },
        kind = Factions.Security,
        capital = 999,
        isPlayer = false,
        systems = { [1] = true, [2] = true },
    }
    Polities.list = { polity }
    Polities.byId = { [polity.id] = polity }
    Polities.hold = {
        [1] = { owner = polity.id, shares = { [polity.id] = 1.0 } },
        [2] = { owner = polity.id, shares = { [polity.id] = 1.0 } },
    }
    Polities.taken = {}
    Polities.rounds = 0
end

--------------------------------------------------------------------------------
print("Test 1: Hideout Anchor Kit earns 0 public docking fees and incurs upkeep")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 100000

    local hideout = assert(PlayerStations:deploy("hideout", 1, makeAnchor(1), "Alpha"))
    local key = PlayerStations.keyOf(hideout.id)

    -- Even with trade and production activity recorded, concealed hideouts earn 0 public docking fees
    local totalBonus, totalUpkeep = 0, 0
    for _ = 1, 60 do
        PlayerStations:recordIncome(key, "sales", 5000)
        PlayerStations:recordProduction(key, 2)
        local b, u = PlayerStations:updateEconomy(60)
        totalBonus = totalBonus + b
        totalUpkeep = totalUpkeep + u
    end

    local expectedUpkeep = Config.game.outposts.upkeepPerHour.hideout
    check(totalBonus == 0, string.format("hideout earns 0 cr/h public docking bonus (got %d)", totalBonus))
    check(totalUpkeep == expectedUpkeep,
        string.format("hideout incurs configured hourly upkeep (%d == %d)", totalUpkeep, expectedUpkeep))
    check(PlayerWallet:get() == 100000 - expectedUpkeep,
        string.format("hideout net cash flow is negative (%d)", PlayerWallet:get() - 100000))
end

--------------------------------------------------------------------------------
print("Test 2: Four idle outposts produce negative net passive cash flow")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 500000

    PlayerStations:deploy("hideout", 1, makeAnchor(1), "Alpha")
    PlayerStations:deploy("refinery", 1, makeAnchor(2), "Alpha")
    PlayerStations:deploy("manufacturing", 1, makeAnchor(3), "Alpha")
    PlayerStations:deploy("trading", 1, makeAnchor(4), "Alpha")

    local totalBonus, totalUpkeep = 0, 0
    for _ = 1, 60 do
        local b, u = PlayerStations:updateEconomy(60)
        totalBonus = totalBonus + b
        totalUpkeep = totalUpkeep + u
    end

    local net = PlayerWallet:get() - 500000
    check(totalBonus == 0, string.format("four idle outposts earn 0 docking bonus (got %d)", totalBonus))
    check(totalUpkeep > 0, string.format("four idle outposts pay positive upkeep (got %d)", totalUpkeep))
    check(net < 0, string.format("four idle outposts produce negative net cash flow (%d cr/h)", net))
end

--------------------------------------------------------------------------------
print("Test 3: Active outposts earn activity-linked bonus with diminishing returns and global cap")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 1000000

    local ref = assert(PlayerStations:deploy("refinery", 1, makeAnchor(1), "Alpha"))
    local refKey = PlayerStations.keyOf(ref.id)
    local singleBonus, singleUpkeep = 0, 0
    for _ = 1, 60 do
        PlayerStations:recordIncome(refKey, "sales", 1000)
        PlayerStations:recordProduction(refKey, 2)
        local b, u = PlayerStations:updateEconomy(60)
        singleBonus = singleBonus + b
        singleUpkeep = singleUpkeep + u
    end
    check(singleBonus > singleUpkeep,
        string.format("active refinery docking bonus (%d) covers upkeep (%d)", singleBonus, singleUpkeep))
    check(singleBonus <= Config.game.outposts.dockingBonus.maxPerOutpostHour.refinery + 60,
        string.format("active refinery bonus bounded by per-kind max (%d <= %d)",
            singleBonus, Config.game.outposts.dockingBonus.maxPerOutpostHour.refinery))

    -- Deploy 6 heavily active trading posts: verify diminishing returns and global hourly cap
    PlayerStations:reset()
    PlayerWallet.balance = 1000000
    ---@type string[]
    local keys = {}
    for i = 1, 6 do
        local st = assert(PlayerStations:deploy("trading", 1, makeAnchor(i), "Alpha"))
        keys[#keys + 1] = PlayerStations.keyOf(st.id)
    end
    local multiBonus = 0
    for _ = 1, 60 do
        for _, k in ipairs(keys) do
            PlayerStations:recordIncome(k, "sales", 100000)
        end
        local b = PlayerStations:updateEconomy(60)
        multiBonus = multiBonus + b
    end
    local globalCap = Config.game.outposts.dockingBonus.globalHourlyCap
    check(multiBonus > 0 and multiBonus <= globalCap + 60,
        string.format("six active trading posts capped at globalHourlyCap (%d <= %d)", multiBonus, globalCap))
end

--------------------------------------------------------------------------------
print("Test 4: Insufficient credits keeps wallet non-negative and pauses docking bonus")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 3 -- less than 10 cr/min refinery upkeep

    local ref = assert(PlayerStations:deploy("refinery", 1, makeAnchor(1), "Alpha"))
    local key = PlayerStations.keyOf(ref.id)
    PlayerStations:recordIncome(key, "sales", 50000)
    PlayerStations:recordProduction(key, 4)

    local b, u = PlayerStations:updateEconomy(60)
    check(PlayerWallet:get() >= 0, string.format("wallet stays non-negative (%d)", PlayerWallet:get()))
    check(u == 0, string.format("unpaid upkeep does not deduct partial/negative (%d)", u))
    check(b == 0, string.format("docking bonus paused when upkeep unpaid (%d)", b))
end

--------------------------------------------------------------------------------
print("Test 5: PlayerStations save/restore backward compatibility")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerStations:deploy("refinery", 1, makeAnchor(1), "Alpha")
    local snap = PlayerStations:snapshot()
    -- Simulate a legacy save with no extra fields
    check(rawget(snap.stations[1], "_activity") == nil and rawget(snap, "_economyTimer") == nil,
        "snapshot omits transient in-memory activity fields")
    PlayerStations:restore(snap)
    check(#PlayerStations:all() == 1 and PlayerStations:all()[1].kind == "refinery",
        "restore cleanly loads legacy PlayerStations snapshot")
end

--------------------------------------------------------------------------------
print("Test 6: StationEquity glut invariance (live dock and offscreen GalaxyEconomy ledger)")
--------------------------------------------------------------------------------
do
    StationEquity:reset()
    GalaxyEconomy:reset()
    setupPolity()

    local st1 = makeLiveStation("Alpha Hub", 101)
    local game = ({
        currentSystemId = 1,
        npcs = { places = { docks = { { key = "1:1", label = "Alpha Hub", entity = st1, faction = "test_polity" } } } },
    }) --[[@as Meridian]]

    local stock = st1:get(Economy.Stock) --[[@as StockComponent]]
    local listing = StationTradeSystem:listing(st1)
    local row = assert(listing[1], "station has at least one traded item")
    local target = StationTradeSystem:targetStock(st1, row.item.id) or 10
    local have = stock:count(row.item.id)
    if have < target then stock:add(row.item.id, math.ceil(target - have)) end

    local valAtTarget = StationEquity:value(game, "1:1")
    stock:add(row.item.id, math.max(5000, math.ceil(target * 50)))
    local valGlutted = StationEquity:value(game, "1:1")
    check(valGlutted < valAtTarget,
        string.format("live dock: glut lowers valuation (%.0f < %.0f)", valGlutted, valAtTarget))

    -- Untargeted item dumped onto shelves must not raise valuation
    ---@type integer|nil
    local untargetedId = nil
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def and (StationTradeSystem:targetStock(st1, def.id) or 0) == 0 then
            untargetedId = def.id
            break
        end
    end
    if untargetedId then
        local beforeUntargeted = StationEquity:value(game, "1:1")
        stock:add(untargetedId, 5000)
        local afterUntargeted = StationEquity:value(game, "1:1")
        check(afterUntargeted == beforeUntargeted,
            string.format("live dock: untargeted shelf dump does not raise valuation (%.0f == %.0f)",
                afterUntargeted, beforeUntargeted))
    end

    -- Offscreen GalaxyEconomy ledger glut invariance
    local itemId = row.item.id
    GalaxyEconomy.stations["2:1"] = {
        systemId = 2,
        label = "Offscreen Hub",
        hostility = 1,
        at = 0,
        stock = { [itemId] = 100 },
        target = { [itemId] = 100 },
        recipes = {},
        seed = 202,
    }
    local offAtTarget = StationEquity:value(game, "2:1")
    GalaxyEconomy.stations["2:1"].stock[itemId] = 50000
    local offGlutted = StationEquity:value(game, "2:1")
    check(offGlutted < offAtTarget,
        string.format("offscreen ledger: glut lowers valuation (%.0f < %.0f)", offGlutted, offAtTarget))
end

--------------------------------------------------------------------------------
print("Test 7: StationEquity global hourly dividend cap and preserved majority/influence benefits")
--------------------------------------------------------------------------------
do
    StationEquity:reset()
    GalaxyEconomy:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 1e9
    setupPolity()

    local st1 = makeLiveStation("Cap Hub 1", 301)
    local st2 = makeLiveStation("Cap Hub 2", 302)
    local game = ({
        currentSystemId = 1,
        npcs = {
            places = {
                docks = {
                    { key = "1:1", label = "Cap Hub 1", entity = st1, faction = "test_polity" },
                    { key = "1:2", label = "Cap Hub 2", entity = st2, faction = "test_polity" },
                },
            },
        },
    }) --[[@as Meridian]]

    -- Buy majority in station 1 and set high synthetic values on 2 stakes to trigger global cap
    local ok1 = StationEquity:buy(game, "1:1", "Cap Hub 1", 60)
    local ok2 = StationEquity:buy(game, "1:2", "Cap Hub 2", 60)
    check(ok1 and ok2, "bought majority stakes in two stations")
    check(StationEquity:isMajority("1:1") and StationEquity:majoritiesIn(1) == 2,
        "majority ownership benefits preserved")

    -- Create huge offscreen stakes to guarantee raw hourly dividends exceed maxDividendsPerHour
    StationEquity.stakes["9:1"] = { shares = 100, systemId = 1, label = "Mega 1", value = 5e7, paid = 1e6, earned = 0 }
    StationEquity.stakes["9:2"] = { shares = 100, systemId = 1, label = "Mega 2", value = 5e7, paid = 1e6, earned = 0 }

    local h1, capped1 = StationEquity:hourlyDividend(game, "9:1")
    local h2, capped2 = StationEquity:hourlyDividend(game, "9:2")
    local cap = Config.game.equity.maxDividendsPerHour
    check(capped1 and capped2, "hourlyDividend flags portfolio cap when exceeded")
    check(h1 + h2 <= cap + 1,
        string.format("hourlyDividend sum bounded by maxDividendsPerHour (%.1f <= %d)", h1 + h2, cap))

    local beforeBal = PlayerWallet:get()
    local ticksPerHour = math.floor(3600 / Config.game.equity.dividendEvery)
    for _ = 1, ticksPerHour do
        StationEquity:update(game, Config.game.equity.dividendEvery)
    end
    local earnedHour = PlayerWallet:get() - beforeBal
    check(earnedHour > 0 and earnedHour <= cap,
        string.format("StationEquity:update 1h payout bounded by maxDividendsPerHour (%d <= %d)", earnedHour, cap))
end

print(string.format("\ntest-outpost-and-equity-economy: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
