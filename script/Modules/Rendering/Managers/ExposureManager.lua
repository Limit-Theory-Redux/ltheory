local ffi       = require("ffi")
local Cache     = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

-- The fullscreen passes' pipeline state (see RenderCoreSystem's FullscreenState)
---@type PipelineState
local FullscreenState = { vertex = VertexLayout.Fullscreen }

-- include/exposure.glsl: kExposureBins
local BINS = 64

-- Captures run on a fixed time step and compare pixels: they keep the tonemap's own exposure unless
-- LTHEORY_AUTO_EXPOSURE=1 asks for it; LTHEORY_AUTO_EXPOSURE=0 turns it off for any run.
local ENV = os.getenv('LTHEORY_AUTO_EXPOSURE')
local CAPTURE = os.getenv('LTHEORY_CAPTURE') ~= nil
-- Seconds without a scene frame after which the next one exposes at once (`update`)
local RESET_GAP = 0.5
-- LTHEORY_EXPOSURE_LOG=<seconds>: log the meter's state that often (a readback, a few frames late)
local LOG_EVERY = tonumber(os.getenv('LTHEORY_EXPOSURE_LOG') or '')
-- LTHEORY_EXPOSURE_AB=<frames>: its cost, measured: on and off by turns that many frames each, the GPU's
-- frame time of each logged (the first frames of a turn left out: the stats come a few frames late)
local AB_FRAMES = tonumber(os.getenv('LTHEORY_EXPOSURE_AB') or '')
local AB_SKIP = 10

---Auto exposure: the scene's luminance metered on the GPU into a log2 histogram, the exposure adapted
---toward what it asks for over time, as an eye adapts (Config.render.postFx.autoExposure,
---include/exposure.glsl). Three small passes a frame, nothing read back to the CPU: the scene's
---composite (ui/composite) reads the adapted state, a texel, and exposes the scene with it before the
---post-processing and the HUD.
---
---A scene sets its bias with `setCompensation` (EV, kept until changed).
---@class ExposureManager
---@overload fun(): ExposureManager
local ExposureManager = Class("ExposureManager", function(self)
    self.compensation = 0
    self.resetPending = true
    self.logClock = 0
    ---@type table|nil the last state read back (`getState`)
    self.state = nil
end)

---Whether the exposure adapts: the config's switch, LTHEORY_AUTO_EXPOSURE, and off in captures.
---@return boolean
function ExposureManager:isEnabled()
    if self.abOff then return false end
    if ENV == '0' then return false end
    if ENV == '1' then return true end
    if CAPTURE then return false end
    return Config.render.postFx.autoExposure.enable == true
end

---Sets the scene's exposure compensation: EV added to the adapted exposure (after its clamps). Kept until
---set again; 0 is none.
---@param ev number
function ExposureManager:setCompensation(ev)
    self.compensation = ev or 0
end

---@return number
function ExposureManager:getCompensation()
    return self.compensation
end

---Makes the next frame expose at once for what it shows, without adapting to it: after a cut (a load,
---a jump, a camera switch to elsewhere).
function ExposureManager:reset()
    self.resetPending = true
end

---The last state read back with LTHEORY_EXPOSURE_LOG (nil without it): { adapted, exposure, night,
---target (EV), level, highlights (log2 luminance), coverage, total }.
---@return table|nil
function ExposureManager:getState()
    return self.state
end

---A texture made for the meter's passes: read with texelFetch only, rendered to, cleared to 0.
local function dataTex(w, h, fmt)
    local t = Tex2D.Create(w, h, fmt, { usage = bit.bor(TexUsage.Data, TexUsage.Attachment, TexUsage.CopySrc) })
    t:clear(0, 0, 0, 0)
    return t
end

local function passDesc(label, tex)
    local desc = RenderPassDesc.Create(label)
    desc:color(0, tex:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
    return desc
end

---The meter's textures for a view of `w` x `h` (its grid follows the view's aspect).
---@param w number
---@param h number
---@return table
function ExposureManager:targets(w, h)
    local cfg = Config.render.postFx.autoExposure
    local gx = cfg.grid
    local gy = math.max(1, math.floor(gx * h / w + 0.5))
    local bands = math.min(cfg.bands, gy)
    local t = self.tex
    if t and t.gx == gx and t.gy == gy and t.bands == bands then return t end
    t = { gx = gx, gy = gy, bands = bands, flip = 1 }
    t.meter = dataTex(gx, gy, TexFormat.RGBA32F)
    t.histogram = dataTex(BINS + 1, bands, TexFormat.RG32F)
    t.states = { dataTex(2, 1, TexFormat.RGBA32F), dataTex(2, 1, TexFormat.RGBA32F) }
    t.meterDesc = passDesc('Exposure.meter', t.meter)
    t.histogramDesc = passDesc('Exposure.histogram', t.histogram)
    t.stateDesc = { passDesc('Exposure.adapt', t.states[1]), passDesc('Exposure.adapt', t.states[2]) }
    self.tex = t
    -- The state starts over with the new textures
    self.resetPending = true
    return t
end

---The state a composite reads with auto exposure off: 0 EV, no night look.
---@return TexView
function ExposureManager:neutralView()
    if not self.neutral then self.neutral = dataTex(2, 1, TexFormat.RGBA32F) end
    return self.neutral:view()
end

---Meters the scene and adapts the exposure (see the class); returns the state the composite reads.
---@param scene TexView the scene's HDR colour, before any exposure
---@param depth TexView its linear depth (0 where nothing was drawn: the backdrop)
---@param w number the scene's width (pixels)
---@param h number its height
---@param dt number seconds since the last frame
---@return TexView
function ExposureManager:update(scene, depth, w, h, dt)
    if AB_FRAMES then self:abTick() end
    if not self:isEnabled() then
        self.resetPending = true
        return self:neutralView()
    end
    local cfg = Config.render.postFx.autoExposure
    local t = self:targets(w, h)
    -- A gap in the scene's frames (a loading screen, a menu without the scene) is a cut
    local now = Engine:getTime()
    if self.lastUpdate and now - self.lastUpdate > RESET_GAP then self.resetPending = true end
    self.lastUpdate = now

    do
        local pass = Renderer:beginPass(t.meterDesc)
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_meter')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(scene, Samplers.LinearClamp, depth, Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.grid.x, p.grid.y = t.gx, t.gy
        p.centreWeight = cfg.centreWeight
        pass:drawFullscreen()
        pass:finish()
    end

    do
        local pass = Renderer:beginPass(t.histogramDesc)
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_histogram')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(t.meter:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.grid.x, p.grid.y = t.gx, t.gy
        p.rowsPerBand = t.gy / t.bands
        pass:drawFullscreen()
        pass:finish()
    end

    local prev, nextIndex = t.states[t.flip], 3 - t.flip
    do
        local pass = Renderer:beginPass(t.stateDesc[nextIndex])
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_adapt')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(t.histogram:view(), Samplers.Point, prev:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.bands = t.bands
        p.dt = math.max(dt or 0, 0)
        p.reset = self.resetPending and 1 or 0
        p.key = cfg.key
        p.skyWeight = cfg.skyWeight
        p.lowCut, p.highCut = cfg.lowCut, cfg.highCut
        p.highlightShare, p.headroom = cfg.highlightShare, cfg.headroom
        p.coverageLo, p.coverageHi = cfg.coverageLo, cfg.coverageHi
        p.evMin, p.evMax = cfg.evMin, cfg.evMax
        p.compensation = self.compensation
        p.tauBright, p.tauDark = cfg.tauBright, cfg.tauDark
        p.nightLo, p.nightHi = cfg.nightLo, cfg.nightHi
        pass:drawFullscreen()
        pass:finish()
    end
    t.flip = nextIndex
    self.resetPending = false

    if LOG_EVERY then self:logState(t.states[nextIndex], dt) end
    return t.states[nextIndex]:view()
end

---LTHEORY_EXPOSURE_AB: turns the exposure on and off by turns and logs the GPU's frame time of each.
function ExposureManager:abTick()
    local ab = self.ab or { frame = 0, on = 0, onN = 0, off = 0, offN = 0 }
    self.ab = ab
    ab.frame = ab.frame + 1
    local turn = math.floor((ab.frame - 1) / AB_FRAMES)
    local inTurn = (ab.frame - 1) % AB_FRAMES
    if inTurn >= AB_SKIP and Renderer:statsGpuAvailable() then
        local us = tonumber(Renderer:statsGpuTotalUs())
        if self.abOff then ab.off, ab.offN = ab.off + us, ab.offN + 1 else ab.on, ab.onN = ab.on + us, ab.onN + 1 end
    end
    if inTurn == 0 and turn > 0 and turn % 2 == 0 and ab.onN > 0 and ab.offN > 0 then
        Log.Info("[Exposure] A/B after %d turns: gpu on %.3f ms, off %.3f ms, cost %.3f ms", turn,
            ab.on / ab.onN / 1000, ab.off / ab.offN / 1000, (ab.on / ab.onN - ab.off / ab.offN) / 1000)
    end
    self.abOff = turn % 2 == 1
end

---Fills the Params of ui/composite: the night look's settings.
---@param p ffi.cdata*
function ExposureManager:fillComposite(p)
    local cfg = Config.render.postFx.autoExposure
    local tint = cfg.nightTint
    p.nightTint.x, p.nightTint.y, p.nightTint.z = tint[1], tint[2], tint[3]
    p.nightStrength = cfg.nightStrength
    p.coneLo, p.coneHi = cfg.coneLo, cfg.coneHi
end

---LTHEORY_EXPOSURE_LOG: reads the state back every LOG_EVERY seconds and logs it (into `state`).
---@param tex Tex2D
---@param dt number
function ExposureManager:logState(tex, dt)
    -- The GPU time of the meter's passes (and of the composite that applies it)
    if Renderer:statsGpuAvailable() then
        local gpu = self.gpu or { frames = 0, meter = 0, composite = 0 }
        self.gpu = gpu
        gpu.frames = gpu.frames + 1
        for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
            local label = ffi.string(Renderer:statsGpuPassLabel(i))
            if label:find('^Exposure%.') then
                gpu.meter = gpu.meter + tonumber(Renderer:statsGpuPassUs(i))
            elseif label == 'UI.Composite' then
                gpu.composite = gpu.composite + tonumber(Renderer:statsGpuPassUs(i))
            end
        end
    end
    local ticket = self.ticket
    if ticket and ticket:ready() then
        local bytes = ticket:data()
        ticket:free()
        self.ticket = nil
        local v = {}
        bytes:setCursor(0)
        for i = 1, 8 do v[i] = bytes:readF32() end
        self.state = { adapted = v[1], exposure = v[2], night = v[3], target = v[4],
            level = v[5], highlights = v[6], coverage = v[7], total = v[8] }
        local gpu = self.gpu
        local meterMs, compositeMs = 0, 0
        if gpu and gpu.frames > 0 then
            meterMs, compositeMs = gpu.meter / gpu.frames / 1000, gpu.composite / gpu.frames / 1000
            self.gpu = nil
        end
        Log.Info("[Exposure] ev=%.2f adapted=%.2f target=%.2f night=%.2f level=%.2f highlights=%.2f coverage=%.3f"
            .. " gpu meter=%.3f ms composite=%.3f ms", v[2], v[1], v[4], v[3], v[5], v[6], v[7], meterMs, compositeMs)
    end
    self.logClock = self.logClock + (dt or 0)
    if not self.ticket and self.logClock >= LOG_EVERY then
        self.logClock = 0
        self.ticket = Renderer:readAsync(tex:view(), 0, 0, 2, 1, TexFormat.RGBA32F)
    end
end

return ExposureManager()
