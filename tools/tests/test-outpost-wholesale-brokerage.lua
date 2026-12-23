--[[----------------------------------------------------------------------------
  test-outpost-wholesale-brokerage.lua

  Verifies:
    1. Wholesale export pricing stays below equilibrium and local shortage bids
    2. Per-system and global wholesale export rate limits & galaxy depth scaling
    3. Regional input brokerage for both outposts and rented factory lines
       (transit spread, courier travel delay, rate limits)
    4. Concealed hideouts (isHideout = true) excluded from wholesale & brokerage
    5. Rolling activity window & throughput-linked export brokerage rebates
       (no flat perActiveLineHour subsidy for idle stations)
    6. Save/load serialization preserves pending wholesale shipments and
       brokerage orders for both outposts and rented factory hangars

  Run:
      luajit tools/tests/test-outpost-wholesale-brokerage.lua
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
HeadlessEconomy.setup({ repoRoot = repoRoot })

local Items = require("Shared.Registries.Items")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local Logistics = require("Modules.Economy.Managers.Logistics")

MarketSystem:setPlayerAccess({
    cargo = function() return PlayerCargo:get() end,
    hangar = function(key) return PlayerFactories:hangar(key) end,
})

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
---@param sysId integer|nil
---@return OutpostAnchor
local function makeAnchor(idx, sysId)
    return ({
        id = string.format("o:%d:%d", sysId or 1, idx),
        kind = "orbit",
        position = { x = idx * 100, y = 0, z = 0 },
    }) --[[@as OutpostAnchor]]
end

---@return ItemDefinition
local function findFinishedItem()
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def and def.group ~= "Waste" and (def.startEquilibriumPrice or 0) >= 500 then
            return def
        end
    end
    return assert(Items:getDefinition(1))
end

local testItem = findFinishedItem()
local basePrice = testItem.startEquilibriumPrice or Config.game.trade.defaultPrice

--------------------------------------------------------------------------------
print("Test 1: Wholesale export pricing stays below equilibrium and local shortage bids")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    Logistics:reset()
    MarketSystem:resetParked()
    MarketSystem:resetWholesale(1)

    local outpost = assert(PlayerStations:deploy("manufacturing", 1, makeAnchor(1, 1), "Alpha"))
    local key = PlayerStations.keyOf(outpost.id)

    local qEq = MarketSystem:wholesaleQuote(key, testItem.id, 1, nil, 1)
    check(qEq ~= nil and qEq.price < basePrice,
        string.format("wholesale price (%d) < equilibrium base (%d)", qEq and qEq.price or -1, basePrice))

    local shortageBid = math.floor(basePrice * 1.45)
    local qShort = MarketSystem:wholesaleQuote(key, testItem.id, 1, shortageBid, 1)
    local bidCeiling = math.floor(shortageBid * Config.game.outposts.wholesale.maxLocalBidShare)
    check(qShort ~= nil and qShort.price < shortageBid and qShort.price <= bidCeiling,
        string.format("wholesale price (%d) strictly below local shortage bid (%d)",
            qShort and qShort.price or -1, shortageBid))
end

--------------------------------------------------------------------------------
print("Test 2: Per-system and global wholesale rate limits & galaxy depth scaling")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    Logistics:reset()
    MarketSystem:resetWholesale(1)

    local outpost = assert(PlayerStations:deploy("refinery", 1, makeAnchor(1, 1), "Alpha"))
    local key = PlayerStations.keyOf(outpost.id)
    local hangar = PlayerFactories:hangar(key)
    hangar:setCapacity(nil)
    hangar:add(testItem.id, 5000)

    local q1 = assert(MarketSystem:wholesaleQuote(key, testItem.id, 1, nil, 1))
    local exported, net, queued = MarketSystem:wholesaleExport(key, testItem.id, 5000, 1, { galaxySystems = 1 })
    check(exported > 0 and exported <= q1.maxUnits and net > 0 and queued,
        string.format("first wholesale export bounded by per-system cap (%d <= %d units)", exported, q1.maxUnits))

    -- Immediately attempting another export should be capped at 0
    local exported2 = MarketSystem:wholesaleExport(key, testItem.id, 5000, 1, { galaxySystems = 1 })
    check(exported2 == 0, string.format("exhausted per-system wholesale cap blocks immediate repeat (%d == 0)", exported2))

    -- Advancing time refills budget
    MarketSystem:tickWholesale(600, 1)
    local qRefilled = assert(MarketSystem:wholesaleQuote(key, testItem.id, 1, nil, 1))
    check(qRefilled.maxUnits > 0,
        string.format("tickWholesale refills system wholesale budget (%d units)", qRefilled.maxUnits))

    -- Scaling with galaxy depth increases available capacity
    MarketSystem:resetWholesale(1)
    local qDepth1 = assert(MarketSystem:wholesaleQuote(key, testItem.id, 1, nil, 1))
    MarketSystem:resetWholesale(5)
    local qDepth5 = assert(MarketSystem:wholesaleQuote(key, testItem.id, 1, nil, 5))
    check(qDepth5.budget > qDepth1.budget,
        string.format("galaxy depth 5 budget (%.0f) > depth 1 budget (%.0f)", qDepth5.budget, qDepth1.budget))
end

--------------------------------------------------------------------------------
print("Test 3: Regional input brokerage for outposts and rented factory lines")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    Logistics:reset()
    Logistics:resetBrokerage(1)
    PlayerWallet.balance = 500000

    local rentedKey = "1:1"
    local okOpt = Logistics:setInputBrokerage(rentedKey, true)
    check(okOpt, "rented factory hangar opts into regional input brokerage")

    local bq = assert(Logistics:brokerageQuote(rentedKey, testItem.id, 1, 1))
    check(bq.price > basePrice,
        string.format("brokerage unit price (%d) includes transit spread over base (%d)", bq.price, basePrice))
    check(bq.eta > 0, string.format("brokerage enforces positive courier delay (%.0fs)", bq.eta))

    local ordered, cost = Logistics:orderBrokerageInput(rentedKey, testItem.id, 4, 1, 1, nil)
    check(ordered == 4 and cost == 4 * bq.price,
        string.format("ordered 4 brokered inputs for %d cr", cost))

    local hangar = PlayerFactories:hangar(rentedKey)
    check(hangar:count(testItem.id) == 0, "brokered inputs do not arrive instantaneously")
    check(Logistics:inboundUnits(rentedKey, testItem.id) == 4, "inboundUnits tracks 4 units in transit")

    -- Partial tick: still in transit
    ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
    local events = {}
    Logistics:deliver(rentedKey, bq.eta * 0.5, events)
    check(hangar:count(testItem.id) == 0, "brokered inputs still in transit before ETA elapses")

    -- Complete courier transit
    Logistics:deliver(rentedKey, bq.eta, events)
    check(hangar:count(testItem.id) == 4,
        string.format("brokered inputs delivered to hangar after ETA (%d == 4)", hangar:count(testItem.id)))
    check(Logistics:inboundUnits(rentedKey, testItem.id) == 0, "inbound queue cleared after delivery")
end

--------------------------------------------------------------------------------
print("Test 4: Concealed hideouts excluded from wholesale exports and regional brokerage")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    Logistics:reset()
    MarketSystem:resetWholesale(1)
    PlayerWallet.balance = 500000

    local hideout = assert(PlayerStations:deploy("hideout", 1, makeAnchor(1, 1), "Shadow"))
    local hKey = PlayerStations.keyOf(hideout.id)
    local hangar = PlayerFactories:hangar(hKey)
    hangar:add(testItem.id, 20)

    check(not MarketSystem:isPublicWholesaleEligible(hKey), "hideout excluded from public wholesale eligibility")
    check(MarketSystem:wholesaleQuote(hKey, testItem.id, 1, nil, 1) == nil, "hideout gets nil wholesaleQuote")
    local wUnits, wCredits = MarketSystem:wholesaleExport(hKey, testItem.id, 10, 1, { immediate = true })
    check(wUnits == 0 and wCredits == 0, "hideout wholesaleExport rejected (0 units, 0 credits)")

    check(not Logistics.canUsePublicNetwork(hKey), "hideout excluded from Logistics public network")
    local okBrok = Logistics:setInputBrokerage(hKey, true)
    check(not okBrok, "hideout rejected from opting into regional input brokerage")
    check(Logistics:brokerageQuote(hKey, testItem.id, 1, 1) == nil, "hideout gets nil brokerageQuote")

    PlayerStations:recordExport(hKey, 100000)
    local bonus = PlayerStations:updateEconomy(60)
    check(bonus == 0, string.format("hideout earns 0 export brokerage rebate (got %d)", bonus))
end

--------------------------------------------------------------------------------
print("Test 5: Rolling activity window & export rebates cover upkeep without flat subsidies")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    PlayerWallet.balance = 500000

    local mfg = assert(PlayerStations:deploy("manufacturing", 1, makeAnchor(1, 1), "Alpha"))
    local key = PlayerStations.keyOf(mfg.id)

    -- Single large export burst in minute 1 should pay rebates across multiple ticks (rolling window)
    PlayerStations:recordExport(key, 60000)
    local b1 = PlayerStations:updateEconomy(60)
    local b2 = PlayerStations:updateEconomy(60)
    local b3 = PlayerStations:updateEconomy(60)
    check(b1 > 0 and b2 > 0 and b3 > 0,
        string.format("rolling activity window smooths burst export across ticks (%d, %d, %d)", b1, b2, b3))

    -- Sustained industrial export throughput easily covers 800 cr/h manufacturing upkeep
    PlayerStations:reset()
    PlayerWallet.balance = 500000
    local mfg2 = assert(PlayerStations:deploy("manufacturing", 1, makeAnchor(1, 1), "Beta"))
    local key2 = PlayerStations.keyOf(mfg2.id)
    local hourBonus, hourUpkeep = 0, 0
    for _ = 1, 60 do
        PlayerStations:recordExport(key2, 1000) -- 60,000 cr/h wholesale exports
        local b, u = PlayerStations:updateEconomy(60)
        hourBonus = hourBonus + b
        hourUpkeep = hourUpkeep + u
    end
    check(hourBonus > hourUpkeep,
        string.format("manufacturing export rebates (%d) cover hourly upkeep (%d)", hourBonus, hourUpkeep))
    check(hourBonus <= Config.game.outposts.dockingBonus.maxPerOutpostHour.manufacturing + 60,
        string.format("manufacturing export rebates bounded by per-kind max (%d <= %d)",
            hourBonus, Config.game.outposts.dockingBonus.maxPerOutpostHour.manufacturing))
end

--------------------------------------------------------------------------------
print("Test 6: Save/load preserves pending wholesale shipments and brokerage orders")
--------------------------------------------------------------------------------
do
    PlayerStations:reset()
    PlayerFactories:reset()
    PlayerWallet:reset()
    Logistics:reset()
    MarketSystem:resetWholesale(2)
    PlayerWallet.balance = 500000

    local outpost = assert(PlayerStations:deploy("refinery", 2, makeAnchor(1, 2), "Gamma"))
    local outKey = PlayerStations.keyOf(outpost.id)
    local rentedKey = "2:1"

    Logistics:setInputBrokerage(outKey, true)
    Logistics:setInputBrokerage(rentedKey, true)

    local outHangar = PlayerFactories:hangar(outKey)
    outHangar:add(testItem.id, 10)
    local wUnits, wNet, wQueued = MarketSystem:wholesaleExport(outKey, testItem.id, 5, 2, { galaxySystems = 2 })
    check(wUnits == 5 and wNet > 0 and wQueued, "queued pending wholesale export shipment on outpost")

    local bUnits = Logistics:orderBrokerageInput(rentedKey, testItem.id, 3, 2, 2, nil)
    check(bUnits == 3, "queued pending brokerage inbound parcel on rented factory")

    local snap = Logistics:snapshot()
    Logistics:reset()
    check(Logistics:inboundUnits(rentedKey, testItem.id) == 0, "reset cleared in-memory inbound queue")
    Logistics:restore(snap)

    local outRec = Logistics.stations[outKey]
    local rentRec = Logistics.stations[rentedKey]
    check(outRec ~= nil and outRec.inputBrokerage == true and #outRec.outbound == 1,
        "outpost inputBrokerage and pending wholesale shipment restored")
    check(outRec ~= nil and outRec.outbound[1].wholesale == true and outRec.outbound[1].credits == wNet
        and outRec.outbound[1].systemId == 2,
        "restored wholesale shipment retains wholesale flag, credits, and systemId")
    check(rentRec ~= nil and rentRec.inputBrokerage == true and #rentRec.inbound == 1
        and rentRec.inbound[1].brokerage == true and rentRec.inbound[1].units == 3,
        "rented factory inputBrokerage and pending brokerage parcel restored without data loss")

    -- Verify restored shipments settle cleanly
    local walletBefore = PlayerWallet:get()
    ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
    local events = {}
    Logistics:deliver(outKey, 600, events)
    Logistics:deliver(rentedKey, 600, events)
    check(PlayerWallet:get() == walletBefore + wNet,
        string.format("restored wholesale shipment paid %d cr on delivery", wNet))
    check(PlayerFactories:hangar(rentedKey):count(testItem.id) == 3,
        "restored brokerage parcel delivered 3 units to rented factory hangar")
end

print(string.format("\ntest-outpost-wholesale-brokerage: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
