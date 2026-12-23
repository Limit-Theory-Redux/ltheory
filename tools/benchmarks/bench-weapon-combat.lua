--[[----------------------------------------------------------------------------
  bench-weapon-combat: repeatable headless LuaJIT benchmark for WeaponCombatSystem
  measuring per-tick Lua heap allocations (collectgarbage("count") delta) and
  preUpdate + update wall time on 25-ship and 100-ship scenes.

  Usage:
      luajit tools/benchmarks/bench-weapon-combat.lua
      luajit tools/benchmarks/bench-weapon-combat.lua --ticks 200
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]benchmarks[/\\]bench%-weapon%-combat%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

-- Patch RNG to support rewind/reseed (needed by WeaponTrackingSystem / Ballistics)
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

-- Faithful pure-Lua mirror of engine/lib/phx/src/physics/contact_index.rs
-- (reuses cell storage and found buffers to mirror Rust ContactIndex behavior)
---@class ContactIndexMirrorBucket
---@field n integer
---@field [integer] integer

---@class (exact) ContactIndexMirror : ContactIndex
---@field cell number
---@field count integer
---@field px number[]
---@field py number[]
---@field pz number[]
---@field ids integer[]
---@field grid table<integer, ContactIndexMirrorBucket>
---@field usedKeys integer[]
---@field usedKeyCount integer
---@field foundIds integer[]
---@field foundDist number[]
---@field foundCount integer
---@field consideredCount integer
---@field queryCount integer

---@return ContactIndexMirror
local function createContactIndexMirror()
    ---@type number[]
    local pxArr = {}
    ---@type number[]
    local pyArr = {}
    ---@type number[]
    local pzArr = {}
    ---@type integer[]
    local idsArr = {}
    ---@type table<integer, ContactIndexMirrorBucket>
    local gridMap = {}
    ---@type integer[]
    local usedKeysArr = {}
    ---@type integer[]
    local foundIdsArr = {}
    ---@type number[]
    local foundDistArr = {}
    ---@type ContactIndexMirror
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
            ---@type ContactIndexMirrorBucket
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

        -- Insertion sort by (distance, id) — deterministic, zero allocations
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
        out[9] = 1.0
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
        local speed = select(22, ...) --[[@as number|nil]]
        local dx, dy, dz = tx - sx, ty - sy, tz - sz
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local t = (speed and speed > 0) and (dist / speed) or 0
        out[0] = t
        out[1], out[2], out[3] = tx, ty, tz
        out[4] = t
        return 1
    end,
})

-- Preload minimal engine/render stubs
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
        launch = function() end,
        forget = function() end,
        refreshContacts = function() end,
        step = function() end,
        update = function() end,
        publishLights = function() end,
        clear = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.BeamSystem", function()
    return { update = function() end }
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
    return { Render = Render }
end)

-- Load real game definitions & ECS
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
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")

-- Non-allocating mock RigidBody (reuses internal Position/Vec3f/Quat so benchmark
-- measures WeaponCombatSystem allocations rather than mock body getters)
---@class (exact) BenchMockBody : RigidBody
---@field _pos Position
---@field _rot Quat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number

---@param x number
---@param y number
---@param z number
---@return BenchMockBody
local function makeBody(x, y, z)
    local pos = Position(x, y, z)
    local vel = Vec3f(0.01, 0, 0)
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
    return rb --[[@as BenchMockBody]]
end

local function makeWorld()
    local noHit = { body = nil, posx = 0, posy = 0, posz = 0, normx = 0, normy = 1, normz = 0, t = 1 }
    return {
        rayCast = function() return noHit end,
    }
end

---@class (exact) BenchSceneResult
---@field shipCount integer
---@field mountsPerShip integer
---@field ticks integer
---@field kbPerTick number
---@field msPerTick number
---@field avgConsidered number

---@param shipCount integer
---@param mountsPerShip integer
---@param ticks integer
---@return BenchSceneResult
local function runScene(shipCount, mountsPerShip, ticks)
    -- Clean slate
    Registry:clear()
    local world = makeWorld()
    local combat = WeaponCombatSystem(world --[[@as Physics]])
    local weapon = assert(WeaponRegistry:get(Enums.Weapon.Type.Plasma))
    ---@type Entity[]
    local entities = {}

    -- Place ships in clusters of 5 separated by 800 km (80 GU), well beyond
    -- engagementRange (~94 km = 9.4 GU), so each ship has ~4 local opponents
    -- while total system ships scale from 25 to 100.
    local clusterSize = 5
    local clusterSpacing = Units.km(800)

    for s = 1, shipCount do
        local cluster = math.floor((s - 1) / clusterSize)
        local inCluster = (s - 1) % clusterSize
        local cx = cluster * clusterSpacing + inCluster * Units.km(10)
        local cy = (inCluster % 2) * Units.km(5)
        local cz = ((cluster % 3) - 1) * clusterSpacing
        local team = (inCluster % 2 == 0) and "alpha" or "beta"

        local ship = Entity.Create("Ship_" .. s,
            PhysicsComponents.RigidBody(),
            CoreComponents.Health(5000),
            ConstructComponents.Targetable(team, "medium"))
        local shipBody = makeBody(cx, cy, cz)
        local rbComp = assert(ship:get(PhysicsComponents.RigidBody))
        rbComp:setRigidBody(shipBody --[[@as RigidBody]])
        -- Non-allocating toWorldScaled on body component
        local scratchWorldPos = Position(cx, cy, cz)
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
        for m = 1, mountsPerShip do
            local mountId = "m" .. m
            local tComp = ConstructComponents.Turret(mountId, Position(0, 0, 0), {
                weaponId = weapon.id,
            })
            -- Keep cooldown high so benchmark measures steady-state non-firing tracking ticks
            tComp.cooldown = 9999
            local tBody = makeBody(cx, cy, cz)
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

        local control = ConstructComponents.WeaponControl(Enums.Weapon.FireMode.Volley, mountIds)
        local targeting = ConstructComponents.Targeting(Units.km(60))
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
            name = "Ship_" .. s,
            team = team,
            aiActive = true,
        })
        combat:addBattery(battery)
        entities[#entities + 1] = ship
    end

    local dt = 1 / 60

    -- Warmup (resolves shapes, tracks, JIT traces)
    for _ = 1, 20 do
        combat:preUpdate(dt)
        combat:update(dt)
    end

    local mirror = combat.contactIndex --[[@as ContactIndexMirror|nil]]
    if mirror then
        mirror.consideredCount = 0
        mirror.queryCount = 0
    end

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local t0 = os.clock()

    for _ = 1, ticks do
        combat:preUpdate(dt)
        combat:update(dt)
    end

    local elapsed = os.clock() - t0
    local memAfter = collectgarbage("count")
    collectgarbage("restart")

    local kbPerTick = (memAfter - memBefore) / ticks
    local msPerTick = (elapsed / ticks) * 1000
    local avgConsidered = 0
    if mirror and mirror.queryCount > 0 then
        avgConsidered = mirror.consideredCount / mirror.queryCount
    end

    combat:clear()
    for _, e in ipairs(entities) do
        if e:isValid() then
            Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end

    return {
        shipCount = shipCount,
        mountsPerShip = mountsPerShip,
        ticks = ticks,
        kbPerTick = kbPerTick,
        msPerTick = msPerTick,
        avgConsidered = avgConsidered,
    }
end

---@type integer
local ticks = 100
for i = 1, #arg do
    if arg[i] == "--ticks" and arg[i + 1] then
        local parsed = tonumber(arg[i + 1])
        if parsed then ticks = math.floor(parsed) end
    end
end

print("WeaponCombatSystem Headless Benchmark (non-firing steady-state ticks)")
print("---------------------------------------------------------------------")
for _, shipCount in ipairs({ 25, 100 }) do
    local r = runScene(shipCount, 6, ticks)
    print(string.format(
        "%3d ships (%3d mounts, %d ticks): %.3f KB/tick | %.3f ms/tick | avg contacts/query: %.1f",
        r.shipCount, r.shipCount * r.mountsPerShip, r.ticks,
        r.kbPerTick, r.msPerTick, r.avgConsidered))
end
