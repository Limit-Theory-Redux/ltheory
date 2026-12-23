--[[----------------------------------------------------------------------------
  test-polity-war-bridge-and-comms.lua
  Headless LuaJIT test suite covering:
    1. Polities border-raid & territory-flip metadata + backward-compatible save/restore
    2. MarketEvents wartime triggers, deduplication, cooldowns, and price propagation
       to StationTradeSystem and GalaxyEconomy
    3. NpcSystem doctrine & raid role budgets with per-role spawn caps
    4. MarketSystem.playerRates bounded doctrine tariffs & wartime surcharges
    5. All 15 polity voiceTag archetypes, {rankAddress}/{rankObject}/{warStatus}/{shortage}
       rendering, zero verbatim codex ethos paste, and CommsData.voicedBucket fallback
    6. Situational station hail priority (raid, capture, shortage, rank)
    7. res/data/comms.toml validation: all base buckets >= 5 templates, zero
       unresolved braces or "unknown" tokens
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-polity%-war%-bridge%-and%-comms%.lua$")
    return dir or "."
end)()

---@type { setup: fun(opts: { repoRoot: string, loadGameConfig: boolean }) }
local HeadlessEnv = dofile(repoRoot .. "/tools/lib/headless_env.lua")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true })

local nameCount = 0
package.loaded["Core.ECS.Words"] = {
    getCoolName = function()
        nameCount = nameCount + 1
        return "System " .. nameCount
    end,
}
package.loaded["Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator"] = {
    ---@param rng HeadlessRNG
    ---@param _ string|nil
    ---@param radius number
    ---@return { x: number, y: number, z: number }
    universePosition = function(rng, _, radius)
        local d = rng:getDir3()
        local r = radius * rng:getUniform() ^ (1 / 3)
        return { x = d.x * r, y = d.y * r, z = d.z * r }
    end,
}
package.loaded["Shared.Audio.Sfx"] = setmetatable({}, { __index = function() return function() end end })

require("Shared.Definitions")
local Polities = require("Modules.NPC.Polities")
local PolityDoctrines = require("Modules.NPC.PolityDoctrines")
local Reputation = require("Modules.NPC.Reputation")
local FactionRanks = require("Modules.NPC.FactionRanks")
local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local CommsData = require("Shared.Data.CommsData")
local Comms = require("Modules.NPC.Comms")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local StockComponent = require("Modules.Economy.Components.StockComponent")
local Items = require("Shared.Registries.Items")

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

---@param seed integer
---@return Galaxy
local function makeGalaxy(seed)
    return GalaxyGenerator:generate(seed * 7777, { position = Position(0, 0, 0), name = "Home" },
        ScaleConfig.universe, Config.game.galaxy)
end

-- ---------------------------------------------------------------------------
-- Test 1: Polities raid/transfer metadata & save/restore backward compatibility
-- ---------------------------------------------------------------------------
print("Test 1: Polities raid/transfer metadata & save/restore")
Polities:reset()
MarketEvents:reset()
local g1 = makeGalaxy(11)
Polities:generate(g1, 11, nil, 1)

-- Run ticks until at least one campaign strike records raid metadata
local raidedSysId = nil
for i = 1, 25 do
    Polities:tick(RNG.Create(500 + i * 97))
    for sysId, h in pairs(Polities.hold) do
        if h.lastRaidRound ~= nil then
            raidedSysId = sysId
            break
        end
    end
    if raidedSysId then break end
end
check(raidedSysId ~= nil, "campaign strike records lastRaidRound on target system hold")
if raidedSysId then
    local raid = Polities:recentRaid(raidedSysId)
    check(raid ~= nil and raid.attacker ~= nil, "recentRaid returns attacker and round metadata")
    local tag, summary = Polities:warStatus(raidedSysId)
    check(tag == "raided" and summary:find("border raid") ~= nil, "warStatus reports raided state")
end

-- Trigger a transfer on a non-home system and check prevOwner + MarketEvents hook
local flipSysId = 2
local oldOwner = Polities:ownerOf(flipSysId)
local newOwner = nil
for _, p in ipairs(Polities.list) do
    if p.id ~= (oldOwner and oldOwner.id) then
        newOwner = p
        break
    end
end
MarketEvents:reset()
MarketEvents.now = 1000
MarketEvents.liveSystem = flipSysId
check(oldOwner ~= nil and newOwner ~= nil, "found distinct old and new polities for transfer test")
if oldOwner and newOwner then
    Polities:transfer(flipSysId, newOwner)
    local cap = Polities:recentCapture(flipSysId)
    check(cap ~= nil and cap.prevOwner == oldOwner.id and cap.owner == newOwner.id,
        "transfer records prevOwner and recentCapture metadata")

    -- Verify snapshot/restore round-trip preserves raid/capture metadata
    local snap = Polities:snapshot()
    local g1b = makeGalaxy(11)
    Polities:restore(snap)
    Polities:generate(g1b, 11, nil, 1)
    local restoredCap = Polities:recentCapture(flipSysId)
    check(restoredCap ~= nil and restoredCap.prevOwner == oldOwner.id,
        "snapshot/restore preserves prevOwner and since metadata")

    -- Verify backward compatibility with older saves lacking raid/capture fields
    for _, s in ipairs(snap.systems) do
        s.lastRaidRound = nil
        s.lastRaidAttacker = nil
        s.prevOwner = nil
    end
    local g1c = makeGalaxy(11)
    Polities:restore(snap)
    Polities:generate(g1c, 11, nil, 1)
    check(Polities.hold[flipSysId].prevOwner == nil and Polities.hold[flipSysId].lastRaidRound == nil,
        "older save without raid/capture metadata restores cleanly with nil defaults")
end

-- ---------------------------------------------------------------------------
-- Test 2: MarketEvents wartime triggers, dedup, cooldown & price propagation
-- ---------------------------------------------------------------------------
print("Test 2: MarketEvents wartime triggers & price propagation")
MarketEvents:reset()
MarketEvents.now = 2000
MarketEvents.liveSystem = flipSysId
local warEv = MarketEvents:triggerPolityWar(flipSysId, "capture", { systemName = "TestSys", now = 2000 })
check(warEv ~= nil and warEv.kind == "war_capture", "triggerPolityWar creates war_capture event")

local spikedItemId = warEv and next(warEv.items) or nil
check(spikedItemId ~= nil, "wartime market event targets concrete items")

-- Check deduplication: second call in same system returns nil
local dupEv = MarketEvents:triggerPolityWar(flipSysId, "raid", { systemName = "TestSys", now = 2005 })
check(dupEv == nil, "per-system deduplication blocks stacking simultaneous wartime events")

-- Check price propagation to MarketEvents:factor, StationTradeSystem, and GalaxyEconomy
if spikedItemId then
    local f = MarketEvents:factor(flipSysId, spikedItemId, 2000)
    check(f > 1.05 and f <= 1.90, string.format("MarketEvents:factor rises within bounds (%.2f)", f))

    local mockStock = StockComponent()
    local mockStation = ({
        systemHostility = 2,
        isHideout = false,
        get = function(_, cmp)
            if cmp == StockComponent then return mockStock end
            return nil
        end,
    }) --[[@as VirtualStation]]
    local priceWithEvent = StationTradeSystem:basePrice(mockStation, spikedItemId)
    local ledger = ({ systemId = flipSysId, hostility = 2, isHideout = false, stock = {}, target = {} }) --[[@as GalaxyLedger]]
    local galaxyPriceWithEvent = GalaxyEconomy.ledgerPrice(ledger, spikedItemId)

    -- Compare against baseline without event
    MarketEvents.events = {}
    local priceBaseline = StationTradeSystem:basePrice(mockStation, spikedItemId)
    local galaxyPriceBaseline = GalaxyEconomy.ledgerPrice(ledger, spikedItemId)
    check(priceWithEvent > priceBaseline, "wartime market event raises StationTradeSystem:basePrice")
    check(galaxyPriceWithEvent > galaxyPriceBaseline, "wartime market event raises GalaxyEconomy.ledgerPrice")

    -- Check per-system cooldown blocks immediate re-trigger after event ends
    local coolBlocked = MarketEvents:triggerPolityWar(flipSysId, "raid", { systemName = "TestSys", now = 2100 })
    check(coolBlocked == nil, "per-system wartime cooldown blocks immediate re-trigger")
    MarketEvents.now = 2700
    local afterCool = MarketEvents:triggerPolityWar(flipSysId, "raid", { systemName = "TestSys", now = 2700 })
    check(afterCool ~= nil and afterCool.kind == "war_raid", "wartime event triggers again after cooldown")
    check(MarketEvents:liveRoleBonus("pirate") >= 1 and MarketEvents:liveRoleBonus("security") >= 1,
        "war_raid grants liveRoleBonus for pirate and security")
end

-- ---------------------------------------------------------------------------
-- Test 3: NpcSystem doctrine & raid role budgets + spawn caps
-- ---------------------------------------------------------------------------
print("Test 3: NpcSystem doctrine & raid role budgets")
local loaded = package.loaded --[[@as table<string, { Render?: table<string, nil>, npcCount?: fun(...): number }|nil>]]
loaded["Modules.NPC.Systems.NpcSystem"] = nil
-- Provide minimal stubs for engine/rendering dependencies of NpcSystem.lua
for _, mod in ipairs({
    "Modules.Physics.Components",
    "Modules.Exploration.Managers.StarHazard",
    "Modules.Core.Components",
    "Modules.NPC.Actions",
    "Modules.Constructs.Components",
    "Modules.NPC.Components",
    "Modules.NPC.Jobs.Think",
    "Modules.NPC.Managers.GunshipRecipe",
    "Modules.Constructs.Managers.ArmedShipBuilder",
    "Modules.Constructs.Systems.WeaponBattery",
    "Modules.NPC.Managers.MiningField",
    "Modules.CelestialObjects.Managers.Moons",
    "Modules.Economy.Components",
    "Modules.NPC.Managers.Avoidance",
    "Modules.NPC.Managers.NpcWarp",
    "Modules.Economy.Managers.Demand",
    "Shared.Registries.Hulls",
}) do
    loaded[mod] = loaded[mod] or {}
end
loaded["Modules.Rendering.Components"] = loaded["Modules.Rendering.Components"] or { Render = {} }
loaded["Shared.GameRules"] = {
    npcCount = function(_, _, n) return n end,
}

local okNpc, npcMod = pcall(require, "Modules.NPC.Systems.NpcSystem")
local NpcSystem = okNpc and (npcMod --[[@as NpcSystem]]) or nil
check(okNpc and NpcSystem ~= nil and type(NpcSystem.desiredCount) == "function", "NpcSystem.desiredCount loads cleanly")
if okNpc and NpcSystem then
    local doctrines = PolityDoctrines.all()
    local sysId = 3
    local h = Polities.hold[sysId]
    local owner = Polities.byId[h.owner]
    local origLore = owner.lore
    local origKind = owner.kind
    h.lastRaidRound = nil
    h.since = nil
    MarketEvents:reset()

    local level3 = Config.game.hostility.levels[3] --[[@as { npcs: table<string, integer> }]]
    local fakeNpc = setmetatable({
        level = level3, -- Contested: security=1, pirate=3, trader=1
        systemId = sysId,
    }, { __index = NpcSystem }) --[[@as NpcSystem]]

    -- High patrol doctrine vs low patrol doctrine
    owner.lore = PolityDoctrines.buildLore(doctrines.byId["vanguard_crown"], RNG.Create(1), { name = "V", short = "V", capital = "C", trooper = "T" })
    local secHighPatrol = fakeNpc:desiredCount("security", sysId)
    owner.lore = PolityDoctrines.buildLore(doctrines.byId["dusk_smugglers"], RNG.Create(1), { name = "D", short = "D", capital = "C", trooper = "T" })
    local secLowPatrol = fakeNpc:desiredCount("security", sysId)
    check(secHighPatrol > secLowPatrol,
        string.format("high-patrol doctrine spawns more security (%d > %d)", secHighPatrol, secLowPatrol))

    -- High raid doctrine vs low raid doctrine
    owner.lore = PolityDoctrines.buildLore(doctrines.byId["cinder_reavers"], RNG.Create(1), { name = "R", short = "R", capital = "C", trooper = "T" })
    local pirHighRaid = fakeNpc:desiredCount("pirate", sysId)
    owner.lore = PolityDoctrines.buildLore(doctrines.byId["fortress_republic"], RNG.Create(1), { name = "F", short = "F", capital = "C", trooper = "T" })
    local pirLowRaid = fakeNpc:desiredCount("pirate", sysId)
    check(pirHighRaid > pirLowRaid,
        string.format("high-raid doctrine spawns more pirates (%d > %d)", pirHighRaid, pirLowRaid))

    -- Active raid bonus + cap verification
    local basePir = fakeNpc:desiredCount("pirate", sysId)
    h.lastRaidRound = Polities.rounds
    local raidedPir = fakeNpc:desiredCount("pirate", sysId)
    check(raidedPir == basePir + 1, string.format("active border raid adds pirate slot (%d -> %d)", basePir, raidedPir))

    -- Stack high-raid doctrine + raid + MarketEvents war_raid and verify cap (base + 3)
    owner.lore = PolityDoctrines.buildLore(doctrines.byId["cinder_reavers"], RNG.Create(1), { name = "R", short = "R", capital = "C", trooper = "T" })
    MarketEvents.liveSystem = sysId
    MarketEvents.now = 5000
    MarketEvents:triggerPolityWar(sysId, "raid", { systemName = "Test", now = 5000 })
    local cappedPir = fakeNpc:desiredCount("pirate", sysId)
    check(cappedPir <= (fakeNpc.level.npcs.pirate or 0) + 3,
        string.format("extra NPC spawns per role strictly capped (%d <= %d)", cappedPir, (fakeNpc.level.npcs.pirate or 0) + 3))

    owner.lore = origLore
    owner.kind = origKind
    h.lastRaidRound = nil
end

-- ---------------------------------------------------------------------------
-- Test 4: MarketSystem.playerRates doctrine tariffs & wartime surcharges
-- ---------------------------------------------------------------------------
print("Test 4: MarketSystem.playerRates doctrine tariffs & wartime surcharges")
MarketEvents:reset()
Reputation:reset()
local rateSysId = 4
local rateHold = Polities.hold[rateSysId]
local rateOwner = Polities.byId[rateHold.owner]
local origRateLore = rateOwner.lore
rateHold.lastRaidRound = nil
rateHold.since = nil
Polities.taken[rateOwner.id] = nil

local doctrinesAll = PolityDoctrines.all()
rateOwner.lore = PolityDoctrines.buildLore(doctrinesAll.byId["dusk_smugglers"], RNG.Create(2), { name = "S", short = "S", capital = "C", trooper = "T" })
local smugglerRates = MarketSystem.playerRates(rateSysId .. ":1")

rateOwner.lore = PolityDoctrines.buildLore(doctrinesAll.byId["charter_league"], RNG.Create(2), { name = "L", short = "L", capital = "C", trooper = "T" })
local leagueRates = MarketSystem.playerRates(rateSysId .. ":1")

rateOwner.lore = PolityDoctrines.buildLore(doctrinesAll.byId["vanguard_crown"], RNG.Create(2), { name = "V", short = "V", capital = "C", trooper = "T" })
local vanguardRates = MarketSystem.playerRates(rateSysId .. ":1")

check(smugglerRates.doctrineTariff >= 0.85 and smugglerRates.doctrineTariff < 1.0,
    string.format("dusk_smugglers has bounded trade-friendly tariff (%.3f)", smugglerRates.doctrineTariff))
check(leagueRates.doctrineTariff >= 0.85 and leagueRates.doctrineTariff < 1.0,
    string.format("charter_league has bounded trade-friendly tariff (%.3f)", leagueRates.doctrineTariff))
check(vanguardRates.doctrineTariff > 1.0 and vanguardRates.doctrineTariff <= 1.25,
    string.format("vanguard_crown has bounded higher tariff (%.3f)", vanguardRates.doctrineTariff))
check(vanguardRates.tariff > leagueRates.tariff,
    string.format("vanguard_crown tariff > charter_league tariff (%.3f > %.3f)", vanguardRates.tariff, leagueRates.tariff))

-- Raid blockade surcharge
rateHold.lastRaidRound = Polities.rounds
local raidRates = MarketSystem.playerRates(rateSysId .. ":1")
check(raidRates.warSurcharge == 0.15 and raidRates.tariff > vanguardRates.tariff,
    string.format("active border raid adds blockade surcharge (%.3f -> %.3f)", vanguardRates.tariff, raidRates.tariff))

-- Post-capture surcharge
rateHold.lastRaidRound = nil
rateHold.since = Polities.rounds
local capRates = MarketSystem.playerRates(rateSysId .. ":1")
check(capRates.warSurcharge == 0.12 and capRates.tariff > vanguardRates.tariff,
    string.format("recent capture adds post-capture surcharge (%.3f -> %.3f)", vanguardRates.tariff, capRates.tariff))

rateOwner.lore = origRateLore
rateHold.since = nil

-- ---------------------------------------------------------------------------
-- Test 5: All 15 voiceTag archetypes & token rendering (no braces / "unknown")
-- ---------------------------------------------------------------------------
print("Test 5: All 15 voiceTag archetypes & token rendering")
CommsData.reload()
FactionRanks:reset()

---@type PolityArchetype[]
local allArchs = {}
for _, a in ipairs(doctrinesAll.realms) do allArchs[#allArchs + 1] = a end
for _, a in ipairs(doctrinesAll.clans) do allArchs[#allArchs + 1] = a end
for _, a in ipairs(doctrinesAll.guilds) do allArchs[#allArchs + 1] = a end
check(#allArchs == 15, string.format("polity_doctrines.toml defines 15 archetypes (got %d)", #allArchs))

local testPolity = Polities.list[1]
local savedTestLore = testPolity.lore
local allVoiceOk = true
local noEthosPasted = true
local allRankRendered = true
local voiceCategories = { "station", "ship", "distress", "bounty", "contract" }

-- Verify typed spoken rank tokens ({rankAddress}, {rankObject}) for unranked + all 8 ranked titles
local securityPolity, piratePolity = nil, nil
for _, p in ipairs(Polities.list) do
    if p.kind == "security" and not securityPolity then securityPolity = p end
    if p.kind == "pirate" and not piratePolity then piratePolity = p end
end
check(securityPolity ~= nil and piratePolity ~= nil, "found security and pirate polities for rank token tests")

local rankMatrixOk = true
if securityPolity and piratePolity then
    local rankGame = ({ currentSystemId = 1, galaxy = g1, simTime = 100 }) --[[@as Meridian]]
    local unrankedSec = Comms.context(rankGame, { faction = securityPolity.id })
    if unrankedSec.rank ~= "pilot" or unrankedSec.rankAddress ~= "pilot" or unrankedSec.rankObject ~= "a pilot" then
        rankMatrixOk = false
        print(string.format("    bad unranked security tokens: rank=%s addr=%s obj=%s",
            unrankedSec.rank, unrankedSec.rankAddress, unrankedSec.rankObject))
    end
    local unrankedPir = Comms.context(rankGame, { faction = piratePolity.id })
    if unrankedPir.rank ~= "freelancer" or unrankedPir.rankAddress ~= "freelancer" or unrankedPir.rankObject ~= "a freelancer" then
        rankMatrixOk = false
        print(string.format("    bad unranked pirate tokens: rank=%s addr=%s obj=%s",
            unrankedPir.rank, unrankedPir.rankAddress, unrankedPir.rankObject))
    end

    local expectedSecurity = {
        { title = "Recognized", addr = "Recognized pilot", obj = "a Recognized pilot" },
        { title = "Trusted",    addr = "Trusted pilot",    obj = "a Trusted pilot" },
        { title = "Honored",    addr = "Honored pilot",    obj = "an Honored pilot" },
        { title = "Sworn",      addr = "Sworn pilot",      obj = "a Sworn pilot" },
    }
    for _, exp in ipairs(expectedSecurity) do
        local c = Comms.context(rankGame, { faction = securityPolity.id, rank = exp.title })
        if c.rank ~= exp.title or c.rankAddress ~= exp.addr or c.rankObject ~= exp.obj then
            rankMatrixOk = false
            print(string.format("    bad security rank '%s': addr=%s obj=%s", exp.title, c.rankAddress, c.rankObject))
        end
    end

    local expectedPirate = {
        { title = "Known",      addr = "Known freelancer",      obj = "a Known freelancer" },
        { title = "Blooded",    addr = "Blooded freelancer",    obj = "a Blooded freelancer" },
        { title = "Made",       addr = "Made freelancer",       obj = "a Made freelancer" },
        { title = "Bloodsworn", addr = "Bloodsworn freelancer", obj = "a Bloodsworn freelancer" },
    }
    for _, exp in ipairs(expectedPirate) do
        local c = Comms.context(rankGame, { faction = piratePolity.id, rank = exp.title })
        if c.rank ~= exp.title or c.rankAddress ~= exp.addr or c.rankObject ~= exp.obj then
            rankMatrixOk = false
            print(string.format("    bad pirate rank '%s': addr=%s obj=%s", exp.title, c.rankAddress, c.rankObject))
        end
    end
end
check(rankMatrixOk, "Comms.context populates {rankAddress} and {rankObject} with correct a/an articles across unranked and all 8 ranked titles")

-- Give player rank 1 with testPolity so FactionRanks:title resolves to a real title
FactionRanks:addMerit(testPolity.id, Config.game.factionGear.ranks[1])
local expectedRankTitle = FactionRanks:title(testPolity.id)
check(type(expectedRankTitle) == "string" and expectedRankTitle ~= "",
    "FactionRanks:title resolves for ranked player (" .. tostring(expectedRankTitle) .. ")")

local allWarStatuses = {
    "stable",
    "under border raid by Iron Wolves",
    "recently captured from Free League",
    "a contested border front",
    "under active frontier watch",
}
local sampleRanks = {
    "",
    "Recognized",
    "Trusted",
    "Honored",
    "Sworn",
    "Known",
    "Blooded",
    "Made",
    "Bloodsworn",
}

local bareRankTitles = {
    "Recognized", "Trusted", "Honored", "Sworn",
    "Known", "Blooded", "Made", "Bloodsworn",
}

---@param rendered string
---@return string|nil err
local function checkSpokenGrammar(rendered)
    if rendered:find("{", 1, true) or rendered:find("}", 1, true) then
        return "unresolved brace"
    end
    if rendered:lower():find("unknown", 1, true) then
        return "contains 'unknown'"
    end
    if rendered:find("touch%-down") then
        return "contains 'touch-down'"
    end
    if rendered:find("%sa Honored") or rendered:find("%sA Honored") then
        return "wrong article before Honored"
    end
    if rendered:find("%sfor pilot[%p%s]") or rendered:find("%sto pilot[%p%s]")
        or rendered:find("%sfor freelancer[%p%s]") or rendered:find("%sto freelancer[%p%s]") then
        return "articleless unranked noun after for/to"
    end
    for _, title in ipairs(bareRankTitles) do
        if rendered:find("%sfor " .. title .. "[%.,!:]")
            or rendered:find("%sto " .. title .. "[%.,!:]")
            or rendered:find("%sa " .. title .. " of%s")
            or rendered:find("%sa " .. title .. " on%s")
            or rendered:find("%sa " .. title .. "[%.,!]") then
            return "bare adjectival rank '" .. title .. "'"
        end
    end
    for _, ws in ipairs(allWarStatuses) do
        local esc = ws:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
        if rendered:find("stands " .. esc)
            or rendered:find("reads? " .. esc)
            or rendered:find("burns " .. esc)
            or rendered:find("things are " .. esc)
            or rendered:find("reflect " .. esc .. " conditions") then
            return "incompatible verb before warStatus"
        end
    end
    return nil
end

local voiceGrammarOk = true
for _, arch in ipairs(allArchs) do
    testPolity.lore = PolityDoctrines.buildLore(arch, RNG.Create(9), { name = "Test Polity", short = "Test", capital = "Prime", trooper = "Warden" })
    local vt = Comms.voiceTag(testPolity.id)
    if vt ~= arch.voiceTag then
        allVoiceOk = false
        print("    mismatch voiceTag for " .. arch.id)
    end
    local voiceGame = ({ currentSystemId = 1, galaxy = g1, simTime = 100 }) --[[@as Meridian]]
    local ctx = Comms.context(voiceGame, {
        faction = testPolity.id,
        callsign = "Vanguard-1",
        station = "Alpha Hub",
        victim = "Hauler-7",
        responder = "Patrol-2",
        target = "Corsair-9",
        destination = "Beta Gate",
    })
    if ctx.rank ~= expectedRankTitle then
        allRankRendered = false
    end
    for _, cat in ipairs(voiceCategories) do
        local bucket = CommsData.voicedBucket(vt, "hail", "station_neutral", nil, cat)
        if type(bucket) ~= "table" or #bucket == 0 then
            allVoiceOk = false
            print("    empty voice bucket for " .. vt .. "." .. cat)
        else
            for _, tpl in ipairs(bucket) do
                if tpl:find("{ethos}", 1, true) then
                    noEthosPasted = false
                    print("    raw {ethos} token in " .. vt .. "." .. cat .. ": " .. tpl)
                end
                local rendered = Comms.format(tpl, ctx)
                local err = checkSpokenGrammar(rendered)
                if err then
                    allVoiceOk = false
                    print("    bad render (" .. err .. ") for " .. vt .. "." .. cat .. ": " .. rendered)
                end
                if rendered:find(arch.ethos, 1, true) then
                    noEthosPasted = false
                    print("    verbatim codex ethos rendered for " .. vt .. "." .. cat .. ": " .. rendered)
                end
                -- Matrix check across warStatus states and rank states
                for _, ws in ipairs(allWarStatuses) do
                    for _, rk in ipairs(sampleRanks) do
                        local mCtx = Comms.context(voiceGame, {
                            faction = testPolity.id,
                            callsign = "Vanguard-1",
                            station = "Alpha Hub",
                            victim = "Hauler-7",
                            responder = "Patrol-2",
                            target = "Corsair-9",
                            destination = "Beta Gate",
                            warStatus = ws,
                            rank = rk ~= "" and rk or nil,
                        })
                        if rk == "" then
                            mCtx.rank = "pilot"
                            mCtx.rankAddress = "pilot"
                            mCtx.rankObject = "a pilot"
                        end
                        local mOut = Comms.format(tpl, mCtx)
                        local mErr = checkSpokenGrammar(mOut)
                        if mErr then
                            voiceGrammarOk = false
                            print("    matrix grammar error (" .. mErr .. ") for " .. vt .. "." .. cat .. ": " .. mOut)
                        end
                    end
                end
            end
        end
    end
end
check(allVoiceOk, "all 15 voiceTag archetypes have valid voice buckets across all 5 categories with zero raw braces or 'unknown'")
check(noEthosPasted, "zero spoken voice templates contain {ethos} or render verbatim arch.ethos codex blurbs")
check(voiceGrammarOk, "all 15 voiceTag archetypes render grammatically across all rank and warStatus combinations")
check(allRankRendered, "Comms.context populates {rank} from FactionRanks:title")

-- Verify fallback for missing voiceTag
local fallbackBucket = CommsData.voicedBucket("nonexistent_voice_tag", "hail", "station_neutral", nil, "station")
local baseNeutral = CommsData.bucket("hail", "station_neutral")
check(#fallbackBucket == #baseNeutral and fallbackBucket[1] == baseNeutral[1],
    "CommsData.voicedBucket falls back cleanly to base bucket for missing voiceTag")
testPolity.lore = savedTestLore

-- ---------------------------------------------------------------------------
-- Test 6: Situational station hail selection priority
-- ---------------------------------------------------------------------------
print("Test 6: Situational station hail selection")
MarketEvents:reset()
Reputation:reset()
FactionRanks:reset()
local hailSysId = 5
local hailHold = Polities.hold[hailSysId]
local hailFaction = hailHold.owner
local mockGame = ({ currentSystemId = hailSysId, galaxy = g1, simTime = 500 }) --[[@as Meridian]]
local dock = { faction = hailFaction, label = "Frontier Port", key = hailSysId .. ":1" }

-- Clean state -> station_neutral
hailHold.lastRaidRound = nil
hailHold.since = nil
local kNeutral, vNeutral = Comms.selectStationHail(mockGame, dock)
check(kNeutral == "station_neutral" and vNeutral == true, "normal station hail selects station_neutral with voice overlay")

-- Ranked player -> station_ranked (with voice overlay)
FactionRanks:addMerit(hailFaction, Config.game.factionGear.ranks[1])
local kRanked, vRanked = Comms.selectStationHail(mockGame, dock)
check(kRanked == "station_ranked" and vRanked == true,
    "ranked player selects station_ranked with voice overlay enabled")

-- Market shortage -> station_shortage (higher priority than rank, with voice overlay & shortage preserved)
local shortageItem = Items:getDefinition(1)
check(shortageItem ~= nil, "item definition 1 exists for shortage test")
if shortageItem then
    MarketEvents.now = 500
    MarketEvents.events = {
        {
            id = 99,
            kind = "famine",
            systemId = hailSysId,
            items = { [shortageItem.id] = true },
            factor = 2.0,
            startsAt = 0,
            endsAt = 2000,
            title = "Supply crisis",
            text = "Shortage",
        },
    }
    local kShortage, vShortage, shortageName = Comms.selectStationHail(mockGame, dock)
    check(kShortage == "station_shortage" and vShortage == true and shortageName == shortageItem.displayName,
        "market shortage selects station_shortage with voice overlay and item name (" .. tostring(shortageName) .. ")")
    local shortageAlwaysVisible = true
    for trial = 1, 20 do
        local hailText = Comms.formatStationHail(mockGame, dock, "shortage-seed-" .. trial)
        if not hailText:find(shortageItem.displayName, 1, true) then
            shortageAlwaysVisible = false
            break
        end
    end
    check(shortageAlwaysVisible, "Comms.formatStationHail always surfaces shortage item even when voice overlay is picked")
end

-- Recent capture -> station_captured (higher priority than shortage)
hailHold.since = Polities.rounds
local kCaptured = Comms.selectStationHail(mockGame, dock)
check(kCaptured == "station_captured", "recent capture selects station_captured over shortage/neutral")

-- Active border raid -> station_raid (highest situational war priority)
hailHold.lastRaidRound = Polities.rounds
local kRaid = Comms.selectStationHail(mockGame, dock)
check(kRaid == "station_raid", "active border raid selects station_raid over capture/shortage/neutral")

-- Hostile -> station_hostile
Reputation:set(hailFaction, -1.0)
local kHostile = Comms.selectStationHail(mockGame, dock)
check(kHostile == "station_hostile", "hostile standing selects station_hostile")

-- Revealed hideout -> station_hideout (with pirate clan station voice overlay enabled)
local kHideout, vHideout = Comms.selectStationHail(mockGame, { faction = hailFaction, hideout = true, revealed = true })
check(kHideout == "station_hideout" and vHideout == true,
    "revealed hideout selects station_hideout with useVoiceOverlay = true")

-- ---------------------------------------------------------------------------
-- Test 7: All base buckets in res/data/comms.toml have >= 5 templates
-- ---------------------------------------------------------------------------
print("Test 7: res/data/comms.toml bucket coverage and validation")
local commsData = CommsData.reload()
local baseBucketCount = 0
---@type string[]
local thinBuckets = {}
local badTemplateCount = 0
local baseEthosTokenCount = 0
local baseGrammarErrors = 0
local checkCtx = Comms.context(mockGame, {
    faction = testPolity.id,
    callsign = "Scout-4",
    station = "Hullworks Seven",
    victim = "Barge-2",
    responder = "Warden-1",
    target = "Raider-8",
    destination = "Core Gate",
    shortage = "Titanium",
})

---@param tbl table<string, string[]|table<string, string[]>>
---@param prefix string
local function walkBase(tbl, prefix)
    for k, v in pairs(tbl) do
        local path = prefix .. "." .. tostring(k)
        if type(v) == "table" then
            local list = v --[[@as string[] ]]
            if type(list[1]) == "string" then
                baseBucketCount = baseBucketCount + 1
                if #list < 5 then
                    thinBuckets[#thinBuckets + 1] = string.format("%s (%d)", path, #list)
                end
                for _, tpl in ipairs(list) do
                    if tpl:find("{ethos}", 1, true) then
                        baseEthosTokenCount = baseEthosTokenCount + 1
                        print("    raw {ethos} token in " .. path .. ": " .. tpl)
                    end
                    local out = Comms.format(tpl, checkCtx)
                    if out:find("{", 1, true) or out:find("}", 1, true) or out:lower():find("unknown", 1, true) then
                        badTemplateCount = badTemplateCount + 1
                        print("    bad base template in " .. path .. ": " .. out)
                    end
                    for _, ws in ipairs(allWarStatuses) do
                        for _, rk in ipairs(sampleRanks) do
                            local mCtx = Comms.context(mockGame, {
                                faction = testPolity.id,
                                callsign = "Scout-4",
                                station = "Hullworks Seven",
                                victim = "Barge-2",
                                responder = "Warden-1",
                                target = "Raider-8",
                                destination = "Core Gate",
                                shortage = "Titanium",
                                warStatus = ws,
                                rank = rk ~= "" and rk or nil,
                            })
                            if rk == "" then
                                mCtx.rank = "pilot"
                                mCtx.rankAddress = "pilot"
                                mCtx.rankObject = "a pilot"
                            end
                            local mOut = Comms.format(tpl, mCtx)
                            local mErr = checkSpokenGrammar(mOut)
                            if mErr then
                                baseGrammarErrors = baseGrammarErrors + 1
                                print("    base grammar error (" .. mErr .. ") in " .. path .. ": " .. mOut)
                            end
                        end
                    end
                end
            else
                walkBase(v --[[@as table<string, string[]|table<string, string[]>>]], path)
            end
        end
    end
end

for section, tbl in pairs(commsData) do
    if section ~= "voice" then
        walkBase(tbl --[[@as table<string, string[]|table<string, string[]>>]], tostring(section))
    end
end

check(baseBucketCount >= 63, string.format("comms.toml contains all 59 original + 4 situational base buckets (got %d)", baseBucketCount))
check(#thinBuckets == 0, "all base buckets contain >= 5 templates"
    .. (#thinBuckets > 0 and (" (thin: " .. table.concat(thinBuckets, ", ") .. ")") or ""))
check(badTemplateCount == 0, "zero base templates render raw braces or 'unknown'")
check(baseEthosTokenCount == 0, "zero base templates contain {ethos}")
check(baseGrammarErrors == 0, "all base templates render grammatically across all rank and warStatus states")

-- ---------------------------------------------------------------------------
-- Test 8: Full reachability across all 15 doctrines & 63 base buckets
-- ---------------------------------------------------------------------------
print("Test 8: Full reachability across all 15 doctrines and 63 base buckets")
CommsData.reload()
local reachData = CommsData.load()

-- Live runtime voiceCategory bindings per base bucket path
---@type table<string, string|nil>
local liveVoiceCategoryByPath = {
    ["hail.station_friendly"] = "station",
    ["hail.station_neutral"] = "station",
    ["hail.security_friendly"] = "ship",
    ["hail.security_neutral"] = "ship",
    ["hail.trader_friendly"] = "ship",
    ["hail.trader_neutral"] = "ship",
    ["hail.pirate_neutral"] = "ship",
    ["hail.pirate_friendly"] = "ship",
    ["distress.victim_trader"] = "distress",
    ["distress.victim_miner"] = "distress",
    ["distress.victim_generic"] = "distress",
    ["bounty.taunts_engage"] = "bounty",
    ["contracts.briefings.generic"] = "contract",
}

---@type { path: string, section: string, key: string, subkey: string|nil, list: string[] }[]
local baseBuckets = {}
---@param tbl table<string, string[]|table<string, string[]>>
---@param section string
---@param key string|nil
local function collectBaseBuckets(tbl, section, key)
    for k, v in pairs(tbl) do
        if type(v) == "table" then
            local list = v --[[@as string[] ]]
            if type(list[1]) == "string" then
                local bucketKey = key or tostring(k)
                local subkey = key and tostring(k) or nil
                local path = subkey and (section .. "." .. bucketKey .. "." .. subkey) or (section .. "." .. bucketKey)
                baseBuckets[#baseBuckets + 1] = {
                    path = path,
                    section = section,
                    key = bucketKey,
                    subkey = subkey,
                    list = list,
                }
            else
                collectBaseBuckets(v --[[@as table<string, string[]|table<string, string[]>>]], section, tostring(k))
            end
        end
    end
end
for section, tbl in pairs(reachData) do
    if section ~= "voice" then
        collectBaseBuckets(tbl --[[@as table<string, string[]|table<string, string[]>>]], tostring(section), nil)
    end
end
check(#baseBuckets == 63, string.format("collected all 63 base buckets for reachability check (got %d)", #baseBuckets))

local shadowedBuckets = 0
local unreachableBaseTemplates = 0
local unreachableVoiceTemplates = 0
local deterministicOk = true

for _, arch in ipairs(allArchs) do
    local vt = arch.voiceTag
    ---@type table<string, table<string, boolean>>
    local seenVoiceByCat = {}
    for _, cat in ipairs(voiceCategories) do
        seenVoiceByCat[cat] = {}
    end

    for _, b in ipairs(baseBuckets) do
        local voiceCat = liveVoiceCategoryByPath[b.path]
        local resolved = CommsData.voicedBucket(vt, b.section, b.key, b.subkey, voiceCat)
        ---@type table<string, boolean>
        local inPool = {}
        for _, tpl in ipairs(resolved) do
            inPool[tpl] = true
            if voiceCat and seenVoiceByCat[voiceCat] then
                seenVoiceByCat[voiceCat][tpl] = true
            end
        end
        local missingAny = false
        for _, tpl in ipairs(b.list) do
            if not inPool[tpl] then
                missingAny = true
                unreachableBaseTemplates = unreachableBaseTemplates + 1
            end
        end
        if missingAny then
            shadowedBuckets = shadowedBuckets + 1
        end
        -- Determinism check on Comms.pick across the resolved pool
        local p1 = Comms.pick(resolved, vt .. ":" .. b.path .. ":seed", "fallback")
        local p2 = Comms.pick(resolved, vt .. ":" .. b.path .. ":seed", "fallback")
        if p1 ~= p2 or not inPool[p1] then
            deterministicOk = false
        end
    end

    local vNode = reachData.voice and (reachData.voice[vt] --[[@as table<string, string[]>|nil]])
    for _, cat in ipairs(voiceCategories) do
        local vList = vNode and vNode[cat] or {}
        for _, vTpl in ipairs(vList) do
            if not seenVoiceByCat[cat][vTpl] then
                unreachableVoiceTemplates = unreachableVoiceTemplates + 1
                print("    unreachable voice template for " .. vt .. "." .. cat .. ": " .. vTpl)
            end
        end
    end
end

check(shadowedBuckets == 0, string.format("0 of 63 base buckets are shadowed across all 15 doctrines (shadowed=%d)", shadowedBuckets))
check(unreachableBaseTemplates == 0,
    string.format("all base templates are reachable across all 15 doctrines (missing=%d)", unreachableBaseTemplates))
check(unreachableVoiceTemplates == 0,
    string.format("all doctrine voice overlay templates across all 5 categories remain reachable (missing=%d)", unreachableVoiceTemplates))
check(deterministicOk, "Comms.pick selects deterministically across merged base + voice pools")

-- Verify hail.bounty is NOT shadowed by voice.<vt>.bounty when voiceCategory is nil
local bountyHailBase = CommsData.bucket("hail", "bounty")
local bountyHailVoiced = CommsData.voicedBucket("corsair", "hail", "bounty", nil, nil)
check(#bountyHailVoiced == #bountyHailBase and bountyHailVoiced[1] == bountyHailBase[1],
    "hail.bounty is not shadowed by generic voice.<tag>.bounty category key")

-- Verify exact voice.<vt>.<key>[.<subkey>] overrides still work when authored
local cachedData = CommsData.load()
local garrisonVoice = cachedData.voice and (cachedData.voice["garrison"] --[[@as table<string, string[]|table<string, string[]>>|nil]])
if garrisonVoice then
    garrisonVoice["station_neutral"] = { "EXACT_STATION_OVERRIDE" }
    garrisonVoice["briefings"] = { courier = { "EXACT_COURIER_OVERRIDE" } }
    local exactFlat = CommsData.voicedBucket("garrison", "hail", "station_neutral", nil, "station")
    local exactNested = CommsData.voicedBucket("garrison", "contracts", "briefings", "courier", nil)
    check(#exactFlat == 1 and exactFlat[1] == "EXACT_STATION_OVERRIDE",
        "exact voice.<tag>.<key> override still takes direct precedence when authored")
    check(#exactNested == 1 and exactNested[1] == "EXACT_COURIER_OVERRIDE",
        "exact voice.<tag>.<key>.<subkey> override still takes direct precedence when authored")
end
CommsData.reload()

-- ---------------------------------------------------------------------------
-- Test 9: Contract briefings, accept debriefs, escort boss taunts & pirate hails
-- ---------------------------------------------------------------------------
print("Test 9: Contract briefings, escort boss taunts, and standing-critical hails")
local savedLore9 = testPolity.lore
local contractKinds = { "courier", "procure", "mining", "escort", "salvage", "survey", "raid", "hit", "smuggle" }
local contractBriefingsOk = true
local contractAcceptOk = true
local escortBossOk = true
local hostilePirateOk = true

local loggedLines = {} ---@type string[]
local captureGame = ({
    currentSystemId = 1,
    galaxy = g1,
    simTime = 1000,
    logMessage = function(_, line)
        loggedLines[#loggedLines + 1] = line
    end,
}) --[[@as Meridian]]

for _, arch in ipairs(allArchs) do
    testPolity.lore = PolityDoctrines.buildLore(arch, RNG.Create(17), {
        name = "Test Polity", short = "Test", capital = "Prime", trooper = "Warden",
    })
    local vt = arch.voiceTag
    local vContract = CommsData.bucket("voice", vt, "contract")
    local vBounty = CommsData.bucket("voice", vt, "bounty")
    local vShip = CommsData.bucket("voice", vt, "ship")

    -- All 9 specific contract kinds must preserve their kind-specific briefing and
    -- prepend doctrine voice.<tag>.contract flavor when authored for that archetype
    for _, kind in ipairs(contractKinds) do
        local kindBase = CommsData.bucket("contracts", "briefings", kind)
        ---@type string[]
        local expectedBases = {}
        local fakeContract = ({
            id = "c-" .. vt .. "-" .. kind,
            kind = kind,
            title = "Job " .. kind,
            tier = 2,
            tierName = "Regional",
            issuerKey = "1:1",
            issuerSystem = 1,
            issuerFaction = testPolity.id,
            issuerLabel = "Alpha Hub",
            destKey = "2:1",
            destLabel = "Beta Gate",
            convoy = "Iron Mule",
            markName = "Red Fang",
            siteName = "Derelict-4",
            siteArchetype = "wreck",
            reward = 5000,
            goal = 3,
        }) --[[@as Contract]]
        local ctxTokens = Comms.context(captureGame, {
            systemId = 1,
            callsign = fakeContract.convoy,
            faction = testPolity.id,
            station = fakeContract.issuerLabel,
            target = fakeContract.markName,
            tier = fakeContract.tierName,
            reward = require("Modules.Economy.Managers.PlayerWallet").format(fakeContract.reward),
            count = fakeContract.goal,
            convoy = fakeContract.convoy,
            destination = fakeContract.destLabel,
            archetype = fakeContract.siteArchetype,
        })
        for _, tpl in ipairs(kindBase) do
            expectedBases[#expectedBases + 1] = Comms.format(tpl, ctxTokens)
        end
        ---@type string[]
        local expectedFlavors = {}
        for _, vTpl in ipairs(vContract) do
            expectedFlavors[#expectedFlavors + 1] = Comms.format(vTpl, ctxTokens)
        end
        for trial = 1, 6 do
            fakeContract.title = "Job " .. kind .. " #" .. trial
            local briefing = Comms.contractBriefing(captureGame, fakeContract)
            local matchedBase = false
            for _, baseStr in ipairs(expectedBases) do
                if briefing:find(baseStr, 1, true) then
                    matchedBase = true
                    break
                end
            end
            local matchedFlavor = (#expectedFlavors == 0)
            for _, flavorStr in ipairs(expectedFlavors) do
                if briefing:find(flavorStr, 1, true) then
                    matchedFlavor = true
                    break
                end
            end
            if not matchedBase or not matchedFlavor
                or briefing:find("{", 1, true) or briefing:find("}", 1, true)
                or briefing:lower():find("unknown", 1, true)
            then
                contractBriefingsOk = false
                print("    unexpected briefing for " .. vt .. "/" .. kind .. ": " .. briefing)
                break
            end
        end
    end

    -- Contract accept debrief must use contracts.debriefs.accept, never voice.<tag>.contract
    Comms.reset()
    loggedLines = {}
    local acceptContract = ({
        id = "acc-" .. vt,
        kind = "courier",
        title = "Accept Test",
        tier = 1,
        tierName = "Local",
        issuerKey = "1:1",
        issuerSystem = 1,
        issuerFaction = testPolity.id,
        issuerLabel = "Alpha Hub",
        destLabel = "Beta Gate",
        reward = 2500,
    }) --[[@as Contract]]
    Comms.emitContractEvent(captureGame, acceptContract, "accept")
    local acceptLine = loggedLines[#loggedLines] or ""
    for _, vTpl in ipairs(vContract) do
        local prefix = vTpl:match("^([^:]+:)")
        if prefix and acceptLine:find(prefix, 1, true) and not acceptLine:find("Dispatch:", 1, true) then
            contractAcceptOk = false
            print("    accept debrief used voice.contract for " .. vt .. ": " .. acceptLine)
        end
    end
    local acceptBucket = CommsData.voicedBucket(vt, "contracts", "debriefs", "accept", nil)
    local acceptBase = CommsData.bucket("contracts", "debriefs", "accept")
    if #acceptBucket ~= #acceptBase then
        contractAcceptOk = false
    end

    -- Escort wave_boss_taunt must never select voice.<tag>.bounty
    Comms.reset()
    loggedLines = {}
    local escortContract = ({
        id = "esc-" .. vt,
        kind = "escort",
        title = "Escort Test",
        tier = 2,
        tierName = "Regional",
        issuerKey = "1:1",
        issuerSystem = 1,
        issuerFaction = testPolity.id,
        issuerLabel = "Alpha Hub",
        destLabel = "Beta Gate",
        convoy = "Starlight-7",
        reward = 6000,
    }) --[[@as Contract]]
    local bossBucket = CommsData.voicedBucket(vt, "escort", "wave_boss_taunt", nil, nil)
    local bossBase = CommsData.bucket("escort", "wave_boss_taunt")
    if #bossBucket ~= #bossBase then
        escortBossOk = false
    end
    ---@type table<string, boolean>
    local bountySet = {}
    for _, tpl in ipairs(vBounty) do bountySet[tpl] = true end
    for _, tpl in ipairs(bossBucket) do
        if bountySet[tpl] then
            escortBossOk = false
        end
    end
    Comms.emitEscortComms(captureGame, escortContract, "wave_boss_taunt", {
        wave = 1,
        totalWaves = 2,
        boss = ({ label = "Dread Claw", faction = testPolity.id }) --[[@as NpcRecord]],
    })
    if #loggedLines == 0 then
        escortBossOk = false
    end

    -- Hostile pirate hail (voiceCategory = nil) must never select voice.<tag>.ship
    local hostileBucket = CommsData.voicedBucket(vt, "hail", "pirate_hostile", nil, nil)
    local hostileBase = CommsData.bucket("hail", "pirate_hostile")
    if #hostileBucket ~= #hostileBase then
        hostilePirateOk = false
    end
    ---@type table<string, boolean>
    local shipSet = {}
    for _, tpl in ipairs(vShip) do shipSet[tpl] = true end
    for _, tpl in ipairs(hostileBucket) do
        if shipSet[tpl] then
            hostilePirateOk = false
        end
    end
end
testPolity.lore = savedLore9

check(contractBriefingsOk, "Comms.contractBriefing returns kind-specific templates for all 9 contract kinds across all 15 doctrines")
check(contractAcceptOk, "Comms.emitContractEvent('accept') uses contracts.debriefs.accept rather than voice.<tag>.contract")
check(escortBossOk, "Comms.emitEscortComms('wave_boss_taunt') never selects voice.<tag>.bounty templates")
check(hostilePirateOk, "hostile pirate hails select from hail.pirate_hostile rather than voice.<tag>.ship")

-- ---------------------------------------------------------------------------
-- Test 10: NPC border raids & AI war escalations route throttled news to MarketNews
-- ---------------------------------------------------------------------------
print("Test 10: Polities NPC border raids and AI war escalations in MarketNews")
local MarketNews = require("Modules.Economy.Managers.MarketNews")
MarketNews:reset()
Polities:reset()
local gNews = makeGalaxy(29)
Polities:generate(gNews, 29, nil, 1)

local newsGame = ({
    simTime = 1200,
    logMessage = function() end,
}) --[[@as Meridian]]

---@type { text: string, systemId: integer|nil, urgent: boolean|string|nil }[]
local polDispatches = {}
local savedAnnounce = Polities.announce
---@param text string
---@param color number[]
---@param systemId integer|nil
---@param urgent boolean|string|nil
Polities.announce = function(text, color, systemId, urgent)
    polDispatches[#polDispatches + 1] = { text = text, systemId = systemId, urgent = urgent }
    if not urgent then
        MarketNews:post(newsGame, systemId, text, color)
    end
end

-- Run border-war ticks and verify NPC raids post at most 1 raid dispatch per round into MarketNews
local totalRaidNews = 0
local maxRaidNewsInSingleRound = 0
for i = 1, 20 do
    local before = #polDispatches
    Polities:tick(RNG.Create(900 + i * 131))
    local roundRaids = 0
    for j = before + 1, #polDispatches do
        local d = polDispatches[j]
        if d.systemId ~= nil and d.urgent == nil then
            -- Exclude territory capture headlines (which set h.since == Polities.rounds)
            local h = Polities.hold[d.systemId]
            if h and h.lastRaidRound == Polities.rounds and h.since ~= Polities.rounds then
                roundRaids = roundRaids + 1
                totalRaidNews = totalRaidNews + 1
            end
        end
    end
    if roundRaids > maxRaidNewsInSingleRound then
        maxRaidNewsInSingleRound = roundRaids
    end
end
check(totalRaidNews > 0, string.format("NPC-vs-NPC border raids surface in MarketNews (%d dispatches over 20 rounds)", totalRaidNews))
check(maxRaidNewsInSingleRound <= 1,
    string.format("NPC raid dispatches are strictly capped per round (max=%d <= 1)", maxRaidNewsInSingleRound))

-- Force a bordering AI pair into "rivalry" with low exhaustion and run updateDiplomacy until escalation to "war"
local escPairA, escPairB = nil, nil
for sysId, h in pairs(Polities.hold) do
    local ownerA = Polities.byId[h.owner]
    if ownerA and not ownerA.isPlayer then
        for _, nb in ipairs(Polities.adjacent[sysId] or {}) do
            local ownerB = Polities.byId[Polities.hold[nb].owner]
            if ownerB and not ownerB.isPlayer and ownerB.id ~= ownerA.id then
                escPairA, escPairB = ownerA, ownerB
                break
            end
        end
    end
    if escPairA then break end
end
check(escPairA ~= nil and escPairB ~= nil, "found bordering AI polity pair for war escalation test")
local warEscalationNews = 0
if escPairA and escPairB then
    Polities:setStance(escPairA.id, escPairB.id, "rivalry")
    Polities.warExhaustion[escPairA.id] = 0
    Polities.warExhaustion[escPairB.id] = 0
    local beforeEsc = #MarketNews.items
    for i = 1, 40 do
        Polities.rounds = Polities.rounds + 1
        Polities:updateDiplomacy(RNG.Create(4200 + i * 53))
        if Polities:stance(escPairA.id, escPairB.id) == "war" then
            break
        end
    end
    check(Polities:stance(escPairA.id, escPairB.id) == "war", "bordering AI rivalry escalates to war")
    for idx = beforeEsc + 1, #MarketNews.items do
        local item = MarketNews.items[idx]
        if item.systemId == nil and item.text:lower():find("war", 1, true) then
            warEscalationNews = warEscalationNews + 1
        end
    end
end
check(warEscalationNews > 0, "AI rivalry-to-war escalation posts a non-urgent dispatch into MarketNews")

-- Verify Polities:claimForPlayer records prevOwner, triggers war_capture MarketEvent, and dispatches conquest headline
Polities:registerPlayerPolity("Free Vanguard", "Vanguard", { 0.3, 0.85, 1.0 }, 1)
local claimSysId = nil
for sysId, h in pairs(Polities.hold) do
    local owner = Polities.byId[h.owner]
    if owner and not owner.isPlayer and owner.capital ~= sysId then
        claimSysId = sysId
        break
    end
end
check(claimSysId ~= nil, "found claimable non-capital system for claimForPlayer test")
if claimSysId then
    local prevOwnerId = Polities.hold[claimSysId].owner
    MarketEvents:reset()
    MarketEvents.now = 4000
    MarketEvents.liveSystem = claimSysId
    local beforeClaimDispatches = #polDispatches
    local claimed = Polities:claimForPlayer(claimSysId, 0.72)
    check(claimed == true, "Polities:claimForPlayer succeeds on non-capital system")
    check(Polities.hold[claimSysId].prevOwner == prevOwnerId,
        "Polities:claimForPlayer records h.prevOwner")
    local hasCaptureEvent = false
    for _, ev in ipairs(MarketEvents:affecting(claimSysId, nil)) do
        if ev.kind == "war_capture" then
            hasCaptureEvent = true
            break
        end
    end
    check(hasCaptureEvent, "Polities:claimForPlayer triggers MarketEvents war_capture event")
    local claimDispatch = polDispatches[beforeClaimDispatches + 1]
    check(claimDispatch ~= nil and claimDispatch.systemId == claimSysId and claimDispatch.urgent == true,
        "Polities:claimForPlayer dispatches urgent conquest headline")
end
Polities.announce = savedAnnounce

-- ---------------------------------------------------------------------------
-- Test 8: Polities:sharesOf & Polities:sharesLine cache hits & invalidation
-- ---------------------------------------------------------------------------
print("\nTest 8: Polities:sharesOf and Polities:sharesLine cache invalidation")
do
    Polities:reset()
    local gCache = makeGalaxy(37)
    Polities:generate(gCache, 37, nil, 1)

    ---@type integer|nil
    local targetSys = nil
    for sysId, h in pairs(Polities.hold) do
        local owner = Polities.byId[h.owner]
        if owner and not owner.isPlayer and owner.capital ~= sysId then
            targetSys = sysId
            break
        end
    end
    check(targetSys ~= nil, "found non-capital system for share cache tests")

    if targetSys then
        -- 1. Repeated reads return cached table reference and identical lines
        local v0 = Polities.shareVersion
        local listA = Polities:sharesOf(targetSys)
        local listB = Polities:sharesOf(targetSys)
        check(listA == listB, "repeated Polities:sharesOf returns cached table reference")
        check(#listA >= 1, "cached Polities:sharesOf list is non-empty")
        for i = 2, #listA do
            check(
                listA[i - 1].share > listA[i].share
                    or (listA[i - 1].share == listA[i].share and listA[i - 1].id < listA[i].id),
                "cached Polities:sharesOf list is sorted descending by share then id"
            )
        end

        local line3A = Polities:sharesLine(targetSys, 3)
        local line3B = Polities:sharesLine(targetSys)
        local line1 = Polities:sharesLine(targetSys, 1)
        check(line3A == line3B and #line3A > 0, "Polities:sharesLine caches default n=3 string")
        check(line1 ~= "" and (#listA == 1 or line1 ~= line3A), "Polities:sharesLine caches distinct n independently")
        check(Polities.shareVersion == v0, "read-only sharesOf/sharesLine do not bump shareVersion")

        -- 2. Polities:influence invalidates cache immediately
        local beforePlayer = Polities:shareOf(targetSys, Polities.PLAYER)
        local moved = Polities:influence(targetSys, Polities.PLAYER, 0.25)
        check(moved > 0, "Polities:influence moves player share in target system")
        check(Polities.shareVersion > v0, "Polities:influence bumps shareVersion")
        local listAfterInf = Polities:sharesOf(targetSys)
        check(listAfterInf ~= listA, "Polities:sharesOf returns fresh table after influence")
        local foundPlayer = 0
        for _, sh in ipairs(listAfterInf) do
            if sh.id == Polities.PLAYER then foundPlayer = sh.share end
        end
        check(foundPlayer > beforePlayer + 0.1, "cached sharesOf reflects updated player share after influence")
        local lineAfterInf = Polities:sharesLine(targetSys, 3)
        check(lineAfterInf ~= line3A and lineAfterInf:find("You ", 1, true) ~= nil,
            "Polities:sharesLine invalidates and includes player share after influence")

        -- 3. Polities:move invalidates cache immediately
        local vBeforeMove = Polities.shareVersion
        local ownerId = Polities.hold[targetSys].owner
        local movedDirect = Polities:move(targetSys, ownerId, Polities.PLAYER, 0.10)
        check(movedDirect > 0, "Polities:move transfers share directly")
        check(Polities.shareVersion > vBeforeMove, "Polities:move bumps shareVersion")
        local listAfterMove = Polities:sharesOf(targetSys)
        check(listAfterMove ~= listAfterInf, "Polities:sharesOf invalidates after move")
        local playerAfterMove = 0
        for _, sh in ipairs(listAfterMove) do
            if sh.id == Polities.PLAYER then playerAfterMove = sh.share end
        end
        check(playerAfterMove > foundPlayer + 0.05, "sharesOf reflects share moved by Polities:move")

        -- 4. Polities:registerPlayerPolity invalidates cache immediately
        local vBeforeReg = Polities.shareVersion
        Polities:registerPlayerPolity("Starlight Pact", "Starlight", { 0.2, 0.9, 0.8 }, 1)
        check(Polities.shareVersion > vBeforeReg, "Polities:registerPlayerPolity bumps shareVersion")
        local listAfterReg = Polities:sharesOf(targetSys)
        check(listAfterReg ~= listAfterMove, "Polities:sharesOf invalidates after registerPlayerPolity")

        -- 5. Polities:claimForPlayer invalidates cache even when share already >= requested minimum
        local vBeforeClaim = Polities.shareVersion
        local claimed = Polities:claimForPlayer(targetSys, 0.01)
        check(claimed == true, "Polities:claimForPlayer succeeds with low share floor")
        check(Polities.shareVersion > vBeforeClaim, "Polities:claimForPlayer bumps shareVersion")
        local listAfterClaim = Polities:sharesOf(targetSys)
        check(listAfterClaim ~= listAfterReg, "Polities:sharesOf invalidates after claimForPlayer")

        -- 6. Snapshot, reset, and restore/restoreHolds invalidate cache with no cross-game leaks
        local savedSnap = Polities:snapshot()
        local lineBeforeReset = Polities:sharesLine(targetSys, 3)
        local vBeforeReset = Polities.shareVersion
        Polities:reset()
        check(Polities.shareVersion > vBeforeReset, "Polities:reset bumps shareVersion")
        check(#Polities:sharesOf(targetSys) == 0, "Polities:sharesOf is empty after reset")
        check(Polities:sharesLine(targetSys, 3) == "", "Polities:sharesLine is empty after reset")

        local vBeforeRestore = Polities.shareVersion
        Polities:restore(savedSnap)
        check(Polities.shareVersion > vBeforeRestore, "Polities:restore bumps shareVersion")
        Polities:generate(gCache, 37, nil, 1)
        check(Polities:sharesLine(targetSys, 3) == lineBeforeReset,
            "Polities:sharesLine matches restored snapshot after restore + generate")
        check(Polities:ownerOf(targetSys) ~= nil and Polities:ownerOf(targetSys).isPlayer == true,
            "restored snapshot preserves player ownership")
    end
end

print(string.format("\ntest-polity-war-bridge-and-comms: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
