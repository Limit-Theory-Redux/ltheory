--[[----------------------------------------------------------------------------
  test-weapon-combat-allocations: headless LuaJIT regression test verifying:
    1. Engaged battery preserves target selection, beam & projectile spawning.
    2. Spawned beams do not alias reused per-mount scratch vectors/tables.
    3. Throttled target assignment immediately retargets when an assigned
       target dies or when focusTargetEntity changes, and clears stale
       fireSolution / mountTargetByMount entries when all targets are gone.
    4. Optional output-table reuse on sampleTargetPoint, applyAccuracy,
       aimTurret, and planFire preserves default return behavior when omitted.
    5. Per-tick Lua heap allocations stay bounded during steady-state combat.
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-weapon%-combat%-allocations%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

local origCreateRNG = RNG.Create
rawset(RNG, "Create", function(seed)
    local inner = origCreateRNG(seed)
    local wrapper = {}
    ---@param newSeed integer
    function wrapper:reseed(newSeed) inner = origCreateRNG(newSeed) end
    function wrapper:rewind() inner = origCreateRNG(seed) end
    function wrapper:getUniform() return inner:getUniform() end
    function wrapper:get64() return inner:get64() end
    ---@param a integer
    ---@param b integer
    function wrapper:getInt(a, b) return inner:getInt(a, b) end
    function wrapper:getDir3() return inner:getDir3() end
    return wrapper
end)

---@class (exact) TestVec3
---@field __index? TestVec3
---@field x number
---@field y number
---@field z number
local VecMT = {}
VecMT.__index = VecMT
function VecMT:length() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function VecMT:lengthSquared() return self.x * self.x + self.y * self.y + self.z * self.z end
function VecMT:normalize()
    local l = self:length()
    if l < 1e-9 then return setmetatable({ x = 0, y = 0, z = 1 }, VecMT) end
    return setmetatable({ x = self.x / l, y = self.y / l, z = self.z / l }, VecMT)
end
---@param o TestVec3
---@return number
function VecMT:dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
---@param o TestVec3
---@return TestVec3
function VecMT:cross(o)
    return setmetatable({
        x = self.y * o.z - self.z * o.y,
        y = self.z * o.x - self.x * o.z,
        z = self.x * o.y - self.y * o.x,
    }, VecMT)
end
---@param o TestVec3
---@return TestVec3
function VecMT:__add(o) return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) end
---@param o TestVec3
---@return TestVec3
function VecMT:__sub(o) return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) end
---@param s number
---@return TestVec3
function VecMT:__mul(s) return setmetatable({ x = self.x * s, y = self.y * s, z = self.z * s }, VecMT) end

HeadlessEnv.setGlobal("insert", table.insert)
HeadlessEnv.setGlobal("remove", table.remove)
rawset(table, "unpack", table.unpack or rawget(_G, "unpack"))
HeadlessEnv.setGlobal("Color", setmetatable({
    ---@param c table<string|number, number>
    ---@return { r: number, g: number, b: number, a: number }
    from = function(c)
        if type(c) == "table" then
            return { r = c.r or c[1] or 1, g = c.g or c[2] or 1, b = c.b or c[3] or 1, a = c.a or c[4] or 1 }
        end
        return { r = 1, g = 1, b = 1, a = 1 }
    end,
}, {
    __call = function(_, r, g, b, a)
        return { r = r or 1, g = g or 1, b = b or 1, a = a or 1 }
    end,
}))
HeadlessEnv.setGlobal("Vec3f", function(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT) end)
HeadlessEnv.setGlobal("Position", setmetatable({
    New = function(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT) end,
}, {
    __call = function(_, x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT) end,
}))

---@class (exact) TestQuat
---@field __index? TestQuat
---@field x number
---@field y number
---@field z number
---@field w number
local QuatMT = {}
QuatMT.__index = QuatMT
---@param o TestQuat
---@return TestQuat
function QuatMT:__mul(o)
    return setmetatable({
        x = self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
        y = self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
        z = self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
        w = self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    }, QuatMT)
end
---@param v TestVec3
---@return Vec3f
function QuatMT:mulV(v) return Vec3f(v.x, v.y, v.z) end
function QuatMT:getForward() return Vec3f(0, 0, 1) end
function QuatMT:getUp() return Vec3f(0, 1, 0) end
function QuatMT:getRight() return Vec3f(1, 0, 0) end
function QuatMT:inverse() return setmetatable({ x = -self.x, y = -self.y, z = -self.z, w = self.w }, QuatMT) end

local IDENTITY_QUAT = setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT)
HeadlessEnv.setGlobal("Quat", {
    Identity = function() return IDENTITY_QUAT end,
    FromLookUp = function() return IDENTITY_QUAT end,
    FromAxisAngle = function() return IDENTITY_QUAT end,
    FromEuler = function() return IDENTITY_QUAT end,
})

HeadlessEnv.setGlobal("ShotField", {
    Create = function()
        local nextSlot = 0
        return {
            add = function() nextSlot = nextSlot + 1; return nextSlot end,
            remove = function() end,
            clear = function() end,
            clearContacts = function() end,
            addContact = function() end,
            setGuidance = function() end,
            step = function() return 0 end,
            getPos = function() end,
            getVelocity = function() end,
            getFlown = function() return 0 end,
            setPos = function() end,
        }
    end,
})

HeadlessEnv.setGlobal("Ray", function()
    return { tMin = 0, tMax = 1, px = 0, py = 0, pz = 0, dirx = 0, diry = 0, dirz = 0 }
end)

HeadlessEnv.setGlobal("TargetSurface", {
    Create = function()
        return {
            getTriangleCount = function() return 12 end,
            ---@param _ TargetSurface
            ---@param seed GameSeed
            ---@param time number
            ---@param vx number
            ---@param vy number
            ---@param vz number
            ---@param _minDot number
            ---@param amp number
            ---@param freq number
            ---@param out table<integer, number>
            sample = function(_, seed, time, vx, vy, vz, _minDot, amp, freq, out)
                local phase = (tonumber(seed) or 0) * 0.01 + (time or 0) * (freq or 0.5)
                out[0] = math.cos(phase) * (amp or 0.05)
                out[1] = math.sin(phase) * (amp or 0.05)
                out[2] = 0.02
                out[3], out[4], out[5] = vx or 0, vy or 1, vz or 0
                out[6] = 1
            end,
        }
    end,
})

---@class (exact) TestRigidBody
---@field _pos Position
---@field _rot TestQuat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number
---@field _worldScratch Position
---@field setPos fun(self: TestRigidBody, p: Position|TestVec3)
---@field getPos fun(self: TestRigidBody): Position
---@field setRot fun(self: TestRigidBody, r: TestQuat)
---@field getRot fun(self: TestRigidBody): TestQuat
---@field setScale fun(self: TestRigidBody, s: number)
---@field getScale fun(self: TestRigidBody): number
---@field getVelocity fun(self: TestRigidBody): Vec3f
---@field getVelocityA fun(self: TestRigidBody): Vec3f
---@field getBoundingRadius fun(self: TestRigidBody): number
---@field toWorldScaled fun(self: TestRigidBody, p: Position|TestVec3): Position

---@param pos Position|TestVec3
---@param radius? number
---@return TestRigidBody
local function makeRigidBody(pos, radius)
    local rb = ({
        _pos = Position(pos.x, pos.y, pos.z),
        _rot = IDENTITY_QUAT,
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = radius or 0.1,
        _worldScratch = Position(pos.x, pos.y, pos.z),
    }) --[[@as TestRigidBody]]
    ---@param p Position|TestVec3
    function rb:setPos(p) self._pos.x, self._pos.y, self._pos.z = p.x, p.y, p.z end
    function rb:getPos() return self._pos end
    ---@param r TestQuat
    function rb:setRot(r) self._rot = r end
    function rb:getRot() return self._rot end
    ---@param s number
    function rb:setScale(s) self._scale = s end
    function rb:getScale() return self._scale end
    function rb:getVelocity() return self._vel end
    function rb:getVelocityA() return self._angVel end
    function rb:getBoundingRadius() return self._radius * self._scale end
    ---@param p Position|TestVec3
    ---@return Position
    function rb:toWorldScaled(p)
        local w = self._worldScratch
        w.x = self._pos.x + p.x * self._scale
        w.y = self._pos.y + p.y * self._scale
        w.z = self._pos.z + p.z * self._scale
        return w
    end
    return rb
end

HeadlessEnv.setGlobal("Intercept", {
    StepTrack = function(...)
        local n = select("#", ...)
        ---@type table<integer, number>
        local out = (select(n - 1, ...))
        ---@type number
        local cx = (select(11, ...))
        ---@type number
        local cy = (select(12, ...))
        ---@type number
        local cz = (select(13, ...))
        ---@type number
        local mx = (select(14, ...))
        ---@type number
        local my = (select(15, ...))
        ---@type number
        local mz = (select(16, ...))
        out[0], out[1], out[2] = cx, cy, cz
        out[3], out[4], out[5] = mx, my, mz
        out[6], out[7], out[8] = 0, 0, 0
        out[9] = 1.0
    end,
    Solve = function(...)
        local n = select("#", ...)
        ---@type table<integer, number>
        local out = (select(n - 1, ...))
        ---@type number
        local sx = (select(1, ...))
        ---@type number
        local sy = (select(2, ...))
        ---@type number
        local sz = (select(3, ...))
        ---@type number
        local tx = (select(7, ...))
        ---@type number
        local ty = (select(8, ...))
        ---@type number
        local tz = (select(9, ...))
        ---@type number
        local speed = (select(22, ...))
        local dx, dy, dz = tx - sx, ty - sy, tz - sz
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local t = (speed and speed > 0) and (dist / speed) or 0
        out[0] = t
        out[1], out[2], out[3] = tx, ty, tz
        out[4] = t
        return 1
    end,
})

HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { playWeaponFire = function() end, playExplosion = function() end, playImpact = function() end }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return { getEye = function() return Position(0, 0, 0) end }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraImpulse", function()
    return { emit = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Effects.Pulse", function()
    return { new = function() return {} end, Render = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function() return { isValid = function() return true end } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ExplosionEffectEntity", function()
    return function() return { isValid = function() return true end } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
    return { report = function() end }
end)

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local Units = require("Shared.Units")

rawset(Config, "weapons", Config.weapons or {})
require("Config.Weapons.WeaponConfig")
require("Shared.Definitions.WeaponDefs")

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

-- Find a projectile weapon and a beam weapon
---@type WeaponDefinition|nil
local projWeapon
---@type WeaponDefinition|nil
local beamWeapon
for _, id in ipairs(WeaponRegistry:getIds()) do
    local w = WeaponRegistry:get(id)
    if w then
        if w.effect and w.effect.kind == Enums.Weapon.Effect.Beam and not beamWeapon then
            beamWeapon = w
        elseif w.effect and w.effect.kind == Enums.Weapon.Effect.Projectile
            and w.combatRole ~= Enums.Weapon.CombatRole.PointDefense and not projWeapon
        then
            projWeapon = w
        end
    end
end
assert(projWeapon and beamWeapon, "expected projectile and beam weapons registered")

local sharedMesh = {
    getVertexCount = function() return 8 end,
    getIndexCount = function() return 36 end,
}

---@param name string
---@param pos Position|TestVec3
---@param sizeClass string
---@param seed integer
local function makeTarget(name, pos, sizeClass, seed)
    local rb = makeRigidBody(pos, Units.m(40))
    local rbCmp = PhysicsComponents.RigidBody()
    rbCmp:setRigidBody(rb --[[@as RigidBody]])
    local shipData = ConstructComponents.ShipData(1 --[[@as ShipType]])
    shipData:setGeneratedMesh(sharedMesh --[[@as Mesh]])
    local e = Entity.Create(
        name,
        rbCmp,
        CoreComponents.Health(1000),
        CoreComponents.Seed(seed),
        shipData,
        ConstructComponents.Targetable("hostile", sizeClass))
    return e, rb
end

---@param shipPos Position|TestVec3
---@param weapons WeaponDefinition[]
---@return WeaponBattery, Entity
local function makeBattery(shipPos, weapons)
    local shipRb = makeRigidBody(shipPos, Units.m(50))
    local shipRbCmp = PhysicsComponents.RigidBody()
    shipRbCmp:setRigidBody(shipRb --[[@as RigidBody]])
    ---@param p Position
    shipRbCmp.toWorldScaled = function(_, p) return shipRb:toWorldScaled(p) end
    local ship = Entity.Create("TestArmedShip", shipRbCmp, CoreComponents.Health(5000))

    ---@class (exact) TestAllocationTurret
    ---@field mountId string
    ---@field entity Entity
    ---@field component TurretComponent
    ---@field body TestRigidBody
    ---@field parentBody TestRigidBody
    ---@field localPosition Position
    ---@field localRotation TestQuat

    ---@type TestAllocationTurret[]
    local turrets = {}
    ---@type table<string, TestAllocationTurret>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadout = {}
    for i = 1, #weapons do
        local mountId = "mount_" .. i
        local localPos = Position((i - 1.5) * 0.01, 0.01, 0)
        local turretCmp = ConstructComponents.Turret(mountId, localPos, {
            weaponId = weapons[i].id,
            yawMin = -math.pi,
            yawMax = math.pi,
            pitchMin = -math.pi * 0.5,
            pitchMax = math.pi * 0.5,
            traverseRate = math.rad(720),
            localRotation = IDENTITY_QUAT --[[@as Quat]],
        })
        local mountEntity = Entity.Create("Mount_" .. mountId, turretCmp)
        local mountBody = makeRigidBody(shipPos, Units.m(5))
        ---@type TestAllocationTurret
        local turret = {
            mountId = mountId,
            entity = mountEntity,
            component = turretCmp,
            body = mountBody,
            parentBody = shipRb,
            localPosition = localPos,
            localRotation = IDENTITY_QUAT,
        }
        turrets[i] = turret
        turretsById[mountId] = turret
        mountIds[i] = mountId
        loadout[i] = { mountId = mountId, weapon = weapons[i] }
    end

    local control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds)
    local targeting = ConstructComponents.Targeting(Units.km(80))
    local tracking = ConstructComponents.WeaponTracking()
    local capacitor = ConstructComponents.WeaponCapacitor({
        banks = { { id = "main", charge = 10000, maxCharge = 10000, chargeRate = 500 } },
    })

    local construction = {
        ship = ship,
        shipHandle = { root = ship, bodyComponent = shipRbCmp },
        shipBody = shipRb,
        shipRadius = Units.m(50),
        control = control,
        targeting = targeting,
        weaponTrackingComponent = tracking,
        capacitor = capacitor,
        turrets = turrets,
        turretsById = turretsById,
        mountIds = mountIds,
        defaultWeapon = weapons[1],
        loadout = loadout,
    }
    return WeaponBattery(construction --[[@as ArmedShipConstruction]], {
        name = "test_battery",
        team = "friendly",
        aiActive = true,
        engagementRange = Units.km(100),
    }), ship
end

--------------------------------------------------------------------------------
-- Test 1: Optional output-table reuse preserves default return behavior
--------------------------------------------------------------------------------
print("Test 1: Optional output-table reuse API contract")
do
    local surface = TargetSurface.Create(sharedMesh --[[@as Mesh]])
    local defaultSample = WeaponSystem:sampleTargetPoint(surface, 42, 1.5, nil)
    local outSample = { position = Vec3f(0, 0, 0), normal = Vec3f(0, 0, 0), triangleIndex = 0 }
    local reusedSample = WeaponSystem:sampleTargetPoint(surface, 42, 1.5, nil, outSample)
    check(reusedSample == outSample, "sampleTargetPoint returns passed out table")
    check(math.abs(reusedSample.position.x - defaultSample.position.x) < 1e-6
        and reusedSample.triangleIndex == defaultSample.triangleIndex,
        "sampleTargetPoint out values match default return")

    local src = Position(0, 0, 0)
    local dst = Position(0, 0, -10)
    local defaultAcc = WeaponSystem:applyAccuracy(src, dst, projWeapon, 123)
    local outAcc = { position = Position(0, 0, 0), offset = Vec3f(0, 0, 0), angles = Vec3f(0, 0, 0) }
    local reusedAcc = WeaponSystem:applyAccuracy(src, dst, projWeapon, 123, outAcc)
    check(reusedAcc == outAcc, "applyAccuracy returns passed out table")
    check(math.abs(reusedAcc.position.x - defaultAcc.position.x) < 1e-6
        and math.abs(reusedAcc.angles.y - defaultAcc.angles.y) < 1e-6,
        "applyAccuracy out values match default return")

    local t1 = ConstructComponents.Turret("t1", Position(0, 0, 0), { weaponId = projWeapon.id })
    local t2 = ConstructComponents.Turret("t2", Position(0, 0, 0), { weaponId = projWeapon.id })
    local defaultAim = WeaponSystem:aimTurret(t1, src, dst, 0.1, projWeapon, IDENTITY_QUAT --[[@as Quat]])
    ---@type TurretAimResult
    local outAim = {
        yaw = 0,
        pitch = 0,
        desiredYaw = 0,
        desiredPitch = 0,
        rawDesiredYaw = 0,
        rawDesiredPitch = 0,
        aimError = 0,
        withinLimits = false,
        ready = false,
        inArc = false,
    }
    local reusedAim = WeaponSystem:aimTurret(t2, src, dst, 0.1, projWeapon, IDENTITY_QUAT --[[@as Quat]], nil, outAim)
    check(reusedAim == outAim, "aimTurret returns passed out table")
    check(math.abs(reusedAim.yaw - defaultAim.yaw) < 1e-6 and reusedAim.ready == defaultAim.ready,
        "aimTurret out values match default return")

    local defaultPlan = WeaponSystem:planFire(Enums.Weapon.FireMode.Volley, { "m1", "m2" }, { m1 = true, m2 = false }, 1)
    local outPlan = { shots = { "stale" }, nextIndex = 9, startIndex = 9 }
    local reusedPlan = WeaponSystem:planFire(
        Enums.Weapon.FireMode.Volley, { "m1", "m2" }, { m1 = true, m2 = false }, 1, outPlan)
    check(reusedPlan == outPlan and #reusedPlan.shots == 1 and reusedPlan.shots[1] == defaultPlan.shots[1],
        "planFire reuses outPlan and clears stale shots")
end

--------------------------------------------------------------------------------
-- Test 2: Target selection, beam/projectile spawning, no scratch aliasing,
--         and immediate retargeting on target death / focus change
--------------------------------------------------------------------------------
print("Test 2: Combat firing, scratch isolation, and immediate retargeting")
do
    local rayHit = { body = nil, posx = 0, posy = 0, posz = 0, normx = 0, normy = 1, normz = 0, t = 1 }
    local mockWorld = {
        rayCast = function()
            return rayHit
        end,
    }
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = makeBattery(Position(0, 0, 0), { projWeapon, beamWeapon })
    combat:addBattery(battery)

    local t1, rb1 = makeTarget("Target1", Position(0, 0, -Units.km(5)), "large", 101)
    local t2, rb2 = makeTarget("Target2", Position(Units.km(3), 0, -Units.km(6)), "medium", 102)
    local t3, rb3 = makeTarget("Target3", Position(-Units.km(3), 0, -Units.km(6)), "small", 103)

    -- Focus t1 initially so both projectile and beam mounts engage t1 with clear LOS
    battery.focusTargetEntity = t1
    combat:preUpdate(1 / 60)
    local chosenBody = battery.mountTargetByMount and battery.mountTargetByMount["mount_1"]
    check(chosenBody == rb1, "engaged battery assigned focus target to mount_1")
    rayHit.body = rb1

    -- Step enough ticks for turrets to slew on target and fire both weapons
    for _ = 1, 60 do
        combat:preUpdate(1 / 60)
        combat:update(1 / 60)
        if #battery.beams > 0 and #battery.projectiles > 0 then
            break
        end
    end
    check(#battery.projectiles > 0, "projectile weapon spawned projectile(s)")
    check(#battery.beams > 0, "beam weapon spawned beam(s)")
    battery.focusTargetEntity = nil

    -- Verify spawned beam does not alias mount_2's scratch fireSolution vectors
    local spawnedBeam = battery.beams[1]
    local beamCmp = spawnedBeam.component
    local savedBeamTargetPoint = beamCmp:getTargetPoint()
    assert(savedBeamTargetPoint ~= nil, "spawned beam must have targetPoint")
    local savedX, savedY, savedZ = savedBeamTargetPoint.x, savedBeamTargetPoint.y, savedBeamTargetPoint.z
    local beamMount = battery.turretsById["mount_2"]
    -- Move target and step another tick; spawned beam's stored targetPoint must not be mutated in place
    rb1._pos.x = rb1._pos.x + Units.km(2)
    rb2._pos.x = rb2._pos.x + Units.km(2)
    rb3._pos.x = rb3._pos.x + Units.km(2)
    combat:preUpdate(1 / 60)
    combat:update(1 / 60)
    local currentSol = beamMount.component.fireSolution
    check(currentSol ~= nil and savedBeamTargetPoint ~= currentSol.targetPoint,
        "spawned beam targetPoint does not alias mount fireSolution scratch Position")
    check(math.abs(savedBeamTargetPoint.x - savedX) < 1e-6
        and math.abs(savedBeamTargetPoint.y - savedY) < 1e-6
        and math.abs(savedBeamTargetPoint.z - savedZ) < 1e-6,
        "spawned beam targetPoint is not mutated by subsequent tracking ticks")

    -- Immediate retargeting when assigned target dies (even within throttle interval)
    local deadEntity, assignedBeforeDeath = battery:getMountTarget("mount_1")
    assert(deadEntity and assignedBeforeDeath)
    deadEntity:get(CoreComponents.Health):setCurrentHealth(0)
    check(deadEntity:get(CoreComponents.Health):isDestroyed(), "assigned target marked destroyed")

    -- Single 1/60s tick (well under 0.1s throttle interval) must immediately retarget
    combat:preUpdate(1 / 60)
    combat:update(1 / 60)
    local assignedAfterDeath = battery.mountTargetByMount and battery.mountTargetByMount["mount_1"]
    check(assignedAfterDeath ~= nil and assignedAfterDeath ~= assignedBeforeDeath,
        "battery immediately retargets live contact on next tick after assigned target dies")

    -- Focus override change must immediately retarget within throttle interval
    local otherLive = (t1 ~= deadEntity and rb1 ~= assignedAfterDeath) and t1
        or (t2 ~= deadEntity and rb2 ~= assignedAfterDeath) and t2
        or t3
    local otherLiveRb = otherLive == t1 and rb1 or (otherLive == t2 and rb2 or rb3)
    battery.focusTargetEntity = otherLive
    combat:preUpdate(1 / 60)
    check(battery.mountTargetByMount["mount_1"] == otherLiveRb,
        "changing focusTargetEntity forces immediate retargeting within throttle window")
    battery.focusTargetEntity = nil

    -- Destroy remaining targets: mountTargetByMount and fireSolution must clear
    for _, e in ipairs({ t1, t2, t3 }) do
        local h = e:get(CoreComponents.Health)
        if h and not h:isDestroyed() then
            h:setCurrentHealth(0)
        end
    end
    combat:preUpdate(1 / 60)
    combat:update(1 / 60)
    check(not battery.hasMountTargets and (not battery.mountTargetByMount or battery.mountTargetByMount["mount_1"] == nil),
        "mountTargetByMount clears when all targets die")
    check(battery.turretsById["mount_1"].component.fireSolution == nil,
        "turret fireSolution clears when all targets die")

    combat:clear()
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    for _, e in ipairs({ t1, t2, t3 }) do
        Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- Test 3: Bounded per-tick Lua heap allocations
--------------------------------------------------------------------------------
print("Test 3: Bounded per-tick allocations during steady-state combat")
do
    local emptyHit = { body = nil, posx = 0, posy = 0, posz = 0, normx = 0, normy = 1, normz = 0, t = 1 }
    local mockWorld = { rayCast = function() return emptyHit end }
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = makeBattery(Position(0, 0, 0), { projWeapon, projWeapon, beamWeapon, projWeapon })
    combat:addBattery(battery)

    ---@type { entity: Entity, body: TestRigidBody }[]
    local targets = {}
    for i = 1, 5 do
        local e, rb = makeTarget(
            "AllocTarget_" .. i,
            Position((i - 3) * Units.km(2), 0, -Units.km(8)),
            "medium",
            500 + i)
        targets[i] = { entity = e, body = rb }
    end

    local dt = 1 / 60
    for _ = 1, 30 do
        combat:preUpdate(dt)
        combat:update(dt)
    end

    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local ticks = 120
    for _ = 1, ticks do
        combat:preUpdate(dt)
        combat:update(dt)
    end
    local memAfter = collectgarbage("count")
    collectgarbage("restart")

    local kbPerTick = (memAfter - memBefore) / ticks
    check(kbPerTick < 10.0,
        string.format("steady-state per-tick allocation bounded (%.2f KB/tick < 10.0 KB/tick)", kbPerTick))

    combat:clear()
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    for _, t in ipairs(targets) do
        Registry:destroyEntity(t.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

print(string.format("\ntest-weapon-combat-allocations: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
