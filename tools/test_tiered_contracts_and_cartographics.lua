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
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test_tiered_contracts_and_cartographics%.lua$")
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

-- Survey expedition board + acceptance + visit progression + delivery
local surveyOffers = ContractBoard:surveyBoard(game, dock)
check(#surveyOffers >= 1, "Cartographics surveyBoard generates multi-system survey offers")
local exp = surveyOffers[1]
local okAcc = ContractBoard:acceptSurvey(game, dock, exp)
check(okAcc == true and exp.kind == "survey", "acceptSurvey accepts multi-system survey contract")
check(not ContractBoard:canDeliver(game, dock, exp), "Incomplete survey contract cannot be handed in yet")
for _, target in ipairs(exp.surveySystems) do
    ContractBoard:onSystemSurveyed(game, target.id)
end
check(exp.ready == true and ContractBoard:canDeliver(game, dock, exp),
    "Visiting all target systems marks survey expedition ready for turn-in")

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
check(SystemSurveyLog:isSoldTo(4, "p1") and SystemSurveyLog:isSoldTo(4, "p2") and #SystemSurveyLog:anomaliesIn(4) == 1,
    "SystemSurveyLog snapshot/restore preserves per-faction soldTo flags and anomalies")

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
    C = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, a = 1 } end }),
    F = setmetatable({}, { __index = function() return "Roboto" end }),
    CARD = 64,
    px = function(n) return n end,
    txt = noop,
    cell = noop,
    clip = function(s) return s or "" end,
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

print(string.format("test_tiered_contracts_and_cartographics: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
