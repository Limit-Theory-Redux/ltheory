--[[----------------------------------------------------------------------------
  test-beam-source-ship: headless regression test verifying:
    1. WeaponDefs beamDuration & cooldown for CapitalBeam,
       CapitalBeamMk2, and continuous Laser (plus Beam.Laser omitting duration).
    2. WeaponBattery:spawnBeam keeps source = mount.entity, attaches
       sourceShip = self.ship on BeamComponent, and selects 1.1s duration for
       CapitalBeam vs 0.08s for continuous Laser.
    3. BeamSystem:update resolves ship Loadout & ShipFlightControl modifiers
       and TurretHitModel capital tracking (0.55 vs medium 1.05) from
       sourceShip rather than mount.entity, with state.ship and source fallbacks.

  Usage:
      luajit tools/tests/test-beam-source-ship.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

local ffi = require("ffi")

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-beam%-source%-ship%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Minimal engine shims (matching tools/tests/test-weapon-los-gating.lua)
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })
rawset(Enums, "Target", {
    SizeClass = { Small = "small", Medium = "medium", Large = "large", Capital = "capital" },
})

-- Load real data definitions and BeamComponent
require("Shared.Definitions.WeaponDefs")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local BeamRegistry = require("Shared.Registries.BeamRegistry")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local BeamComponent = require("Modules.Constructs.Components.BeamComponent")

-- Stub engine-only modules referenced by BeamSystem / WeaponBattery / TurretHitModel
local COMP = {
    Health = "Health",
    RigidBody = "RigidBody",
    Transform = "Transform",
    PointLight = "PointLight",
    Beam = BeamComponent,
    Defense = "Defense",
    Loadout = "Loadout",
    ShipFlightControl = "ShipFlightControl",
    Targetable = "Targetable",
}

HeadlessEnv.setPreload("Core.ECS.Registry", function()
    return {
        DESTROY_MODE = { DESTROY_CHILDREN = 1 },
        destroyEntity = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.Core.Components", function()
    return { Health = COMP.Health }
end)
HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return { RigidBody = COMP.RigidBody, Transform = COMP.Transform }
end)
HeadlessEnv.setPreload("Modules.Rendering.Components", function()
    return { PointLight = COMP.PointLight }
end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return {
        Beam = COMP.Beam,
        Defense = COMP.Defense,
        Loadout = COMP.Loadout,
        ShipFlightControl = COMP.ShipFlightControl,
        Targetable = COMP.Targetable,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities", function()
    return {
        ---@param _serial number
        ---@param _meshes table<string, unknown>
        ---@param config table<string, unknown>
        ---@return table<string, unknown>
        Beam = function(_serial, _meshes, config)
            local beamCmp = BeamComponent(
                config.source --[[@as Entity]],
                config.target --[[@as Entity]],
                config.effect --[[@as BeamDefinition]],
                (config.damagePerSecond --[[@as number?]]) or 0,
                (config.duration --[[@as number?]]) or 0,
                config.targetPoint --[[@as Position?]],
                config.visual --[[@as table<string, unknown>?]],
                config.targetPointLocal --[[@as Vec3f?]],
                config.aimAngles --[[@as Vec3f?]],
                config.swayPhase --[[@as number?]],
                config.swayTime --[[@as number?]],
                config.swayBasis --[[@as BeamSwayBasis?]]
            )
            return {
                id = Guid.Create(),
                _components = { [COMP.Beam] = beamCmp },
                isValid = function() return true end,
                get = function(self, key) return self._components[key] end,
            }
        end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function(serial, cfg) return { serial = serial, cfg = cfg } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ProjectileSystem", function()
    return { launch = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Effects.Pulse", function()
    return { new = function() return {} end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
    return {}
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { playWeaponFire = function() end }
end)

local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local BeamSystem = require("Modules.Constructs.Systems.BeamSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")

-- Assertion helpers
local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-6)
end

-- Mock entity/body builders
---@param pos? Position
---@param vel? Vec3f
local function makeBody(pos, vel)
    return {
        _pos = pos or Position(0, 0, 0),
        _vel = vel or Vec3f(0, 0, 0),
        getPos = function(self) return self._pos end,
        getVelocity = function(self) return self._vel end,
    }
end

---@class (exact) TestBeamEntity : Entity
---@field _components table<ComponentType, ComponentType>

---@param comps? table<unknown, unknown>
---@return TestBeamEntity
local function makeEntity(comps)
    return {
        id = Guid.Create(),
        _components = comps or {},
        isValid = function() return true end,
        get = function(self, key) return self._components[key] end,
    }
end

---@class (exact) TestBeamHealth
---@field _hp number
---@field getCurrentHealth fun(self: TestBeamHealth): number
---@field setCurrentHealth fun(self: TestBeamHealth, v: number)
---@field isDestroyed fun(self: TestBeamHealth): boolean

---@param hp number
---@return TestBeamHealth
local function makeHealth(hp)
    return {
        _hp = hp,
        getCurrentHealth = function(self) return self._hp end,
        setCurrentHealth = function(self, v) self._hp = v end,
        isDestroyed = function(self) return self._hp <= 0 end,
    }
end

---@param sizeClass string
local function makeTargetable(sizeClass)
    return {
        getSizeClass = function() return sizeClass end,
    }
end

---@param stats table<string, number>
---@return { getStat: fun(_: unknown, name: string, default: unknown): unknown }
local function makeLoadout(stats)
    return {
        getStat = function(_, name, default)
            return stats[name] ~= nil and stats[name] or default
        end,
    }
end

-- ---------------------------------------------------------------------------
-- 1. WeaponDefs & BeamDefs duration/cooldown checks
-- ---------------------------------------------------------------------------
do
    local beamLaser = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser))
    check(beamLaser.duration == nil,
        "Beam.Laser must omit duration so standard Laser turrets keep 0.08s uptime")

    local laser = assert(WeaponRegistry:get(Enums.Weapon.Type.Laser))
    check(laser.beamDuration == nil, "Laser must omit beamDuration")
    check(approx(laser.cooldown, 0.08), "Laser cooldown must be 0.08s")

    local cap = assert(WeaponRegistry:get(Enums.Weapon.Type.CapitalBeam))
    check(approx(cap.beamDuration, 1.1), "CapitalBeam beamDuration must be 1.1s")
    check(approx(cap.cooldown, 3.2), "CapitalBeam cooldown must be 3.2s")
    check(approx(cap.damagePerSecond, 3500), "CapitalBeam damagePerSecond must be 3500")
    local rawDps = cap.damagePerSecond * cap.beamDuration / cap.cooldown
    check(approx(rawDps, 3500 * 1.1 / 3.2, 1e-4),
        string.format("CapitalBeam effective DPS expected ~1203.13, got %.4f", rawDps))

    local capMk2 = assert(WeaponRegistry:get(Enums.Weapon.Type.CapitalBeamMk2))
    check(approx(capMk2.beamDuration, 1.1), "CapitalBeamMk2 must inherit beamDuration = 1.1s")
    check(approx(capMk2.cooldown, 2.88), "CapitalBeamMk2 cooldown must be 2.88s")
    check(capMk2.cooldown > capMk2.beamDuration, "CapitalBeamMk2 cooldown must exceed beamDuration")
end

-- ---------------------------------------------------------------------------
-- 2. BeamComponent & WeaponBattery:spawnBeam
-- ---------------------------------------------------------------------------
do
    local shipEntity = makeEntity({ [COMP.Targetable] = makeTargetable("capital") })
    local mountBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0))
    local mountEntity = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return mountBody end },
    })
    local targetEntity = makeEntity({ [COMP.Health] = makeHealth(10000) })

    -- BeamComponent:getSourceShip fallback behavior
    local effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser))
    local cmp = BeamComponent(mountEntity, targetEntity, effect, 100, 1.0)
    check(cmp:getSource() == mountEntity, "BeamComponent:getSource returns mountEntity")
    check(cmp:getSourceShip() == mountEntity,
        "BeamComponent:getSourceShip falls back to source when sourceShip is nil")
    cmp.sourceShip = shipEntity
    check(cmp:getSourceShip() == shipEntity,
        "BeamComponent:getSourceShip returns sourceShip when set")

    -- WeaponBattery:spawnBeam sets sourceShip = self.ship and computes duration
    ---@type { entity: Entity, component: BeamComponent, sourceBody: RigidBody, weaponId: integer, mountId: string, shotSerial: integer }[]
    local batteryBeams = {}
    local battery = {
        ship = shipEntity,
        beams = batteryBeams,
        weaponTargetEntity = targetEntity,
        weaponTargetBody = makeBody(Position(3, 0, 0)),
        getMountTarget = WeaponBattery.getMountTarget,
    }
    local mount = { mountId = "ForeHeavy_L", entity = mountEntity, body = mountBody }
    local solution = { targetPoint = Position(3, 0, 0), position = Position(3, 0, 0) }

    local cap = assert(WeaponRegistry:get(Enums.Weapon.Type.CapitalBeam))
    WeaponBattery.spawnBeam(battery --[[@as WeaponBattery]], mount --[[@as WeaponMount]], solution --[[@as WeaponFireSolution]], cap, 1)
    local capBeam = battery.beams[1]
    check(capBeam ~= nil, "spawnBeam inserts CapitalBeam beam record")
    check(capBeam.component:getSource() == mountEntity,
        "CapitalBeam beam keeps source = mount.entity for visuals")
    check(capBeam.component.sourceShip == shipEntity and capBeam.component:getSourceShip() == shipEntity,
        "CapitalBeam beam sets sourceShip = self.ship")
    check(approx(capBeam.component.duration, 1.1),
        string.format("CapitalBeam beam duration expected 1.1, got %.4f", capBeam.component.duration))
    check(approx(capBeam.component.damagePerSecond, 3500),
        string.format("CapitalBeam beam does its own 3500 a second, not its laser profile's, got %.1f",
            capBeam.component.damagePerSecond))
    check(capBeam.sourceBody == mountBody, "CapitalBeam beam keeps sourceBody = mount.body")

    local laser = assert(WeaponRegistry:get(Enums.Weapon.Type.Laser))
    WeaponBattery.spawnBeam(battery --[[@as WeaponBattery]], mount --[[@as WeaponMount]], solution --[[@as WeaponFireSolution]], laser, 2)
    local laserBeam = battery.beams[2]
    check(laserBeam ~= nil, "spawnBeam inserts continuous Laser beam record")
    check(laserBeam.component:getSource() == mountEntity,
        "Laser beam keeps source = mount.entity")
    check(laserBeam.component:getSourceShip() == shipEntity,
        "Laser beam sets sourceShip = self.ship")
    check(approx(laserBeam.component.duration, 0.08),
        string.format("Laser beam duration expected 0.08, got %.4f", laserBeam.component.duration))
end

-- ---------------------------------------------------------------------------
-- 3. BeamSystem:update ship Loadout/FlightControl modifiers & fallbacks
-- ---------------------------------------------------------------------------
do
    local origRandom = math.random
    -- Force a deterministic 1.00x "hit" roll (r / chance in [0.35, 0.82))
    rawset(math, "random", function() return 0.40 end)

    local shipBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0))
    local mountBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0))
    local targetBody = makeBody(Position(3, 0, 0), Vec3f(0, 0, 0))

    local shipEntity = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return shipBody end },
        [COMP.Targetable] = makeTargetable("capital"),
        [COMP.Loadout] = makeLoadout({ weaponDamage = 1.5 }),
        [COMP.ShipFlightControl] = { weaponOverclockDmg = 1.2 },
    })
    -- Mount has NO Loadout, NO ShipFlightControl, NO Targetable
    local mountEntity = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return mountBody end },
    })

    local effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser))

    -- 3a: component.sourceShip set -> uses ship Loadout (1.5) * overclock (1.2) = 1.8x
    local targetHealth = makeHealth(10000)
    local targetEntity = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return targetBody end },
        [COMP.Health] = targetHealth,
        [COMP.Targetable] = makeTargetable("capital"),
    })
    local cmp = BeamComponent(mountEntity, targetEntity, effect, 480, 1.1, Position(3, 0, 0))
    cmp.sourceShip = shipEntity
    local state = {
        ship = shipEntity,
        beams = { {
            entity = makeEntity(),
            component = cmp,
            sourceBody = mountBody,
            weaponId = Enums.Weapon.Type.CapitalBeam,
            mountId = "ForeHeavy_L",
            shotSerial = 1,
        } },
        removeBeam = function(self, idx) table.remove(self.beams, idx) end,
    }
    BeamSystem:update(state --[[@as WeaponBattery]], 0.08)
    local expectedDmg = 480 * 0.08 * 1.5 * 1.2
    local actualDmg = 10000 - targetHealth:getCurrentHealth()
    check(approx(actualDmg, expectedDmg, 1e-4),
        string.format("BeamSystem applies sourceShip Loadout & overclock: expected %.3f, got %.3f",
            expectedDmg, actualDmg))

    -- 3b: component.sourceShip nil, state.ship set -> resolves state.ship before mount
    local targetHealth2 = makeHealth(10000)
    local targetEntity2 = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return targetBody end },
        [COMP.Health] = targetHealth2,
        [COMP.Targetable] = makeTargetable("capital"),
    })
    local cmp2 = BeamComponent(mountEntity, targetEntity2, effect, 480, 1.1, Position(3, 0, 0))
    local state2 = {
        ship = shipEntity,
        beams = { {
            entity = makeEntity(),
            component = cmp2,
            sourceBody = mountBody,
            weaponId = Enums.Weapon.Type.CapitalBeam,
            mountId = "ForeHeavy_L",
            shotSerial = 2,
        } },
        removeBeam = function(self, idx) table.remove(self.beams, idx) end,
    }
    BeamSystem:update(state2 --[[@as WeaponBattery]], 0.08)
    local actualDmg2 = 10000 - targetHealth2:getCurrentHealth()
    check(approx(actualDmg2, expectedDmg, 1e-4),
        string.format("BeamSystem falls back to state.ship before mount: expected %.3f, got %.3f",
            expectedDmg, actualDmg2))

    -- 3c: isolated test with neither sourceShip nor state.ship -> falls back to component:getSource()
    local targetHealth3 = makeHealth(10000)
    local targetEntity3 = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return targetBody end },
        [COMP.Health] = targetHealth3,
        [COMP.Targetable] = makeTargetable("capital"),
    })
    local cmp3 = BeamComponent(mountEntity, targetEntity3, effect, 480, 1.1, Position(3, 0, 0))
    local state3 = {
        beams = { {
            entity = makeEntity(),
            component = cmp3,
            sourceBody = mountBody,
            weaponId = Enums.Weapon.Type.CapitalBeam,
            mountId = "ForeHeavy_L",
            shotSerial = 3,
        } },
        removeBeam = function(self, idx) table.remove(self.beams, idx) end,
    }
    BeamSystem:update(state3 --[[@as WeaponBattery]], 0.08)
    local actualDmg3 = 10000 - targetHealth3:getCurrentHealth()
    check(approx(actualDmg3, 480 * 0.08, 1e-4),
        string.format("BeamSystem isolated fallback deals base damage: expected %.3f, got %.3f",
            480 * 0.08, actualDmg3))

    rawset(math, "random", origRandom)
end

-- ---------------------------------------------------------------------------
-- 3d. Beams that grow on one target, and beams that cut the engines
-- ---------------------------------------------------------------------------
do
    local origRandom = math.random
    rawset(math, "random", function() return 0.40 end)
    local still = makeBody(Position(3, 0, 0), Vec3f(0, 0, 0))
    local mountBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0)) --[[@as RigidBody]]
    local flight = {} ---@type { anchored: boolean|nil }
    local ship = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return mountBody end },
        [COMP.Targetable] = makeTargetable("capital"),
        [COMP.ShipFlightControl] = flight,
    })
    local effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser))
    local beams = {} ---@type WeaponBeam[]
    local state = { ship = ship, beams = beams,
        removeBeam = function(self, idx) table.remove(self.beams, idx) end }

    --- One beam lit for 0.1 s on a fresh target; what it did.
    ---@param weaponId integer
    ---@param target Entity
    ---@param health TestBeamHealth
    ---@return number
    local function pulse(weaponId, target, health)
        local before = health:getCurrentHealth()
        local cmp = BeamComponent(ship, target, effect, 100, 0.1, Position(3, 0, 0))
        beams[1] = { entity = makeEntity(), component = cmp, sourceBody = mountBody,
            weaponId = weaponId, mountId = "nose", shotSerial = 1 }
        BeamSystem:update(state --[[@as WeaponBattery]], 0.1)
        return before - health:getCurrentHealth()
    end

    ---@return Entity, TestBeamHealth
    local function victim()
        local health = makeHealth(1e6)
        return makeEntity({
            [COMP.RigidBody] = { getRigidBody = function() return still end },
            [COMP.Health] = health,
            [COMP.Targetable] = makeTargetable("capital"),
        }), health
    end

    local widow = assert(WeaponRegistry:get(Enums.Weapon.Type.WidowsLance))
    local first, firstHealth = victim()
    local start = pulse(widow.id, first, firstHealth)
    local grown = 0
    for _ = 1, math.ceil(assert(widow.rampTime) / 3) + 1 do
        BeamSystem:update(state --[[@as WeaponBattery]], 2.9) -- the wait between shots
        grown = pulse(widow.id, first, firstHealth)
    end
    check(approx(grown, start * assert(widow.ramp), 1e-3),
        string.format("Widow's Lance grows to %.1f times on one target, got %.2f", widow.ramp, grown / start))
    local other, otherHealth = victim()
    check(approx(pulse(widow.id, other, otherHealth), start, 1e-3), "a new target starts it over")

    check(flight.anchored == nil, "a Widow's Lance leaves the engines alone")
    local scar = assert(WeaponRegistry:get(Enums.Weapon.Type.Worldscar))
    beams[1] = { entity = makeEntity(), component = BeamComponent(ship, other, effect, 100, 1.0, Position(3, 0, 0)),
        sourceBody = mountBody, weaponId = scar.id, mountId = "nose", shotSerial = 2 }
    BeamSystem:update(state --[[@as WeaponBattery]], 0.1)
    check(flight.anchored == true, "a Worldscar Lance cuts the engines while it fires")
    BeamSystem:update(state --[[@as WeaponBattery]], 1.0)
    check(flight.anchored == nil, "and gives them back when it stops")

    -- A variant's reach moves its best range with it
    local rail = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.Railgun))
    local needle = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.Wraithneedle))
    check(approx(needle.optimal, rail.optimal * 1.4, 1e-6), "Wraithneedle's best range is 1.4 times a railgun's")
    rawset(math, "random", origRandom)
end

-- ---------------------------------------------------------------------------
-- 4. Capital tracking (0.55 vs medium 1.05) in BeamSystem -> TurretHitModel.roll
-- ---------------------------------------------------------------------------
do
    local profile = assert(WeaponClassData.forWeaponId(Enums.Weapon.Type.CapitalBeam))
    local shipBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0))
    local mountBody = makeBody(Position(0, 0, 0), Vec3f(0, 0, 0))
    -- Medium orbiter at 3.0 GU moving tangentially at 0.12 GU/s (omega = 0.04 rad/s)
    -- so both capital (0.55) and medium default (1.05) hit chances stay above the 0.10 floor.
    local targetBody = makeBody(Position(3.0, 0, 0), Vec3f(0, 0.12, 0))

    local capitalShip = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return shipBody end },
        [COMP.Targetable] = makeTargetable("capital"),
    })
    local bareMount = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return mountBody end },
    })
    local orbitTarget = makeEntity({
        [COMP.RigidBody] = { getRigidBody = function() return targetBody end },
        [COMP.Health] = makeHealth(1000),
        [COMP.Targetable] = makeTargetable("medium"),
    })

    local capChance = TurretHitModel.hitChance(capitalShip, orbitTarget, nil, 1.05, profile)
    local mountChance = TurretHitModel.hitChance(bareMount, orbitTarget, nil, 1.05, profile)
    -- Expected analytical hit chance with capital srcTrackBonus = 0.55
    local omega = 0.12 / 3.0
    local expectedCapTrack = profile.tracking * 0.14 * 0.55
    local expectedCapChance = 0.5 ^ (((omega / expectedCapTrack) ^ 2) * 0.85)
    check(approx(capChance, expectedCapChance, 1e-4),
        string.format("Capital hitChance %.4f must match 0.55 tracking bonus (expected %.4f)",
            capChance, expectedCapChance))
    check(capChance < mountChance - 0.30,
        string.format("Capital tracking (0.55) hitChance %.3f must be well below mount default (1.05) %.3f",
            capChance, mountChance))

    -- Verify BeamSystem passes capitalShip into TurretHitModel.roll:
    -- pick a random roll strictly between capChance and mountChance; capital must MISS!
    local midRoll = (capChance + mountChance) * 0.5
    local origRandom = math.random
    rawset(math, "random", function() return midRoll end)

    local effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser))
    local cmp = BeamComponent(bareMount, orbitTarget, effect, 480, 1.1, Position(3.0, 0, 0))
    cmp.sourceShip = capitalShip
    local state = {
        ship = capitalShip,
        beams = { {
            entity = makeEntity(),
            component = cmp,
            sourceBody = mountBody,
            weaponId = Enums.Weapon.Type.CapitalBeam,
            mountId = "ForeHeavy_L",
            shotSerial = 10,
        } },
        removeBeam = function(self, idx) table.remove(self.beams, idx) end,
    }
    BeamSystem:update(state --[[@as WeaponBattery]], 0.08)
    check(cmp._rpgResolved == true and cmp._rpgHit == false,
        string.format("BeamSystem roll at %.3f (capChance=%.3f, mountChance=%.3f) must miss using capital tracking",
            midRoll, capChance, mountChance))
    check(cmp.hitValidated == false and cmp.hitReason == "miss",
        "BeamSystem marks rolled capital miss as hitValidated=false, hitReason='miss'")

    rawset(math, "random", origRandom)
end

print(string.format("test-beam-source-ship: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
