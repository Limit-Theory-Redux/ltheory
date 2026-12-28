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
-- Seconds without a scene frame, over more than RESET_FRAMES presented frames, after which the next one
-- exposes at once (`update`): a cut. A single long frame (a hitch) is no cut.
local RESET_GAP = 0.5
local RESET_FRAMES = 3
-- Most seconds one frame adapts by: after a hitch the exposure moves by a step, not a jump
local MAX_STEP = 0.25
-- How fast the hold on the brightening (`holdBrightening`) follows what is asked for: the share of the way a second
local HOLD_RATE = 4
-- LTHEORY_EXPOSURE_LOG=<seconds>: log the meter's state that often (a readback, a few frames late)
local LOG_EVERY = tonumber(os.getenv('LTHEORY_EXPOSURE_LOG') or '')
-- LTHEORY_EXPOSURE_AB=<frames>: its cost, measured: on and off by turns that many frames each, the GPU's
-- frame time of each logged (the first frames of a turn left out: the stats come a few frames late)
local AB_FRAMES = tonumber(os.getenv('LTHEORY_EXPOSURE_AB') or '')
local AB_SKIP = 10
-- LTHEORY_EXPOSURE_AB_LOCAL=1: the A/B turns only the local exposure on and off, the auto exposure staying on
local AB_LOCAL = os.getenv('LTHEORY_EXPOSURE_AB_LOCAL') == '1'
-- LTHEORY_LOCAL_EXPOSURE=0|1: the local exposure off or on whatever the config says (for A/B captures)
local LOCAL_ENV = os.getenv('LTHEORY_LOCAL_EXPOSURE')

---Auto exposure: the scene's luminance metered on the GPU into a log2 histogram, the exposure adapted
---toward what it asks for over time, as an eye adapts (Config.render.postFx.autoExposure,
---include/exposure.glsl). Five small passes a frame, nothing read back to the CPU: the scene's
---composite (ui/composite) reads the adapted state, a texel, and exposes the scene with it before the
---post-processing and the HUD. A sixth makes the local exposure (filter/exposure_local, its config's
---`localExposure`): per cell of the meter's grid, how far the surfaces and the backdrop there are exposed
---off the frame's exposure, so a bright sky and dark ground under it both read.
---
---A scene sets its bias with `setCompensation` (EV, kept until changed).
---@class ExposureManager
---@overload fun(): ExposureManager
local ExposureManager = Class("ExposureManager", function(self)
    self.compensation = 0
    self.resetPending = true
    self.hold, self.holdWanted = 0, 0
    -- How large a planet's ground is in this frame's view (`groundInView`; 0: none), and whether its white ground
    -- is metered
    self.ground, self.whiteMetered = 0, false
    -- That size for the view `update` meters
    self.groundMetered = 0
    -- Whether this frame's view exposes as open space does whatever fills it (`exposeAsSpace`)
    self.asSpace = false
    self.logClock = 0
    ---@type table|nil the last state read back (`getState`)
    self.state = nil
end)

---Whether the exposure adapts: the config's switch, LTHEORY_AUTO_EXPOSURE, and off in captures.
---@return boolean
function ExposureManager:isEnabled()
    if self.abOff and not AB_LOCAL then return false end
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

---Holds the exposure back from brightening the view, by `share` (0..1; 1: never over the tonemap's own): a
---body that glows dimly fills it and should look dim, where the meter would bring it to any light's level.
---The largest share asked for since the last frame counts, eased in, and out again once none is asked for.
---@param share number
function ExposureManager:holdBrightening(share)
    self.holdWanted = math.max(self.holdWanted, share)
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
    t.white = dataTex(gx, gy, TexFormat.R32F)
    t.histogram = dataTex(BINS + 1, bands, TexFormat.RGBA32F)
    t.reduced = dataTex(BINS + 1, 1, TexFormat.RGBA32F)
    t.states = { dataTex(2, 1, TexFormat.RGBA32F), dataTex(2, 1, TexFormat.RGBA32F) }
    t.locals = { dataTex(gx, gy, TexFormat.RGBA32F), dataTex(gx, gy, TexFormat.RGBA32F) }
    t.meterDesc = passDesc('Exposure.meter', t.meter)
    t.whiteDesc = passDesc('Exposure.white', t.white)
    t.histogramDesc = passDesc('Exposure.histogram', t.histogram)
    t.reduceDesc = passDesc('Exposure.reduce', t.reduced)
    t.stateDesc = { passDesc('Exposure.adapt', t.states[1]), passDesc('Exposure.adapt', t.states[2]) }
    t.localDesc = { passDesc('Exposure.local', t.locals[1]), passDesc('Exposure.local', t.locals[2]) }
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

---The local exposure a composite reads with it off: one cell, 0 EV, no weight.
---@return TexView
function ExposureManager:neutralLocalView()
    if not self.neutralLocal then self.neutralLocal = dataTex(1, 1, TexFormat.RGBA32F) end
    return self.neutralLocal:view()
end

---Whether the local exposure runs (with the auto exposure): its config's switch, LTHEORY_LOCAL_EXPOSURE.
---@return boolean
function ExposureManager:isLocalEnabled()
    if self.abOff and AB_LOCAL then return false end
    if LOCAL_ENV == '0' then return false end
    if LOCAL_ENV == '1' then return true end
    local cfg = Config.render.postFx.autoExposure.localExposure
    return cfg ~= nil and cfg.enable == true
end

---Tells of a planet's ground in this frame's view, large enough to matter: without, no white ground is looked for.
---A view is brightened by the config's `spaceEvMax` at most, unless a planet fills it (`groundLo`..`groundHi`).
---@param radius? number its disc's radius in heights of the view (all of it when left out)
function ExposureManager:groundInView(radius)
    self.ground = math.max(self.ground, radius or math.huge)
end

---Has this frame's view brightened no further than open space (`spaceEvMax`), though a planet may fill it: the sky
---beside a dark ground keeps its own look, where the exposure would else rise for the ground.
function ExposureManager:exposeAsSpace()
    self.asSpace = true
end

---The most EV the view `update` meters is brightened by.
---@return number
function ExposureManager:liftMax()
    local cfg = Config.render.postFx.autoExposure
    if self.asSpace then return cfg.spaceEvMax end
    local t = Math.Clamp((self.groundMetered - cfg.groundLo) / (cfg.groundHi - cfg.groundLo), 0, 1)
    -- (past the clamps by the margin the adapted level has)
    return (Math.Lerp(cfg.spaceEvMax, math.max(cfg.evMax, cfg.nightHi) + 1, t))
end

---The share of the EV asked for that the exposure of the view `update` meters goes: the config's `strength` in
---space, `groundStrength` once a planet fills the view, times the player's setting.
---@return number
function ExposureManager:strength()
    local cfg = Config.render.postFx.autoExposure
    local t = Math.Clamp((self.groundMetered - cfg.groundLo) / (cfg.groundHi - cfg.groundLo), 0, 1)
    if self.asSpace then t = 0 end
    local wanted = Math.Clamp(tonumber(GameState.render.autoExposure) or 1, 0, 2)
    return Math.Clamp(Math.Lerp(cfg.strength, cfg.groundStrength, t) * wanted, 0, 1)
end

---Meters how much of the view is white ground, for this frame's `update`: called while the G-buffer still holds the
---surfaces (before the lighting's composite). A frame without ground in view (`groundInView`) has none and draws
---nothing here.
---@param normalMat TexView the G-buffer's normals and materials
---@param w number the scene's width (pixels)
---@param h number its height
function ExposureManager:meterWhite(normalMat, w, h)
    local ground = self.ground
    self.ground, self.groundMetered = 0, ground
    if ground == 0 or not self:isEnabled() then return end
    local t = self:targets(w, h)
    local pass = Renderer:beginPass(t.whiteDesc)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_white')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(normalMat, Samplers.Point)
    local p = pass:alloc(shader:blockType('Params'))
    p.grid.x, p.grid.y = t.gx, t.gy
    pass:drawFullscreen()
    pass:finish()
    self.whiteMetered = true
end

---Meters the scene and adapts the exposure (see the class); returns the state and the local exposure the
---composite reads.
---@param scene TexView the scene's HDR colour, before any exposure
---@param depth TexView its linear depth (0 where nothing was drawn: the backdrop)
---@param w number the scene's width (pixels)
---@param h number its height
---@param dt number seconds since the last frame, by the clock while the game stands still: 0 adapts nothing
---@return TexView state
---@return TexView localExposure
function ExposureManager:update(scene, depth, w, h, dt)
    if AB_FRAMES then self:abTick() end
    if not self:isEnabled() then
        self.resetPending, self.holdWanted = true, 0
        return self:neutralView(), self:neutralLocalView()
    end
    local lcfg = Config.render.postFx.autoExposure.localExposure
    local localOn = self:isLocalEnabled()
    local cfg = Config.render.postFx.autoExposure
    local t = self:targets(w, h)
    -- A gap in the scene's frames (a loading screen, a menu without the scene) is a cut
    local now, frame = Engine:getTime(), tonumber(Renderer:statsFrameCount())
    if self.lastUpdate and now - self.lastUpdate > RESET_GAP and frame - self.lastFrame > RESET_FRAMES then
        self.resetPending = true
    end
    self.lastUpdate, self.lastFrame = now, frame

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
        pass:setInputs(t.meter:view(), Samplers.Point, t.white:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.grid.x, p.grid.y = t.gx, t.gy
        p.whiteOn = self.whiteMetered and 1 or 0
        p.rowsPerBand = t.gy / t.bands
        pass:drawFullscreen()
        pass:finish()
    end

    do
        local pass = Renderer:beginPass(t.reduceDesc)
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_reduce')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(t.histogram:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.bands = t.bands
        pass:drawFullscreen()
        pass:finish()
    end

    -- (at once after a cut, as the exposure)
    local follow = self.resetPending and 1 or math.min(math.max(dt or 0, 0) * HOLD_RATE, 1)
    self.hold = self.hold + (self.holdWanted - self.hold) * follow
    self.holdWanted = 0

    local prev, nextIndex = t.states[t.flip], 3 - t.flip
    do
        local pass = Renderer:beginPass(t.stateDesc[nextIndex])
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_adapt')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(t.reduced:view(), Samplers.Point, prev:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.bands = 1
        p.dt = math.min(math.max(dt or 0, 0), MAX_STEP)
        p.reset = self.resetPending and 1 or 0
        p.key = cfg.key
        p.skyWeight = cfg.skyWeight
        p.lowCut, p.highCut = cfg.lowCut, cfg.highCut
        p.highlightShare, p.headroom = cfg.highlightShare, cfg.headroom
        p.darkAdaptation = cfg.darkAdaptation
        p.coverageLo, p.coverageHi = cfg.coverageLo, cfg.coverageHi
        p.evMin, p.evMax = cfg.evMin, cfg.evMax * (1 - self.hold)
        p.compensation = self.compensation
        p.tauBright, p.tauDark = cfg.tauBright, cfg.tauDark
        p.nightLo, p.nightHi = cfg.nightLo, cfg.nightHi
        p.localKnee = cfg.headroom
        p.localHighlightContrast = localOn and lcfg.highlightContrast or 1
        p.localMaxDrop = localOn and lcfg.maxDrop or 0
        p.luminanceLog2 = math.log(cfg.luminance) / math.log(2)
        p.photopicLog2 = math.log(cfg.photopicLuminance) / math.log(2)
        p.dimLog2 = math.log(cfg.dimLuminance) / math.log(2)
        p.whiteLift, p.whiteHeadroom = cfg.whiteLift, cfg.whiteHeadroom
        p.blackDrop = cfg.blackDrop
        p.liftMax = self:liftMax()
        p.strength = self:strength()
        pass:drawFullscreen()
        pass:finish()
    end

    local localView = self:neutralLocalView()
    if localOn then
        local pass = Renderer:beginPass(t.localDesc[nextIndex])
        local shader = Cache.Shader('fullscreen_ndc', 'filter/exposure_local')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(t.meter:view(), Samplers.Point, t.states[nextIndex]:view(), Samplers.Point,
            t.locals[t.flip]:view(), Samplers.Point)
        local p = pass:alloc(shader:blockType('Params'))
        p.dt = math.min(math.max(dt or 0, 0), MAX_STEP)
        p.reset = (self.resetPending or not self.localWasOn) and 1 or 0
        p.knee = cfg.headroom
        p.highlightContrast, p.shadowContrast = lcfg.highlightContrast, lcfg.shadowContrast
        p.maxDrop, p.maxLift = lcfg.maxDrop, lcfg.maxLift
        p.tau = lcfg.tau
        p.coverageLo, p.coverageHi = cfg.coverageLo, cfg.coverageHi
        pass:drawFullscreen()
        pass:finish()
        localView = t.locals[nextIndex]:view()
    end
    self.localWasOn = localOn
    t.flip = nextIndex
    self.whiteMetered, self.groundMetered, self.asSpace = false, 0, false
    self.resetPending = false

    if LOG_EVERY then self:logState(t.states[nextIndex], dt) end
    return t.states[nextIndex]:view(), localView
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
        Log.Info("[Exposure] A/B%s after %d turns: gpu on %.3f ms, off %.3f ms, cost %.3f ms",
            AB_LOCAL and " (local)" or "", turn,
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
        Log.Info("[Exposure] ev=%.2f adapted=%.2f target=%.2f night=%.2f level=%.2f highlights=%.2f coverage=%.3f",
            v[2], v[1], v[4], v[3], v[5], v[6], v[7])
    end
    self.logClock = self.logClock + (dt or 0)
    if not self.ticket and self.logClock >= LOG_EVERY then
        self.logClock = 0
        self.ticket = Renderer:readAsync(tex:view(), 0, 0, 2, 1, TexFormat.RGBA32F)
    end
end

return ExposureManager()
