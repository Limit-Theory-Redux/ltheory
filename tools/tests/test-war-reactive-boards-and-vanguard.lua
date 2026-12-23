--[=[---------------------------------------------------------------------------
  test-war-reactive-boards-and-vanguard.lua
  Headless LuaJIT verification for:
    1. War-reactive ContractBoard weights, capped reward multipliers, and
       war-front briefings in raided/captured/contested vs peaceful systems
    2. Hideout raid/hit suppression and stale-offer pruning under Polities:isTruce
    3. War-reactive BountyBoard tier shifts, payout multipliers, and voucher carry-through
    4. Dedicated combat ProfessionTracks track ('vanguard'), 1.0x combat contract XP,
       tier-scaled BountyBoard:cash XP across Petty..Dreadnought, and rank-up alerts
    5. Escort deadlineMult scaling, smuggle destination hostility tier upgrade,
       and exhausted fallback survey targets completing on system visit
-----------------------------------------------------------------------------]=]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-war%-reactive%-boards%-and%-vanguard%.lua$")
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
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

-- Stub audio/influence/academy side-effects that require full engine
package.loaded["Shared.Audio.ShipVoice"] = { play = function() end }
package.loaded["Shared.Audio.Sfx"] = { play = function() end, cue = function() end }
package.loaded["Modules.NPC.Influence"] = { contract = function() end, bounties = function() end }
package.loaded["Modules.Progression.Academy"] = { note = function() end }
package.loaded["Modules.NPC.Renown"] = { job = function() end, vouchers = function() end }
package.loaded["Modules.NPC.Infamy"] = { job = function() end }

local Factions = require("Modules.NPC.Factions")
local Polities = require("Modules.NPC.Polities")
local Reputation = require("Modules.NPC.Reputation")
local FactionRanks = require("Modules.NPC.FactionRanks")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")

------------------------------------------------------------------------------
-- Setup mock galaxy, polities, and game state
------------------------------------------------------------------------------
local galaxy = {
    systems = {
        [1] = { id = 1, name = "Solis",    hostility = 1, links = { 1 } },
        [2] = { id = 2, name = "Kestrel",  hostility = 1, links = { 1, 2 } },
        [3] = { id = 3, name = "Vanguard", hostility = 3, links = { 2, 3 } },
        [4] = { id = 4, name = "Nyx",      hostility = 4, links = { 3 } },
    },
    links = {
        [1] = { a = 1, b = 2 },
        [2] = { a = 2, b = 3 },
        [3] = { a = 3, b = 4 },
    },
}

local function resetPolities()
    Polities:reset()
    Polities.galaxy = galaxy --[[@as Galaxy]]
    Polities.rounds = 20
    Polities.list = {
        { id = "p1", kind = Factions.Security, name = "Vespera Concord", short = "Vespera", color = { 0.3, 0.7, 1.0 }, line = "bulwark" },
        { id = "p2", kind = Factions.Security, name = "Aurelian Directorate", short = "Aurelian", color = { 0.9, 0.7, 0.3 }, line = "lance" },
        { id = "p3", kind = Factions.Pirate,   name = "Crimson Fleet", short = "Crimson", color = { 1.0, 0.3, 0.3 }, line = "reaver" },
    } --[[@as Polity[] ]]
    for _, p in ipairs(Polities.list) do Polities.byId[p.id] = p end
    Polities.hold = {
        [1] = { owner = "p1", shares = { p1 = 0.85, p3 = 0.15 } },
        [2] = { owner = "p1", shares = { p1 = 0.80, p3 = 0.20 } },
        [3] = { owner = "p2", shares = { p2 = 0.75, p3 = 0.25 } },
        [4] = { owner = "p3", shares = { p3 = 0.85, p1 = 0.15 } },
    }
end

local mockHostility = { [1] = 1, [2] = 1, [3] = 3, [4] = 4 }
resetPolities()
rawset(Polities, "hostilityOf", function(_, sysId) return mockHostility[sysId] or 1 end)

local mockStationEntity = {
    isValid = function() return true end,
    get = function() return nil end,
}

---@type { title: string, msg: string }[]
local alerts = {}
local rawGame = {
    currentSystemId = 1,
    simTime = 1000,
    galaxy = galaxy,
    npcs = {
        places = {
            docks = {
                { key = "st_1", label = "Solis Prime", faction = "p1", position = Position(0, 0, 0), entity = mockStationEntity },
                { key = "st_2", label = "Solis Dock",  faction = "p1", position = Position(10, 0, 0), entity = mockStationEntity },
                { key = "hd_1", label = "Red Den",     faction = "p3", hideout = true, position = Position(20, 0, 0), entity = mockStationEntity },
            },
            gates = {
                { destination = galaxy.systems[2], position = Position(15, 0, 0) },
            },
        },
        startingSpot = function() return { x = 12, y = 0, z = 0 } end,
    },
    currentHostility = function(self)
        local h = mockHostility[self.currentSystemId] or 1
        return { name = h >= 3 and "Hostile" or "Secure" }, h
    end,
    areaOf = function() return "Outer Belt" end,
    notify = function() end,
    logMessage = function() end,
    ---@param title string
    ---@param msg string
    alert = function(_, title, msg)
        alerts[#alerts + 1] = { title = title, msg = msg }
    end,
}
local game = rawGame --[[@as Meridian]]
local lawfulDock = rawGame.npcs.places.docks[1] --[[@as StationDock]]
local hideoutDock = rawGame.npcs.places.docks[3] --[[@as StationDock]]

------------------------------------------------------------------------------
-- 1. War-reactive ContractBoard: weights, rewards, and war-front briefings
------------------------------------------------------------------------------
do
    resetPolities()
    ContractBoard:reset()
    rawGame.currentSystemId = 1

    local peaceEscort = ContractBoard:draw(game, lawfulDock, "escort", 1)
    assert(peaceEscort ~= nil)
    local peaceTag = Polities:warStatus(1)
    check(peaceTag == "peaceful", "System 1 starts peaceful")
    check(peaceEscort.warState == nil, "Peacetime escort has no warState")

    -- Trigger a recent border raid on system 1 by p3 (Crimson Fleet)
    Polities.hold[1].lastRaidRound = Polities.rounds - 1
    Polities.hold[1].lastRaidAttacker = "p3"
    local raidTag, raidSummary = Polities:warStatus(1)
    check(raidTag == "raided", "Polities:warStatus returns 'raided' after recent raid")

    local raidEscort = ContractBoard:draw(game, lawfulDock, "escort", 1)
    assert(raidEscort ~= nil)
    check(raidEscort.warState == "raided", "Raided escort records warState = 'raided'")
    check(raidEscort.reward > peaceEscort.reward and raidEscort.reward <= math.ceil(peaceEscort.reward * 1.25 + 50),
        string.format("Raided escort reward boosted and capped (%d vs %d)", raidEscort.reward, peaceEscort.reward))
    check(raidEscort.briefing ~= nil and raidEscort.briefing:find(raidSummary, 1, true) ~= nil,
        "Raided escort briefing reflects war-front status")

    -- Compare board kind distribution in peaceful vs raided system
    local function countWarKinds()
        local warKinds = 0
        local total = 0
        for trial = 1, 80 do
            ContractBoard:reset()
            rawGame.simTime = 1000 + trial * 50
            local offers = ContractBoard:board(game, lawfulDock)
            for _, o in ipairs(offers) do
                total = total + 1
                if o.kind == "procure" or o.kind == "escort" or o.kind == "salvage" then
                    warKinds = warKinds + 1
                end
            end
        end
        return warKinds, total
    end

    local raidedWarKinds, raidedTotal = countWarKinds()
    -- Now test captured system
    Polities.hold[1].lastRaidRound = nil
    Polities.hold[1].lastRaidAttacker = nil
    Polities.hold[1].since = Polities.rounds - 1
    Polities.hold[1].prevOwner = "p2"
    local capTag = Polities:warStatus(1)
    check(capTag == "captured", "Polities:warStatus returns 'captured' after recent capture")
    local capEscort = ContractBoard:draw(game, lawfulDock, "escort", 1)
    assert(capEscort ~= nil)
    check(capEscort.warState == "captured" and capEscort.reward > peaceEscort.reward,
        "Captured escort records warState='captured' and applies wartime reward bonus")
    local capturedWarKinds, capturedTotal = countWarKinds()

    -- Now peaceful baseline
    Polities.hold[1].since = nil
    Polities.hold[1].prevOwner = nil
    local peacefulWarKinds, peacefulTotal = countWarKinds()
    local peaceShare = peacefulWarKinds / math.max(1, peacefulTotal)
    local raidShare = raidedWarKinds / math.max(1, raidedTotal)
    local capShare = capturedWarKinds / math.max(1, capturedTotal)
    check(raidShare > peaceShare,
        string.format("Raided system shifts board toward wartime kinds (%.1f%% > %.1f%%)", raidShare * 100, peaceShare * 100))
    check(capShare > peaceShare,
        string.format("Captured system shifts board toward wartime kinds (%.1f%% > %.1f%%)", capShare * 100, peaceShare * 100))
end

------------------------------------------------------------------------------
-- 2. Hideout truce suppression and stale-offer pruning
------------------------------------------------------------------------------
do
    resetPolities()
    ContractBoard:reset()
    rawGame.currentSystemId = 1

    -- Without truce, hideout draws raid and hit offers
    local raidOffer = ContractBoard:draw(game, hideoutDock, "raid", 1)
    local hitOffer = ContractBoard:draw(game, hideoutDock, "hit", 1)
    check(raidOffer ~= nil and hitOffer ~= nil, "Hideout draws raid and hit offers without truce")
    assert(raidOffer and hitOffer)
    check(ContractBoard:offerValid(game, hideoutDock, raidOffer), "Raid offer valid before truce")
    check(ContractBoard:offerValid(game, hideoutDock, hitOffer), "Hit offer valid before truce")

    -- Seed the hideout board with those offers, then sign a bilateral truce between p3 and p1
    ContractBoard.boards[hideoutDock.key] = {
        offers = { raidOffer, hitOffer },
        checkedAt = rawGame.simTime,
    }
    Polities:setStance("p3", "p1", "truce", Polities.rounds + 10)
    check(Polities:isTruce("p3", "p1") == true, "Polities:isTruce active between hideout clan p3 and owner p1")

    -- Existing raid/hit offers must be invalid and pruned
    check(not ContractBoard:offerValid(game, hideoutDock, raidOffer), "Raid offer invalidated by active truce")
    check(not ContractBoard:offerValid(game, hideoutDock, hitOffer), "Hit offer invalidated by active truce")
    check(ContractBoard:draw(game, hideoutDock, "raid", 1) == nil, "ContractBoard:draw blocks raid during truce")
    check(ContractBoard:draw(game, hideoutDock, "hit", 1) == nil, "ContractBoard:draw blocks hit during truce")

    local pruned = ContractBoard:redraw(game, hideoutDock)
    check(pruned >= 2, string.format("Hideout redraw pruned stale raid/hit offers (got %d)", pruned))
    local remaining = ContractBoard.boards[hideoutDock.key].offers
    local badCount = 0
    for _, o in ipairs(remaining) do
        if o.kind == "raid" or o.kind == "hit" then badCount = badCount + 1 end
    end
    check(badCount == 0, "Hideout board posts zero raid or hit contracts during active truce")
end

------------------------------------------------------------------------------
-- 3. War-reactive BountyBoard tier shift, payout scaling, and voucher carry-through
------------------------------------------------------------------------------
do
    resetPolities()
    BountyBoard:reset()
    rawGame.currentSystemId = 1

    -- Peaceful baseline at hostility 1 (tiers [1, 2], base credits 1500 / 3000)
    local peaceTierSum, peaceRewardSum, peaceCount = 0, 0, 0
    for trial = 1, 25 do
        BountyBoard:reset()
        rawGame.simTime = 2000 + trial * 20
        BountyBoard:prune(game)
        for _, o in ipairs(BountyBoard.offers) do
            if o.systemId == 1 then
                peaceTierSum = peaceTierSum + o.tier
                peaceRewardSum = peaceRewardSum + o.reward
                peaceCount = peaceCount + 1
                check(o.reward == BountyBoard.tier(o.tier).credits,
                    "Peacetime bounty payout matches base tier credits")
            end
        end
    end

    -- Raided system 1: tiers shift up by +1 and payout boosted by 1.25x
    Polities.hold[1].lastRaidRound = Polities.rounds - 1
    Polities.hold[1].lastRaidAttacker = "p3"
    local raidTierSum, raidRewardSum, raidCount = 0, 0, 0
    local sampleRaidOffer = nil
    for trial = 1, 25 do
        BountyBoard:reset()
        rawGame.simTime = 3000 + trial * 20
        BountyBoard:prune(game)
        for _, o in ipairs(BountyBoard.offers) do
            if o.systemId == 1 then
                raidTierSum = raidTierSum + o.tier
                raidRewardSum = raidRewardSum + o.reward
                raidCount = raidCount + 1
                if not sampleRaidOffer then sampleRaidOffer = o end
                check(o.warState == "raided", "Raided bounty offer records warState='raided'")
                check(o.reward > BountyBoard.tier(o.tier).credits,
                    "Raided bounty payout exceeds base tier credits")
            end
        end
    end
    check(peaceCount > 0 and raidCount > 0, "Collected peaceful and raided bounty samples")
    check((raidTierSum / math.max(1, raidCount)) > (peaceTierSum / math.max(1, peaceCount)),
        "Raided system shifts bounty tiers higher than peaceful system")
    check((raidRewardSum / math.max(1, raidCount)) > (peaceRewardSum / math.max(1, peaceCount)),
        "Raided system increases average bounty payout over peaceful system")

    -- Verify voucher carries wartime contract.reward through BountyBoard:claim
    assert(sampleRaidOffer ~= nil)
    BountyBoard:reset()
    BountyBoard.offers[1] = sampleRaidOffer
    local rawFakeRecord = { label = sampleRaidOffer.callsign, faction = "p3" }
    local fakeRecord = rawFakeRecord --[[@as NpcRecord]]
    rawset(rawGame, "spawnBountyTarget", function() return fakeRecord end)
    local okAcc = BountyBoard:accept(sampleRaidOffer, game)
    check(okAcc == true, "Accepted wartime bounty offer")
    local _, voucher = BountyBoard:claim(fakeRecord)
    check(voucher ~= nil and voucher.credits == sampleRaidOffer.reward,
        "Claimed bounty voucher preserves wartime boosted reward")
end

------------------------------------------------------------------------------
-- 4. Vanguard combat track, 1.0x combat contract XP, and BountyBoard:cash XP
------------------------------------------------------------------------------
do
    resetPolities()
    ProfessionTracks:reset()
    BountyBoard:reset()
    ContractBoard:reset()
    PlayerWallet:reset()
    Reputation:reset()
    FactionRanks:reset()
    alerts = {}

    local allTracks = ProfessionTracks:all()
    local foundVanguard = nil
    for _, t in ipairs(allTracks) do
        if t.id == "vanguard" then foundVanguard = t break end
    end
    check(foundVanguard ~= nil and foundVanguard.maxRank == 5,
        "ProfessionTracks:all() includes 5-rank 'vanguard' combat track")
    check(ProfessionTracks:multiplier("vanguard") == 1.0,
        "Vanguard multiplier starts at 1.0 at Rank 1")

    -- Combat contracts map to vanguard at 1.0x tier XP (25..200)
    ---@type ContractKind[]
    local combatKinds = { "escort", "raid", "hit" }
    for _, kind in ipairs(combatKinds) do
        local track1, xp1 = ContractBoard.xpReward({
            kind = kind, title = "Test", reward = 1000, tier = 1,
            issuerKey = "st_1", issuerLabel = "Solis Prime", issuerSystem = 1,
        })
        local track5, xp5 = ContractBoard.xpReward({
            kind = kind, title = "Test", reward = 1000, tier = 5,
            issuerKey = "st_1", issuerLabel = "Solis Prime", issuerSystem = 1,
        })
        check(track1 == "vanguard" and xp1 == 25,
            string.format("Tier 1 %s awards 25 vanguard XP (got %s, %d)", kind, tostring(track1), xp1))
        check(track5 == "vanguard" and xp5 == 200,
            string.format("Tier 5 %s awards 200 vanguard XP (got %s, %d)", kind, tostring(track5), xp5))
    end

    -- Verify every bounty tier 1..7 awards monotonically increasing positive XP via BountyBoard:cash
    local prevXp = 0
    for tierIdx = 1, 7 do
        ProfessionTracks:reset()
        BountyBoard:reset()
        alerts = {}
        local t = BountyBoard.tier(tierIdx)
        BountyBoard.vouchers[1] = {
            callsign = "Target-" .. tostring(tierIdx),
            tier = tierIdx,
            credits = t.credits,
            standing = t.standing,
            commendations = t.commendations,
        }
        local paid = BountyBoard:cash(game)
        local rankAfter, _, xpAfter = ProfessionTracks:status("vanguard")
        check(paid ~= nil and (paid.xp or 0) > prevXp and xpAfter == (paid.xp or 0),
            string.format("Bounty tier %d (%s) awards %d vanguard XP on cash-in", tierIdx, t.name, xpAfter))
        prevXp = xpAfter
        if xpAfter >= 100 then
            check(rankAfter >= 2 and #alerts >= 1 and alerts[1].title == "RANK UP",
                string.format("Cashing tier %d (%s) voucher triggers RANK UP alert", tierIdx, t.name))
        end
    end

    -- Verify multiplier scales up after rank-up and save/restore preserves vanguard XP
    ProfessionTracks:reset()
    ProfessionTracks:addXp("vanguard", 2000, game)
    local maxRank = ProfessionTracks:status("vanguard")
    check(maxRank == 5 and math.abs(ProfessionTracks:multiplier("vanguard") - 1.16) < 1e-6,
        "Vanguard Rank 5 provides 1.16x (+16%) combat damage multiplier")
    local savedProf = ProfessionTracks:save()
    ProfessionTracks:reset()
    ProfessionTracks:restore(savedProf)
    local restoredRank, _, restoredXp = ProfessionTracks:status("vanguard")
    check(restoredRank == 5 and restoredXp == 2000,
        "ProfessionTracks save/restore preserves vanguard rank and XP")
    -- Backward compatibility: legacy save without vanguard loads cleanly
    ProfessionTracks:restore({ prospector = 150 })
    local legRank, _, legXp = ProfessionTracks:status("vanguard")
    check(legRank == 1 and legXp == 0,
        "Legacy ProfessionTracks save without vanguard loads cleanly at Rank 1")
end

------------------------------------------------------------------------------
-- 5. Escort deadline scaling, smuggle tier upgrade, and exhausted survey fallback
------------------------------------------------------------------------------
do
    resetPolities()
    ContractBoard:reset()
    SystemSurveyLog:reset()
    FactionRanks:reset()
    rawGame.currentSystemId = 1

    -- 5a. Escort deadline scales with tierCfg.deadlineMult
    local escortT1 = ContractBoard:draw(game, lawfulDock, "escort", 1)
    local escortT5 = ContractBoard:draw(game, lawfulDock, "escort", 5)
    assert(escortT1 and escortT5)
    check(escortT1.duration == 900, string.format("Tier 1 escort duration is 900s (got %s)", tostring(escortT1.duration)))
    check(escortT5.duration == 630, string.format("Tier 5 escort duration scales with deadlineMult to 630s (got %s)", tostring(escortT5.duration)))

    -- 5b. Smuggle upgrades tier from destination hostility (matching courier)
    local origStations = GalaxyEconomy.stations
    GalaxyEconomy.stations = {
        st_hostile = {
            label = "Vanguard Hub",
            systemId = 3,
            at = 0,
            stock = {},
            target = {},
            recipes = {},
            seed = 1,
        },
    }
    -- Give player rank 3 with hideout faction p3 so Tier 3+ is eligible when destination hostility is 3
    FactionRanks:addMerit("p3", 500)
    -- Only include hideout dock in local docks so smuggle must pick remote hostile system 3
    local origDocks = rawGame.npcs.places.docks
    rawGame.npcs.places.docks = { hideoutDock }
    local sawUpgradedSmuggle = false
    for _ = 1, 30 do
        local smug = ContractBoard:draw(game, hideoutDock, "smuggle")
        if smug and (smug.tier or 1) >= 3 then
            sawUpgradedSmuggle = true
            break
        end
    end
    check(sawUpgradedSmuggle, "Smuggle from low-hostility system to hostility-3 destination upgrades contract tier")
    rawGame.npcs.places.docks = origDocks
    GalaxyEconomy.stations = origStations

    -- 5c. Exhausted fallback survey system sets required = 0 and completes cleanly on system visit
    ContractBoard:reset()
    SystemSurveyLog:reset()
    rawGame.currentSystemId = 1
    -- Mark all reachable systems (2, 3, 4) as having 1 discoverable and already logged + sold
    for _, sysId in ipairs({ 2, 3, 4 }) do
        rawset(galaxy.systems[sysId], "discoverables", 1)
        SystemSurveyLog:recordResource(sysId, 1, "ore", 0, game)
        SystemSurveyLog:markSoldTo(sysId, "p1", rawGame.simTime)
    end
    local surveyOffers = ContractBoard:surveyBoard(game, lawfulDock)
    check(#surveyOffers >= 1, "surveyBoard draws fallback survey offer when all systems are exhausted")
    local fallbackOffer = surveyOffers[1]
    assert(fallbackOffer and fallbackOffer.surveySystems and #fallbackOffer.surveySystems >= 1)
    for _, t in ipairs(fallbackOffer.surveySystems) do
        check(t.required == 0, string.format("Exhausted fallback target %d has required = 0 (got %s)", t.id, tostring(t.required)))
    end
    local okAcc = ContractBoard:acceptSurvey(game, lawfulDock, fallbackOffer)
    check(okAcc == true, "Accepted fallback survey contract")
    for _, t in ipairs(fallbackOffer.surveySystems) do
        check(t.required == 0 and not t.visited, "initSurveyTargetsOnAccept keeps required = 0 and visited = false")
    end

    -- Snapshot/restore preserves required = 0
    local snapZero = ContractBoard:snapshot()
    ContractBoard:reset()
    ContractBoard:restore(snapZero)
    local restoredFallback = ContractBoard.contracts[1]
    assert(restoredFallback and restoredFallback.surveySystems)
    check(restoredFallback.surveySystems[1].required == 0,
        "ContractBoard:restore preserves required = 0 for exhausted fallback survey targets")

    -- Visiting each target system completes the contract cleanly
    for _, t in ipairs(restoredFallback.surveySystems) do
        rawGame.currentSystemId = t.id
        SystemSurveyLog:recordSystemVisit(game)
    end
    rawGame.currentSystemId = 1
    check(restoredFallback.ready == true and ContractBoard:canDeliver(game, lawfulDock, restoredFallback),
        "Exhausted fallback survey contract completes cleanly upon visiting target systems")

    for _, sysId in ipairs({ 2, 3, 4 }) do
        rawset(galaxy.systems[sysId], "discoverables", nil)
    end
end

print(string.format("test-war-reactive-boards-and-vanguard: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
