--[[----------------------------------------------------------------------------
  test-orbit-pd-npc-abilities: headless regression test suite for:
    1. LoadoutRangePolicy primary-DPS orbit clamping (Plasma+Rail vs Beam+Torp)
    2. ProjectileSystem flak point-defense interception for guided torpedoes
    3. AbilitySystem per-ship state isolation, gated HUD logging, and clean expiry
    4. Attack.lua heavy/capital NPC tactical combat ability triggers

  Usage:
      luajit tools/tests/test-orbit-pd-npc-abilities.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-orbit%-pd%-npc%-abilities%.lua$")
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
    return { play = function() end, cue = function() end }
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
        ---@param _self table<string, unknown>
        ---@param comp { weapon?: WeaponDefinition }|nil
        ---@return WeaponDefinition|nil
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

---@class (exact) MockShotSlot
---@field x number
---@field y number
---@field z number
---@field vx number
---@field vy number
---@field vz number
---@field life number
---@field flown number

-- Minimal ShotField stub for deterministic headless ProjectileSystem testing
local function makeMockShotField()
    local nextSlot = 1
    ---@type table<integer, MockShotSlot>
    local slots = {}
    return {
        slots = slots,
        clearContacts = function() end,
        addContact = function() end,
        ---@param _self table<string, unknown>
        ---@param x number
        ---@param y number
        ---@param z number
        ---@param vx number
        ---@param vy number
        ---@param vz number
        ---@param life number
        ---@return integer
        add = function(_self, x, y, z, vx, vy, vz, life)
            local s = nextSlot
            nextSlot = nextSlot + 1
            slots[s] = { x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, life = life, flown = 0 }
            return s
        end,
        setGuidance = function() end,
        ---@param _self table<string, unknown>
        ---@param s integer
        remove = function(_self, s)
            slots[s] = nil
        end,
        ---@param _self table<string, unknown>
        ---@param s integer
        ---@param out Position|Vec3f
        getPos = function(_self, s, out)
            local st = slots[s]
            if st then
                out.x, out.y, out.z = st.x, st.y, st.z
            end
        end,
        ---@param _self table<string, unknown>
        ---@param s integer
        ---@param x number
        ---@param y number
        ---@param z number
        setPos = function(_self, s, x, y, z)
            local st = slots[s]
            if st then st.x, st.y, st.z = x, y, z end
        end,
        ---@param _self table<string, unknown>
        ---@param s integer
        ---@param out Position|Vec3f
        getVelocity = function(_self, s, out)
            local st = slots[s]
            if st then out.x, out.y, out.z = st.vx, st.vy, st.vz end
        end,
        ---@param _self table<string, unknown>
        ---@param s integer
        ---@return number
        getFlown = function(_self, s)
            local st = slots[s]
            return st and st.flown or 0
        end,
        ---@param _self table<string, unknown>
        ---@param _dt number
        ---@return integer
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
---@param cond boolean
---@param label string
local function check(cond, label)
    if cond then
        passed = passed + 1
        print("  PASS  " .. label)
    else
        failed = failed + 1
        print("  FAIL  " .. label)
    end
end

---@class (exact) MockHealth
---@field _hp number
---@field _max number
---@field getCurrentHealth fun(self: MockHealth): number
---@field getMaxHealth fun(self: MockHealth): number
---@field setCurrentHealth fun(self: MockHealth, v: number)
---@field isDestroyed fun(self: MockHealth): boolean

---@class (exact) MockFlight
---@field chaffStrength? number
---@field damageBarrierMult? number
---@field weaponOverclockDmg? number

---@class (exact) MockLoadout
---@field findAbility fun(self: MockLoadout, k: string): table<string, unknown>|nil
---@field listAbilities fun(): { slot: integer, fitting: table<string, unknown> }[]

---@class (exact) PdMockShipOpts
---@field pos? Position
---@field maxHp? number
---@field curHp? number
---@field maxShd? number
---@field curShd? number
---@field sizeClass? string
---@field loadout? MockLoadout

---@class (exact) PdMockShip
---@field id integer
---@field _health MockHealth
---@field _defense DefenseComponent
---@field _flight MockFlight
---@field _pos Position
---@field isValid fun(): boolean
---@field setValid fun(self: PdMockShip, v: boolean)
---@field get fun(self: PdMockShip, key: string): unknown

---@param id integer
---@param opts? PdMockShipOpts
---@return PdMockShip
local function makeMockShip(id, opts)
    opts = opts or {}
    local pos = opts.pos or Position(0, 0, 0)
    local maxHp = opts.maxHp or 10000
    local curHp = opts.curHp or maxHp
    local maxShd = opts.maxShd or 5000
    local curShd = opts.curShd or maxShd
    local defense = DefenseComponent(maxHp, maxShd, 10, 0)
    defense:setCurrentShield(curShd)

    ---@type MockHealth
    local health = {
        _hp = curHp,
        _max = maxHp,
        getCurrentHealth = function(self) return self._hp end,
        getMaxHealth = function(self) return self._max end,
        setCurrentHealth = function(self, v) self._hp = math.max(0, math.min(self._max, v)) end,
        isDestroyed = function(self) return self._hp <= 0 end,
    }
    ---@type MockFlight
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
            { component = { weapon = flakDef, groupDisabled = false } },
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
    local defBattery = defenderBattery --[[@as WeaponBattery]]
    local attBattery = attackerBattery --[[@as WeaponBattery]]
    local attEnt = attacker --[[@as Entity]]
    local defEnt = defender --[[@as Entity]]

    ProjectileSystem:refreshPointDefense({ defBattery })
    ProjectileSystem.contactById = {
        [102] = {
            entity = defEnt,
            position = defender._pos,
            radius = 0.1,
            health = defender._health --[[@as HealthComponent]],
        },
    }

    -- Launch a guided torpedo within PD range (1.5 GU from defender)
    local torpShot = ProjectileSystem:newShot({
        source = attEnt,
        sourceShip = attEnt,
        targetEntity = defEnt,
        position = Position(0.5, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.MissileTorpedo,
    })
    ProjectileSystem:launch(attBattery, torpShot)

    check(ProjectileSystem:hasIncomingGuided(defEnt, 3.0),
        "hasIncomingGuided detects approaching guided torpedo")

    -- Deterministic math.random stub: guarantee intercept succeeds
    local origRandom = math.random
    rawset(math, "random", function() return 0.10 end)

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
        source = attEnt,
        sourceShip = attEnt,
        targetEntity = defEnt,
        position = Position(0.8, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.MissileTorpedo,
    })
    ProjectileSystem:launch(attBattery, torpShot2)
    local interceptedOnCd = ProjectileSystem:runPointDefense(0.05)
    check(interceptedOnCd == 0 and torpShot2.slot ~= nil,
        "flak mount respects PD cooldown before intercepting next torpedo")

    -- Advance past PD_COOLDOWN: now torpShot2 is intercepted
    local interceptedAfterCd = ProjectileSystem:runPointDefense(ProjectileSystem.PD_CONFIG.cooldown)
    check(interceptedAfterCd == 1 and torpShot2.slot == nil,
        "flak mount intercepts again after PD cooldown expires")

    -- Non-guided Railgun shot in PD envelope is never intercepted
    local railShot = ProjectileSystem:newShot({
        source = attEnt,
        sourceShip = attEnt,
        targetEntity = defEnt,
        position = Position(1.0, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 235,
        lifetime = 5.0,
        weaponId = Enums.Weapon.Type.Railgun,
    })
    ProjectileSystem:launch(attBattery, railShot)
    local interceptedRail = ProjectileSystem:runPointDefense(ProjectileSystem.PD_CONFIG.cooldown)
    check(interceptedRail == 0 and railShot.slot ~= nil,
        "non-guided Railgun shot is never intercepted by flak PD")

    rawset(math, "random", origRandom)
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

    ---@type string[]
    local playerLogs = {}
    ---@type string[]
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
        ---@param _self table<string, unknown>
        ---@param msg string
        logMessage = function(_self, msg) playerLogs[#playerLogs + 1] = msg end,
        ---@param _self table<string, unknown>
        ---@param msg string
        notify = function(_self, msg) hudNotifies[#hudNotifies + 1] = msg end,
    }
    local gameArg = mockGame --[[@as Meridian]]
    local playerEnt = playerShip --[[@as Entity]]
    local nearEnt = nearNpc --[[@as Entity]]
    local farEnt = farNpc --[[@as Entity]]

    local okP = AbilitySystem:trigger(playerEnt, "chaff", gameArg)
    check(okP and #playerLogs == 1, "player ability activation writes to player ship log")

    local okN1 = AbilitySystem:trigger(nearEnt, "damageBarrier", gameArg, barrierFit)
    check(okN1 and #playerLogs == 1, "NPC ability activation does NOT write to player ship log")
    check(#hudNotifies == 1 and hudNotifies[1]:find("Pirate Hydra", 1, true) ~= nil,
        "targeted/nearby NPC emits concise tactical notification")

    local okN2 = AbilitySystem:trigger(farEnt, "chaff", gameArg, chaffFit)
    check(okN2 and #playerLogs == 1 and #hudNotifies == 1,
        "distant non-targeted NPC neither writes player log nor spams HUD notifications")

    -- Independent timers: expire nearNpc's damageBarrier without affecting playerShip or farNpc
    check(nearNpc._flight.damageBarrierMult ~= nil, "nearNpc damageBarrier modifier applied")
    AbilitySystem:update(nearEnt, 4.5)
    check(nearNpc._flight.damageBarrierMult == nil, "nearNpc damageBarrier expires cleanly on timer end")
    check(playerShip._flight.chaffStrength == 0.50, "updating nearNpc does not affect playerShip active timer")
    check(farNpc._flight.chaffStrength == 0.50, "updating nearNpc does not affect farNpc active timer")

    -- clearShip expires active modifiers and removes state
    AbilitySystem:clearShip(farEnt)
    check(farNpc._flight.chaffStrength == nil, "clearShip expires active ShipFlightControl modifiers")
    check(AbilitySystem:isReady(farEnt, "chaff"), "clearShip removes entity entry from AbilitySystem state")
    check(not AbilitySystem:isReady(playerEnt, "chaff"), "clearShip on NPC preserves playerShip state")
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
    ---@type string[]
    local playerLogs = {}
    local mockGame = {
        playerShip = makeMockShip(999, { pos = Position(100, 0, 0) }),
        simTime = 50.0,
        npcs = { byEntity = { [npcShip] = { label = "Clan Hydra" } } },
        ---@param _self table<string, unknown>
        ---@param msg string
        logMessage = function(_self, msg) playerLogs[#playerLogs + 1] = msg end,
        notify = function() end,
    }
    local mockCtx = {
        game = mockGame,
        rng = {
            getUniform = function() return 0.5 end,
            ---@param _self table<string, unknown>
            ---@param a number
            ---@return number
            getUniformRange = function(_self, a) return a end,
        },
        ---@param _self table<string, unknown>
        ---@param ent PdMockShip
        ---@return Position
        positionOf = function(_self, ent) return ent._pos end,
        ---@param _self table<string, unknown>
        ---@param ent PdMockShip
        ---@return boolean
        isAlive = function(_self, ent) return not ent._health:isDestroyed() end,
        canSee = function() return true end,
    }
    local npcRecord = {
        entity = npcShip,
        label = "Clan Hydra",
        pilot = { setGoal = function() end },
    }

    ---@type { onStart: fun(self: unknown, npc: unknown, ctx: unknown), onUpdate: fun(self: unknown, npc: unknown, ctx: unknown, dt: number) }
    local action = Attack(enemyShip --[[@as Entity]])
    action:onStart(npcRecord, mockCtx)
    action:onUpdate(npcRecord, mockCtx, 0.1)

    check(npcShip._flight.chaffStrength ~= nil, "heavy NPC triggers chaff when shields are under pressure")
    check(npcShip._defense:getCurrentShield() > 3000, "heavy NPC triggers shieldBoost when shields < 45%")
    check(npcShip._flight.damageBarrierMult ~= nil, "heavy NPC triggers damageBarrier when hull < 65%")
    check(npcShip._flight.weaponOverclockDmg ~= nil, "heavy NPC triggers weaponOverclock in combat")
    check(#playerLogs == 0, "heavy NPC combat abilities never pollute player ship log")

    -- Clean expiry via AbilitySystem:clearShip
    AbilitySystem:clearShip(npcShip --[[@as Entity]])
    check(npcShip._flight.chaffStrength == nil
        and npcShip._flight.damageBarrierMult == nil
        and npcShip._flight.weaponOverclockDmg == nil,
        "all heavy NPC flight modifiers cleared cleanly on destruction")
end

print(string.format("\ntest-orbit-pd-npc-abilities: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
