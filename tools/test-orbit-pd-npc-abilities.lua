--[[----------------------------------------------------------------------------
  test-orbit-pd-npc-abilities: headless regression test suite for:
    1. LoadoutRangePolicy primary-DPS orbit clamping (Plasma+Rail vs Beam+Torp)
    2. ProjectileSystem flak point-defense interception for guided torpedoes
    3. AbilitySystem per-ship state isolation, gated HUD logging, and clean expiry
    4. Attack.lua heavy/capital NPC tactical combat ability triggers

  Usage:
      luajit tools/test-orbit-pd-npc-abilities.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-orbit%-pd%-npc%-abilities%.lua$")
    return dir or "."
end)()

local HeadlessEnv = dofile(repoRoot .. "/tools/lib/headless_env.lua")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

-- Minimal stubs for engine-only modules referenced by ProjectileSystem / AbilitySystem / Attack
HeadlessEnv.setPreload("Modules.Rendering.Managers.LightManager", function()
    return { setSourceLights = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ImpactEffectEntity", function()
    return function(serial, cfg)
        return { serial = serial, cfg = cfg, isValid = function() return true end }
    end
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = function() end }
end)
HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return { RigidBody = "RigidBody", Transform = "Transform" }
end)
HeadlessEnv.setPreload("Modules.Core.Components", function()
    return { Health = "Health" }
end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return {
        Targetable = "Targetable",
        Defense = "Defense",
        Loadout = "Loadout",
        ShipFlightControl = "ShipFlightControl",
    }
end)
HeadlessEnv.setPreload("Core.ECS.Registry", function()
    return {
        view = function()
            return function() return nil end
        end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.WeaponSystem", function()
    return {
        resolveWeapon = function(_self, comp)
            return comp and comp.weapon or nil
        end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.TurretHitModel", function()
    return {
        roll = function() return true, 1.0 end,
    }
end)

-- Minimal ShotField stub for deterministic headless ProjectileSystem testing
local function makeMockShotField()
    local nextSlot = 1
    local slots = {}
    return {
        slots = slots,
        clearContacts = function() end,
        addContact = function() end,
        add = function(_self, x, y, z, vx, vy, vz, life)
            local s = nextSlot
            nextSlot = nextSlot + 1
            slots[s] = { x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, life = life, flown = 0 }
            return s
        end,
        setGuidance = function() end,
        remove = function(_self, s)
            slots[s] = nil
        end,
        getPos = function(_self, s, out)
            local st = slots[s]
            if st then
                out.x, out.y, out.z = st.x, st.y, st.z
            end
        end,
        setPos = function(_self, s, x, y, z)
            local st = slots[s]
            if st then st.x, st.y, st.z = x, y, z end
        end,
        getVelocity = function(_self, s, out)
            local st = slots[s]
            if st then out.x, out.y, out.z = st.vx, st.vy, st.vz end
        end,
        getFlown = function(_self, s)
            local st = slots[s]
            return st and st.flown or 0
        end,
        step = function(_self, _dt)
            return 0
        end,
    }
end

rawset(_G, "ShotField", { Create = makeMockShotField })

-- Load real game definitions & modules under test
require("Shared.Definitions.WeaponDefs")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local Attack = require("Modules.NPC.Actions.Attack")
local DefenseComponent = require("Modules.Constructs.Components.DefenseComponent")

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
        print("  PASS  " .. label)
    else
        failed = failed + 1
        print("  FAIL  " .. label)
    end
end

local function makeMockShip(id, opts)
    opts = opts or {}
    local pos = opts.pos or Position(0, 0, 0)
    local maxHp = opts.maxHp or 10000
    local curHp = opts.curHp or maxHp
    local maxShd = opts.maxShd or 5000
    local curShd = opts.curShd or maxShd
    local defense = DefenseComponent(maxHp, maxShd, 10, 0)
    defense:setCurrentShield(curShd)

    local health = {
        _hp = curHp,
        _max = maxHp,
        getCurrentHealth = function(self) return self._hp end,
        getMaxHealth = function(self) return self._max end,
        setCurrentHealth = function(self, v) self._hp = math.max(0, math.min(self._max, v)) end,
        isDestroyed = function(self) return self._hp <= 0 end,
    }
    local flight = {}
    local targetable = {
        getSizeClass = function() return opts.sizeClass or "large" end,
    }
    local transform = {
        getPos = function() return pos end,
    }
    local rigidBody = {
        getRigidBody = function()
            return { getPos = function() return pos end }
        end,
        getRadius = function() return 0.1 end,
    }
    local loadout = opts.loadout

    local comps = {
        Health = health,
        Defense = defense,
        ShipFlightControl = flight,
        Targetable = targetable,
        Transform = transform,
        RigidBody = rigidBody,
        Loadout = loadout,
    }
    local valid = true
    return {
        id = id,
        _health = health,
        _defense = defense,
        _flight = flight,
        _pos = pos,
        isValid = function() return valid end,
        setValid = function(_self, v) valid = v end,
        get = function(_self, key) return comps[key] end,
    }
end

-- ============================================================================
-- Test 1: LoadoutRangePolicy primary-DPS orbit clamping
-- ============================================================================
print("Test 1: LoadoutRangePolicy primary-DPS orbit clamping")
do
    local plasma = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    local rail = assert(WeaponRegistry:get(Enums.Weapon.Type.Railgun))
    local beam = assert(WeaponRegistry:get(Enums.Weapon.Type.Laser))
    local torp = assert(WeaponRegistry:get(Enums.Weapon.Type.MissileTorpedo))
    local flak = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))

    local prPref, prOpt = LoadoutRangePolicy.preferredOrbitRange({ plasma, plasma, rail, rail }, 1.0)
    check(prPref ~= nil and prPref > 6.0, string.format(
        "Plasma+Rail Hydra orbits near Railgun band (%.2f GU > 6.0 GU, not clamped to 3.5 GU)", prPref or 0))
    check(prOpt > 8.0, string.format("Plasma+Rail weighted optimal is long-range (%.2f GU)", prOpt))

    local btPref = LoadoutRangePolicy.preferredOrbitRange({ beam, beam, torp, torp }, 1.0)
    check(btPref ~= nil and btPref <= 3.5, string.format(
        "Beam+Torp Hydra stays within torpedo engagement band (%.2f GU <= 3.5 GU)", btPref or 0))

    local pbPref = LoadoutRangePolicy.preferredOrbitRange({ plasma, plasma, beam, beam }, 1.0)
    check(pbPref ~= nil and pbPref <= 3.501, string.format(
        "Plasma+Beam Manticore (both >=40%% DPS) clamps to Plasma band (%.2f GU <= 3.50 GU)", pbPref or 0))

    local rfPref = LoadoutRangePolicy.preferredOrbitRange({ rail, rail, flak, flak }, 1.0)
    check(rfPref ~= nil and rfPref > 8.5, string.format(
        "Rail+Flak ignores antiSwarm Flak and orbits at Railgun band (%.2f GU > 8.5 GU)", rfPref or 0))
end

-- ============================================================================
-- Test 2: ProjectileSystem flak point-defense interception
-- ============================================================================
print("Test 2: ProjectileSystem flak point-defense interception")
do
    ProjectileSystem:clear()
    local flakDef = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))
    local attacker = makeMockShip(101, { pos = Position(0, 0, 0) })
    local defender = makeMockShip(102, { pos = Position(2.0, 0, 0) })

    local defenderBattery = {
        ship = defender,
        isValid = function() return true end,
        turrets = {
            { component = { weapon = flakDef }, disabled = false },
        },
        lightEffects = {},
        removeProjectileRecord = function() end,
    }
    local attackerBattery = {
        ship = attacker,
        isValid = function() return true end,
        turrets = {},
        lightEffects = {},
        removeProjectileRecord = function() end,
    }

    ProjectileSystem:refreshPointDefense({ defenderBattery })
    ProjectileSystem.contactById = {
        [102] = { entity = defender, position = defender._pos, radius = 0.1, health = defender._health },
    }

    -- Launch a guided torpedo within PD range (1.5 GU from defender)
    local torpShot = ProjectileSystem:newShot({
        source = attacker,
        sourceShip = attacker,
        targetEntity = defender,
        position = Position(0.5, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.MissileTorpedo,
    })
    ProjectileSystem:launch(attackerBattery, torpShot)

    check(ProjectileSystem:hasIncomingGuided(defender, 3.0),
        "hasIncomingGuided detects approaching guided torpedo")

    -- Deterministic math.random stub: guarantee intercept succeeds
    local origRandom = math.random
    math.random = function() return 0.10 end

    local shdBefore = defender._defense:getCurrentShield()
    local hpBefore = defender._health:getCurrentHealth()
    local intercepted = ProjectileSystem:runPointDefense(0.05)

    check(intercepted == 1, "flak PD intercepts incoming guided torpedo in range")
    check(torpShot.slot == nil, "intercepted torpedo is released from ShotField")
    check(#attackerBattery.lightEffects == 1, "intercepted torpedo spawns kinetic flak impact effect")
    check(defender._defense:getCurrentShield() == shdBefore and defender._health:getCurrentHealth() == hpBefore,
        "intercepted torpedo deals zero shield and hull damage")

    -- Second torpedo while single flak mount is on cooldown should NOT be intercepted
    local torpShot2 = ProjectileSystem:newShot({
        source = attacker,
        sourceShip = attacker,
        targetEntity = defender,
        position = Position(0.8, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.MissileTorpedo,
    })
    ProjectileSystem:launch(attackerBattery, torpShot2)
    local interceptedOnCd = ProjectileSystem:runPointDefense(0.05)
    check(interceptedOnCd == 0 and torpShot2.slot ~= nil,
        "flak mount respects PD cooldown before intercepting next torpedo")

    -- Advance past PD_COOLDOWN: now torpShot2 is intercepted
    local interceptedAfterCd = ProjectileSystem:runPointDefense(ProjectileSystem.PD_CONFIG.cooldown)
    check(interceptedAfterCd == 1 and torpShot2.slot == nil,
        "flak mount intercepts again after PD cooldown expires")

    -- Non-guided Railgun shot in PD envelope is never intercepted
    local railShot = ProjectileSystem:newShot({
        source = attacker,
        sourceShip = attacker,
        targetEntity = defender,
        position = Position(1.0, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 235,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.Railgun,
    })
    ProjectileSystem:launch(attackerBattery, railShot)
    local interceptedRail = ProjectileSystem:runPointDefense(ProjectileSystem.PD_CONFIG.cooldown)
    check(interceptedRail == 0 and railShot.slot ~= nil,
        "non-guided Railgun shot is never intercepted by flak PD")

    math.random = origRandom
    ProjectileSystem:clear()
end

-- ============================================================================
-- Test 3: AbilitySystem per-ship isolation, gated HUD logging, and clean expiry
-- ============================================================================
print("Test 3: AbilitySystem per-ship isolation & gated HUD logging")
do
    AbilitySystem:reset()

    local chaffFit = {
        displayName = "Mirage Shroud",
        ability = { key = "chaff", cooldown = 20, duration = 5, magnitude = 0.50 },
    }
    local barrierFit = {
        displayName = "Aegis Bastion",
        ability = { key = "damageBarrier", cooldown = 25, duration = 4, magnitude = 0.60 },
    }

    local playerShip = makeMockShip(1, {
        pos = Position(0, 0, 0),
        loadout = {
            findAbility = function(_self, k)
                if k == "chaff" then return chaffFit end
                return nil
            end,
            listAbilities = function()
                return { { slot = 1, fitting = chaffFit } }
            end,
        },
    })
    local nearNpc = makeMockShip(2, { pos = Position(2.0, 0, 0) })
    local farNpc = makeMockShip(3, { pos = Position(50.0, 0, 0) })

    local playerLogs = {}
    local hudNotifies = {}
    local mockGame = {
        playerShip = playerShip,
        target = nearNpc,
        simTime = 10.0,
        npcs = {
            byEntity = {
                [nearNpc] = { label = "Pirate Hydra" },
                [farNpc] = { label = "Distant Raider" },
            },
        },
        logMessage = function(_self, msg) playerLogs[#playerLogs + 1] = msg end,
        notify = function(_self, msg) hudNotifies[#hudNotifies + 1] = msg end,
    }

    local okP = AbilitySystem:trigger(playerShip, "chaff", mockGame)
    check(okP and #playerLogs == 1, "player ability activation writes to player ship log")

    local okN1 = AbilitySystem:trigger(nearNpc, "damageBarrier", mockGame, barrierFit)
    check(okN1 and #playerLogs == 1, "NPC ability activation does NOT write to player ship log")
    check(#hudNotifies == 1 and hudNotifies[1]:find("Pirate Hydra", 1, true) ~= nil,
        "targeted/nearby NPC emits concise tactical notification")

    local okN2 = AbilitySystem:trigger(farNpc, "chaff", mockGame, chaffFit)
    check(okN2 and #playerLogs == 1 and #hudNotifies == 1,
        "distant non-targeted NPC neither writes player log nor spams HUD notifications")

    -- Independent timers: expire nearNpc's damageBarrier without affecting playerShip or farNpc
    check(nearNpc._flight.damageBarrierMult ~= nil, "nearNpc damageBarrier modifier applied")
    AbilitySystem:update(nearNpc, 4.5)
    check(nearNpc._flight.damageBarrierMult == nil, "nearNpc damageBarrier expires cleanly on timer end")
    check(playerShip._flight.chaffStrength == 0.50, "updating nearNpc does not affect playerShip active timer")
    check(farNpc._flight.chaffStrength == 0.50, "updating nearNpc does not affect farNpc active timer")

    -- clearShip expires active modifiers and removes state
    AbilitySystem:clearShip(farNpc)
    check(farNpc._flight.chaffStrength == nil, "clearShip expires active ShipFlightControl modifiers")
    check(AbilitySystem.state[3] == nil, "clearShip removes entity entry from AbilitySystem.state")
    check(AbilitySystem.state[1] ~= nil, "clearShip on NPC preserves playerShip state")
end

-- ============================================================================
-- Test 4: Attack.lua heavy NPC tactical ability triggers
-- ============================================================================
print("Test 4: Attack.lua heavy NPC tactical ability triggers")
do
    AbilitySystem:reset()
    ProjectileSystem:clear()

    local npcShip = makeMockShip(201, {
        pos = Position(0, 0, 0),
        maxHp = 22000, curHp = 12000, -- 54% hull (< 65% -> damageBarrier)
        maxShd = 8500, curShd = 3000, -- 35% shield (< 45% -> shieldBoost, < 75% -> chaff)
        sizeClass = "large",
    })
    local enemyShip = makeMockShip(202, { pos = Position(3.0, 0, 0), sizeClass = "large" })
    local playerLogs = {}
    local mockGame = {
        playerShip = makeMockShip(999, { pos = Position(100, 0, 0) }),
        simTime = 50.0,
        npcs = { byEntity = { [npcShip] = { label = "Clan Hydra" } } },
        logMessage = function(_self, msg) playerLogs[#playerLogs + 1] = msg end,
        notify = function() end,
    }
    local mockCtx = {
        game = mockGame,
        rng = {
            getUniform = function() return 0.5 end,
            getUniformRange = function(_self, a) return a end,
        },
        positionOf = function(_self, ent) return ent._pos end,
        isAlive = function(_self, ent) return not ent._health:isDestroyed() end,
        canSee = function() return true end,
    }
    local npcRecord = {
        entity = npcShip,
        label = "Clan Hydra",
        pilot = { setGoal = function() end },
    }

    local action = Attack(enemyShip)
    action:onStart(npcRecord, mockCtx)
    action:onUpdate(npcRecord, mockCtx, 0.1)

    check(npcShip._flight.chaffStrength ~= nil, "heavy NPC triggers chaff when shields are under pressure")
    check(npcShip._defense:getCurrentShield() > 3000, "heavy NPC triggers shieldBoost when shields < 45%")
    check(npcShip._flight.damageBarrierMult ~= nil, "heavy NPC triggers damageBarrier when hull < 65%")
    check(npcShip._flight.weaponOverclockDmg ~= nil, "heavy NPC triggers weaponOverclock in combat")
    check(#playerLogs == 0, "heavy NPC combat abilities never pollute player ship log")

    -- Clean expiry via AbilitySystem:clearShip
    AbilitySystem:clearShip(npcShip)
    check(npcShip._flight.chaffStrength == nil
        and npcShip._flight.damageBarrierMult == nil
        and npcShip._flight.weaponOverclockDmg == nil,
        "all heavy NPC flight modifiers cleared cleanly on destruction")
end

print(string.format("\ntest-orbit-pd-npc-abilities: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
