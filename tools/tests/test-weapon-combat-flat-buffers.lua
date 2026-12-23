--[[----------------------------------------------------------------------------
  Regression test for ContactIndex spatial indexing and flat FFI tracking
  buffers in WeaponCombatSystem / WeaponBattery / WeaponTrackingSystem /
  Ballistics / Targeting / BeamAimHelper / Firing.

  Verifies:
    1. Scalar helpers produce identical results to legacy public helpers:
       - WeaponSystem:applyAccuracyScalar vs WeaponSystem:applyAccuracy
       - WeaponSystem:aimTurretScalar vs WeaponSystem:aimTurret
       - BeamAimHelper.updateBasisScalar + computeEndpointScalar vs getBasis + computeEndpoint
       - WeaponTrackingSystem:solveInterceptScalar vs WeaponTrackingSystem:solveIntercept
    2. ContactIndex candidate selection preserves deterministic (distance, index)
       ordering, team filtering, and attackEntity / attackEntities overrides
       across spatial cell boundaries within engagementRange.
    3. Full combat pipeline firing outcomes (projectile + beam), flat
       trackingBuffers fields, materializeFireSolution, and compatibility
       accessors (turret.fireSolution, battery.mountTargetByMount).
    4. Zero per-mount Lua table allocations on steady-state non-firing ticks.

  Run: luajit tools/tests/test-weapon-combat-flat-buffers.lua
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-weapon%-combat%-flat%-buffers%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

-- Zero-allocation deterministic RNG with real reseed/rewind support
---@param seed number|nil
---@return RNG
local function makeDeterministicRNG(seed)
    local r = {
        _seed = (seed or 0) % 2147483647,
        _state = ((seed or 0) % 2147483647),
    }
    if r._state <= 0 then r._state = 1 end
    ---@param newSeed number|nil
    function r:reseed(newSeed)
        local s = (newSeed or 0) % 2147483647
        if s <= 0 then s = 1 end
        self._seed = s
        self._state = s
    end
    function r:rewind()
        self._state = self._seed
    end
    function r:getUniform()
        self._state = (self._state * 48271) % 2147483647
        return self._state / 2147483647
    end
    ---@param a number
    ---@param b number
    ---@return number
    function r:getUniformRange(a, b)
        return a + (b - a) * self:getUniform()
    end
    ---@param a integer
    ---@param b integer
    ---@return integer
    function r:getInt(a, b)
        return math.floor(a + (b - a + 1) * self:getUniform())
    end
    function r:get64()
        return math.floor(self:getUniform() * 4294967295)
    end
    return r --[[@as RNG]]
end
rawset(RNG, "Create", makeDeterministicRNG)

-- Faithful pure-Lua mirror of engine/lib/phx/src/physics/contact_index.rs
---@class TestContactIndexBucket
---@field n integer
---@field [integer] integer

---@class (exact) TestContactIndexMirror : ContactIndex
---@field cell number
---@field count integer
---@field px number[]
---@field py number[]
---@field pz number[]
---@field ids integer[]
---@field grid table<integer, TestContactIndexBucket>
---@field usedKeys integer[]
---@field usedKeyCount integer
---@field foundIds integer[]
---@field foundDist number[]
---@field foundCount integer
---@field consideredCount integer
---@field queryCount integer

---@return TestContactIndexMirror
local function createContactIndexMirror()
    ---@type number[]
    local pxArr = {}
    ---@type number[]
    local pyArr = {}
    ---@type number[]
    local pzArr = {}
    ---@type integer[]
    local idsArr = {}
    ---@type table<integer, TestContactIndexBucket>
    local gridMap = {}
    ---@type integer[]
    local usedKeysArr = {}
    ---@type integer[]
    local foundIdsArr = {}
    ---@type number[]
    local foundDistArr = {}
    ---@type TestContactIndexMirror
    local index = {
        Create = createContactIndexMirror,
        cell = 1.0,
        count = 0,
        px = pxArr,
        py = pyArr,
        pz = pzArr,
        ids = idsArr,
        grid = gridMap,
        usedKeys = usedKeysArr,
        usedKeyCount = 0,
        foundIds = foundIdsArr,
        foundDist = foundDistArr,
        foundCount = 0,
        consideredCount = 0,
        queryCount = 0,
    }

    ---@param cx integer
    ---@param cy integer
    ---@param cz integer
    ---@return integer
    local function cellKey(cx, cy, cz)
        return (cx + 1048576) * 4398046511104 + (cy + 1048576) * 2097152 + (cz + 1048576)
    end

    ---@param cellSize number
    function index:clear(cellSize)
        self.cell = (cellSize and cellSize > 0 and cellSize < math.huge) and cellSize or 1.0
        self.count = 0
        for i = 1, self.usedKeyCount do
            local bucket = self.grid[self.usedKeys[i]]
            if bucket then
                bucket.n = 0
            end
        end
        self.usedKeyCount = 0
        self.foundCount = 0
    end

    ---@param id integer
    ---@param x number
    ---@param y number
    ---@param z number
    function index:add(id, x, y, z)
        local slot = self.count + 1
        self.count = slot
        self.px[slot] = x
        self.py[slot] = y
        self.pz[slot] = z
        self.ids[slot] = id
        local c = self.cell
        local key = cellKey(math.floor(x / c), math.floor(y / c), math.floor(z / c))
        local bucket = self.grid[key]
        if not bucket then
            ---@type TestContactIndexBucket
            bucket = { n = 0 }
            self.grid[key] = bucket
        end
        if bucket.n == 0 then
            self.usedKeyCount = self.usedKeyCount + 1
            self.usedKeys[self.usedKeyCount] = key
        end
        local bn = bucket.n + 1
        bucket.n = bn
        bucket[bn] = slot
    end

    ---@return integer
    function index:getCount()
        return self.count
    end

    ---@param x number
    ---@param y number
    ---@param z number
    ---@param radius number
    ---@return integer
    function index:query(x, y, z, radius)
        self.queryCount = self.queryCount + 1
        self.foundCount = 0
        if not radius or radius < 0 or radius ~= radius then
            return 0
        end
        local r2 = radius * radius
        local px, py, pz, ids = self.px, self.py, self.pz, self.ids
        local fIds, fDist = self.foundIds, self.foundDist
        local fCount = 0
        local considered = 0

        local span = math.ceil(radius / self.cell)
        local side = 2 * span + 1
        if span == math.huge or side * side * side > self.count then
            for i = 1, self.count do
                considered = considered + 1
                local dx = px[i] - x
                local dy = py[i] - y
                local dz = pz[i] - z
                local d2 = dx * dx + dy * dy + dz * dz
                if d2 <= r2 then
                    fCount = fCount + 1
                    fIds[fCount] = ids[i]
                    fDist[fCount] = math.sqrt(d2)
                end
            end
        else
            local c = self.cell
            local cx = math.floor(x / c)
            local cy = math.floor(y / c)
            local cz = math.floor(z / c)
            local grid = self.grid
            for gx = cx - span, cx + span do
                for gy = cy - span, cy + span do
                    for gz = cz - span, cz + span do
                        local bucket = grid[cellKey(gx, gy, gz)]
                        if bucket and bucket.n > 0 then
                            for b = 1, bucket.n do
                                local i = bucket[b]
                                considered = considered + 1
                                local dx = px[i] - x
                                local dy = py[i] - y
                                local dz = pz[i] - z
                                local d2 = dx * dx + dy * dy + dz * dz
                                if d2 <= r2 then
                                    fCount = fCount + 1
                                    fIds[fCount] = ids[i]
                                    fDist[fCount] = math.sqrt(d2)
                                end
                            end
                        end
                    end
                end
            end
        end
        self.consideredCount = self.consideredCount + considered

        for i = 2, fCount do
            local d = fDist[i]
            local id = fIds[i]
            local j = i - 1
            while j >= 1 and (fDist[j] > d or (fDist[j] == d and fIds[j] > id)) do
                fDist[j + 1] = fDist[j]
                fIds[j + 1] = fIds[j]
                j = j - 1
            end
            fDist[j + 1] = d
            fIds[j + 1] = id
        end
        self.foundCount = fCount
        return fCount
    end

    ---@param k integer
    ---@return integer
    function index:getFound(k)
        return self.foundIds[k + 1] or 0
    end

    ---@param k integer
    ---@return number
    function index:getFoundDistance(k)
        return self.foundDist[k + 1] or math.huge
    end

    return index
end

HeadlessEnv.setGlobal("ContactIndex", {
    Create = createContactIndexMirror,
})

HeadlessEnv.setGlobal("insert", table.insert)
HeadlessEnv.setGlobal("remove", table.remove)
rawset(table, "unpack", table.unpack or rawget(_G, "unpack"))

-- Add Vec3f:normalize() for WeaponBattery:spawnProjectile in headless mode
---@class (exact) TestVec3f
---@field __index? TestVec3f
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
---@param o TestVec3f
---@return TestVec3f
function VecMT:__sub(o) return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) end
---@param o TestVec3f
---@return TestVec3f
function VecMT:__add(o) return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) end
---@param s number
---@return TestVec3f
function VecMT:scale(s) return setmetatable({ x = self.x * s, y = self.y * s, z = self.z * s }, VecMT) end
---@param x number|nil
---@param y number|nil
---@param z number|nil
---@return TestVec3f
HeadlessEnv.setGlobal("Vec3f", function(x, y, z)
    return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT)
end)

local QuatMT = {}
QuatMT.__index = QuatMT
local identityQuat = setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) --[[@as Quat]]
function QuatMT:__mul(_) return identityQuat end
---@param v Vec3f
---@return Vec3f
function QuatMT:mulV(v) return Vec3f(v.x, v.y, v.z) end
function QuatMT:inverse() return identityQuat end

HeadlessEnv.setGlobal("Quat", {
    Identity = function() return identityQuat end,
    FromEuler = function() return identityQuat end,
})

-- Deterministic linear-intercept solver stub (returns lead point tx + tvx*t)
HeadlessEnv.setGlobal("Intercept", {
    StepTrack = function(...)
        local n = select("#", ...)
        local out = select(n - 1, ...) --[[@as table<integer, number>]]
        local cx = select(11, ...) --[[@as number]]
        local cy = select(12, ...) --[[@as number]]
        local cz = select(13, ...) --[[@as number]]
        local mx = select(14, ...) --[[@as number]]
        local my = select(15, ...) --[[@as number]]
        local mz = select(16, ...) --[[@as number]]
        out[0], out[1], out[2] = cx, cy, cz
        out[3], out[4], out[5] = mx, my, mz
        out[6], out[7], out[8] = 0, 0, 0
        out[9] = 0.9
    end,
    Solve = function(...)
        local n = select("#", ...)
        local out = select(n - 1, ...) --[[@as table<integer, number>]]
        local sx = select(1, ...) --[[@as number]]
        local sy = select(2, ...) --[[@as number]]
        local sz = select(3, ...) --[[@as number]]
        local tx = select(7, ...) --[[@as number]]
        local ty = select(8, ...) --[[@as number]]
        local tz = select(9, ...) --[[@as number]]
        local tvx = select(10, ...) --[[@as number]]
        local tvy = select(11, ...) --[[@as number]]
        local tvz = select(12, ...) --[[@as number]]
        local speed = select(22, ...) --[[@as number|nil]]
        local dx, dy, dz = tx - sx, ty - sy, tz - sz
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local t = (speed and speed > 0) and (dist / speed) or 0
        out[0] = t
        out[1] = tx + tvx * t
        out[2] = ty + tvy * t
        out[3] = tz + tvz * t
        out[4] = t
        return 1
    end,
})

---@type WeaponProjectile[]
local launchedShots = {}
local activeBeams = 0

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
    return {
        new = function() return { pos = Position(0, 0, 0), vel = Vec3f(0, 0, 0), dir = Vec3f(0, 0, 1) } end,
        Render = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ExplosionEffectEntity", function()
    return function() return { isValid = function() return false end } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function() return { isValid = function() return false end } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ProjectileSystem", function()
    return {
        newShot = function(_, cfg) return cfg end,
        ---@param _ ProjectileSystem
        ---@param shot WeaponProjectile
        launch = function(_, shot)
            launchedShots[#launchedShots + 1] = shot
        end,
        forget = function() end,
        refreshContacts = function() end,
        step = function() end,
        update = function() end,
        publishLights = function() end,
        clear = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.BeamSystem", function()
    return {
        ---@param _ BeamSystem
        ---@param battery WeaponBattery|nil
        update = function(_, battery)
            if battery and battery.beams and #battery.beams > 0 then
                activeBeams = activeBeams + #battery.beams
            end
        end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
    return { report = function() end }
end)
HeadlessEnv.setPreload("Modules.Rendering.Components", function()
    local Component = require("Core.ECS.Component")
    local Render = Subclass("Render", Component, function(self, fn)
        self:setComponentName("Render")
        self._fn = fn
    end)
    local PointLight = Subclass("PointLight", Component, function(self)
        self:setComponentName("PointLight")
    end)
    return { Render = Render, PointLight = PointLight }
end)

rawset(Config, "weapons", Config.weapons or {})
require("Config.Weapons.WeaponConfig")
require("Shared.Definitions.WeaponDefs")
local Units = require("Shared.Units")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local WeaponTrackingSystem = require("Modules.Constructs.Systems.WeaponTrackingSystem")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")

local passed = 0
local failed = 0

---@param cond boolean
---@param label string
local function assertTrue(cond, label)
    if cond then
        passed = passed + 1
        print("  PASS  " .. label)
    else
        failed = failed + 1
        print("  FAIL  " .. label)
    end
end

---@param a number|nil
---@param b number
---@param eps number
---@param label string
local function assertNear(a, b, eps, label)
    local ok = type(a) == "number" and type(b) == "number" and math.abs(a - b) <= eps
    if ok then
        passed = passed + 1
        print("  PASS  " .. label)
    else
        failed = failed + 1
        print(string.format("  FAIL  %s (got %s, expected %s)", label, tostring(a), tostring(b)))
    end
end

---@class (exact) TestMockBody : RigidBody
---@field _pos Position
---@field _rot Quat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number

---@param x number
---@param y number
---@param z number
---@param vx number|nil
---@param vy number|nil
---@param vz number|nil
---@return TestMockBody
local function makeBody(x, y, z, vx, vy, vz)
    local pos = Position(x, y, z)
    local vel = Vec3f(vx or 0, vy or 0, vz or 0)
    local angVel = Vec3f(0, 0, 0)
    local rb = {
        _pos = pos,
        _rot = identityQuat,
        _vel = vel,
        _angVel = angVel,
        _scale = 1.0,
        _radius = 0.05,
    }
    function rb:getPos() return self._pos end
    ---@param p Position
    function rb:setPos(p) self._pos.x, self._pos.y, self._pos.z = p.x, p.y, p.z end
    function rb:getRot() return self._rot end
    ---@param r Quat
    function rb:setRot(r) self._rot = r end
    function rb:getVelocity() return self._vel end
    function rb:getVelocityA() return self._angVel end
    function rb:getScale() return self._scale end
    function rb:getBoundingRadius() return self._radius end
    function rb:toWorldScaled(_) return self._pos end
    return rb --[[@as TestMockBody]]
end

---@class (exact) TestMockWorld
---@field rayCast fun(self: TestMockWorld): { body: RigidBody|nil, posx: number, posy: number, posz: number, normx: number, normy: number, normz: number, t: number }

---@param hitBody RigidBody|nil
---@return TestMockWorld
local function makeWorld(hitBody)
    return {
        rayCast = function()
            if hitBody then
                local p = hitBody:getPos()
                return { body = hitBody, posx = p.x, posy = p.y, posz = p.z, normx = 0, normy = 1, normz = 0, t = 1 }
            end
            return { body = nil, posx = 0, posy = 0, posz = 0, normx = 0, normy = 1, normz = 0, t = 1 }
        end,
    }
end

---@class (exact) SpawnShipOpts
---@field health number|nil
---@field sizeClass string|nil
---@field vx number|nil
---@field vy number|nil
---@field vz number|nil
---@field cooldown number|nil
---@field fireMode integer|nil
---@field targetRange number|nil
---@field aiActive boolean|nil

---@param name string
---@param team string
---@param x number
---@param y number
---@param z number
---@param weapon WeaponDefinition
---@param mountCount integer
---@param opts SpawnShipOpts|nil
---@return Entity, WeaponBattery
local function spawnShip(name, team, x, y, z, weapon, mountCount, opts)
    opts = opts or {}
    local ship = Entity.Create(name,
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(opts.health or 5000),
        ConstructComponents.Targetable(team, opts.sizeClass or "medium"))
    local shipBody = makeBody(x, y, z, opts.vx or 0, opts.vy or 0, opts.vz or 0)
    local rbComp = assert(ship:get(PhysicsComponents.RigidBody))
    rbComp:setRigidBody(shipBody --[[@as RigidBody]])
    local scratchWorldPos = Position(x, y, z)
    ---@param _ RigidBodyComponent
    ---@param localPos Vec3f
    ---@return Position
    rbComp.toWorldScaled = function(_, localPos)
        scratchWorldPos.x = shipBody._pos.x + localPos.x
        scratchWorldPos.y = shipBody._pos.y + localPos.y
        scratchWorldPos.z = shipBody._pos.z + localPos.z
        return scratchWorldPos
    end

    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadout = {}
    for m = 1, mountCount do
        local mountId = "m" .. m
        local tComp = ConstructComponents.Turret(mountId, Position(0, 0, 0), {
            weaponId = weapon.id,
        })
        if opts.cooldown then
            tComp.cooldown = opts.cooldown
        end
        local tBody = makeBody(x, y, z, opts.vx or 0, opts.vy or 0, opts.vz or 0)
        ---@type WeaponMount
        local mount = {
            mountId = mountId,
            entity = ship,
            body = tBody,
            parentBody = shipBody,
            component = tComp,
            localPosition = Vec3f(0, 0, 0),
            localRotation = identityQuat,
            surfaceNormal = Vec3f(0, 1, 0),
        }
        turrets[m] = mount
        turretsById[mountId] = mount
        mountIds[m] = mountId
        loadout[m] = { mountId = mountId, weapon = weapon }
    end

    local control = ConstructComponents.WeaponControl(opts.fireMode or Enums.Weapon.FireMode.Volley, mountIds)
    local targeting = ConstructComponents.Targeting(opts.targetRange or Units.km(60))
    local tracking = ConstructComponents.WeaponTracking({})

    local construction = {
        ship = ship,
        shipHandle = { root = ship, bodyComponent = rbComp },
        shipBody = shipBody,
        shipRadius = 0.05,
        control = control,
        targeting = targeting,
        weaponTrackingComponent = tracking,
        capacitor = nil,
        turrets = turrets,
        turretsById = turretsById,
        mountIds = mountIds,
        defaultWeapon = weapon,
        loadout = loadout,
    }
    local battery = WeaponBattery(construction --[[@as ArmedShipConstruction]], {
        name = name,
        team = team,
        aiActive = opts.aiActive ~= false,
    })
    return ship, battery
end

-- =============================================================================
-- Test 1: Scalar helper parity vs legacy public helpers
-- =============================================================================
print("Test 1: Scalar helper parity vs legacy public helpers")
do
    local ws = WeaponSystem
    local plasma = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))

    -- 1a. applyAccuracyScalar vs applyAccuracy
    local shooterPos = Position(0, 0, 0)
    local targetPoint = Position(3.0, 1.5, 4.0)
    local legacyAcc = ws:applyAccuracy(shooterPos, targetPoint, plasma, 4242)
    local aimX, aimY, aimZ, offX, offY, offZ, angleRight, angleUp = ws:applyAccuracyScalar(
        shooterPos.x, shooterPos.y, shooterPos.z,
        targetPoint.x, targetPoint.y, targetPoint.z,
        plasma, 4242)
    assertNear(aimX, legacyAcc.position.x, 1e-12, "applyAccuracyScalar position.x matches legacy")
    assertNear(aimY, legacyAcc.position.y, 1e-12, "applyAccuracyScalar position.y matches legacy")
    assertNear(aimZ, legacyAcc.position.z, 1e-12, "applyAccuracyScalar position.z matches legacy")
    assertNear(offX, legacyAcc.offset.x, 1e-12, "applyAccuracyScalar offset.x matches legacy")
    assertNear(offY, legacyAcc.offset.y, 1e-12, "applyAccuracyScalar offset.y matches legacy")
    assertNear(offZ, legacyAcc.offset.z, 1e-12, "applyAccuracyScalar offset.z matches legacy")
    assertNear(angleRight, legacyAcc.angles.x, 1e-12, "applyAccuracyScalar angles.x matches legacy")
    assertNear(angleUp, legacyAcc.angles.y, 1e-12, "applyAccuracyScalar angles.y matches legacy")

    -- 1b. aimTurretScalar vs aimTurret
    local compA = ConstructComponents.Turret("mA", Position(0, 0, 0), { weaponId = plasma.id })
    local compB = ConstructComponents.Turret("mB", Position(0, 0, 0), { weaponId = plasma.id })
    local originPos = Position(1.0, 2.0, -3.0)
    local targetPos = Position(5.0, 3.5, 4.0)
    local legacyAim = ws:aimTurret(compA, originPos, targetPos, 1 / 60, plasma, identityQuat, nil)
    local yaw, pitch, ready = ws:aimTurretScalar(
        compB, originPos.x, originPos.y, originPos.z,
        targetPos.x, targetPos.y, targetPos.z,
        1 / 60, plasma, identityQuat, nil)
    assertNear(yaw, legacyAim.yaw, 1e-12, "aimTurretScalar yaw matches legacy")
    assertNear(pitch, legacyAim.pitch, 1e-12, "aimTurretScalar pitch matches legacy")
    assertTrue(ready == legacyAim.ready, "aimTurretScalar ready matches legacy")
    assertNear(compB.aimError, legacyAim.aimError, 1e-12, "aimTurretScalar turret.aimError matches legacy")
    assertTrue(compB.withinAimLimits == legacyAim.withinLimits, "aimTurretScalar withinAimLimits matches legacy")

    -- 1c. BeamAimHelper.updateBasisScalar + computeEndpointScalar vs getBasis + computeEndpoint
    local origin = Position(1.0, 2.0, -3.0)
    local target = Position(6.0, 4.5, 9.0)
    local legacyBasis = BeamAimHelper.getBasis(origin, target, nil)
    local scalarBasis = {
        distance = 0,
        lookX = 0, lookY = 0, lookZ = 1,
        rightX = 1, rightY = 0, rightZ = 0,
        upX = 0, upY = 1, upZ = 0,
    }
    local valid = BeamAimHelper.updateBasisScalar(
        origin.x, origin.y, origin.z, target.x, target.y, target.z, scalarBasis, false)
    assertTrue(valid and legacyBasis ~= nil, "BeamAimHelper scalar basis is valid")
    local legacyBasisChecked = assert(legacyBasis)
    assertNear(scalarBasis.distance, legacyBasisChecked.distance, 1e-12, "BeamAimHelper basis distance matches")
    assertNear(scalarBasis.rightX, legacyBasisChecked.rightX, 1e-12, "BeamAimHelper basis rightX matches")
    assertNear(scalarBasis.upY, legacyBasisChecked.upY, 1e-12, "BeamAimHelper basis upY matches")

    local beamDef = assert(WeaponRegistry:get(Enums.Weapon.Type.Laser))
    local beamEffect = beamDef.effect --[[@as BeamDefinition]]
    local aimAngles = Vec3f(0.012, -0.008, 0)
    local legacyEnd = BeamAimHelper.computeEndpoint(origin, target, beamEffect, 1.23, 0.75, aimAngles, nil)
    local ex, ey, ez = BeamAimHelper.computeEndpointScalar(
        target.x, target.y, target.z, beamEffect, 1.23, 0.75, aimAngles.x, aimAngles.y, scalarBasis, valid)
    assertNear(ex, legacyEnd.x, 1e-12, "BeamAimHelper computeEndpointScalar x matches legacy")
    assertNear(ey, legacyEnd.y, 1e-12, "BeamAimHelper computeEndpointScalar y matches legacy")
    assertNear(ez, legacyEnd.z, 1e-12, "BeamAimHelper computeEndpointScalar z matches legacy")

    -- 1d. WeaponTrackingSystem:solveInterceptScalar vs solveIntercept
    local tracker = WeaponTrackingSystem
    local track = {
        position = Position(5.0, 1.0, 2.0),
        velocity = Vec3f(0.3, -0.1, 0.2),
        acceleration = Vec3f(0, 0, 0),
        angularVelocity = Vec3f(0, 0, 0),
        rotation = identityQuat,
        confidence = 0.9,
        age = 0.5,
        samples = 5,
    } --[[@as ContactTrack]]
    local trackCfg = {
        sampleRate = 12.0,
        velocityResponse = 0.75,
        accelerationResponse = 0.35,
        predictionHorizon = 12.0,
        aimTolerance = 0.05,
        traverseRate = 2.0,
        confidenceFloor = 0.1,
        turnRateFloor = 0.01,
        turnRateLimit = 2.0,
        predictionDamping = 0.2,
    } --[[@as WeaponTrackingConfig]]
    local speed = plasma.effect.speed
    local legacySol = assert(tracker:solveIntercept(
        Position(0, 0, 0), Vec3f(0.05, 0, 0),
        track, Vec3f(0.1, 0.0, -0.05), 1.0, speed, trackCfg, Units.km(60), nil))
    local kind, solT, solX, solY, solZ, solConf = tracker:solveInterceptScalar(
        0, 0, 0, 0.05, 0, 0,
        track, true, 0.1, 0.0, -0.05, 1.0, speed, trackCfg, Units.km(60), 0)
    assertTrue(kind == 1 and legacySol.model == "intercept", "solveInterceptScalar kind matches legacy intercept")
    assertNear(solT, legacySol.time, 1e-12, "solveInterceptScalar time matches legacy")
    assertNear(solX, legacySol.position.x, 1e-12, "solveInterceptScalar position.x matches legacy")
    assertNear(solY, legacySol.position.y, 1e-12, "solveInterceptScalar position.y matches legacy")
    assertNear(solZ, legacySol.position.z, 1e-12, "solveInterceptScalar position.z matches legacy")
    assertNear(solConf, legacySol.confidence, 1e-12, "solveInterceptScalar confidence matches legacy")
end

-- =============================================================================
-- Test 2: ContactIndex candidate selection, ordering, and attackEntity overrides
-- =============================================================================
print("Test 2: ContactIndex candidate selection, ordering, and attackEntity overrides")
do
    Registry:clear()
    local combat = WeaponCombatSystem(makeWorld() --[[@as Physics]])
    local railgun = assert(WeaponRegistry:get(Enums.Weapon.Type.Railgun))
    ---@type Entity[]
    local entities = {}

    local shooter, shooterBat = spawnShip("Shooter", "alpha", 0, 0, 0, railgun, 2, {
        cooldown = 9999,
        targetRange = Units.km(100),
    })
    shooterBat.hostileTeams = { beta = true }
    combat:addBattery(shooterBat)
    entities[#entities + 1] = shooter

    -- Two hostile ships at identical distance (20 km) to test deterministic tie-breaking,
    -- one closer hostile (10 km), one friendly (5 km), one neutral (5 km),
    -- one distant neutral (250 km: in a different cell, within Railgun engagementRange ~351 km),
    -- and one too-far hostile (500 km: beyond engagementRange).
    local tFarA, batFarA = spawnShip("TieA", "beta", Units.km(20), 0, 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tFarB, batFarB = spawnShip("TieB", "beta", -Units.km(20), 0, 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tNear, batNear = spawnShip("Near", "beta", 0, Units.km(10), 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tAlly, batAlly = spawnShip("Ally", "alpha", 0, Units.km(5), 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tNeut, batNeut = spawnShip("Neutral", "neutral", 0, -Units.km(5), 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tOverride, batOverride = spawnShip("Override250km", "neutral", Units.km(250), 0, 0, railgun, 1, { cooldown = 9999, aiActive = false })
    local tTooFar, batTooFar = spawnShip("TooFar500km", "beta", Units.km(500), 0, 0, railgun, 1, { cooldown = 9999, aiActive = false })

    for _, pair in ipairs({
        { tFarA, batFarA }, { tFarB, batFarB }, { tNear, batNear },
        { tAlly, batAlly }, { tNeut, batNeut }, { tOverride, batOverride }, { tTooFar, batTooFar },
    }) do
        combat:addBattery(pair[2])
        entities[#entities + 1] = pair[1]
    end

    combat:preUpdate(1 / 60)

    local candidates = shooterBat.targetCandidates
    assertTrue(#candidates == 3, "selectCandidates excludes friendly, neutral, and out-of-range targets (got " .. #candidates .. ")")
    assertTrue(candidates[1].entity == tNear, "nearest hostile is candidate #1")
    -- Equal-distance ties break deterministically by targetList index order
    local idxA, idxB = 0, 0
    for i = 1, #combat.targetList do
        if combat.targetList[i].entity == tFarA then idxA = i end
        if combat.targetList[i].entity == tFarB then idxB = i end
    end
    local firstTie = (idxA < idxB) and tFarA or tFarB
    local secondTie = (idxA < idxB) and tFarB or tFarA
    assertTrue(candidates[2].entity == firstTie and candidates[3].entity == secondTie,
        "equal-distance ties break deterministically by target index order")

    -- Test attackEntity override on a neutral contact within engagementRange (~351 km)
    shooterBat.attackEntity = tOverride
    combat:preUpdate(1 / 60)
    local withOverride = shooterBat.targetCandidates
    local foundOverride = false
    for i = 1, #withOverride do
        if withOverride[i].entity == tOverride then
            foundOverride = true
        end
    end
    assertTrue(foundOverride, "attackEntity override within engagementRange is included")

    -- Test attackEntity override beyond engagementRange is NOT included
    shooterBat.attackEntity = tTooFar
    combat:preUpdate(1 / 60)
    local withTooFar = shooterBat.targetCandidates
    local foundTooFar = false
    for i = 1, #withTooFar do
        if withTooFar[i].entity == tTooFar then
            foundTooFar = true
        end
    end
    assertTrue(not foundTooFar, "attackEntity override beyond engagementRange is excluded")

    -- Test attackEntities list override
    shooterBat.attackEntity = nil
    shooterBat.attackEntities = { tOverride }
    combat:preUpdate(1 / 60)
    local withListOverride = shooterBat.targetCandidates
    local foundListOverride = false
    for i = 1, #withListOverride do
        if withListOverride[i].entity == tOverride then
            foundListOverride = true
        end
    end
    assertTrue(foundListOverride, "attackEntities override within engagementRange is included")

    combat:clear()
    for _, e in ipairs(entities) do
        if e:isValid() then
            Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
end

-- =============================================================================
-- Test 3: Firing outcomes (projectile + beam) & compatibility shims
-- =============================================================================
print("Test 3: Firing outcomes (projectile + beam) & compatibility shims")
do
    Registry:clear()
    launchedShots = {}
    activeBeams = 0

    local plasma = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    local beam = assert(WeaponRegistry:get(Enums.Weapon.Type.Laser))

    local projShip, projBat = spawnShip("ProjAttacker", "alpha", 0, 0, 0, plasma, 2, {
        cooldown = 0,
        targetRange = Units.km(50),
    })
    local beamShip, beamBat = spawnShip("BeamAttacker", "alpha", 0, Units.km(2), 0, beam, 1, {
        cooldown = 0,
        targetRange = Units.km(50),
    })
    local victim, victimBat = spawnShip("Victim", "beta", 0, 0, -Units.km(15), plasma, 1, {
        cooldown = 9999,
        vx = 0.1,
        aiActive = false,
    })
    local victimBody = victim:get(PhysicsComponents.RigidBody):getRigidBody()
    local combat = WeaponCombatSystem(makeWorld(victimBody) --[[@as Physics]])

    combat:addBattery(projBat)
    combat:addBattery(beamBat)
    combat:addBattery(victimBat)

    -- Step several ticks so turrets align and fire
    for _ = 1, 15 do
        combat:preUpdate(1 / 60)
        combat:update(1 / 60)
        combat:postUpdate(1 / 60)
    end

    assertTrue(#launchedShots > 0, "flat-buffer firing pipeline launches projectile shots (" .. #launchedShots .. ")")
    assertTrue(activeBeams > 0, "flat-buffer firing pipeline emits beam requests (" .. activeBeams .. ")")

    -- Flat trackingBuffers, materializeFireSolution, mountTargetByMount, getMountTarget, turret.fireSolution
    assertTrue(projBat.mountTargetByMount["m1"] ~= nil, "mountTargetByMount compatibility map populated")
    local mtEnt, mtBody = projBat:getMountTarget("m1")
    assertTrue(mtEnt == victim and mtBody == victimBody,
        "getMountTarget returns assigned target entity and body")
    local projBuf = assert(projBat.trackingBuffers)
    assertTrue(projBuf.active and projBuf.hasSolution[1] == 1 and projBuf.targetBody[1] == victimBody,
        "projectile trackingBuffers active with solution and targetBody")
    local projSol = projBat:materializeFireSolution(1)
    assertTrue(projSol ~= nil and projSol.model == "intercept",
        "materializeFireSolution returns valid intercept solution")
    assertTrue(projSol ~= nil and projSol.position ~= nil and projSol.targetPoint ~= nil,
        "materialized projectile solution exposes position and targetPoint")
    local turret1 = projBat.turrets[1].component
    assertTrue(turret1.fireSolution ~= nil and turret1.fireSolution.position ~= nil,
        "turret.fireSolution populated on firing")

    local beamBuf = assert(beamBat.trackingBuffers)
    assertTrue(beamBuf.active and beamBuf.hasSolution[1] == 1 and beamBuf.hasSwayBasis[1] == 1,
        "beam trackingBuffers active with solution and swayBasis")
    local beamSol = beamBat:materializeFireSolution(1)
    assertTrue(beamSol ~= nil
        and beamSol.model == "beam-direct"
        and beamSol.swayBasis ~= nil,
        "materializeFireSolution returns valid beam solution")

    combat:clear()
    for _, e in ipairs({ projShip, beamShip, victim }) do
        if e:isValid() then
            Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
end

-- =============================================================================
-- Test 4: Zero per-mount Lua table allocations on steady-state non-firing ticks
-- =============================================================================
print("Test 4: Zero per-mount Lua table allocations on steady-state non-firing ticks")
do
    Registry:clear()
    local combat = WeaponCombatSystem(makeWorld() --[[@as Physics]])
    local plasma = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    ---@type Entity[]
    local entities = {}

    -- 30 ships (180 mounts) across 6 clusters
    local clusterSpacing = Units.km(800)
    for s = 1, 30 do
        local cluster = math.floor((s - 1) / 5)
        local inCluster = (s - 1) % 5
        local cx = cluster * clusterSpacing + inCluster * Units.km(10)
        local cy = (inCluster % 2) * Units.km(5)
        local cz = ((cluster % 3) - 1) * clusterSpacing
        local team = (inCluster % 2 == 0) and "alpha" or "beta"
        local ship, bat = spawnShip("AllocShip_" .. s, team, cx, cy, cz, plasma, 6, {
            cooldown = 9999,
            targetRange = Units.km(60),
        })
        combat:addBattery(bat)
        entities[#entities + 1] = ship
    end

    for _ = 1, 20 do
        combat:preUpdate(1 / 60)
        combat:update(1 / 60)
    end

    local mirror = combat.contactIndex --[[@as TestContactIndexMirror]]
    mirror.consideredCount = 0
    mirror.queryCount = 0

    -- Disable JIT trace compilation during the measurement window so
    -- collectgarbage("count") measures pure Lua heap allocations (tables,
    -- strings, closures) without LuaJIT GCtrace/IR buffer noise.
    if jit and jit.off then jit.off() end
    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local ticks = 50
    for _ = 1, ticks do
        combat:preUpdate(1 / 60)
        combat:update(1 / 60)
    end
    local memAfter = collectgarbage("count")
    collectgarbage("restart")
    if jit and jit.on then jit.on() end

    local kbPerTick = (memAfter - memBefore) / ticks
    local avgConsidered = mirror.consideredCount / math.max(1, mirror.queryCount)
    assertTrue(kbPerTick < 2.0,
        string.format("steady-state non-firing allocations < 2 KB/tick (got %.3f KB/tick for 180 mounts)", kbPerTick))
    assertTrue(avgConsidered < 30,
        string.format("ContactIndex query scans fewer contacts than total ships (avg %.1f / 30)", avgConsidered))

    combat:clear()
    for _, e in ipairs(entities) do
        if e:isValid() then
            Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
end

print(string.format("\ntest-weapon-combat-flat-buffers: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
