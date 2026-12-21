--[[----------------------------------------------------------------------------
  test-station-weapon-battery: headless LuaJIT test verifying:
    1. SpaceStationEntity attaches Constructs.Targetable and turretHardpoints.
    2. Meridian:spawnStations attaches a WeaponBattery per spawned station via
       WeaponCombatSystem:addBattery, sets team & hostileTeams from Polities,
       and scales turret count by stationArchetype and systemHostility.
    3. Hostile Targetable ships near a station trigger target acquisition,
       turret tracking, and weapon firing through WeaponCombatSystem.
    4. WeaponCombatSystem:clear() cleans up all station batteries cleanly.
------------------------------------------------------------------------------]]

local ffi = require("ffi")
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]test%-station%-weapon%-battery%.lua$") or "."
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

local nameCount = 0
package.loaded["Core.ECS.Words"] = { getCoolName = function()
    nameCount = nameCount + 1
    return "System " .. nameCount
end }
package.loaded["Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator"] = {
    ---@param rng HeadlessRNG
    ---@param _ integer|nil
    ---@param radius number
    ---@return { x: number, y: number, z: number }
    universePosition = function(rng, _, radius)
        local d = rng:getDir3()
        local r = radius * rng:getUniform() ^ (1 / 3)
        return { x = d.x * r, y = d.y * r, z = d.z * r }
    end,
}

-- Vector / Position / Quat / RigidBody shims for headless WeaponCombatSystem
---@class MockVec3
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
---@param o MockVec3
---@return number
function VecMT:dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
---@param o MockVec3
---@return MockVec3
function VecMT:cross(o)
    return setmetatable({
        x = self.y * o.z - self.z * o.y,
        y = self.z * o.x - self.x * o.z,
        z = self.x * o.y - self.y * o.x,
    }, VecMT)
end
---@param o MockVec3
---@return MockVec3
function VecMT:__add(o) return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) end
---@param o MockVec3
---@return MockVec3
function VecMT:__sub(o) return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) end
---@param s number
---@return MockVec3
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

---@class MockQuat
---@field x number
---@field y number
---@field z number
---@field w number
local QuatMT = {}
QuatMT.__index = QuatMT
---@param o MockQuat
---@return MockQuat
function QuatMT:__mul(o)
    return setmetatable({
        x = self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
        y = self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
        z = self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
        w = self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    }, QuatMT)
end
---@param v MockVec3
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

---@param pos? Position|MockVec3
---@param radius? number
---@return table<string, unknown>
local function makeRigidBody(pos, radius)
    local rb = {
        _pos = pos or Position(0, 0, 0),
        _rot = Quat.Identity(),
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = radius or 0.1,
        _kinematic = true,
        _collidable = true,
    }
    function rb:setKinematic(v) self._kinematic = v end
    function rb:setCollidable(v) self._collidable = v end
    ---@param p Position|MockVec3
    function rb:setPos(p) self._pos = Position(p.x, p.y, p.z) end
    function rb:getPos() return Position(self._pos.x, self._pos.y, self._pos.z) end
    function rb:setRot(r) self._rot = r end
    function rb:getRot() return self._rot end
    function rb:setScale(s) self._scale = s end
    function rb:getScale() return self._scale end
    function rb:getVelocity() return self._vel end
    function rb:getVelocityA() return self._angVel end
    function rb:getAngularVelocity() return self._angVel end
    function rb:getBoundingRadius() return self._radius * self._scale end
    ---@param p Position|MockVec3
    ---@return Position
    function rb:toWorldScaled(p)
        return Position(
            self._pos.x + p.x * self._scale,
            self._pos.y + p.y * self._scale,
            self._pos.z + p.z * self._scale)
    end
    return rb
end

HeadlessEnv.setGlobal("RigidBody", {
    CreateBox = function() return makeRigidBody(Position(0, 0, 0), 0.01) end,
})

-- Intercept FFI shim for WeaponTrackingSystem
HeadlessEnv.setGlobal("Intercept", {
    StepTrack = function(...)
        local n = select("#", ...)
        ---@type table<integer, number>
        local out = select(n - 1, ...)
        ---@type number
        local cx = select(11, ...)
        ---@type number
        local cy = select(12, ...)
        ---@type number
        local cz = select(13, ...)
        ---@type number
        local mx = select(14, ...)
        ---@type number
        local my = select(15, ...)
        ---@type number
        local mz = select(16, ...)
        out[0], out[1], out[2] = cx, cy, cz
        out[3], out[4], out[5] = mx, my, mz
        out[6], out[7], out[8] = 0, 0, 0
        out[9] = 1.0
    end,
    Solve = function(...)
        local n = select("#", ...)
        ---@type table<integer, number>
        local out = select(n - 1, ...)
        ---@type number
        local sx = select(1, ...)
        ---@type number
        local sy = select(2, ...)
        ---@type number
        local sz = select(3, ...)
        ---@type number
        local tx = select(7, ...)
        ---@type number
        local ty = select(8, ...)
        ---@type number
        local tz = select(9, ...)
        ---@type number|nil
        local speed = select(16, ...)
        local dx, dy, dz = tx - sx, ty - sy, tz - sz
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local t = (speed and speed > 0) and (dist / speed) or 0
        out[0] = t
        out[1], out[2], out[3] = tx, ty, tz
        out[4] = t
        return true
    end,
})

-- Preload minimal engine/render stubs so WeaponCombatSystem & WorldAndScene run headless
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return {
        playWeaponFire = function() end,
        playExplosion = function() end,
        playImpact = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return { getEye = function() return Position(0, 0, 0) end }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraImpulse", function()
    return { emit = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Effects.Pulse", function()
    return {
        new = function() return {} end,
        Render = function() end,
    }
end)
HeadlessEnv.setPreload("Shared.Gen.Models.WeaponModels", function()
    return { getTurretMeshes = function() return {}, nil end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function()
        return { isValid = function() return true end }
    end
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ExplosionEffectEntity", function()
    return function()
        return { isValid = function() return true end }
    end
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
    return { report = function() end }
end)

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local EconomyComponents = require("Modules.Economy.Components")
local SpaceStationEntity = require("Modules.Constructs.Entities.SpaceStationEntity")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local Units = require("Shared.Units")
local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")

-- Load weapon definitions into WeaponRegistry
rawset(Config, "weapons", Config.weapons or {})
require("Config.Weapons.WeaponConfig")
require("Shared.Definitions.WeaponDefs")

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

-- Mock physics world (clear LOS)
local mockWorld = {
    bodies = {} --[[@as table<RigidBody, boolean>]],
    hitTargetBody = nil --[[@as RigidBody|nil]],
}
---@param rb RigidBody
function mockWorld:addRigidBody(rb) self.bodies[rb] = true end
---@param rb RigidBody
function mockWorld:removeRigidBody(rb) self.bodies[rb] = nil end
---@return { body: RigidBody|nil, posx: number, posy: number, posz: number, normx: number, normy: number, normz: number, t: number }
function mockWorld:rayCast()
    return {
        body = self.hitTargetBody,
        posx = 0, posy = 0, posz = 0,
        normx = 0, normy = 1, normz = 0,
        t = 1,
    }
end

--------------------------------------------------------------------------------
-- 1. SpaceStationEntity has Targetable and turretHardpoints
--------------------------------------------------------------------------------
print("Test 1: SpaceStationEntity components and hardpoints")
do
    local st = SpaceStationEntity(1234, {}, nil)
    local targetable = st:get(ConstructComponents.Targetable)
    check(targetable ~= nil, "SpaceStationEntity has Targetable component")
    assert(targetable)
    check(targetable:getTeam() == "neutral", "default station team is neutral")
    check(targetable:getSizeClass() == "capital", "default station sizeClass is capital")
    check(type(st.turretHardpoints) == "table" and #st.turretHardpoints >= 4,
        string.format("SpaceStationEntity defines %d turret hardpoints", #(st.turretHardpoints or {})))
    Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 2. Meridian:spawnStations registers WeaponBattery per station, scales turrets
--    by archetype & hostility, engages hostile ship, and clears cleanly
--------------------------------------------------------------------------------
print("Test 2: Meridian:spawnStations battery attachment, combat firing, and cleanup")
do
    local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
    local galaxy = GalaxyGenerator:generate(77, { position = Position(0, 0, 0), name = "Home" }, ScaleConfig.universe, Config.game.galaxy)
    Polities:generate(galaxy, 77, 1, 1)

    -- Attach WorldAndScene methods onto a mock Meridian class
    local MockMeridian = {}
    local mockDeps = {
        Registry = Registry,
        CoreComponents = CoreComponents,
        PhysicsComponents = PhysicsComponents,
        ConstructComponents = ConstructComponents,
        EconomyComponents = EconomyComponents,
        Polities = Polities,
        Factions = Factions,
        WeaponBattery = WeaponBattery,
        StationGenerator = {
            ---@param _ table<string, function>
            ---@param seed integer
            ---@param cfg { archetype?: string, position?: Position, scale?: number }
            ---@return Entity
            createStation = function(_, seed, cfg)
                local st = SpaceStationEntity(seed, {}, nil)
                st.stationArchetype = cfg.archetype
                local rb = makeRigidBody(cfg.position, 9.5)
                rb:setScale(cfg.scale or 0.01)
                local rbCmp = assert(st:get(PhysicsComponents.RigidBody))
                rbCmp:setRigidBody(rb --[[@as RigidBody]])
                rbCmp.toWorldScaled = function(_, p) return rb:toWorldScaled(p --[[@as Position]]) end
                rbCmp.getRadius = function() return rb:getBoundingRadius() end
                return st
            end,
        },
        StationNames = {
            forStation = function(_, idx) return "Station " .. tostring(idx) end,
        },
        LunarOps = { at = function() return nil end },
        ProductionSystem = {
            standingCrew = function() return 3 end,
            assign = function() end,
        },
        StationTradeSystem = { stock = function() end },
        PlayerStations = { inSystem = function() return {} end },
    }
    local attachWorldAndScene = require("States.App.Meridian.WorldAndScene")
    attachWorldAndScene(MockMeridian --[[@as Meridian]], mockDeps)

    local function makePlanet(pos)
        local e = Entity.Create("PlanetEntity")
        ---@param cmp Component
        ---@return { getPos: fun(): Vec3d, getScale: fun(): number }|nil
        e.get = function(_, cmp)
            if cmp == PhysicsComponents.Transform then
                return {
                    getPos = function() return pos end,
                    getScale = function() return 1.0 end,
                }
            end
            return nil
        end
        return e
    end

    local weaponCombat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local sysId = 1
    local owner = assert(Polities:ownerOf(sysId))
    local hostilityLevel = 1

    ---@class TestStationWithBattery : Entity
    ---@field weaponBattery WeaponBattery

    local game = setmetatable({
        cfg = { maxStations = 4, stationOrbitMult = 2.0, stationScale = 0.01 },
        galaxy = galaxy,
        currentSystemId = sysId,
        seed = 77,
        rng = RNG.Create(77),
        world = mockWorld,
        weaponCombat = weaponCombat,
        stations = {} --[[@as TestStationWithBattery[] ]],
        planets = {
            makePlanet(Position(0, 0, 0)),
            makePlanet(Position(50, 0, 0)),
            makePlanet(Position(100, 0, 0)),
            makePlanet(Position(150, 0, 0)),
        },
        labeledEntities = {},
        recordMoons = function() end,
        currentHostility = function() return nil, hostilityLevel end,
        systemOreIds = function() return {} end,
        systemHasHideout = function() return true end,
    }, { __index = MockMeridian })

    game:spawnStations()

    local batteries = weaponCombat:getBatteries()
    check(#game.stations == 4, string.format("spawned %d stations", #game.stations))
    check(#batteries == 4, string.format("registered %d station batteries in WeaponCombatSystem", #batteries))

    local hub = game.stations[1]
    local hideout = game.stations[4]
    check(hub.weaponBattery ~= nil and hub.weaponBattery.team == owner.id,
        string.format("tradeHub battery team matches system owner (%s)", tostring(hub.weaponBattery and hub.weaponBattery.team)))
    check(hideout.weaponBattery ~= nil and Factions.isPirate(hideout.weaponBattery.team),
        string.format("hideout battery team is local pirate clan (%s)", tostring(hideout.weaponBattery and hideout.weaponBattery.team)))

    local hubTurretsLow = hub.weaponBattery.mountCount

    -- Clean up and respawn at hostility 5 to verify turret count scales up
    weaponCombat:clear()
    check(#weaponCombat:getBatteries() == 0, "WeaponCombatSystem:clear removes all station batteries")
    for _, st in ipairs(game.stations) do
        Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end

    hostilityLevel = 5
    game:spawnStations()
    local hubHigh = game.stations[1]
    local hubTurretsHigh = hubHigh.weaponBattery.mountCount
    check(hubTurretsHigh > hubTurretsLow,
        string.format("station turret count scales with hostility (%d at H5 > %d at H1)", hubTurretsHigh, hubTurretsLow))

    -- Spawn a hostile pirate Targetable ship within weapon range of hubHigh
    local hubPos = hubHigh:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local pirateTeam = Factions.here(Factions.Pirate, sysId)
    local raider = Entity.Create("HostileRaider",
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(500),
        ConstructComponents.Targetable(pirateTeam, "small"))
    local raiderRb = makeRigidBody(Position(hubPos.x + Units.km(2), hubPos.y, hubPos.z), 0.02)
    raider:get(PhysicsComponents.RigidBody):setRigidBody(raiderRb --[[@as RigidBody]])
    mockWorld.hitTargetBody = raiderRb

    local fired = false
    for _ = 1, 20 do
        weaponCombat:preUpdate(0.1)
        weaponCombat:update(0.1)
        if #hubHigh.weaponBattery.beams > 0 or #hubHigh.weaponBattery.projectiles > 0 then
            fired = true
            break
        end
        weaponCombat:postUpdate(0.1)
    end
    check(#hubHigh.weaponBattery.targetCandidates >= 1,
        string.format("station battery acquired hostile Targetable contact (%d candidates)", #hubHigh.weaponBattery.targetCandidates))
    check(hubHigh.weaponBattery.mountTargetByMount ~= nil and next(hubHigh.weaponBattery.mountTargetByMount) ~= nil,
        "station battery assigned targets to turret mounts")
    check(fired, "station WeaponBattery fired weapons at hostile ship")

    weaponCombat:clear()
    check(#weaponCombat:getBatteries() == 0, "WeaponCombatSystem:clear cleans up active combat batteries")
    Registry:destroyEntity(raider, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    for _, st in ipairs(game.stations) do
        Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

print(string.format("\ntest-station-weapon-battery: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
