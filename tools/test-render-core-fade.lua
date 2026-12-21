--[[----------------------------------------------------------------------------
  test-render-core-fade: headless regression tests and steady-state benchmark
  for RenderCoreSystem:buildPassLists body fade double-buffering and
  MERIDIAN_TIMED_PASSES environment variable caching.

  Verifies:
    1. First-frame fadeVal == 0.0 for initially visible mesh entities.
    2. Newly appearing entities fade in linearly from 1.0 to 0.0.
    3. RenderComponent:appearAtOnce() / takeAppearAtOnce() skips fade-in once.
    4. Hiding and re-showing an entity restarts fade-in from 1.0 (verifying
       hash keys are cleared even with TableEx.lua's array-only table.clear).
    5. Disabling fade (Config.render.fade.enabled = false or dt == 0) resets
       self.bodyFade = nil so re-enabling preserves first-frame opacity (0.0).
    6. Double-buffer reuse: self.bodyFade strictly alternates between
       self.bodyFadeA and self.bodyFadeB.
    7. MERIDIAN_TIMED_PASSES ('1', '0', nil) vs Config.render.debug.timedPasses
       runtime toggling, with zero os.getenv calls during buildPassLists.
    8. Steady-state benchmark: 1,000 frames x 500 visible mesh entities with
       zero os.getenv calls and stable Lua heap (collectgarbage('count')).

  Usage:
      luajit tools/test-render-core-fade.lua
      luajit tools/test-render-core-fade.lua --bench-only

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@class MockTransform
---@field cx number
---@field cy number
---@field cz number
---@field scale number
---@field fade number
---@field index integer
---@field world { m: number[] }

---@class MockSceneItem
---@field index integer
---@field mesh Mesh
---@field material MaterialInstance
---@field entity MockEntity

---@class MockSceneList
---@field transformCount integer
---@field itemCount integer
---@field transforms MockTransform[]
---@field items MockSceneItem[]
---@field reset fun(self: MockSceneList)
---@field setDots fun(self: MockSceneList, belowPx: number, abovePx: number, cullPx: number, pxPerRad: number)
---@field addTransform fun(self: MockSceneList): MockTransform
---@field addItem fun(self: MockSceneList, index: integer, mesh: Mesh, material: MaterialInstance, entity: MockEntity)

---@class MockEntity
---@field id integer
---@field _rend RenderComponent
---@field get fun(self: MockEntity, comp: Component): RenderComponent|nil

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
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-render%-core%-fade%.lua$")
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
        reset = function(self)
            self.transformCount = 0
            self.itemCount = 0
        end,
        setDots = function() end,
        addTransform = function(self)
            local n = self.transformCount + 1
            self.transformCount = n
            local t = self.transforms[n]
            if not t then
                t = { cx = 0, cy = 0, cz = 0, scale = -1, fade = 0, index = n, world = { m = {} } }
                self.transforms[n] = t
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
local defaultMesh = ({ name = "hull" }) --[[@as Mesh]]

---@param id integer
---@param material MaterialInstance|nil
---@param atOnce boolean
---@return MockEntity, RenderComponent
local function makeEntity(id, material, atOnce)
    local rend = RenderComp({ { mesh = defaultMesh, material = material or defaultMaterial } })
    if atOnce then
        rend:appearAtOnce()
    end
    ---@type MockEntity
    local ent = {
        id = id,
        _rend = rend,
        get = function(self, comp)
            if comp == RenderComp then return self._rend end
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
-- 1. First-frame opacity, newly appearing fade-in, appearAtOnce, hide/reappear
--------------------------------------------------------------------------------
do
    local sys = loadRenderCoreSystem(nil)
    local loadEnvCalls = getenvCounts["MERIDIAN_TIMED_PASSES"] or 0
    check("MERIDIAN_TIMED_PASSES read once at module load", loadEnvCalls == 1, loadEnvCalls)

    check("bodyFade starts nil", sys.bodyFade == nil)
    check("bodyFadeA and bodyFadeB are distinct preallocated tables",
        type(sys.bodyFadeA) == "table" and type(sys.bodyFadeB) == "table" and sys.bodyFadeA ~= sys.bodyFadeB)

    mockConfig.render.fade.enabled = true
    mockConfig.render.fade.seconds = 0.25
    mockConfig.render.debug.timedPasses = false

    local e1, r1 = makeEntity(101, defaultMaterial, false)
    local e2, _ = makeEntity(202, defaultMaterial, false)
    activeEntities = { e1, e2 }

    resetGetenvCounts()

    -- Frame 1: initially visible entities render at fadeVal == 0.0 (no pop-in).
    sys:buildPassLists(0.05)
    local f1 = fadeByEntityId(sys.scene)
    check("frame 1: e1 fadeVal == 0.0", approx(f1[101], 0.0), f1[101])
    check("frame 1: e2 fadeVal == 0.0", approx(f1[202], 0.0), f1[202])
    check("frame 1: self.bodyFade uses bodyFadeA", sys.bodyFade == sys.bodyFadeA)

    -- Frame 2: e3 appears normally (fadeVal == 1.0), e4 appears with appearAtOnce (fadeVal == 0.0).
    local e3, _ = makeEntity(303, defaultMaterial, false)
    local e4, r4 = makeEntity(404, defaultMaterial, true)
    activeEntities = { e1, e2, e3, e4 }

    sys:buildPassLists(0.05)
    local f2 = fadeByEntityId(sys.scene)
    check("frame 2: existing e1 stays 0.0", approx(f2[101], 0.0), f2[101])
    check("frame 2: new e3 starts fade-in at 1.0", approx(f2[303], 1.0), f2[303])
    check("frame 2: appearAtOnce e4 starts at 0.0", approx(f2[404], 0.0), f2[404])
    check("frame 2: takeAppearAtOnce cleared e4.atOnce", r4.atOnce == nil)
    check("frame 2: self.bodyFade swaps to bodyFadeB", sys.bodyFade == sys.bodyFadeB)

    -- Frame 3: dt = 0.10 -> fadeStep = 0.10 / 0.25 = 0.40 -> e3 fades to 0.60.
    sys:buildPassLists(0.10)
    local f3 = fadeByEntityId(sys.scene)
    check("frame 3: e3 fades from 1.0 to 0.6", approx(f3[303], 0.6), f3[303])
    check("frame 3: self.bodyFade swaps back to bodyFadeA", sys.bodyFade == sys.bodyFadeA)

    -- Frame 4: dt = 0.20 -> fadeStep = 0.80 -> e3 clamps to 0.0.
    sys:buildPassLists(0.20)
    local f4 = fadeByEntityId(sys.scene)
    check("frame 4: e3 clamps to 0.0", approx(f4[303], 0.0), f4[303])
    check("frame 4: self.bodyFade swaps to bodyFadeB", sys.bodyFade == sys.bodyFadeB)

    -- Frame 5: hide e1 -> e1 is omitted from bodyFadeA.
    r1:setVisible(false)
    sys:buildPassLists(0.05)
    local f5 = fadeByEntityId(sys.scene)
    check("frame 5: hidden e1 not submitted", f5[101] == nil, f5[101])
    check("frame 5: hidden e1 not present in active bodyFade",
        sys.bodyFade ~= nil and sys.bodyFade[101] == nil,
        sys.bodyFade and sys.bodyFade[101])

    -- Frame 6: show e1 again -> must fade in from 1.0 (not stale 0.0 from bodyFadeB!).
    r1:setVisible(true)
    sys:buildPassLists(0.05)
    local f6 = fadeByEntityId(sys.scene)
    check("frame 6: reappearing e1 starts fade-in at 1.0", approx(f6[101], 1.0), f6[101])

    -- Frame 7: e1 continues fading down.
    sys:buildPassLists(0.05)
    local f7 = fadeByEntityId(sys.scene)
    check("frame 7: reappearing e1 fades to 0.8", approx(f7[101], 0.8), f7[101])

    -- Frame 8: disable fade -> self.bodyFade resets to nil, all visible render at 0.0.
    mockConfig.render.fade.enabled = false
    sys:buildPassLists(0.05)
    local f8 = fadeByEntityId(sys.scene)
    check("frame 8: fade disabled sets bodyFade = nil", sys.bodyFade == nil)
    check("frame 8: fade disabled renders at 0.0", approx(f8[101], 0.0), f8[101])

    -- Frame 9: re-enable fade with a brand new entity e5 -> prevFade is nil so all render at 0.0.
    mockConfig.render.fade.enabled = true
    local e5, _ = makeEntity(505, defaultMaterial, false)
    activeEntities = { e1, e2, e3, e4, e5 }
    sys:buildPassLists(0.05)
    local f9 = fadeByEntityId(sys.scene)
    check("frame 9: re-enabled fade treats all visible entities as first-frame (0.0)",
        approx(f9[101], 0.0) and approx(f9[505], 0.0), tostring(f9[101]) .. ", " .. tostring(f9[505]))
    check("frame 9: self.bodyFade reuses bodyFadeA", sys.bodyFade == sys.bodyFadeA)

    -- Frame 10: dt == 0 disables fade for that frame and resets self.bodyFade = nil.
    sys:buildPassLists(0)
    check("frame 10: dt == 0 resets bodyFade = nil", sys.bodyFade == nil)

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
