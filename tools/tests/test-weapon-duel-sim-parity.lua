--[[----------------------------------------------------------------------------
  test-weapon-duel-sim-parity: headless parity and feature tests verifying:
    1. tools/weapon-duel-sim.lua produces identical hit probabilities to live
       TurretHitModel.hitChance across S/M/L/C hulls (unguided, guided, and
       anti-swarm point defense).
    2. Loadout modifiers (weaponRange, weaponTracking), fire-control modifiers
       (fireControlRange, fireControlTrack), and Mirage Shroud (chaffStrength)
       match live TurretHitModel.hitChance exactly.
    3. Duel configuration flags (--abilities, --brace, --travel-time,
       --range-mult, --track-mult, --fc-range, --fc-track, --chaff) parse and
       execute cleanly in simulateDuel.

  Usage:
      luajit tools/tests/test-weapon-duel-sim-parity.lua
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-weapon%-duel%-sim%-parity%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path

local DuelSim = require("weapon-duel-sim")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")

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
    return math.abs(a - b) <= (eps or 1e-12)
end

-- ============================================================================
print("Test 1: Baseline hit-chance parity against live TurretHitModel.hitChance")
-- ============================================================================
do
    local matchups = {
        { attClass = "S", attWep = "flak",   tgtClass = "S", tgtWep = "bolt",   dist = 2.0, vOrbit = 0.90 },
        { attClass = "M", attWep = "plasma", tgtClass = "M", tgtWep = "beam",   dist = 4.2, vOrbit = 0.65 },
        { attClass = "L", attWep = "rail",   tgtClass = "S", tgtWep = "plasma", dist = 8.5, vOrbit = 0.85 },
        { attClass = "L", attWep = "torp",   tgtClass = "L", tgtWep = "flak",   dist = 5.0, vOrbit = 0.42 },
        { attClass = "C", attWep = "sunspr", tgtClass = "C", tgtWep = "rail",   dist = 9.0, vOrbit = 0.28 },
    }
    for _, m in ipairs(matchups) do
        local hA = DuelSim.getHullByClass(m.attClass)
        local hB = DuelSim.getHullByClass(m.tgtClass)
        local wA = DuelSim.WEAPON_BY_SHORT[m.attWep]
        local wB = DuelSim.WEAPON_BY_SHORT[m.tgtWep]
        local att = DuelSim.makeDuelShip(hA, wA, 2)
        local tgt = DuelSim.makeDuelShip(hB, wB, 2)

        local simCh, simScale, simTag, simBand = DuelSim.evaluateHitChance(att, tgt, m.dist, m.vOrbit)
        local liveCh, liveScale, liveTag, liveBand = TurretHitModel.hitChance(
            att.entity, tgt.entity, wA.maxRangeGU, wA.profile.tracking, wA.profile
        )

        local label = string.format("%s %s vs %s %s @ %.1f GU", m.attClass, m.attWep, m.tgtClass, m.tgtWep, m.dist)
        check(approx(simCh, liveCh, 1e-12), label .. " hitChance matches TurretHitModel")
        check(approx(simScale, liveScale, 1e-12), label .. " bonusScale matches TurretHitModel")
        check(simTag == liveTag and simBand == liveBand, label .. " lockTag/rangeBand match TurretHitModel")

        DuelSim.destroyDuelShip(att)
        DuelSim.destroyDuelShip(tgt)
    end
end

-- ============================================================================
print("Test 2: Loadout, fire-control, and Mirage Shroud (chaffStrength) parity")
-- ============================================================================
do
    local hL = DuelSim.getHullByClass("L")
    local hM = DuelSim.getHullByClass("M")
    local wRail = DuelSim.WEAPON_BY_SHORT.rail
    local wPlasma = DuelSim.WEAPON_BY_SHORT.plasma

    local baseAtt = DuelSim.makeDuelShip(hL, wRail, 2)
    local baseTgt = DuelSim.makeDuelShip(hM, wPlasma, 2)
    local baseCh = DuelSim.evaluateHitChance(baseAtt, baseTgt, 12.5, 0.70)

    -- Loadout weaponRange + weaponTracking boost
    local modAtt = DuelSim.makeDuelShip(hL, wRail, 2, { rangeMult = 1.35, trackMult = 1.25 })
    local modTgt = DuelSim.makeDuelShip(hM, wPlasma, 2)
    local simModCh = DuelSim.evaluateHitChance(modAtt, modTgt, 12.5, 0.70)
    local liveModCh = TurretHitModel.hitChance(
        modAtt.entity, modTgt.entity, wRail.maxRangeGU, wRail.profile.tracking, wRail.profile
    )
    check(approx(simModCh, liveModCh, 1e-12), "loadout weaponRange/weaponTracking matches TurretHitModel")
    check(simModCh > baseCh, string.format("loadout range+tracking boost increases hitChance (%.4f > %.4f)", simModCh, baseCh))

    -- Fire-control fireControlRange + fireControlTrack boost
    local fcAtt = DuelSim.makeDuelShip(hL, wRail, 2, { fireControlRange = 1.25, fireControlTrack = 1.30 })
    local simFcCh = DuelSim.evaluateHitChance(fcAtt, modTgt, 12.5, 0.70)
    local liveFcCh = TurretHitModel.hitChance(
        fcAtt.entity, modTgt.entity, wRail.maxRangeGU, wRail.profile.tracking, wRail.profile
    )
    check(approx(simFcCh, liveFcCh, 1e-12), "fireControlRange/fireControlTrack matches TurretHitModel")
    check(simFcCh > baseCh, string.format("fire-control boost increases hitChance (%.4f > %.4f)", simFcCh, baseCh))

    -- Mirage Shroud chaffStrength on defender
    local chaffTgt = DuelSim.makeDuelShip(hM, wPlasma, 2, { chaffStrength = 0.45 })
    local simChaffCh = DuelSim.evaluateHitChance(baseAtt, chaffTgt, 12.5, 0.70)
    local liveChaffCh = TurretHitModel.hitChance(
        baseAtt.entity, chaffTgt.entity, wRail.maxRangeGU, wRail.profile.tracking, wRail.profile
    )
    check(approx(simChaffCh, liveChaffCh, 1e-12), "chaffStrength matches TurretHitModel")
    check(approx(simChaffCh, baseCh * 0.55, 1e-6),
        string.format("Mirage Shroud chaffStrength=0.45 scales hitChance by 0.55x (%.4f vs %.4f)", simChaffCh, baseCh * 0.55))

    -- Combined loadout + fire-control + chaff
    local combAtt = DuelSim.makeDuelShip(hL, wRail, 2, {
        rangeMult = 1.20,
        trackMult = 1.15,
        fireControlRange = 1.10,
        fireControlTrack = 1.20,
    })
    local combTgt = DuelSim.makeDuelShip(hM, wPlasma, 2, { chaffStrength = 0.35 })
    local simCombCh = DuelSim.evaluateHitChance(combAtt, combTgt, 13.0, 0.65)
    local liveCombCh = TurretHitModel.hitChance(
        combAtt.entity, combTgt.entity, wRail.maxRangeGU, wRail.profile.tracking, wRail.profile
    )
    check(approx(simCombCh, liveCombCh, 1e-12), "combined loadout + fire-control + chaff matches TurretHitModel")

    DuelSim.destroyDuelShip(baseAtt)
    DuelSim.destroyDuelShip(baseTgt)
    DuelSim.destroyDuelShip(modAtt)
    DuelSim.destroyDuelShip(modTgt)
    DuelSim.destroyDuelShip(fcAtt)
    DuelSim.destroyDuelShip(chaffTgt)
    DuelSim.destroyDuelShip(combAtt)
    DuelSim.destroyDuelShip(combTgt)
end

-- ============================================================================
print("Test 3: CLI flag parsing and abilities / brace / travel-time execution")
-- ============================================================================
do
    local parsed = DuelSim.parseArgs({
        "--hull", "l",
        "--trials", "12",
        "--range-mult", "1.25",
        "--track-mult", "1.15",
        "--fc-range", "1.10",
        "--fc-track", "1.20",
        "--chaff", "0.35",
        "--abilities",
        "--brace",
        "--travel-time",
    })
    check(parsed.onlyHull == "L" and parsed.trials == 12, "parses --hull and --trials")
    check(approx(parsed.opts.rangeMult or 0, 1.25, 1e-9), "parses --range-mult")
    check(approx(parsed.opts.trackMult or 0, 1.15, 1e-9), "parses --track-mult")
    check(approx(parsed.opts.fireControlRange or 0, 1.10, 1e-9), "parses --fc-range")
    check(approx(parsed.opts.fireControlTrack or 0, 1.20, 1e-9), "parses --fc-track")
    check(approx(parsed.opts.chaffStrength or 0, 0.35, 1e-9), "parses --chaff")
    check(parsed.opts.abilities == true and parsed.opts.brace == true and parsed.opts.travelTime == true,
        "parses --abilities, --brace, and --travel-time")

    local hL = DuelSim.getHullByClass("L")
    local wRail = DuelSim.WEAPON_BY_SHORT.rail
    local wBeam = DuelSim.WEAPON_BY_SHORT.beam
    math.randomseed(42)
    local winner, ttk = DuelSim.simulateDuel(hL, wRail, hL, wBeam, false, 6.0, {
        abilities = true,
        brace = true,
        travelTime = true,
    })
    check(winner == "A" or winner == "B" or winner == "draw",
        "simulateDuel completes cleanly with abilities, brace, and travel-time enabled")
    check(ttk > 0 and ttk <= 180.05,
        string.format("simulateDuel returns valid TTK (%.2fs)", ttk))
end

print(string.format("\ntest-weapon-duel-sim-parity: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
