--[[----------------------------------------------------------------------------
  test-render-core-fade: headless regression tests and steady-state benchmark
  for RenderCoreSystem:buildPassLists SceneList fade delegation and
  MERIDIAN_TIMED_PASSES environment variable caching.

  Verifies:
    1. Lua bodyFade / bodyFadeA / bodyFadeB hash tables are removed.
    2. scene:setFade(dt, seconds) is called before scene:reset() with the
       configured fade duration (or 0 when disabled / dt == 0).
    3. RenderComponent:appearAtOnce() / takeAppearAtOnce() calls
       scene:showNow(entity.id) before scene:addBody() and clears atOnce.
    4. Rigid-body entities use scene:addBody() (skipping when nil and
       forwarding t.fade to timed lists), while non-rigid-body entities render
       with fade == 0.0 via addTransform.
    5. MERIDIAN_TIMED_PASSES ('1', '0', nil) vs Config.render.debug.timedPasses
       runtime toggling, with zero os.getenv calls during buildPassLists.
    6. Steady-state benchmark: 1,000 frames x 500 visible mesh entities with
       zero os.getenv calls and stable Lua heap (collectgarbage('count')).

  Usage:
      luajit tools/tests/test-render-core-fade.lua
      luajit tools/tests/test-render-core-fade.lua --bench-only

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@class (exact) MockTransform
---@field cx number
---@field cy number
---@field cz number
---@field scale number
---@field fade number
---@field index integer
---@field world { m: number[] }

---@class (exact) MockSceneItem
---@field index integer
---@field mesh Mesh
---@field material MaterialInstance
---@field entity MockEntity

---@class (exact) MockSceneList
---@field transformCount integer
---@field itemCount integer
---@field transforms MockTransform[]
---@field items MockSceneItem[]
---@field lastFadeDt number|nil
---@field lastFadeSeconds number|nil
---@field setFadeSeq integer
---@field resetSeq integer
---@field callSeq integer
---@field showNowCount integer
---@field showNowIds table<integer, boolean>
---@field bodyFadeById table<integer, number>
---@field skipBodyIds table<integer, boolean>
---@field reset fun(self: MockSceneList)
---@field setFade fun(self: MockSceneList, dt: number, seconds: number)
---@field showNow fun(self: MockSceneList, id: integer)
---@field setDots fun(self: MockSceneList, belowPx: number, abovePx: number, cullPx: number, pxPerRad: number)
---@field addBody fun(self: MockSceneList, rb: RigidBody, scale: number, eye: Position, bound: number, id: integer): MockTransform|nil
---@field addTransform fun(self: MockSceneList): MockTransform
---@field addItem fun(self: MockSceneList, index: integer, mesh: Mesh, material: MaterialInstance, entity: MockEntity)

---@class (exact) MockRigidBody
---@field getPos fun(self: MockRigidBody, out: Position)
---@field getToWorldMatrixInto fun()

---@class (exact) MockRigidBodyComponent
---@field getRigidBody fun(): MockRigidBody
---@field getScale fun(): number

---@class (exact) MockEntity
---@field id integer
---@field _rend RenderComponent
---@field _rbc MockRigidBodyComponent|nil
---@field get fun(self: MockEntity, comp: Component): RenderComponent|MockRigidBodyComponent|nil

local benchOnly = false
---@type string[]
local cliArgs = arg
for i = 1, #cliArgs do
    if cliArgs[i] == "--bench-only" then
        benchOnly = true
    end
end

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-render%-core%-fade%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

-- Load TableEx.lua BEFORE RenderCoreSystem just like the real runtime does,
-- verifying that RenderCoreSystem's hash-safe clear does not rely on TableEx's
-- array-only global table.clear.
dofile(repoRoot .. "/script/Core/LuaExtensions/TableEx.lua")

-- Track and control os.getenv calls without modifying global os via assignment.
local realGetenv = os.getenv
---@type table<string, string|boolean>
local mockEnv = {}
---@type table<string, integer>
local getenvCounts = {}
rawset(os, "getenv", function(name)
    ---@cast name string
    getenvCounts[name] = (getenvCounts[name] or 0) + 1
    local override = mockEnv[name]
    if override ~= nil then
        if override == false then return nil end
        return override
    end
    return realGetenv(name)
end)

local function resetGetenvCounts()
    for k in pairs(getenvCounts) do
        getenvCounts[k] = nil
    end
end

-- Engine globals required by RenderCoreSystem at load time and in registerVars / registerPasses.
HeadlessEnv.setGlobal("VertexLayout", { Fullscreen = 1 })
HeadlessEnv.setGlobal("BlendMode", { Disabled = 1, Additive = 2, Alpha = 3 })
HeadlessEnv.setGlobal("PresentMode", { Vsync = 1, NoVsync = 2 })
HeadlessEnv.setGlobal("RenderPassDesc", {
    Create = function(name) return { name = name } end,
})
HeadlessEnv.setGlobal("Window", {
    size = function() return { x = 1920, y = 1080 } end,
})
HeadlessEnv.setGlobal("GameState", {
    render = { superSampleRate = 1 },
})
HeadlessEnv.setGlobal("Profiler", {
    Begin = function() end,
    End = function() end,
})
HeadlessEnv.setGlobal("TexFormat", {
    RGBA16F = 1,
    Depth32F = 2,
    R32F = 3,
    IsDepth = function(fmt) return fmt == 2 end,
})
HeadlessEnv.setGlobal("Tex2D", {
    Create = function()
        return {
            clear = function() end,
            genMipmap = function() end,
        }
    end,
})

-- Distinct enum tables for Tonemappers, RenderingPasses, BufferName.
---@type table<string, table<string, integer>>
local EnumsTable = rawget(_G, "Enums")
EnumsTable.Tonemappers = {
    Linear = 0, Reinhard = 1, ACES = 2, Filmic = 3, Uncharted2 = 4,
    Lottes = 5, Uchimura = 6, GranTurismo = 7, NarkowiczACES = 8,
    ReinhardExt = 9, ReinhardLum = 10, AgX = 11, Illustris = 12, LimitTheory = 13,
}
EnumsTable.RenderingPasses = { Opaque = 1, Additive = 2, Alpha = 3, UI = 4 }
EnumsTable.BufferName = {
    buffer0 = 1, buffer1 = 2, buffer2 = 3,
    zBufferL = 4, zBuffer = 5, dsBuffer0 = 6, dsBuffer1 = 7,
}

-- Populate real RenderConfig.lua defaults.
local mockConfig = {
    render = {
        fade = { enabled = true, seconds = 0.25 },
        debug = { showBuffers = false, timedPasses = false },
        postFx = {
            aberration = {}, bloom = {}, sharpen = {}, radialblur = {},
            tonemap = {}, vignette = {}, fxaa = {}, dither = {},
            colorgrade = {}, film = {},
        },
    },
}
HeadlessEnv.setGlobal("Config", mockConfig)
dofile(repoRoot .. "/script/Config/Render/RenderConfig.lua")

-- Zero-allocation reusable SceneList mock.
---@return MockSceneList
local function createSceneList()
    ---@type MockSceneList
    local list = {
        transformCount = 0,
        itemCount = 0,
        transforms = {},
        items = {},
        lastFadeDt = nil,
        lastFadeSeconds = nil,
        setFadeSeq = 0,
        resetSeq = 0,
        callSeq = 0,
        showNowCount = 0,
        showNowIds = {},
        bodyFadeById = {},
        skipBodyIds = {},
        setFade = function(self, dt, seconds)
            self.callSeq = self.callSeq + 1
            self.setFadeSeq = self.callSeq
            self.lastFadeDt = dt
            self.lastFadeSeconds = seconds
        end,
        showNow = function(self, id)
            self.showNowCount = self.showNowCount + 1
            self.showNowIds[id] = true
        end,
        reset = function(self)
            self.callSeq = self.callSeq + 1
            self.resetSeq = self.callSeq
            self.transformCount = 0
            self.itemCount = 0
        end,
        setDots = function() end,
        addBody = function(self, _rb, scale, _eye, _bound, id)
            if self.skipBodyIds[id] then return nil end
            local t = self:addTransform()
            t.scale = scale
            t.fade = self.bodyFadeById[id] or 0.0
            return t
        end,
        addTransform = function(self)
            local n = self.transformCount + 1
            self.transformCount = n
            local t = self.transforms[n]
            if not t then
                t = { cx = 0, cy = 0, cz = 0, scale = -1, fade = 0, index = n, world = { m = {} } }
                self.transforms[n] = t
            else
                t.fade = 0
            end
            return t
        end,
        addItem = function(self, index, mesh, material, entity)
            local n = self.itemCount + 1
            self.itemCount = n
            local item = self.items[n]
            if not item then
                item = { index = index, mesh = mesh, material = material, entity = entity }
                self.items[n] = item
            else
                item.index = index
                item.mesh = mesh
                item.material = material
                item.entity = entity
            end
        end,
    }
    return list
end
HeadlessEnv.setGlobal("SceneList", { Create = createSceneList })

-- Lightweight Registry mock with zero per-frame allocations so buildPassLists
-- allocations are isolated during the steady-state benchmark.
---@type MockEntity[]
local activeEntities = {}
local viewIdx = 0
---@return MockEntity|nil
local function viewNext()
    viewIdx = viewIdx + 1
    return activeEntities[viewIdx]
end
local MockRegistry = {
    view = function()
        viewIdx = 0
        return viewNext
    end,
}

local RenderComp = require("Modules.Rendering.Components.RenderComponent")
local MockRigidBodyComp = { __name = "MockRigidBodyComp" }
local mockEye = { x = 0, y = 0, z = 0 }

HeadlessEnv.setPreload("Core.ECS.Registry", function() return MockRegistry end)
HeadlessEnv.setPreload("Shared.Tools.QuickProfiler", function()
    return function() return {} end
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return {
        getEye = function() return mockEye end,
        getFov = function() return 60 end,
    }
end)
HeadlessEnv.setPreload("Modules.Rendering.Components", function()
    return { Render = RenderComp }
end)
HeadlessEnv.setPreload("Modules.Rendering.Systems.PointLightSystem", function() return {} end)
HeadlessEnv.setPreload("Modules.Rendering.Managers.LightManager", function() return {} end)
HeadlessEnv.setPreload("Modules.Physics.Components.RigidBodyComponent", function()
    return MockRigidBodyComp
end)
HeadlessEnv.setPreload("Render.Cache", function()
    return { Shader = function() return {} end }
end)
HeadlessEnv.setPreload("Render.Pipelines", function()
    return { get = function() return {} end }
end)
HeadlessEnv.setPreload("Shared.Rendering.PlanetMaterials", function()
    return { setSceneDepth = function() end }
end)
HeadlessEnv.setPreload("Shared.Definitions.MaterialDefs", function() return {} end)

---@param timedPassesEnvValue string|nil
---@return RenderCoreSystem
local function loadRenderCoreSystem(timedPassesEnvValue)
    rawset(package.loaded, "Modules.Rendering.Systems.RenderCoreSystem", nil)
    if timedPassesEnvValue == nil then
        mockEnv["MERIDIAN_TIMED_PASSES"] = false -- force nil return
    else
        mockEnv["MERIDIAN_TIMED_PASSES"] = timedPassesEnvValue
    end
    resetGetenvCounts()
    return require("Modules.Rendering.Systems.RenderCoreSystem")
end

local defaultMaterial = ({ blend = 1 }) --[[@as MaterialInstance]]
local timedMaterial = ({ blend = 1, timedPass = "rings" }) --[[@as MaterialInstance]]
local defaultMesh = ({
    name = "hull",
    getCenter = function() return { length = function() return 0 end } end,
    getRadius = function() return 1 end,
}) --[[@as Mesh]]

---@param id integer
---@param material MaterialInstance|nil
---@param atOnce boolean
---@param withRigidBody? boolean
---@return MockEntity, RenderComponent
local function makeEntity(id, material, atOnce, withRigidBody)
    local rend = RenderComp({ { mesh = defaultMesh, material = material or defaultMaterial } })
    if atOnce then
        rend:appearAtOnce()
    end
    local rbc = nil
    if withRigidBody then
        local rb = {
            getPos = function(_self, out)
                out.x, out.y, out.z = 0, 0, -10
            end,
            getToWorldMatrixInto = function() end,
        }
        rbc = {
            getRigidBody = function() return rb end,
            getScale = function() return 1.0 end,
        }
    end
    ---@type MockEntity
    local ent = {
        id = id,
        _rend = rend,
        _rbc = rbc,
        get = function(self, comp)
            if comp == RenderComp then return self._rend end
            if comp == MockRigidBodyComp then return self._rbc end
            return nil
        end,
    }
    return ent, rend
end

---@param scene SceneList
---@return MockSceneList
local function asMockScene(scene)
    return scene --[[@as MockSceneList]]
end

---@param scene SceneList
---@return table<integer, number>
local function fadeByEntityId(scene)
    local mock = asMockScene(scene)
    ---@type table<integer, number>
    local out = {}
    for i = 1, mock.itemCount do
        local item = mock.items[i]
        out[item.entity.id] = mock.transforms[item.index].fade
    end
    return out
end

local passed = 0
---@param name string
---@param cond boolean
---@param detail? string|number|boolean|nil
local function check(name, cond, detail)
    if not cond then
        io.stderr:write("FAIL: " .. name .. (detail and (" (" .. tostring(detail) .. ")") or "") .. "\n")
        os.exit(1)
    end
    passed = passed + 1
end

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-6)
end

---@param sys RenderCoreSystem
---@return number, number, integer
local function runBenchmark(sys)
    -- Populate 500 visible mesh entities with non-contiguous hash-like IDs.
    for i = #activeEntities, 1, -1 do
        activeEntities[i] = nil
    end
    for i = 1, 500 do
        activeEntities[i] = makeEntity(10000 + i * 7, defaultMaterial, false)
    end

    mockConfig.render.fade.enabled = true
    mockConfig.render.fade.seconds = 0.25
    mockConfig.render.debug.timedPasses = false

    -- Warm up JIT and both fade buffers (several frames so all entities reach fadeVal == 0).
    for _ = 1, 20 do
        sys:buildPassLists(0.05)
    end

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    resetGetenvCounts()

    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    local FRAMES = 1000
    for _ = 1, FRAMES do
        sys:buildPassLists(0.016)
    end
    local elapsedMs = (os.clock() - t0) * 1000.0
    local memAfter = collectgarbage("count")
    local envCalls = getenvCounts["MERIDIAN_TIMED_PASSES"] or 0

    collectgarbage("restart")
    collectgarbage("collect")

    local memGrowthKB = memAfter - memBefore
    print(string.format(
        "BENCH: %d frames x %d entities | elapsed=%.2f ms | heap_growth=%.2f KB (%.2f -> %.2f KB) | os.getenv(MERIDIAN_TIMED_PASSES)=%d",
        FRAMES, #activeEntities, elapsedMs, memGrowthKB, memBefore, memAfter, envCalls
    ))
    return memGrowthKB, elapsedMs, envCalls
end

if benchOnly then
    local sys = loadRenderCoreSystem(nil)
    runBenchmark(sys)
    os.exit(0)
end

--------------------------------------------------------------------------------
-- 1. SceneList fade delegation, showNow, addBody, and non-RB fallback
--------------------------------------------------------------------------------
do
    local sys = loadRenderCoreSystem(nil)
    local loadEnvCalls = getenvCounts["MERIDIAN_TIMED_PASSES"] or 0
    check("MERIDIAN_TIMED_PASSES read once at module load", loadEnvCalls == 1, loadEnvCalls)

    check("bodyFade removed from RenderCoreSystem", rawget(sys, "bodyFade") == nil)
    check("bodyFadeA removed from RenderCoreSystem", rawget(sys, "bodyFadeA") == nil)
    check("bodyFadeB removed from RenderCoreSystem", rawget(sys, "bodyFadeB") == nil)

    mockConfig.render.fade.enabled = true
    mockConfig.render.fade.seconds = 0.25
    mockConfig.render.debug.timedPasses = false

    local eNonRb, _ = makeEntity(101, defaultMaterial, false, false)
    local eBody, _ = makeEntity(202, defaultMaterial, false, true)
    local eAtOnce, rAtOnce = makeEntity(303, defaultMaterial, true, true)
    local eSkipped, _ = makeEntity(404, defaultMaterial, false, true)
    local eTimed, _ = makeEntity(505, timedMaterial, false, true)
    activeEntities = { eNonRb, eBody, eAtOnce, eSkipped, eTimed }

    local mockScene = asMockScene(sys.scene)
    mockScene.bodyFadeById[202] = 0.4
    mockScene.bodyFadeById[303] = 0.0
    mockScene.bodyFadeById[505] = 0.6
    mockScene.skipBodyIds[404] = true

    resetGetenvCounts()

    -- Frame 1: setFade called before reset, showNow called for appearAtOnce,
    -- skipped addBody omitted, non-RB renders at fade 0.0.
    sys:buildPassLists(0.05)
    check("frame 1: setFade called before reset", mockScene.setFadeSeq < mockScene.resetSeq)
    check("frame 1: setFade received dt=0.05", approx(mockScene.lastFadeDt or -1, 0.05), mockScene.lastFadeDt)
    check("frame 1: setFade received seconds=0.25",
        approx(mockScene.lastFadeSeconds or -1, 0.25), mockScene.lastFadeSeconds)
    check("frame 1: showNow called once for appearAtOnce RB entity",
        mockScene.showNowCount == 1 and mockScene.showNowIds[303] == true, mockScene.showNowCount)
    check("frame 1: takeAppearAtOnce cleared atOnce", rAtOnce.atOnce == nil)

    local f1 = fadeByEntityId(sys.scene)
    check("frame 1: non-RB eNonRb renders at fade 0.0", approx(f1[101], 0.0), f1[101])
    check("frame 1: RB eBody preserves SceneList fade 0.4", approx(f1[202], 0.4), f1[202])
    check("frame 1: RB eAtOnce renders at fade 0.0", approx(f1[303], 0.0), f1[303])
    check("frame 1: nil addBody eSkipped not submitted", f1[404] == nil, f1[404])

    -- Frame 2: timed pass forwards t.fade from SceneList:addBody.
    mockConfig.render.debug.timedPasses = true
    sys:buildPassLists(0.05)
    local rings = sys.timedLists["Opaque.rings"]
    check("frame 2: timed list created and used", rings ~= nil and rings.used == true)
    local fTimed = fadeByEntityId(rings.list)
    check("frame 2: timed list received t.fade == 0.6", approx(fTimed[505], 0.6), fTimed[505])
    mockConfig.render.debug.timedPasses = false

    -- Frame 3: disabling fade passes seconds = 0 to setFade.
    mockConfig.render.fade.enabled = false
    sys:buildPassLists(0.05)
    check("frame 3: fade disabled passes seconds == 0",
        approx(mockScene.lastFadeSeconds or -1, 0.0), mockScene.lastFadeSeconds)

    -- Frame 4: dt == 0 passes dt = 0 to setFade.
    mockConfig.render.fade.enabled = true
    sys:buildPassLists(0)
    check("frame 4: dt == 0 passes dt == 0",
        approx(mockScene.lastFadeDt or -1, 0.0), mockScene.lastFadeDt)

    -- Zero os.getenv calls during all buildPassLists frames.
    check("zero os.getenv(MERIDIAN_TIMED_PASSES) calls across buildPassLists",
        (getenvCounts["MERIDIAN_TIMED_PASSES"] or 0) == 0,
        getenvCounts["MERIDIAN_TIMED_PASSES"])
end

--------------------------------------------------------------------------------
-- 2. MERIDIAN_TIMED_PASSES env caching vs Config.render.debug.timedPasses
--------------------------------------------------------------------------------
do
    local eTimed, _ = makeEntity(9001, timedMaterial, false)
    activeEntities = { eTimed }

    -- Case A: MERIDIAN_TIMED_PASSES = nil -> follows Config.render.debug.timedPasses at runtime.
    local sysNil = loadRenderCoreSystem(nil)
    resetGetenvCounts()

    mockConfig.render.debug.timedPasses = false
    sysNil:buildPassLists(0.016)
    check("env=nil, config=false: timed material goes to main scene",
        asMockScene(sysNil.scene).itemCount == 1 and next(sysNil.timedLists) == nil)

    mockConfig.render.debug.timedPasses = true
    sysNil:buildPassLists(0.016)
    local ringsNil = sysNil.timedLists["Opaque.rings"]
    check("env=nil, config=true: timed material goes to timedLists['Opaque.rings']",
        asMockScene(sysNil.scene).itemCount == 0
            and ringsNil ~= nil
            and ringsNil.used == true
            and asMockScene(ringsNil.list).itemCount == 1)

    mockConfig.render.debug.timedPasses = false
    sysNil:buildPassLists(0.016)
    check("env=nil, config toggled back to false: timed material returns to main scene",
        asMockScene(sysNil.scene).itemCount == 1 and ringsNil.used == false)
    check("env=nil: zero os.getenv calls during buildPassLists",
        (getenvCounts["MERIDIAN_TIMED_PASSES"] or 0) == 0)

    -- Case B: MERIDIAN_TIMED_PASSES = '1' -> always ON even when config=false.
    local sysOne = loadRenderCoreSystem("1")
    resetGetenvCounts()

    mockConfig.render.debug.timedPasses = false
    sysOne:buildPassLists(0.016)
    local ringsOne = sysOne.timedLists["Opaque.rings"]
    check("env='1', config=false: timed passes forced ON",
        asMockScene(sysOne.scene).itemCount == 0
            and ringsOne ~= nil
            and ringsOne.used == true)
    check("env='1': zero os.getenv calls during buildPassLists",
        (getenvCounts["MERIDIAN_TIMED_PASSES"] or 0) == 0)

    -- Case C: MERIDIAN_TIMED_PASSES = '0' -> always OFF even when config=true.
    local sysZero = loadRenderCoreSystem("0")
    resetGetenvCounts()

    mockConfig.render.debug.timedPasses = true
    sysZero:buildPassLists(0.016)
    check("env='0', config=true: timed passes forced OFF",
        asMockScene(sysZero.scene).itemCount == 1 and next(sysZero.timedLists) == nil)
    check("env='0': zero os.getenv calls during buildPassLists",
        (getenvCounts["MERIDIAN_TIMED_PASSES"] or 0) == 0)
end

--------------------------------------------------------------------------------
-- 3. Steady-state 1,000-frame x 500-entity memory & getenv verification
--------------------------------------------------------------------------------
do
    local sys = loadRenderCoreSystem(nil)
    local memGrowthKB, _, envCalls = runBenchmark(sys)
    check("steady-state benchmark makes zero os.getenv calls", envCalls == 0, envCalls)
    check("steady-state 1,000 frames x 500 entities has near-zero heap growth (< 16 KB)",
        memGrowthKB < 16.0, string.format("%.2f KB", memGrowthKB))
end

print(string.format("test-render-core-fade: ALL %d CHECKS PASSED.", passed))
