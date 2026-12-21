--[[----------------------------------------------------------------------------
  test-weapon-balance-and-mapping: headless regression tests verifying:
    1. Complete WeaponRegistry -> WeaponClassData mapping parity, including
       explicit LaserViolet -> "laser" and all four Class C doctrines + Mk II.
    2. Zero legacy XL weapon identifiers in Enums.Weapon.Type or WeaponDefs.
    3. modules.toml combat keystones (142, 152, 153) and Class C weapon/Mk II
       prize fittings parity.
    4. GunshipRecipe polity-doctrine Class C weapon mapping and Leviathan build.
    5. LoadoutRangePolicy.engagementBands two-band contract and Attack.lua
       runtime execution with mixed and Class C brawler loadouts.
    6. weapon-duel-sim.lua --trials 24 balance thresholds (>= 85% balanced
       weapon matchup rate, all 4 Class C weapons balanced, all 3 keystones
       balanced, all 4 Class L mixed loadouts balanced, cross-class RPS intact).

  Usage:
      luajit tools/test-weapon-balance-and-mapping.lua
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-weapon%-balance%-and%-mapping%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })
rawset(Enums, "Target", {
    SizeClass = { Small = "small", Medium = "medium", Large = "large", Capital = "capital" },
})

require("Shared.Definitions.WeaponDefs")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local Definitions = require("Shared.Definitions")
local Fittings = Definitions.Fittings
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local GunshipRecipe = require("Modules.NPC.Managers.GunshipRecipe")

local passed = 0
local failed = 0

---@param cond boolean|nil
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- =============================================================================
-- 1. WeaponClassData mapping parity + LaserViolet + zero legacy XL identifiers
-- =============================================================================
do
    local WT = Enums.Weapon.Type
    local weaponCount = 0
    for enumName, id in pairs(WT) do
        if type(id) == "number" then
            local def = WeaponRegistry:get(id --[[@as integer]])
            if def then
                weaponCount = weaponCount + 1
                local profile = WeaponClassData.forWeaponId(def.id)
                check(profile ~= nil,
                    string.format("WeaponClassData.forWeaponId(%d / %s) is non-nil", def.id, tostring(enumName)))
                if profile then
                    check(profile.key ~= nil and profile.key ~= "",
                        string.format("WeaponClassData profile for %s has non-empty key", tostring(enumName)))
                end
            end
        end
    end
    check(weaponCount >= 30, string.format("WeaponRegistry has >= 30 weapons (got %d)", weaponCount))

    local violetProfile = WeaponClassData.forWeaponId(WT.LaserViolet)
    check(violetProfile ~= nil and violetProfile.key == "laser",
        string.format("LaserViolet maps explicitly to 'laser' profile (got %s)",
            tostring(violetProfile and violetProfile.key)))

    local expectedClassC = {
        { id = WT.CapitalBeam,       mk2 = WT.CapitalBeamMk2,       key = "capital_beam",    name = "Sunspear Array" },
        { id = WT.CapitalRailgun,    mk2 = WT.CapitalRailgunMk2,    key = "capital_railgun", name = "Goliath Siege Driver" },
        { id = WT.CapitalPlasma,     mk2 = WT.CapitalPlasmaMk2,     key = "capital_plasma",  name = "Helios Broadside Battery" },
        { id = WT.CapitalTorpedo,    mk2 = WT.CapitalTorpedoMk2,    key = "capital_torpedo", name = "Maelstrom Torpedo Bank" },
    }
    for _, spec in ipairs(expectedClassC) do
        local def = WeaponRegistry:get(spec.id)
        local mk2 = WeaponRegistry:get(spec.mk2)
        check(def ~= nil and def.mountSizeClass == "c",
            string.format("Class C base weapon %s registered with mountSizeClass='c'", spec.name))
        check(def ~= nil and def.name == spec.name,
            string.format("Class C base weapon display name is '%s' (got '%s')", spec.name, tostring(def and def.name)))
        check(mk2 ~= nil and mk2.mountSizeClass == "c",
            string.format("Class C Mk II weapon for %s registered with mountSizeClass='c'", spec.name))
        local prof = WeaponClassData.forWeaponId(spec.id)
        local prof2 = WeaponClassData.forWeaponId(spec.mk2)
        check(prof ~= nil and prof.key == spec.key,
            string.format("%s maps to weapon class '%s' (got '%s')", spec.name, spec.key, tostring(prof and prof.key)))
        check(prof2 ~= nil and prof2.key == spec.key,
            string.format("%s Mk II maps to weapon class '%s' (got '%s')", spec.name, spec.key, tostring(prof2 and prof2.key)))
    end

    local legacyIds = { "XLBeam", "XLRailgun", "XLPlasma", "XLTorpedo", "XLBeamMk2", "XLRailgunMk2" }
    for _, legacy in ipairs(legacyIds) do
        check(WT[legacy] == nil, "no legacy enum identifier Enums.Weapon.Type." .. legacy)
        check(Enums.Weapon.ProceduralKey[legacy] == nil, "no legacy ProceduralKey." .. legacy)
    end
end

-- =============================================================================
-- 2. modules.toml combat keystones & Class C weapon/Mk II prize fittings parity
-- =============================================================================
do
    ---@type table<integer, FittingDefinition>
    local byId = {}
    for _, fit in ipairs(Fittings:getAll()) do
        byId[fit.id] = fit
    end

    local aegis = byId[142]
    local siege = byId[152]
    local broadside = byId[153]
    check(aegis ~= nil, "keystone id 142 (Aegis Citadel Core) exists in modules.toml")
    check(siege ~= nil, "keystone id 152 (Siege Bastion Matrix) exists in modules.toml")
    check(broadside ~= nil, "keystone id 153 (Broadside Overdrive Core) exists in modules.toml")
    if broadside and broadside.effects then
        local add = broadside.effects.add or {}
        local scale = broadside.effects.scale or {}
        check(add.armor == -6, string.format("Broadside Overdrive Core armor penalty is -6 (got %s)", tostring(add.armor)))
        check(scale.weaponTracking == 1.15, "Broadside Overdrive Core weaponTracking == 1.15")
        check(scale.weaponDamage == 0.92, "Broadside Overdrive Core weaponDamage == 0.92")
        check(scale.weaponRange == 0.72, "Broadside Overdrive Core weaponRange == 0.72")
        check(scale.maxShield == 0.56, "Broadside Overdrive Core maxShield == 0.56")
        check(scale.thrust == 1.12, "Broadside Overdrive Core thrust == 1.12")
    end

    local classCFittingIds = { 157, 158, 159 }
    local classCMk2PrizeIds = { 160, 161, 162 }
    for _, id in ipairs(classCFittingIds) do
        local f = byId[id]
        check(f ~= nil and f.slot == "weapon", string.format("Class C weapon module id %d exists in modules.toml", id))
    end
    for _, id in ipairs(classCMk2PrizeIds) do
        local f = byId[id]
        check(f ~= nil and f.slot == "weapon" and f.prize == true,
            string.format("Class C Mk II prize module id %d exists with prize=true", id))
    end
end

-- =============================================================================
-- 3. GunshipRecipe polity-doctrine Class C weapon mapping & Leviathan recipe
-- =============================================================================
do
    local Hulls = require("Shared.Registries.Hulls")
    ---@type HullDefinition|nil
    local leviathanHull = nil
    for _, h in ipairs(Hulls:getAll()) do
        if h.class == "C" then
            leviathanHull = h
            break
        end
    end
    check(leviathanHull ~= nil, "Class C hull (Leviathan) exists in Hulls registry")

    local doctrineCases = {
        { doctrine = "vanguard_crown",    expected = "CapitalPlasma",  procKey = Enums.Weapon.ProceduralKey.CapitalPlasma },
        { doctrine = "cinder_reavers",    expected = "CapitalPlasma",  procKey = Enums.Weapon.ProceduralKey.CapitalPlasma },
        { doctrine = "iron_compact",      expected = "CapitalRailgun", procKey = Enums.Weapon.ProceduralKey.CapitalRailgun },
        { doctrine = "fortress_republic", expected = "CapitalTorpedo", procKey = Enums.Weapon.ProceduralKey.CapitalTorpedo },
        { doctrine = "starward_synod",    expected = "CapitalBeam",    procKey = Enums.Weapon.ProceduralKey.CapitalBeam },
        { doctrine = nil,                 expected = "CapitalBeam",    procKey = Enums.Weapon.ProceduralKey.CapitalBeam },
    }
    for _, tc in ipairs(doctrineCases) do
        local got = GunshipRecipe.capitalWeaponForDoctrine(tc.doctrine)
        check(got == tc.expected,
            string.format("GunshipRecipe.capitalWeaponForDoctrine(%s) == %s (got %s)",
                tostring(tc.doctrine), tc.expected, tostring(got)))

        local recipe = GunshipRecipe.build(12345, "police", {
            maxHealth = leviathanHull and leviathanHull.stats.maxHealth or 1000,
            doctrine = tc.doctrine,
        }, leviathanHull)
        check(recipe ~= nil and type(recipe.proceduralWeapons) == "table",
            string.format("GunshipRecipe.build(C, %s) produced proceduralWeapons list", tostring(tc.doctrine)))
        local foundProcKey = false
        for _, entry in ipairs(recipe.proceduralWeapons or {}) do
            if entry.key == tc.procKey then
                foundProcKey = true
                break
            end
        end
        check(foundProcKey,
            string.format("GunshipRecipe.build(C, %s) added generator %s", tostring(tc.doctrine), tostring(tc.procKey)))
        local foundRule = false
        for _, rule in ipairs((recipe.loadoutPolicy and recipe.loadoutPolicy.rules) or {}) do
            if rule.when and rule.when.mountSizeClass == Enums.Weapon.MountSizeClass.C
                and rule.entry and rule.entry.generatedKey == tc.procKey
            then
                foundRule = true
                break
            end
        end
        check(foundRule,
            string.format("GunshipRecipe.build(C, %s) mapped C-mount rule to %s", tostring(tc.doctrine), tostring(tc.procKey)))
    end
end

-- =============================================================================
-- 4. LoadoutRangePolicy.engagementBands & Attack.lua two-band runtime check
-- =============================================================================
do
    local WT = Enums.Weapon.Type
    local wBeam = assert(WeaponRegistry:get(WT.LaserBlue))
    local wPlasma = assert(WeaponRegistry:get(WT.Plasma))
    local wRail = assert(WeaponRegistry:get(WT.Railgun))
    local wHelios = assert(WeaponRegistry:get(WT.CapitalPlasma))
    local wGoliath = assert(WeaponRegistry:get(WT.CapitalRailgun))

    local prOpen, prInner, _, prBrawler, prStandoff = LoadoutRangePolicy.engagementBands(
        { wPlasma, wPlasma, wRail, wRail }, 1.0)
    check(prOpen ~= nil and prOpen > 6.5,
        string.format("Plasma+Rail openingRangeGU > 6.5 (got %.2f)", prOpen or 0))
    check(prInner ~= nil and prInner < 3.0,
        string.format("Plasma+Rail innerRangeGU < 3.0 (got %.2f)", prInner or 0))
    check(prBrawler == true and prStandoff == false,
        "Plasma+Rail classifies as brawler=true, standoff=false")

    local brOpen, brInner, _, brBrawler, brStandoff = LoadoutRangePolicy.engagementBands(
        { wBeam, wBeam, wRail, wRail }, 1.0)
    check(brOpen ~= nil and brOpen > 6.5,
        string.format("Beam+Rail openingRangeGU > 6.5 (got %.2f)", brOpen or 0))
    check(brInner == brOpen,
        "Beam+Rail standoff loadout keeps innerRangeGU == openingRangeGU")
    check(brBrawler == false and brStandoff == true,
        "Beam+Rail classifies as brawler=false, standoff=true")

    local _, _, _, hBrawler, hStandoff = LoadoutRangePolicy.engagementBands({ wHelios, wHelios }, 1.0)
    check(hBrawler == true and hStandoff == false, "CapitalPlasma (Helios) classifies as brawler=true, standoff=false")

    local _, _, _, gBrawler, gStandoff = LoadoutRangePolicy.engagementBands({ wGoliath, wGoliath }, 1.0)
    check(gBrawler == false and gStandoff == true, "CapitalRailgun (Goliath) classifies as brawler=false, standoff=true")

    -- Exercise Attack.lua onStart/onUpdate with mixed & Class C brawler loadouts
    local COMP = {
        RigidBody = "RigidBody",
        Transform = "Transform",
        Defense = "Defense",
        Loadout = "Loadout",
        ShipFlightControl = "ShipFlightControl",
        Targetable = "Targetable",
    }
    HeadlessEnv.setPreload("Modules.Physics.Components", function()
        return { RigidBody = COMP.RigidBody, Transform = COMP.Transform }
    end)
    HeadlessEnv.setPreload("Modules.Constructs.Components", function()
        return {
            Defense = COMP.Defense,
            Loadout = COMP.Loadout,
            ShipFlightControl = COMP.ShipFlightControl,
            Targetable = COMP.Targetable,
        }
    end)

    local Attack = require("Modules.NPC.Actions.Attack")

    ---@param sizeClass string
    ---@param weapons WeaponDefinition[]
    ---@return Entity
    local function makeMockShip(sizeClass, weapons)
        local flight = {}
        local def = {
            getMaxShield = function() return 10000 end,
            getCurrentShield = function() return 8000 end,
        }
        ---@type { weapon: WeaponDefinition }[]
        local mounts = {}
        for _, w in ipairs(weapons) do
            mounts[#mounts + 1] = { weapon = w }
        end
        ---@type table<string, TableVal>
        local comps = {
            [COMP.Transform] = { position = { x = 0, y = 0, z = 0 } },
            [COMP.Targetable] = {
                sizeClass = sizeClass,
                getSizeClass = function() return sizeClass end,
            },
            [COMP.ShipFlightControl] = flight,
            [COMP.Defense] = def,
            [COMP.Loadout] = {
                stats = { weaponRange = 1.0 },
                fittedWeapons = weapons,
                getStat = function(_, k) return k == "weaponRange" and 1.0 or nil end,
                findAbility = function() return nil end,
            },
        }
        return ({
            isValid = function() return true end,
            get = function(_, key) return comps[key] end,
            findAbility = function() return nil end,
            weaponBattery = { weapon = weapons[1], mounts = mounts },
            getWeaponBattery = function() return { weapon = weapons[1], mounts = mounts } end,
        }) --[[@as Entity]]
    end

    local targetComps = {
        [COMP.Transform] = { position = { x = 9.0, y = 0, z = 0 } },
        [COMP.Targetable] = {
            sizeClass = "capital",
            getSizeClass = function() return "capital" end,
        },
    }
    local target = ({
        isValid = function() return true end,
        get = function(_, key) return targetComps[key] end,
    }) --[[@as Entity]]

    local curDist = 9.0
    local ctx = ({
        rng = {
            getUniform = function() return 0.5 end,
            getUniformRange = function(_, lo, hi) return (lo + hi) * 0.5 end,
        },
        positionOf = function(_, ent)
            if ent == target then return { x = curDist, y = 0, z = 0 } end
            return { x = 0, y = 0, z = 0 }
        end,
        isAlive = function() return true end,
        canSee = function() return true end,
        distance = function() return curDist end,
    }) --[[@as NpcSystem]]

    local mixedEnt = makeMockShip("large", { wPlasma, wPlasma, wRail, wRail })
    ---@type { weapon: WeaponDefinition }[]
    local turretHandles = {
        { weapon = wPlasma },
        { weapon = wPlasma },
        { weapon = wRail },
        { weapon = wRail },
    }
    local goalsSet = 0
    local rec = ({
        entity = mixedEnt,
        battery = { weapon = wPlasma, construction = { loadout = turretHandles } },
        pilot = {
            setGoal = function() goalsSet = goalsSet + 1 end,
            currentAction = function() return nil end,
            popAction = function() end,
        },
    }) --[[@as NpcRecord]]

    ---@type NpcAttack
    local act = Attack(target)
    act:onStart(rec, ctx)
    check(act.openingRadius ~= nil and act.innerRadius ~= nil and act.innerRadius < act.openingRadius,
        "Attack:onStart populates two-band openingRadius > innerRadius for Plasma+Rail")
    check(act.isBrawler == true, "Attack:onStart marks Plasma+Rail as isBrawler=true")
    act:onUpdate(rec, ctx, 0.5)
    curDist = 5.0
    act:onUpdate(rec, ctx, 0.5)
    check(act.engagedOpening == true, "Attack:onUpdate transitions engagedOpening=true once inside opening band")
    check(goalsSet > 0, "Attack:onUpdate drives pilot goals cleanly without runtime errors")
    act:onStop(rec)
end

-- =============================================================================
-- 5. Headless weapon-duel-sim.lua --trials 24 balance regression
-- =============================================================================
do
    local cmd = string.format("luajit %q --trials 24", repoRoot .. "/tools/weapon-duel-sim.lua")
    local fh = assert(io.popen(cmd, "r"), "failed to launch weapon-duel-sim.lua")
    ---@type string
    local out = fh:read("*a") or ""
    fh:close()

    local rateStr = out:match("Balanced weapon matchup rate:%s*([%d%.]+)%%")
    local rate = tonumber(rateStr or "")
    check(rate ~= nil and rate >= 85.0,
        string.format("weapon-duel-sim balanced-weapon-matchup-rate >= 85%% (got %s%%)", tostring(rateStr)))

    -- All 4 Class C weapons balanced in Class C matrix
    ---@type string
    local classCBlock = (out:match("=== CLASS C:.-=== CROSS%-CLASS RPS CHECKS") --[[@as string|nil]]) or ""
    for _, short in ipairs({ "Sunspr", "Goliath", "Helios", "Maelst" }) do
        ---@type string|nil, string|nil
        local pctStr, status = classCBlock:match("\n" .. short .. "%s+.-|%s+([%d%.]+)%%%s+(%a+)")
        local pct = tonumber(pctStr or "")
        check(pct ~= nil and pct > 28.0 and pct < 72.0 and status == "balanced",
            string.format("Class C %s is balanced in 28%%..72%% (got %s%% %s)", short, tostring(pctStr), tostring(status)))
    end

    -- All 3 Class C combat keystones balanced
    ---@type string
    local keystoneBlock = (out:match("=== CAPITAL KEYSTONE.-=== MIXED RPS LOADOUT DUELS") --[[@as string|nil]]) or ""
    for _, ks in ipairs({ "AegisCitadel", "SiegeBastion", "BroadsideOvr" }) do
        ---@type string|nil
        local pctStr = keystoneBlock:match(ks .. "%s+avg%s+([%d%.]+)%%")
        local pct = tonumber(pctStr or "")
        check(pct ~= nil and pct > 28.0 and pct < 72.0,
            string.format("Keystone %s is balanced in 28%%..72%% (got %s%%)", ks, tostring(pctStr)))
    end

    -- All 4 Class L mixed loadouts balanced
    ---@type string
    local mixedBlock = (out:match("=== MIXED RPS LOADOUT DUELS.-=== FLEET%-RATIO BENCHMARKS") --[[@as string|nil]]) or ""
    for _, name in ipairs({ "Beam+Rail", "Plasma+Rail", "Beam+Torp", "Torp+Flak" }) do
        local escaped = name:gsub("%+", "%%+")
        ---@type string|nil
        local pctStr = mixedBlock:match(escaped .. "%s+avg%s+([%d%.]+)%%")
        local pct = tonumber(pctStr or "")
        check(pct ~= nil and pct > 28.0 and pct < 72.0,
            string.format("Mixed Class L %s is balanced in 28%%..72%% (got %s%%)", name, tostring(pctStr)))
    end

    -- Cross-class RPS checks preserved
    ---@type string
    local rpsBlock = (out:match("=== CROSS%-CLASS RPS CHECKS.-=== SAME%-MOUNT%-TIER") --[[@as string|nil]]) or ""
    local sPlasmaVsLRail = tonumber(rpsBlock:match("S Plasma%s+vs L Rail%s+%->%s+(%d+)%%") or "")
    local cSunsprVsSPlasma = tonumber(rpsBlock:match("C Sunspr%s+vs S Plasma%s+%->%s+(%d+)%%") or "")
    local cSunsprVsCRail = tonumber(rpsBlock:match("C Sunspr%s+vs C Rail%s+%->%s+(%d+)%%") or "")
    check(sPlasmaVsLRail ~= nil and sPlasmaVsLRail >= 80,
        string.format("Cross-class RPS S Plasma vs L Rail >= 80%% (got %s%%)", tostring(sPlasmaVsLRail)))
    check(cSunsprVsSPlasma ~= nil and cSunsprVsSPlasma <= 20,
        string.format("Cross-class RPS C Sunspr vs S Plasma <= 20%% (got %s%%)", tostring(cSunsprVsSPlasma)))
    check(cSunsprVsCRail ~= nil and cSunsprVsCRail >= 80,
        string.format("Cross-class RPS C Sunspr vs C Rail >= 80%% (got %s%%)", tostring(cSunsprVsCRail)))
end

print(string.format("test-weapon-balance-and-mapping: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
