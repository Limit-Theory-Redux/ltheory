#!/usr/bin/env luajit
-- Headless domain test suite: Empire Logistics, Player Forces, Ship Insurance,
-- Academy, and Profession Tracks.
--
-- Covers:
--   - Modules.Economy.Managers.Logistics (foremen, learned demand, kit & standing orders,
--     quartermaster auto-buy vs approval queue, approve/deny, snapshot/restore)
--   - Modules.Economy.Managers.PlayerForces (hire, order validation, homedAt/inSystem,
--     wages & unpaid dismissal, remove, snapshot/restore)
--   - Modules.Economy.Managers.ShipInsurance (quote, buy, duplicate & low-funds refusal,
--     claim, snapshot/restore)
--   - Modules.Progression.Academy (chapter gating, note, noteBought/sold, claimTask,
--     claimChapter, graduate, snapshot/restore)
--   - Modules.Progression.ProfessionTracks (addXp, rank-up, multiplier, discountMultiplier,
--     all, save/restore)
--
-- Run from repo root: luajit tools/tests/test-empire-logistics-and-progression.lua

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-empire%-logistics%-and%-progression%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

local HeadlessEnv = require("lib.headless_env")

local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
require("Shared.Definitions.ProductionDefs")
local Hulls = require("Shared.Registries.Hulls")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local SovereignResearch = require("Modules.NPC.SovereignResearch")
local Logistics = require("Modules.Economy.Managers.Logistics")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local ShipInsurance = require("Modules.Economy.Managers.ShipInsurance")
local Academy = require("Modules.Progression.Academy")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")

local passed, failed = 0, 0
---@param cond boolean
---@param name string
local function check(cond, name)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("  FAIL: " .. name .. "\n")
    end
end

---@param name string
---@param fn fun()
local function suite(name, fn)
    io.write(string.format("\n=== %s ===\n", name))
    fn()
end

-- Deterministic RNG seed for any randomized drops (e.g., Academy blueprintRuns)
local rng = HeadlessEnv.createRNG(20260401)
math.randomseed(rng:getInt(1, 1000000))

--- Helper: create a mock outpost station in PlayerStations and return its key.
---@param id integer
---@param kind string
---@param systemId integer
---@return string
local function createOutpost(id, kind, systemId)
    PlayerStations.stations[id] = {
        id = id,
        kind = kind,
        name = "Outpost " .. tostring(id),
        systemId = systemId,
        anchorId = "o:" .. tostring(systemId) .. ":" .. tostring(id),
        position = { x = 0, y = 0, z = 0 },
        income = { taxes = 0, sales = 0, purchases = 0 },
    }
    if PlayerStations.nextId <= id then
        PlayerStations.nextId = id + 1
    end
    return PlayerStations.keyOf(id)
end

--- Helper: find an outpost kind that supports at least one automatable recipe
--- and optionally a kit (non-automatable) recipe.
---@return string kind, ProductionDefinition|nil autoRecipe, ProductionDefinition|nil kitRecipe
local function findOutpostRecipes()
    local bestKind = "factory"
    ---@type ProductionDefinition|nil
    local bestAuto = nil
    ---@type ProductionDefinition|nil
    local bestKit = nil
    for kindName in pairs(Config.game.outposts.kinds) do
        local key = createOutpost(99, kindName, 1)
        ---@type ProductionDefinition|nil
        local foundAuto = nil
        ---@type ProductionDefinition|nil
        local foundKit = nil
        for _, recipe in ipairs(PlayerStations:recipes(key)) do
            if Logistics.automatable(recipe) then
                if not foundAuto and #recipe.inputs > 0 and #recipe.outputs > 0 then
                    foundAuto = recipe
                end
            else
                if not foundKit and #recipe.inputs > 0 and #recipe.outputs > 0 then
                    foundKit = recipe
                end
            end
        end
        PlayerStations.stations[99] = nil
        if foundAuto and foundKit then
            return kindName, foundAuto, foundKit
        end
        if foundAuto and not bestAuto then
            bestKind, bestAuto = kindName, foundAuto
        end
    end
    return bestKind, bestAuto, bestKit
end

-- ============================================================================
-- 1. Logistics
-- ============================================================================
suite("Logistics: foremen, demand, orders, quartermaster, approvals, save", function()
    PlayerWallet:reset()
    PlayerStations:reset()
    PlayerFactories:reset()
    SovereignResearch:reset()
    Logistics:reset()
    Logistics.liveMarket = nil
    Logistics.liveSystemId = 1
    Logistics.galaxy = nil

    local kindName, autoRecipe, kitRecipe = findOutpostRecipes()
    check(autoRecipe ~= nil, "found at least one automatable recipe for outpost kind " .. kindName)
    if not autoRecipe then return end

    local key = createOutpost(1, kindName, 1)
    PlayerWallet:add(500000, "test seed")

    -- Hiring before Logistics Office research is rejected
    local okLocked, reasonLocked = Logistics:hire(key)
    check(not okLocked and reasonLocked ~= nil, "foreman hire rejected before Logistics Office research")

    -- Unlock Logistics Office
    SovereignResearch.done["logistics"] = true
    check(Logistics.unlocked(), "Logistics unlocked after SovereignResearch.done.logistics")

    local hired, hireErr = Logistics:hire(key)
    check(hired and hireErr == nil, "foreman hired successfully once unlocked")
    check(Logistics:at(key).foremen == 1, "station foreman count incremented to 1")
    check(Logistics:foremanLines(key) > 0, "foremanLines > 0 after hiring")

    -- Learned use + demand propagation: record use of autoRecipe and tick past planEvery
    local targetItemId = autoRecipe.outputs[1].item.id
    local inputEntry = autoRecipe.inputs[1]
    local okStock = Logistics:order(key, "stock", targetItemId, 4)
    check(okStock, "standing stock order placed for automatable output")
    check(Logistics:target(key, targetItemId) >= 4, "target reflects standing stock order floor")

    -- Empty hangar: planning should pull shortfall to inputs and record wants
    Logistics:used(key, autoRecipe)
    ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
    local events = {}
    Logistics:tick(key, Config.game.logistics.planEvery + 1, events)
    local rec = Logistics:at(key)
    local pulledInput = (rec.pulled[inputEntry.item.id] or 0) > 0 or (rec.wants[inputEntry.item.id] or 0) > 0
    check(pulledInput, "plan propagates shortfall of output back to input demand")

    -- Kit order (if this outpost kind builds a kit) or another hullworks outpost
    local kitKey = key
    if not kitRecipe then
        for kName in pairs(Config.game.outposts.kinds) do
            local tmpKey = createOutpost(2, kName, 1)
            for _, r in ipairs(PlayerStations:recipes(tmpKey)) do
                if not Logistics.automatable(r) and #r.inputs > 0 and #r.outputs > 0 then
                    kitRecipe = r
                    kitKey = tmpKey
                    break
                end
            end
            if kitRecipe then break end
            PlayerStations.stations[2] = nil
        end
    end
    check(kitRecipe ~= nil, "found a kit recipe on an outpost kind")
    if kitRecipe then
        local kitItemId = kitRecipe.outputs[1].item.id
        local okKit = Logistics:order(kitKey, "kit", kitItemId, 1)
        check(okKit, "kit order placed on outpost")
        local orders = Logistics:at(kitKey).orders
        local kitOrder = orders[#orders]
        local readyBefore, shortItem, missingCount = Logistics:kitStatus(kitKey, kitOrder)
        check(not readyBefore and shortItem ~= nil and (missingCount or 0) > 0,
            "kitStatus reports not ready with missing input before stocking")

        -- Stock all kit inputs in hangar
        local kitHangar = PlayerFactories:hangar(kitKey)
        for _, entry in ipairs(kitRecipe.inputs) do
            kitHangar:add(entry.item.id, entry.count)
        end
        local readyAfter = Logistics:kitStatus(kitKey, kitOrder)
        check(readyAfter, "kitStatus reports ready once all kit inputs are in hangar")

        local canceled = Logistics:cancel(kitKey, kitOrder.id)
        check(canceled, "Logistics:cancel removes kit order")
    end

    -- Quartermaster: auto-buy under threshold vs approval queue over threshold
    local qmHired, qmErr = Logistics:hireQuartermaster(key)
    check(qmHired and qmErr == nil, "Quartermaster hired for station network")
    check(Logistics:quartermasterOf(key) == key, "quartermasterOf resolves hired station")

    local cheapItemId = inputEntry.item.id
    -- Pick a second item for expensive approval test (any ore/raw item not made here)
    local dearItemId = cheapItemId
    for _, def in pairs(Items.byName) do
        if def.id ~= cheapItemId and (def.group == "Ore" or def.group == "Raw Materials") then
            dearItemId = def.id
            break
        end
    end

    ---@type table<integer, { ask: integer, units: integer }>
    local mockOffers = {
        [cheapItemId] = { ask = 50, units = 100 },
        [dearItemId] = { ask = 5000, units = 100 },
    }
    local mockDock = {}
    ---@cast mockDock StationDock
    Logistics.liveMarket = {
        quote = function(systemId, itemId)
            if systemId ~= 1 then return nil end
            local o = mockOffers[itemId]
            if not o or o.units <= 0 then return {} end
            return { { ask = o.ask, units = o.units, dock = mockDock } }
        end,
        buyAt = function(_dock, itemId, units, maxPrice)
            local o = mockOffers[itemId]
            if not o or o.units <= 0 or o.ask > maxPrice then return 0, 0 end
            local take = math.min(units, o.units)
            o.units = o.units - take
            return take, take * o.ask
        end,
        sell = function(_systemId, _itemId, _units, _minPrice) return 0, 0 end,
        bid = function(_systemId, _itemId) return nil end,
    }

    Logistics:setThreshold(key, 1000)
    local stationRec = Logistics:at(key)
    stationRec.wants = { [cheapItemId] = 5, [dearItemId] = 2 }
    stationRec.shortFor = {}
    stationRec.approvals = {}
    stationRec.denied = {}

    local hangar = PlayerFactories:hangar(key)
    local cheapBefore = hangar:count(cheapItemId)
    local walletBefore = PlayerWallet:get()
    ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
    local supplyEvents = {}
    local grace = Config.game.logistics.quartermaster.grace
    Logistics:supply(key, grace + 1, supplyEvents)

    -- Cheap buy (5 * 50 = 250 <= 1000) executed automatically
    check(hangar:count(cheapItemId) == cheapBefore + 5, "Quartermaster auto-bought cheap item under threshold")
    check(PlayerWallet:get() == walletBefore - 250, "wallet deducted exact cost of auto-buy")

    -- Dear buy (2 * 5000 = 10000 > 1000) queued in approvals with STALLED alert
    check(#stationRec.approvals == 1, "expensive buy queued in approvals list")
    check(stationRec.approvals[1].itemId == dearItemId and stationRec.approvals[1].cost == 10000,
        "approval entry records itemId and landed cost")
    local hasStalled = false
    for _, ev in ipairs(supplyEvents) do
        if ev.alert == "STALLED" then hasStalled = true end
    end
    check(hasStalled, "supply emitted STALLED alert for over-threshold buy")

    -- Approve the queued buy
    local approvalId = stationRec.approvals[1].id
    local dearBefore = hangar:count(dearItemId)
    local approved, approveErr = Logistics:approve(key, approvalId)
    check(approved and approveErr == nil, "Logistics:approve executes queued purchase")
    check(hangar:count(dearItemId) == dearBefore + 2, "approved goods delivered to hangar")
    check(#stationRec.approvals == 0, "approved entry removed from approvals list")

    -- Queue again and deny
    stationRec.wants = { [dearItemId] = 2 }
    Logistics:supply(key, grace + 1, {})
    check(#stationRec.approvals == 1, "second expensive ask queued for deny test")
    Logistics:deny(key, stationRec.approvals[1].id)
    check(#stationRec.approvals == 0, "Logistics:deny removes ask from approvals")
    check((stationRec.denied[dearItemId] or 0) > 0, "Logistics:deny sets cooldown timer for item")

    -- Snapshot / restore round-trip
    local snap = Logistics:snapshot()
    Logistics:reset()
    check(Logistics.stations[key] == nil, "Logistics:reset clears station records")
    Logistics:restore(snap)
    local restored = Logistics.stations[key]
    check(restored ~= nil and restored.foremen == 1 and restored.quartermaster == true,
        "Logistics:restore recovers foremen and quartermaster state")
    check(restored ~= nil and restored.threshold == 1000, "Logistics:restore recovers threshold")

    Logistics.liveMarket = nil
end)

-- ============================================================================
-- 2. PlayerForces
-- ============================================================================
suite("PlayerForces: hire, orders, queries, wages, dismissal, save", function()
    PlayerWallet:reset()
    PlayerForces:reset()
    PlayerWallet:add(200000, "test seed")

    local homeA = "p:1"
    local homeB = "p:2"

    -- Order validation & defaults
    check(PlayerForces.defaultOrder(PlayerForces.Kind.Mercenary) == PlayerForces.Order.Guard,
        "mercenary default order is Guard")
    check(PlayerForces.defaultOrder(PlayerForces.Kind.Miner) == PlayerForces.Order.Deposit,
        "miner default order is Deposit")
    check(PlayerForces.defaultOrder(PlayerForces.Kind.Trader) == PlayerForces.Order.Sell,
        "trader default order is Sell")
    check(PlayerForces.validOrder(PlayerForces.Kind.Mercenary, PlayerForces.Order.Escort),
        "Escort is valid for Mercenary")
    check(not PlayerForces.validOrder(PlayerForces.Kind.Miner, PlayerForces.Order.Escort),
        "Escort is invalid for Miner")
    check(PlayerForces.validOrder(PlayerForces.Kind.Worker, PlayerForces.Order.Work),
        "Work is valid for Worker")

    -- Hire units across systems & homes
    local balanceBefore = PlayerWallet:get()
    local merc, mercErr = PlayerForces:hire(PlayerForces.Kind.Mercenary, 1, homeA, 0)
    check(merc ~= nil and mercErr == nil, "hired mercenary unit")
    check(PlayerWallet:get() < balanceBefore, "hiring deducted hire fee from wallet")

    local miner, minerErr = PlayerForces:hire(PlayerForces.Kind.Miner, 1, homeA, 0)
    check(miner ~= nil and minerErr == nil, "hired miner unit")

    local trader, traderErr = PlayerForces:hire(PlayerForces.Kind.Trader, 2, homeB, 0)
    check(trader ~= nil and traderErr == nil, "hired trader unit in system 2")

    check(#PlayerForces:homedAt(homeA) == 2, "homedAt(homeA) returns 2 units")
    check(#PlayerForces:inSystem(1) == 2, "inSystem(1) returns 2 units")
    check(#PlayerForces:inSystem(2) == 1, "inSystem(2) returns 1 unit")
    check(PlayerForces:room(homeA) == PlayerForces.maxPerBase() - 2, "room() decrements per hired unit")

    -- setOrder accepts valid and rejects invalid
    if merc and miner then
        check(PlayerForces:setOrder(merc.id, PlayerForces.Order.Escort), "setOrder accepts Escort for merc")
        check(#PlayerForces:escorts() == 1, "escorts() returns merc assigned to Escort")
        check(not PlayerForces:setOrder(miner.id, PlayerForces.Order.Guard), "setOrder rejects Guard for miner")
        check(PlayerForces:setOrder(miner.id, PlayerForces.Order.Sell), "setOrder accepts Sell for miner")
    end

    -- Wages paid when funded
    local bill = PlayerForces:wageBill()
    check(bill > 0, "wageBill is positive with hired crew")
    local walletPreWage = PlayerWallet:get()
    local wageEvents, leftPaid = PlayerForces:payWages(3600)
    check(#leftPaid == 0 and #wageEvents == 0, "payWages keeps all units when wallet can cover wages")
    check(PlayerWallet:get() < walletPreWage, "payWages deducts wages from wallet")

    -- Wages unpaid -> units leave service
    local curBal = PlayerWallet:get()
    if curBal > 0 then PlayerWallet:remove(curBal, "drain") end
    local unpaidEvents, leftUnpaid = PlayerForces:payWages(7200)
    check(#leftUnpaid > 0, "payWages dismisses unpaid units when wallet is empty")
    check(#unpaidEvents > 0, "payWages reports departure events for unpaid units")
    check(#PlayerForces:all() == 0, "all unpaid units removed from roster")

    -- Snapshot / restore and remove
    PlayerWallet:add(100000, "rehire")
    local u1 = PlayerForces:hire(PlayerForces.Kind.Miner, 1, homeA, 7200)
    check(u1 ~= nil, "rehired miner for snapshot test")
    local snap = PlayerForces:snapshot()
    PlayerForces:reset()
    check(#PlayerForces:all() == 0, "PlayerForces:reset empties roster")
    PlayerForces:restore(snap)
    check(#PlayerForces:all() == 1, "PlayerForces:restore restores saved unit")
    if u1 then
        PlayerForces:remove(u1.id)
        check(PlayerForces:get(u1.id) == nil, "PlayerForces:remove deletes unit")
    end
end)

-- ============================================================================
-- 3. ShipInsurance
-- ============================================================================
suite("ShipInsurance: quote, buy, refusal guards, claim, save", function()
    PlayerWallet:reset()
    ShipInsurance:reset()

    local allHulls = Hulls:getAll()
    local hullId = allHulls[1] and allHulls[1].id or 1
    local ship = { id = 101, hullId = hullId }
    ---@cast ship PlayerShip

    local cost, tier = ShipInsurance:quote(ship, "hull")
    check(cost >= 250 and tier ~= nil and tier.id == "hull", "quote returns valid hull cover cost and tier")

    -- Refuses when wallet has insufficient credits
    local okLow, errLow = ShipInsurance:buy(ship, "hull")
    check(not okLow and errLow == "not enough credits", "buy refuses when wallet lacks credits")

    -- Refuses unknown tier
    PlayerWallet:add(cost * 5, "insurance funds")
    local okBad, errBad = ShipInsurance:buy(ship, "nonexistent")
    check(not okBad and errBad == "unknown cover", "buy refuses unknown tier")

    -- Succeeds when funded
    local balBefore = PlayerWallet:get()
    local okBuy, errBuy = ShipInsurance:buy(ship, "hull")
    check(okBuy and errBuy == nil, "buy succeeds when funded")
    check(PlayerWallet:get() == balBefore - cost, "buy deducts exact quoted cost")
    check(ShipInsurance:policyFor(ship.id) ~= nil, "policyFor returns active policy")

    -- Refuses duplicate cover
    local okDup, errDup = ShipInsurance:buy(ship, "hull")
    check(not okDup and errDup == "already covered", "buy refuses duplicate cover on same ship")

    -- Snapshot / restore preserves policy
    local snap = ShipInsurance:snapshot()
    ShipInsurance:reset()
    check(ShipInsurance:policyFor(ship.id) == nil, "reset clears policies")
    ShipInsurance:restore(snap)
    check(ShipInsurance:policyFor(ship.id) ~= nil, "restore recovers active policy")

    -- Claim consumes policy and returns hullId
    local claimedHull = ShipInsurance:claim(ship)
    check(claimedHull == hullId, "claim returns insured ship's hullId")
    check(ShipInsurance:policyFor(ship.id) == nil, "claim consumes policy")
    check(ShipInsurance:claim(ship) == nil, "second claim on same ship returns nil")
end)

-- ============================================================================
-- 4. Academy
-- ============================================================================
suite("Academy: chapter gating, events, trade tracking, claims, graduation, save", function()
    PlayerWallet:reset()
    PlayerFactories:reset()
    PlayerBlueprints:reset()
    Academy:reset()

    local alerts = 0
    local mockDockAcad = { key = "1:1" }
    ---@cast mockDockAcad StationDock
    local mockGame = {
        docked = mockDockAcad,
        notify = true,
        alert = function(_self, _tag, _msg, _color)
            alerts = alerts + 1
        end,
        logMessage = function(_self, _msg, _color) end,
    }
    ---@cast mockGame Meridian
    HeadlessEnv.setGlobal("Meridian", mockGame)

    local chapters = Academy.chapters()
    check(#chapters >= 2, "Academy has at least 2 chapters configured")
    local ch1 = chapters[1]
    local ch2 = chapters[2]

    -- Chapter 1 is open; Chapter 2 is locked initially
    check(Academy:isOpen(ch1), "Chapter 1 is open at start")
    check(not Academy:isOpen(ch2), "Chapter 2 is locked until Chapter 1 is claimed")

    -- Events for locked chapter do not progress
    local ch2Task = ch2.tasks[1]
    Academy:note(ch2Task.event, ch2Task.goal)
    local ch2Prog = Academy:taskState(ch2Task)
    check(ch2Prog == 0, "Academy:note ignores events for locked chapters")

    -- Complete and claim every task in Chapter 1
    for _, task in ipairs(ch1.tasks) do
        Academy:note(task.event, task.goal)
        local count, done, claimed = Academy:taskState(task)
        check(count == task.goal and done and not claimed, "Ch1 task '" .. task.id .. "' reaches done state")
        local okClaim, errClaim = Academy:claimTask(mockGame, task.id)
        check(okClaim and errClaim == nil, "Ch1 task '" .. task.id .. "' claimed")
    end
    check(alerts > 0, "completing Academy tasks fired alert notifications")
    check(Academy:chapterDone(ch1), "Chapter 1 marked done after all tasks claimed")

    local okCh1, errCh1 = Academy:claimChapter(mockGame, ch1.id)
    check(okCh1 and errCh1 == nil, "Chapter 1 reward claimed")
    check(Academy:isOpen(ch2), "claiming Chapter 1 unlocks Chapter 2")

    -- Test noteBought + sold (ore + inter-system trade)
    local oreItemId = nil
    for _, def in pairs(Items.byName) do
        if def.group == "Ore" or def.group == "Raw Materials" then
            oreItemId = def.id
            break
        end
    end
    if oreItemId then
        Academy:noteBought(oreItemId, 1)
        Academy:sold(oreItemId, 2)
        check(Academy.bought[oreItemId] == nil, "inter-system sale consumes bought tracking entry")
    end

    -- Snapshot / restore mid-progression
    local snap = Academy:snapshot()
    Academy:reset()
    check(not Academy:isOpen(ch2), "Academy:reset relocks Chapter 2")
    Academy:restore(snap)
    check(Academy:isOpen(ch2), "Academy:restore preserves Chapter 1 claim and Chapter 2 unlock")

    -- Complete all remaining chapters and test graduation
    for i = 2, #chapters do
        local ch = chapters[i]
        for _, task in ipairs(ch.tasks) do
            Academy:note(task.event, task.goal)
            local okT = Academy:claimTask(mockGame, task.id)
            check(okT, "claimed task '" .. task.id .. "' in chapter " .. ch.id)
        end
        local okC = Academy:claimChapter(mockGame, ch.id)
        check(okC, "claimed chapter reward for " .. ch.id)
    end

    check(Academy:canGraduate(), "canGraduate() is true after all chapters are claimed")
    local gradHulls = Academy.graduationHulls()
    check(#gradHulls > 0, "graduationHulls lists available hulls")
    local pickName = gradHulls[1].hull
    local okGrad, errGrad = Academy:graduate(mockGame, pickName)
    check(okGrad and errGrad == nil, "Academy:graduate succeeds for " .. pickName)
    check(Academy:finished() and Academy.graduated == pickName, "Academy marked finished with chosen hull")
    check(not Academy:canGraduate(), "canGraduate() is false after graduating")
end)

-- ============================================================================
-- 5. ProfessionTracks
-- ============================================================================
suite("ProfessionTracks: addXp, rank-up, multipliers, all, save/restore", function()
    ProfessionTracks:reset()

    local allTracks = ProfessionTracks:all()
    check(#allTracks > 0, "ProfessionTracks:all() returns configured tracks")
    local trackId = allTracks[1].id

    local rank0, title0, xp0, nextXp0 = ProfessionTracks:status(trackId)
    check(rank0 == 1 and title0 == "Novice" and xp0 == 0 and nextXp0 ~= nil,
        "initial profession status is Rank 1 Novice with 0 XP")
    check(ProfessionTracks:multiplier(trackId) == 1.0, "initial multiplier is 1.0")
    check(ProfessionTracks:discountMultiplier(trackId) == 1.0, "initial discountMultiplier is 1.0")

    local rankAlerts = 0
    local mockGame = {
        notify = true,
        alert = function(_self, _tag, _msg, _color)
            rankAlerts = rankAlerts + 1
        end,
    }
    ---@cast mockGame Meridian

    -- Award enough XP to cross Rank 2 threshold
    ProfessionTracks:addXp(trackId, (nextXp0 or 100) + 10, mockGame)
    local rank1, title1, xp1 = ProfessionTracks:status(trackId)
    check(rank1 >= 2 and title1 ~= "Novice" and xp1 >= (nextXp0 or 100),
        "addXp advances track to Rank 2+ (" .. title1 .. ")")
    check(rankAlerts == 1, "rank-up fires alert on game")
    check(ProfessionTracks:multiplier(trackId) > 1.0, "multiplier increases after rank-up")
    check(ProfessionTracks:discountMultiplier(trackId) < 1.0, "discountMultiplier decreases after rank-up")

    -- Save / restore round-trip
    local saved = ProfessionTracks:save()
    ProfessionTracks:reset()
    local resetRank = ProfessionTracks:status(trackId)
    check(resetRank == 1, "ProfessionTracks:reset restores Rank 1")
    ProfessionTracks:restore(saved)
    local restoredRank, _, restoredXp = ProfessionTracks:status(trackId)
    check(restoredRank == rank1 and restoredXp == xp1, "ProfessionTracks:restore preserves rank and XP")
end)

-- Summary
io.write(string.format("\n========================================\n"))
io.write(string.format("Empire Logistics & Progression Tests: %d passed, %d failed\n", passed, failed))
io.write(string.format("========================================\n"))
os.exit(failed == 0 and 0 or 1)
