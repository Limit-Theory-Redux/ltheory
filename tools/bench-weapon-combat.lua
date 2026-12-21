--[[----------------------------------------------------------------------------
  bench-weapon-combat.lua: Headless LuaJIT benchmark for multi-ship combat.

  Runs 20 armed batteries (4 mounts each: mixed projectile, beam, and PD)
  against 25 live Targetable contacts for 600 ticks (dt = 1/60s), recording:
    - Lua heap allocation delta per tick (KB/tick) via collectgarbage("count")
    - Median and p95 wall-clock time (ms/tick) for preUpdate + update

  Usage:
      luajit tools/bench-weapon-combat.lua
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]bench%-weapon%-combat%.lua$") or "."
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
    local r = origCreateRNG(seed)
    if not r.reseed then
        rawset(r, "reseed", function() end)
    end
    if not r.rewind then
        rawset(r, "rewind", function() end)
    end
    return r
end)

-- Vector / Position / Quat shims
---@class BenchVec3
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
---@param o BenchVec3
---@return number
function VecMT:dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
---@param o BenchVec3
---@return BenchVec3
function VecMT:cross(o)
    return setmetatable({
        x = self.y * o.z - self.z * o.y,
        y = self.z * o.x - self.x * o.z,
        z = self.x * o.y - self.y * o.x,
    }, VecMT)
end
---@param o BenchVec3
---@return BenchVec3
function VecMT:__add(o) return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) end
---@param o BenchVec3
---@return BenchVec3
function VecMT:__sub(o) return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) end
---@param s number
---@return BenchVec3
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

---@class BenchQuat
---@field x number
---@field y number
---@field z number
---@field w number
local QuatMT = {}
QuatMT.__index = QuatMT
---@param o BenchQuat
---@return BenchQuat
function QuatMT:__mul(o)
    return setmetatable({
        x = self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
        y = self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
        z = self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
        w = self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    }, QuatMT)
end
---@param v BenchVec3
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
            ---@param _ any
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

---@class BenchRigidBody
---@field _pos Position
---@field _rot BenchQuat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number
---@field _worldScratch Position
---@field setPos fun(self: BenchRigidBody, p: Position|BenchVec3)
---@field getPos fun(self: BenchRigidBody): Position
---@field setRot fun(self: BenchRigidBody, r: BenchQuat)
---@field getRot fun(self: BenchRigidBody): BenchQuat
---@field setScale fun(self: BenchRigidBody, s: number)
---@field getScale fun(self: BenchRigidBody): number
---@field getVelocity fun(self: BenchRigidBody): Vec3f
---@field getVelocityA fun(self: BenchRigidBody): Vec3f
---@field getBoundingRadius fun(self: BenchRigidBody): number
---@field toWorldScaled fun(self: BenchRigidBody, p: Position|BenchVec3): Position

---@param pos Position|BenchVec3
---@param radius? number
---@return BenchRigidBody
local function makeRigidBody(pos, radius)
    local rb = ({
        _pos = Position(pos.x, pos.y, pos.z),
        _rot = IDENTITY_QUAT,
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = radius or 0.1,
        _worldScratch = Position(pos.x, pos.y, pos.z),
    }) --[[@as BenchRigidBody]]
    ---@param p Position|BenchVec3
    function rb:setPos(p)
        self._pos.x, self._pos.y, self._pos.z = p.x, p.y, p.z
    end
    function rb:getPos() return self._pos end
    function rb:setRot(r) self._rot = r end
    function rb:getRot() return self._rot end
    function rb:setScale(s) self._scale = s end
    function rb:getScale() return self._scale end
    function rb:getVelocity() return self._vel end
    function rb:getVelocityA() return self._angVel end
    function rb:getBoundingRadius() return self._radius * self._scale end
    ---@param p Position|BenchVec3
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

local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local Units = require("Shared.Units")

rawset(Config, "weapons", Config.weapons or {})
require("Config.Weapons.WeaponConfig")
require("Shared.Definitions.WeaponDefs")

-- Pick representative registered weapons across projectile, beam, and PD roles
---@type WeaponDefinition|nil
local projWeapon
---@type WeaponDefinition|nil
local beamWeapon
---@type WeaponDefinition|nil
local pdWeapon
for _, id in ipairs(WeaponRegistry:getIds()) do
    local w = WeaponRegistry:get(id)
    if w then
        if w.effect and w.effect.kind == Enums.Weapon.Effect.Beam and not beamWeapon then
            beamWeapon = w
        elseif w.combatRole == Enums.Weapon.CombatRole.PointDefense
            and w.effect and w.effect.kind == Enums.Weapon.Effect.Projectile and not pdWeapon
        then
            pdWeapon = w
        elseif w.effect and w.effect.kind == Enums.Weapon.Effect.Projectile and not projWeapon then
            projWeapon = w
        end
    end
end
assert(projWeapon and beamWeapon and pdWeapon, "expected projectile, beam, and PD weapons registered")

local emptyRayHit = {
    body = nil,
    posx = 0, posy = 0, posz = 0,
    normx = 0, normy = 1, normz = 0,
    t = 1,
}
local mockWorld = {
    rayCast = function()
        return emptyRayHit
    end,
}

local weaponCombat = WeaponCombatSystem(mockWorld --[[@as Physics]])

local BATTERY_COUNT = 20
local TARGET_COUNT = 25
local WARMUP_TICKS = 60
local BENCH_TICKS = 600
local DT = 1 / 60

local sharedMesh = {
    getVertexCount = function() return 8 end,
    getIndexCount = function() return 36 end,
}

local sizeClasses = { "small", "medium", "large", "capital" }
---@type { entity: Entity, body: BenchRigidBody }[]
local targets = {}
for i = 1, TARGET_COUNT do
    local angle = (i / TARGET_COUNT) * math.pi * 2
    local radius = Units.km(10 + (i % 5) * 3)
    local pos = Position(math.cos(angle) * radius, ((i % 3) - 1) * Units.km(2), math.sin(angle) * radius)
    local rb = makeRigidBody(pos, Units.m(40))
    rb._vel.x = -math.sin(angle) * 0.2
    rb._vel.z = math.cos(angle) * 0.2
    local rbCmp = PhysicsComponents.RigidBody()
    rbCmp:setRigidBody(rb --[[@as RigidBody]])
    local shipData = ConstructComponents.ShipData(1 --[[@as ShipType]])
    shipData:setGeneratedMesh(sharedMesh --[[@as Mesh]])
    local e = Entity.Create(
        "Target_" .. i,
        rbCmp,
        CoreComponents.Health(2000),
        CoreComponents.Seed(1000 + i),
        shipData,
        ConstructComponents.Targetable("hostile", sizeClasses[(i % #sizeClasses) + 1]))
    targets[i] = { entity = e, body = rb }
end

local mountWeapons = { projWeapon, projWeapon, beamWeapon, pdWeapon }
for b = 1, BATTERY_COUNT do
    local angle = (b / BATTERY_COUNT) * math.pi * 2
    local radius = Units.km(6)
    local pos = Position(math.cos(angle) * radius, 0, math.sin(angle) * radius)
    local shipRb = makeRigidBody(pos, Units.m(50))
    local shipRbCmp = PhysicsComponents.RigidBody()
    shipRbCmp:setRigidBody(shipRb --[[@as RigidBody]])
    shipRbCmp.toWorldScaled = function(_, p) return shipRb:toWorldScaled(p --[[@as Position]]) end

    local ship = Entity.Create("ArmedShip_" .. b, shipRbCmp, CoreComponents.Health(5000))
    ---@type table<string, any>[]
    local turrets = {}
    ---@type table<string, table<string, any>>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadout = {}
    for m = 1, #mountWeapons do
        local mountId = string.format("b%d_m%d", b, m)
        local weapon = mountWeapons[m]
        local localPos = Position((m - 2.5) * 0.01, 0.01, 0)
        local turretCmp = ConstructComponents.Turret(mountId, localPos, {
            weaponId = weapon.id,
            yawMin = -math.pi,
            yawMax = math.pi,
            pitchMin = -math.pi * 0.5,
            pitchMax = math.pi * 0.5,
            traverseRate = math.rad(120),
            localRotation = IDENTITY_QUAT,
        })
        local mountEntity = Entity.Create("Mount_" .. mountId, turretCmp)
        local mountBody = makeRigidBody(pos, Units.m(5))
        local turret = {
            mountId = mountId,
            entity = mountEntity,
            component = turretCmp,
            body = mountBody,
            parentBody = shipRb,
            localPosition = localPos,
            localRotation = IDENTITY_QUAT,
        }
        turrets[m] = turret
        turretsById[mountId] = turret
        mountIds[m] = mountId
        loadout[m] = { mountId = mountId, weapon = weapon }
    end

    local control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds)
    local targeting = ConstructComponents.Targeting(Units.km(80))
    local tracking = ConstructComponents.WeaponTracking()
    local capacitor = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "main", charge = 1000, maxCharge = 1000, chargeRate = 100 },
        },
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
        defaultWeapon = projWeapon,
        loadout = loadout,
    }
    local battery = WeaponBattery(construction --[[@as ArmedShipConstruction]], {
        name = "bench_battery_" .. b,
        team = "friendly",
        aiActive = true,
        engagementRange = Units.km(100),
    })
    weaponCombat:addBattery(battery)
end

local function stepTargets(dt)
    for i = 1, TARGET_COUNT do
        local rb = targets[i].body
        rb._pos.x = rb._pos.x + rb._vel.x * dt
        rb._pos.z = rb._pos.z + rb._vel.z * dt
    end
end

-- Warm up JIT
for _ = 1, WARMUP_TICKS do
    stepTargets(DT)
    weaponCombat:preUpdate(DT)
    weaponCombat:update(DT)
end

-- Benchmark 600 ticks
---@type number[]
local tickTimesMs = {}
---@type number[]
local tickAllocKB = {}
local totalAllocKB = 0

collectgarbage("collect")
collectgarbage("stop")
for t = 1, BENCH_TICKS do
    stepTargets(DT)
    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    weaponCombat:preUpdate(DT)
    weaponCombat:update(DT)
    local elapsedMs = (os.clock() - t0) * 1000.0
    local allocKB = collectgarbage("count") - memBefore
    tickTimesMs[t] = elapsedMs
    tickAllocKB[t] = allocKB
    totalAllocKB = totalAllocKB + allocKB

    if t % 60 == 0 then
        collectgarbage("restart")
        collectgarbage("collect")
        collectgarbage("stop")
    end
end
collectgarbage("restart")

table.sort(tickTimesMs)
table.sort(tickAllocKB)

---@param sorted number[]
---@param p number
---@return number
local function percentile(sorted, p)
    local idx = math.max(1, math.min(#sorted, math.ceil(#sorted * p)))
    return sorted[idx]
end

print(string.format(
    "bench-weapon-combat (%d batteries x %d mounts, %d targets, %d ticks):",
    BATTERY_COUNT, #mountWeapons, TARGET_COUNT, BENCH_TICKS))
print(string.format(
    "  alloc KB/tick : mean=%.2f  median=%.2f  p95=%.2f",
    totalAllocKB / BENCH_TICKS, percentile(tickAllocKB, 0.50), percentile(tickAllocKB, 0.95)))
print(string.format(
    "  time  ms/tick : median=%.4f  p95=%.4f",
    percentile(tickTimesMs, 0.50), percentile(tickTimesMs, 0.95)))
