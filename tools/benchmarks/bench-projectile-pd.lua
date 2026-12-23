--[[----------------------------------------------------------------------------
  bench-projectile-pd: repeatable headless LuaJIT benchmark for ProjectileSystem
  measuring per-tick Lua heap allocations (collectgarbage("count") delta) and
  wall time across idle, non-guided fleet, and heavy guided-ordnance scenes.

  Usage:
      luajit tools/benchmarks/bench-projectile-pd.lua
      luajit tools/benchmarks/bench-projectile-pd.lua --ticks 200
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]benchmarks[/\\]bench%-projectile%-pd%.lua$") or "."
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

-- Non-allocating mock ShotField mirroring engine ShotField FFI surface
---@class (exact) BenchShotSlot
---@field x number
---@field y number
---@field z number
---@field vx number
---@field vy number
---@field vz number
---@field life number
---@field flown number
---@field active boolean

---@return ShotField
local function createMockShotField()
    local nextSlot = 0
    ---@type table<integer, BenchShotSlot>
    local slots = {}
    local field = {}

    function field:clearContacts() end
    function field:addContact() end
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
    return function() return { isValid = function() return false end } end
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
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")

---@class (exact) BenchPdBody : RigidBody
---@field _pos Position
---@field _rot Quat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number

---@param x number
---@param y number
---@param z number
---@return BenchPdBody
local function makeBody(x, y, z)
    local rb = {
        _pos = Position(x, y, z),
        _rot = identityQuat,
        _vel = Vec3f(0.01, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = 0.08,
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
    return rb --[[@as BenchPdBody]]
end

---@class (exact) BenchPdSceneSpec
---@field name string
---@field shipCount integer
---@field defenderCount integer
---@field mountsPerDefender integer
---@field heavyNpcCount integer
---@field nonGuidedShots integer
---@field guidedShots integer

---@class (exact) BenchPdResult
---@field name string
---@field ticks integer
---@field kbPerTick number
---@field msPerTick number
---@field incomingHits integer

---@param spec BenchPdSceneSpec
---@param ticks integer
---@return BenchPdResult
local function runScene(spec, ticks)
    ProjectileSystem:clear()
    Registry:clear()

    local flakWeapon = assert(WeaponRegistry:get(Enums.Weapon.Type.FlakCannon))
    local plasmaWeapon = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    local torpId = Enums.Weapon.Type.MissileTorpedo
    local plasmaId = Enums.Weapon.Type.Plasma

    ---@type Entity[]
    local entities = {}
    ---@type WeaponBattery[]
    local batteries = {}
    ---@type Entity[]
    local heavyNpcs = {}

    for s = 1, spec.shipCount do
        local angle = (s / spec.shipCount) * math.pi * 2
        local dist = Units.km(15 + (s % 5) * 4)
        local sx = math.cos(angle) * dist
        local sy = ((s % 3) - 1) * Units.km(2)
        local sz = math.sin(angle) * dist
        local team = (s % 2 == 0) and "alpha" or "beta"

        local ship = Entity.Create("BenchShip_" .. s,
            PhysicsComponents.RigidBody(),
            CoreComponents.Health(5000),
            ConstructComponents.Targetable(team, "large"))
        local shipBody = makeBody(sx, sy, sz)
        local rbComp = assert(ship:get(PhysicsComponents.RigidBody))
        rbComp:setRigidBody(shipBody --[[@as RigidBody]])
        entities[s] = ship

        if s <= spec.heavyNpcCount then
            heavyNpcs[#heavyNpcs + 1] = ship
        end

        if s <= spec.defenderCount then
            ---@type WeaponMount[]
            local turrets = {}
            ---@type table<string, WeaponMount>
            local turretsById = {}
            ---@type string[]
            local mountIds = {}
            ---@type { mountId: string, weapon: WeaponDefinition }[]
            local loadout = {}
            for m = 1, spec.mountsPerDefender do
                local mountId = "m" .. m
                local w = (m <= 2) and flakWeapon or plasmaWeapon
                local tComp = ConstructComponents.Turret(mountId, Position(0, 0, 0), {
                    weaponId = w.id,
                })
                local tBody = makeBody(sx, sy, sz)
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
                shipRadius = 0.08,
                control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds),
                targeting = ConstructComponents.Targeting(Units.km(60)),
                weaponTrackingComponent = ConstructComponents.WeaponTracking({}),
                capacitor = nil,
                turrets = turrets,
                turretsById = turretsById,
                mountIds = mountIds,
                defaultWeapon = flakWeapon,
                loadout = loadout,
            }
            batteries[#batteries + 1] = WeaponBattery(construction --[[@as ArmedShipConstruction]], {
                name = "BenchBattery_" .. s,
                team = team,
                aiActive = true,
            })
        end
    end

    local shooterBattery = batteries[1]
    for i = 1, spec.nonGuidedShots do
        local src = entities[((i - 1) % spec.shipCount) + 1]
        local tgt = entities[(i % spec.shipCount) + 1]
        local shot = ProjectileSystem:newShot({
            source = src,
            sourceShip = src,
            targetEntity = tgt,
            position = Position(10 + i * 0.01, 0, 0),
            velocity = Vec3f(1, 0, 0),
            damage = 50,
            lifetime = 60,
            weaponId = plasmaId,
        })
        ProjectileSystem:launch(shooterBattery, shot)
    end

    for i = 1, spec.guidedShots do
        local tgtIdx = ((i - 1) % spec.defenderCount) + 1
        local srcIdx = (tgtIdx % spec.shipCount) + 1
        local src = entities[srcIdx]
        local tgt = entities[tgtIdx]
        local tgtBody = assert(tgt:get(PhysicsComponents.RigidBody)):getRigidBody()
        local tPos = tgtBody:getPos()
        -- Place guided shots 3.5 GU away: within heavy NPC 4.0 GU chaff check,
        -- just outside 2.8 GU flak envelope so steady-state ticks exercise full PD scans.
        local shot = ProjectileSystem:newShot({
            source = src,
            sourceShip = src,
            targetEntity = tgt,
            position = Position(tPos.x + 3.5, tPos.y, tPos.z),
            velocity = Vec3f(-0.5, 0, 0),
            damage = 374,
            lifetime = 60,
            weaponId = torpId,
        })
        ProjectileSystem:launch(shooterBattery, shot)
    end

    local dt = 1 / 60
    ---@param n integer
    ---@return integer
    local function stepTicks(n)
        local hits = 0
        for _ = 1, n do
            ProjectileSystem:refreshContacts(batteries)
            ProjectileSystem:runPointDefense(dt)
            for j = 1, #heavyNpcs do
                if ProjectileSystem:hasIncomingGuided(heavyNpcs[j], 4.0) then
                    hits = hits + 1
                end
            end
        end
        return hits
    end

    -- Warmup (caches, pools, JIT traces)
    stepTicks(100)

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    local incomingHits = stepTicks(ticks)
    local elapsed = os.clock() - t0
    local memAfter = collectgarbage("count")
    collectgarbage("restart")

    ProjectileSystem:clear()
    for i = 1, #entities do
        if entities[i]:isValid() then
            Registry:destroyEntity(entities[i], Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end

    return {
        name = spec.name,
        ticks = ticks,
        kbPerTick = (memAfter - memBefore) / ticks,
        msPerTick = (elapsed / ticks) * 1000,
        incomingHits = incomingHits,
    }
end

---@type integer
local ticks = 200
for i = 1, #arg do
    if arg[i] == "--ticks" and arg[i + 1] then
        local parsed = tonumber(arg[i + 1])
        if parsed then ticks = math.floor(parsed) end
    end
end

---@type BenchPdSceneSpec[]
local scenes = {
    {
        name = "idle (0 shots, 60 ships, 20 flak, 20 heavy NPCs)",
        shipCount = 60,
        defenderCount = 20,
        mountsPerDefender = 4,
        heavyNpcCount = 20,
        nonGuidedShots = 0,
        guidedShots = 0,
    },
    {
        name = "non-guided fleet (120 shots, 0 guided)",
        shipCount = 60,
        defenderCount = 20,
        mountsPerDefender = 4,
        heavyNpcCount = 20,
        nonGuidedShots = 120,
        guidedShots = 0,
    },
    {
        name = "heavy guided-ordnance (120 non-guided + 40 guided)",
        shipCount = 60,
        defenderCount = 20,
        mountsPerDefender = 4,
        heavyNpcCount = 20,
        nonGuidedShots = 120,
        guidedShots = 40,
    },
}

print(string.format("ProjectileSystem & Point-Defense Headless Benchmark (%d ticks/scene)", ticks))
print("-------------------------------------------------------------------------------")
for i = 1, #scenes do
    local r = runScene(scenes[i], ticks)
    print(string.format(
        "%-52s | %7.3f KB/tick | %7.4f ms/tick | chaff=%d",
        r.name, r.kbPerTick, r.msPerTick, r.incomingHits))
end
