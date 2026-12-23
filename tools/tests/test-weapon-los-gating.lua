--[[----------------------------------------------------------------------------
  test-weapon-los-gating: headless regression test and benchmark for weapon
  line-of-sight raycast gating in WeaponSystem:updateFromTracking.

  Usage:
      luajit tools/tests/test-weapon-los-gating.lua             run regression tests
      luajit tools/tests/test-weapon-los-gating.lua --benchmark run multi-ship benchmark

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

local ffi = require("ffi")

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-weapon%-los%-gating%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Minimal engine shims (matching tools/data-check.lua & tools/weapon-duel-sim.lua)
ffi.cdef[[
    typedef struct RigidBody { int id; } RigidBody;
]]

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

-- Stub engine-only modules referenced by WeaponSystem.lua
HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
    return function(serial, cfg) return { serial = serial, cfg = cfg } end
end)
HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return { RigidBody = "RigidBody" }
end)

local Units = require("Shared.Units")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")

-- Instrument RaycastHelper:castSegment so we count real calls while still
-- executing the real RaycastHelper:castSegment implementation (allocations & all).
local raycastCount = 0
local origCastSegment = RaycastHelper.castSegment
rawset(RaycastHelper, "castSegment", function(self, world, origin, target, options)
    raycastCount = raycastCount + 1
    return origCastSegment(self, world, origin, target, options)
end)

---@class (exact) TestLosBody
---@field _pos Position
---@field getPos fun(self: TestLosBody): Position
---@field getBoundingRadius fun(): number

---@class (exact) TestLosHit
---@field body TestLosBody|nil
---@field posx number
---@field posy number
---@field posz number
---@field normx number
---@field normy number
---@field normz number
---@field t number

---@class (exact) TestLosWorld
---@field rayCast fun(self: TestLosWorld, ray: Ray): TestLosHit

---@class (exact) TestLosTurret
---@field mountId? string
---@field weaponId? integer
---@field cooldown? number
---@field burstRemaining? integer
---@field burstGap? number
---@field shotGlow? number
---@field groupDisabled? boolean
---@field ready? boolean
---@field inRange? boolean
---@field hasLineOfSight? boolean|nil
---@field fireSolution? { position: Position|nil }
---@field aimPosition? Position|nil

---@class (exact) TestLosMount
---@field mountId string
---@field body TestLosBody
---@field component TestLosTurret

---@class (exact) TestLosTrackingOpts
---@field weapon? WeaponDefinition
---@field noSolution? boolean
---@field targetPoint? Position
---@field sourcePosition? Position
---@field targetBody? TestLosBody
---@field noAim? boolean
---@field aimReady? boolean

---@class (exact) TestLosTracking
---@field weapon WeaponDefinition
---@field solution { position: Position|nil }|nil
---@field aimPosition Position|nil
---@field targetPoint Position|nil
---@field sourcePosition Position|nil
---@field targetBody TestLosBody|nil
---@field aim { ready: boolean }|nil

---@class (exact) TestLosSpawnRecord
---@field mountId string
---@field solution WeaponFireSolution
---@field weapon WeaponDefinition
---@field serial integer

---@class (exact) TestLosBatteryOpts
---@field world? TestLosWorld
---@field targetBody? TestLosBody
---@field losObstacles? { body: TestLosBody, reason: string }[]
---@field dt? number
---@field triggerHeld? boolean
---@field mode? integer
---@field interShotGap? number

-- Helper to create mock RigidBody handles (distinct tables with :getPos()).
---@param pos Position
---@return TestLosBody
local function makeBody(pos)
    return {
        _pos = pos,
        getPos = function(self) return self._pos end,
        getBoundingRadius = function() return Units.m(10) end,
    }
end

-- Mock physics world returning a configurable hit body for world:rayCast(ray).
---@param hitBodyProvider fun(ray: Ray): TestLosBody|nil
---@return TestLosWorld
local function makeWorld(hitBodyProvider)
    return {
        ---@param _ TestLosWorld
        ---@param ray Ray
        ---@return TestLosHit
        rayCast = function(_, ray)
            local body = hitBodyProvider(ray)
            if not body then
                return { body = nil, posx = 0, posy = 0, posz = 0, normx = 0, normy = 1, normz = 0, t = 1 }
            end
            return {
                body = body,
                posx = ray.px + ray.dirx * 0.5,
                posy = ray.py + ray.diry * 0.5,
                posz = ray.pz + ray.dirz * 0.5,
                normx = 0,
                normy = 1,
                normz = 0,
                t = 0.5,
            }
        end,
    }
end

local TEST_WEAPON_RAW = {
    id = 999,
    name = "Test Cannon",
    range = Units.km(10),
    cooldown = 1.0,
    interShotGap = 0.1,
    burstCount = 1,
    burstGap = 0,
    capacitorCost = 0,
    combatRole = Enums.Weapon.CombatRole.Line,
    effect = { kind = Enums.Weapon.Effect.Projectile, speed = Units.km(20) },
}
local TEST_WEAPON = TEST_WEAPON_RAW --[[@as WeaponDefinition]]

---@param mountId string
---@param pos Position
---@param turretOverrides? TestLosTurret
---@return TestLosMount
local function makeMount(mountId, pos, turretOverrides)
    ---@type TestLosTurret
    local turret = {
        mountId = mountId,
        weaponId = TEST_WEAPON.id,
        cooldown = 0,
        burstRemaining = 0,
        burstGap = 0,
        shotGlow = 0,
        groupDisabled = false,
        ready = false,
        inRange = false,
        hasLineOfSight = nil,
    }
    if turretOverrides then
        local dst = turret --[[@as table<string, number|boolean|string|nil>]]
        for k, v in pairs(turretOverrides --[[@as table<string, number|boolean|string|nil>]]) do
            dst[k] = v
        end
    end
    return {
        mountId = mountId,
        body = makeBody(pos),
        component = turret,
    }
end

---@class (exact) MockBatteryState : WeaponBattery
---@field spawnedProjectiles TestLosSpawnRecord[]
---@field spawnedBeams TestLosSpawnRecord[]

---@param mounts TestLosMount[]
---@param mountSpecs table<string, TestLosTracking>
---@param opts? TestLosBatteryOpts
---@return MockBatteryState
local function makeBatteryState(mounts, mountSpecs, opts)
    opts = opts or {}
    ---@type table<string, TestLosMount>
    local turretsById = {}
    ---@type string[]
    local mountIds = {}
    ---@type table<string, integer>
    local mountIndexById = {}
    local cap = math.max(1, #mounts)
    local size = cap + 1
    ---@type WeaponTrackingBuffers
    local buf = {
        capacity = cap,
        active = next(mountSpecs) ~= nil,
        generation = 1,
        weapon = {},
        targetBody = {},
        swayBasis = {},
        hasSolution = ffi.new("uint8_t[?]", size),
        aimReady = ffi.new("uint8_t[?]", size),
        modelCode = ffi.new("uint8_t[?]", size),
        hasTargetPointLocal = ffi.new("uint8_t[?]", size),
        hasSwayBasis = ffi.new("uint8_t[?]", size),
        ready = ffi.new("uint8_t[?]", size),
        fireable = ffi.new("uint8_t[?]", size),
        warmTime = ffi.new("double[?]", size),
        srcX = ffi.new("double[?]", size),
        srcY = ffi.new("double[?]", size),
        srcZ = ffi.new("double[?]", size),
        tgtX = ffi.new("double[?]", size),
        tgtY = ffi.new("double[?]", size),
        tgtZ = ffi.new("double[?]", size),
        locX = ffi.new("double[?]", size),
        locY = ffi.new("double[?]", size),
        locZ = ffi.new("double[?]", size),
        aimX = ffi.new("double[?]", size),
        aimY = ffi.new("double[?]", size),
        aimZ = ffi.new("double[?]", size),
        offX = ffi.new("double[?]", size),
        offY = ffi.new("double[?]", size),
        offZ = ffi.new("double[?]", size),
        angX = ffi.new("double[?]", size),
        angY = ffi.new("double[?]", size),
        solTime = ffi.new("double[?]", size),
        solConf = ffi.new("double[?]", size),
        swayPhase = ffi.new("double[?]", size),
        swayTime = ffi.new("double[?]", size),
        pdShotIndices = {},
        planShotIndices = {},
        planShots = {},
        pdPlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        firePlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        weaponByMount = {},
        losSrc = Position(0, 0, 0),
        losTgt = Position(0, 0, 0),
    }
    for i, m in ipairs(mounts) do
        turretsById[m.mountId] = m
        mountIds[i] = m.mountId
        mountIndexById[m.mountId] = i
        local spec = mountSpecs[m.mountId]
        if spec then
            buf.weapon[i] = spec.weapon
            buf.targetBody[i] = spec.targetBody --[[@as RigidBody|nil]]
            local src = spec.sourcePosition or m.body:getPos()
            buf.srcX[i], buf.srcY[i], buf.srcZ[i] = src.x, src.y, src.z
            local tgt = spec.targetPoint or (opts.targetBody and opts.targetBody:getPos())
            if tgt then
                buf.tgtX[i], buf.tgtY[i], buf.tgtZ[i] = tgt.x, tgt.y, tgt.z
                local aimPos = spec.aimPosition or tgt
                buf.aimX[i], buf.aimY[i], buf.aimZ[i] = aimPos.x, aimPos.y, aimPos.z
            end
            buf.hasSolution[i] = spec.solution ~= nil and 1 or 0
            buf.aimReady[i] = (spec.aim ~= nil and spec.aim.ready == true) and 1 or 0
            buf.modelCode[i] = 1
            buf.solConf[i] = 1
        end
    end
    ---@type TestLosSpawnRecord[]
    local spawnedProjectiles = {}
    ---@type TestLosSpawnRecord[]
    local spawnedBeams = {}
    local raw = {
        world = opts.world or makeWorld(function() return opts.targetBody end),
        weaponTargetBody = opts.targetBody,
        turrets = mounts,
        turretsById = turretsById,
        mountIds = mountIds,
        mountCount = #mounts,
        mountIndexById = mountIndexById,
        trackingBuffers = buf,
        losObstacles = opts.losObstacles or {},
        deltaTime = opts.dt or 0.016,
        control = {
            triggerHeld = opts.triggerHeld == true,
            mode = opts.mode or Enums.Weapon.FireMode.Volley,
            sequence = mountIds,
            sequenceIndex = 1,
            interShotGap = opts.interShotGap or 0,
            shotSerial = 0,
        },
        spawnedProjectiles = spawnedProjectiles,
        spawnedBeams = spawnedBeams,
        ---@param self MockBatteryState
        ---@param mount TestLosMount
        ---@param solution WeaponFireSolution
        ---@param weapon WeaponDefinition
        ---@param serial integer
        spawnProjectile = function(self, mount, solution, weapon, serial)
            self.spawnedProjectiles[#self.spawnedProjectiles + 1] = {
                mountId = mount.mountId,
                solution = solution,
                weapon = weapon,
                serial = serial,
            }
        end,
        ---@param self MockBatteryState
        ---@param mount TestLosMount
        ---@param solution WeaponFireSolution
        ---@param weapon WeaponDefinition
        ---@param serial integer
        spawnBeam = function(self, mount, solution, weapon, serial)
            self.spawnedBeams[#self.spawnedBeams + 1] = {
                mountId = mount.mountId,
                solution = solution,
                weapon = weapon,
                serial = serial,
            }
        end,
    }
    return raw --[[@as MockBatteryState]]
end

---@param opts? TestLosTrackingOpts
---@return TestLosTracking
local function makeTracking(opts)
    opts = opts or {}
    return {
        weapon = opts.weapon or TEST_WEAPON,
        solution = opts.noSolution and nil or { position = opts.targetPoint },
        aimPosition = opts.targetPoint,
        targetPoint = opts.targetPoint,
        sourcePosition = opts.sourcePosition,
        targetBody = opts.targetBody,
        aim = opts.noAim and nil or { ready = opts.aimReady ~= false },
    }
end

-- Mirrors script/States/App/Meridian/HarvestingAndTools.lua:L1513-L1531
---@param groupOn boolean
---@param firing boolean
---@param cooldown number
---@param targetEntity TestLosBody|nil
---@param aiOn boolean
---@param triggerHeld boolean
---@param turret TestLosTurret
---@return string
local function classifyHudStatus(groupOn, firing, cooldown, targetEntity, aiOn, triggerHeld, turret)
    if not groupOn then
        return "disabled"
    elseif firing then
        return "firing"
    elseif cooldown > 0.05 then
        return "reloading"
    elseif not targetEntity then
        return "no target"
    elseif not aiOn and not triggerHeld then
        return "holding"
    elseif turret.inRange == false then
        return "out of range"
    elseif turret.hasLineOfSight == false then
        return "no sight"
    elseif turret.ready == false then
        return "aiming"
    else
        return "ready"
    end
end

-- ---------------------------------------------------------------------------
-- Regression tests
-- ---------------------------------------------------------------------------
local function runTests()
    local passed = 0
    local failed = 0
    ---@param name string
    ---@param fn fun()
    local function check(name, fn)
        local ok, err = pcall(fn)
        if ok then
            passed = passed + 1
            print("  PASS  " .. name)
        else
            failed = failed + 1
            io.stderr:write("  FAIL  " .. name .. ": " .. tostring(err) .. "\n")
        end
    end

    local origin = Position(0, 0, 0)
    local inRangePos = Position(Units.km(5), 0, 0)
    local outOfRangePos = Position(Units.km(25), 0, 0)

    check("out-of-range mount skips raycast and sets hasLineOfSight = nil", function()
        local targetBody = makeBody(outOfRangePos)
        local mount = makeMount("m1", origin)
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = outOfRangePos }),
        }, { targetBody = targetBody, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(mount.component.inRange == false, "expected inRange == false")
        assert(mount.component.hasLineOfSight == nil, "expected hasLineOfSight == nil")
        assert(#state.spawnedProjectiles == 0, "expected 0 projectiles")
    end)

    check("cooling mount skips raycast and still ticks cooldown", function()
        local targetBody = makeBody(inRangePos)
        local mount = makeMount("m1", origin, { cooldown = 0.5 })
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, { targetBody = targetBody, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.1)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(math.abs(mount.component.cooldown - 0.4) < 1e-6, "cooldown did not tick down")
        assert(mount.component.hasLineOfSight == nil, "expected hasLineOfSight == nil")
        assert(#state.spawnedProjectiles == 0, "expected 0 projectiles")
    end)

    check("unaimed mount skips raycast and HUD reports aiming (not no sight)", function()
        local targetBody = makeBody(inRangePos)
        local mount = makeMount("m1", origin)
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos, aimReady = false }),
        }, { targetBody = targetBody, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(mount.component.ready == false, "expected ready == false")
        assert(mount.component.hasLineOfSight == nil, "expected hasLineOfSight == nil")
        local hud = classifyHudStatus(true, false, 0, targetBody, true, true, mount.component)
        assert(hud == "aiming", "expected HUD 'aiming', got " .. tostring(hud))
    end)

    check("disabled mount skips raycast", function()
        local targetBody = makeBody(inRangePos)
        local mount = makeMount("m1", origin, { groupDisabled = true })
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, { targetBody = targetBody, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(mount.component.hasLineOfSight == nil, "expected hasLineOfSight == nil")
        assert(#state.spawnedProjectiles == 0, "expected 0 projectiles")
    end)

    check("idle mount (triggerReleased, no burst) skips raycast but still updates turret fields", function()
        local targetBody = makeBody(inRangePos)
        local mount = makeMount("m1", origin, { cooldown = 0.3, burstGap = 0.2, shotGlow = 0.8 })
        local tracking = makeTracking({ sourcePosition = origin, targetPoint = inRangePos })
        local state = makeBatteryState({ mount }, { m1 = tracking }, {
            targetBody = targetBody,
            triggerHeld = false,
        })

        raycastCount = 0
        WeaponSystem:update(state, 0.1)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(mount.component.hasLineOfSight == nil, "expected hasLineOfSight == nil")
        assert(math.abs(mount.component.cooldown - 0.2) < 1e-6, "cooldown should still tick")
        assert(math.abs(mount.component.burstGap - 0.1) < 1e-6, "burstGap should still tick")
        assert(math.abs(mount.component.shotGlow - 0.4) < 1e-6, "shotGlow should still decay")
        local buf = assert(state.trackingBuffers)
        assert(buf.hasSolution[1] == 1, "flat tracking buffer should retain solution")
        assert(mount.component.fireSolution == nil, "fireSolution should remain lazy on non-firing tick")
        assert(mount.component.inRange == true, "inRange should still update")
        assert(mount.component.ready == true, "ready should still update")
    end)

    check("missing targetBody keeps hasLineOfSight = false and performs 0 raycasts", function()
        local mount = makeMount("m1", origin, { hasLineOfSight = true })
        local state = makeBatteryState({ mount }, {}, { targetBody = nil, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 0, "expected 0 raycasts, got " .. raycastCount)
        assert(mount.component.hasLineOfSight == false, "expected hasLineOfSight == false when targetBody missing")
    end)

    check("firing mount with clear LOS raycasts once and spawns projectile", function()
        local targetBody = makeBody(inRangePos)
        local mount = makeMount("m1", origin)
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, { targetBody = targetBody, triggerHeld = true })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 1, "expected 1 raycast, got " .. raycastCount)
        assert(mount.component.hasLineOfSight == true, "expected hasLineOfSight == true")
        assert(#state.spawnedProjectiles == 1, "expected 1 projectile spawned")
    end)

    check("firing mount occluded by obstacle raycasts, blocks shot, and HUD reports no sight", function()
        local targetBody = makeBody(inRangePos)
        local obstacleBody = makeBody(Position(Units.km(2), 0, 0))
        local mount = makeMount("m1", origin)
        local state = makeBatteryState({ mount }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, {
            targetBody = targetBody,
            triggerHeld = true,
            world = makeWorld(function() return obstacleBody end),
            losObstacles = { { body = obstacleBody, reason = "asteroid" } },
        })

        raycastCount = 0
        WeaponSystem:update(state, 0.016)
        assert(raycastCount == 1, "expected 1 raycast, got " .. raycastCount)
        assert(mount.component.hasLineOfSight == false, "expected hasLineOfSight == false")
        assert(#state.spawnedProjectiles == 0, "expected 0 projectiles when occluded")
        local hud = classifyHudStatus(true, false, 0, targetBody, true, true, mount.component)
        assert(hud == "no sight", "expected HUD 'no sight', got " .. tostring(hud))
    end)

    check("active burst after trigger release skips LOS during burstGap, validates LOS when burstGap <= 0", function()
        local targetBody = makeBody(inRangePos)
        local obstacleBody = makeBody(Position(Units.km(2), 0, 0))

        -- Waiting on burstGap: 0 raycasts
        local mWait = makeMount("m1", origin, { cooldown = 0.8, burstRemaining = 2, burstGap = 0.2 })
        local sWait = makeBatteryState({ mWait }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, { targetBody = targetBody, triggerHeld = false })
        raycastCount = 0
        WeaponSystem:update(sWait, 0.05)
        assert(raycastCount == 0, "expected 0 raycasts during burstGap, got " .. raycastCount)
        assert(mWait.component.hasLineOfSight == nil, "expected hasLineOfSight == nil during burstGap")

        -- Ready to finish burst with clear LOS: raycasts and fires
        local mClear = makeMount("m1", origin, { cooldown = 0.8, burstRemaining = 2, burstGap = 0.01 })
        local sClear = makeBatteryState({ mClear }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, { targetBody = targetBody, triggerHeld = false })
        raycastCount = 0
        WeaponSystem:update(sClear, 0.05)
        assert(raycastCount == 1, "expected 1 raycast for ready burst shot, got " .. raycastCount)
        assert(mClear.component.hasLineOfSight == true, "expected hasLineOfSight == true")
        assert(#sClear.spawnedProjectiles == 1, "expected burst shot to fire after trigger release")

        -- Ready to finish burst but occluded: raycasts and blocks
        local mBlocked = makeMount("m1", origin, { cooldown = 0.8, burstRemaining = 2, burstGap = 0.01 })
        local sBlocked = makeBatteryState({ mBlocked }, {
            m1 = makeTracking({ sourcePosition = origin, targetPoint = inRangePos }),
        }, {
            targetBody = targetBody,
            triggerHeld = false,
            world = makeWorld(function() return obstacleBody end),
            losObstacles = { { body = obstacleBody, reason = "asteroid" } },
        })
        raycastCount = 0
        WeaponSystem:update(sBlocked, 0.05)
        assert(raycastCount == 1, "expected 1 raycast for blocked burst shot, got " .. raycastCount)
        assert(mBlocked.component.hasLineOfSight == false, "expected hasLineOfSight == false")
        assert(#sBlocked.spawnedProjectiles == 0, "expected occluded burst shot to be blocked")
    end)

    check("HUD status ordering covers all 9 states accurately", function()
        local target = makeBody(inRangePos)
        assert(classifyHudStatus(false, false, 0, target, true, true, {}) == "disabled")
        assert(classifyHudStatus(true, true, 0.5, target, true, true, {}) == "firing")
        assert(classifyHudStatus(true, false, 0.2, target, true, true, {}) == "reloading")
        assert(classifyHudStatus(true, false, 0, nil, true, true, {}) == "no target")
        assert(classifyHudStatus(true, false, 0, target, false, false, {}) == "holding")
        assert(classifyHudStatus(true, false, 0, target, true, true, { inRange = false, hasLineOfSight = nil }) == "out of range")
        assert(classifyHudStatus(true, false, 0, target, true, true, { inRange = true, hasLineOfSight = false, ready = true }) == "no sight")
        assert(classifyHudStatus(true, false, 0, target, true, true, { inRange = true, hasLineOfSight = nil, ready = false }) == "aiming")
        assert(classifyHudStatus(true, false, 0, target, true, true, { inRange = true, hasLineOfSight = true, ready = true }) == "ready")
    end)

    print(string.format("\nSummary: %d passed, %d failed", passed, failed))
    if failed > 0 then
        os.exit(1)
    end
end

-- ---------------------------------------------------------------------------
-- Multi-ship fixed-tick benchmark (models Sim.Weapons.Update across batteries)
-- ---------------------------------------------------------------------------
local function runBenchmark()
    local numShips = 24
    local mountsPerShip = 8
    local ticks = 2000
    local dt = 1 / 60

    local origin = Position(0, 0, 0)
    local inRangePos = Position(Units.km(5), 0, 0)
    local outOfRangePos = Position(Units.km(25), 0, 0)
    local targetBody = makeBody(inRangePos)
    local farTargetBody = makeBody(outOfRangePos)

    ---@type MockBatteryState[]
    local batteries = {}
    for s = 1, numShips do
        ---@type TestLosMount[]
        local mounts = {}
        ---@type table<string, TestLosTracking>
        local mountSpecs = {}
        -- Realistic mix of fleet states:
        -- 1/3 idle (not triggered), 1/3 out of range, 1/3 actively engaging (cooldowns & aiming)
        local shipCategory = s % 3
        local triggerHeld = (shipCategory == 0)
        local tBody = (shipCategory == 1) and farTargetBody or targetBody
        local tPos = (shipCategory == 1) and outOfRangePos or inRangePos

        for m = 1, mountsPerShip do
            local mountId = string.format("s%d_m%d", s, m)
            local disabled = (m == 8)
            local aimReady = (m ~= 7)
            local initialCd = (m - 1) * 0.15
            mounts[m] = makeMount(mountId, origin, {
                cooldown = initialCd,
                groupDisabled = disabled,
            })
            mountSpecs[mountId] = makeTracking({
                sourcePosition = origin,
                targetPoint = tPos,
                targetBody = tBody,
                aimReady = aimReady,
            })
        end
        batteries[s] = makeBatteryState(mounts, mountSpecs, {
            targetBody = tBody,
            triggerHeld = triggerHeld,
            dt = dt,
        })
    end

    -- Warmup JIT
    for _ = 1, 100 do
        for s = 1, numShips do
            WeaponSystem:update(batteries[s], dt)
        end
    end

    raycastCount = 0
    local totalProjectiles = 0
    for s = 1, numShips do
        batteries[s].spawnedProjectiles = {}
    end

    local t0 = os.clock()
    for _ = 1, ticks do
        for s = 1, numShips do
            WeaponSystem:update(batteries[s], dt)
        end
    end
    local elapsed = os.clock() - t0

    for s = 1, numShips do
        totalProjectiles = totalProjectiles + #batteries[s].spawnedProjectiles
    end

    print(string.format(
        "Benchmark (%d ships x %d mounts = %d mounts, %d ticks):",
        numShips, mountsPerShip, numShips * mountsPerShip, ticks))
    print(string.format("  Total RaycastHelper:castSegment calls : %d (%.2f / tick)", raycastCount, raycastCount / ticks))
    print(string.format("  Total projectiles spawned             : %d", totalProjectiles))
    print(string.format("  Total Sim.Weapons.Update duration     : %.4f s (%.3f ms / tick)", elapsed, (elapsed / ticks) * 1000))
end

local benchmarkMode = false
for i = 1, #arg do
    if arg[i] == "--benchmark" then
        benchmarkMode = true
    end
end

if benchmarkMode then
    runBenchmark()
else
    runTests()
end
