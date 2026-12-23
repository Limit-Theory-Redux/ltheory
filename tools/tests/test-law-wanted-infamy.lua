--[[----------------------------------------------------------------------------
  test-law-wanted-infamy: headless domain tests for Law, Fame, and Polity
  influence modules:
    - Modules.NPC.Wanted
    - Modules.NPC.Infamy
    - Modules.NPC.Renown
    - Modules.NPC.PirateLord
    - Modules.NPC.Influence

  Usage:
      luajit tools/tests/test-law-wanted-infamy.lua
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-law%-wanted%-infamy%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path

local HeadlessWorld = require("lib.headless-world")
HeadlessWorld.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })
require("Shared.Definitions")

local Wanted = require("Modules.NPC.Wanted")
local Infamy = require("Modules.NPC.Infamy")
local Renown = require("Modules.NPC.Renown")
local PirateLord = require("Modules.NPC.PirateLord")
local Influence = require("Modules.NPC.Influence")
local Factions = require("Modules.NPC.Factions")
local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local Reputation = require("Modules.NPC.Reputation")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Relief = require("Modules.Economy.Managers.Relief")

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

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-4)
end

-- Seed a deterministic galaxy & polity state for Factions/Polities/Influence
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local galaxy = GalaxyGenerator:generate(1337, { position = Position(0, 0, 0), name = "Solis" }, UniverseScaleConfig.universe, Config.game.galaxy)
Polities:generate(galaxy, 1337)
local testSystemId = 1
Polities.currentId = testSystemId

-- ============================================================================
print("Test 1: Wanted heat, star thresholds, fines, decay, hostility, snapshot")
-- ============================================================================
do
    Wanted:reset()
    Infamy:reset()
    Reputation:reset()
    Wanted.systemId = testSystemId
    Wanted.listeners = {}

    ---@type { sys: integer, before: integer, after: integer }[]
    local events = {}
    Wanted:onChange(function(sysId, oldStars, newStars)
        events[#events + 1] = { sys = sysId, before = oldStars, after = newStars }
    end)

    check(Wanted:heatIn(testSystemId) == 0 and Wanted:stars(testSystemId) == 0,
        "Wanted starts at 0 heat and 0 stars")
    check(Wanted:fine(testSystemId) == 0, "Wanted fine is 0 with no heat")
    check(Wanted.isLawful(Factions.Security) == true, "Security is a lawful faction")
    check(Wanted.isLawful(Factions.Pirate) == false, "Pirate is not a lawful faction")
    check(Wanted:hostileToPlayer(Factions.Security) == false, "Security not hostile at 0 stars")

    -- Commit a crime and verify heat, stars, infamy, pirate standing, and listener
    local added = Wanted:crime("kill", 1, testSystemId)
    check(added > 0, string.format("Wanted:crime('kill') adds positive heat (%.1f)", added))
    check(Wanted:heatIn(testSystemId) >= added, "heatIn reflects added crime heat")
    check(Wanted:stars(testSystemId) >= 1, "kill crime raises at least 1 star")
    check(Wanted:fine(testSystemId) > 0 and Wanted:fine(testSystemId) % 50 == 0,
        string.format("fine is positive multiple of 50 (%d)", Wanted:fine(testSystemId)))
    check(Wanted:hostileToPlayer(Factions.Security) == true, "Security is hostile at >= 1 star")
    check(#events >= 1 and events[1].before == 0 and events[1].after >= 1,
        "onChange listener fired on star transition")
    check(Infamy.points > 0, "Wanted:crime also grants Infamy points")

    -- Heat decays faster when player is in another system
    local otherSystemId = 2
    Wanted:setHeat(testSystemId, 40)
    Wanted:setHeat(otherSystemId, 40)
    Wanted:update(10)
    check(Wanted:heatIn(otherSystemId) < Wanted:heatIn(testSystemId),
        string.format("away system cools faster (away=%.2f < current=%.2f)",
            Wanted:heatIn(otherSystemId), Wanted:heatIn(testSystemId)))

    -- Snapshot / restore round-trip
    local snap = Wanted:snapshot()
    local savedHeat = Wanted:heatIn(testSystemId)
    Wanted:clear(testSystemId)
    check(Wanted:heatIn(testSystemId) == 0 and Wanted:stars(testSystemId) == 0,
        "Wanted:clear removes heat and stars")
    Wanted:restore(snap)
    check(approx(Wanted:heatIn(testSystemId), savedHeat, 1e-6),
        "Wanted snapshot/restore preserves heat")
    Wanted.listeners = {}
end

-- ============================================================================
print("Test 2: Infamy and Renown ladders, perks, and Black Flag gating")
-- ============================================================================
do
    Infamy:reset()
    Renown:reset()
    PlayerFaction:reset()

    check(Infamy:level() == 1, "Infamy starts at level 1")
    check(Infamy:perkText():find("barely know") ~= nil, "low Infamy perk text reflects unknown status")

    Infamy:crime(20)
    local afterCrime = Infamy.points
    Infamy:fenced(10000)
    local afterFence = Infamy.points
    Infamy:job()
    check(afterCrime > 0 and afterFence > afterCrime and Infamy.points > afterFence,
        "Infamy accumulates from crime, fencing, and pirate jobs")

    local terrorLevel = Config.game.infamy.terrorFrom
    local blackFlagLevel = Config.game.infamy.blackFlag
    check(Infamy:perkTextAt(terrorLevel):find("terror") ~= nil, "perkTextAt(terrorFrom) mentions terror")
    check(Infamy:perkTextAt(blackFlagLevel):find("Black Flag") ~= nil, "perkTextAt(blackFlag) mentions Black Flag")

    -- Renown progression and payout scaling
    check(Renown:open() == true, "Renown is open before flying the Black Flag")
    check(approx(Renown:payout(), 1.0, 1e-6), "Renown payout starts at 1.0x")
    Renown:vouchers(3)
    local afterVouchers = Renown.points
    Renown:kill()
    local afterKill = Renown.points
    Renown:job()
    check(afterVouchers > 0 and afterKill > afterVouchers and Renown.points > afterKill,
        "Renown accumulates from vouchers, kills, and realm jobs")

    -- Push Renown to deputyFrom rank
    local deputyLevel = Config.game.renown.deputyFrom
    local deputyThreshold = Renown:rankAt(deputyLevel).at
    Renown:earn(deputyThreshold)
    check(Renown:deputised() == true, "Renown:deputised() true at deputyFrom rank")
    check(Renown:payout() > 1.0, string.format("Renown payout scales above 1.0x (%.2fx)", Renown:payout()))
    check(Renown:perkText():find("cheaper realm charter") ~= nil, "Renown perkText includes charter discount")

    -- Flying the Black Flag freezes Renown
    PlayerFaction.founded = true
    PlayerFaction.path = "pirate"
    check(Renown:open() == false, "Renown:open() is false under the Black Flag")
    local frozenPts = Renown.points
    Renown:vouchers(5)
    Renown:kill()
    Renown:job()
    check(Renown.points == frozenPts, "Renown does not increase while flying the Black Flag")
    check(Renown:perkText():find("frozen") ~= nil, "Renown perkText notes frozen status under Black Flag")

    PlayerFaction:reset()
end

-- ============================================================================
print("Test 3: PirateLord dens, fences, contraband pricing, stock, snapshot")
-- ============================================================================
do
    PirateLord:reset()
    PlayerFaction:reset()

    local hideoutDock = { key = "sys1:hideout_1", systemId = 1, label = "Redfang Den", hideout = true }
    local outpostDock = { key = "sys1:outpost_1", systemId = 1, label = "Freeport", outpost = true }

    check(PirateLord:ownsFence(hideoutDock --[[@as StationDock]]) == false,
        "unseized hideout fence is not owned by player")
    local clanRate, clanSell, clanBuy = PirateLord:fenceRates(hideoutDock --[[@as StationDock]])
    check(clanBuy > clanSell, string.format("clan contraband buy > sell (%.2f > %.2f)", clanBuy, clanSell))

    -- Seize hideout
    PirateLord.seized[hideoutDock.key] = { systemId = 1, label = hideoutDock.label, clan = "p3" }
    check(PirateLord:seizedIn(1) == 1 and #PirateLord:dens() == 1, "seized hideout appears in dens() and seizedIn()")
    check(PirateLord:ownsFence(hideoutDock --[[@as StationDock]]) == true, "seized hideout fence is owned by player")
    local ownRate, ownSell, ownBuy = PirateLord:fenceRates(hideoutDock --[[@as StationDock]])
    check(ownRate >= clanRate, string.format("own fence rate >= clan rate (%.2f >= %.2f)", ownRate, clanRate))
    check(ownBuy > ownSell, "own fence contraband buy > sell")

    -- Outpost fence requires Black Flag
    check(PirateLord:ownsFence(outpostDock --[[@as StationDock]]) == false, "outpost fence not pirate-owned without Black Flag")
    PlayerFaction.founded = true
    PlayerFaction.path = "pirate"
    check(PirateLord:ownsFence(outpostDock --[[@as StationDock]]) == true, "outpost fence owned under Black Flag")

    -- Deterministic contraband demand & prices
    local m1 = PirateLord:contrabandDemand(42, 1, 4, 101)
    local m2 = PirateLord:contrabandDemand(42, 1, 4, 101)
    check(approx(m1, m2, 1e-9), "contrabandDemand is deterministic for fixed seed/system/item")
    check(PirateLord:contrabandDemandLabel(1.25) == "high demand", "demand label for 1.25 is high demand")
    check(PirateLord:contrabandDemandLabel(0.85) == "low demand", "demand label for 0.85 is low demand")
    check(PirateLord:contrabandDemandLabel(1.00) == "steady demand", "demand label for 1.00 is steady demand")

    local sPrice, bPrice = PirateLord:contrabandPrices(hideoutDock --[[@as StationDock]], 101, 1000, 42, 1, 4)
    check(sPrice >= 1 and bPrice > sPrice,
        string.format("contrabandPrices strictly enforces buy > sell (%d > %d)", bPrice, sPrice))

    -- Contraband stock depletion and lazy restocking over time
    local capAvail, cap = PirateLord:contrabandStock(hideoutDock.key, 101, 0)
    check(capAvail == cap and cap > 0, string.format("initial contraband stock at cap (%d)", cap))
    local okTake, rem = PirateLord:takeContrabandStock(hideoutDock.key, 101, 3, 100)
    check(okTake and rem == cap - 3, "takeContrabandStock deducts 3 units")
    local okFail = PirateLord:takeContrabandStock(hideoutDock.key, 101, cap + 1, 100)
    check(okFail == false, "takeContrabandStock rejects over-purchase")
    local restockEvery = (Config.game.hideouts.contrabandStock and Config.game.hideouts.contrabandStock.restockEvery) or 600
    local laterAvail = PirateLord:contrabandStock(hideoutDock.key, 101, 100 + restockEvery * 2)
    check(laterAvail == cap - 1, string.format("contraband stock replenishes lazily (%d == %d)", laterAvail, cap - 1))

    -- Snapshot / restore
    local snap = PirateLord:snapshot()
    PirateLord:reset()
    check(#PirateLord:dens() == 0, "PirateLord:reset clears seized dens")
    PirateLord:restore(snap)
    check(PirateLord:seizedIn(1) == 1, "PirateLord snapshot/restore restores seized dens")
    local restoredAvail = PirateLord:contrabandStock(hideoutDock.key, 101, 100 + restockEvery * 2)
    check(restoredAvail == laterAvail, "PirateLord snapshot/restore preserves contraband stock")
    PlayerFaction:reset()
end

-- ============================================================================
print("Test 4: Influence hooks (contracts, bounties, trade, outposts, terror)")
-- ============================================================================
do
    Polities:generate(galaxy, 1337)
    Polities.currentId = testSystemId
    PlayerFaction:reset()
    Infamy:reset()
    Relief:reset()

    ---@param sysId integer
    ---@return number
    local function playerShare(sysId)
        return Polities:shareOf(sysId, Polities.PLAYER)
    end

    local s0 = playerShare(testSystemId)
    ---@type Contract
    local baseContract = {
        kind = "courier",
        title = "Supply Run",
        reward = 1000,
        issuerKey = "st_1",
        issuerLabel = "Station Alpha",
        issuerSystem = testSystemId,
        shortage = false,
    }
    Influence.contract(baseContract)
    local s1 = playerShare(testSystemId)
    check(s1 > s0, string.format("Influence.contract increases player share (%.4f -> %.4f)", s0, s1))

    -- Grateful system amplifies contract influence
    Relief.grateful[testSystemId] = 999999
    Relief.now = 100
    local gainNormal = s1 - s0
    Influence.contract(baseContract)
    local gainGrateful = playerShare(testSystemId) - s1
    check(gainGrateful > gainNormal,
        string.format("grateful system boosts contract influence (%.4f > %.4f)", gainGrateful, gainNormal))
    Relief:reset()

    -- Bounties, trade (with guild cut), outposts, chart, intel
    local sBeforeBounty = playerShare(testSystemId)
    Influence.bounties(2)
    check(playerShare(testSystemId) > sBeforeBounty, "Influence.bounties increases player share")

    local sBeforeTrade = playerShare(testSystemId)
    local guildBefore = Polities:shareOf(testSystemId, Polities.GUILD)
    Influence.trade(50000, true)
    check(playerShare(testSystemId) > sBeforeTrade, "Influence.trade increases player share")
    check(Polities:shareOf(testSystemId, Polities.GUILD) >= guildBefore, "Influence.trade also credits Guild share")

    local sBeforeOutpost = playerShare(testSystemId)
    Influence.outposts({ testSystemId }, 5)
    check(playerShare(testSystemId) > sBeforeOutpost, "Influence.outposts increases player share")

    local sBeforeChart = playerShare(testSystemId)
    Influence.chart()
    check(playerShare(testSystemId) > sBeforeChart, "Influence.chart increases player share")

    local sBeforeIntel = playerShare(testSystemId)
    Influence.intel()
    check(playerShare(testSystemId) > sBeforeIntel, "Influence.intel increases player share")

    -- Terrorizes gate & plunder/terror
    check(Influence.terrorizes() == false, "Influence.terrorizes() is false at low Infamy")
    local sBeforePlunder = playerShare(testSystemId)
    Influence.plunder()
    check(approx(playerShare(testSystemId), sBeforePlunder, 1e-9), "Influence.plunder no-ops when not terrorizing")

    local terrorThreshold = Infamy:rankAt(Config.game.infamy.terrorFrom).at
    Infamy:add(terrorThreshold)
    check(Influence.terrorizes() == true, "Influence.terrorizes() becomes true at terrorFrom Infamy rank")
    Influence.plunder()
    check(playerShare(testSystemId) > sBeforePlunder, "Influence.plunder gains share when terrorizing")

    local sBeforeTerror = playerShare(testSystemId)
    Influence.terror("security")
    check(playerShare(testSystemId) > sBeforeTerror, "Influence.terror('security') gains share")
end

print(string.format("\ntest-law-wanted-infamy: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
