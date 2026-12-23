--[[----------------------------------------------------------------------------
  test-orbit-flak-brace: headless regression tests verifying:
    1. LoadoutRangePolicy.preferredOrbitRange returns DPS-weighted preferred
       orbit range without clamping mixed loadouts to the shortest mount.
    2. TurretHitModel.hitChance applies passive point-defense flak mitigation
       against guided ordnance (capped at 45%) via turretHandles or Loadout,
       while leaving unguided turrets unaffected.
    3. NPC Attack action applies and clears flight.damageBarrierMult during
       heavy-ship defensive brace windows and on action stop/finish.

  Usage:
      luajit tools/tests/test-orbit-flak-brace.lua
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-orbit%-flak%-brace%.lua$")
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
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")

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

local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local Attack = require("Modules.NPC.Actions.Attack")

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

---@class (exact) OrbitTestVec3
---@field x number
---@field y number
---@field z number

---@class (exact) OrbitTestDefenseMock
---@field _max number
---@field _cur number
---@field getMaxShield fun(self: OrbitTestDefenseMock): number
---@field getCurrentShield fun(self: OrbitTestDefenseMock): number

---@class (exact) OrbitTestFlightMock
---@field damageBarrierMult? number|nil
---@field weaponOverclockDmg? number|nil

---@class (exact) OrbitTestLoadoutMock
---@field weapons table<string, integer>
---@field getWeapon fun(self: OrbitTestLoadoutMock, mountId: string): { weaponId: integer }|nil
---@field getStat fun(self: OrbitTestLoadoutMock, stat: string, fb: number): number

---@class (exact) OrbitTestTurretHandleMock
---@field component { getWeaponId: fun(): integer }

---@class (exact) OrbitTestShipOpts
---@field pos? OrbitTestVec3
---@field vel? OrbitTestVec3
---@field sizeClass? string
---@field flight? OrbitTestFlightMock
---@field defense? OrbitTestDefenseMock
---@field loadout? OrbitTestLoadoutMock
---@field turretHandles? OrbitTestTurretHandleMock[]

---@param opts OrbitTestShipOpts
---@return Entity
local function makeShipEntity(opts)
    local pos = opts.pos or { x = 0, y = 0, z = 0 }
    local vel = opts.vel or { x = 0, y = 0, z = 0 }
    local sizeClass = opts.sizeClass or "large"
    local flight = opts.flight or {}
    local defense = opts.defense
    local loadout = opts.loadout
    local rbComp = {
        getRigidBody = function()
            return {
                getPos = function() return pos end,
                getVelocity = function() return vel end,
            }
        end,
    }
    local tgtComp = {
        getSizeClass = function() return sizeClass end,
    }
    local entity = {
        turretHandles = opts.turretHandles,
        isValid = function() return true end,
        ---@param _ OrbitTestShipOpts
        ---@param key string
        ---@return unknown
        get = function(_, key)
            if key == COMP.RigidBody then return rbComp
            elseif key == COMP.Targetable then return tgtComp
            elseif key == COMP.ShipFlightControl then return flight
            elseif key == COMP.Defense then return defense
            elseif key == COMP.Loadout then return loadout
            end
            return nil
        end,
    }
    return entity --[[@as Entity]]
end

-- ============================================================================
print("Test 1: LoadoutRangePolicy removes shortest-mount hard clamp")
-- ============================================================================
do
    local plasma = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    local rail = assert(WeaponRegistry:get(Enums.Weapon.Type.Railgun))
    local flak = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))

    local prefPlasmaRail, optPlasmaRail = LoadoutRangePolicy.preferredOrbitRange({
        plasma, plasma, rail, rail,
    })
    check(prefPlasmaRail ~= nil and prefPlasmaRail > 6.5,
        string.format("Plasma+Rail preferred orbit stays in Railgun band (got %.2f GU > 6.5 GU)", prefPlasmaRail or 0))
    check(optPlasmaRail > 8.0,
        string.format("Plasma+Rail weighted optimal reflects dominant Railguns (got %.2f GU)", optPlasmaRail))

    local prefWithFlak = LoadoutRangePolicy.preferredOrbitRange({
        plasma, plasma, rail, rail, flak, flak,
    })
    check(prefWithFlak ~= nil and prefPlasmaRail ~= nil and approx(prefWithFlak, prefPlasmaRail, 1e-5),
        "antiSwarm flak mounts do not pull preferred orbit range when main weapons exist")

    ---@type WeaponDefinition
    local tinyWeapon = setmetatable({ range = 0.2 }, { __index = plasma })
    local prefMin = LoadoutRangePolicy.preferredOrbitRange({ tinyWeapon })
    check(prefMin ~= nil and approx(prefMin, 0.8, 1e-5),
        string.format("preferredOrbitRange remains bounded below by MIN_ORBIT_RANGE_GU (got %.2f)", prefMin or 0))
end

-- ============================================================================
print("Test 2: TurretHitModel passive flak point-defense mitigation")
-- ============================================================================
do
    local torpProfile = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.MissileTorpedo))
    local rocketProfile = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.MissileRocket))
    local railProfile = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.Railgun))
    local laserProfile = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.Laser))

    local attacker = makeShipEntity({
        pos = { x = 0, y = 0, z = 0 },
        vel = { x = 0, y = 0, z = 0 },
        sizeClass = "large",
    })

    ---@param n integer
    ---@return OrbitTestTurretHandleMock[]
    local function makeFlakTurrets(n)
        ---@type OrbitTestTurretHandleMock[]
        local list = {}
        for i = 1, n do
            list[i] = {
                component = {
                    getWeaponId = function() return Enums.Weapon.Type.FlakCannon end,
                },
            }
        end
        return list
    end

    local tgt0 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 0.2, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(0) })
    local tgt1 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 0.2, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(1) })
    local tgt2 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 0.2, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(2) })
    local tgt3 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 0.2, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(3) })
    local tgt6 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 0.2, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(6) })

    local ch0 = TurretHitModel.hitChance(attacker, tgt0, 9.5, 1.0, torpProfile)
    local ch1 = TurretHitModel.hitChance(attacker, tgt1, 9.5, 1.0, torpProfile)
    local ch2 = TurretHitModel.hitChance(attacker, tgt2, 9.5, 1.0, torpProfile)
    local ch3 = TurretHitModel.hitChance(attacker, tgt3, 9.5, 1.0, torpProfile)
    local ch6 = TurretHitModel.hitChance(attacker, tgt6, 9.5, 1.0, torpProfile)

    check(ch0 > 0.5, string.format("baseline guided torpedo hitChance is positive (%.3f)", ch0))
    check(approx(ch1, ch0 * 0.85, 1e-4), string.format("1 flak mount reduces guided hitChance by 15%% (%.3f vs %.3f)", ch1, ch0 * 0.85))
    check(approx(ch2, ch0 * 0.70, 1e-4), string.format("2 flak mounts reduce guided hitChance by 30%% (%.3f vs %.3f)", ch2, ch0 * 0.70))
    check(approx(ch3, ch0 * 0.55, 1e-4), string.format("3 flak mounts reach 45%% mitigation cap (%.3f vs %.3f)", ch3, ch0 * 0.55))
    check(approx(ch6, ch3, 1e-6), string.format("6 flak mounts stay capped at 45%% mitigation (%.3f == %.3f)", ch6, ch3))

    -- Rocket (also guided) is mitigated too (use orbit speed below 0.96 clamp)
    local rTgt0 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 1.0, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(0) })
    local rTgt2 = makeShipEntity({ pos = { x = 2.5, y = 0, z = 0 }, vel = { x = 0, y = 1.0, z = 0 }, sizeClass = "large", turretHandles = makeFlakTurrets(2) })
    local r0 = TurretHitModel.hitChance(attacker, rTgt0, 9.5, 1.0, rocketProfile)
    local r2 = TurretHitModel.hitChance(attacker, rTgt2, 9.5, 1.0, rocketProfile)
    check(r0 < 0.96 and approx(r2, r0 * 0.70, 1e-4),
        string.format("guided rockets receive identical passive flak mitigation (%.3f vs %.3f)", r2, r0 * 0.70))

    -- LoadoutComponent fallback when turretHandles is absent
    local tgtLoadoutOnly = makeShipEntity({
        pos = { x = 2.5, y = 0, z = 0 },
        vel = { x = 0, y = 0.2, z = 0 },
        sizeClass = "large",
        loadout = {
            weapons = { pd_l = 1, pd_r = 2 },
            getWeapon = function() return { weaponId = Enums.Weapon.Type.FlakCannon } end,
            getStat = function(_, _, fb) return fb end,
        },
    })
    local chLoadout = TurretHitModel.hitChance(attacker, tgtLoadoutOnly, 9.5, 1.0, torpProfile)
    check(approx(chLoadout, ch2, 1e-4), "LoadoutComponent fallback counts antiSwarm mounts accurately")

    -- Unguided turrets are completely unaffected by defender flak mounts
    local rail0 = TurretHitModel.hitChance(attacker, tgt0, 13.5, 0.32, railProfile)
    local rail6 = TurretHitModel.hitChance(attacker, tgt6, 13.5, 0.32, railProfile)
    check(approx(rail0, rail6, 1e-6), "unguided Railgun hitChance is unaffected by defender flak mounts")

    local laser0 = TurretHitModel.hitChance(attacker, tgt0, 6.8, 1.55, laserProfile)
    local laser6 = TurretHitModel.hitChance(attacker, tgt6, 6.8, 1.55, laserProfile)
    check(approx(laser0, laser6, 1e-6), "unguided Laser hitChance is unaffected by defender flak mounts")
end

-- ============================================================================
print("Test 3: Heavy NPC Attack defensive brace lifecycle and cleanup")
-- ============================================================================
do
    ---@param maxShield number
    ---@param curShield number
    ---@return OrbitTestDefenseMock
    local function makeDefense(maxShield, curShield)
        return {
            _max = maxShield,
            _cur = curShield,
            getMaxShield = function(self) return self._max end,
            getCurrentShield = function(self) return self._cur end,
        }
    end

    ---@type table<Entity, OrbitTestVec3>
    local entityPositions = {}

    ---@return NpcSystem
    local function makeCtx()
        local rawCtx = {
            rng = {
                getUniform = function() return 0.5 end,
                getUniformRange = function(_, lo, hi) return (lo + hi) * 0.5 end,
            },
            ---@param ent Entity
            ---@return OrbitTestVec3|nil
            positionOf = function(_, ent)
                return entityPositions[ent]
            end,
            isAlive = function() return true end,
            canSee = function() return true end,
            distance = function() return 3.0 end,
        }
        return rawCtx --[[@as NpcSystem]]
    end

    ---@class (exact) OrbitTestNpcBundle
    ---@field record NpcRecord
    ---@field flight OrbitTestFlightMock
    ---@field defense OrbitTestDefenseMock
    ---@field setAction fun(a: NpcAction)

    ---@param sizeClass string
    ---@param maxShield number
    ---@param curShield number
    ---@return OrbitTestNpcBundle
    local function makeNpc(sizeClass, maxShield, curShield)
        ---@type OrbitTestFlightMock
        local flight = {}
        local def = makeDefense(maxShield, curShield)
        local ent = makeShipEntity({
            pos = { x = 0, y = 0, z = 0 },
            sizeClass = sizeClass,
            flight = flight,
            defense = def,
        })
        entityPositions[ent] = { x = 0, y = 0, z = 0 }
        ---@type NpcAction|nil
        local currentAction = nil
        local rawRecord = {
            entity = ent,
            pilot = {
                setGoal = function() end,
                currentAction = function() return currentAction end,
                popAction = function(_, rec)
                    local a = currentAction
                    currentAction = nil
                    if a and a.onStop then a:onStop(rec) end
                end,
            },
        }
        ---@type OrbitTestNpcBundle
        local bundle = {
            record = rawRecord --[[@as NpcRecord]],
            flight = flight,
            defense = def,
            setAction = function(a) currentAction = a end,
        }
        return bundle
    end

    local target = makeShipEntity({ pos = { x = 5.0, y = 0, z = 0 }, sizeClass = "large" })
    entityPositions[target] = { x = 5.0, y = 0, z = 0 }
    local ctx = makeCtx()

    -- Heavy NPC: does not brace above 35% shield, braces below 35%, clears on expiry
    local heavy = makeNpc("large", 1000, 400)
    ---@type NpcAttack
    local act = Attack(target)
    heavy.setAction(act)
    act:onStart(heavy.record, ctx)
    act:onUpdate(heavy.record, ctx, 0.5)
    check(heavy.flight.damageBarrierMult == nil,
        "heavy NPC does not trigger brace when shields are >= 35%")

    heavy.defense._cur = 300 -- 30% < 35%
    act:onUpdate(heavy.record, ctx, 0.5)
    check(heavy.flight.damageBarrierMult ~= nil and heavy.flight.damageBarrierMult < 1.0,
        string.format("heavy NPC sets damageBarrierMult below 35%% shields (got %s)", tostring(heavy.flight.damageBarrierMult)))

    -- Advance past brace duration (4.0s)
    act:onUpdate(heavy.record, ctx, 4.5)
    check(heavy.flight.damageBarrierMult == nil,
        "heavy NPC clears damageBarrierMult when brace timer expires")

    -- Immediate next tick still respects cooldown
    act:onUpdate(heavy.record, ctx, 0.5)
    check(heavy.flight.damageBarrierMult == nil,
        "heavy NPC respects brace cooldown after expiry")

    -- Mid-brace finish/onStop immediately clears damageBarrierMult
    act.braceCd = 0
    act:onUpdate(heavy.record, ctx, 0.5)
    check(heavy.flight.damageBarrierMult ~= nil,
        "heavy NPC re-activates brace after cooldown expires")
    act:finish(heavy.record)
    check(heavy.flight.damageBarrierMult == nil,
        "Attack:finish/onStop clears damageBarrierMult immediately")

    -- Medium (non-heavy) NPC never activates heavy brace
    local med = makeNpc("medium", 500, 50)
    ---@type NpcAttack
    local medAct = Attack(target)
    med.setAction(medAct)
    medAct:onStart(med.record, ctx)
    medAct:onUpdate(med.record, ctx, 0.5)
    check(med.flight.damageBarrierMult == nil,
        "non-heavy NPC does not trigger heavy defensive brace")
end

print(string.format("\ntest-orbit-flak-brace: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
