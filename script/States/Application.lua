local Bindings = require('States.ApplicationBindings')
local ShaderHotReload = require('Render.ShaderHotReload')
local ShaderErrorOverlay = require('Shared.Tools.ShaderErrorOverlay')
local RenderInfoOverlay = require('Shared.Tools.RenderInfoOverlay')
local PerfPanel = require('Shared.Tools.PerfPanel')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local HitchRecorder = require("Shared.Tools.HitchRecorder")
local GpuTimingLog = require("Shared.Tools.GpuTimingLog")
local FrameTimeLog = require("Shared.Tools.FrameTimeLog")
local StartupWindow = require("Shared.Tools.StartupWindow")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- The frame stages a fixed step (`Application.fixedSimStepS`) applies to and runs again (made on first
-- use: the engine's `FrameStage` is there by then).
local SIM_STAGES = nil
local RENDER_STAGES = nil

---An event of a simulation stage under a fixed step: what an `EventData` answers, with the step as
---its time.
---@class FixedStepEvent
---@overload fun(self: FixedStepEvent, dt: number, stage: integer, tunnelId: integer): FixedStepEvent class internal
---@overload fun(dt: number, stage: integer, tunnelId: integer): FixedStepEvent class external
local FixedStepEvent = Class("FixedStepEvent", function(self, dt, stage, tunnelId)
    self.dt, self.stage, self.tunnel = dt, stage, tunnelId
end)

function FixedStepEvent:deltaTime() return self.dt end
function FixedStepEvent:frameStage() return self.stage end
function FixedStepEvent:tunnelId() return self.tunnel end
function FixedStepEvent:payload() return nil end

---@class Application
local Application = Class("Application", function(self) end)

-- Opt-in deterministic screenshot capture (render validation):
--   LTHEORY_CAPTURE=<out.png>   save the final backbuffer after frame N and exit
--   LTHEORY_CAPTURE_FRAME=<n>   frame to capture (default 120)
--   LTHEORY_CAPTURE_EXTRA_FRAMES=<a,b,...>  also save frames a, b, ... (each < n) to
--                               <out>_f<a>.png, ... in the same run (one launch, several phases)
--   LTHEORY_CAPTURE_SIZE=<w>x<h> window size (default 1280x720)
--   LTHEORY_CAPTURE_GC_FRAME=<g> run a full Lua GC at frame g (catches GPU resources whose
--                               only strong reference was a collected Lua object)
-- Also fixes the window size and (engine-side) the frame delta time.
local CAPTURE_SIZE_X, CAPTURE_SIZE_Y = 1280, 720
do
    local w, h = (os.getenv('LTHEORY_CAPTURE_SIZE') or ''):match('^(%d+)x(%d+)$')
    if w then CAPTURE_SIZE_X, CAPTURE_SIZE_Y = tonumber(w), tonumber(h) end
end

function Application:getDefaultSize()
    if self.captureMode then return CAPTURE_SIZE_X, CAPTURE_SIZE_Y end
    return Config.render.window.defaultResX, Config.render.window.defaultResY
end

-- Explicit window title, or nil to keep the engine's title.
---@return string|nil
function Application:getTitle()
    return nil
end

function Application:getWindowMode()
    return Bit.Or32(WindowMode.Shown, WindowMode.Resizable)
end

function Application:onInit() end
function Application:onDraw() end
function Application:onResize(sx, sy) end
function Application:onExit() end

-- Ends the run after this frame; the process exits with `code`.
---@param code integer|nil process exit code, `Core.ExitCode.Success` by default
function Application:quit(code)
    if self.jitProfiling then
        require("jit.p").stop()
        self.jitProfiling = false
    end
    Engine:exitWithCode(code or Core.ExitCode.Success)
end

-- LTHEORY_JIT_PROFILE=<file>: LuaJIT's sampling profiler (jit.p) writes where the Lua time went to
-- the file when the app quits, from frame LTHEORY_JIT_PROFILE_FROM on (0 by default), with the
-- options of LTHEORY_JIT_PROFILE_MODE ("Fm1": functions with their module, at least 1% shown).
function Application:jitProfileFrame()
    local path = os.getenv("LTHEORY_JIT_PROFILE")
    if not path or self.jitProfiling ~= nil then return end
    self.jitProfileFrames = (self.jitProfileFrames or 0) + 1
    if self.jitProfileFrames < (tonumber(os.getenv("LTHEORY_JIT_PROFILE_FROM")) or 0) then return end
    require("jit.p").start(os.getenv("LTHEORY_JIT_PROFILE_MODE") or "Fm1", path)
    self.jitProfiling = true
end

function Application:toggleFullscreen()
    GameState.render.fullscreen = not GameState.render.fullscreen
    Window:setFullscreen(GameState.render.fullscreen, GameState.render.fullscreenExclusive)
end

function Application:togglePause()
    if GameState.paused then
        GameState.paused = false
        if not GameState.panelActive and not GameState.debug.instantJobs then
            Input:setCursorVisible(false)
        end
    else
        GameState.paused = true
        Input:setCursorVisible(true)
    end
end

function Application:toggleHUD() end

function Application:eventLoop()
    if not self.eventsRegistered then
        self:registerEvents()
        self.eventsRegistered = true
    end

    HitchRecorder:frameStart()
    PerfPanel:tick()
    EventBus:startEventIteration()
    SubscriberProfile:frame()
    GpuTimingLog:frame()
    FrameTimeLog:frame()
    StartupWindow.frame()
    self:jitProfileFrame()

    -- With a fixed step (`fixedSimStepS`), the simulation's stages see that step instead of the
    -- frame's time, and run `simStepsPerFrame` times a frame: the frame's stage subscriptions are
    -- noted and run again after it. Events dispatched with a payload (a navigation order's end, say)
    -- are delivered once, as the bus gives them.
    local step = self.fixedSimStepS
    local replay = step and {} or nil
    if not SIM_STAGES then
        SIM_STAGES = { [FrameStage.PreSim] = true, [FrameStage.Sim] = true, [FrameStage.PostSim] = true }
        RENDER_STAGES = { [FrameStage.PreRender] = true, [FrameStage.Render] = true, [FrameStage.PostRender] = true }
    end
    -- A held simulation (`GameState:HoldSim`) skips its stages from the moment it is held; input
    -- and rendering run.
    local eventData, payload = EventBus:nextEvent()
    while eventData ~= nil do
        -- EventBus:unsubscribe drops the Lua handler at once, but the bus only
        -- removes the subscriber at the next startEventIteration: the rest of
        -- this frame can still deliver events for a tunnel that has no handler.
        local tunnelId = eventData:tunnelId()
        local tunnel = EventTunnels[tunnelId]
        local stage = tunnel and eventData:frameStage()
        if tunnel and GameState.simHolds > 0 and SIM_STAGES[stage] then
            tunnel = nil
        end
        -- A held scene (`GameState:HoldScene`): its render stages reach the application alone, and
        -- what runs whatever the scene.
        if tunnel and GameState.sceneHolds > 0 and RENDER_STAGES[stage] then
            local owner = EventTunnelOwners[tunnelId]
            -- A jump's lane (`GameState.lane`) has the systems that draw the ship's travel run in it.
            if owner ~= self and not (owner and (owner.runsWithoutScene or (GameState.lane and owner.runsInLane))) then
                tunnel = nil
            end
        end
        if tunnel then
            if step and SIM_STAGES[stage] then
                if payload == nil then replay[#replay + 1] = { tunnelId = tunnelId, stage = stage } end
                self:callTunnel(tunnelId, tunnel, FixedStepEvent(step, stage, tunnelId), payload)
            else
                self:callTunnel(tunnelId, tunnel, eventData, payload)
            end
        end
        eventData, payload = EventBus:nextEvent()
    end
    if replay and GameState.simHolds == 0 then
        for _ = 2, self.simStepsPerFrame or 1 do
            for _, entry in ipairs(replay) do
                local tunnel = EventTunnels[entry.tunnelId]
                if tunnel then
                    self:callTunnel(entry.tunnelId, tunnel, FixedStepEvent(step, entry.stage, entry.tunnelId), nil)
                end
            end
        end
    end
    -- Work spread over frames, within its budget, after the frame's own.
    FrameScheduler:run()
    HitchRecorder:frameEnd()
end

---Calls an event's Lua handler, timed when the subscriber profile is on.
---@param tunnelId integer
---@param tunnel function
function Application:callTunnel(tunnelId, tunnel, eventData, payload)
    if SubscriberProfile.enabled then
        SubscriberProfile:call(tunnelId, tunnel, eventData, payload)
    else
        tunnel(eventData, payload)
    end
end

function Application:appInit()
    ShaderHotReload:init()

    self.eventsRegistered = false
    self.capturePath = os.getenv('LTHEORY_CAPTURE')
    self.captureMode = self.capturePath ~= nil
    self.captureFrame = tonumber(os.getenv('LTHEORY_CAPTURE_FRAME')) or 120
    self.captureGcFrame = tonumber(os.getenv('LTHEORY_CAPTURE_GC_FRAME'))
    self.captureExtraFrames = {}
    for f in (os.getenv('LTHEORY_CAPTURE_EXTRA_FRAMES') or ''):gmatch('%d+') do
        self.captureExtraFrames[tonumber(f)] = true
    end
    self.frameCount = 0
    self.resX, self.resY = self:getDefaultSize()

    local title = self:getTitle()
    if title then Window:setTitle(title) end
    Window:setCenteredPosition()
    Window:setSize(self.resX, self.resY)

    self.audio = Audio.Create()
    GameState.audio.manager = self.audio
    GameState.render.gameWindow = Window
    Window:setPresentMode(GameState.render.presentMode)

    if Config.jit.profile and Config.jit.profileInit then Jit.StartProfile() end

    -- Settings
    self.profilerFont = Font.Load('NovaMono', 10)
    RenderInfoOverlay:init()
    PerfPanel:init(self.captureMode)
    self.lastUpdate = TimeStamp.Now()
    self.profiling = false
    self.toggleProfiler = false

    -- GC CONTROL: Disable automatic collection
    GC.Stop()
    -- Threshold for the manual drain (Application:onPostRender). Fixed
    -- 64 MB was below the game's real steady-state heap (66-90 MB), so
    -- GC.Step ran every frame draining overshoot at a constant ~12-15 ms
    -- tax (measured in the benchmark perf work). Instead of chasing a
    -- magic constant, track the heap high-water mark and only start
    -- collecting when memory GROWS beyond the previous peak: a state that
    -- has settled (menu idle, gameplay cruise) stops paying the tax
    -- entirely, while genuine growth (world gen, ship spawning) still
    -- gets collected.
    self.gcThresholdKB = Config.gc and Config.gc.thresholdKB or 0 -- 0 = adaptive
    self.gcAdaptive = self.gcThresholdKB == 0
    self.gcHighWaterMark = nil -- set on first onPostRender

    self:onInit()
    self:onResize(self.resX, self.resY)

    if Config.jit.dumpasm then Jit.StartDump() end
    if Config.jit.profile and not Config.jit.profileInit then Jit.StartProfile() end
    if Config.jit.verbose then Jit.StartVerbose() end

    Window:cursor():setGrabMode(CursorGrabMode.Confined)
    Window:cursor():setGrabMode(CursorGrabMode.None)
    Window:setCursorPosition(Vec2f(self.resX / 2, self.resY / 2))
end

function Application:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.Sim, self, self.onSim)
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    EventBus:subscribe(Event.Render, self, self.onRender)
    EventBus:subscribe(Event.PostRender, self, self.onPostRender)
    EventBus:subscribe(Event.PreInput, self, self.onPreInput)
    EventBus:subscribe(Event.Input, self, self.onInput)
    EventBus:subscribe(Event.PostInput, self, self.onPostInput)
end

function Application:onPreSim(data) end
function Application:onSim(data) end
function Application:onPostSim(data) end

function Application:onPreRender(data)
    ShaderHotReload:update()

    -- Dashboard toggle requests are picked up here (same safe point as the
    -- F10 binding): the profiler must only be toggled from the main thread
    -- outside any active scope, never from the HTTP thread.
    if Profiler.PendingToggle() then
        self.toggleProfiler = true
    end

    if self.toggleProfiler then
        self.toggleProfiler = false
        self.profiling = not self.profiling
        if self.profiling then Profiler.Enable() else Profiler.Disable() end
    end

    Profiler.SetValue('gcmem', GC.GetMemory())
    Profiler.Begin('App.onPreRender')

    if GameState.paused then
        self.timeScale = 0.0
    else
        self.timeScale = GameState.timeScale
    end

    if Bindings.timeAccelDown() and not self:capturesText() then
        self.timeScale = GameState.debug.timeAccelFactor
    end

    if self.timeScale ~= EventBus:getTimeScale() then
        EventBus:setTimeScale(self.timeScale)
    end

    local timeScaledDt = data:deltaTime()

    if GameState.player.humanPlayer and GameState.player.humanPlayer:getRoot().update then
        GameState.player.humanPlayer:getRoot():update(timeScaledDt)
        GameState.render.uiCanvas:update(timeScaledDt)
    end

    do
        Profiler.SetValue('gcmem', GC.GetMemory())
        Profiler.Begin('App.onResize')
        -- GameState.render.resX/resY are the window's size, so they follow it whenever they differ
        -- from it, not only after a resize: they start as user.ini's resolution, which the window
        -- may open without (a capture's fixed size; fullscreen on a screen of another size).
        local size = Window:size()
        local render = GameState.render
        if size.x ~= self.resX or size.y ~= self.resY or size.x ~= render.resX or size.y ~= render.resY then
            self.resX = size.x
            self.resY = size.y
            render.resX = self.resX
            render.resY = self.resY
            self:onResize(self.resX, self.resY)
        end
        Profiler.End()
    end
    Profiler.End()
end

function Application:onRender(data)
    Profiler.SetValue('gcmem', GC.GetMemory())
    Profiler.Begin('App.onRender')

    Profiler.End()
end

-- GC headroom above the baseline: half the heap, at least 8 MB. A fixed 8 MB on a heap of 100 MB or more
-- started a new cycle almost at once after each one ended, so the whole heap was marked over and over.
local GC_MARGIN_KB = 8192
local function marginFor(heapKB)
    return math.max(GC_MARGIN_KB, heapKB * 0.5)
end

function Application:onPostRender(data)
    Profiler.SetValue('gcmem', GC.GetMemory())
    Profiler.Begin('App.onPostRender')

    local currentMem = GC.GetMemory()

    -- Initialize previous memory if needed
    if not self.prevMem then
        self.prevMem = currentMem
    end

    -- Adaptive threshold (gcThresholdKB == 0): baseline follows the heap.
    -- The threshold is set ONCE (first frame) from the initial heap, then
    -- re-baselined only AFTER a completed collect (see below). It must
    -- NOT be refreshed every frame: that would keep the threshold glued
    -- to currentMem + margin, so the heap is always BELOW it, cleaning
    -- never starts, GC.Step never runs, and the Lua heap grows unbounded
    -- (measured ~30 MB/s -> 3 GB in minutes).
    if self.gcAdaptive and self.gcThresholdKB == 0 then
        self.gcThresholdKB = currentMem + marginFor(currentMem)
    end

    -- Start cleaning if memory exceeds threshold
    if not self.cleaning and currentMem > self.gcThresholdKB then
        self.cleaning = true
        GC.debug.spreadFrames = 0 -- reset frame counter for new cycle
    end

    if self.cleaning then
        Profiler.Begin('GC.Step')

        -- GC work a frame is bounded by time (`GC.StepFor`), not by an amount of memory. Steps sized in KB
        -- became long pauses on a large heap: LuaJIT does GC work in proportion to the KB asked, in one go.
        --
        -- A cycle must still end within a few frames. Its last step (LuaJIT's atomic phase) can't be split, and
        -- it re-scans every table written while the cycle ran, so a cycle spread over dozens of frames ends in
        -- one long pause. So the budget grows with each frame the cycle has run
        -- (`spreadFrames`), and with the overshoot above the threshold for a heap that allocates fast. A small
        -- heap finishes its cycle inside the base budget and pays no more.
        --
        -- Past one margin of overshoot the cap gives way: the budget grows with the overshoot without limit. If
        -- the game allocates faster than the capped budget collects, the heap would otherwise grow for good (and
        -- with it the Rust memory that finalizers free). Longer frames are the price; the heap stays bounded.
        local GC_BUDGET_MS, GC_BUDGET_MAX_MS, GC_BUDGET_GROWTH_MS, GC_CHUNK_KB = 2, 16, 2, 32
        local overshoot = math.max(0, currentMem - self.gcThresholdKB)
        local pressure = overshoot / marginFor(self.gcThresholdKB)
        local budgetMs = math.min(GC_BUDGET_MAX_MS, GC_BUDGET_MS + GC_BUDGET_GROWTH_MS * GC.debug.spreadFrames
            + (GC_BUDGET_MAX_MS - GC_BUDGET_MS) * math.min(1, pressure))
        if pressure > 1 then
            budgetMs = GC_BUDGET_MAX_MS * pressure
            if not self.gcBehindWarned then
                self.gcBehindWarned = true
                Log.Warn("GC is behind the allocation rate: heap %.0f MB, %.1fx its margin over the threshold; "
                    .. "stepping %.0f ms a frame until it catches up", currentMem / 1024, pressure, budgetMs)
            end
        end

        local stepStart = Engine:getTime()
        local done = GC.StepFor(budgetMs, GC_CHUNK_KB)
        SubscriberProfile:mark("gc step", stepStart)
        if done then
            self.cleaning = false
            self.gcBehindWarned = false
            -- Re-baseline the adaptive threshold after a completed
            -- collect: memory now sits at the post-collect level; the
            -- next drain should only fire when the heap GROWS beyond
            -- it again (by the margin), not on the very next frame.
            if self.gcAdaptive then
                local heap = GC.GetMemory()
                self.gcThresholdKB = heap + marginFor(heap)
            end
        end

        -- **! seems to be a bug: engine restarts GC on collect, so we stop it again**
        GC.Stop()

        Profiler.End()
    end

    -- Update previous memory for next frame
    self.prevMem = currentMem

    -- Expose debug values to profiler/UI
    Profiler.SetValue('gc_debug_stepSize', GC.debug.stepSize)
    Profiler.SetValue('gc_debug_lastMem', GC.debug.lastMem)
    Profiler.SetValue('gc_debug_emergencyTriggered', GC.debug.emergencyTriggered and 1 or 0)
    Profiler.SetValue('gc_debug_spreadFrames', GC.debug.spreadFrames)

    self:immediateUI(function()
        ShaderErrorOverlay:draw()
        if self.doScreenshot then
            self.doScreenshot = false
            ScreenCap()
        end
    end)

    self:drawOverlays(data:deltaTime())

    Profiler.End()

    if self.captureMode then self:captureTick() end

    -- Flush accumulated scope frame-times into the totals once per frame.
    -- Without this, every scope's total stays 0 and the printed table is
    -- empty (begin/end only accumulate into scope.frame).
    Profiler.LoopMarker()
end

---The overlays, drawn last, on top: the render info overlay (hidden in capture mode unless
---LTHEORY_OVERLAY=1, so validation captures stay identical) and the performance panel
---(Settings > Interface, `ltr --perf-panel`) in the bottom-right corner.
---@param dt number seconds since the last frame
function Application:drawOverlays(dt)
    RenderInfoOverlay:tick()
    GeneralActions.RenderInfoOverlay:update(dt)
    if GeneralActions.RenderInfoOverlay:isPressed() then RenderInfoOverlay:toggle() end
    if RenderInfoOverlay.visible and (not self.captureMode or RenderInfoOverlay.forced) then
        self:immediateUI(function() RenderInfoOverlay:draw() end)
    end
    if PerfPanel.active then self:immediateUI(function() PerfPanel:draw() end) end
end

function Application:captureTick()
    self.frameCount = self.frameCount + 1
    -- A size set before the OS window exists can be lost (the window opens at
    -- its default 1280x720): ask again once it is up, until frame 10.
    if self.frameCount <= 10 and (Window:width() ~= CAPTURE_SIZE_X or Window:height() ~= CAPTURE_SIZE_Y) then
        if self.frameCount == 10 then
            Log.Warn('CAPTURE_SIZE: window is %dx%d, wanted %dx%d', Window:width(), Window:height(),
                CAPTURE_SIZE_X, CAPTURE_SIZE_Y)
        else
            Window:setSize(CAPTURE_SIZE_X, CAPTURE_SIZE_Y)
        end
    end
    -- Wall-clock timing over the second half of the run (first half is warmup; at least frame 1)
    local half = math.max(1, math.floor(self.captureFrame / 2))
    if self.frameCount == half then
        self.captureStart = TimeStamp.Now()
        self.captureAcc = {
            lastFrame = -1, recv = {}, present = {}, busy = {}, commands = {}, draws = {}, mainWait = {}, gpu = {},
            gpuFrame = -1,
        }
    elseif self.frameCount > half and self.captureAcc then
        -- Per-frame render-thread stats (of the previous completed frame), averaged below
        local acc = self.captureAcc
        local rtFrame = tonumber(Renderer:statsFrameCount())
        if rtFrame ~= acc.lastFrame then -- skip ticks without a new render-thread frame
            acc.lastFrame = rtFrame
            table.insert(acc.recv, tonumber(Renderer:statsRecvWaitUs()))
            table.insert(acc.present, tonumber(Renderer:statsPresentWaitUs()))
            table.insert(acc.busy, tonumber(Renderer:statsFrameTimeUs()))
            table.insert(acc.commands, tonumber(Renderer:statsCommands()))
            table.insert(acc.draws, tonumber(Renderer:statsDrawCalls()))
            table.insert(acc.mainWait, tonumber(Renderer:statsMainWaitUs()))
        end
        local gpuFrame = tonumber(Renderer:statsGpuFrames()) -- GPU timings arrive a few frames late
        if gpuFrame ~= acc.gpuFrame then
            acc.gpuFrame = gpuFrame
            table.insert(acc.gpu, tonumber(Renderer:statsGpuTotalUs()))
        end
    end
    if self.frameCount == self.captureGcFrame then
        collectgarbage('collect')
        collectgarbage('collect') -- second pass runs the finalizers queued by the first
        Log.Info('CAPTURE_GC frame=%d mem_kb=%.0f', self.frameCount, collectgarbage('count'))
    end
    if self.captureExtraFrames[self.frameCount] then
        self:captureSave((self.capturePath:gsub('%.png$', '')) .. '_f' .. self.frameCount .. '.png')
    end
    if self.captureDone or self.frameCount < self.captureFrame then return end
    self.captureDone = true

    self:captureSave(self.capturePath)

    -- RenderCoreSystem's smoothed FPS is derived from the fixed capture dt, so
    -- report real wall-clock frame time measured here instead.
    local frames = self.frameCount - math.max(1, math.floor(self.captureFrame / 2))
    local ft = frames > 0 and self.captureStart:getElapsed() * 1000 / frames or 0
    local fps = ft > 0 and 1000 / ft or 0
    -- Producer/consumer balance: share of the frame the render thread spent
    -- not executing/presenting (>= 15% idle => Lua/main thread is the bottleneck).
    -- Medians (microseconds -> ms) so one-off hitches don't skew the balance.
    local function median(t)
        table.sort(t)
        return t[math.floor(#t / 2) + 1] or 0
    end
    local acc = self.captureAcc
    local recvMs, mainWaitMs = median(acc.recv) / 1000, median(acc.mainWait) / 1000
    local execMs = median(acc.busy) / 1000 - recvMs -- render-thread time spent executing commands
    local presentMs = median(acc.present) / 1000
    local idlePct = ft > 0 and math.max(0, 100 * (1 - (execMs + presentMs) / ft)) or 0
    -- GPU time (median of the measured frames; -1 / none when the backend has no timestamps)
    local gpuMs, gpuTop = -1, 'none'
    if Renderer:statsGpuAvailable() and #acc.gpu > 0 then
        gpuMs = median(acc.gpu) / 1000
        gpuTop = ffi.string(Renderer:statsGpuSummary(3))
        if gpuTop == '' then gpuTop = 'none' end
    end
    Log.Info('CAPTURE frame=%d fps=%.1f frametime_ms=%.2f render_thread_ms=%.2f render_recv_wait_ms=%.2f'
        .. ' render_idle_pct=%.1f render_exec_ms=%.2f render_present_ms=%.2f main_wait_ms=%.2f'
        .. ' commands_per_frame=%d draw_calls=%.0f vertices=%d bound=%s gpu_ms=%.2f gpu_top=%s path=%s',
        self.frameCount, fps, ft, tonumber(Renderer:statsFrameTimeUs()) / 1000,
        recvMs, idlePct, execMs, presentMs, mainWaitMs, median(acc.commands), median(acc.draws),
        tonumber(Renderer:statsVertices()), idlePct >= 15 and 'producer' or 'consumer', gpuMs, gpuTop, self.capturePath)
    self:quit()
end

--- Save the backbuffer of the current capture frame to `path`, logging the
--- frame's frustum cull stats (when the state renders through RenderCoreSystem).
function Application:captureSave(path)
    -- A minimized window has no backbuffer to read (ScreenCapture would save 1x1):
    -- save nothing, so the runner reports the image as missing instead of diffing it.
    if Window:width() < 2 or Window:height() < 2 then
        Log.Warn('CAPTURE_SKIPPED frame=%d: window is minimized (%dx%d), nothing saved to %s',
            self.frameCount, Window:width(), Window:height(), path)
        return
    end
    Renderer:sync()
    Window:beginDraw() -- ScreenCapture reads the open pass target's size of the backbuffer (readSync)
    local tex = Tex2D.ScreenCapture()
    Window:endDraw()
    tex:save(path)
    local ok, rcs = pcall(require, 'Modules.Rendering.Systems.RenderCoreSystem')
    local cs = ok and rcs.getCullStats and rcs:getCullStats()
    if cs then
        Log.Info('CAPTURE_CULL frame=%d submitted=%d culled=%d visible=%d'
            .. ' window=%dx%d physical=%dx%d scale=%.2f path=%s',
            self.frameCount, cs.submitted or -1, cs.culled or -1, cs.visible or -1, Window:width(), Window:height(),
            Window:physicalWidth(), Window:physicalHeight(), Window:scaleFactor(), path)
    end
end

function Application:onPreInput(data) end

function Application:onInput(data)
    Profiler.SetValue('gcmem', GC.GetMemory())
    Profiler.Begin('App.onInput')
    self:handleAppInput()
    Profiler.End()
end

--- App-wide keys. An app state that defines onInput replaces Application:onInput
--- (they share one table), so it has to call this itself.
---@return boolean consumed true when the shader error overlay took the input
function Application:handleAppInput()
    if ShaderErrorOverlay:handleInput() then return true end

    -- While something takes typed text, the hotkeys on letters leave them to it.
    local typing = self:capturesText()

    if Input:isKeyboardAltDown() and Input:isPressed(Button.KeyboardQ) then self:quit() end
    if Input:isPressed(Bindings.Exit) then self:quit() end

    if Input:isPressed(Bindings.ToggleProfiler) then
        self.toggleProfiler = true
    end

    if Input:isPressed(Bindings.Screenshot) then
        self.doScreenshot = true
    end

    if Input:isPressed(Bindings.ToggleFullscreen) then self:toggleFullscreen() end

    if not typing and Input:isPressed(Bindings.Pause) and GameState:GetCurrentState() == Enums.GameStates.InGame then
        self:togglePause()
    end

    if not typing and not Gui:hasActiveInput() then
        if Input:isPressed(Bindings.ToggleWireframe) then
            GameState.debug.physics.drawWireframes = not GameState.debug.physics.drawWireframes
        end

        if Input:isPressed(Bindings.ToggleMetrics) then
            GameState.debug.metricsEnabled = not GameState.debug.metricsEnabled
        end

        GeneralActions.ToggleHUD:update(0)
        if GeneralActions.ToggleHUD:isPressed() then self:toggleHUD() end
    end

    if GameState.render.uiCanvas ~= nil then
        GameState.render.uiCanvas:input()
    end

    return false
end

--- Whether something drawn by the app itself is taking typed text (a text field of the GUI says so
--- through `Gui:hasActiveInput`): the app's letter hotkeys then stay out of its way.
---@return boolean
function Application:capturesText()
    return false
end

function Application:onPostInput(data) end

function Application:doExit()
    if self.profiling then Profiler.Disable() end
    if Config.jit.dumpasm then Jit.StopDump() end
    if Config.jit.profile then Jit.StopProfile() end
    if Config.jit.verbose then Jit.StopVerbose() end

    -- Final collection before exit
    GC.Collect()

    self:onExit()
end

---@param renderFn function render function for immediate ui
function Application:immediateUI(renderFn)
    -- Re-open backbuffer for immediate UI
    Window:beginDraw()
    ClipRect.PushDisabled()

    -- An error in the drawing is reported and passed on, after the backbuffer's pass is closed:
    -- a pass left open would end the frame in an engine panic in place of the error.
    local ok = xpcall(renderFn, ErrorHandler)

    -- Close again
    ClipRect.Pop()
    Window:endDraw()
    if not ok then error("the immediate UI's drawing failed (reported above)", 0) end
end

return Application
