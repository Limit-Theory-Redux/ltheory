--[[----------------------------------------------------------------------------
  test-projectile-pd-pooling: headless LuaJIT regression test suite verifying:
    1. WeaponSystem:resolveWeapon zero-allocation scalar resolution & error parity
    2. Active shot count tracking and refreshContacts idle skip + stale clearing
       + ZERO_VEL fallback when RigidBody lacks getVelocity
    3. Zero steady-state Lua heap allocations in refreshContacts,
       refreshPointDefense, runPointDefense, and hasIncomingGuided
    4. Edge cases:
       - Toggling groupDisabled on flak mounts
       - Destroying a defender ship mid-battle
       - Swapping a mount weapon on a WeaponBattery
       - Untargeted guided shots (PD interception + hasIncomingGuided)
       - Self-fired and dissipating guided shots ignored by hasIncomingGuided
       - Clearing ProjectileSystem between scenes

  Usage:
      luajit tools/tests/test-projectile-pd-pooling.lua
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-projectile%-pd%-pooling%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

HeadlessEnv.setGlobal("insert", table.insert)
HeadlessEnv.setGlobal("remove", table.remove)
rawset(table, "unpack", table.unpack or rawget(_G, "unpack"))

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

---@class (exact) TestPdShotSlot
---@field x number
---@field y number
---@field z number
---@field vx number
---@field vy number
---@field vz number
---@field life number
---@field flown number
---@field active boolean

local addContactCalls = 0
local clearContactsCalls = 0

---@return ShotField
local function createMockShotField()
    local nextSlot = 0
    ---@type table<integer, TestPdShotSlot>
    local slots = {}
    local field = {}

    function field:clearContacts()
        clearContactsCalls = clearContactsCalls + 1
    end

    function field:addContact()
        addContactCalls = addContactCalls + 1
    end

    function field:setGuidance() end
    function field:step() return 0 end

    ---@param x number
    ---@param y number
    ---@param z number
    ---@param vx number
    ---@param vy number
    ---@param vz number
    ---@param life number
    ---@return integer
    function field:add(x, y, z, vx, vy, vz, life)
        nextSlot = nextSlot + 1
        local s = slots[nextSlot]
        if not s then
            s = { x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, life = life, flown = 0, active = true }
            slots[nextSlot] = s
        else
            s.x, s.y, s.z = x, y, z
            s.vx, s.vy, s.vz = vx, vy, vz
            s.life, s.flown, s.active = life, 0, true
        end
        return nextSlot
    end

    ---@param slot integer
    function field:remove(slot)
        local s = slots[slot]
        if s then s.active = false end
    end

    ---@param slot integer
    ---@param out Position
    function field:getPos(slot, out)
        local s = slots[slot]
        if s and s.active then
            out.x, out.y, out.z = s.x, s.y, s.z
        end
    end

    ---@param slot integer
    ---@param x number
    ---@param y number
    ---@param z number
    function field:setPos(slot, x, y, z)
        local s = slots[slot]
        if s then s.x, s.y, s.z = x, y, z end
    end

    ---@param slot integer
    ---@param out Vec3f
    function field:getVelocity(slot, out)
        local s = slots[slot]
        if s and s.active then
            out.x, out.y, out.z = s.vx, s.vy, s.vz
        end
    end

    ---@param slot integer
    ---@return number
    function field:getFlown(slot)
        local s = slots[slot]
        return s and s.flown or 0
    end

    return field --[[@as ShotField]]
end

HeadlessEnv.setGlobal("ShotField", {
    Create = createMockShotField,
})

HeadlessEnv.setPreload("Modules.Rendering.Managers.LightManager", function()
    return { setSourceLights = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ImpactEffectEntity", function()
    return function(serial, cfg)
        return { serial = serial, cfg = cfg, isValid = function() return true end }
    end
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function() return { isValid = function() return false end } end
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ExplosionEffectEntity", function()
    return function() return { isValid = function() return false end } end
end)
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
HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
    return { report = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.TurretHitModel", function()
    return { roll = function() return true, 1.0 end }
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
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")

local passed, failed = 0, 0
---@param cond boolean|nil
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

---@class (exact) TestPdBody : RigidBody
---@field _pos Position
---@field _rot Quat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number

---@param x number
---@param y number
---@param z number
---@param omitGetVelocity? boolean
---@return TestPdBody
local function makeBody(x, y, z, omitGetVelocity)
    local rb = {
        _pos = Position(x, y, z),
        _rot = identityQuat,
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = 0.1,
    }
    function rb:getPos() return self._pos end
    ---@param p Position
    function rb:setPos(p) self._pos.x, self._pos.y, self._pos.z = p.x, p.y, p.z end
    function rb:getRot() return self._rot end
    ---@param r Quat
    function rb:setRot(r) self._rot = r end
    if not omitGetVelocity then
        function rb:getVelocity() return self._vel end
    end
    function rb:getVelocityA() return self._angVel end
    function rb:getScale() return self._scale end
    function rb:getBoundingRadius() return self._radius end
    function rb:toWorldScaled(_) return self._pos end
    return rb --[[@as TestPdBody]]
end

---@param name string
---@param x number
---@param y number
---@param z number
---@param weaponDefs WeaponDefinition[]
---@param omitGetVelocity? boolean
---@return WeaponBattery, Entity
local function makeArmedShip(name, x, y, z, weaponDefs, omitGetVelocity)
    local ship = Entity.Create(name,
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(5000),
        ConstructComponents.Targetable("alpha", "large"))
    local shipBody = makeBody(x, y, z, omitGetVelocity)
    local rbComp = assert(ship:get(PhysicsComponents.RigidBody))
    rbComp:setRigidBody(shipBody --[[@as RigidBody]])

    ---@type WeaponMount[]
    local turrets = {}
    ---@type table<string, WeaponMount>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type { mountId: string, weapon: WeaponDefinition }[]
    local loadout = {}
    for m = 1, #weaponDefs do
        local mountId = "m" .. m
        local w = weaponDefs[m]
        local tComp = ConstructComponents.Turret(mountId, Position(0, 0, 0), {
            weaponId = w.id,
        })
        local tBody = makeBody(x, y, z)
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
        loadout[m] = { mountId = mountId, weapon = w }
    end

    local construction = {
        ship = ship,
        shipHandle = { root = ship, bodyComponent = rbComp },
        shipBody = shipBody,
        shipRadius = 0.1,
        control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds),
        targeting = ConstructComponents.Targeting(Units.km(60)),
        weaponTrackingComponent = ConstructComponents.WeaponTracking({}),
        capacitor = nil,
        turrets = turrets,
        turretsById = turretsById,
        mountIds = mountIds,
        defaultWeapon = weaponDefs[1],
        loadout = loadout,
    }
    local battery = WeaponBattery(construction --[[@as ArmedShipConstruction]], {
        name = name .. "_bat",
        team = "alpha",
        aiActive = true,
    })
    return battery, ship
end

local flakDef = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))
local plasmaDef = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
local torpId = Enums.Weapon.Type.MissileTorpedo
local plasmaId = Enums.Weapon.Type.Plasma

--------------------------------------------------------------------------------
-- Test 1: WeaponSystem:resolveWeapon zero allocations & error message parity
--------------------------------------------------------------------------------
print("Test 1: WeaponSystem:resolveWeapon zero allocations & error parity")
do
    local turret = { weaponId = flakDef.id }
    ---@param n integer
    local function runResolve(n)
        for _ = 1, n do
            local w = WeaponSystem:resolveWeapon(turret)
            assert(w == flakDef)
        end
    end
    runResolve(200)
    -- JIT off while measuring: a trace compiled mid-window is a GC object
    -- too, and whether one lands there varies run to run
    if jit then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    runResolve(1000)
    local memAfter = collectgarbage("count")
    collectgarbage("restart")
    if jit then jit.on() end
    check(memAfter - memBefore == 0,
        string.format("WeaponSystem:resolveWeapon allocates 0 KB over 1000 calls (got %.3f KB)", memAfter - memBefore))

    local ok1, err1 = pcall(WeaponSystem.resolveWeapon, WeaponSystem, { weaponId = 999999 })
    check(not ok1 and tostring(err1):find("unregistered weapon: 999999", 1, true) ~= nil,
        "resolveWeapon preserves unregistered weaponId error message")

    local ok2, err2 = pcall(WeaponSystem.resolveWeapon, WeaponSystem, {
        weaponRef = { canonicalKey = "proc:missing:weapon" },
    })
    check(not ok2 and tostring(err2):find("unregistered procedural weapon: proc:missing:weapon", 1, true) ~= nil,
        "resolveWeapon preserves unregistered procedural weaponRef error message")

    local ok3, err3 = pcall(WeaponSystem.resolveWeapon, WeaponSystem, {})
    check(not ok3 and tostring(err3):find("exactly one weaponId or weaponRef", 1, true) ~= nil,
        "resolveWeapon rejects empty weapon identity")
end

--------------------------------------------------------------------------------
-- Test 2: Zero steady-state allocations for refreshContacts, refreshPointDefense,
--         runPointDefense, and hasIncomingGuided
--------------------------------------------------------------------------------
print("Test 2: Zero steady-state allocations")
do
    ProjectileSystem:clear()
    Registry:clear()

    local defBat1, defShip1 = makeArmedShip("AllocDef1", 0, 0, 0, { flakDef, flakDef, plasmaDef }, true)
    local defBat2, defShip2 = makeArmedShip("AllocDef2", 10, 0, 0, { flakDef, plasmaDef })
    local attBat, attShip = makeArmedShip("AllocAtt", 20, 0, 0, { plasmaDef })
    local batteries = { defBat1, defBat2, attBat }

    -- 2a. Idle tick (0 active shots): refreshContacts skips scan & allocates 0 KB
    ---@param n integer
    local function runIdleTicks(n)
        for _ = 1, n do
            ProjectileSystem:refreshContacts(batteries)
            ProjectileSystem:runPointDefense(1 / 60)
            ProjectileSystem:hasIncomingGuided(defShip1, 4.0)
        end
    end
    runIdleTicks(100)
    addContactCalls = 0
    -- JIT off while measuring: a trace compiled mid-window is a GC object
    -- too, and whether one lands there varies run to run
    if jit then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local idleBefore = collectgarbage("count")
    runIdleTicks(200)
    local idleAfter = collectgarbage("count")
    collectgarbage("restart")
    if jit then jit.on() end
    check(addContactCalls == 0, "refreshContacts skips contact collection when activeShotCount == 0")
    check(idleAfter - idleBefore == 0,
        string.format("idle refreshContacts + runPointDefense + hasIncomingGuided allocates 0 KB (got %.3f KB)",
            idleAfter - idleBefore))

    -- 2b. Active combat steady-state: zero allocations in refreshPointDefense,
    --     runPointDefense, hasIncomingGuided, and refreshContacts (with non-allocating view)
    local torp = ProjectileSystem:newShot({
        source = attShip,
        sourceShip = attShip,
        targetEntity = defShip1,
        position = Position(3.5, 0, 0), -- inside 4.0 GU chaff check, outside 2.8 GU flak envelope
        velocity = Vec3f(-0.5, 0, 0),
        damage = 374,
        lifetime = 60,
        weaponId = torpId,
    })
    local plasma = ProjectileSystem:newShot({
        source = attShip,
        sourceShip = attShip,
        targetEntity = defShip2,
        position = Position(12, 0, 0),
        velocity = Vec3f(-1, 0, 0),
        damage = 50,
        lifetime = 60,
        weaponId = plasmaId,
    })
    ProjectileSystem:launch(attBat, torp)
    ProjectileSystem:launch(attBat, plasma)
    check(ProjectileSystem.activeShotCount == 2, "activeShotCount tracks launched shots (2)")
    check(ProjectileSystem.guidedShotCount == 1, "guidedShotCount tracks only guided shots (1)")

    -- Verify refreshContacts works with body lacking getVelocity (uses ZERO_VEL)
    addContactCalls = 0
    local contacts = ProjectileSystem:refreshContacts(batteries)
    check(#contacts == 3 and addContactCalls == 3,
        "refreshContacts populates contacts for all 3 ships including body without getVelocity")

    -- Swap in a zero-allocation iterator wrapper for Registry:view to isolate ProjectileSystem allocations
    local origView = Registry.view
    local iterEntities = { defShip1, defShip2, attShip }
    local iterTargetables = {
        assert(defShip1:get(ConstructComponents.Targetable)),
        assert(defShip2:get(ConstructComponents.Targetable)),
        assert(attShip:get(ConstructComponents.Targetable)),
    }
    local iterIdx = 0
    local function staticNext()
        iterIdx = iterIdx + 1
        local e = iterEntities[iterIdx]
        if e then
            return e, iterTargetables[iterIdx]
        end
        return nil
    end
    rawset(Registry, "view", function()
        iterIdx = 0
        return staticNext
    end)

    ---@param n integer
    local function runActiveTicks(n)
        for _ = 1, n do
            ProjectileSystem:refreshContacts(batteries)
            ProjectileSystem:runPointDefense(1 / 60)
            assert(ProjectileSystem:hasIncomingGuided(defShip1, 4.0) == true)
            assert(ProjectileSystem:hasIncomingGuided(defShip2, 4.0) == false)
        end
    end

    runActiveTicks(300)

    -- JIT off while measuring: a trace compiled mid-window is a GC object
    -- too, and whether one lands there varies run to run
    if jit then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local activeBefore = collectgarbage("count")
    runActiveTicks(200)
    local activeAfter = collectgarbage("count")
    collectgarbage("restart")
    if jit then jit.on() end
    rawset(Registry, "view", origView)

    check(activeAfter - activeBefore == 0,
        string.format("active steady-state refreshContacts + refreshPointDefense + runPointDefense + hasIncomingGuided allocates 0 KB (got %.3f KB)",
            activeAfter - activeBefore))

    -- Releasing all shots clears stale contacts in place on next idle refreshContacts
    ProjectileSystem:release(torp)
    ProjectileSystem:release(plasma)
    check(ProjectileSystem.activeShotCount == 0 and ProjectileSystem.guidedShotCount == 0,
        "releasing all shots resets activeShotCount and guidedShotCount to 0")
    clearContactsCalls = 0
    local idleContacts = ProjectileSystem:refreshContacts(batteries)
    check(#idleContacts == 0 and next(ProjectileSystem.contactById) == nil and clearContactsCalls >= 1,
        "idle refreshContacts clears stale contacts and contactById in place")

    ProjectileSystem:clear()
    for _, e in ipairs({ defShip1, defShip2, attShip }) do
        Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- Test 3: Edge cases (groupDisabled, defender death, weapon swap, untargeted
--         guided shots, self-shot/dissipating filtering, scene clear)
--------------------------------------------------------------------------------
print("Test 3: Edge cases")
do
    ProjectileSystem:clear()
    Registry:clear()

    local origRandom = math.random
    rawset(math, "random", function() return 0.10 end) -- guarantee intercept when ready

    local defBat, defShip = makeArmedShip("EdgeDef", 2.0, 0, 0, { flakDef, flakDef })
    local attBat, attShip = makeArmedShip("EdgeAtt", 0, 0, 0, { plasmaDef })
    local batteries = { defBat, attBat }

    -- 3a. Toggling groupDisabled on flak mounts
    ProjectileSystem:refreshPointDefense(batteries)
    local defKey = math.floor(tonumber(defShip.id) or 0)
    check(ProjectileSystem.pdDefenderCount == 1 and ProjectileSystem.pdDefenders[defKey].mountCount == 2,
        "defender initially has 2 active flak mounts")

    defBat.turrets[1].component.groupDisabled = true
    ProjectileSystem:refreshPointDefense(batteries)
    check(ProjectileSystem.pdDefenders[defKey].mountCount == 1,
        "disabling 1 flak mount updates mountCount to 1")

    defBat.turrets[2].component.groupDisabled = true
    ProjectileSystem:refreshPointDefense(batteries)
    check(ProjectileSystem.pdDefenderCount == 0 and ProjectileSystem.pdDefenders[defKey] == nil
        and ProjectileSystem.pdCooldowns[defKey] == nil,
        "disabling all flak mounts prunes defender and its cooldowns")

    defBat.turrets[1].component.groupDisabled = false
    ProjectileSystem:refreshPointDefense(batteries)
    check(ProjectileSystem.pdDefenderCount == 1 and ProjectileSystem.pdDefenders[defKey].mountCount == 1,
        "re-enabling a flak mount restores defender")

    -- 3b. Swapping a mount weapon (Flak -> Plasma removes defender; Plasma -> Flak restores)
    defBat.turrets[1].component.weaponId = plasmaDef.id
    ProjectileSystem:refreshPointDefense(batteries)
    check(ProjectileSystem.pdDefenderCount == 0,
        "swapping flak mount to plasma removes ship from point-defense index")

    defBat.turrets[1].component.weaponId = flakDef.id
    ProjectileSystem:refreshPointDefense(batteries)
    check(ProjectileSystem.pdDefenderCount == 1,
        "swapping plasma mount back to flak restores ship to point-defense index")

    -- 3c. Untargeted guided shots: detected by hasIncomingGuided and intercepted by PD
    local untargetedTorp = ProjectileSystem:newShot({
        source = attShip,
        sourceShip = attShip,
        targetEntity = nil,
        position = Position(1.0, 0, 0), -- 1.0 GU from defShip (within 2.8 GU PD & 4.0 GU chaff)
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = torpId,
    })
    ProjectileSystem:launch(attBat, untargetedTorp)
    ProjectileSystem:refreshContacts(batteries)
    check(#ProjectileSystem.untargetedGuided == 1,
        "untargeted guided shot is indexed in untargetedGuided bucket")
    check(ProjectileSystem:hasIncomingGuided(defShip, 3.0) == true,
        "hasIncomingGuided detects untargeted guided shot within range")
    check(ProjectileSystem:hasIncomingGuided(attShip, 3.0) == false,
        "hasIncomingGuided ignores untargeted guided shot fired by sourceShip itself")

    local interceptedUntargeted = ProjectileSystem:runPointDefense(0.05)
    check(interceptedUntargeted == 1 and untargetedTorp.slot == nil and #ProjectileSystem.untargetedGuided == 0,
        "flak PD intercepts untargeted guided shot and removes it from untargetedGuided")

    -- 3d. Dissipating guided shot is ignored by hasIncomingGuided
    local dissTorp = ProjectileSystem:newShot({
        source = attShip,
        sourceShip = attShip,
        targetEntity = defShip,
        position = Position(1.2, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = torpId,
    })
    ProjectileSystem:launch(attBat, dissTorp)
    dissTorp.dissipating = true
    check(ProjectileSystem:hasIncomingGuided(defShip, 3.0) == false,
        "hasIncomingGuided ignores dissipating guided shot")
    ProjectileSystem:release(dissTorp)

    -- 3e. Destroying a defender ship mid-battle prunes it and prevents interception
    assert(defShip:get(CoreComponents.Health)):setCurrentHealth(0)
    local postDeathTorp = ProjectileSystem:newShot({
        source = attShip,
        sourceShip = attShip,
        targetEntity = defShip,
        position = Position(1.5, 0, 0),
        velocity = Vec3f(1, 0, 0),
        damage = 374,
        lifetime = 5.0,
        weaponId = torpId,
    })
    ProjectileSystem:launch(attBat, postDeathTorp)
    ProjectileSystem:refreshContacts(batteries)
    check(ProjectileSystem.pdDefenderCount == 0 and ProjectileSystem.pdDefenders[defKey] == nil,
        "destroyed defender ship is pruned during refreshPointDefense")
    local interceptedDead = ProjectileSystem:runPointDefense(ProjectileSystem.PD_CONFIG.cooldown)
    check(interceptedDead == 0 and postDeathTorp.slot ~= nil,
        "destroyed defender ship does not intercept incoming torpedoes")

    -- 3f. Clearing ProjectileSystem between scenes resets all state cleanly
    ProjectileSystem:clear()
    check(ProjectileSystem.activeShotCount == 0
        and ProjectileSystem.guidedShotCount == 0
        and #ProjectileSystem.guidedShots == 0
        and #ProjectileSystem.untargetedGuided == 0
        and next(ProjectileSystem.guidedByTarget) == nil
        and #ProjectileSystem.contacts == 0
        and next(ProjectileSystem.contactById) == nil
        and ProjectileSystem.pdDefenderCount == 0
        and next(ProjectileSystem.pdDefenders) == nil
        and next(ProjectileSystem.pdCooldowns) == nil,
        "ProjectileSystem:clear() resets all shot, contact, guided-index, and PD tables cleanly")

    rawset(math, "random", origRandom)
    for _, e in ipairs({ defShip, attShip }) do
        Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- Test 4: a Gargoyle at rest shoots down what is fired at its friends
--------------------------------------------------------------------------------
print("Test 4: Gargoyle on watch")
do
    ProjectileSystem:clear()
    Registry:clear()
    local Factions = require("Modules.NPC.Factions")
    local origRandom = math.random
    rawset(math, "random", function() return 0.80 end) -- more than plain flak manages

    local guardBat, guard = makeArmedShip("Guard", 0, 0, 0, { flakDef })
    local friendBat, friend = makeArmedShip("Friend", 3.5, 0, 0, { flakDef })
    local foeBat, foe = makeArmedShip("Foe", 8, 0, 0, { plasmaDef })
    for entity, team in pairs({ [guard] = Factions.Security, [friend] = Factions.Security, [foe] = Factions.Pirate }) do
        assert(entity:get(ConstructComponents.Targetable)):setTeam(team)
    end
    local loadout = assert(guard:add(ConstructComponents.Loadout(0, 0, 0)))
    local batteries = { guardBat, friendBat, foeBat }

    --- One missile from `from` at `to`, passing 40 km from the guard: whether it is shot down.
    ---@param from Entity
    ---@param battery WeaponBattery
    ---@param to Entity
    ---@return boolean
    local function shotDown(from, battery, to)
        ProjectileSystem:clear()
        local torp = ProjectileSystem:newShot({ source = from, sourceShip = from, targetEntity = to,
            position = Position(4, 0, 0), velocity = Vec3f(-1, 0, 0), damage = 374, lifetime = 5.0, weaponId = torpId })
        ProjectileSystem:launch(battery, torp)
        ProjectileSystem:refreshContacts(batteries)
        ProjectileSystem:refreshPointDefense(batteries)
        return ProjectileSystem:runPointDefense(0.05) == 1
    end
    check(not shotDown(foe, foeBat, friend), "a plain ship leaves it to the friend's own flak, which misses")
    loadout:setStats({ screen = 1 })
    check(shotDown(foe, foeBat, friend), "a Gargoyle at rest shoots it down from 40 km")
    check(not shotDown(friend, friendBat, foe), "but not a friend's own missile")
    local v = assert(assert(guard:get(PhysicsComponents.RigidBody)):getRigidBody()):getVelocity()
    v.x = 0.5
    check(not shotDown(foe, foeBat, friend), "nor anything while it is moving")

    ProjectileSystem:clear()
    rawset(math, "random", origRandom)
    for _, e in ipairs({ guard, friend, foe }) do
        Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

print(string.format("\ntest-projectile-pd-pooling: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
