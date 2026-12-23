--[=[---------------------------------------------------------------------------
  test_tiered_contracts_and_cartographics.lua
  Headless LuaJIT verification for:
    - 5-tier contract ladder in res/data/missions.toml ([contracts.salvage],
      [contracts.survey], [[contracts.tiers]])
    - Hostility & FactionRanks gating, guaranteed Tier 1 availability
    - Tier credit/standing/merit scaling and snapshot/restore compatibility
    - Comms contract briefings, debriefs, and escort radio milestones
    - SystemSurveyLog per-faction turn-in, anomaly records, distance/rivalry
      appraisals, bulk sales, and multi-system survey expedition progression
    - Station tab bar 1920x1080 width budget with Cartographics included
-----------------------------------------------------------------------------]=]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test_tiered_contracts_and_cartographics%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({
    repoRoot = repoRoot,
    loadGameConfig = true,
    quietWarn = true,
})
require("Shared.Definitions")

local passed, failed = 0, 0
---@param cond boolean|integer|nil
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

-- Stub audio/progression side-effects that require full engine
package.loaded["Shared.Audio.ShipVoice"] = { play = function() end }
package.loaded["Shared.Audio.Sfx"] = { play = function() end, cue = function() end }
package.loaded["Modules.NPC.Influence"] = { contract = function() end }
package.loaded["Modules.Progression.Academy"] = { note = function() end }
package.loaded["Modules.Progression.ProfessionTracks"] = { addXp = function() end }
package.loaded["Modules.NPC.Renown"] = { job = function() end }
package.loaded["Modules.NPC.Infamy"] = { job = function() end }

local CommsData = require("Shared.Data.CommsData")
local Comms = require("Modules.NPC.Comms")
local Factions = require("Modules.NPC.Factions")
local Polities = require("Modules.NPC.Polities")
local Reputation = require("Modules.NPC.Reputation")
local FactionRanks = require("Modules.NPC.FactionRanks")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")

------------------------------------------------------------------------------
-- 1. Verify missions.toml contract tiers, salvage, and survey sections
------------------------------------------------------------------------------
local cc = Config.game.contracts
check(type(cc.tiers) == "table" and #cc.tiers == 5, "missions.toml defines 5 contract tiers")
check(cc.tiers[1].minRank == 0 and cc.tiers[1].minHostility == 0, "Tier 1 is unlocked at rank 0 / hostility 0")
check(cc.tiers[5].creditMult > cc.tiers[4].creditMult and cc.tiers[4].creditMult > cc.tiers[1].creditMult,
    "Tier credit multipliers increase monotonically")
check(cc.tiers[5].standing > cc.tiers[1].standing and cc.tiers[5].meritBonus > cc.tiers[1].meritBonus,
    "Tier standing and merit bonuses scale up")
check(cc.tiers[4].escortBoss == "pirateCruiser" and cc.tiers[5].escortBoss == "pirateCruiser",
    "High-tier escorts feature cruiser-class raider bosses")
check(type(cc.salvage) == "table" and cc.salvage.base == 2200 and cc.salvage.time == 2400,
    "[contracts.salvage] section loaded from missions.toml")
check(type(cc.survey) == "table" and type(cc.survey.cartographics) == "table",
    "[contracts.survey] and cartographics config loaded from missions.toml")

------------------------------------------------------------------------------
-- 2. Verify tier eligibility gating
------------------------------------------------------------------------------
local e0 = ContractBoard.eligibleTiers(0, 0)
check(#e0 == 1 and e0[1] == 1, "Zero hostility & rank 0 only unlocks Tier 1")
local eMid = ContractBoard.eligibleTiers(2, 1)
check(#eMid == 3 and eMid[3] == 3, "Hostility 2 & rank 1 unlocks Tiers 1-3")
local eHighLowRank = ContractBoard.eligibleTiers(5, 0)
check(#eHighLowRank == 2 and eHighLowRank[1] == 1 and eHighLowRank[2] == 2,
    "Hostility 5 with rank 0 still unlocks Tier 1 and Tier 2, gating Tier 3+ by rank")
local eMax = ContractBoard.eligibleTiers(4, 3)
check(#eMax == 5 and eMax[5] == 5, "Hostility 4 & rank 3 unlocks all 5 tiers")

------------------------------------------------------------------------------
-- 3. Set up mock galaxy, polities, and game state
------------------------------------------------------------------------------
Polities:reset()
Polities.list = {
    { id = "p1", kind = Factions.Security, name = "Vespera Concord", short = "Vespera", color = { 0.3, 0.7, 1.0 }, line = "bulwark" },
    { id = "p2", kind = Factions.Security, name = "Aurelian Directorate", short = "Aurelian", color = { 0.9, 0.7, 0.3 }, line = "lance" },
    { id = "p3", kind = Factions.Pirate,   name = "Crimson Fleet", short = "Crimson", color = { 1.0, 0.3, 0.3 }, line = "reaver" },
} --[[@as Polity[] ]]
for _, p in ipairs(Polities.list) do Polities.byId[p.id] = p end
Polities.hold = {
    [1] = { owner = "p1", shares = { p1 = 0.85, p3 = 0.15 } },
    [2] = { owner = "p1", shares = { p1 = 0.70, p3 = 0.30 } },
    [3] = { owner = "p2", shares = { p2 = 0.80, p3 = 0.20 } },
    [4] = { owner = "p3", shares = { p3 = 0.85, p1 = 0.15 } },
}
local mockHostility = { [1] = 0, [2] = 2, [3] = 3, [4] = 4 }
rawset(Polities, "hostilityOf", function(_, sysId) return mockHostility[sysId] or 0 end)
rawset(Polities, "ownerOf", function(_, sysId)
    local h = Polities.hold[sysId]
    return h and Polities.byId[h.owner] or nil
end)
rawset(Polities, "present", function(_, kind, sysId)
    if kind == Factions.Pirate then return Polities.byId.p3 end
    local owner = Polities:ownerOf(sysId or 1)
    if owner and owner.kind == kind then return owner end
    return Polities.byId.p1
end)

local galaxy = {
    systems = {
        [1] = { id = 1, name = "Solis",   links = { 1 } },
        [2] = { id = 2, name = "Kestrel", links = { 1, 2 } },
        [3] = { id = 3, name = "Vanguard", links = { 2, 3 } },
        [4] = { id = 4, name = "Nyx",     links = { 3 } },
    },
    links = {
        [1] = { a = 1, b = 2 },
        [2] = { a = 2, b = 3 },
        [3] = { a = 3, b = 4 },
    },
}

---@type { line: string, color: number[]|nil }[]
local logged = {}
---@type { text: string, color: number[]|nil }[]
local notifications = {}
local rawGame = {
    currentSystemId = 1,
    simTime = 100,
    galaxy = galaxy,
    npcs = {
        places = {
            docks = {
                { key = "st_1", label = "Solis Prime", faction = "p1", position = Position(0, 0, 0) },
                { key = "st_2", label = "Solis Dock",  faction = "p1", position = Position(10, 0, 0) },
            },
            gates = {
                { destination = galaxy.systems[2], position = Position(15, 0, 0) },
            },
        },
    },
    currentHostility = function(self)
        local h = mockHostility[self.currentSystemId] or 0
        return { name = h >= 3 and "Hostile" or "Secure" }, h
    end,
    logMessage = function(_, line, color)
        logged[#logged + 1] = { line = line, color = color }
    end,
    notify = function(_, text, color)
        notifications[#notifications + 1] = { text = text, color = color }
    end,
}
local game = rawGame --[[@as Meridian]]

------------------------------------------------------------------------------
-- 4. Verify ContractBoard:draw scaling, briefings, and finish rewards
------------------------------------------------------------------------------
ContractBoard:reset()
Reputation:reset()
FactionRanks:reset()
PlayerWallet:reset()

local dock = game.npcs.places.docks[1]
local escortT1 = ContractBoard:draw(game, dock, "escort", 1)
local escortT5 = ContractBoard:draw(game, dock, "escort", 5)
check(escortT1 ~= nil and escortT5 ~= nil, "Escort offers draw cleanly for Tier 1 and Tier 5")
assert(escortT1 and escortT5)
check(escortT5.reward > escortT1.reward * 5, "Tier 5 escort pays dramatically more than Tier 1")
check(escortT1.standing == 0.03 and escortT5.standing == 0.24, "Tier standing matches missions.toml")
check(escortT1.briefing ~= nil and #escortT1.briefing > 10 and not escortT1.briefing:find("{"),
    "Contract briefing formats cleanly with no unresolved tokens")

-- Test ContractBoard:finish applies tier standing and meritBonus
local repBefore = Reputation:get("p1")
local meritBefore = FactionRanks:meritOf("p1")
ContractBoard.contracts[#ContractBoard.contracts + 1] = escortT5
ContractBoard:finish(escortT5, true, "p1")
local repDelta = Reputation:get("p1") - repBefore
local meritDelta = FactionRanks:meritOf("p1") - meritBefore
check(math.abs(repDelta - 0.24) < 1e-4, string.format("Tier 5 finish grants +0.24 standing (got %.4f)", repDelta))
check(meritDelta == (8 + 18), string.format("Tier 5 escort grants base 8 + 18 bonus merit = 26 (got %d)", meritDelta))

------------------------------------------------------------------------------
-- 5. Verify Comms buckets and contract/escort radio emissions
------------------------------------------------------------------------------
Comms.reset()
CommsData.reload()
logged = {}
check(Comms.emitContractEvent(game, escortT5, "accept"), "emitContractEvent('accept') emits")
check(Comms.emitContractEvent(game, escortT5, "complete"), "emitContractEvent('complete') emits")
check(Comms.emitContractEvent(game, escortT5, "fail"), "emitContractEvent('fail') emits")
for _, ev in ipairs({ "departure", "waiting", "wave_start", "wave_boss_taunt", "wave_clear", "arrived", "lost" }) do
    game.simTime = game.simTime + 30
    local rawBoss = { label = "Crimson Cruiser", faction = "p3" }
    local ok = Comms.emitEscortComms(game, escortT5, ev, {
        wave = 2, totalWaves = 3, boss = rawBoss --[[@as NpcRecord]],
    })
    check(ok, "emitEscortComms('" .. ev .. "') emits")
end
for _, entry in ipairs(logged) do
    check(not entry.line:find("{"), "No unresolved tokens in emitted line: " .. entry.line)
end

------------------------------------------------------------------------------
-- 6. Verify SystemSurveyLog brokerage, anomaly tracking, and survey contracts
------------------------------------------------------------------------------
SystemSurveyLog:reset()
ContractBoard:reset()
PlayerWallet:reset()

-- Visit system 1 (local, p1), system 3 (2 jumps, rival p2), system 4 (3 jumps, pirate p3, hostile 4)
game.currentSystemId = 1
SystemSurveyLog:recordSystemVisit(game)
game.currentSystemId = 3
SystemSurveyLog:recordSystemVisit(game)
SystemSurveyLog:recordResource(3, 1, "ore", 10, game)
game.currentSystemId = 4
SystemSurveyLog:recordSystemVisit(game)
SystemSurveyLog:recordResource(4, 1, "ore", 5, game)
SystemSurveyLog:recordAnomaly(4, { key = "anom_4_1", destId = 1, destName = "Solis", destHostilityName = "Secure" }, game)
check(#SystemSurveyLog:anomaliesIn(4) == 1, "Anomaly recorded in SystemSurveyLog")

-- Dock back at system 1 (p1) and appraise systems 1, 3, and 4
game.currentSystemId = 1
local app1 = SystemSurveyLog:appraisal(game, 1, "p1")
local app3 = SystemSurveyLog:appraisal(game, 3, "p1")
local app4 = SystemSurveyLog:appraisal(game, 4, "p1")
check(app1 ~= nil and app3 ~= nil and app4 ~= nil, "Appraisals computed for all visited systems")
assert(app1 and app3 and app4)
check(app3.rivalryMult > 1.0 and app3.distanceMult > 1.0, "Rival distant system gets distance + rivalry bonuses")
check(app4.credits > app3.credits and app3.credits > app1.credits,
    "Hostile frontier system with anomaly pays more than closer rival system and local system")

-- Sell system 4 to p1, verify duplicate sale is blocked, but p2 can still buy it
local walletBefore = PlayerWallet:get()
local okSell, infoSell = SystemSurveyLog:sellTo(game, 4, "p1")
check(okSell == true and type(infoSell) == "table", "First sale of system 4 to p1 succeeds")
assert(type(infoSell) == "table")
check(PlayerWallet:get() == walletBefore + infoSell.credits, "Wallet credited exact appraisal amount")
local okDup, dupReason = SystemSurveyLog:sellTo(game, 4, "p1")
check(okDup == false and tostring(dupReason):find("already"), "Duplicate sale to same faction is blocked")
local okOther = SystemSurveyLog:sellTo(game, 4, "p2")
check(okOther == true, "Same survey log can still be sold to a different faction (p2)")

-- Bulk sell remaining unsubmitted systems (1 and 3) to p1
local bulkCount, bulkCredits = SystemSurveyLog:sellAllTo(game, "p1")
check(bulkCount == 2 and bulkCredits > 0, "Bulk sellAllTo sells remaining 2 unsubmitted systems")
local bulkAgain = SystemSurveyLog:sellAllTo(game, "p1")
check(bulkAgain == 0, "Second bulk sellAllTo sells 0 systems")

-- Survey expedition board + acceptance + active discovery progression + delivery
local surveyOffers = ContractBoard:surveyBoard(game, dock)
check(#surveyOffers >= 1, "Cartographics surveyBoard generates multi-system survey offers")
local exp = surveyOffers[1]
local okAcc = ContractBoard:acceptSurvey(game, dock, exp)
check(okAcc == true and exp.kind == "survey", "acceptSurvey accepts multi-system survey contract")
check(not ContractBoard:canDeliver(game, dock, exp), "Incomplete survey contract cannot be handed in yet")
for _, target in ipairs(exp.surveySystems) do
    rawGame.currentSystemId = target.id
    SystemSurveyLog:recordSystemVisit(game)
    ContractBoard:enterSystem(game)
end
check((exp.progress or 0) == 0 and not exp.ready,
    "Jump-only visits without active discoveries leave survey progress at 0 and ready false")
for idx, target in ipairs(exp.surveySystems) do
    local req = target.required or exp.minScans or 1
    for d = 1, req do
        SystemSurveyLog:recordResource(target.id, 100 + idx * 10 + d, "ore", 0, game)
    end
end
rawGame.currentSystemId = 1
check(exp.ready == true and ContractBoard:canDeliver(game, dock, exp),
    "Logging required discoveries in all target systems marks survey expedition ready for turn-in")

------------------------------------------------------------------------------
-- 7. Verify snapshot/restore & legacy save compatibility
------------------------------------------------------------------------------
local cbSnap = ContractBoard:snapshot()
local logSnap = SystemSurveyLog:snapshot()
ContractBoard:reset()
SystemSurveyLog:reset()
ContractBoard:restore(cbSnap)
SystemSurveyLog:restore(logSnap)
check(#ContractBoard.contracts == 1 and ContractBoard.contracts[1].kind == "survey"
    and #(ContractBoard.contracts[1].surveySystems or {}) == #(exp.surveySystems or {}),
    "ContractBoard snapshot/restore preserves active survey expedition and tier metadata")
local app4RestoredP1 = SystemSurveyLog:appraisal(game, 4, "p1")
local app4RestoredP2 = SystemSurveyLog:appraisal(game, 4, "p2")
check(SystemSurveyLog:isSoldTo(1, "p1")
    and app4RestoredP1 ~= nil and app4RestoredP1.paidBaseCredits > 0
    and app4RestoredP2 ~= nil and app4RestoredP2.paidBaseCredits > 0
    and #SystemSurveyLog:anomaliesIn(4) == 1,
    "SystemSurveyLog snapshot/restore preserves per-faction paid watermarks, sold status, and anomalies")

-- Legacy save without tier/standing/meritBonus or soldTo/anomalies
local rawLegacyContract = { id = 1, kind = "courier", title = "Legacy", reward = 500, issuerSystem = 1 }
ContractBoard:restore({
    nextId = 5, completed = 2,
    contracts = { rawLegacyContract --[[@as Contract]] },
})
check(ContractBoard.contracts[1].tier == 1 and ContractBoard.contracts[1].tierName == "Local",
    "Legacy contract save loads cleanly with Tier 1 default")
local rawLegacySurvey = { visited = true, firstVisited = 10, resources = {}, stations = {}, factions = {} }
SystemSurveyLog:restore({
    [2] = rawLegacySurvey --[[@as SystemSurveyRecord]],
})
check(not SystemSurveyLog:isSoldTo(2, "p1") and #SystemSurveyLog:anomaliesIn(2) == 0,
    "Legacy SystemSurveyLog save loads cleanly with unsubmitted & empty anomaly defaults")

------------------------------------------------------------------------------
-- 8. Verify Station tab bar width at 1920x1080 with Cartographics included
------------------------------------------------------------------------------
local worstCaseTabs = {
    "Market", "Fence", "Sector",
    "Hangar", "Fitting", "Crew",
    "Contracts", "Bounties", "Cartographics",
    "Storage", "Industry", "Equity",
    "Factions", "Relief", "Academy",
}
local tabPad = #worstCaseTabs >= 12 and 10 or 14
local divCount = 5
local divMargin = #worstCaseTabs >= 12 and 4 or 6
local leftWidth = 64 + 50 -- PAD + Q/E keycaps
for _, label in ipairs(worstCaseTabs) do
    leftWidth = leftWidth + (#label * 7.5) + (tabPad * 2)
end
leftWidth = leftWidth + divCount * (1 + divMargin * 2)
local rightActionsWidth = 80 + 220 + 8 + 64 -- Log + Repair hull + gap + PAD
check(leftWidth + rightActionsWidth < 1920,
    string.format("15-tab bar + actions fits 1920px (estimated %.0fpx)", leftWidth + rightActionsWidth))

------------------------------------------------------------------------------
-- 9. Regression tests: jump distance cache, versioned dossier cache,
--    surveyBoard zero-offer throttle, and Cartographics steady-state caching
------------------------------------------------------------------------------
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")

-- 9a. Single-source jump distance caching (at most 1 BFS per source system)
local linkReads = 0
local rawLinks = {
    [1] = { a = 1, b = 2 },
    [2] = { a = 2, b = 3 },
    [3] = { a = 3, b = 4 },
}
local rawInstrumentedGalaxy = {
    systems = {
        [1] = { id = 1, name = "Solis",    links = { 1 } },
        [2] = { id = 2, name = "Kestrel",  links = { 1, 2 } },
        [3] = { id = 3, name = "Vanguard", links = { 2, 3 } },
        [4] = { id = 4, name = "Nyx",      links = { 3 } },
    },
    links = setmetatable({}, {
        __index = function(_, k)
            linkReads = linkReads + 1
            return rawLinks[k]
        end,
    }),
}
local instrumentedGalaxy = rawInstrumentedGalaxy --[[@as Galaxy]]

check(BountyBoard.jumpsBetween(instrumentedGalaxy, 1, 4) == 3, "jumpsBetween computes exact hop count on first call")
check(linkReads > 0, "First jumpsBetween performs BFS traversal")
linkReads = 0
check(BountyBoard.jumpsBetween(instrumentedGalaxy, 1, 2) == 1, "Cached jumpsBetween returns 1 hop")
check(BountyBoard.jumpsBetween(instrumentedGalaxy, 1, 3) == 2, "Cached jumpsBetween returns 2 hops")
check(BountyBoard.jumpsBetween(instrumentedGalaxy, 1, 4) == 3, "Cached jumpsBetween returns 3 hops")
local within2 = BountyBoard.within(instrumentedGalaxy, 1, 2)
check(#within2 == 3 and within2[1] == 1 and within2[2] == 2 and within2[3] == 3, "within uses cached distances")
local distFrom1 = BountyBoard.jumpsFrom(instrumentedGalaxy, 1)
check(distFrom1 ~= nil and distFrom1[4] == 3, "jumpsFrom returns cached distance map")
check(linkReads == 0, "Zero additional BFS link reads for cached source system")

-- 9b. SystemSurveyLog monotonic version & cached dossier lists
SystemSurveyLog:reset()
local v0 = SystemSurveyLog.version
game.currentSystemId = 3
SystemSurveyLog:recordSystemVisit(game)
local v1 = SystemSurveyLog.version
check(v1 > v0, "recordSystemVisit increments SystemSurveyLog.version")
SystemSurveyLog:recordResource(3, 1, "ore", 10, game)
local v2 = SystemSurveyLog.version
check(v2 > v1, "recordResource increments SystemSurveyLog.version")
SystemSurveyLog:recordAnomaly(3, { key = "a_3_1", destId = 1, destName = "Solis" }, game)
local v3 = SystemSurveyLog.version
check(v3 > v2, "recordAnomaly increments SystemSurveyLog.version")
SystemSurveyLog:markSoldTo(3, "p1", game.simTime)
local v4 = SystemSurveyLog.version
check(v4 > v3, "markSoldTo increments SystemSurveyLog.version")

local resA = SystemSurveyLog:resourcesIn(3)
local stnA = SystemSurveyLog:stationsIn(3)
local facA = SystemSurveyLog:factionsIn(3)
local anoA = SystemSurveyLog:anomaliesIn(3)
check(SystemSurveyLog:resourcesIn(3) == resA, "resourcesIn returns cached table at same version")
check(SystemSurveyLog:stationsIn(3) == stnA, "stationsIn returns cached table at same version")
check(SystemSurveyLog:factionsIn(3) == facA, "factionsIn returns cached table at same version")
check(SystemSurveyLog:anomaliesIn(3) == anoA, "anomaliesIn returns cached table at same version")

SystemSurveyLog:recordResource(3, 2, "ore", 5, game)
local resB = SystemSurveyLog:resourcesIn(3)
check(resB ~= resA and #resB == 2, "resourcesIn invalidates and rebuilds after version bump")

local snapBeforeRestore = SystemSurveyLog:snapshot()
local vBeforeRestore = SystemSurveyLog.version
SystemSurveyLog:restore(snapBeforeRestore)
check(SystemSurveyLog.version > vBeforeRestore, "restore increments SystemSurveyLog.version")

-- 9c. ContractBoard:surveyBoard enforces CHECK_EVERY throttle when zero offers exist
ContractBoard:reset()
local isolatedGalaxy = {
    systems = {
        [1] = { id = 1, name = "Lonely", links = {} },
    },
    links = {},
}
local origGalaxy = rawGame.galaxy
rawGame.galaxy = isolatedGalaxy
rawGame.currentSystemId = 1
rawGame.simTime = 500
local rawIsolatedDock = { key = "st_isolated", label = "Lonely Outpost", faction = "p1", position = Position(0, 0, 0) }
local isolatedDock = rawIsolatedDock --[[@as StationDock]]
local drawCount = 0
local origDraw = ContractBoard.draw
rawset(ContractBoard, "draw", function(...)
    drawCount = drawCount + 1
    return origDraw(...)
end)
local emptyOffers1 = ContractBoard:surveyBoard(game, isolatedDock)
check(#emptyOffers1 == 0 and drawCount > 0, "Initial zero-offer surveyBoard attempts offer draws")
drawCount = 0
for _ = 1, 20 do
    rawGame.simTime = rawGame.simTime + 0.2 -- 4.0s total (< CHECK_EVERY = 5s)
    local emptyOffersN = ContractBoard:surveyBoard(game, isolatedDock)
    check(#emptyOffersN == 0, "Throttled surveyBoard still returns empty list")
end
check(drawCount == 0, "surveyBoard performs 0 ContractBoard:draw retries within CHECK_EVERY when zero offers exist")
rawGame.simTime = rawGame.simTime + 6.0 -- past CHECK_EVERY
ContractBoard:surveyBoard(game, isolatedDock)
check(drawCount > 0, "surveyBoard retries after CHECK_EVERY elapses")
rawset(ContractBoard, "draw", origDraw)
rawGame.galaxy = origGalaxy

-- 9d. Cartographics tab steady-state caching and invalidation
local noop = function() end
HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("Color", function(r, g, b, a) return { r = r or 0, g = g or 0, b = b or 0, a = a or 1 } end)
HeadlessEnv.setGlobal("Gui", setmetatable({}, { __index = function() return noop end }))

local cartoQuery = ""
local cartoState = {
    cartographics = { index = 1, offerIndex = 1, filter = "unsubmitted", focus = "ledger" },
}
---@type { count: integer }
local renderedRows = { count = 0 }
local mockStationFrame = {
    type = { caption = 12, label = 12, mono = 12, body = 13, title = 14, value = 15, display = 18 },
    MIN_EFFECTIVE_PX = 11,
    C = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, a = 1 } end }),
    F = setmetatable({}, { __index = function() return "Roboto" end }),
    CARD = 64,
    px = function(n) return n end,
    txt = noop,
    cell = noop,
    truncate = function(s) return tostring(s or "") end,
    truncateAffix = function(prefix, s, suffix) return tostring(prefix or "") .. tostring(s or "") .. tostring(suffix or "") end,
    button = function() return false end,
    rule = noop,
    panel = noop,
    endPanel = noop,
    titleBar = function(_, _, fn) if fn then fn() end end,
    search = noop,
    filters = function() return nil end,
    columns = noop,
    list = function(id, count, visible)
        if id == "cartographics_ledger" then renderedRows.count = count end
        return 1, math.min(count, visible)
    end,
    endList = noop,
    more = noop,
    empty = noop,
    row = function() return false, false end,
    endRow = noop,
    twoLine = noop,
    para = noop,
    credits = function(n) return tostring(n or 0) .. " cr" end,
    plural = require("Shared.Copy").plural,
    query = function() return cartoQuery end,
    ---@param q string|nil
    ---@param a string|nil
    ---@param b string|nil
    ---@return boolean
    matches = function(q, a, b)
        if not q or q == "" then return true end
        local ql = q:lower()
        return (a ~= nil and a:lower():find(ql, 1, true) ~= nil)
            or (b ~= nil and b:lower():find(ql, 1, true) ~= nil)
    end,
}
package.loaded["UI.HmGui.Views.Gameplay.StationTabs.Shared"] = {
    PlayerWallet = PlayerWallet,
    ContractBoard = ContractBoard,
    StationFrame = mockStationFrame,
    state = cartoState,
    game = function() return game end,
    notify = noop,
    Sfx = { play = noop },
    UIJuice = { gain = noop, banner = noop },
}
local drawCartographics = require("UI.HmGui.Views.Gameplay.StationTabs.Cartographics")
local rawDummyStation = {}
local dummyStation = rawDummyStation --[[@as Entity]]

SystemSurveyLog:reset()
ContractBoard:reset()
rawGame.currentSystemId = 1
rawGame.docked = dock
SystemSurveyLog:recordSystemVisit(game)
rawGame.currentSystemId = 3
SystemSurveyLog:recordSystemVisit(game)
SystemSurveyLog:recordResource(3, 1, "ore", 5, game)
rawGame.currentSystemId = 4
SystemSurveyLog:recordSystemVisit(game)
rawGame.currentSystemId = 1
rawGame.simTime = 100

local appraisalCalls, sortCalls, dossierCalls = 0, 0, 0
local origAppraisal = SystemSurveyLog.appraisal
local origSort = table.sort
local origResourcesIn = SystemSurveyLog.resourcesIn
rawset(SystemSurveyLog, "appraisal", function(...)
    appraisalCalls = appraisalCalls + 1
    return origAppraisal(...)
end)
rawset(table, "sort", function(...)
    sortCalls = sortCalls + 1
    return origSort(...)
end)
rawset(SystemSurveyLog, "resourcesIn", function(...)
    dossierCalls = dossierCalls + 1
    return origResourcesIn(...)
end)

-- Frame 1: builds cache
drawCartographics(dummyStation, 1800, 900)
check(renderedRows.count == 3, "Cartographics renders 3 unsubmitted systems initially")

-- Steady-state frames: zero appraisals, zero sorts, zero dossier lookups
appraisalCalls, sortCalls, dossierCalls = 0, 0, 0
for _ = 1, 10 do
    drawCartographics(dummyStation, 1800, 900)
end
check(appraisalCalls == 0, "Steady-state Cartographics frames perform 0 appraisals")
check(sortCalls == 0, "Steady-state Cartographics frames perform 0 table.sort calls")
check(dossierCalls == 0, "Steady-state Cartographics frames perform 0 dossier rebuilds")

-- Filter change invalidates view cache without recomputing appraisals
cartoState.cartographics.filter = "all"
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls == 0 and sortCalls > 0, "Filter change re-sorts view without recomputing appraisals")

-- Search query change invalidates view cache without recomputing appraisals
appraisalCalls, sortCalls = 0, 0
cartoQuery = "Nyx"
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls == 0 and sortCalls > 0 and renderedRows.count == 1,
    "Search query filters view immediately without recomputing appraisals")
cartoQuery = ""
cartoState.cartographics.filter = "unsubmitted"
drawCartographics(dummyStation, 1800, 900)

-- Selling a single log invalidates ledger on next frame
appraisalCalls, sortCalls = 0, 0
SystemSurveyLog:sellTo(game, 4, "p1")
appraisalCalls, sortCalls = 0, 0
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0 and renderedRows.count == 2, "Selling a single log updates ledger on next frame")

-- Recording a resource invalidates ledger & dossier on next frame
appraisalCalls, dossierCalls = 0, 0
SystemSurveyLog:recordResource(3, 2, "ore", 4, game)
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0 and dossierCalls > 0, "Recording a resource updates ledger and dossier on next frame")

-- Recording an anomaly invalidates ledger & dossier on next frame
appraisalCalls, dossierCalls = 0, 0
SystemSurveyLog:recordAnomaly(3, { key = "anom_carto", destId = 1, destName = "Solis" }, game)
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0 and dossierCalls > 0, "Recording an anomaly updates ledger and dossier on next frame")

-- Polity ownership / hostility change invalidates ledger on next frame
appraisalCalls = 0
mockHostility[3] = 4
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0, "Polity hostility change invalidates Cartographics ledger on next frame")
mockHostility[3] = 3

-- Bulk sellAllTo invalidates ledger on next frame
SystemSurveyLog:sellAllTo(game, "p1")
appraisalCalls = 0
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0 and renderedRows.count == 0, "Bulk sellAllTo updates ledger on next frame")

-- Switching buyer station faction invalidates ledger on next frame
appraisalCalls = 0
local p2Dock = { key = "st_p2", label = "Aurelian Hub", faction = "p2", position = Position(0, 0, 0) }
rawGame.docked = p2Dock
drawCartographics(dummyStation, 1800, 900)
check(appraisalCalls > 0 and renderedRows.count == 3, "Switching buyer faction updates ledger on next frame")

rawset(SystemSurveyLog, "appraisal", origAppraisal)
rawset(SystemSurveyLog, "resourcesIn", origResourcesIn)
rawset(table, "sort", origSort)

------------------------------------------------------------------------------
-- 10. Tier scaling across all 9 contract kinds, career XP, and rank access
------------------------------------------------------------------------------

-- 10a. Rank-aware lawful tier access (Hostility 1 hubs)
local eH1R0 = ContractBoard.eligibleTiers(1, 0)
check(#eH1R0 == 2 and eH1R0[#eH1R0] == 2, "Hostility 1 & rank 0 unlocks Tiers 1-2")
local eH1R2 = ContractBoard.eligibleTiers(1, 2)
check(#eH1R2 == 3 and eH1R2[#eH1R2] == 3, "Rank 2 pilot at Hostility 1 hub unlocks up to Tier 3")
local eH1R3 = ContractBoard.eligibleTiers(1, 3)
check(#eH1R3 == 4 and eH1R3[#eH1R3] == 4, "Rank 3 pilot at Hostility 1 hub unlocks up to Tier 4 (no Tier 5)")
local eH3R3 = ContractBoard.eligibleTiers(3, 3)
check(#eH3R3 == 5 and eH3R3[#eH3R3] == 5, "Rank 3 pilot in Hostility 3+ unlocks Tier 5 Black Ops")

-- 10b. Monotonic tier config parameters in missions.toml
---@type ContractTierConfig[]
local contractTiers = cc.tiers
for t = 1, 4 do
    local a, b = contractTiers[t], contractTiers[t + 1]
    check((b.xp or 0) > (a.xp or 0), string.format("Tier %d XP > Tier %d XP", t + 1, t))
    check((b.deadlineMult or 1) < (a.deadlineMult or 1), string.format("Tier %d deadline compresses vs Tier %d", t + 1, t))
    check((b.packageMult or 1) > (a.packageMult or 1), string.format("Tier %d packageMult > Tier %d", t + 1, t))
    check((b.procureUnitMult or 1) > (a.procureUnitMult or 1), string.format("Tier %d procureUnitMult > Tier %d", t + 1, t))
    check((b.miningUnitMult or 1) > (a.miningUnitMult or 1), string.format("Tier %d miningUnitMult > Tier %d", t + 1, t))
    check((b.smuggleUnitMult or 1) > (a.smuggleUnitMult or 1), string.format("Tier %d smuggleUnitMult > Tier %d", t + 1, t))
    check((b.scanCadenceMult or 1) > (a.scanCadenceMult or 1), string.format("Tier %d scanCadenceMult > Tier %d", t + 1, t))
    check((b.salvageCycleMult or 1) > (a.salvageCycleMult or 1), string.format("Tier %d salvageCycleMult > Tier %d", t + 1, t))
    check((b.markHullMult or 1) > (a.markHullMult or 1), string.format("Tier %d markHullMult > Tier %d", t + 1, t))
    check((b.markShieldMult or 1) > (a.markShieldMult or 1), string.format("Tier %d markShieldMult > Tier %d", t + 1, t))
end

-- 10c. All 9 contract kinds scale mechanically from Tier 1 to Tier 5 via ContractBoard:draw
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local origStations = GalaxyEconomy.stations
local rawTestStations = {
    st_remote_2 = { systemId = 2, label = "Kestrel Hub" },
    st_remote_3 = { systemId = 3, label = "Vanguard Port" },
    st_remote_4 = { systemId = 4, label = "Nyx Outpost" },
}
GalaxyEconomy.stations = rawTestStations --[[@as table<string, GalaxyLedger>]]

-- Mock station entity with Production and Stock for procure & mining
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
---@type ItemDefinition|nil
local sampleGood = nil
for _, def in pairs(Items.byName or {}) do
    if def.group ~= "Waste" and def.group ~= "Currency" and def.group ~= "Ore"
        and def.group ~= "Raw Materials" and def.startEquilibriumPrice and def.startEquilibriumPrice <= 400 then
        sampleGood = def
        break
    end
end
assert(sampleGood ~= nil, "Expected a non-ore trade good in Items")
local rawMockStationEntity = {
    isValid = function() return true end,
    get = function(_, comp)
        if comp == Economy.Production then
            return { getRecipes = function() return { { inputs = { { item = sampleGood } }, outputs = {} } } end }
        elseif comp == Economy.Stock then
            return { count = function() return 0 end, list = function() return {} end }
        end
        return nil
    end,
}
local rawTestDock = {
    key = "st_test", label = "Solis Prime", faction = "p1",
    position = Position(0, 0, 0), entity = rawMockStationEntity,
}
local testDock = rawTestDock --[[@as StationDock]]
rawGame.currentSystemId = 1

-- Courier: units scale up, deadline compresses, interceptorChance scales 0 -> 1.0
local courUnitsT1, courUnitsT5, courDurRatioT1, courDurRatioT5 = 0, 0, 0, 0
---@type Contract|nil, Contract|nil
local courT1Sample, courT5Sample
---@type { base: number, perJump: number }
local courTimeCfg = cc.courier.time
for _ = 1, 10 do
    local o1 = ContractBoard:draw(game, testDock, "courier", 1)
    local o5 = ContractBoard:draw(game, testDock, "courier", 5)
    assert(o1 and o5)
    courT1Sample, courT5Sample = o1, o5
    courUnitsT1 = courUnitsT1 + (o1.units or 0)
    courUnitsT5 = courUnitsT5 + (o5.units or 0)
    local base1 = courTimeCfg.base + courTimeCfg.perJump * (o1.jumps or 0)
    local base5 = courTimeCfg.base + courTimeCfg.perJump * (o5.jumps or 0)
    courDurRatioT1 = courDurRatioT1 + (o1.duration or 0) / base1
    courDurRatioT5 = courDurRatioT5 + (o5.duration or 0) / base5
end
assert(courT1Sample and courT5Sample)
check(courUnitsT5 > courUnitsT1, "Tier 5 courier carries more packages than Tier 1")
check(courDurRatioT5 < courDurRatioT1, "Tier 5 courier has tighter deadline than Tier 1")
check((courT1Sample.interceptorChance or 0) == 0 and (courT5Sample.interceptorChance or 0) == 1.0,
    "Tier 5 courier has 100% interceptor risk vs 0% at Tier 1")

-- Procure: units scale up, deadline compresses
local procUnitsT1, procUnitsT5, procDurT1, procDurT5 = 0, 0, 0, 0
for _ = 1, 10 do
    local o1 = ContractBoard:draw(game, testDock, "procure", 1)
    local o5 = ContractBoard:draw(game, testDock, "procure", 5)
    assert(o1 and o5)
    procUnitsT1 = procUnitsT1 + (o1.units or 0)
    procUnitsT5 = procUnitsT5 + (o5.units or 0)
    procDurT1 = procDurT1 + (o1.duration or 0)
    procDurT5 = procDurT5 + (o5.duration or 0)
end
check(procUnitsT5 > procUnitsT1, "Tier 5 procure requests more units than Tier 1")
check(procDurT5 < procDurT1, "Tier 5 procure has tighter deadline than Tier 1")

-- Mining: units scale up, Tier 5 prefers rare ores, deadline compresses
local mineUnitsT1, mineUnitsT5, mineDurT1, mineDurT5 = 0, 0, 0, 0
local mineT5Rare = true
for _ = 1, 10 do
    local o1 = ContractBoard:draw(game, testDock, "mining", 1)
    local o5 = ContractBoard:draw(game, testDock, "mining", 5)
    assert(o1 and o5)
    mineUnitsT1 = mineUnitsT1 + (o1.units or 0)
    mineUnitsT5 = mineUnitsT5 + (o5.units or 0)
    mineDurT1 = mineDurT1 + (o1.duration or 0)
    mineDurT5 = mineDurT5 + (o5.duration or 0)
    if not o5.rare then mineT5Rare = false end
end
check(mineUnitsT5 > mineUnitsT1, "Tier 5 mining requests more ore units than Tier 1")
check(mineDurT5 < mineDurT1, "Tier 5 mining has tighter deadline than Tier 1")
check(mineT5Rare, "Tier 5 mining prefers rare off-system ores")

-- Smuggle: units scale up, scanCadenceMult & scanRangeMult scale up, deadline compresses
local smugUnitsT1, smugUnitsT5, smugDurRatioT1, smugDurRatioT5 = 0, 0, 0, 0
---@type Contract|nil, Contract|nil
local smugT1Sample, smugT5Sample
---@type { base: number, perJump: number }
local smugTimeCfg = Config.game.hideouts.smuggle.time
for _ = 1, 10 do
    local o1 = ContractBoard:draw(game, testDock, "smuggle", 1)
    local o5 = ContractBoard:draw(game, testDock, "smuggle", 5)
    assert(o1 and o5)
    smugT1Sample, smugT5Sample = o1, o5
    smugUnitsT1 = smugUnitsT1 + (o1.units or 0)
    smugUnitsT5 = smugUnitsT5 + (o5.units or 0)
    local base1 = smugTimeCfg.base + smugTimeCfg.perJump * (o1.jumps or 0)
    local base5 = smugTimeCfg.base + smugTimeCfg.perJump * (o5.jumps or 0)
    smugDurRatioT1 = smugDurRatioT1 + (o1.duration or 0) / base1
    smugDurRatioT5 = smugDurRatioT5 + (o5.duration or 0) / base5
end
assert(smugT1Sample and smugT5Sample)
check(smugUnitsT5 > smugUnitsT1, "Tier 5 smuggle carries more contraband than Tier 1")
check(smugDurRatioT5 < smugDurRatioT1, "Tier 5 smuggle has tighter deadline than Tier 1")
check((smugT5Sample.scanCadenceMult or 1) > (smugT1Sample.scanCadenceMult or 1)
    and (smugT5Sample.scanRangeMult or 1) > (smugT1Sample.scanRangeMult or 1),
    "Tier 5 smuggle escalates customs scan cadence and range")

-- Raid & Hit: escort counts scale up, deadlines compress
local raidT1 = ContractBoard:draw(game, testDock, "raid", 1)
local raidT5 = ContractBoard:draw(game, testDock, "raid", 5)
local hitT1 = ContractBoard:draw(game, testDock, "hit", 1)
local hitT5 = ContractBoard:draw(game, testDock, "hit", 5)
assert(raidT1 and raidT5 and hitT1 and hitT5)
check((raidT5.escorts or 0) > (raidT1.escorts or 0) and (raidT5.duration or 0) < (raidT1.duration or 0),
    "Tier 5 raid has more escorts and tighter deadline than Tier 1")
check((hitT5.escorts or 0) > (hitT1.escorts or 0) and (hitT5.duration or 0) < (hitT1.duration or 0),
    "Tier 5 hit has more escorts and tighter deadline than Tier 1")

-- Salvage: site tier preference, cycle goal scaling, and Tier 3+ defenders
local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
SalvageSites.currentSystemId = 1
local rawAnchorEntity = { isValid = function() return true end }
local rawSalvageSites = {
    { id = 101, key = "1:101", systemId = 1, seed = 101, tier = 1, name = "Drift Wreck", archetype = "wreck", archetypeLabel = "Wreck",
      position = Position(1, 0, 0), cleared = false, discovered = false, hasGuards = false, guardCount = 0, hulks = {}, caches = {} },
    { id = 102, key = "1:102", systemId = 1, seed = 102, tier = 2, name = "Hulk Field", archetype = "derelict", archetypeLabel = "Derelict",
      position = Position(2, 0, 0), cleared = false, discovered = false, hasGuards = false, guardCount = 0, hulks = {}, caches = {} },
    { id = 103, key = "1:103", systemId = 1, seed = 103, tier = 3, name = "Vault Station", archetype = "abandoned_station", archetypeLabel = "Abandoned Station",
      position = Position(3, 0, 0), cleared = false, discovered = false, hasGuards = false, guardCount = 0, hulks = {}, caches = {},
      anchorEntity = rawAnchorEntity },
}
SalvageSites.sites = rawSalvageSites --[[@as SalvageSite[] ]]
local salvT1 = ContractBoard:draw(game, testDock, "salvage", 1)
local salvT5 = ContractBoard:draw(game, testDock, "salvage", 5)
assert(salvT1 and salvT5)
check(salvT5.siteId == 103 and salvT5.siteTier == 3, "Tier 5 salvage prefers Tier 3 salvage site")
check((salvT5.goal or 0) > (salvT1.goal or 0), "Tier 5 salvage requires more cycles than Tier 1")
check((salvT1.defenders or 0) == 0 and (salvT5.defenders or 0) >= 3, "Tier 5 salvage specifies 3+ site defenders vs 0 at Tier 1")

-- Verify revealSite arms defenders and spawnGuards spawns contractDefenderRoles
---@type string[]
local spawnedDefenders = {}
local rawMockGuardGame = {
    npcs = {
        ---@param role string
        ---@return { role: string }
        spawn = function(_, role)
            spawnedDefenders[#spawnedDefenders + 1] = role
            return { role = role }
        end,
    },
    notify = noop,
}
local mockGuardGame = rawMockGuardGame --[[@as Meridian]]
local revealedSite = SalvageSites:revealSite(1, 103, mockGuardGame, salvT5)
check(revealedSite ~= nil and revealedSite.hasGuards == true and (revealedSite.guardCount or 0) >= 3,
    "revealSite arms Tier 5 salvage site defenders")
assert(revealedSite)
SalvageSites:spawnGuards(revealedSite, mockGuardGame)
check(#spawnedDefenders >= 3 and spawnedDefenders[1] == "pirateDestroyer",
    "SalvageSites:spawnGuards spawns Tier 5 contract defender roles")

-- Survey: Tier 5 picks more targets, prefers deeper/hostile systems, and requires active scans
SystemSurveyLog:reset()
local survT1 = ContractBoard:draw(game, testDock, "survey", 1)
local survT5 = ContractBoard:draw(game, testDock, "survey", 5)
assert(survT1 and survT5)
check(#(survT5.surveySystems or {}) > #(survT1.surveySystems or {}),
    "Tier 5 survey requires more target systems than Tier 1")
check((survT1.minScans or 0) == 1 and (survT5.minScans or 0) >= 3,
    "Tier 5 survey requires >= 3 scans per target system vs 1 at Tier 1")

-- Verify Tier 3 survey does NOT complete on visit alone, and completes once 2 discoveries are logged per system
ContractBoard:reset()
SystemSurveyLog:reset()
local survT3 = ContractBoard:draw(game, testDock, "survey", 3)
assert(survT3 and survT3.surveySystems and #survT3.surveySystems >= 1)
check((survT3.minScans or 0) >= 2, "Tier 3 survey requires at least 2 discoveries per system")
ContractBoard.contracts[#ContractBoard.contracts + 1] = survT3
local firstTargetId = survT3.surveySystems[1].id
rawGame.currentSystemId = firstTargetId
SystemSurveyLog:recordSystemVisit(game)
ContractBoard:enterSystem(game)
check(not survT3.surveySystems[1].visited and (survT3.progress or 0) == 0,
    "Tier 3 survey target is not completed by jump-only visit without scans")
SystemSurveyLog:recordResource(firstTargetId, 1, "ore", 5, game)
check(not survT3.surveySystems[1].visited and (survT3.surveySystems[1].discoveries or 0) == 1,
    "Logging 1 of 2 required discoveries increments target discoveries without completing target")
SystemSurveyLog:recordResource(firstTargetId, 2, "ore", 0, game)
check(survT3.surveySystems[1].visited == true and (survT3.progress or 0) == 1,
    "Logging second resource scan via SystemSurveyLog completes Tier 3 survey target")
for i = 2, #survT3.surveySystems do
    local tid = survT3.surveySystems[i].id
    SystemSurveyLog:recordAnomaly(tid, { key = "anom_" .. tid, destId = 1, destName = "Solis" }, game)
    SystemSurveyLog:recordResource(tid, 1, "ore", 0, game)
end
check(survT3.ready == true, "Logging required discoveries in all Tier 3 survey targets marks expedition ready")
rawGame.currentSystemId = 1

-- 10d. Meridian:spawnMark scales hull role, stats, and escort composition from Tier 1 to Tier 5
---@class (exact) TestMissionsAndLawMethods
---@field spawnMark fun(self: unknown, offer: Contract): MockSpawnCall|nil
---@field updateScans fun(self: unknown, dt: number)
---@field spawnCourierInterceptors fun(self: unknown, contract: Contract): integer

---@return TestMissionsAndLawMethods
local function loadMissionsAndLaw()
    local attach = require("States.App.Meridian.MissionsAndLaw")
    ---@type table<string, unknown>
    local rawStubMeridian = {}
    local rawDeps = {
        ShipVoice = { play = noop },
        FeedbackCue = { emit = noop },
        CoreComponents = { Health = "Health" },
        PhysicsComponents = {},
        ConstructComponents = { Defense = "Defense" },
        StationNames = { forHideout = function() return "Hideout" end },
        BountyBoard = BountyBoard,
        ContractBoard = ContractBoard,
        Wanted = { stars = function() return 0 end, crime = noop },
        StolenGoods = require("Modules.Economy.Managers.StolenGoods"),
        Actions = { Attack = function(t) return { kind = "attack", target = t } end },
        LootSystem = { describe = function() return "goods" end },
        LootData = {},
        Items = Items,
        Reputation = Reputation,
        PlayerWallet = PlayerWallet,
        PlayerCargo = require("Modules.Economy.Managers.PlayerCargo"),
        Factions = Factions,
        Comms = Comms,
    }
    attach(rawStubMeridian --[[@as Meridian]], rawDeps --[[@as MeridianDeps]])
    return rawStubMeridian --[[@as TestMissionsAndLawMethods]]
end
local MeridianMethods = loadMissionsAndLaw()

---@class (exact) MockSpawnCall
---@field role string
---@field overrides { maxHealth?: number, maxShield?: number, armor?: number }|nil
---@field labelEntry { label?: string }

---@param offer Contract
---@return MockSpawnCall|nil, MockSpawnCall[]
local function runSpawnMark(offer)
    ---@type MockSpawnCall[]
    local calls = {}
    local mockSelf = {
        seed = 42,
        npcs = {
            places = {
                docks = { { key = "st_1", label = "Solis Prime", position = Position(0, 0, 0) } },
                gates = { { position = Position(10, 0, 0), radius = 1 } },
            },
            ---@param d { position: Position }
            ---@return Position
            dockingPoint = function(_, d) return d.position end,
            near = function(_, p) return p end,
            ---@param role string
            ---@param _pos NpcPoint|Position
            ---@param _seed GameSeed|integer
            ---@param overrides { maxHealth?: number, maxShield?: number, armor?: number }|nil
            ---@return MockSpawnCall
            spawn = function(_, role, _pos, _seed, overrides)
                ---@type MockSpawnCall
                local rec = { role = role, overrides = overrides, labelEntry = {} }
                calls[#calls + 1] = rec
                return rec
            end,
            assignGuard = noop,
        },
    }
    local mark = MeridianMethods.spawnMark(mockSelf, offer) --[[@as MockSpawnCall|nil]]
    return mark, calls
end

local raidMarkT1, raidCallsT1 = runSpawnMark(raidT1)
local raidMarkT5, raidCallsT5 = runSpawnMark(raidT5)
check(raidMarkT1 ~= nil and raidMarkT5 ~= nil, "Meridian:spawnMark spawns Tier 1 and Tier 5 raid marks")
assert(raidMarkT1 and raidMarkT5 and raidMarkT1.overrides and raidMarkT5.overrides)
check(raidMarkT1.role == "trader" and raidMarkT5.role == "blockadeRunner",
    "Tier 5 raid upgrades mark hull role from trader to blockadeRunner")
check((raidMarkT5.overrides.maxHealth or 0) > (raidMarkT1.overrides.maxHealth or 0) * 2,
    "Tier 5 raid mark has >2x hull HP of Tier 1")
check(#raidCallsT5 > #raidCallsT1 and raidCallsT5[2].role == "security",
    "Tier 5 raid spawns stronger and larger escort wing than Tier 1")

local hitMarkT1, hitCallsT1 = runSpawnMark(hitT1)
local hitMarkT5, hitCallsT5 = runSpawnMark(hitT5)
check(hitMarkT1 ~= nil and hitMarkT5 ~= nil, "Meridian:spawnMark spawns Tier 1 and Tier 5 hit marks")
assert(hitMarkT1 and hitMarkT5 and hitMarkT1.overrides and hitMarkT5.overrides)
check((hitMarkT5.overrides.maxHealth or 0) > (hitMarkT1.overrides.maxHealth or 0) * 2
    and (hitMarkT5.overrides.armor or 0) > (hitMarkT1.overrides.armor or 0),
    "Tier 5 hit mark has >2x hull HP and higher armor than Tier 1")
check(#hitCallsT5 > #hitCallsT1, "Tier 5 hit spawns larger escort wing than Tier 1")

-- 10e. Smuggle customs scan cadence & courier jump-in interceptors
ContractBoard:reset()
local baseCadence, baseRange = ContractBoard:activeSmuggleRisk()
check(baseCadence == 1.0 and baseRange == 1.0, "Baseline smuggle scan risk is 1.0x")
ContractBoard.contracts[#ContractBoard.contracts + 1] = smugT5Sample
local highCadence, highRange = ContractBoard:activeSmuggleRisk()
check(highCadence == 2.0 and highRange > 1.0, "Active Tier 5 smuggle contract doubles customs scan cadence and widens range")

-- Verify updateScans triggers faster with Tier 5 smuggle active (scanTime = 4.0 / 2.0 = 2.0s)
local scanFinished = false
local mockScanner = {
    faction = "p1", label = "Vespera Patrol",
    body = { getPos = function() return Position(1, 0, 0) end },
}
local mockScanSelf = {
    simTime = 1000,
    npcs = { records = { mockScanner } },
    isTravelGame = function() return true end,
    shipPosition = function() return Position(0, 0, 0) end,
    fitStat = function() return 0 end,
    notify = function(_, msg) if tostring(msg):find("Scan") then scanFinished = true end end,
}
MeridianMethods.updateScans(mockScanSelf, 2.1)
check(scanFinished == true, "Meridian:updateScans completes in 2.1s under Tier 5 smuggle (vs 4.0s baseline)")

-- Verify courier jump-in interceptor spawn at Tier 5
ContractBoard:reset()
local intercepted = 0
---@type string[]
local interceptorRolesSpawned = {}
local rawMockInterceptorGame = {
    currentSystemId = courT5Sample.destSystem,
    simTime = 200,
    seed = 77,
    playerShip = {},
    npcs = {
        places = { docks = {} },
        near = function(_, p) return p end,
        ---@param role string
        ---@return { role: string }
        spawn = function(_, role)
            interceptorRolesSpawned[#interceptorRolesSpawned + 1] = role
            return { role = role }
        end,
    },
    shipPosition = function() return Position(0, 0, 0) end,
    alert = noop,
    ---@param self Meridian
    ---@param k Contract
    ---@return integer
    spawnCourierInterceptors = function(self, k)
        intercepted = MeridianMethods.spawnCourierInterceptors(self, k) --[[@as integer]]
        return intercepted
    end,
}
local mockInterceptorGame = rawMockInterceptorGame --[[@as Meridian]]
ContractBoard.contracts[#ContractBoard.contracts + 1] = courT5Sample
ContractBoard:enterSystem(mockInterceptorGame)
check(intercepted >= 2 and courT5Sample.interceptorSpawned == true
    and interceptorRolesSpawned[1] == "pirateDestroyer",
    "Tier 5 courier jump-in spawns pirateDestroyer + pirateRaider interceptors")

-- 10f. ProfessionTracks XP grant on ContractBoard:finish + rank-up alert
package.loaded["Modules.Progression.ProfessionTracks"] = nil
local RealProfessionTracks = require("Modules.Progression.ProfessionTracks")
RealProfessionTracks:reset()
---@type { title: string, msg: string }[]
local rankUpAlerts = {}
local rawXpAlertGame = {
    notify = noop,
    ---@param title string
    ---@param msg string
    alert = function(_, title, msg)
        rankUpAlerts[#rankUpAlerts + 1] = { title = title, msg = msg }
    end,
}
local xpAlertGame = rawXpAlertGame --[[@as Meridian]]

-- Verify every one of the 9 kinds maps to a valid ProfessionTracks track and scales T1 -> T5
---@type ContractKind[]
local allKinds = { "mining", "salvage", "survey", "courier", "procure", "smuggle", "escort", "raid", "hit" }
for _, kind in ipairs(allKinds) do
    local rawT1 = { kind = kind, tier = 1 }
    local rawT5 = { kind = kind, tier = 5 }
    local t1Track, t1Xp = ContractBoard.xpReward(rawT1 --[[@as Contract]])
    local t5Track, t5Xp = ContractBoard.xpReward(rawT5 --[[@as Contract]])
    check(t1Track ~= nil and t1Track == t5Track and t5Xp > t1Xp and t1Xp > 0,
        string.format("Contract kind '%s' awards positive tier-scaled XP on track '%s' (%d -> %d)",
            kind, tostring(t1Track), t1Xp, t5Xp))
end

-- Completing a Tier 4 mining contract (130 XP >= 100 XP threshold) triggers Prospector rank-up alert!
local mineT4 = ContractBoard:draw(game, testDock, "mining", 4)
assert(mineT4)
ContractBoard.contracts[#ContractBoard.contracts + 1] = mineT4
ContractBoard:finish(mineT4, true, "p1", xpAlertGame)
local prospRank, _, prospXp = RealProfessionTracks:status("prospector")
check(prospXp == 130 and prospRank == 2,
    string.format("Completing Tier 4 mining awards 130 prospector XP and reaches Rank 2 (got xp=%d, rank=%d)", prospXp, prospRank))
check(#rankUpAlerts == 1 and rankUpAlerts[1].title == "RANK UP",
    "Crossing profession XP threshold via contract completion triggers RANK UP alert")

-- 10g. Snapshot/restore preserves new tier-difficulty fields & defaults legacy saves cleanly
ContractBoard:reset()
ContractBoard.contracts[#ContractBoard.contracts + 1] = survT5
ContractBoard.contracts[#ContractBoard.contracts + 1] = salvT5
local snapNew = ContractBoard:snapshot()
ContractBoard:reset()
ContractBoard:restore(snapNew)
check(#ContractBoard.contracts == 2 and ContractBoard.contracts[1].minScans == survT5.minScans
    and ContractBoard.contracts[2].defenders == salvT5.defenders,
    "Snapshot/restore preserves survey minScans and salvage defenders")

GalaxyEconomy.stations = origStations

------------------------------------------------------------------------------
-- 11. Active-discovery survey gating, salvage tracking, cartographics balance,
--     and polity doctrine survey weights
------------------------------------------------------------------------------
;(function()
-- 11a. Jump-only visits never complete T1 or T5 survey expeditions
do
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 1
    local gateT1 = ContractBoard:draw(game, testDock, "survey", 1)
    local gateT5 = ContractBoard:draw(game, testDock, "survey", 5)
    assert(gateT1 and gateT5 and gateT1.surveySystems and gateT5.surveySystems)
    ContractBoard.contracts[#ContractBoard.contracts + 1] = gateT1
    ContractBoard.contracts[#ContractBoard.contracts + 1] = gateT5
    for _, sys in ipairs(galaxy.systems) do
        rawGame.currentSystemId = sys.id
        SystemSurveyLog:recordSystemVisit(game)
        ContractBoard:enterSystem(game)
    end
    check((gateT1.progress or 0) == 0 and not gateT1.ready,
        "T1 survey expedition leaves progress=0 and ready=false after jump-only visits")
    check((gateT5.progress or 0) == 0 and not gateT5.ready,
        "T5 survey expedition leaves progress=0 and ready=false after jump-only visits")
    check((gateT5.surveySystems[1].required or 0) > (gateT1.surveySystems[1].required or 0),
        "T5 survey expedition requires more active discoveries per target system than T1")
end

-- 11b. HANDLERS.surveyScan logs asteroid ore with count=0 and increments active survey contract progress
do
    local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
    local ConstructComponents = require("Modules.Constructs.Components")
    AbilitySystem:reset()
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 1
    local scanSurvey = ContractBoard:draw(game, testDock, "survey", 1)
    assert(scanSurvey and scanSurvey.surveySystems and #scanSurvey.surveySystems >= 1)
    ContractBoard.contracts[#ContractBoard.contracts + 1] = scanSurvey
    local scanTargetId = scanSurvey.surveySystems[1].id
    ---@type ItemDefinition|nil
    local sampleOre = nil
    for _, def in pairs(Items.byName or {}) do
        if def.group == "Ore" then sampleOre = def break end
    end
    assert(sampleOre ~= nil, "Expected an Ore item definition in Items")
    local rawScanGame = {
        currentSystemId = scanTargetId,
        simTime = 250,
        galaxy = galaxy,
        notify = noop,
        markSurveyed = noop,
        mineableRock = function()
            return {
                entity = {
                    get = function(_, comp)
                        if comp == Economy.Item then return { getItem = function() return sampleOre.id end } end
                        if comp == Economy.Quantity then return { getQuantity = function() return 40 end } end
                        return nil
                    end,
                },
                rock = { item = sampleOre.displayName, itemId = sampleOre.id, yield = 40 },
            }
        end,
    }
    local rawSurveyFitting = {
        displayName = "Survey Scanner",
        ability = { key = "surveyScan", cooldown = 3.0, magnitude = 2.5 },
    }
    local rawScanShip = {
        isValid = function() return true end,
        get = function(_, comp)
            if comp == ConstructComponents.Loadout then
                return {
                    findAbility = function(_, key)
                        if key == "surveyScan" then return rawSurveyFitting end
                        return nil
                    end,
                }
            end
            return nil
        end,
    }
    local firedScan = AbilitySystem:trigger(
        rawScanShip --[[@as Entity]],
        "surveyScan",
        rawScanGame --[[@as Meridian]]
    )
    check(firedScan == true, "AbilitySystem:trigger fires surveyScan handler")
    local loggedRes = SystemSurveyLog:resourcesIn(scanTargetId)
    check(#loggedRes == 1 and loggedRes[1].item.id == sampleOre.id and loggedRes[1].count == 0,
        "surveyScan logs ore in SystemSurveyLog with count = 0")
    check(scanSurvey.surveySystems[1].visited == true and (scanSurvey.progress or 0) == 1,
        "surveyScan increments active survey contract progress for that target system")
end

-- 11c. SalvageSites:discoverSite records site in SystemSurveyLog, adds appraisal value,
--      increments survey contract progress, and checkCleared updates cleared status
do
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 1
    local salvSurvey = ContractBoard:draw(game, testDock, "survey", 1)
    assert(salvSurvey and salvSurvey.surveySystems and #salvSurvey.surveySystems >= 1)
    ContractBoard.contracts[#ContractBoard.contracts + 1] = salvSurvey
    local salvTargetId = salvSurvey.surveySystems[1].id
    rawGame.currentSystemId = salvTargetId
    SystemSurveyLog:recordSystemVisit(game)
    local appBeforeSalv = SystemSurveyLog:appraisal(game, salvTargetId, "p1")
    assert(appBeforeSalv)
    local rawTestSite = {
        id = 701,
        key = string.format("%d:701", salvTargetId),
        systemId = salvTargetId,
        seed = 701,
        tier = 2,
        name = "Derelict Surveyor",
        archetype = "derelict",
        archetypeLabel = "Derelict",
        position = Position(5, 0, 0),
        discovered = false,
        cleared = false,
        hulks = {},
        caches = {},
        anchorEntity = rawAnchorEntity,
    }
    local testSite = rawTestSite --[[@as SalvageSite]]
    SalvageSites:discoverSite(testSite, game, true)
    local loggedSites = SystemSurveyLog:salvageSitesIn(salvTargetId)
    check(#loggedSites == 1 and loggedSites[1].name == "Derelict Surveyor" and loggedSites[1].cleared == false,
        "SalvageSites:discoverSite records discovered salvage site in SystemSurveyLog")
    local appAfterSalv = SystemSurveyLog:appraisal(game, salvTargetId, "p1")
    assert(appAfterSalv)
    check(appAfterSalv.salvageSiteCount == 1 and appAfterSalv.credits > appBeforeSalv.credits,
        "Discovered salvage site increases SystemSurveyLog:appraisal credits")
    check(salvSurvey.surveySystems[1].visited == true and (salvSurvey.progress or 0) == 1,
        "Discovering a salvage site increments active survey contract progress")
    SalvageSites:checkCleared(testSite, game)
    local clearedSites = SystemSurveyLog:salvageSitesIn(salvTargetId)
    check(#clearedSites == 1 and clearedSites[1].cleared == true,
        "SalvageSites:checkCleared updates salvage site cleared status in SystemSurveyLog")
end

-- 11d. Passive jump-in appraisal yields < 12% of full active survey appraisal (3 res, 1 anom, 1 salvage)
do
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 3
    SystemSurveyLog:recordSystemVisit(game)
    rawGame.currentSystemId = 1
    local passiveApp = SystemSurveyLog:appraisal(game, 3, "p1")
    assert(passiveApp)
    SystemSurveyLog:recordResource(3, 1, "ore", 0, game)
    SystemSurveyLog:recordResource(3, 2, "ore", 0, game)
    SystemSurveyLog:recordResource(3, 3, "ore", 0, game)
    SystemSurveyLog:recordAnomaly(3, { key = "anom_bal_3", destId = 1, destName = "Solis" }, game)
    SystemSurveyLog:recordSalvageSite(3, { key = "3:900", id = 900, name = "Drift Wreck", tier = 1 }, game)
    local activeApp = SystemSurveyLog:appraisal(game, 3, "p1")
    assert(activeApp)
    local passiveShare = passiveApp.credits / math.max(1, activeApp.credits)
    check(passiveShare < 0.12,
        string.format("Passive jump-in appraisal is < 12%% of full active survey appraisal (got %.1f%%: %d vs %d)",
            passiveShare * 100, passiveApp.credits, activeApp.credits))
end

-- 11e. Target discovery quotas cap safely when a system has fewer discoverables than tier minScans
do
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawset(galaxy.systems[4], "discoverables", 1)
    rawGame.currentSystemId = 1
    local cappedT5 = ContractBoard:draw(game, testDock, "survey", 5)
    assert(cappedT5 and cappedT5.surveySystems)
    local sawCappedSys4 = false
    for _, t in ipairs(cappedT5.surveySystems) do
        if t.id == 4 then
            sawCappedSys4 = true
            check((t.required or 0) == 1, "Target discovery quota caps to available discoverables (1) for sparse system")
        end
    end
    check(sawCappedSys4, "T5 survey includes sparse system 4 for quota cap verification")
    rawset(galaxy.systems[4], "discoverables", nil)
end

-- 11f. All 15 polity doctrines define bounded survey weights, and station boards weight survey offers by doctrine
do
    local PolityDoctrines = require("Modules.NPC.PolityDoctrines")
    local doctrines = PolityDoctrines.all()
    local totalDoctrines = #doctrines.realms + #doctrines.clans + #doctrines.guilds
    check(totalDoctrines == 15, string.format("polity_doctrines.toml defines 15 archetypes (got %d)", totalDoctrines))
    local allHaveSurvey = true
    for _, group in ipairs({ doctrines.realms, doctrines.clans, doctrines.guilds }) do
        for _, arch in ipairs(group) do
            local sw = arch.contractWeights and arch.contractWeights.survey
            if type(sw) ~= "number" or sw < 0.50 or sw > 2.00 then
                allHaveSurvey = false
            end
        end
    end
    check(allHaveSurvey, "All 15 polity doctrines define bounded survey weights in [0.50, 2.00]")
    check((doctrines.byId.astral_conclave.contractWeights.survey or 0) > (doctrines.byId.cinder_reavers.contractWeights.survey or 0),
        "Astral Conclave has higher survey weight than Cinder Reavers")

    -- Verify regular station board generates survey contracts and favors exploration polities over raider clans
    Polities.byId.p1.lore = PolityDoctrines.buildLore(doctrines.byId.astral_conclave, RNG.Create(11), { name = "Vespera", short = "Vespera", capital = "Solis", trooper = "Warden" })
    Polities.byId.p3.lore = PolityDoctrines.buildLore(doctrines.byId.cinder_reavers, RNG.Create(12), { name = "Crimson", short = "Crimson", capital = "Nyx", trooper = "Reaver" })
    local rawConclaveDock = { key = "st_conclave", label = "Observatory Hub", faction = "p1", position = Position(0, 0, 0), entity = rawMockStationEntity }
    local rawReaverDock = { key = "st_reaver", label = "Reaver Station", faction = "p3", position = Position(0, 0, 0), entity = rawMockStationEntity }
    local conclaveSurveys, reaverSurveys = 0, 0
    rawGame.currentSystemId = 1
    for trial = 1, 60 do
        ContractBoard:reset()
        rawGame.simTime = 1000 + trial * 100
        local cOffers = ContractBoard:board(game, rawConclaveDock --[[@as StationDock]])
        for _, o in ipairs(cOffers) do if o.kind == "survey" then conclaveSurveys = conclaveSurveys + 1 end end
        local rOffers = ContractBoard:board(game, rawReaverDock --[[@as StationDock]])
        for _, o in ipairs(rOffers) do if o.kind == "survey" then reaverSurveys = reaverSurveys + 1 end end
    end
    check(conclaveSurveys > 0 and conclaveSurveys > reaverSurveys,
        string.format("Regular station boards offer survey contracts weighted by polity doctrine (conclave=%d > reaver=%d)",
            conclaveSurveys, reaverSurveys))
end

-- 11g. Save/reload round-trips preserve salvageSites and partial survey progress; legacy saves load cleanly
do
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 1
    local partSurv = ContractBoard:draw(game, testDock, "survey", 5)
    assert(partSurv and partSurv.surveySystems and #partSurv.surveySystems >= 1)
    ContractBoard.contracts[#ContractBoard.contracts + 1] = partSurv
    local partTid = partSurv.surveySystems[1].id
    SystemSurveyLog:recordSalvageSite(partTid, { key = partTid .. ":888", id = 888, name = "Ghost Frigate", tier = 3, cleared = true }, game)
    check((partSurv.surveySystems[1].discoveries or 0) == 1 and not partSurv.surveySystems[1].visited,
        "Partial T5 survey records 1/3 discoveries before save")
    local cbSnapPart = ContractBoard:snapshot()
    local logSnapPart = SystemSurveyLog:snapshot()
    ContractBoard:reset()
    SystemSurveyLog:reset()
    ContractBoard:restore(cbSnapPart)
    SystemSurveyLog:restore(logSnapPart)
    local restoredSurv = ContractBoard.contracts[1]
    check(restoredSurv ~= nil and restoredSurv.surveySystems ~= nil
        and restoredSurv.surveySystems[1].discoveries == 1
        and (restoredSurv.surveySystems[1].required or 0) >= 3
        and restoredSurv.surveySystems[1].visited == false,
        "ContractBoard snapshot/restore preserves partial survey discovery progress and required quota")
    local restoredSalv = SystemSurveyLog:salvageSitesIn(partTid)
    check(#restoredSalv == 1 and restoredSalv[1].name == "Ghost Frigate" and restoredSalv[1].cleared == true,
        "SystemSurveyLog snapshot/restore preserves salvageSites and cleared flag")
    local rawLegacySurveyTarget = {
        id = 9, kind = "survey", title = "Legacy Survey", reward = 3200, issuerSystem = 1,
        surveySystems = { { id = 2, name = "Kestrel", visited = false }, { id = 3, name = "Vanguard", visited = true } },
    }
    ContractBoard:restore({ nextId = 10, completed = 1, contracts = { rawLegacySurveyTarget --[[@as Contract]] } })
    local legSurv = ContractBoard.contracts[1]
    check(legSurv ~= nil and legSurv.surveySystems ~= nil
        and legSurv.surveySystems[1].required == 1 and legSurv.surveySystems[1].discoveries == 0
        and legSurv.surveySystems[2].visited == true and legSurv.surveySystems[2].discoveries == 1,
        "Legacy survey contract save loads cleanly with safe discovery defaults")
end

-- 11h. Incremental per-faction delta payouts, standing/merit cap, ResourceZones:discoverZone logging,
--      and legacy numeric soldTo migration
do
    local Academy = require("Modules.Progression.Academy")
    local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
    SystemSurveyLog:reset()
    PlayerWallet:reset()
    Reputation:reset()
    FactionRanks:reset()

    -- Visit system 3 and sell initial jump-in telemetry via sellAllTo
    rawGame.currentSystemId = 3
    SystemSurveyLog:recordSystemVisit(game)
    rawGame.currentSystemId = 1
    local repStart = Reputation:get("p1")
    local meritStart = FactionRanks:meritOf("p1")
    local count1, credits1 = SystemSurveyLog:sellAllTo(game, "p1")
    check(count1 == 1 and credits1 > 0 and SystemSurveyLog:isSoldTo(3, "p1"),
        "Initial sellAllTo pays jump-in telemetry and marks system sold with 0 unpaid delta")
    local okDup0, dupReason0 = SystemSurveyLog:sellTo(game, 3, "p1")
    check(okDup0 == false and tostring(dupReason0):find("already"),
        "Immediate duplicate sellTo with no new discoveries is blocked")

    -- Revisit system 3 and log 2 resources, 1 salvage site, and 1 anomaly (+3,050 base telemetry)
    SystemSurveyLog:recordResource(3, 1, "ore", 0, game)
    SystemSurveyLog:recordResource(3, 2, "ore", 0, game)
    SystemSurveyLog:recordSalvageSite(3, { key = "3:501", id = 501, name = "Drift Hulk", tier = 2 }, game)
    SystemSurveyLog:recordAnomaly(3, { key = "3:anom_501", destId = 4, destName = "Nyx" }, game)
    check(not SystemSurveyLog:isSoldTo(3, "p1"),
        "New discoveries clear isSoldTo for previously sold faction")
    local deltaApp = SystemSurveyLog:appraisal(game, 3, "p1")
    assert(deltaApp)
    check(not deltaApp.alreadySold and deltaApp.isUpdate and deltaApp.baseCredits == 3050 and deltaApp.credits > 0,
        string.format("Revisited system appraises exact 3,050 cr unpaid base delta (got %d)", deltaApp.baseCredits))
    local walletBeforeDelta = PlayerWallet:get()
    local okDelta, resDelta = SystemSurveyLog:sellTo(game, 3, "p1")
    check(okDelta == true and type(resDelta) == "table" and PlayerWallet:get() == walletBeforeDelta + deltaApp.credits,
        "Revisited system sells cleanly for remaining delta payout without already-submitted error")

    -- Micro-sales cannot farm infinite standing or merit (capped at single-sale maximum)
    SystemSurveyLog:recordResource(3, 3, "ore", 0, game)
    local okMicro1 = SystemSurveyLog:sellTo(game, 3, "p1")
    SystemSurveyLog:recordResource(3, 4, "ore", 0, game)
    local okMicro2 = SystemSurveyLog:sellTo(game, 3, "p1")
    local totalRepGain = Reputation:get("p1") - repStart
    local totalMeritGain = FactionRanks:meritOf("p1") - meritStart
    check(okMicro1 == true and okMicro2 == true
        and totalRepGain <= 0.02 + 1e-6 and totalMeritGain <= 2,
        string.format("Standing (%.4f <= 0.02) and merit (%d <= 2) are capped across repeat micro-sales",
            totalRepGain, totalMeritGain))

    -- ResourceZones:discoverZone logs gas and radiation primary items with count = 0 and no Academy harvest tick
    SystemSurveyLog:reset()
    ResourceZones:clear()
    rawGame.currentSystemId = 2
    SystemSurveyLog:recordSystemVisit(game)
    local appBeforeZones = SystemSurveyLog:appraisal(game, 2, "p1")
    assert(appBeforeZones)
    local academyNotes = 0
    local origAcademyNote = Academy.note
    rawset(Academy, "note", function(self, event, amount)
        academyNotes = academyNotes + 1
        return origAcademyNote(self, event, amount)
    end)
    local rawGasZone = {
        id = 1, key = "2:1", systemId = 2, seed = 101, kind = "gas",
        name = "Hydrogen Nebula I", typeName = "Hydrogen Nebula", baseSeed = 100, gen = 0,
        primaryItem = "Hydrogen", secondaryItem = "Helium",
        color = { 0.9, 0.3, 0.4 }, position = Position(10, 0, 0),
        baseRadius = 8, radius = 8, currentRadius = 8, targetRadius = 8,
        gasStage = 0, harvestPulse = 0, coreRadius = 2, capacity = 80, remaining = 80,
        discovered = false, loudness = 0.45, anchorEntity = rawAnchorEntity,
    }
    local rawRadZone = {
        id = 2, key = "2:2", systemId = 2, seed = 102, kind = "radiation",
        name = "Solar Flare Vent I", typeName = "Solar Flare Vent", baseSeed = 100, gen = 0,
        primaryItem = "Radioactive Isotopes", secondaryItem = "Energy Cell",
        color = { 1.0, 0.5, 0.8 }, position = Position(20, 0, 0),
        baseRadius = 8, radius = 8, currentRadius = 8, targetRadius = 8,
        gasStage = 0, harvestPulse = 0, coreRadius = 2, capacity = 80, remaining = 80,
        discovered = false, loudness = 0.85, anchorEntity = rawAnchorEntity,
    }
    ResourceZones:discoverZone(rawGasZone --[[@as ResourceZone]], game, true)
    local resAfterGas = SystemSurveyLog:resourcesIn(2)
    check(#resAfterGas == 1 and resAfterGas[1].kind == "gas" and resAfterGas[1].count == 0,
        "ResourceZones:discoverZone logs gas field primary item with count 0")
    ResourceZones:discoverZone(rawRadZone --[[@as ResourceZone]], game, true)
    local resAfterBoth = SystemSurveyLog:resourcesIn(2)
    local appAfterZones = SystemSurveyLog:appraisal(game, 2, "p1")
    assert(appAfterZones)
    check(#resAfterBoth == 2 and appAfterZones.baseCredits == appBeforeZones.baseCredits + 1100 and academyNotes == 0,
        "Gas and radiation zone discoveries raise appraisal value without incrementing Academy harvest counters")
    rawset(Academy, "note", origAcademyNote)

    -- Subsequent harvesting increments count without duplicating resource or re-paying discovery value
    local gasItemId = resAfterGas[1].item.id
    SystemSurveyLog:recordResource(2, gasItemId, "gas", 4, game)
    local resAfterHarvest = SystemSurveyLog:resourcesIn(2)
    local appAfterHarvest = SystemSurveyLog:appraisal(game, 2, "p1")
    assert(appAfterHarvest)
    local gasCount = 0
    for _, r in ipairs(resAfterHarvest) do
        if r.item.id == gasItemId then gasCount = r.count end
    end
    check(#resAfterHarvest == 2 and gasCount == 4 and appAfterHarvest.totalBaseCredits == appAfterZones.totalBaseCredits,
        "Subsequent harvesting increments resource count without duplicating entry or re-paying discovery value")

    -- Legacy numeric soldTo[factionId] restore preserves sold status while allowing future delta payouts
    local rawLegacySold = {
        visited = true,
        firstVisited = 50,
        resources = { [1] = { itemId = 1, kind = "ore", count = 3, firstSeen = 60 } },
        stations = {},
        factions = {},
        anomalies = {},
        salvageSites = {},
        soldTo = { p1 = 123.5 },
    }
    SystemSurveyLog:restore({ [2] = rawLegacySold --[[@as SystemSurveyRecord]] })
    rawGame.currentSystemId = 1
    check(SystemSurveyLog:isSoldTo(2, "p1"),
        "Restored legacy numeric soldTo[factionId] marks existing discoveries already sold")
    local legAppBefore = SystemSurveyLog:appraisal(game, 2, "p1")
    assert(legAppBefore)
    check(legAppBefore.alreadySold and legAppBefore.paidBaseCredits == legAppBefore.totalBaseCredits,
        "Legacy numeric soldTo migrates paidBase watermark to existing base telemetry")
    SystemSurveyLog:recordResource(2, 2, "ore", 0, game)
    local legAppAfter = SystemSurveyLog:appraisal(game, 2, "p1")
    assert(legAppAfter)
    check(not SystemSurveyLog:isSoldTo(2, "p1") and legAppAfter.isUpdate and legAppAfter.baseCredits == 550,
        "New discovery after legacy numeric soldTo restore pays exact delta")
    local okLegSell = SystemSurveyLog:sellTo(game, 2, "p1")
    check(okLegSell == true and SystemSurveyLog:isSoldTo(2, "p1"),
        "Selling new discovery after legacy migration succeeds and advances watermark")
end
end)()

print(string.format("test_tiered_contracts_and_cartographics: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
