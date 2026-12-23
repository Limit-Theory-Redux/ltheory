--[[----------------------------------------------------------------------------
  test-engine-plume-allocations: headless LuaJIT regression test verifying:
    1. Plume positions, directions, RGB tinting, seeds, throttle, alpha,
       dimensions, and plumeType match exact formulas for both generated-engine
       ships and fallback-nozzle ships, plus non-numeric fallback IDs.
    2. DriveMetal and DriveGlow `perDraw` callbacks in MaterialDefs read
       EnginePlumeSystem.state[entity.id] directly and clear when absent.
    3. Hidden, invalid, or removed ships are pruned from state and stateKeys on
       the same tick; duplicate ship entries do not duplicate stateKeys; clear()
       resets state, stateKeys, tick, plumes, lights, and renderEntity.
    4. Steady-state EnginePlumeSystem:update produces zero Lua heap growth
       across repeated simulation ticks.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-engine%-plume%-allocations%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = false, quietWarn = true })

HeadlessEnv.setGlobal("BlendMode", { Disabled = 0, Alpha = 1, Additive = 2 })
HeadlessEnv.setGlobal("CullFace", { None = 0, Front = 1, Back = 2 })
HeadlessEnv.setGlobal("Samplers", { LinearMipClamp = 1, Point = 2 })
HeadlessEnv.setGlobal("Cache", {
    Texture = function(name) return name end,
    Shader = function(v, f) return { v = v, f = f } end,
})
HeadlessEnv.setGlobal("Config", {
    render = {
        shipLights = {
            engine = { radius = 2.0, intensity = 3.0 },
            lamp = { radius = 0.8, intensity = 1.2 },
            headlamp = { enabled = true, radius = 4.0, intensity = 1.5, cone = 0.85 },
        },
    },
})

---@class (exact) TestShipPoints
---@field lx number[]
---@field ly number[]
---@field lz number[]
---@field wx number[]
---@field wy number[]
---@field wz number[]
---@field n integer
---@field clear fun(self: TestShipPoints)
---@field add fun(self: TestShipPoints, x: number, y: number, z: number)
---@field place fun(self: TestShipPoints, pos: { x: number, y: number, z: number }, rot: TestPlumeQuat, scale: number)
---@field getX fun(self: TestShipPoints, idx: integer): number
---@field getY fun(self: TestShipPoints, idx: integer): number
---@field getZ fun(self: TestShipPoints, idx: integer): number

HeadlessEnv.setGlobal("ShipPoints", {
    ---@return TestShipPoints
    Create = function()
        local sp = ({
            lx = {}, ly = {}, lz = {},
            wx = {}, wy = {}, wz = {},
            n = 0,
        }) --[[@as TestShipPoints]]
        function sp:clear()
            for i = self.n, 1, -1 do
                self.lx[i], self.ly[i], self.lz[i] = nil, nil, nil
                self.wx[i], self.wy[i], self.wz[i] = nil, nil, nil
            end
            self.n = 0
        end
        ---@param x number
        ---@param y number
        ---@param z number
        function sp:add(x, y, z)
            local i = self.n + 1
            self.n = i
            self.lx[i], self.ly[i], self.lz[i] = x, y, z
            self.wx[i], self.wy[i], self.wz[i] = 0, 0, 0
        end
        ---@param pos { x: number, y: number, z: number }
        ---@param _rot TestPlumeQuat
        ---@param scale number
        function sp:place(pos, _rot, scale)
            for i = 1, self.n do
                self.wx[i] = pos.x + self.lx[i] * scale
                self.wy[i] = pos.y + self.ly[i] * scale
                self.wz[i] = pos.z + self.lz[i] * scale
            end
        end
        ---@param idx integer
        ---@return number
        function sp:getX(idx) return self.wx[idx + 1] end
        ---@param idx integer
        ---@return number
        function sp:getY(idx) return self.wy[idx + 1] end
        ---@param idx integer
        ---@return number
        function sp:getZ(idx) return self.wz[idx + 1] end
        return sp
    end,
})

local Component = require("Core.ECS.Component")

---@class (exact) TestRenderComponent : Component
---@field visible boolean
---@field drawFn fun(entity: Entity, blendMode: integer)|nil
---@field drawLast fun(self: TestRenderComponent)
---@field isVisible fun(self: TestRenderComponent): boolean
local TestRenderComponent = Subclass("TestRenderComponent", Component, function(self, drawFn)
    self.drawFn = drawFn
    self.visible = true
end)
function TestRenderComponent:drawLast() end
---@return boolean
function TestRenderComponent:isVisible() return self.visible end

local KEY_RIGIDBODY = {}
local KEY_SHIP_FLIGHT = {}
local KEY_TRAVEL_DRIVE = {}
local KEY_SHIP_DATA = {}
local KEY_TARGETABLE = {}

HeadlessEnv.setPreload("Render.Pipelines", function()
    return { get = function() return {} end, Additive = {} }
end)
HeadlessEnv.setPreload("Shared.Gen.Primitive", function()
    return { Billboard = function() return {} end, Cube = function() return {} end }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return { findEye = function() return nil end }
end)
HeadlessEnv.setPreload("Modules.Rendering.Components", function()
    return { Render = TestRenderComponent }
end)
HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return { RigidBody = KEY_RIGIDBODY }
end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return {
        ShipFlightControl = KEY_SHIP_FLIGHT,
        TravelDrive = KEY_TRAVEL_DRIVE,
        ShipData = KEY_SHIP_DATA,
        Targetable = KEY_TARGETABLE,
    }
end)

---@class (exact) TestMaterialDef
---@field name string
---@field perDraw? fun(entity: Entity|nil, user: table<integer, { x: number, y: number, z: number, w: number }>)

---@type table<string, TestMaterialDef>
local registeredMaterials = {}
HeadlessEnv.setPreload("Shared.Types.MaterialType", function()
    ---@param def TestMaterialDef
    ---@return TestMaterialDef
    return function(def)
        registeredMaterials[def.name] = def
        return def
    end
end)
HeadlessEnv.setPreload("Modules.CelestialObjects.Components", function()
    return {}
end)
HeadlessEnv.setPreload("Shared.Helpers.CloakVisuals", function()
    return { fillDrawUser = function() end }
end)

local EnginePlumeSystem = require("Modules.Rendering.Systems.EnginePlumeSystem")
local LightManager = require("Modules.Rendering.Managers.LightManager")
require("Shared.Definitions.MaterialDefs")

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

---@param x number
---@param lo number
---@param hi number
---@return number
local function clamp(x, lo, hi)
    return math.max(lo, math.min(hi, x))
end

---@class (exact) TestPlumeQuat
---@field fwd { x: number, y: number, z: number }
---@field right { x: number, y: number, z: number }
---@field getForward fun(self: TestPlumeQuat): { x: number, y: number, z: number }
---@field getRight fun(self: TestPlumeQuat): { x: number, y: number, z: number }

---@param fx number
---@param fy number
---@param fz number
---@param rx number
---@param ry number
---@param rz number
---@return TestPlumeQuat
local function makeQuat(fx, fy, fz, rx, ry, rz)
    local q = ({
        fwd = { x = fx, y = fy, z = fz },
        right = { x = rx, y = ry, z = rz },
    }) --[[@as TestPlumeQuat]]
    function q:getForward() return self.fwd end
    function q:getRight() return self.right end
    return q
end

---@class (exact) TestShipOpts
---@field id integer|string
---@field pos { x: number, y: number, z: number }
---@field rot? TestPlumeQuat
---@field radius? number
---@field scale? number
---@field sizeClass? string
---@field engines? HullEnginePoint[]
---@field lamps? HullLampPoint[]
---@field travel? boolean

---@class (exact) TestShipHandle
---@field id integer|string
---@field valid boolean
---@field visible boolean
---@field travel boolean
---@field pos { x: number, y: number, z: number }
---@field ctrl { thrustInput: number|nil, boostInput: number|boolean|nil }
---@field entity Entity

---@param opts TestShipOpts
---@return TestShipHandle
local function makeShip(opts)
    local pos = { x = opts.pos.x, y = opts.pos.y, z = opts.pos.z }
    local rot = opts.rot or makeQuat(0, 0, 1, 1, 0, 0)
    local radius = opts.radius or 2.0
    local scale = opts.scale or 1.0
    local ctrl = { thrustInput = nil, boostInput = nil }

    local handle = {
        id = opts.id,
        valid = true,
        visible = true,
        travel = opts.travel == true,
        pos = pos,
        ctrl = ctrl,
    }

    local rb = {
        getPos = function() return pos end,
        getRot = function() return rot end,
        getBoundingRadius = function() return radius end,
    }
    local rbCmp = {
        getRigidBody = function() return rb end,
        getScale = function() return scale end,
    }
    local renderCmp = {
        isVisible = function() return handle.visible end,
    }
    local travelCmp = {
        isActive = function() return handle.travel end,
    }
    local shipDataCmp = (opts.engines or opts.lamps) and {
        getGeneratedEngines = function() return opts.engines end,
        getGeneratedLamps = function() return opts.lamps end,
    } or nil
    local targetableCmp = opts.sizeClass and {
        getSizeClass = function() return opts.sizeClass end,
    } or nil

    local comps = {
        [TestRenderComponent] = renderCmp,
        [KEY_RIGIDBODY] = rbCmp,
        [KEY_SHIP_FLIGHT] = ctrl,
        [KEY_TRAVEL_DRIVE] = travelCmp,
        [KEY_SHIP_DATA] = shipDataCmp,
        [KEY_TARGETABLE] = targetableCmp,
    }

    local entity = {
        id = opts.id,
        isValid = function() return handle.valid end,
        ---@param _ Entity
        ---@param key Component|table<string, boolean>
        ---@return Component|nil
        get = function(_, key) return comps[key] --[[@as Component|nil]] end,
    }
    handle.entity = entity --[[@as Entity]]
    return handle --[[@as TestShipHandle]]
end

--------------------------------------------------------------------------------
-- Test 1: Exact plume visuals (generated engines, fallback nozzles, fallback ID)
--------------------------------------------------------------------------------
print("Test 1: Exact plume positions, colors, seeds, and DriveMetal/DriveGlow state lookup")
do
    EnginePlumeSystem:clear()

    local engines = {
        { x = -1.0, y = 0.0, z = -2.0, radius = 0.4, skirt = 0.5, jetLength = 1.25, plume = "ion" },
        { x = 1.0, y = 0.0, z = -2.0, radius = 0.5, skirt = 0.0, jetLength = 1.0 },
    }
    local lamps = {
        { x = 0.0, y = 1.0, z = 0.5, r = 0.2, g = 0.8, b = 1.0, size = 0.3 },
    }
    local shipGen = makeShip({
        id = 101,
        pos = { x = 10, y = 20, z = 30 },
        radius = 3.0,
        scale = 2.0,
        engines = engines,
        lamps = lamps,
    })
    local shipFallback = makeShip({
        id = 202,
        pos = { x = -5, y = 2, z = 8 },
        radius = 4.0,
        sizeClass = "medium",
    })
    local shipStringId = makeShip({
        id = "non_numeric_ship",
        pos = { x = 0, y = 0, z = 0 },
        radius = 1.5,
        sizeClass = "small",
    })

    local dt = 1 / 60
    shipGen.ctrl.thrustInput = 1.0
    shipGen.ctrl.boostInput = 0.5
    shipFallback.ctrl.thrustInput = 0.8
    shipStringId.ctrl.thrustInput = 0.7

    local ships = {
        { entity = shipGen.entity, team = "player" },
        { entity = shipFallback.entity, team = "pirate" },
        { entity = shipStringId.entity, team = "trader" },
    }
    EnginePlumeSystem:update(dt, ships)

    -- Expect 2 plumes from shipGen + 2 from shipFallback (medium) + 1 from shipStringId (small) = 5
    check(#EnginePlumeSystem.plumes == 5,
        string.format("expected 5 plumes, got %d", #EnginePlumeSystem.plumes))

    local ease = 1.0 - math.exp(-7.0 * dt)
    local expectedThGen = 1.3 * ease
    local expectedThClamped = math.min(1, expectedThGen)
    local expectedRGen = clamp(0.45 * (0.9 + 0.2 * ((101 * 0.618) % 1)), 0, 1)
    local expectedGGen = clamp(0.75 * (0.9 + 0.2 * ((101 * 0.414) % 1)), 0, 1)
    local expectedBGen = clamp(1.00 * (0.9 + 0.2 * ((101 * 0.732) % 1)), 0, 1)

    local p1 = EnginePlumeSystem.plumes[1]
    -- Nozzle 1: world = (10 + (-1)*2, 20 + 0, 30 + (-2)*2) = (8, 20, 26); nozzle = 0.4*2 = 0.8; back = 0.8*0.5 = 0.4
    check(approx(p1.x, 8.0) and approx(p1.y, 20.0) and approx(p1.z, 25.6),
        "generated nozzle 1 world position accounts for scale and skirt")
    check(approx(p1.r, expectedRGen) and approx(p1.g, expectedGGen) and approx(p1.b, expectedBGen),
        "generated nozzle 1 RGB tint matches exact ship-id hash formula")
    check(approx(p1.seed, (1 * 7.31 + (101 % 97)) % 31),
        "generated nozzle 1 seed matches exact formula")
    check(p1.plumeType == 1, "generated nozzle 1 respects per-engine plume='ion' override")
    check(approx(p1.throttle, expectedThGen), "generated nozzle 1 throttle matches eased thrust+boost")
    check(approx(p1.head, 0.8 * 1.6 * expectedThClamped), "generated nozzle 1 head size matches")

    local p2 = EnginePlumeSystem.plumes[2]
    check(approx(p2.x, 12.0) and approx(p2.y, 20.0) and approx(p2.z, 26.0),
        "generated nozzle 2 world position matches")
    check(p2.plumeType == 2, "generated nozzle 2 falls back to player team fusion plumeType")
    check(approx(p2.seed, (2 * 7.31 + (101 % 97)) % 31), "generated nozzle 2 seed matches")

    -- Fallback medium ship (2 nozzles, spread = 0.20, stern = 0.92, radius = 4.0)
    local p3 = EnginePlumeSystem.plumes[3]
    local p4 = EnginePlumeSystem.plumes[4]
    local expectedRFb = clamp(1.00 * (0.9 + 0.2 * ((202 * 0.618) % 1)), 0, 1)
    local expectedGFb = clamp(0.48 * (0.9 + 0.2 * ((202 * 0.414) % 1)), 0, 1)
    local expectedBFb = clamp(0.20 * (0.9 + 0.2 * ((202 * 0.732) % 1)), 0, 1)
    check(approx(p3.x, -5.0 - 0.5 * 0.20 * 4.0) and approx(p3.y, 2.0) and approx(p3.z, 8.0 - 0.92 * 4.0),
        "fallback nozzle 1 position matches stern and spread")
    check(approx(p4.x, -5.0 + 0.5 * 0.20 * 4.0) and approx(p4.y, 2.0) and approx(p4.z, 8.0 - 0.92 * 4.0),
        "fallback nozzle 2 position matches stern and spread")
    check(approx(p3.r, expectedRFb) and approx(p3.g, expectedGFb) and approx(p3.b, expectedBFb),
        "fallback ship RGB tint matches exact formula")
    check(p3.plumeType == 4, "fallback pirate ship uses afterburner plumeType")

    -- Non-numeric fallback ID safely maps idNum -> 0
    local p5 = EnginePlumeSystem.plumes[5]
    check(approx(p5.seed, (1 * 7.31 + 0) % 31),
        "non-numeric fallback ID safely computes seed with idNum = 0")
    check(approx(p5.r, clamp(0.75 * 0.9, 0, 1)),
        "non-numeric fallback ID safely computes RGB tint with idNum = 0")

    -- State is keyed directly by entity.id (not tostring(entity.id))
    local stGen = EnginePlumeSystem.state[shipGen.entity.id]
    check(stGen ~= nil, "EnginePlumeSystem.state is keyed directly by numeric entity.id")
    check(EnginePlumeSystem.state[tostring(shipGen.entity.id) --[[@as EntityId]]] == nil,
        "EnginePlumeSystem.state no longer stores stringified numeric keys")

    -- DriveMetal and DriveGlow perDraw lookup via MaterialDefs
    local driveMetal = registeredMaterials["DriveMetal"]
    local driveGlow = registeredMaterials["DriveGlow"]
    assert(driveMetal and driveMetal.perDraw and driveGlow and driveGlow.perDraw,
        "DriveMetal and DriveGlow materials must be registered")

    local user = { [0] = { x = -1, y = -1, z = -1, w = -1 } }
    driveMetal.perDraw(shipGen.entity, user)
    check(approx(user[0].x, stGen.aperture)
        and approx(user[0].y, stGen.heat)
        and approx(user[0].z, stGen.throttle)
        and approx(user[0].w, 101 % 101),
        "DriveMetal perDraw reads aperture/heat/throttle from direct entity.id state")

    user[0].x, user[0].y, user[0].z, user[0].w = -1, -1, -1, -1
    driveGlow.perDraw(shipGen.entity, user)
    check(approx(user[0].x, stGen.aperture)
        and approx(user[0].y, stGen.heat)
        and approx(user[0].z, stGen.throttle),
        "DriveGlow perDraw reads aperture/heat/throttle from direct entity.id state")

    -- Travel drive overrides plumeType to 1 (ion) and throttle to 1.5 * thClamped
    shipGen.travel = true
    EnginePlumeSystem:update(dt, { { entity = shipGen.entity, team = "player" } })
    local pTravel = EnginePlumeSystem.plumes[1]
    check(pTravel.plumeType == 1, "travel drive forces plumeType = 1")
    check(approx(pTravel.throttle, 1.5 * math.min(1, EnginePlumeSystem.state[shipGen.entity.id].throttle)),
        "travel drive scales plume throttle by 1.5")

    EnginePlumeSystem:clear()
end

--------------------------------------------------------------------------------
-- Test 2: Immediate pruning, duplicate ship entries, and clear()
--------------------------------------------------------------------------------
print("Test 2: Same-tick state pruning, duplicate ship deduplication, and clear()")
do
    EnginePlumeSystem:clear()
    local s1 = makeShip({ id = 1, pos = { x = 0, y = 0, z = 0 }, sizeClass = "small" })
    local s2 = makeShip({ id = 2, pos = { x = 5, y = 0, z = 0 }, sizeClass = "small" })
    local s3 = makeShip({ id = 3, pos = { x = 10, y = 0, z = 0 }, sizeClass = "small" })

    local dt = 1 / 60
    -- Pass s1 twice in the same tick to test duplicate-key protection
    EnginePlumeSystem:update(dt, {
        { entity = s1.entity, team = "player" },
        { entity = s1.entity, team = "player" },
        { entity = s2.entity, team = "trader" },
        { entity = s3.entity, team = "pirate" },
    })
    check(#EnginePlumeSystem.stateKeys == 3,
        string.format("duplicate ship entries do not duplicate stateKeys (got %d)", #EnginePlumeSystem.stateKeys))
    check(EnginePlumeSystem.state[s1.entity.id] ~= nil
        and EnginePlumeSystem.state[s2.entity.id] ~= nil
        and EnginePlumeSystem.state[s3.entity.id] ~= nil,
        "all 3 active ships have state entries")

    -- Hide s1, invalidate s2, keep s3
    s1.visible = false
    s2.valid = false
    EnginePlumeSystem:update(dt, {
        { entity = s1.entity, team = "player" },
        { entity = s2.entity, team = "trader" },
        { entity = s3.entity, team = "pirate" },
    })
    check(EnginePlumeSystem.state[s1.entity.id] == nil, "hidden ship pruned on the same tick")
    check(EnginePlumeSystem.state[s2.entity.id] == nil, "invalid ship pruned on the same tick")
    check(EnginePlumeSystem.state[s3.entity.id] ~= nil, "remaining visible ship retained")
    check(#EnginePlumeSystem.stateKeys == 1 and EnginePlumeSystem.stateKeys[1] == s3.entity.id,
        "stateKeys swap-removed pruned ships cleanly")

    -- DriveMetal returns 0s for pruned ship
    local user = { [0] = { x = 1, y = 1, z = 1, w = 1 } }
    local driveMetal = registeredMaterials["DriveMetal"]
    assert(driveMetal and driveMetal.perDraw)
    driveMetal.perDraw(s1.entity, user)
    check(user[0].x == 0 and user[0].y == 0 and user[0].z == 0,
        "DriveMetal perDraw outputs zeros for pruned ship")

    -- Remove s3 from list entirely
    EnginePlumeSystem:update(dt, {})
    check(EnginePlumeSystem.state[s3.entity.id] == nil and #EnginePlumeSystem.stateKeys == 0,
        "absent ship pruned immediately when omitted from ships list")

    -- Re-add s3 with thrust, then verify clear() resets everything
    s3.ctrl.thrustInput = 1.0
    EnginePlumeSystem:update(dt, { { entity = s3.entity, team = "pirate" } })
    check(EnginePlumeSystem.tick > 0 and #EnginePlumeSystem.plumes > 0 and EnginePlumeSystem.renderEntity ~= nil,
        "pre-clear state populated")

    EnginePlumeSystem:clear()
    check(next(EnginePlumeSystem.state) == nil, "clear() empties state")
    check(#EnginePlumeSystem.stateKeys == 0, "clear() empties stateKeys")
    check(EnginePlumeSystem.tick == 0, "clear() resets tick to 0")
    check(#EnginePlumeSystem.plumes == 0, "clear() empties plumes")
    check(#EnginePlumeSystem.lights == 0, "clear() empties lights")
    check(EnginePlumeSystem.renderEntity == nil, "clear() clears renderEntity")
    check(LightManager:getSourceLights()["ships"] == EnginePlumeSystem.lights,
        "clear() updates LightManager source lights")
end

--------------------------------------------------------------------------------
-- Test 3: Zero steady-state per-tick Lua heap allocations
--------------------------------------------------------------------------------
print("Test 3: Zero steady-state per-tick Lua heap growth")
do
    EnginePlumeSystem:clear()

    ---@type TestShipHandle[]
    local handles = {}
    ---@type { entity: Entity, team?: string }[]
    local ships = {}
    local sharedEngines = {
        { x = -0.8, y = 0.0, z = -1.5, radius = 0.35, skirt = 0.25, jetLength = 1.1 },
        { x = 0.8, y = 0.0, z = -1.5, radius = 0.35, skirt = 0.25, jetLength = 1.1 },
    }
    local sharedLamps = {
        { x = 0.0, y = 0.6, z = 0.4, r = 1.0, g = 0.9, b = 0.7, size = 0.2 },
    }

    for i = 1, 12 do
        local isGen = (i % 2 == 1)
        local h = makeShip({
            id = 1000 + i,
            pos = { x = i * 5.0, y = 0.0, z = 0.0 },
            radius = 2.5,
            scale = 1.5,
            engines = isGen and sharedEngines or nil,
            lamps = isGen and sharedLamps or nil,
            sizeClass = isGen and nil or "large",
        })
        handles[i] = h
        ships[i] = { entity = h.entity, team = isGen and "player" or "pirate" }
    end

    local dt = 1 / 60
    -- Warm up: populate state, stateKeys, hullPoints, plumes, lights, renderEntity
    for _ = 1, 10 do
        for i = 1, #handles do
            handles[i].ctrl.thrustInput = 1.0
        end
        EnginePlumeSystem:update(dt, ships)
    end
    check(#EnginePlumeSystem.plumes == 30,
        string.format("expected 30 steady-state plumes (6*2 + 6*3), got %d", #EnginePlumeSystem.plumes))

    if jit and jit.off then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local ticks = 200
    for _ = 1, ticks do
        for i = 1, #handles do
            handles[i].ctrl.thrustInput = 1.0
            handles[i].pos.z = handles[i].pos.z + 0.05
        end
        EnginePlumeSystem:update(dt, ships)
    end
    local memAfter = collectgarbage("count")
    collectgarbage("restart")
    if jit and jit.on then jit.on() end

    local deltaKb = memAfter - memBefore
    check(deltaKb == 0,
        string.format("zero steady-state heap growth across %d ticks (delta = %.3f KB)", ticks, deltaKb))

    EnginePlumeSystem:clear()
end

print(string.format("\ntest-engine-plume-allocations: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
