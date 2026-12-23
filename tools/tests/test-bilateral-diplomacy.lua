--[[----------------------------------------------------------------------------
  test-bilateral-diplomacy.lua
  Headless LuaJIT test suite for the bilateral diplomacy state machine,
  Factions.isHostile alignment, guildProtection territorial defense,
  player diplomatic treaties, and save/restore compatibility.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-bilateral%-diplomacy%.lua$")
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

local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local Reputation = require("Modules.NPC.Reputation")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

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
-- Test 1: Pre-galaxy Factions.isHostile fallback
-- ---------------------------------------------------------------------------
print("Test 1: Pre-galaxy Factions.isHostile fallback")
Polities:reset()
Reputation:reset()
check(Factions.isHostile(Factions.Security, Factions.Pirate) == true, "pre-galaxy security vs pirate is hostile")
check(Factions.isHostile(Factions.Pirate, Factions.Pirate) == false, "same faction id is never hostile to itself")
check(Factions.isHostile(Factions.Security, Factions.Trader) == false, "pre-galaxy security vs trader is peaceful")
check(Factions.isHostile(Factions.Pirate, Factions.Trader) == true, "pre-galaxy pirate vs trader is hostile")

-- ---------------------------------------------------------------------------
-- Test 2: Deterministic diplomacy seeding & Factions.isHostile alignment
-- ---------------------------------------------------------------------------
print("Test 2: Deterministic diplomacy seeding & Factions.isHostile alignment")
local g1 = makeGalaxy(7)
Polities:generate(g1, 7, nil, 1)
local snap1 = Polities:snapshot()

-- Re-generate with same seed and confirm identical diplomacy table
local g1b = makeGalaxy(7)
Polities:generate(g1b, 7, nil, 1)
local snap1b = Polities:snapshot()

local sameSeedMatch = true
for k, rel in pairs(snap1.diplomacy) do
    local other = snap1b.diplomacy[k]
    if not other or other.stance ~= rel.stance then
        sameSeedMatch = false
    end
end
check(sameSeedMatch, "identical galaxy seed produces identical initial diplomacy stances")

local validSeeded = true
local hostileDiscrepancies = 0
for i = 1, #Polities.list do
    local a = Polities.list[i]
    for j = i + 1, #Polities.list do
        local b = Polities.list[j]
        local st = Polities:stance(a.id, b.id)
        if a.kind ~= b.kind and st ~= "war" then validSeeded = false end
        if a.kind == "pirate" and b.kind == "pirate" and st ~= "war" and st ~= "rivalry" then validSeeded = false end
        if a.kind == "security" and b.kind == "security" and st ~= "pact" and st ~= "rivalry" then validSeeded = false end
        if Factions.isHostile(a.id, b.id) ~= (st == "war") then
            hostileDiscrepancies = hostileDiscrepancies + 1
        end
    end
end
check(validSeeded, "initial stances follow kind rules (opposite=war, clan-clan=war/rivalry, realm-realm=pact/rivalry)")
check(hostileDiscrepancies == 0, "zero discrepancies between Factions.isHostile and Polities stance == war")

-- Verify all 5 stances explicitly against Factions.isHostile
local pA, pB = Polities.list[1], Polities.list[2]
for _, st in ipairs({ "war", "rivalry", "truce", "pact", "alliance" }) do
    local untilRound = st == "truce" and (Polities.rounds + 10) or nil
    Polities:setStance(pA.id, pB.id, st, untilRound)
    local expected = (st == "war")
    check(Factions.isHostile(pA.id, pB.id) == expected and Factions.isHostile(pB.id, pA.id) == expected,
        "Factions.isHostile matches stance='" .. st .. "' symmetrically")
end

-- ---------------------------------------------------------------------------
-- Test 3: Friendly support & truce blocking raids/strikes
-- ---------------------------------------------------------------------------
print("Test 3: Friendly support & truce blocking raids/strikes")
local g3 = makeGalaxy(3)
Polities:generate(g3, 3, nil, 1)
Polities.currentId = 0

-- Find two bordering systems owned by different polities
---@type integer|nil
local sysA = nil
---@type integer|nil
local sysB = nil
---@type Polity|nil
local ownerA = nil
---@type Polity|nil
local ownerB = nil
for id, h in pairs(Polities.hold) do
    for _, nb in ipairs(Polities.adjacent[id] or {}) do
        local nh = Polities.hold[nb]
        if nh and nh.owner ~= h.owner then
            local oa, ob = Polities.byId[h.owner], Polities.byId[nh.owner]
            if oa.capital ~= id and oa.seat ~= id and ob.capital ~= nb and ob.seat ~= nb then
                sysA, sysB, ownerA, ownerB = id, nb, oa, ob
                break
            end
        end
    end
    if sysA then break end
end
check(sysA ~= nil, "found bordering non-capital/non-seat systems for stance pressure test")

if sysA and sysB and ownerA and ownerB then
    -- Put all neighbors of sysA into pact except ownerB -> test hostile vs truce vs pact
    for _, nb in ipairs(Polities.adjacent[sysA]) do
        local nh = Polities.hold[nb]
        if nh and nh.owner ~= ownerA.id then
            Polities:setStance(ownerA.id, nh.owner, "rivalry")
        end
    end
    local _, hostRiv = Polities:pressureOn(sysA, "hostile")
    check(hostRiv == 0, "rivalry produces zero hostile border pressure")

    Polities:setStance(ownerA.id, ownerB.id, "war")
    local atk, hostWar = Polities:pressureOn(sysA, "hostile")
    check(atk ~= nil and atk.id == ownerB.id and hostWar > 0, "war produces active hostile border pressure")

    Polities:setStance(ownerA.id, ownerB.id, "truce", Polities.rounds + 5)
    local _, hostTruce = Polities:pressureOn(sysA, "hostile")
    check(hostTruce == 0, "active truce blocks hostile border pressure")
    check(Polities:isTruce(ownerA.id, ownerB.id) == true, "isTruce returns true during active truce")

    -- Verify friendly border support only counts pact/alliance (plus own neighbors)
    Polities:setStance(ownerA.id, ownerB.id, "rivalry")
    local _, friendRiv = Polities:pressureOn(sysA, "friendly")
    Polities:setStance(ownerA.id, ownerB.id, "pact")
    local _, friendPact = Polities:pressureOn(sysA, "friendly")
    Polities:setStance(ownerA.id, ownerB.id, "alliance")
    local _, friendAll = Polities:pressureOn(sysA, "friendly")
    check(friendPact > friendRiv, "pact adds friendly border support over rivalry")
    check(friendAll > friendPact, "alliance provides stronger friendly border support than pact")
end

-- ---------------------------------------------------------------------------
-- Test 4: War exhaustion, AI truce transition, voiced dispatch, and expiry
-- ---------------------------------------------------------------------------
print("Test 4: War exhaustion, AI truce transition, voiced dispatch, and expiry")
---@type string[]
local dispatches = {}
---@param text string
Polities.announce = function(text) dispatches[#dispatches + 1] = text end
if ownerA and ownerB then
    Polities:setStance(ownerA.id, ownerB.id, "war")
    Polities.warExhaustion[ownerA.id] = 0.95
    Polities.warExhaustion[ownerB.id] = 0.95
    local enteredTruce = false
    for r = 1, 20 do
        Polities.warExhaustion[ownerA.id] = 0.95
        Polities.warExhaustion[ownerB.id] = 0.95
        Polities:tick(RNG.Create(500 + r))
        if Polities:stance(ownerA.id, ownerB.id) == "truce" then
            enteredTruce = true
            break
        end
    end
    check(enteredTruce, "exhausted AI war pair transitions into a timed truce")
    check(#dispatches > 0, "AI truce transition emits a voiced dispatch line")
    local rem = Polities:truceRemaining(ownerA.id, ownerB.id)
    check(rem > 0, "active truce reports positive rounds remaining (" .. tostring(rem) .. ")")
    -- Advance past truce expiry
    local rel = Polities:relation(ownerA.id, ownerB.id)
    if rel and rel.truceUntil then
        Polities.rounds = rel.truceUntil - 1
        Polities:tick(RNG.Create(999))
        check(Polities:stance(ownerA.id, ownerB.id) ~= "truce", "truce expires once rounds reach truceUntil")
    end
end

-- ---------------------------------------------------------------------------
-- Test 5: guildProtection territorial defense and regeneration boost
-- ---------------------------------------------------------------------------
print("Test 5: guildProtection territorial defense and regeneration boost")
local testSys = 1
Polities.hold[testSys].shares[Polities.GUILD] = 0.15
local PolityDoctrines = require("Modules.NPC.PolityDoctrines")
---@param gp number
---@return PolityModifiers
local function modsWithGuild(gp)
    local d = PolityDoctrines.defaultModifiers()
    return {
        regenMult = d.regenMult,
        raidMult = d.raidMult,
        patrolMult = d.patrolMult,
        defenseMult = d.defenseMult,
        supportMult = d.supportMult,
        strikeChanceMult = d.strikeChanceMult,
        strikeHitMult = d.strikeHitMult,
        strikeFocusMult = d.strikeFocusMult,
        targetDelta = d.targetDelta,
        guildProtection = gp,
    }
end
local lowLoss, lowRegen = Polities:guildDefense(testSys, modsWithGuild(0.90))
local midLoss, midRegen = Polities:guildDefense(testSys, modsWithGuild(1.00))
local highLoss, highRegen = Polities:guildDefense(testSys, modsWithGuild(1.28))
check(lowLoss == 1.0 and midLoss == 1.0, "guildProtection <= 1.0 gives neutral 1.0 loss multiplier")
check(highLoss < 0.80, "high guildProtection reduces incoming raid/strike loss (" .. string.format("%.2f", highLoss) .. ")")
check(highRegen > 1.20 and lowRegen == 1.0 and midRegen == 1.0,
    "high guildProtection boosts positive regeneration (" .. string.format("%.2f", highRegen) .. ")")
Polities.hold[testSys].shares[Polities.GUILD] = 0.25
local capLoss, capRegen = Polities:guildDefense(testSys, modsWithGuild(1.30))
check(capLoss >= 0.78 and capRegen <= 1.22,
    "guildDefense caps combined loss reduction and regen boost (" ..
    string.format("loss=%.2f, regen=%.2f", capLoss, capRegen) .. ")")

-- ---------------------------------------------------------------------------
-- Test 6: Player diplomacy actions & save/restore round-trip (including old save)
-- ---------------------------------------------------------------------------
print("Test 6: Player diplomacy actions & save/restore round-trip")
local g6 = makeGalaxy(11)
Polities:generate(g6, 11, nil, 1)
Reputation:reset()
PlayerFaction:reset()
PlayerStations:reset()
PlayerWallet.balance = 1000000

-- Deploy an outpost so player can found a lawful faction
PlayerStations.stations = {
    [1] = {
        id = 1,
        systemId = 2,
        name = "Test Outpost",
        kind = "outpost",
        anchorId = "anchor_1",
        position = { x = 0, y = 0, z = 0 },
        income = { taxes = 0, sales = 0, purchases = 0 },
    },
}
local okFound, foundErr = PlayerFaction:found("Meridian Freeholders", 1, 2, "lawful")
check(okFound == true, "player founded lawful faction" .. (foundErr and (" (" .. foundErr .. ")") or ""))

-- Pick a pirate clan (starts at war) and a realm (starts in pact)
---@type Polity|nil
local clan = nil
---@type Polity|nil
local realm = nil
for _, p in ipairs(Polities.list) do
    if not p.isPlayer then
        if p.kind == "pirate" and not clan then clan = p end
        if p.kind == "security" and not realm then realm = p end
    end
end
check(clan ~= nil and realm ~= nil, "found NPC clan and realm for player diplomacy test")

if clan and realm then
    check(Polities:stance(PlayerFaction.POLITY_ID, clan.id) == "war", "lawful player starts at war with pirate clan")
    check(Polities:stance(PlayerFaction.POLITY_ID, realm.id) == "pact", "lawful player starts in pact with realm")

    -- Sign timed truce with clan
    local okTruce, errTruce = PlayerFaction:signTruce(clan.id)
    check(okTruce == true, "player signed timed truce with clan" .. (errTruce and (" (" .. errTruce .. ")") or ""))
    check(Polities:isTruce(PlayerFaction.POLITY_ID, clan.id) == true, "truce is active in Polities")
    check(Reputation:isHostile(clan.id) == false, "truce lifts hostile reputation with clan")

    -- Sign pact with clan (now that standing is >= 0 and not at war)
    Reputation:set(clan.id, 0.05)
    local okPact, errPact = PlayerFaction:signPact(clan.id)
    check(okPact == true, "player signed pact with clan" .. (errPact and (" (" .. errPact .. ")") or ""))
    check(Polities:stance(PlayerFaction.POLITY_ID, clan.id) == "pact", "pact stance recorded in Polities")

    -- Declare war on realm
    local okWar, errWar = PlayerFaction:declareWar(realm.id)
    check(okWar == true, "player declared war on realm" .. (errWar and (" (" .. errWar .. ")") or ""))
    check(Polities:isAtWar(PlayerFaction.POLITY_ID, realm.id) == true, "war stance recorded in Polities")
    check(Reputation:isHostile(realm.id) == true, "war declaration drops reputation below hostile")

    -- Snapshot and restore full diplomacy state
    Polities.warExhaustion[realm.id] = 0.42
    local saved = Polities:snapshot()
    local pfSaved = PlayerFaction:snapshot()

    Polities:reset()
    PlayerFaction:reset()
    Polities:restore(saved)
    Polities:generate(makeGalaxy(11), 11, nil, 1)
    PlayerFaction:restore(pfSaved)

    check(Polities:stance(PlayerFaction.POLITY_ID, clan.id) == "pact", "player pact survives save and reload")
    check(Polities:stance(PlayerFaction.POLITY_ID, realm.id) == "war", "player war survives save and reload")
    check(math.abs(Polities:exhaustionOf(realm.id) - 0.42) < 1e-6, "warExhaustion survives save and reload")

    -- Backward-compatible restore of an older save missing diplomacy and warExhaustion
    local oldSave = {
        clock = saved.clock,
        rounds = saved.rounds,
        systems = saved.systems,
        playerPolity = saved.playerPolity,
    }
    Polities:reset()
    Polities:restore(oldSave)
    Polities:generate(makeGalaxy(11), 11, nil, 1)
    check(Polities:stance(PlayerFaction.POLITY_ID, clan.id) == "war",
        "older save without diplomacy initializes deterministic player/clan defaults")
    check(Polities:exhaustionOf(realm.id) == 0,
        "older save without warExhaustion defaults exhaustion to 0")
end

-- ---------------------------------------------------------------------------
-- Test 7: Non-inversion border pressure & defenseMult validation
-- ---------------------------------------------------------------------------
print("Test 7: Non-inversion border pressure & defenseMult validation")
local allDoctrines = PolityDoctrines.all()
local allDefenseBounded = true
for _, arch in ipairs(allDoctrines.realms) do
    local dm = arch.modifiers.defenseMult
    if type(dm) ~= "number" or dm < 0.75 or dm > 1.30 then allDefenseBounded = false end
end
for _, arch in ipairs(allDoctrines.clans) do
    local dm = arch.modifiers.defenseMult
    if type(dm) ~= "number" or dm < 0.75 or dm > 1.30 then allDefenseBounded = false end
end
local guildsDefaultDefense = true
for _, arch in ipairs(allDoctrines.guilds) do
    if arch.modifiers.defenseMult ~= 1.0 then guildsDefaultDefense = false end
end
check(allDefenseBounded, "all realm and clan doctrines define defenseMult within [0.75, 1.30]")
check(guildsDefaultDefense, "doctrines omitting defenseMult default to 1.0")

---@param ownerKind "security"|"pirate"
---@param attackerKind "security"|"pirate"
---@param ownerOverrides table<string, number|boolean|nil>
---@param attackerOverrides table<string, number|boolean|nil>
---@return number
local function measureBorderPressure(ownerKind, attackerKind, ownerOverrides, attackerOverrides)
    local d = PolityDoctrines.defaultModifiers()
    ---@param ov table<string, number|boolean|nil>
    ---@return PolityModifiers
    local function makeMod(ov)
        ---@type PolityModifiers
        local m = {
            regenMult = d.regenMult,
            raidMult = d.raidMult,
            patrolMult = d.patrolMult,
            defenseMult = d.defenseMult,
            supportMult = d.supportMult,
            strikeChanceMult = d.strikeChanceMult,
            strikeHitMult = d.strikeHitMult,
            strikeFocusMult = d.strikeFocusMult,
            targetDelta = d.targetDelta,
            guildProtection = d.guildProtection,
        }
        local map = m --[[@as table<string, number|nil>]]
        for k, v in pairs(ov) do
            if type(v) == "number" then
                map[k] = v
            elseif v == false then
                map[k] = nil
            end
        end
        return m
    end

    Polities:reset()
    Polities.currentId = 0
    local pOwner = Polities:add(ownerKind, {
        name = "Defender", short = "Def", color = { 1, 1, 1 },
        capital = ownerKind == "security" and 99 or nil,
        seat = ownerKind == "pirate" and 99 or nil,
    })
    local pAttacker = Polities:add(attackerKind, {
        name = "Attacker", short = "Atk", color = { 1, 0, 0 },
        capital = attackerKind == "security" and 98 or nil,
        seat = attackerKind == "pirate" and 98 or nil,
    })
    pOwner.lore = {
        id = "def", title = "Def", voiceTag = "def", motto = "m", ethos = "e", origin = "o",
        news = { capture = { "c" }, loss = { "l" }, raid = { "r" }, truce = { "t" } },
        modifiers = makeMod(ownerOverrides),
        contractWeights = {},
    }
    pAttacker.lore = {
        id = "atk", title = "Atk", voiceTag = "atk", motto = "m", ethos = "e", origin = "o",
        news = { capture = { "c" }, loss = { "l" }, raid = { "r" }, truce = { "t" } },
        modifiers = makeMod(attackerOverrides),
        contractWeights = {},
    }
    Polities.adjacent = { [1] = { 2 }, [2] = { 1 } }
    Polities.hold = {
        [1] = { owner = pOwner.id, shares = { [pOwner.id] = 0.70, [pAttacker.id] = 0.18, [Polities.GUILD] = 0.12 }, since = -100 },
        [2] = { owner = pAttacker.id, shares = { [pAttacker.id] = 0.80, [pOwner.id] = 0.08, [Polities.GUILD] = 0.12 }, since = -100 },
    }
    Polities:setStance(pOwner.id, pAttacker.id, "war")

    local captured = 0
    local origMove = Polities.move
    local raidsCfg = Config.game.polities.raids
    local purgesCfg = Config.game.polities.purges
    local origRaidsChance = raidsCfg.chance
    local origPurgesChance = purgesCfg.chance
    rawset(raidsCfg, "chance", 0)
    rawset(purgesCfg, "chance", 0)
    ---@param self Polities
    ---@param sysId integer
    ---@param fromId string
    ---@param toId string
    ---@param amount number
    ---@return number
    Polities.move = function(self, sysId, fromId, toId, amount)
        if sysId == 1 and fromId == pOwner.id and toId == pAttacker.id then
            captured = captured + amount
        end
        return origMove(self, sysId, fromId, toId, amount)
    end
    Polities:tick(RNG.Create(42))
    Polities.move = origMove
    rawset(raidsCfg, "chance", origRaidsChance)
    rawset(purgesCfg, "chance", origPurgesChance)
    return captured
end

-- Realm defending against pirate raid: owner's raidMult/patrolMult must not increase damage taken
local realmVsPirateLow = measureBorderPressure("security", "pirate", { raidMult = 0.80, patrolMult = 0.80 }, { raidMult = 1.00 })
local realmVsPirateHigh = measureBorderPressure("security", "pirate", { raidMult = 1.30, patrolMult = 1.30 }, { raidMult = 1.00 })
local realmVsPirateAtkHi = measureBorderPressure("security", "pirate", {}, { raidMult = 1.25 })
local realmVsPirateDefHi = measureBorderPressure("security", "pirate", { defenseMult = 1.25 }, { raidMult = 1.00 })
local realmVsPirateNilDef = measureBorderPressure("security", "pirate", { defenseMult = false }, { raidMult = 1.00 })
check(realmVsPirateLow > 0 and math.abs(realmVsPirateHigh - realmVsPirateLow) < 1e-9,
    "realm defense against pirate raid is unaffected by owner raidMult/patrolMult")
check(realmVsPirateAtkHi > realmVsPirateLow,
    "higher attacker raidMult increases border pressure on realm system")
check(realmVsPirateDefHi < realmVsPirateLow,
    "higher owner defenseMult reduces border pressure on realm system")
check(math.abs(realmVsPirateNilDef - realmVsPirateLow) < 1e-9,
    "omitted defenseMult on realm falls back cleanly to 1.0")

-- Clan defending against realm patrol & rival clan raid: owner's raidMult/patrolMult must not increase damage taken
local clanVsRealmLow = measureBorderPressure("pirate", "security", { raidMult = 0.80, patrolMult = 0.80 }, { patrolMult = 1.00 })
local clanVsRealmHigh = measureBorderPressure("pirate", "security", { raidMult = 1.30, patrolMult = 1.30 }, { patrolMult = 1.00 })
local clanVsRealmAtkHi = measureBorderPressure("pirate", "security", {}, { patrolMult = 1.25 })
local clanVsRealmDefHi = measureBorderPressure("pirate", "security", { defenseMult = 1.25 }, { patrolMult = 1.00 })
local clanVsClanLow = measureBorderPressure("pirate", "pirate", { raidMult = 0.80, patrolMult = 0.80 }, { raidMult = 1.00 })
local clanVsClanHigh = measureBorderPressure("pirate", "pirate", { raidMult = 1.30, patrolMult = 1.30 }, { raidMult = 1.00 })
local clanVsRealmNilDef = measureBorderPressure("pirate", "security", { defenseMult = false }, { patrolMult = 1.00 })
check(clanVsRealmLow > 0 and math.abs(clanVsRealmHigh - clanVsRealmLow) < 1e-9,
    "clan defense against realm patrol is unaffected by owner raidMult/patrolMult")
check(clanVsClanLow > 0 and math.abs(clanVsClanHigh - clanVsClanLow) < 1e-9,
    "clan defense against rival clan raid is unaffected by owner raidMult/patrolMult")
check(clanVsRealmAtkHi > clanVsRealmLow,
    "higher attacker patrolMult increases border pressure on clan system")
check(clanVsRealmDefHi < clanVsRealmLow,
    "higher owner defenseMult reduces border pressure on clan system")
check(math.abs(clanVsRealmNilDef - clanVsRealmLow) < 1e-9,
    "omitted defenseMult on clan falls back cleanly to 1.0")

-- ---------------------------------------------------------------------------
-- Test: Polities:heldBy cache matches ownership counts across mutations
-- ---------------------------------------------------------------------------
print("Test: Polities:heldBy cache accuracy across generate, claim, transfer, restore, reset")

---@return boolean
local function heldByMatchesBruteForce()
    ---@type table<string, integer>
    local expected = {}
    for _, h in pairs(Polities.hold) do
        if h.owner then
            expected[h.owner] = (expected[h.owner] or 0) + 1
        end
    end
    for _, p in ipairs(Polities.list) do
        if Polities:heldBy(p.id) ~= (expected[p.id] or 0) then
            return false
        end
    end
    return Polities:heldBy("nonexistent_polity") == 0
end

local heldGalaxy = makeGalaxy(31)
Polities:generate(heldGalaxy, 3101, 1, 1)
check(heldByMatchesBruteForce(), "heldBy matches brute-force counts right after generate")

-- Transfer a non-capital system from its owner to another polity
---@type integer|nil
local xferSys = nil
---@type Polity|nil
local xferTarget = nil
for id, h in pairs(Polities.hold) do
    local owner = Polities.byId[h.owner]
    if owner and owner.capital ~= id and owner.seat ~= id then
        for _, cand in ipairs(Polities.list) do
            if cand.id ~= owner.id then
                xferSys = id
                xferTarget = cand
                break
            end
        end
    end
    if xferSys and xferTarget then break end
end
check(xferSys ~= nil and xferTarget ~= nil, "found transferable system and target polity")
if xferSys and xferTarget then
    local prevOwnerId = Polities.hold[xferSys].owner
    local prevBefore = Polities:heldBy(prevOwnerId)
    local targetBefore = Polities:heldBy(xferTarget.id)
    Polities:transfer(xferSys, xferTarget)
    check(Polities:heldBy(prevOwnerId) == prevBefore - 1, "heldBy decrements previous owner after transfer")
    check(Polities:heldBy(xferTarget.id) == targetBefore + 1, "heldBy increments new owner after transfer")
    check(heldByMatchesBruteForce(), "heldBy matches brute-force counts after transfer")
end

-- Claim a non-capital system for the player polity
Polities:registerPlayerPolity("Vanguard Union", "Vanguard", { 0.2, 0.8, 0.9 }, nil, "security")
---@type integer|nil
local claimSys = nil
for id, h in pairs(Polities.hold) do
    local owner = Polities.byId[h.owner]
    if owner and not owner.isPlayer and owner.capital ~= id then
        claimSys = id
        break
    end
end
check(claimSys ~= nil, "found claimable non-capital system")
if claimSys then
    local prevOwnerId = Polities.hold[claimSys].owner
    local prevBefore = Polities:heldBy(prevOwnerId)
    local playerBefore = Polities:heldBy(Polities.PLAYER)
    local ok = Polities:claimForPlayer(claimSys)
    check(ok == true, "claimForPlayer succeeds")
    check(Polities:heldBy(prevOwnerId) == prevBefore - 1, "heldBy decrements previous owner after claimForPlayer")
    check(Polities:heldBy(Polities.PLAYER) == playerBefore + 1, "heldBy increments player polity after claimForPlayer")
    check(heldByMatchesBruteForce(), "heldBy matches brute-force counts after claimForPlayer")
end

-- Snapshot and restore into a freshly generated galaxy
local heldSnap = Polities:snapshot()
local expectedPlayerHeld = Polities:heldBy(Polities.PLAYER)
Polities:reset()
check(Polities:heldBy(Polities.PLAYER) == 0, "heldBy returns 0 after reset")
Polities:restore(heldSnap)
Polities:generate(heldGalaxy, 3101, 1, 1)
check(Polities:heldBy(Polities.PLAYER) == expectedPlayerHeld, "heldBy matches restored player hold count")
check(heldByMatchesBruteForce(), "heldBy matches brute-force counts after restore")

Polities:reset()
check(Polities:heldBy(Polities.PLAYER) == 0 and heldByMatchesBruteForce(), "heldBy returns 0 for all polities after final reset")

print(string.format("\ntest-bilateral-diplomacy: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
