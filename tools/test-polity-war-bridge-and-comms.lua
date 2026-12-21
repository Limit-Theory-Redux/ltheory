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
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-polity%-war%-bridge%-and%-comms%.lua$")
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
local loaded = package.loaded --[[@as table<string, table<string, TableVal>|nil>]]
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
        { title = "Recognised", addr = "Recognised pilot", obj = "a Recognised pilot" },
        { title = "Trusted",    addr = "Trusted pilot",    obj = "a Trusted pilot" },
        { title = "Honoured",   addr = "Honoured pilot",   obj = "an Honoured pilot" },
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
    "Recognised",
    "Trusted",
    "Honoured",
    "Sworn",
    "Known",
    "Blooded",
    "Made",
    "Bloodsworn",
}

local bareRankTitles = {
    "Recognised", "Trusted", "Honoured", "Sworn",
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
    if rendered:find("%sa Honoured") or rendered:find("%sA Honoured") then
        return "wrong article before Honoured"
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

-- Ranked player -> station_ranked
FactionRanks:addMerit(hailFaction, Config.game.factionGear.ranks[1])
local kRanked = Comms.selectStationHail(mockGame, dock)
check(kRanked == "station_ranked", "ranked player selects station_ranked over station_neutral")

-- Market shortage -> station_shortage (higher priority than rank)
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
    local kShortage, _, shortageName = Comms.selectStationHail(mockGame, dock)
    check(kShortage == "station_shortage" and shortageName == shortageItem.displayName,
        "market shortage selects station_shortage with item name (" .. tostring(shortageName) .. ")")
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

-- Revealed hideout -> station_hideout
local kHideout = Comms.selectStationHail(mockGame, { faction = hailFaction, hideout = true, revealed = true })
check(kHideout == "station_hideout", "revealed hideout selects station_hideout")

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
    station = "Drydock Seven",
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
                                station = "Drydock Seven",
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

print(string.format("\ntest-polity-war-bridge-and-comms: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
