--[[----------------------------------------------------------------------------
  weapon-duel-sim: headless 1v1 weapon dueling testbed for Meridian.

  Loads the real game definitions (res/data/weapons.toml, WeaponDefs.lua,
  HullDefs.lua) and simulates tactical 1v1 orbital duels across S / M / L / C
  hull classes using the exact TurretHitModel hit/evasion math, capacitor
  budgets, shield regeneration, and DefenseComponent shield/armor mitigation.

  Usage:
      luajit tools/weapon-duel-sim.lua                     full S/M/L/C report
      luajit tools/weapon-duel-sim.lua --hull M            single hull class
      luajit tools/weapon-duel-sim.lua --trials 40         more Monte Carlo trials
      luajit tools/weapon-duel-sim.lua --duel Plasma Railgun M   verbose 1v1
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]weapon%-duel%-sim%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

-- Load real game data
local WeaponClassData = require("Shared.Data.WeaponClassData")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
require("Shared.Definitions.WeaponDefs")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local DefenseComponent = require("Modules.Constructs.Components.DefenseComponent")

-- Load hulls and fittings (via Shared.Definitions)
local Definitions = require("Shared.Definitions")
local Hulls = require("Shared.Registries.Hulls")
local Fittings = Definitions.Fittings

-- ---------------------------------------------------------------------------
-- Combat model constants (matching TurretHitModel.lua & ShipFlightSystem.lua)
-- ---------------------------------------------------------------------------
local TRACK_TO_RAD_S = 0.14
local PD_MITIGATION_PER_MOUNT = 0.15
local PD_MITIGATION_MAX = 0.45
local SIZE_PROFILE = { S = 0.72, M = 1.00, L = 1.48, C = 2.15 }
local SRC_TRACK_BONUS = { S = 1.30, M = 1.05, L = 0.78, C = 0.55 }
-- Typical combat cruise/orbit speeds in GU/s (1 GU = 10 km; so 0.85 = 8.5 km/s scaled)
-- Yields realistic angular velocities 0.05..0.28 rad/s at combat ranges
local HULL_COMBAT_SPEED = { S = 0.85, M = 0.60, L = 0.40, C = 0.24 }
-- Base hull armor fallback by class when hull.stats.armor is unset
local HULL_BASE_ARMOR = { S = 1.5, M = 4.0, L = 18.0, C = 25.0 }
---@class DuelWeaponEntry
---@field key? string
---@field short? string
---@field size? string
---@field enumId? integer
---@field def? WeaponDefinition
---@field profile WeaponClassProfile
---@field isBeam? boolean
---@field cycleTime? number
---@field beamDuration? number
---@field shotDamage? number
---@field rawDps? number
---@field capPerSec? number
---@field optimalGU number
---@field falloffGU number
---@field maxRangeGU? number
---@field prefRangeGU? number
---@field innerRangeGU? number
---@field isBrawler? boolean
---@field isStandoff? boolean

---@class DuelShipState
---@field hull HullDefinition
---@field class string
---@field wep DuelWeaponEntry
---@field mounts integer
---@field hp number
---@field def DefenseComponent
---@field cap number
---@field capMax number
---@field capRate number
---@field speed number
---@field cooldown number
---@field shots integer
---@field hits integer
---@field totalDmg number
---@field openingRangeGU number
---@field innerRangeGU number
---@field engagedOpening boolean
---@field isBrawler boolean
---@field isStandoff boolean
---@field closingBurstActive number
---@field closingBurstCd number

---@class FleetShipState
---@field hull HullDefinition
---@field class string
---@field hp number
---@field def DefenseComponent
---@field cap number
---@field capMax number
---@field capRate number
---@field speed number
---@field dmgMult number
---@field rangeMult number
---@field trackMult number
---@field openingRangeGU number
---@field innerRangeGU number
---@field prefRangeGU number
---@field engagedOpening boolean
---@field isBrawler boolean
---@field isStandoff boolean
---@field closingBurstActive number
---@field closingBurstCd number
---@field antiSwarmCount integer
---@field weapons { wep: DuelWeaponEntry, cd: number }[]
---@field pdCds number[]

---@param hull HullDefinition
---@return number
local function hullBaseArmor(hull)
    return (hull.stats and hull.stats.armor) or HULL_BASE_ARMOR[hull.class] or 2
end
-- Representative combat hulls per class
local CLASS_HULL_NAME = { S = "Harpy", M = "Manticore", L = "Hydra", C = "Leviathan" }

-- Mount size ordering (s < m < l < c)
local MOUNT_ORDER = { s = 1, m = 2, l = 3, c = 4 }

-- Weapons to evaluate in the dueling testbed (core standard archetypes)
local WEAPON_CATALOG_RAW = {
    { key = "FlakCannon",        short = "Flak",    size = "s", enumId = Enums.Weapon.Type.FlakCannon },
    { key = "LaserBolt",         short = "Bolt",    size = "s", enumId = Enums.Weapon.Type.LaserBolt },
    { key = "Laser",             short = "Beam",    size = "m", enumId = Enums.Weapon.Type.Laser },
    { key = "Plasma",            short = "Plasma",  size = "m", enumId = Enums.Weapon.Type.Plasma },
    { key = "MissileRocket",     short = "Rocket",  size = "m", enumId = Enums.Weapon.Type.MissileRocket },
    { key = "Railgun",           short = "Rail",    size = "l", enumId = Enums.Weapon.Type.Railgun },
    { key = "MissileTorpedo",    short = "Torp",    size = "l", enumId = Enums.Weapon.Type.MissileTorpedo },
    { key = "CapitalBeam",       short = "Sunspr",  size = "c", enumId = Enums.Weapon.Type.CapitalBeam },
    { key = "CapitalRailgun",    short = "Goliath", size = "c", enumId = Enums.Weapon.Type.CapitalRailgun },
    { key = "CapitalPlasma",     short = "Helios",  size = "c", enumId = Enums.Weapon.Type.CapitalPlasma },
    { key = "CapitalTorpedo",    short = "Maelst",  size = "c", enumId = Enums.Weapon.Type.CapitalTorpedo },
}
---@type DuelWeaponEntry[]
local WEAPON_CATALOG = WEAPON_CATALOG_RAW --[[@as DuelWeaponEntry[] ]]

-- Resolve live WeaponDefinition + WeaponClassProfile for each entry
for _, w in ipairs(WEAPON_CATALOG) do
    w.def = assert(WeaponRegistry:get(w.enumId), "missing weapon def: " .. w.key)
    w.profile = assert(WeaponClassData.forWeaponId(w.enumId), "missing weapon profile: " .. w.key)
    -- Beam weapons (damage == 0, damagePerSecond > 0): model per-cycle burst
    -- using live WeaponDefs cooldown (total cycle) and beamDuration (active beam time).
    if (w.def.damage or 0) <= 0 and (w.def.damagePerSecond or 0) > 0 then
        w.isBeam = true
        w.cycleTime = math.max(0.05, w.def.cooldown or 0.08)
        w.beamDuration = w.def.beamDuration
            or (w.def.effect and w.def.effect.duration)
            or w.cycleTime
        w.shotDamage = w.def.damagePerSecond * w.beamDuration
    else
        w.isBeam = false
        w.shotDamage = w.def.damage or 0
        w.cycleTime = math.max(0.05, w.def.cooldown or 1.0)
    end
    w.rawDps = w.shotDamage / w.cycleTime
    w.capPerSec = (w.def.capacitorCost or 0) / w.cycleTime
    w.optimalGU = w.profile.optimal
    w.falloffGU = w.profile.falloff
    w.maxRangeGU = w.def.range or (w.optimalGU + w.falloffGU * 1.5)
    local openingGU, innerGU, _, isBrawler, isStandoff = LoadoutRangePolicy.engagementBands({ w.def }, 1.0)
    w.prefRangeGU = openingGU or math.max(0.8, w.optimalGU * 0.80)
    w.innerRangeGU = innerGU or w.prefRangeGU
    w.isBrawler = isBrawler
    w.isStandoff = isStandoff
end

-- Dynamic range-closing burst parameters (mirrored with Modules.NPC.Actions.Attack)
local CLOSING_BURST_DURATION = 4.0
local CLOSING_BURST_COOLDOWN = 9.0

---@param ship { class: string, openingRangeGU: number, innerRangeGU: number, engagedOpening: boolean, isBrawler: boolean, isStandoff: boolean, closingBurstActive: number, closingBurstCd: number, speed: number }
---@param dist number
---@param dt number
---@param allowBurst boolean
---@param oppIsBrawler? boolean
---@return number radialVelocity
local function computeRadialStep(ship, dist, dt, allowBurst, oppIsBrawler)
    local isMixed = ship.isBrawler and (ship.innerRangeGU < ship.openingRangeGU * 0.78)
    if not ship.engagedOpening and dist <= ship.openingRangeGU * 1.05 then
        ship.engagedOpening = true
    end
    -- Mixed sniper+brawler loadouts (e.g. Plasma+Rail) hold their opening standoff
    -- band against dedicated close-range brawlers (e.g. Torp+Flak, Beam+Torp) and
    -- close into their inner full-battery band against standoff snipers.
    local useInner = ship.engagedOpening and not (isMixed and oppIsBrawler)
    local desiredR = useInner and ship.innerRangeGU or ship.openingRangeGU
    if ship.closingBurstActive > 0 then
        ship.closingBurstActive = math.max(0, ship.closingBurstActive - dt)
    elseif ship.closingBurstCd > 0 then
        ship.closingBurstCd = math.max(0, ship.closingBurstCd - dt)
    end
    if allowBurst and ship.isBrawler and not (isMixed and oppIsBrawler)
        and dist > desiredR * 1.18 and ship.closingBurstActive <= 0 and ship.closingBurstCd <= 0
    then
        ship.closingBurstActive = CLOSING_BURST_DURATION
        ship.closingBurstCd = CLOSING_BURST_DURATION + CLOSING_BURST_COOLDOWN
    end

    local err = desiredR - dist -- >0 wants farther, <0 wants closer
    if allowBurst and ship.closingBurstActive > 0 and err < 0 then
        local burstMult = (ship.class == "C") and 0.98 or (isMixed and 1.18 or 0.74)
        local errGain = isMixed and 1.25 or 0.80
        return Math.Clamp(err * errGain, -1, 0) * ship.speed * burstMult
    elseif isMixed and oppIsBrawler and err > 0 then
        -- Mixed long+short loadout (e.g. Plasma+Rail) actively kites a dedicated pure brawler
        -- back toward its opening standoff range where its long-range battery dominates.
        return Math.Clamp(err * 0.75, 0, 1) * ship.speed * 1.15
    elseif allowBurst and err > 0 and ship.isStandoff then
        local kiteMult = (ship.class == "C") and 0.56 or 0.63
        return Math.Clamp(err * 0.5, 0, 1) * ship.speed * kiteMult
    end
    return Math.Clamp(err * 0.5, -1, 1) * ship.speed * 0.65
end

---@type table<string, DuelWeaponEntry>
local WEAPON_BY_SHORT = {}
for _, w in ipairs(WEAPON_CATALOG) do
    WEAPON_BY_SHORT[w.short:lower()] = w
    WEAPON_BY_SHORT[w.key:lower()] = w
end

-- Exact TurretHitModel hit chance + roll (mirrored from TurretHitModel.lua)
---@param attClass string
---@param defClass string
---@param dist number
---@param vOrbit number
---@param w DuelWeaponEntry
---@param defAntiSwarmCount? integer
---@return number, number
local function calcHitChance(attClass, defClass, dist, vOrbit, w, defAntiSwarmCount)
    local profile = w.profile
    local optimal = w.optimalGU
    local falloff = w.falloffGU
    local rangeExp = 0
    if dist > optimal then
        local over = (dist - optimal) / math.max(0.25, falloff)
        rangeExp = over * over
    end

    local hullProfile = SIZE_PROFILE[defClass] or 1.0
    local srcTrackBonus = SRC_TRACK_BONUS[attClass] or 1.05
    if profile.antiSwarm and (attClass == "L" or attClass == "C") then
        srcTrackBonus = 1.30
    end
    if profile.guided then
        local guidedSrcDamp = math.min(1.0, srcTrackBonus)
        local velRef = math.max(0.10, profile.guidedVelRef or 1.25)
        local speedRatio = vOrbit / math.max(0.10, velRef * hullProfile * guidedSrcDamp)
        local speedExp = speedRatio * speedRatio * 0.55
        local pdMounts = defAntiSwarmCount or 0
        local pdMult = 1.0 - math.min(PD_MITIGATION_MAX, pdMounts * PD_MITIGATION_PER_MOUNT)
        local rawChance = (0.5 ^ (rangeExp + speedExp)) * pdMult
        local chance = rawChance < 0.005 and 0.0 or math.min(0.96, rawChance)
        local sigMin = profile.sigMin or 0.65
        local sigMax = profile.sigMax or 1.18
        local sigScale = math.min(sigMax, math.max(sigMin, hullProfile))
        return chance, sigScale
    end

    local omega = vOrbit / math.max(dist, 0.55)
    local baseTrack = profile.tracking * TRACK_TO_RAD_S * srcTrackBonus
    local effectiveTrack = baseTrack * hullProfile
    local trackRatio = omega / math.max(0.015, effectiveTrack)
    local trackExp = trackRatio * trackRatio * 0.85

    local rawChance = 0.5 ^ (rangeExp + trackExp)
    local chance = rawChance < 0.005 and 0.0 or math.min(0.95, rawChance)
    local bonusScale = 1.0
    if profile.antiSwarm and defClass == "S" then
        bonusScale = 1.45
    end
    return chance, bonusScale
end

---@param chance number
---@param bonusScale number
---@return boolean, number
local function rollQuality(chance, bonusScale)
    if chance <= 0 then return false, 0.0 end
    local r = math.random()
    if r > chance then return false, 0.0 end
    local q = r / math.max(0.01, chance)
    ---@type number
    local mult
    if q < 0.08 then mult = 1.50
    elseif q < 0.35 then mult = 1.20
    elseif q < 0.82 then mult = 1.00
    else mult = 0.65 end
    return true, mult * bonusScale
end

--- Count how many mounts on `hull` can fit weapon `w`, or use a fixed battery
--- of 2 mounts (1 pair) for fair apples-to-apples weapon comparison.
---@param classLetter string
---@return HullDefinition
local function getHullByClass(classLetter)
    local targetName = CLASS_HULL_NAME[classLetter]
    for _, h in ipairs(Hulls:getAll()) do
        if h.name == targetName then return h end
    end
    error("Hull not found for class: " .. tostring(classLetter))
end

---@param hull HullDefinition
---@return integer
local function maxMountSizeForHull(hull)
    local best = 1
    for _, s in ipairs(hull.sockets or {}) do
        local o = MOUNT_ORDER[s.mountSizeClass] or 1
        if o > best then best = o end
    end
    return best
end

--- Simulate one 1v1 duel between (hullA, wepA) and (hullB, wepB).
--- Both ships start at `startDistGU` and maneuver toward their weapon's
--- preferred orbit range while orbiting tangentially at their combat speed.
---@param hullA HullDefinition
---@param wepA DuelWeaponEntry
---@param hullB HullDefinition
---@param wepB DuelWeaponEntry
---@param verbose? boolean
---@param startDistGU? number
---@return string, number
local function simulateDuel(hullA, wepA, hullB, wepB, verbose, startDistGU)
    local dt = 0.05
    local maxTime = 180.0
    local mountsA, mountsB = 2, 2 -- 1 symmetric pair of the tested weapon

    ---@param hull HullDefinition
    ---@param wep DuelWeaponEntry
    ---@param mounts integer
    ---@return DuelShipState
    local function makeShip(hull, wep, mounts)
        local def = DefenseComponent(
            hull.stats.maxHealth,
            hull.stats.maxShield,
            hullBaseArmor(hull),
            hull.stats.shieldRegen
        )
        return {
            hull = hull,
            class = hull.class,
            wep = wep,
            mounts = mounts,
            hp = hull.stats.maxHealth,
            def = def,
            cap = hull.capacitor.maxCharge,
            capMax = hull.capacitor.maxCharge,
            capRate = hull.capacitor.chargeRate,
            speed = HULL_COMBAT_SPEED[hull.class] or 0.5,
            cooldown = 0,
            shots = 0,
            hits = 0,
            totalDmg = 0,
            openingRangeGU = wep.prefRangeGU or 4.0,
            innerRangeGU = wep.innerRangeGU or wep.prefRangeGU or 4.0,
            engagedOpening = (wep.innerRangeGU or wep.prefRangeGU or 4.0) >= (wep.prefRangeGU or 4.0) - 1e-3,
            isBrawler = wep.isBrawler == true,
            isStandoff = wep.isStandoff == true,
            closingBurstActive = 0,
            closingBurstCd = 0,
        }
    end

    local a = makeShip(hullA, wepA, mountsA)
    local b = makeShip(hullB, wepB, mountsB)

    local dist = startDistGU or Math.Clamp((wepA.prefRangeGU + wepB.prefRangeGU) * 0.5, 2.5, 9.5)
    local t = 0
    local sumDist, steps = 0, 0

    ---@param att DuelShipState
    ---@param tgt DuelShipState
    local function stepFire(att, tgt)
        att.cooldown = att.cooldown - dt
        if att.cooldown > 0 then return end
        if dist > att.wep.maxRangeGU then return end
        local cost = (att.wep.def.capacitorCost or 0) * att.mounts
        if att.cap < cost then return end

        att.cap = att.cap - cost
        att.cooldown = att.wep.cycleTime

        -- Relative tangential speed: both orbit, with partial angular cancellation
        local vOrbit = math.sqrt(tgt.speed * tgt.speed + (att.speed * 0.45) ^ 2)
        local tgtPdMounts = tgt.wep.profile.antiSwarm and tgt.mounts or 0
        local chance, bonusScale = calcHitChance(att.class, tgt.class, dist, vOrbit, att.wep, tgtPdMounts)

        for _ = 1, att.mounts do
            att.shots = att.shots + 1
            local hit, mult = rollQuality(chance, bonusScale)
            if hit then
                att.hits = att.hits + 1
                local raw = att.wep.shotDamage * mult
                local hullDmg, absorbed = tgt.def:applyDamage(raw, att.wep.profile)
                tgt.hp = tgt.hp - hullDmg
                att.totalDmg = att.totalDmg + hullDmg + absorbed
            end
        end
    end

    while t < maxTime and a.hp > 0 and b.hp > 0 do
        t = t + dt
        steps = steps + 1
        sumDist = sumDist + dist

        -- Range control: shared two-band engagement; enable closing bursts on C-class brawlers
        -- against standoff snipers so Class S/M baseline balance is preserved while capital
        -- brawlers break kiting stalemates.
        local allowBurstA = (a.class == "C") and (b.isStandoff or a.isStandoff)
        local allowBurstB = (b.class == "C") and (a.isStandoff or b.isStandoff)
        local radA = computeRadialStep(a, dist, dt, allowBurstA)
        local radB = computeRadialStep(b, dist, dt, allowBurstB)
        dist = math.max(0.6, dist + (radA + radB) * dt)

        -- Regen shields & capacitor
        a.def:update(dt)
        b.def:update(dt)
        a.cap = math.min(a.capMax, a.cap + a.capRate * dt)
        b.cap = math.min(b.capMax, b.cap + b.capRate * dt)

        -- Fire weapons
        stepFire(a, b)
        stepFire(b, a)
    end

    local winner = "draw"
    if a.hp > 0 and b.hp <= 0 then winner = "A"
    elseif b.hp > 0 and a.hp <= 0 then winner = "B"
    else
        -- Timeout tiebreak by remaining % effective HP
        local pctA = (a.hp + a.def:getCurrentShield()) / (a.hull.stats.maxHealth + a.hull.stats.maxShield)
        local pctB = (b.hp + b.def:getCurrentShield()) / (b.hull.stats.maxHealth + b.hull.stats.maxShield)
        if pctA > pctB + 0.02 then winner = "A"
        elseif pctB > pctA + 0.02 then winner = "B" end
    end

    if verbose then
        local avgKm = (sumDist / math.max(1, steps)) * 10
        print(string.format("  Winner: %s  |  TTK: %.1fs  |  Avg Range: %.1f km", winner, t, avgKm))
        print(string.format("  A (%s %s): HP %.0f/%.0f, Shd %.0f/%.0f, Hit %.0f%% (%d/%d), EffDPS %.1f",
            a.hull.name, a.wep.short, math.max(0, a.hp), a.hull.stats.maxHealth,
            a.def:getCurrentShield(), a.hull.stats.maxShield,
            100 * a.hits / math.max(1, a.shots), a.hits, a.shots, a.totalDmg / math.max(0.1, t)))
        print(string.format("  B (%s %s): HP %.0f/%.0f, Shd %.0f/%.0f, Hit %.0f%% (%d/%d), EffDPS %.1f",
            b.hull.name, b.wep.short, math.max(0, b.hp), b.hull.stats.maxHealth,
            b.def:getCurrentShield(), b.hull.stats.maxShield,
            100 * b.hits / math.max(1, b.shots), b.hits, b.shots, b.totalDmg / math.max(0.1, t)))
    end

    return winner, t
end

local ENGAGE_RANGES = { 2.5, 5.5, 9.0 } -- Close (25 km), Mid (55 km), Long (90 km)

---@param hullA HullDefinition
---@param wepA DuelWeaponEntry
---@param hullB HullDefinition
---@param wepB DuelWeaponEntry
---@param trials integer
---@return number, number
local function runMatchup(hullA, wepA, hullB, wepB, trials)
    local winsA, winsB, draws, sumT = 0, 0, 0, 0
    for i = 1, trials do
        math.randomseed(10000 + i * 7919)
        local startDist = ENGAGE_RANGES[((i - 1) % #ENGAGE_RANGES) + 1]
        local w, t = simulateDuel(hullA, wepA, hullB, wepB, false, startDist)
        if w == "A" then winsA = winsA + 1
        elseif w == "B" then winsB = winsB + 1
        else draws = draws + 1 end
        sumT = sumT + t
    end
    return (winsA + draws * 0.5) / trials, sumT / trials
end

-- ---------------------------------------------------------------------------
-- CLI argument parsing
-- ---------------------------------------------------------------------------
---@type string[]
local args = { ... }
local trials = 24
---@type string|nil
local onlyHull = nil
---@type string|nil, string|nil, string|nil
local duelA, duelB, duelClass = nil, nil, nil
do
    local i = 1
    while i <= #args do
        if args[i] == "--trials" and args[i + 1] then
            trials = math.max(1, tonumber(args[i + 1]) or 24)
            i = i + 2
        elseif args[i] == "--hull" and args[i + 1] then
            onlyHull = args[i + 1]:upper()
            i = i + 2
        elseif args[i] == "--duel" and args[i + 1] and args[i + 2] then
            duelA = args[i + 1]
            duelB = args[i + 2]
            duelClass = (args[i + 3] or "M"):upper()
            i = i + 4
        else
            i = i + 1
        end
    end
end

-- Single verbose duel mode
if duelA and duelB then
    local wA = assert(WEAPON_BY_SHORT[duelA:lower()], "Unknown weapon: " .. duelA)
    local wB = assert(WEAPON_BY_SHORT[duelB:lower()], "Unknown weapon: " .. duelB)
    local hull = getHullByClass(duelClass or "M")
    print(string.format("=== Verbose Duel: %s (%s) — %s vs %s ===", hull.name, duelClass, wA.short, wB.short))
    math.randomseed(42)
    simulateDuel(hull, wA, hull, wB, true)
    os.exit(0)
end

-- 1. Print Weapon Spec Table
print("========================================================================================")
print("MERIDIAN HEADLESS WEAPON DUELING TESTBED")
print("========================================================================================")
print(string.format("%-8s %-4s %7s %7s %7s %8s %6s %6s %6s %7s",
    "Weapon", "Size", "RawDPS", "Cycle", "Cap/s", "Opt(km)", "Track", "ShdM", "ArmM", "Special"))
print(string.rep("-", 88))
for _, w in ipairs(WEAPON_CATALOG) do
    local spec = w.profile.guided and "Guided" or (w.profile.antiSwarm and "Anti-S" or "-")
    print(string.format("%-8s %-4s %7.1f %6.2fs %7.1f %8.0f %6.2f %5.2fx %5.2fx %7s",
        w.short, w.size:upper(), w.rawDps, w.cycleTime, w.capPerSec,
        w.profile.optimalM / 1000, w.profile.tracking,
        w.profile.shieldMult, w.profile.armorMult, spec))
end
print("")

-- 2. Round-Robin Matrices per Hull Class
local classes = onlyHull and { onlyHull } or { "S", "M", "L", "C" }
local totalBalancedRows, totalMatrixRows = 0, 0
for _, cls in ipairs(classes) do
    local hull = getHullByClass(cls)
    local maxMount = maxMountSizeForHull(hull)
    ---@type DuelWeaponEntry[]
    local eligible = {}
    for _, w in ipairs(WEAPON_CATALOG) do
        if (MOUNT_ORDER[w.size] or 1) <= maxMount then
            eligible[#eligible + 1] = w
        end
    end

    print(string.format("=== CLASS %s: %s (HP %.0f, Shd %.0f, Reg %.0f/s, Arm %.1f, Cap %.0f+%.0f/s, Spd %.2f) ===",
        cls, hull.name, hull.stats.maxHealth, hull.stats.maxShield, hull.stats.shieldRegen,
        hullBaseArmor(hull), hull.capacitor.maxCharge, hull.capacitor.chargeRate, HULL_COMBAT_SPEED[cls]))

    -- Header
    local hdr = string.format("%-8s", "Row\\Col")
    for _, w in ipairs(eligible) do hdr = hdr .. string.format(" %7s", w.short) end
    hdr = hdr .. " |  AvgWin%   Status"
    print(hdr)
    print(string.rep("-", #hdr))

    for _, wA in ipairs(eligible) do
        local line = string.format("%-8s", wA.short)
        local sumWr, count = 0, 0
        for _, wB in ipairs(eligible) do
            if wA == wB then
                line = line .. string.format(" %7s", "---")
            else
                local wr = runMatchup(hull, wA, hull, wB, trials)
                sumWr = sumWr + wr
                count = count + 1
                line = line .. string.format(" %6.0f%%", wr * 100)
            end
        end
        local avg = count > 0 and (sumWr / count * 100) or 50
        local status = avg >= 72 and "OVERPOWERED" or (avg <= 28 and "WEAK" or "balanced")
        totalMatrixRows = totalMatrixRows + 1
        if status == "balanced" then totalBalancedRows = totalBalancedRows + 1 end
        print(string.format("%s |  %6.1f%%   %s", line, avg, status))
    end
    print("")
end

-- 3. Cross-Class RPS Check (does size-class / weapon-class rock-paper-scissors hold?)
if not onlyHull then
    print("=== CROSS-CLASS RPS CHECKS (A vs B, % Win Rate for A & Avg TTK) ===")
    local checks = {
        { "S", "Flak",   "S", "Bolt",   "Flak anti-swarm screen vs Bolt interceptor" },
        { "S", "Plasma", "L", "Rail",   "Agile S Plasma orbiter vs L Railgun sniper" },
        { "L", "Flak",   "S", "Plasma", "L Flak anti-fighter vs S Plasma orbiter" },
        { "M", "Rocket", "S", "Bolt",   "M Guided Rocket vs evasive S Bolt" },
        { "L", "Rail",   "L", "Beam",   "L Armor-piercing Rail vs L Shield-shred Beam" },
        { "C", "Sunspr", "C", "Rail",   "C Sunspear Capital Laser vs C Railgun" },
        { "C", "Sunspr", "S", "Plasma", "C Sunspear tracking penalty vs S orbiter" },
    }
    for _, c in ipairs(checks) do
        local hA, wA = getHullByClass(c[1]), WEAPON_BY_SHORT[c[2]:lower()]
        local hB, wB = getHullByClass(c[3]), WEAPON_BY_SHORT[c[4]:lower()]
        local wr, ttk = runMatchup(hA, wA, hB, wB, trials)
        print(string.format("  %-14s vs %-14s -> %5.0f%% (TTK %4.1fs)  [%s]",
            c[1] .. " " .. c[2], c[3] .. " " .. c[4], wr * 100, ttk, c[5]))
    end

    print("\n=== SAME-MOUNT-TIER RPS SUMMARY ===")
    local tiers = {
        { label = "S-Mount (on S Harpy)",     hull = "S", list = { "Flak", "Bolt" } },
        { label = "M-Mount (on M Manticore)", hull = "M", list = { "Beam", "Plasma", "Rocket" } },
        { label = "L-Mount (on L Hydra)",     hull = "L", list = { "Rail", "Torp" } },
        { label = "L/C-Mount (on C Leviathan)", hull = "C", list = { "Rail", "Torp", "Sunspr", "Goliath", "Helios", "Maelst" } },
    }
    for _, tier in ipairs(tiers) do
        local hull = getHullByClass(tier.hull)
        print(string.format("  %s:", tier.label))
        for _, nameA in ipairs(tier.list) do
            local wA = WEAPON_BY_SHORT[nameA:lower()]
            ---@type string[]
            local parts = {}
            local sum, cnt = 0, 0
            for _, nameB in ipairs(tier.list) do
                if nameA ~= nameB then
                    local wB = WEAPON_BY_SHORT[nameB:lower()]
                    local wr = runMatchup(hull, wA, hull, wB, trials)
                    sum = sum + wr
                    cnt = cnt + 1
                    parts[#parts + 1] = string.format("vs %s %.0f%%", nameB, wr * 100)
                end
            end
            print(string.format("    %-8s avg %5.1f%%  (%s)", nameA, (sum / math.max(1, cnt)) * 100, table.concat(parts, ", ")))
        end
    end

    -- 4. Multi-mount / Keystone / N-vs-1 Fleet Simulator
    --- Assert that every weapon in `mountsSpec` legally fits an available socket
    --- on `hull` according to `WeaponMountSizing:fits` (each mirrored socket
    --- pair provides 2 physical mounts).
    ---@param hull HullDefinition
    ---@param mountsSpec { wep: string, count?: integer }[]
    local function assertLoadoutFitsHull(hull, mountsSpec)
        ---@type string[]
        local available = {}
        for _, s in ipairs(hull.sockets or {}) do
            available[#available + 1] = s.mountSizeClass
            available[#available + 1] = s.mountSizeClass
        end
        table.sort(available, function(a, b)
            return (WeaponMountSizing:order(a) or 0) < (WeaponMountSizing:order(b) or 0)
        end)
        ---@type { wep: DuelWeaponEntry, size: string }[]
        local requested = {}
        for _, m in ipairs(mountsSpec) do
            ---@type DuelWeaponEntry
            local w = assert(WEAPON_BY_SHORT[m.wep:lower()], "Unknown weapon in fleet spec: " .. tostring(m.wep))
            ---@type string
            local wSize = w.def.mountSizeClass or w.size or "s"
            for _ = 1, (m.count or 2) do
                requested[#requested + 1] = { wep = w, size = wSize }
            end
        end
        -- Assign largest weapons first so greedy matching is exact for a total order.
        table.sort(requested, function(a, b)
            return (WeaponMountSizing:order(a.size) or 0) > (WeaponMountSizing:order(b.size) or 0)
        end)
        ---@type boolean[]
        local used = {}
        for _, req in ipairs(requested) do
            local placed = false
            for idx, mountSize in ipairs(available) do
                if not used[idx] and WeaponMountSizing:fits(mountSize, req.size) then
                    used[idx] = true
                    placed = true
                    break
                end
            end
            assert(placed, string.format(
                "Illegal loadout on %s (%s): weapon %s (size %s) does not fit any available socket",
                hull.name, hull.class, req.wep.short, tostring(req.size)))
        end
    end

    -- Point-defense interception model (mirrored from ProjectileSystem.PD_CONFIG)
    local PD_COOLDOWN = 1.6
    local PD_INTERCEPT_CHANCE = 0.45

    ---@param hull HullDefinition
    ---@param mountsSpec { wep: string, count?: integer }[]
    ---@param mods? table<string, number>
    ---@return FleetShipState
    local function makeFleetShip(hull, mountsSpec, mods)
        assertLoadoutFitsHull(hull, mountsSpec)
        mods = mods or {}
        local maxHp = hull.stats.maxHealth * (mods.maxHealth or 1)
        local maxShd = hull.stats.maxShield * (mods.maxShield or 1)
        local regen = hull.stats.shieldRegen * (mods.shieldRegen or 1)
        local armor = hullBaseArmor(hull) + (mods.armor or 0)
        local def = DefenseComponent(maxHp, maxShd, armor, regen)
        ---@type { wep: DuelWeaponEntry, cd: number }[]
        local weapons = {}
        ---@type WeaponDefinition[]
        local fittedDefs = {}
        ---@type number[]
        local pdCds = {}
        local antiSwarmCount = 0
        local rangeMult = mods.weaponRange or 1
        for _, m in ipairs(mountsSpec) do
            ---@type DuelWeaponEntry
            local w = WEAPON_BY_SHORT[m.wep:lower()]
            for _ = 1, (m.count or 2) do
                weapons[#weapons + 1] = { wep = w, cd = 0 }
                fittedDefs[#fittedDefs + 1] = w.def
                if w.profile and w.profile.antiSwarm then
                    pdCds[#pdCds + 1] = 0
                    antiSwarmCount = antiSwarmCount + 1
                end
            end
        end
        local openingGU, innerGU, _, isBrawler, isStandoff = LoadoutRangePolicy.engagementBands(fittedDefs, rangeMult)
        local openR = openingGU or 4.0
        local innerR = innerGU or openR
        return {
            hull = hull,
            class = hull.class,
            hp = maxHp,
            def = def,
            cap = hull.capacitor.maxCharge,
            capMax = hull.capacitor.maxCharge,
            capRate = hull.capacitor.chargeRate,
            speed = (HULL_COMBAT_SPEED[hull.class] or 0.5) * (mods.thrust or 1),
            dmgMult = mods.weaponDamage or 1,
            rangeMult = rangeMult,
            trackMult = mods.weaponTracking or 1,
            openingRangeGU = openR,
            innerRangeGU = innerR,
            prefRangeGU = innerR,
            engagedOpening = innerR >= openR - 1e-3,
            isBrawler = isBrawler,
            isStandoff = isStandoff,
            closingBurstActive = 0,
            closingBurstCd = 0,
            antiSwarmCount = antiSwarmCount,
            weapons = weapons,
            pdCds = pdCds,
        }
    end

    ---@param hullA HullDefinition
    ---@param specA { wep: string, count?: integer }[]
    ---@param countA integer
    ---@param modsA table<string, number>|nil
    ---@param hullB HullDefinition
    ---@param specB { wep: string, count?: integer }[]
    ---@param countB integer
    ---@param modsB table<string, number>|nil
    ---@param startDistGU? number
    ---@return string, number, integer
    local function simFleetBattle(hullA, specA, countA, modsA, hullB, specB, countB, modsB, startDistGU)
        local dt, maxTime = 0.05, 600.0
        ---@type FleetShipState[], FleetShipState[]
        local teamA, teamB = {}, {}
        for i = 1, countA do teamA[i] = makeFleetShip(hullA, specA, modsA) end
        for i = 1, countB do teamB[i] = makeFleetShip(hullB, specB, modsB) end

        local dist = startDistGU or 5.5
        local t = 0
        ---@param team FleetShipState[]
        ---@return FleetShipState|nil
        local function aliveFirst(team)
            for _, s in ipairs(team) do if s.hp > 0 then return s end end
            return nil
        end
        ---@param s FleetShipState
        local function tickShipTimers(s)
            for m = 1, #s.pdCds do
                if s.pdCds[m] > 0 then
                    s.pdCds[m] = math.max(0, s.pdCds[m] - dt)
                end
            end
        end
        ---@param tgt FleetShipState
        ---@return boolean intercepted
        local function tryPointDefenseIntercept(tgt)
            local cds = tgt.pdCds
            if not cds or #cds == 0 then return false end
            for m = 1, #cds do
                if cds[m] <= 0 then
                    cds[m] = PD_COOLDOWN
                    return math.random() < PD_INTERCEPT_CHANCE
                end
            end
            return false
        end
        ---@param att FleetShipState
        ---@param tgt FleetShipState
        local function fireShip(att, tgt)
            local vOrbit = math.sqrt(tgt.speed * tgt.speed + (att.speed * 0.45) ^ 2)
            for _, slot in ipairs(att.weapons) do
                slot.cd = slot.cd - dt
                if slot.cd <= 0 and dist <= slot.wep.maxRangeGU * att.rangeMult then
                    local cost = slot.wep.def.capacitorCost or 0
                    if att.cap >= cost then
                        att.cap = att.cap - cost
                        slot.cd = slot.wep.cycleTime
                        -- Flak point-defense interception against incoming guided ordnance
                        -- (intercepted shots deal zero hull or shield damage)
                        if not (slot.wep.profile.guided and tryPointDefenseIntercept(tgt)) then
                            -- Apply Keystone range & tracking modifiers
                            local effW = {
                                profile = {
                                    tracking = slot.wep.profile.tracking * att.trackMult,
                                    guided = slot.wep.profile.guided,
                                    antiSwarm = slot.wep.profile.antiSwarm,
                                    shieldMult = slot.wep.profile.shieldMult,
                                    armorMult = slot.wep.profile.armorMult,
                                    sigMin = slot.wep.profile.sigMin,
                                    sigMax = slot.wep.profile.sigMax,
                                    guidedVelRef = slot.wep.profile.guidedVelRef,
                                },
                                optimalGU = slot.wep.optimalGU * att.rangeMult,
                                falloffGU = slot.wep.falloffGU * att.rangeMult,
                            }
                            local ch, bonus = calcHitChance(att.class, tgt.class, dist, vOrbit, effW --[[@as DuelWeaponEntry]], tgt.antiSwarmCount)
                            local hit, mult = rollQuality(ch, bonus)
                            if hit then
                                local raw = slot.wep.shotDamage * att.dmgMult * mult
                                local hullDmg = tgt.def:applyDamage(raw, slot.wep.profile)
                                tgt.hp = tgt.hp - hullDmg
                            end
                        end
                    end
                end
            end
        end

        while t < maxTime do
            local leadA, leadB = aliveFirst(teamA), aliveFirst(teamB)
            if not leadA or not leadB then break end
            t = t + dt
            local allowFleetBurstA = (leadA.class == "C") or leadB.isStandoff
            local allowFleetBurstB = (leadB.class == "C") or leadA.isStandoff
            local pureBrawlerA = leadA.isBrawler and not (leadA.innerRangeGU < leadA.openingRangeGU * 0.78)
            local pureBrawlerB = leadB.isBrawler and not (leadB.innerRangeGU < leadB.openingRangeGU * 0.78)
            local radA = computeRadialStep(leadA, dist, dt, allowFleetBurstA, pureBrawlerB)
            local radB = computeRadialStep(leadB, dist, dt, allowFleetBurstB, pureBrawlerA)
            dist = math.max(0.6, dist + (radA + radB) * dt)

            for _, s in ipairs(teamA) do
                if s.hp > 0 then
                    tickShipTimers(s)
                    s.def:update(dt)
                    s.cap = math.min(s.capMax, s.cap + s.capRate * dt)
                    local tgt = aliveFirst(teamB)
                    if tgt then fireShip(s, tgt) end
                end
            end
            for _, s in ipairs(teamB) do
                if s.hp > 0 then
                    tickShipTimers(s)
                    s.def:update(dt)
                    s.cap = math.min(s.capMax, s.cap + s.capRate * dt)
                    local tgt = aliveFirst(teamA)
                    if tgt then fireShip(s, tgt) end
                end
            end
        end
        local aUp, bUp = 0, 0
        for _, s in ipairs(teamA) do if s.hp > 0 then aUp = aUp + 1 end end
        for _, s in ipairs(teamB) do if s.hp > 0 then bUp = bUp + 1 end end
        if aUp > 0 and bUp == 0 then return "A", t, aUp
        elseif bUp > 0 and aUp == 0 then return "B", t, bUp
        else return "draw", t, aUp end
    end

    ---@param hullA HullDefinition
    ---@param specA { wep: string, count?: integer }[]
    ---@param countA integer
    ---@param modsA table<string, number>|nil
    ---@param hullB HullDefinition
    ---@param specB { wep: string, count?: integer }[]
    ---@param countB integer
    ---@param modsB table<string, number>|nil
    ---@param nTrials integer
    ---@return number, number
    local function fleetWinRate(hullA, specA, countA, modsA, hullB, specB, countB, modsB, nTrials)
        local winsA, sumT = 0, 0
        for i = 1, nTrials do
            math.randomseed(50000 + i * 7919)
            local d = ENGAGE_RANGES[((i - 1) % #ENGAGE_RANGES) + 1]
            local w, t = simFleetBattle(hullA, specA, countA, modsA, hullB, specB, countB, modsB, d)
            if w == "A" then winsA = winsA + 1 elseif w == "draw" then winsA = winsA + 0.5 end
            sumT = sumT + t
        end
        return winsA / nTrials, sumT / nTrials
    end

    print("\n=== CAPITAL KEYSTONE (K) RPS MATRIX (Leviathan: 2×Sunspear + 2×Rail + 4×Flak PD) ===")
    local levHull = getHullByClass("C")
    local levFit = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } }
    -- Load combat keystone definitions dynamically from res/data/modules.toml via Fittings
    ---@type table<integer, FittingDefinition>
    local fittingsById = {}
    for _, f in ipairs(Fittings:getAll()) do
        fittingsById[f.id] = f
    end
    local COMBAT_KEYSTONE_SPECS = {
        { id = 142, label = "AegisCitadel" },
        { id = 152, label = "SiegeBastion" },
        { id = 153, label = "BroadsideOvr" },
    }
    ---@type { name: string, mods: table<string, number> }[]
    local keystones = {}
    for _, spec in ipairs(COMBAT_KEYSTONE_SPECS) do
        local fit = assert(fittingsById[spec.id], "missing keystone module id in modules.toml: " .. tostring(spec.id))
        ---@type table<string, number>
        local mods = {}
        for k, v in pairs((fit.effects and fit.effects.add) or {}) do mods[k] = v end
        for k, v in pairs((fit.effects and fit.effects.scale) or {}) do mods[k] = v end
        keystones[#keystones + 1] = { name = spec.label, mods = mods }
    end
    for _, kA in ipairs(keystones) do
        ---@type string[]
        local parts = {}
        local sum, cnt = 0, 0
        for _, kB in ipairs(keystones) do
            if kA ~= kB then
                local wr, ttk = fleetWinRate(levHull, levFit, 1, kA.mods, levHull, levFit, 1, kB.mods, trials)
                sum = sum + wr; cnt = cnt + 1
                parts[#parts + 1] = string.format("vs %-12s %3.0f%% (%.0fs)", kB.name, wr * 100, ttk)
            end
        end
        print(string.format("  %-13s avg %5.1f%%  (%s)", kA.name, sum / cnt * 100, table.concat(parts, ", ")))
    end

    print("\n=== MIXED RPS LOADOUT DUELS (L Hydra: 2×Fore + 2×Mid) ===")
    local hydraHull = getHullByClass("L")
    local mixedFits = {
        { name = "Beam+Rail",   spec = { { wep = "Beam", count = 2 },   { wep = "Rail", count = 2 } } },
        { name = "Plasma+Rail", spec = { { wep = "Plasma", count = 2 }, { wep = "Rail", count = 2 } } },
        { name = "Beam+Torp",   spec = { { wep = "Beam", count = 2 },   { wep = "Torp", count = 2 } } },
        { name = "Torp+Flak",   spec = { { wep = "Torp", count = 2 },   { wep = "Plasma", count = 2 }, { wep = "Flak", count = 2 } } },
    }
    for _, fA in ipairs(mixedFits) do
        ---@type string[]
        local parts = {}
        local sum, cnt = 0, 0
        for _, fB in ipairs(mixedFits) do
            if fA ~= fB then
                local wr = fleetWinRate(hydraHull, fA.spec, 1, nil, hydraHull, fB.spec, 1, nil, trials)
                sum = sum + wr; cnt = cnt + 1
                parts[#parts + 1] = string.format("vs %-11s %3.0f%%", fB.name, wr * 100)
            end
        end
        print(string.format("  %-12s avg %5.1f%%  (%s)", fA.name, sum / cnt * 100, table.concat(parts, ", ")))
    end

    print("\n=== FLEET-RATIO BENCHMARKS (How many smaller ships to kill 1 larger hull?) ===")
    local harpyHull = getHullByClass("S")
    local manticoreHull = getHullByClass("M")
    local ratios = {
        {
            label = "S Harpies (2×Bolt + 2×Flak) vs 1× L Hydra (2×Rail + 2×Beam + 2×Flak PD)",
            hA = harpyHull, specA = { { wep = "Bolt", count = 2 }, { wep = "Flak", count = 2 } },
            hB = hydraHull, specB = { { wep = "Rail", count = 2 }, { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            ns = { 6, 8, 10, 12, 14 },
        },
        {
            label = "M Manticores (2×Plasma + 2×Beam) vs 1× L Hydra (2×Rail + 2×Beam + 2×Flak PD)",
            hA = manticoreHull, specA = { { wep = "Plasma", count = 2 }, { wep = "Beam", count = 2 } },
            hB = hydraHull,     specB = { { wep = "Rail", count = 2 },   { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            ns = { 1, 2, 3, 4, 5 },
        },
        {
            label = "S Harpies (2×Bolt + 2×Flak) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = harpyHull, specA = { { wep = "Bolt", count = 2 },   { wep = "Flak", count = 2 } },
            hB = levHull,   specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 16, 20, 22, 24, 28 },
        },
        {
            label = "M Manticores (2×Plasma + 2×Beam) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = manticoreHull, specA = { { wep = "Plasma", count = 2 }, { wep = "Beam", count = 2 } },
            hB = levHull,       specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 4, 6, 8, 10, 12 },
        },
        {
            label = "L Hydras (2×Rail + 2×Beam + 2×Flak PD) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = hydraHull, specA = { { wep = "Rail", count = 2 },   { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            hB = levHull,   specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 1, 2, 3, 4, 5 },
        },
    }
    for _, r in ipairs(ratios) do
        ---@type string[]
        local cells = {}
        for _, n in ipairs(r.ns) do
            local wr, ttk = fleetWinRate(r.hA, r.specA, n, nil, r.hB, r.specB, 1, nil, 12)
            cells[#cells + 1] = string.format("%dx: %3.0f%% (%.0fs)", n, wr * 100, ttk)
        end
        print("  " .. r.label)
        print("    " .. table.concat(cells, "  |  "))
    end

    local balancedRate = totalMatrixRows > 0 and (totalBalancedRows / totalMatrixRows * 100) or 0
    print(string.format("\n=== SUMMARY ===\n  Balanced weapon matchup rate: %.1f%% (%d/%d balanced)",
        balancedRate, totalBalancedRows, totalMatrixRows))
end
