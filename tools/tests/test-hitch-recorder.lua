#!/usr/bin/env luajit
-- Headless unit tests for HitchRecorder and RenderInfoOverlay telemetry integration.

---@type string
local repoRoot = (function()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-hitch%-recorder%.lua$") or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

local passed = 0
local failed = 0

---@param name string
---@param fn fun()
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. name .. "\n  " .. tostring(err) .. "\n")
    end
end

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if not cond then
        error(msg or "assertion failed", 2)
    end
end

---@param a number
---@param b number
---@param eps number|nil
---@param msg string
local function checkNear(a, b, eps, msg)
    local tol = eps or 1e-4
    if math.abs(a - b) > tol then
        error(string.format("%s: expected %.4f, got %.4f", msg, b, a), 2)
    end
end

-- Controllable fake Engine / Renderer / ProcessMemory / Window / GC / Font / TimeStamp / LuaTimers
---@class (exact) HitchTestFakeState
---@field now number
---@field rtFrame integer
---@field frameTimeUs integer
---@field recvWaitUs integer
---@field presentWaitUs integer
---@field mainWaitUs integer
---@field gpuAvailable boolean
---@field gpuTotalUs integer
---@field rssBytes integer
---@field peakRssBytes integer
---@field rssQueryCount integer
local fake = {
    now = 0.0,
    rtFrame = 10,
    frameTimeUs = 6000,
    recvWaitUs = 1000,
    presentWaitUs = 500,
    mainWaitUs = 2000,
    gpuAvailable = true,
    gpuTotalUs = 4200,
    rssBytes = 256 * 1024 * 1024,
    peakRssBytes = 320 * 1024 * 1024,
    rssQueryCount = 0,
}
---@type string[]
local logMessages = {}

HeadlessEnv.setGlobal("Log", {
    Info = function(fmt, ...)
        logMessages[#logMessages + 1] = string.format(fmt, ...)
    end,
    Warn = function(fmt, ...)
        logMessages[#logMessages + 1] = string.format(fmt, ...)
    end,
    Error = function(fmt, ...)
        logMessages[#logMessages + 1] = string.format(fmt, ...)
    end,
    Debug = function() end,
})

HeadlessEnv.setGlobal("Engine", {
    getTime = function() return fake.now end,
})

HeadlessEnv.setGlobal("Renderer", {
    statsFrameCount = function() return fake.rtFrame end,
    statsFrameTimeUs = function() return fake.frameTimeUs end,
    statsRecvWaitUs = function() return fake.recvWaitUs end,
    statsPresentWaitUs = function() return fake.presentWaitUs end,
    statsMainWaitUs = function() return fake.mainWaitUs end,
    statsGpuAvailable = function() return fake.gpuAvailable end,
    statsGpuTotalUs = function() return fake.gpuTotalUs end,
    statsGpuTotalSmoothUs = function() return fake.gpuTotalUs end,
    statsGpuBusyUs = function() return fake.gpuTotalUs end,
    statsGpuFrames = function() return fake.rtFrame end,
    statsGpuPassCount = function() return 0 end,
    statsDrawCalls = function() return 10 end,
    statsVertices = function() return 1000 end,
    statsImmVertices = function() return 50 end,
    statsCommands = function() return 20 end,
    statsPasses = function() return 2 end,
    statsPipelineSwitches = function() return 3 end,
    statsBindGroupSwitches = function() return 4 end,
    statsUniformBytes = function() return 4096 end,
    statsVertexBytes = function() return 8192 end,
    statsPipelines = function() return 5 end,
    statsSamplers = function() return 2 end,
    statsBindGroups = function() return 6 end,
    statsTextures = function() return 8 end,
    statsMeshes = function() return 4 end,
    statsTextureBytes = function() return 16 * 1024 * 1024 end,
    backendInfo = function() return "" end,
})

HeadlessEnv.setGlobal("ProcessMemory", {
    ResidentBytes = function()
        fake.rssQueryCount = fake.rssQueryCount + 1
        return fake.rssBytes
    end,
    PeakResidentBytes = function()
        return fake.peakRssBytes
    end,
})

HeadlessEnv.setGlobal("EventTunnelNames", {
    [1] = "PhysicsSystem:Sim",
    [2] = "RenderCoreSystem:PostRender",
})

HeadlessEnv.setGlobal("GC", {
    GetMemory = function() return 65536 end, -- 64 MB in KB
})

HeadlessEnv.setGlobal("PresentMode", { Vsync = 1, NoVsync = 2 })
HeadlessEnv.setGlobal("Window", {
    size = function() return { x = 1280, y = 720 } end,
    presentMode = function() return 1 end,
})

HeadlessEnv.setGlobal("Font", {
    Load = function()
        return {
            getLineHeight = function() return 14 end,
            getSize2 = function() return { x = 8, y = 14 } end,
            draw = function() end,
        }
    end,
})

HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        return { getElapsed = function() return 0.016 end }
    end,
})

HeadlessEnv.setGlobal("ffi", {
    string = function(s) return tostring(s or "") end,
})

HeadlessEnv.setPreload("Shared.Tools.LuaTimers", function()
    return {
        report = function() return {}, 16.0 end,
    }
end)

local HitchRecorder = require("Shared.Tools.HitchRecorder")

test("HitchRecorder defaults to disabled when envFloor is empty", function()
    local rec = HitchRecorder.new("")
    check(not rec.enabled, "expected disabled when envFloor is empty")
    check(not rec.envEnabled, "expected envEnabled false")
    check(rec.floorMs == 25, "expected default 25 ms floor")
end)

test("HitchRecorder parses numeric envFloor and non-numeric fallback", function()
    local rec40 = HitchRecorder.new("40")
    check(rec40.enabled, "expected enabled for '40'")
    check(rec40.envEnabled, "expected envEnabled true")
    check(rec40.floorMs == 40, "expected 40 ms floor")

    local recOn = HitchRecorder.new("on")
    check(recOn.enabled, "expected enabled for 'on'")
    check(recOn.floorMs == 25, "expected 25 ms fallback for non-numeric env")
end)

test("HitchRecorder gates on 25ms floor + 2x median and settles after 4 frames", function()
    fake.now = 10.0
    fake.rtFrame = 10
    logMessages = {}

    local rec = HitchRecorder.new("25")
    ---@type HitchReport[]
    local received = {}
    rec:listen(function(r) received[#received + 1] = r end)

    -- Warm up 12 steady 16 ms frames (median = 16 ms, 2x median = 32 ms)
    for _ = 1, 13 do
        rec:frameStart()
        rec:call(1, 0.005, 0)
        fake.now = fake.now + 0.012
        rec:frameEnd()
        fake.now = fake.now + 0.004
    end
    check(#received == 0, "expected no hitches during steady 16 ms frames")

    -- A 30 ms frame (> 25 ms floor, but <= 2 * 16 ms = 32 ms) should NOT trigger a hitch
    rec:frameStart()
    rec:call(1, 0.020, 0)
    fake.now = fake.now + 0.028
    rec:frameEnd()
    fake.now = fake.now + 0.002
    rec:frameStart() -- evaluates the 30 ms frame
    check(#rec.pending == 0, "expected 30 ms frame below 2x median not to hitch")

    -- A 45 ms frame (> 25 ms floor AND > 2 * 16 ms) SHOULD trigger a hitch
    rec:call(2, 0.030, 512)
    rec:mark("gc step", 0.010)
    fake.now = fake.now + 0.042
    rec:frameEnd()
    fake.now = fake.now + 0.003

    -- Next frameStart holds the hitch (due = frameNo + 4)
    rec:frameStart()
    check(#rec.pending == 1, "expected 1 pending hitch report")
    check(#received == 0, "expected report not yet emitted before 4 settle frames")

    -- Advance 3 settle frames with fresh render-thread stats
    for step = 1, 3 do
        fake.rtFrame = fake.rtFrame + 1
        fake.frameTimeUs = 9000 + step * 1000
        fake.recvWaitUs = 1000
        fake.presentWaitUs = 1500
        fake.gpuTotalUs = 5000 + step * 500
        fake.now = fake.now + 0.016
        rec:frameStart()
        check(#received == 0, "expected report still pending at settle frame " .. step)
    end

    -- 4th settle frame emits the report
    fake.rtFrame = fake.rtFrame + 1
    fake.frameTimeUs = 15000
    fake.recvWaitUs = 2000
    fake.presentWaitUs = 2500
    fake.gpuTotalUs = 7500
    fake.now = fake.now + 0.016
    rec:frameStart()

    check(#received == 1, "expected report emitted after 4 settle frames")
    local r = received[1]
    check(r.cause == "RenderCoreSystem:PostRender", "expected top subscriber RenderCoreSystem:PostRender, got " .. tostring(r.cause))
    check(r.section == "gc step", "expected top section gc step, got " .. tostring(r.section))
    checkNear(r.ms, 45.0, 0.1, "hitch ms")
    checkNear(r.execMs, 13.0, 0.1, "settled execMs")
    checkNear(r.presentMs, 2.5, 0.1, "settled presentMs")
    checkNear(r.gpuMs, 7.5, 0.1, "settled gpuMs")
    check(r.rtFrames == 4, "expected 4 settled rtFrames, got " .. tostring(r.rtFrames))
    check(HitchRecorder.causeOf(r) == "RenderCoreSystem:PostRender", "expected causeOf subscriber")
end)

test("HitchRecorder.causeOf attributes section, wait, and outside loop accurately", function()
    ---@type HitchReport
    local base = {
        number = 1, at = 1, ms = 60, median = 16, entries = {},
        loopMs = 40, outsideMs = 5, waitMs = 10, restMs = 10,
        due = 5, rtFrames = 4, execMs = 8, presentMs = 1, gpuMs = 4,
        cause = "PhysicsSystem:Sim", causeMs = 30, section = "gc step", sectionMs = 20,
    }
    -- sectionMs (20) >= 0.5 * causeMs (15) and >= ms/3 (20) => section wins
    check(HitchRecorder.causeOf(base) == "gc step", "expected gc step to win")

    base.cause = nil
    base.causeMs = 0
    base.section = nil
    base.sectionMs = 0
    base.waitMs = 40
    base.outsideMs = 5
    base.restMs = 5
    check(HitchRecorder.causeOf(base) == "waiting for the render thread", "expected render thread wait")
end)

test("HitchRecorder normal frames allocate no Lua tables", function()
    local rec = HitchRecorder.new("25")
    fake.now = 100.0
    -- Prime slots and full 120-frame ring buffer
    for _ = 1, 130 do
        rec:frameStart()
        rec:call(1, 0.002, 0)
        rec:mark("gc step", 0.001)
        fake.now = fake.now + 0.012
        rec:frameEnd()
        fake.now = fake.now + 0.004
    end

    if jit then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 200 do
        rec:frameStart()
        rec:call(1, 0.002, 0)
        rec:mark("gc step", 0.001)
        fake.now = fake.now + 0.012
        rec:frameEnd()
        fake.now = fake.now + 0.004
    end
    local deltaKb = collectgarbage("count") - before
    collectgarbage("restart")
    if jit then jit.on() end
    check(deltaKb < 2, string.format("expected ~0 KB allocated on normal frames, got %.2f KB", deltaKb))
end)

test("RenderInfoOverlay samples OS RSS at 2 Hz and manages HitchRecorder lifecycle", function()
    -- Reset singleton HitchRecorder to disabled (simulating MERIDIAN_HITCH_LOG unset)
    HitchRecorder:disable()
    local Overlay = require("Shared.Tools.RenderInfoOverlay")
    Overlay:init()
    check(not Overlay.visible, "overlay starts hidden when MERIDIAN_OVERLAY unset")
    check(not HitchRecorder.enabled, "HitchRecorder stays disabled while overlay is hidden")

    -- Opening overlay enables HitchRecorder
    Overlay:toggle()
    check(Overlay.visible, "overlay visible after toggle")
    check(HitchRecorder.enabled, "HitchRecorder enabled when overlay opens")
    check(Overlay.ownsHitchRecorder, "overlay owns HitchRecorder when env was unset")

    -- Memory sampling throttled to 2 Hz (0.5 s)
    fake.rssQueryCount = 0
    Overlay:sampleMemory(10.0)
    check(fake.rssQueryCount == 1, "expected initial RSS sample")
    Overlay:sampleMemory(10.2)
    check(fake.rssQueryCount == 1, "expected throttled within 0.5 s")
    Overlay:sampleMemory(10.5)
    check(fake.rssQueryCount == 2, "expected second RSS sample at +0.5 s")

    -- Inject a hitch and verify buildLines displays OS RSS, Peak, and Hitch cause
    fake.now = 50.0
    Overlay:onHitch({
        number = 1, at = 49.0, ms = 55.2, median = 16.0, entries = {},
        loopMs = 50, outsideMs = 2, waitMs = 3, restMs = 2,
        due = 5, rtFrames = 4, execMs = 8, presentMs = 1, gpuMs = 4,
        cause = "PhysicsSystem:Sim", causeMs = 42.0, section = nil, sectionMs = 0,
    })
    Overlay:buildLines()

    local sawRss, sawHeap, sawHitchCount, sawHitchCause = false, false, false, false
    for _, line in ipairs(Overlay.lines) do
        local txt = line[1]
        if txt:find("OS RSS", 1, true) and txt:find("Peak", 1, true) then sawRss = true end
        if txt:find("Lua Heap", 1, true) then sawHeap = true end
        if txt:find("Count 1", 1, true) and txt:find("55.2 ms", 1, true) then sawHitchCount = true end
        if txt:find("PhysicsSystem:Sim", 1, true) then sawHitchCause = true end
    end
    check(sawRss, "expected OS RSS and Peak line in overlay")
    check(sawHeap, "expected Lua Heap line in overlay")
    check(sawHitchCount, "expected hitch count and worst ms line in overlay")
    check(sawHitchCause, "expected hitch cause line in overlay")

    -- Closing overlay disables HitchRecorder because overlay owned it
    Overlay:toggle()
    check(not Overlay.visible, "overlay hidden after second toggle")
    check(not HitchRecorder.enabled, "HitchRecorder disabled when overlay closes without MERIDIAN_HITCH_LOG")

    -- When HitchRecorder was already enabled (MERIDIAN_HITCH_LOG set), closing overlay leaves it on
    HitchRecorder:enable(25)
    Overlay:toggle()
    check(not Overlay.ownsHitchRecorder, "overlay does not own pre-enabled HitchRecorder")
    Overlay:toggle()
    check(HitchRecorder.enabled, "HitchRecorder stays enabled when closed if pre-enabled")
    HitchRecorder:disable()
end)

print(string.format("test-hitch-recorder: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
