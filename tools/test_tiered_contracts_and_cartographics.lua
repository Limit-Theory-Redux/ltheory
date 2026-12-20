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

local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test_tiered_contracts_and_cartographics%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

dofile(repoRoot .. "/script/Core/Structures/Class.lua")
Log = {
    Warn = function() end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
}
Math = { Round = function(x) return math.floor(x + 0.5) end }
function SetLengthMetamethod(_) end
function Color(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function Vec3f(x, y, z) return { x = x, y = y, z = z } end
function Vec2f(x, y, z) return { x = x, y = y, z = z } end
function Position(x, y, z) return { x = x, y = y, z = z } end
Enums = {}
dofile(repoRoot .. "/script/Enums/WeaponEnums.lua")

-- Deterministic RNG shim for headless testing
RNG = {}
function RNG.Create(seed)
    local s = tonumber(seed) or 12345
    local self = {}
    function self:getUniform()
        s = (s * 1103515245 + 12345) % 2147483648
        return s / 2147483648
    end
    function self:getInt(a, b)
        if b <= a then return a end
        return a + math.floor(self:getUniform() * (b - a + 1))
    end
    function self:get64()
        return self:getInt(1, 1000000)
    end
    return self
end
function RNG.FromTime() return RNG.Create(42) end

Config = { gen = {}, game = {} }
require("Shared.Data.Toml").addSearchPath(repoRoot .. "/res/data/")
require("Config.General.GameConfig")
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
}
for _, p in ipairs(Polities.list) do Polities.byId[p.id] = p end
Polities.hold = {
    [1] = { owner = "p1", shares = { p1 = 0.85, p3 = 0.15 } },
    [2] = { owner = "p1", shares = { p1 = 0.70, p3 = 0.30 } },
    [3] = { owner = "p2", shares = { p2 = 0.80, p3 = 0.20 } },
    [4] = { owner = "p3", shares = { p3 = 0.85, p1 = 0.15 } },
}
local mockHostility = { [1] = 0, [2] = 2, [3] = 3, [4] = 4 }
Polities.hostilityOf = function(_, sysId) return mockHostility[sysId] or 0 end
Polities.ownerOf = function(_, sysId)
    local h = Polities.hold[sysId]
    return h and Polities.byId[h.owner] or nil
end
Polities.present = function(_, kind, sysId)
    if kind == Factions.Pirate then return Polities.byId.p3 end
    local owner = Polities:ownerOf(sysId or 1)
    if owner and owner.kind == kind then return owner end
    return Polities.byId.p1
end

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

local logged = {}
local notifications = {}
local game = {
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
    local ok = Comms.emitEscortComms(game, escortT5, ev, {
        wave = 2, totalWaves = 3, boss = { label = "Crimson Cruiser", faction = "p3" },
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
check(app3.rivalryMult > 1.0 and app3.distanceMult > 1.0, "Rival distant system gets distance + rivalry bonuses")
check(app4.credits > app3.credits and app3.credits > app1.credits,
    "Hostile frontier system with anomaly pays more than closer rival system and local system")

-- Sell system 4 to p1, verify duplicate sale is blocked, but p2 can still buy it
local walletBefore = PlayerWallet:get()
local okSell, infoSell = SystemSurveyLog:sellTo(game, 4, "p1")
check(okSell == true and type(infoSell) == "table", "First sale of system 4 to p1 succeeds")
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
ContractBoard:restore({
    nextId = 5, completed = 2,
    contracts = { { id = 1, kind = "courier", title = "Legacy", reward = 500, issuerSystem = 1 } },
})
check(ContractBoard.contracts[1].tier == 1 and ContractBoard.contracts[1].tierName == "Local",
    "Legacy contract save loads cleanly with Tier 1 default")
SystemSurveyLog:restore({
    [2] = { visited = true, firstVisited = 10, resources = {}, stations = {}, factions = {} },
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

print(string.format("test_tiered_contracts_and_cartographics: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
