--[[----------------------------------------------------------------------------
  test-player-targetable-size-class: headless LuaJIT test suite verifying:
    1. HullSizeClass shared resolver maps S/M/L/C (case-insensitive) and full
       names to Enums.Target.SizeClass values, with safe Medium (or custom)
       fallbacks for nil/unknown inputs.
    2. All 22 flyable hulls in res/data/hulls.toml synchronize Targetable
       sizeClass via PlayerFleet:restore, match LoadoutComponent.hullClass,
       and produce matching PoiIcons.shipKind icons.
    3. Starter Harpy resolves to "small", hull swaps update existing Targetable
       components in-place (via PlayerFleet:restore and Meridian:applyFitToShip),
       and nil active ship falls back to "medium".
    4. Downstream TurretHitModel probabilities match true hull-class profiles
       across Small (Harpy), Medium (Griffin), Large (Hydra), and Capital
       (Leviathan) hulls, including the exact combat audit matchups.
    5. Downstream cargo weight, turning, and warp spool profiles reflect true
       Small vs Capital size classes.

  Usage:
      luajit tools/tests/test-player-targetable-size-class.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-player%-targetable%-size%-class%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setPreload("UI.DrawEx", function() return {} end)
HeadlessEnv.setPreload("Config.Gen.Rulesets.PlanetTables", function() return {} end)
rawset(Enums, "Gen", { PlanetTypes = {} })

local ConstructComponents = require("Modules.Constructs.Components")
local Hulls = require("Shared.Registries.Hulls")
local HullSizeClass = require("Shared.Helpers.HullSizeClass")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local PoiIcons = require("UI.PoiIcons")
local SensorsAndHud = require("States.App.Meridian.SensorsAndHud")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-3)
end

---@type table<string, string>
local EXPECTED_BY_CODE = {
    S = Enums.Target.SizeClass.Small,
    M = Enums.Target.SizeClass.Medium,
    L = Enums.Target.SizeClass.Large,
    C = Enums.Target.SizeClass.Capital,
}

--------------------------------------------------------------------------------
-- 1. HullSizeClass shared resolver
--------------------------------------------------------------------------------
print("Test 1: HullSizeClass shared resolver")
do
    check(HullSizeClass.resolve("S") == Enums.Target.SizeClass.Small, 'resolve("S") -> "small"')
    check(HullSizeClass.resolve("s") == Enums.Target.SizeClass.Small, 'resolve("s") -> "small"')
    check(HullSizeClass.resolve("small") == Enums.Target.SizeClass.Small, 'resolve("small") -> "small"')
    check(HullSizeClass.resolve("Small") == Enums.Target.SizeClass.Small, 'resolve("Small") -> "small"')

    check(HullSizeClass.resolve("M") == Enums.Target.SizeClass.Medium, 'resolve("M") -> "medium"')
    check(HullSizeClass.resolve("m") == Enums.Target.SizeClass.Medium, 'resolve("m") -> "medium"')
    check(HullSizeClass.resolve("medium") == Enums.Target.SizeClass.Medium, 'resolve("medium") -> "medium"')

    check(HullSizeClass.resolve("L") == Enums.Target.SizeClass.Large, 'resolve("L") -> "large"')
    check(HullSizeClass.resolve("l") == Enums.Target.SizeClass.Large, 'resolve("l") -> "large"')
    check(HullSizeClass.resolve("LARGE") == Enums.Target.SizeClass.Large, 'resolve("LARGE") -> "large"')

    check(HullSizeClass.resolve("C") == Enums.Target.SizeClass.Capital, 'resolve("C") -> "capital"')
    check(HullSizeClass.resolve("c") == Enums.Target.SizeClass.Capital, 'resolve("c") -> "capital"')
    check(HullSizeClass.resolve("Capital") == Enums.Target.SizeClass.Capital, 'resolve("Capital") -> "capital"')

    check(HullSizeClass.resolve(nil) == Enums.Target.SizeClass.Medium, 'resolve(nil) defaults to "medium"')
    check(HullSizeClass.resolve("unknown") == Enums.Target.SizeClass.Medium, 'resolve("unknown") defaults to "medium"')
    check(
        HullSizeClass.resolve(nil, Enums.Target.SizeClass.Large) == Enums.Target.SizeClass.Large,
        'resolve(nil, Large) respects custom fallback'
    )
    check(
        HullSizeClass.forHull(nil) == Enums.Target.SizeClass.Medium,
        'forHull(nil) defaults to "medium"'
    )
end

--------------------------------------------------------------------------------
-- 2. All 22 hulls in res/data/hulls.toml: PlayerFleet:restore + PoiIcons
--------------------------------------------------------------------------------
print("Test 2: All 22 hulls sync Targetable sizeClass and PoiIcons.shipKind")
do
    local allHulls = Hulls:getAll()
    check(#allHulls == 22, string.format("hulls.toml defines 22 flyable hulls (got %d)", #allHulls))

    -- Starter Harpy
    PlayerFleet:reset("Harpy")
    local starterHull = PlayerFleet.hullOf(PlayerFleet:active())
    check(starterHull ~= nil and starterHull.displayName == "Harpy", "starter hull is Harpy")
    check(
        HullSizeClass.forHull(starterHull) == Enums.Target.SizeClass.Small,
        'starter Harpy resolves to "small"'
    )

    -- Test every hull via PlayerFleet:restore
    for _, hull in ipairs(allHulls) do
        PlayerFleet:reset(hull.displayName)
        local entity = env.makeMockShip({
            name = hull.displayName,
            sizeClass = Enums.Target.SizeClass.Medium, -- deliberately stale initial value
        })
        PlayerFleet:restore(entity, {}, nil)

        local expected = EXPECTED_BY_CODE[hull.class]
        local targetable = entity:get(ConstructComponents.Targetable)
        local loadout = entity:get(ConstructComponents.Loadout)
        local actualSize = targetable and targetable:getSizeClass() or nil
        local expectedIcon = "ship-" .. expected

        check(
            actualSize == expected,
            string.format("%s (class=%s): Targetable sizeClass == %s (got %s)",
                hull.displayName, tostring(hull.class), tostring(expected), tostring(actualSize))
        )
        check(
            loadout ~= nil and loadout.hullClass == hull.class,
            string.format("%s: Loadout.hullClass == %s", hull.displayName, tostring(hull.class))
        )
        check(
            PoiIcons.shipKind(entity) == expectedIcon,
            string.format("%s: PoiIcons.shipKind == %s", hull.displayName, expectedIcon)
        )
    end

    -- Safe fallback when PlayerFleet:active() is nil
    PlayerFleet.ships = {}
    PlayerFleet.activeId = nil
    local fallbackShip = env.makeMockShip({
        name = "FallbackShip",
        sizeClass = Enums.Target.SizeClass.Capital,
    })
    PlayerFleet:restore(fallbackShip, {}, nil)
    local fbTargetable = fallbackShip:get(ConstructComponents.Targetable)
    check(
        fbTargetable ~= nil and fbTargetable:getSizeClass() == Enums.Target.SizeClass.Medium,
        'PlayerFleet:restore with nil active ship falls back to "medium"'
    )
end

--------------------------------------------------------------------------------
-- 3. Hull swap and Meridian:applyFitToShip synchronization
--------------------------------------------------------------------------------
print("Test 3: Hull swap and Meridian:applyFitToShip sync")
do
    ---@type { applyFitToShip?: fun(self: { playerShip: Entity }) }
    local meridianProto = {}
    local mockDeps = {
        ConstructComponents = ConstructComponents,
        PlayerFleet = PlayerFleet,
        PlayerCargo = PlayerCargo,
        MarketIntel = {
            setRange = function() end,
        },
    }
    SensorsAndHud(meridianProto --[[@as Meridian]], mockDeps --[[@as MeridianDeps]])

    local shipEntity = env.makeMockShip({
        name = "PlayerSwappedShip",
        sizeClass = Enums.Target.SizeClass.Medium,
    })
    PlayerFleet:reset("Harpy")
    PlayerFleet:restore(shipEntity, {}, nil)

    local mockGame = {
        playerShip = shipEntity,
        applyFitToShip = meridianProto.applyFitToShip,
    }

    local sequence = {
        { name = "Harpy",     expected = Enums.Target.SizeClass.Small },
        { name = "Griffin",   expected = Enums.Target.SizeClass.Medium },
        { name = "Hydra",     expected = Enums.Target.SizeClass.Large },
        { name = "Leviathan", expected = Enums.Target.SizeClass.Capital },
        { name = "Imp",       expected = Enums.Target.SizeClass.Small },
    }
    for _, step in ipairs(sequence) do
        local hull = assert(Hulls:getByName(step.name), "hull exists: " .. step.name)
        local commissioned = assert(PlayerFleet:commission(hull, nil))
        PlayerFleet.activeId = commissioned.id
        -- Simulate stale Targetable before applyFitToShip
        local targetable = assert(shipEntity:get(ConstructComponents.Targetable))
        targetable:setSizeClass(Enums.Target.SizeClass.Medium)

        mockGame:applyFitToShip()
        check(
            targetable:getSizeClass() == step.expected,
            string.format("applyFitToShip syncs %s -> %s", step.name, step.expected)
        )
    end
end

--------------------------------------------------------------------------------
-- 4. TurretHitModel probabilities across Small, Medium, Large, Capital hulls
--------------------------------------------------------------------------------
print("Test 4: TurretHitModel probabilities for Small, Medium, Large, Capital player hulls")
do
    local railProfile = assert(WeaponClassData.class("railgun"), "railgun weapon profile")
    local beamProfile = assert(WeaponClassData.class("capital_beam"), "capital_beam weapon profile")

    local PhysicsComponents = env.PhysicsComponents

    ---@param name string
    ---@param sizeClass string
    ---@param pos Vec3f
    ---@param vel Vec3f
    ---@return Entity
    local function makeKinematicShip(name, sizeClass, pos, vel)
        local ship = env.makeMockShip({
            name = name,
            pos = pos,
            sizeClass = sizeClass,
        })
        local rbCmp = assert(ship:get(PhysicsComponents.RigidBody))
        rbCmp:getRigidBody():setVelocity(vel)
        return ship
    end

    ---@param hullName string
    ---@param pos Vec3f
    ---@param vel Vec3f
    ---@return Entity
    local function makePlayerHullShip(hullName, pos, vel)
        PlayerFleet:reset(hullName)
        local ship = makeKinematicShip(hullName, Enums.Target.SizeClass.Medium, pos, vel)
        PlayerFleet:restore(ship, {}, nil)
        return ship
    end

    -- Matchup A: Player Leviathan vs NPC Harpy (L Rail, omega = 0.03241 rad/s inside optimal)
    do
        local dist = 5.0
        local vOrbit = 0.03241 * dist
        local npcHarpy = makeKinematicShip(
            "NpcHarpy", Enums.Target.SizeClass.Small, Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0))
        local buggyLeviathan = makeKinematicShip(
            "BuggyMediumLeviathan", Enums.Target.SizeClass.Medium, Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local realLeviathan = makePlayerHullShip("Leviathan", Vec3f(0, 0, 0), Vec3f(0, 0, 0))

        local buggyChance = TurretHitModel.hitChance(buggyLeviathan, npcHarpy, 16.0, railProfile.tracking, railProfile)
        local realChance = TurretHitModel.hitChance(realLeviathan, npcHarpy, 16.0, railProfile.tracking, railProfile)
        check(
            approx(buggyChance, 0.583, 0.002),
            string.format("baseline Medium-bug Leviathan vs Harpy L Rail == ~58.3%% (got %.1f%%)", buggyChance * 100)
        )
        check(
            approx(realChance, 0.140, 0.002),
            string.format("synced Capital Leviathan vs Harpy L Rail == ~14.0%% (got %.1f%%)", realChance * 100)
        )
    end

    -- Matchup B: NPC Large ship L Rail vs Player Leviathan (omega = 0.048595 rad/s inside optimal)
    do
        local dist = 5.0
        local vOrbit = 0.048595 * dist
        local npcHeavy = makeKinematicShip(
            "NpcLargeRail", Enums.Target.SizeClass.Large, Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local buggyLeviathan = makeKinematicShip(
            "BuggyMediumLeviathan", Enums.Target.SizeClass.Medium, Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0))
        local realLeviathan = makePlayerHullShip("Leviathan", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0))

        local buggyChance = TurretHitModel.hitChance(npcHeavy, buggyLeviathan, 16.0, railProfile.tracking, railProfile)
        local realChance = TurretHitModel.hitChance(npcHeavy, realLeviathan, 16.0, railProfile.tracking, railProfile)
        check(
            approx(buggyChance, 0.320, 0.002),
            string.format("baseline Medium-bug NPC L Rail vs Leviathan == ~32.0%% (got %.1f%%)", buggyChance * 100)
        )
        check(
            approx(realChance, 0.782, 0.002),
            string.format("synced Capital NPC L Rail vs Leviathan == ~78.2%% (got %.1f%%)", realChance * 100)
        )
    end

    -- Matchup C: NPC Large ship L Beam vs Player Harpy (omega = 0.02971 rad/s inside optimal)
    do
        local dist = 5.0
        local vOrbit = 0.02971 * dist
        local npcBeam = makeKinematicShip(
            "NpcLargeBeam", Enums.Target.SizeClass.Large, Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local buggyHarpy = makeKinematicShip(
            "BuggyMediumHarpy", Enums.Target.SizeClass.Medium, Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0))
        local realHarpy = makePlayerHullShip("Harpy", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0))

        local buggyChance = TurretHitModel.hitChance(npcBeam, buggyHarpy, 13.0, beamProfile.tracking, beamProfile)
        local realChance = TurretHitModel.hitChance(npcBeam, realHarpy, 13.0, beamProfile.tracking, beamProfile)
        check(
            approx(buggyChance, 0.336, 0.002),
            string.format("baseline Medium-bug NPC L Beam vs Harpy == ~33.6%% (got %.1f%%)", buggyChance * 100)
        )
        check(
            approx(realChance, 0.122, 0.002),
            string.format("synced Small NPC L Beam vs Harpy == ~12.2%% (got %.1f%%)", realChance * 100)
        )
    end

    -- Monotonic ordering across all 4 player hull classes under identical incoming fire
    do
        local dist = 5.0
        local vOrbit = 0.04 * dist
        local npcShooter = makeKinematicShip(
            "NpcCruiser", Enums.Target.SizeClass.Medium, Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local pSmall = TurretHitModel.hitChance(
            npcShooter, makePlayerHullShip("Harpy", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0)),
            16.0, railProfile.tracking, railProfile)
        local pMedium = TurretHitModel.hitChance(
            npcShooter, makePlayerHullShip("Griffin", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0)),
            16.0, railProfile.tracking, railProfile)
        local pLarge = TurretHitModel.hitChance(
            npcShooter, makePlayerHullShip("Hydra", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0)),
            16.0, railProfile.tracking, railProfile)
        local pCapital = TurretHitModel.hitChance(
            npcShooter, makePlayerHullShip("Leviathan", Vec3f(dist, 0, 0), Vec3f(0, vOrbit, 0)),
            16.0, railProfile.tracking, railProfile)

        check(
            pSmall < pMedium and pMedium < pLarge and pLarge < pCapital,
            string.format(
                "incoming hit chance scales monotonically S(%.1f%%) < M(%.1f%%) < L(%.1f%%) < C(%.1f%%)",
                pSmall * 100, pMedium * 100, pLarge * 100, pCapital * 100
            )
        )
    end
end

--------------------------------------------------------------------------------
-- 5. Smoke-check downstream cargo weight penalty on Small vs Capital hulls
--------------------------------------------------------------------------------
print("Test 5: Downstream cargo weight penalty uses true hull size class")
do
    PlayerCargo:reset()
    PlayerCargo:setCapacity(50000)
    -- Find a real mass-bearing commodity so cargo weight penalty differs by hull class
    ---@type ItemDefinition|nil
    local cargoItem = nil
    local Items = require("Shared.Registries.Items")
    for id = 1, Items:getItemCount() do
        ---@type ItemDefinition|nil
        local item = Items:getDefinition(id) --[[@as ItemDefinition|nil]]
        if item and (item.mass or 0) > 0 and (item.volume or 0) > 0 then
            cargoItem = item
            break
        end
    end
    check(cargoItem ~= nil, "found mass-bearing item in Items registry")
    if cargoItem then
        local added = PlayerCargo:add(cargoItem.id, 1000)
        check(added > 0 and PlayerCargo:getCargoMass() > 0, "loaded cargo produces positive cargo mass")
    end
    local smallPenalty = PlayerCargo:weightPenalty(Enums.Target.SizeClass.Small)
    local capPenalty = PlayerCargo:weightPenalty(Enums.Target.SizeClass.Capital)
    check(
        smallPenalty.turnMult < capPenalty.turnMult,
        string.format(
            "1000t cargo slows Small turnMult (%.3f) more than Capital (%.3f)",
            smallPenalty.turnMult, capPenalty.turnMult
        )
    )
    check(
        smallPenalty.warpChargeMult > capPenalty.warpChargeMult,
        string.format(
            "1000t cargo extends Small warpChargeMult (%.3f) more than Capital (%.3f)",
            smallPenalty.warpChargeMult, capPenalty.warpChargeMult
        )
    )
end

print(string.format("\ntest-player-targetable-size-class: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
