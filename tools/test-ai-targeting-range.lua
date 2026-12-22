--[[----------------------------------------------------------------------------
  test-ai-targeting-range: headless LuaJIT test verifying AI targeting range
  derivation from battery loadout and Loadout weaponRange scaling:

    1. All base weapon classes, Mk II variants, and faction variants have an AI
       targeting range >= LoadoutRangePolicy.preferredOrbitRange.
    2. A standoff Railgun NPC orbiting at 92.0 km acquires its target in
       AIWeaponSystem:update, holds the trigger, and fires shots.
    3. A mixed-loadout battery (Flak Cannon in slot 1, Assault Railgun in
       slot 2) acquires a target at 90.0 km and fires the Railgun while
       holding fire on the Flak Cannon.
    4. A ship with a Loadout weaponRange bonus (> 1.0) acquires and fires at
       targets within its scaled range (both flat-buffer and legacy paths) and
       rejects targets beyond scaled range.
    5. An explicit state.aiConfig.targetRange override still restricts target
       acquisition when provided.

  Run: luajit tools/test-ai-targeting-range.lua
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]test%-ai%-targeting%-range%.lua$") or "."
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
    if not r.reseed then rawset(r, "reseed", function() end) end
    if not r.rewind then rawset(r, "rewind", function() end) end
    return r
end)

-- Minimal Vec3 / Position / Quat / RigidBody / Intercept shims for headless combat
---@class RangeTestVec3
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
---@param o RangeTestVec3
---@return number
function VecMT:dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
---@param o RangeTestVec3
---@return RangeTestVec3
function VecMT:cross(o)
    return setmetatable({
        x = self.y * o.z - self.z * o.y,
        y = self.z * o.x - self.x * o.z,
        z = self.x * o.y - self.y * o.x,
    }, VecMT)
end
---@param o RangeTestVec3
---@return RangeTestVec3
function VecMT:__add(o) return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) end
---@param o RangeTestVec3
---@return RangeTestVec3
function VecMT:__sub(o) return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) end
---@param s number
---@return RangeTestVec3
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

---@class RangeTestQuat
---@field x number
---@field y number
---@field z number
---@field w number
local QuatMT = {}
QuatMT.__index = QuatMT
---@param o RangeTestQuat
---@return RangeTestQuat
function QuatMT:__mul(o)
    return setmetatable({
        x = self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
        y = self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
        z = self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
        w = self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    }, QuatMT)
end
---@param v RangeTestVec3
---@return Vec3f
function QuatMT:mulV(v) return Vec3f(v.x, v.y, v.z) end
function QuatMT:getForward() return Vec3f(0, 0, 1) end
function QuatMT:getUp() return Vec3f(0, 1, 0) end
function QuatMT:getRight() return Vec3f(1, 0, 0) end
function QuatMT:inverse() return setmetatable({ x = -self.x, y = -self.y, z = -self.z, w = self.w }, QuatMT) end

HeadlessEnv.setGlobal("Quat", {
    Identity = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
    FromLookUp = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
    FromAxisAngle = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
    FromEuler = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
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

---@class RangeTestRigidBody
---@field _pos Position
---@field _rot RangeTestQuat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number
---@field setKinematic fun(self: RangeTestRigidBody, v: boolean)
---@field setCollidable fun(self: RangeTestRigidBody, v: boolean)
---@field setPos fun(self: RangeTestRigidBody, p: Position)
---@field getPos fun(self: RangeTestRigidBody): Position
---@field setRot fun(self: RangeTestRigidBody, r: RangeTestQuat)
---@field getRot fun(self: RangeTestRigidBody): RangeTestQuat
---@field setScale fun(self: RangeTestRigidBody, s: number)
---@field getScale fun(self: RangeTestRigidBody): number
---@field getVelocity fun(self: RangeTestRigidBody): Vec3f
---@field getVelocityA fun(self: RangeTestRigidBody): Vec3f
---@field getAngularVelocity fun(self: RangeTestRigidBody): Vec3f
---@field getBoundingRadius fun(self: RangeTestRigidBody): number
---@field toWorldScaled fun(self: RangeTestRigidBody, p: Position|Vec3f): Position

---@param pos Position|nil
---@param radius number|nil
---@return RangeTestRigidBody
local function makeRigidBody(pos, radius)
    ---@type RangeTestRigidBody
    local rb = {
        _pos = pos or Position(0, 0, 0),
        _rot = Quat.Identity() --[[@as RangeTestQuat]],
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = radius or 0.05,
        setKinematic = function() end,
        setCollidable = function() end,
        ---@param p Position
        setPos = function(self, p) self._pos = Position(p.x, p.y, p.z) end,
        getPos = function(self) return Position(self._pos.x, self._pos.y, self._pos.z) end,
        setRot = function(self, r) self._rot = r end,
        getRot = function(self) return self._rot end,
        setScale = function(self, s) self._scale = s end,
        getScale = function(self) return self._scale end,
        getVelocity = function(self) return self._vel end,
        getVelocityA = function(self) return self._angVel end,
        getAngularVelocity = function(self) return self._angVel end,
        getBoundingRadius = function(self) return self._radius * self._scale end,
        ---@param p Position|Vec3f
        ---@return Position
        toWorldScaled = function(self, p)
            return Position(
                self._pos.x + p.x * self._scale,
                self._pos.y + p.y * self._scale,
                self._pos.z + p.z * self._scale)
        end,
    }
    return rb
end

HeadlessEnv.setGlobal("RigidBody", {
    CreateBox = function() return makeRigidBody(Position(0, 0, 0), 0.01) end,
})

---@param _px number
---@param _py number
---@param _pz number
---@param _vx number
---@param _vy number
---@param _vz number
---@param _ax number
---@param _ay number
---@param _az number
---@param _conf number
---@param cx number
---@param cy number
---@param cz number
---@param mx number
---@param my number
---@param mz number
---@param _dt number
---@param _vr number
---@param _ar number
---@param _sr number
---@param _trf number
---@param _trl number
---@param _pd number
---@param out table<integer, number>
---@param _outLen integer
local function mockStepTrack(
    _px, _py, _pz, _vx, _vy, _vz, _ax, _ay, _az, _conf,
    cx, cy, cz, mx, my, mz,
    _dt, _vr, _ar, _sr, _trf, _trl, _pd, out, _outLen)
    out[0], out[1], out[2] = cx, cy, cz
    out[3], out[4], out[5] = mx, my, mz
    out[6], out[7], out[8] = 0, 0, 0
    out[9] = 1.0
end

---@param sx number
---@param sy number
---@param sz number
---@param _svx number
---@param _svy number
---@param _svz number
---@param tx number
---@param ty number
---@param tz number
---@param _tvx number
---@param _tvy number
---@param _tvz number
---@param _tax number
---@param _tay number
---@param _taz number
---@param _ox number
---@param _oy number
---@param _oz number
---@param _wx number
---@param _wy number
---@param _wz number
---@param speed number
---@param _horizon number
---@param maxRange number
---@param _trf number
---@param _trl number
---@param _pd number
---@param _warm number
---@param out table<integer, number>
---@param _outLen integer
---@return integer
local function mockSolveIntercept(
    sx, sy, sz, _svx, _svy, _svz,
    tx, ty, tz, _tvx, _tvy, _tvz, _tax, _tay, _taz, _ox, _oy, _oz, _wx, _wy, _wz,
    speed, _horizon, maxRange, _trf, _trl, _pd, _warm, out, _outLen)
    local dx, dy, dz = tx - sx, ty - sy, tz - sz
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if maxRange and maxRange > 0 and dist > maxRange then
        return 0
    end
    local t = (speed and speed > 0) and (dist / speed) or 0
    out[0] = t
    out[1], out[2], out[3] = tx, ty, tz
    out[4] = t
    return 1
end

HeadlessEnv.setGlobal("Intercept", {
    StepTrack = mockStepTrack,
    Solve = mockSolveIntercept,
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
HeadlessEnv.setPreload("Shared.Gen.Models.WeaponModels", function()
    return { getTurretMeshes = function() return {}, nil end }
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
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local AIWeaponSystem = require("Modules.Constructs.Systems.AIWeaponSystem")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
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

---@type { hitTargetBody: RangeTestRigidBody|nil, addRigidBody: fun(), removeRigidBody: fun(), rayCast: fun(self: { hitTargetBody: RangeTestRigidBody|nil }): { body: RangeTestRigidBody|nil, posx: number, posy: number, posz: number, normx: number, normy: number, normz: number, t: number } }
local mockWorld = {
    hitTargetBody = nil,
    addRigidBody = function() end,
    removeRigidBody = function() end,
    rayCast = function(self)
        return {
            body = self.hitTargetBody,
            posx = 0, posy = 0, posz = 0,
            normx = 0, normy = 1, normz = 0,
            t = 1,
        }
    end,
}

---@param weaponIds integer[]
---@param opts { pos?: Position, team?: string, aiConfig?: WeaponAIConfig, weaponRangeBonus?: number }|nil
---@return WeaponBattery, Entity
local function buildBattery(weaponIds, opts)
    opts = opts or {}
    local shipPos = opts.pos or Position(0, 0, 0)
    local ship = Entity.Create("TestShip",
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(1000),
        ConstructComponents.Targetable(opts.team or "blue", "large"))
    if opts.weaponRangeBonus then
        local loadout = ConstructComponents.Loadout()
        loadout:setStats({ weaponRange = opts.weaponRangeBonus })
        ship:add(loadout)
    end
    local shipRb = makeRigidBody(shipPos, 0.05)
    local shipRbCmp = assert(ship:get(PhysicsComponents.RigidBody))
    shipRbCmp:setRigidBody(shipRb --[[@as RigidBody]])
    ---@param p Position
    shipRbCmp.toWorldScaled = function(_, p) return shipRb:toWorldScaled(p) end

    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadoutEntries = {}
    local defaultWeapon = assert(WeaponRegistry:get(weaponIds[1]))

    for i, wid in ipairs(weaponIds) do
        local mountId = "mount_" .. tostring(i)
        local weapon = assert(WeaponRegistry:get(wid))
        local tEnt = Entity.Create("TestTurret_" .. tostring(i))
        local tCmp = ConstructComponents.Turret(mountId, Position(0, 0, 0), {
            weaponId = wid,
            traverseRate = math.rad(720),
            yawMin = -math.pi,
            yawMax = math.pi,
            pitchMin = -math.pi * 0.5,
            pitchMax = math.pi * 0.5,
        })
        tEnt:add(tCmp)
        local tRb = makeRigidBody(shipPos, 0.01)
        ---@type WeaponMount
        local mount = {
            mountId = mountId,
            entity = tEnt,
            component = tCmp,
            body = tRb --[[@as RigidBody]],
            localPosition = Vec3f(0, 0, 0),
            localRotation = Quat.Identity(),
            surfaceNormal = Vec3f(0, 1, 0),
        }
        turrets[i] = mount
        turretsById[mountId] = mount
        mountIds[i] = mountId
        loadoutEntries[i] = { mountId = mountId, weapon = weapon }
    end

    local control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds)
    local targeting = ConstructComponents.Targeting(Units.km(50))
    local trackingCmp = ConstructComponents.WeaponTracking()
    local capacitor = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "laser", groupId = Enums.Weapon.CapacitorGroup.Laser, maxCharge = 500, charge = 500, chargeRate = 100 },
            { id = "plasma", groupId = Enums.Weapon.CapacitorGroup.Plasma, maxCharge = 500, charge = 500, chargeRate = 100 },
        },
    })

    local construction = {
        ship = ship,
        shipHandle = { bodyComponent = shipRbCmp },
        shipBody = shipRb,
        shipRadius = 0.05,
        control = control,
        targeting = targeting,
        weaponTrackingComponent = trackingCmp,
        capacitor = capacitor,
        turrets = turrets,
        turretsById = turretsById,
        mountIds = mountIds,
        loadout = loadoutEntries,
        defaultWeapon = defaultWeapon,
    }

    local battery = WeaponBattery(construction --[[@as ArmedShipConstruction]], {
        name = "TestBattery",
        team = opts.team or "blue",
        aiActive = true,
        aiConfig = opts.aiConfig,
    })
    return battery, ship
end

---@param pos Position
---@param team string|nil
---@param sizeClass string|nil
---@return Entity, RangeTestRigidBody
local function spawnTarget(pos, team, sizeClass)
    local target = Entity.Create("TestTarget",
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(1000),
        ConstructComponents.Targetable(team or "red", sizeClass or "large"))
    local rb = makeRigidBody(pos, 0.05)
    target:get(PhysicsComponents.RigidBody):setRigidBody(rb --[[@as RigidBody]])
    return target, rb
end

--------------------------------------------------------------------------------
-- Test 1: All base weapon classes, Mk II variants, and faction variants have
--         AI targeting range >= LoadoutRangePolicy.preferredOrbitRange
--------------------------------------------------------------------------------
print("Test 1: All registered weapons have AI targeting range >= preferredOrbitRange")
do
    local checkedCount = 0
    local allMeetOrbit = true
    local noStaleDefTargetRange = true
    for _, wid in pairs(Enums.Weapon.Type) do
        local weapon = WeaponRegistry:get(wid)
        if weapon then
            checkedCount = checkedCount + 1
            if weapon.ai and weapon.ai.targetRange ~= nil then
                noStaleDefTargetRange = false
                io.stderr:write(string.format("  stale ai.targetRange on %s: %s\n", weapon.name, tostring(weapon.ai.targetRange)))
            end
            local battery, ship = buildBattery({ wid })
            local aiCfg = AIWeaponSystem:getWeaponAIConfig(battery)
            local prefOrbit = LoadoutRangePolicy.preferredOrbitRange({ weapon }, 1.0)
            if not aiCfg.targetRange or not prefOrbit or aiCfg.targetRange < prefOrbit then
                allMeetOrbit = false
                io.stderr:write(string.format(
                    "  DEAD ZONE on %s: aiRange=%.2f km < orbit=%.2f km\n",
                    weapon.name,
                    Units.toKm(aiCfg.targetRange or 0),
                    Units.toKm(prefOrbit or 0)))
            end
            battery:destroy()
            Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
    check(checkedCount >= 20, string.format("audited %d registered weapon definitions (base + Mk II + faction)", checkedCount))
    check(allMeetOrbit, "all weapon classes, Mk II, and faction variants have AI targetRange >= preferredOrbitRange")
    check(noStaleDefTargetRange, "no WeaponDefs entry carries stale hardcoded ai.targetRange")
end

--------------------------------------------------------------------------------
-- Test 2: Standoff Railgun NPC orbiting at 92.0 km acquires & fires
--------------------------------------------------------------------------------
print("Test 2: Standoff Railgun NPC at 92.0 km acquires target, holds trigger, and fires")
do
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = buildBattery({ Enums.Weapon.Type.Railgun })
    combat:addBattery(battery)

    local target, targetRb = spawnTarget(Position(Units.km(92.0), 0, 0), "red", "large")
    mockWorld.hitTargetBody = targetRb

    local fired = false
    for _ = 1, 20 do
        combat:preUpdate(0.1)
        combat:update(0.1)
        if #battery.projectiles > 0 then
            fired = true
            break
        end
        combat:postUpdate(0.1)
    end

    check(battery.weaponTargetEntity == target, "Railgun battery acquired target at 92.0 km")
    check(battery.control.triggerHeld == true, "AIWeaponSystem held trigger at 92.0 km")
    check(fired, "Railgun fired projectiles at 92.0 km standoff orbit")

    combat:clear()
    Registry:destroyEntity(target, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- Test 3: Mixed battery (Flak in slot 1, Railgun in slot 2) at 90.0 km
--------------------------------------------------------------------------------
print("Test 3: Mixed battery (Flak slot 1 + Railgun slot 2) at 90.0 km")
do
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = buildBattery({ Enums.Weapon.Type.FlakCannon, Enums.Weapon.Type.Railgun })
    combat:addBattery(battery)

    local target, targetRb = spawnTarget(Position(Units.km(90.0), 0, 0), "red", "large")
    mockWorld.hitTargetBody = targetRb

    local flakShots = 0
    local railShots = 0
    for _ = 1, 20 do
        combat:preUpdate(0.1)
        combat:update(0.1)
        for _, proj in ipairs(battery.projectiles) do
            if proj.mountId == "mount_1" then flakShots = flakShots + 1 end
            if proj.mountId == "mount_2" then railShots = railShots + 1 end
        end
        if railShots > 0 then break end
        combat:postUpdate(0.1)
    end

    check(battery.weaponTargetEntity == target, "mixed battery acquired target at 90.0 km despite Flak in slot 1")
    check(battery.control.triggerHeld == true, "mixed battery held trigger at 90.0 km")
    check(battery.turrets[1].component.inRange == false, "Flak Cannon (slot 1, 48 km) reports inRange = false at 90.0 km")
    check(battery.turrets[2].component.inRange == true, "Assault Railgun (slot 2, 135 km) reports inRange = true at 90.0 km")
    check(railShots > 0, "Assault Railgun (slot 2) fired shots at 90.0 km")
    check(flakShots == 0, "Flak Cannon (slot 1) held fire at 90.0 km")

    combat:clear()
    Registry:destroyEntity(target, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- Test 4: Ship with weaponRange loadout bonus (> 1.0) acquires & fires in scaled range
--------------------------------------------------------------------------------
print("Test 4: Loadout weaponRange bonus scales AI targeting and per-mount firing range")
do
    -- FlakCannon base range = 48 km; with weaponRange = 1.35 -> scaled range = 64.8 km.
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = buildBattery({ Enums.Weapon.Type.FlakCannon }, { weaponRangeBonus = 1.35 })
    combat:addBattery(battery)

    local target, targetRb = spawnTarget(Position(Units.km(60.0), 0, 0), "red", "small")
    mockWorld.hitTargetBody = targetRb

    local fired = false
    for _ = 1, 20 do
        combat:preUpdate(0.1)
        combat:update(0.1)
        if #battery.projectiles > 0 then
            fired = true
            break
        end
        combat:postUpdate(0.1)
    end

    check(battery.weaponTargetEntity == target, "boosted Flak battery acquired target at 60.0 km (> 48 km base, <= 64.8 km scaled)")
    check(battery.turrets[1].component.inRange == true, "boosted Flak turret reports inRange = true at 60.0 km (flat-buffer path)")
    check(fired, "boosted Flak turret fired at 60.0 km")

    -- Verify legacy (non-buffer) updateFromTracking path also applies weaponRange scaling
    local savedBuffers = battery.trackingBuffers
    battery.trackingBuffers = nil
    battery.turrets[1].component.cooldown = 0
    local flakWeapon = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))
    local aimPos = Position(Units.km(60.0), 0, 0)
    battery.trackingByMount = {
        mount_1 = {
            weapon = flakWeapon,
            solution = {
                position = aimPos,
                time = 1.0,
                aimOffset = Vec3f(0, 0, 0),
                aimAngles = Vec3f(0, 0, 0),
                targetPoint = aimPos,
                swayPhase = 0,
                confidence = 1.0,
                model = "intercept",
            },
            aimPosition = aimPos,
            targetPoint = aimPos,
            sourcePosition = Position(0, 0, 0),
            aim = {
                yaw = 0,
                pitch = 0,
                desiredYaw = 0,
                desiredPitch = 0,
                rawDesiredYaw = 0,
                rawDesiredPitch = 0,
                aimError = 0,
                withinLimits = true,
                ready = true,
            },
            targetBody = targetRb --[[@as RigidBody]],
        },
    }
    WeaponSystem:updateFromTracking(battery)
    check(battery.turrets[1].component.inRange == true, "boosted Flak turret reports inRange = true at 60.0 km (legacy path)")
    battery.trackingBuffers = savedBuffers

    -- Target beyond scaled range (70.0 km > 64.8 km) must NOT be acquired
    targetRb:setPos(Position(Units.km(70.0), 0, 0))
    combat:preUpdate(0.1)
    combat:update(0.1)
    check(battery.weaponTargetEntity == nil, "boosted Flak battery does not acquire target at 70.0 km (> 64.8 km scaled)")
    check(battery.control.triggerHeld == false, "boosted Flak battery releases trigger beyond scaled range")

    combat:clear()
    Registry:destroyEntity(target, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- Test 5: Explicit state.aiConfig.targetRange override still restricts acquisition
--------------------------------------------------------------------------------
print("Test 5: Explicit state.aiConfig.targetRange override restricts target acquisition")
do
    local combat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local battery, ship = buildBattery(
        { Enums.Weapon.Type.Railgun },
        { aiConfig = { targetRange = Units.km(30.0) }, weaponRangeBonus = 1.35 })
    combat:addBattery(battery)

    local target, targetRb = spawnTarget(Position(Units.km(50.0), 0, 0), "red", "large")
    mockWorld.hitTargetBody = targetRb

    combat:preUpdate(0.1)
    combat:update(0.1)
    check(battery.weaponTargetEntity == nil, "explicit aiConfig.targetRange (30 km) blocks target at 50 km")
    check(battery.control.triggerHeld == false, "trigger stays released when target is outside explicit aiConfig.targetRange")

    targetRb:setPos(Position(Units.km(25.0), 0, 0))
    combat:preUpdate(0.1)
    combat:update(0.1)
    check(battery.weaponTargetEntity == target, "explicit aiConfig.targetRange (30 km) allows target at 25 km")
    check(battery.control.triggerHeld == true, "trigger held when target enters explicit aiConfig.targetRange")

    combat:clear()
    Registry:destroyEntity(target, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

print(string.format("\ntest-ai-targeting-range: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
