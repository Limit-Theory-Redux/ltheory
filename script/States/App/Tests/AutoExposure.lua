--- Auto-exposure test (ExposureManager, include/exposure.glsl).
--- Feeds the meter uniform scenes (the scene buffer and the linear depth cleared to one value) at a fixed time
--- step and reads the adapted state back every frame. Checks:
---   - a surface at the key's luminance asks for 0 EV;
---   - a dark surface asks for more and the exposure stops at evMax, with the night look full;
---   - a bright surface stops at evMin;
---   - the backdrop alone (no depth: space) keeps 0 EV however dark it is;
---   - the exposure adapts faster toward a brighter scene than toward a darker one (the time to go most
---     of the way, 1 - 1/e, is about tauBright and tauDark);
---   - the scene's compensation adds its EV.
--- Logs `[AutoExposure]` lines, then PASS/FAIL and the GPU time of the meter's passes.
---
--- Run: `ltr -e ./script/Main.lua AutoExposure` (tools/render_validation/auto_exposure_test.py)
local ffi = require('ffi')
local Application = require('States.Application')
local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
local ExposureManager = require('Modules.Rendering.Managers.ExposureManager')

---@class AutoExposure: Application
local AutoExposure = Subclass('AutoExposure', Application)

function AutoExposure:getTitle() return 'Auto-exposure' end

local DT = 1 / 60
local cfg -- Config.render.postFx.autoExposure, at init

-- The phases: each a uniform scene (its log2 luminance over the key, on a surface or on the backdrop) shown
-- for `frames`; `reset` starts it without adapting, `compensation` is the scene's bias.
local function phases()
    return {
        { name = 'key', lum = 0, surface = true, frames = 30, reset = true },
        { name = 'dark', lum = -8, surface = true, frames = 1200 },
        { name = 'bright', lum = 8, surface = true, frames = 300 },
        { name = 'neutral', lum = 0, surface = true, frames = 600 },
        { name = 'space', lum = -10, surface = false, frames = 30, reset = true },
        { name = 'compensated', lum = 0, surface = true, frames = 30, reset = true, compensation = 1 },
    }
end

function AutoExposure:onInit()
    cfg = Config.render.postFx.autoExposure
    self.rc = RenderCoreSystem
    self.phases = phases()
    self.phase, self.phaseFrame = 1, 0
    self.results = {}
    self.gpuUs, self.gpuFrames = 0, 0
    self.passDesc = RenderPassDesc.Create('AutoExposure')
    self.passDesc:backbuffer(self.resX, self.resY, LoadOp.Clear, 0, 0, 0, 1)
end

---The adapted state's two texels: { adapted, exposure, night, target, level, highlights, coverage, total }.
local function readState(view)
    local bytes = Renderer:readSync(view, 0, 0, 2, 1, TexFormat.RGBA32F)
    local v = {}
    bytes:setCursor(0)
    for i = 1, 8 do v[i] = bytes:readF32() end
    return v
end

function AutoExposure:onRender()
    local ph = self.phases[self.phase]
    if not ph then return end
    self.phaseFrame = self.phaseFrame + 1

    local rc = self.rc
    local scene = rc.buffers[Enums.BufferName.buffer0]
    local depth = rc.buffers[Enums.BufferName.zBufferL]
    local v = 2 ^ (cfg.key + ph.lum)
    scene:clear(v, v, v, 1)
    depth:clear(ph.surface and 10 or 0, 0, 0, 0)
    if self.phaseFrame == 1 then
        if ph.reset then ExposureManager:reset() end
        ExposureManager:setCompensation(ph.compensation or 0)
        ph.start = self.last and self.last[2] or 0
    end

    local view = ExposureManager:update(scene:mipView(0), depth:mipView(0), rc.ssResX, rc.ssResY, DT)
    local s = readState(view)
    self.last = s
    if Renderer:statsGpuAvailable() then
        for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
            if ffi.string(Renderer:statsGpuPassLabel(i)):find('^Exposure%.') then
                self.gpuUs = self.gpuUs + tonumber(Renderer:statsGpuPassUs(i))
            end
        end
        self.gpuFrames = self.gpuFrames + 1
    end

    -- The first time the exposure has gone 1 - 1/e of the way from where the phase started to where it ends
    local final = Math.Clamp(s[4], cfg.evMin, cfg.evMax)
    if not ph.settle and math.abs(final - ph.start) > 0.1
        and math.abs(s[2] - ph.start) >= (1 - math.exp(-1)) * math.abs(final - ph.start) then
        ph.settle = self.phaseFrame * DT
    end
    if self.phaseFrame % 30 == 0 or self.phaseFrame == ph.frames then
        Log.Info('[AutoExposure] %s frame=%d ev=%.3f adapted=%.3f target=%.3f night=%.3f level=%.3f coverage=%.3f',
            ph.name, self.phaseFrame, s[2], s[1], s[4], s[3], s[5], s[7])
    end
    if self.phaseFrame >= ph.frames then
        self.results[ph.name] = { ev = s[2], target = s[4], night = s[3], settle = ph.settle }
        self.phase, self.phaseFrame = self.phase + 1, 0
    end

    Renderer:beginPass(self.passDesc):finish()
end

function AutoExposure:eventLoop()
    Application.eventLoop(self)
    if self.phases[self.phase] then return end

    local r = self.results
    local function near(a, b, tol) return a ~= nil and math.abs(a - b) <= tol end
    local checks = {
        { 'key asks for 0 EV', near(r.key.ev, 0, 0.1) },
        { 'dark stops at evMax', near(r.dark.ev, cfg.evMax, 0.05) },
        { 'dark is night', r.dark.night > 0.99 },
        { 'bright stops at evMin', near(r.bright.ev, cfg.evMin, 0.05) },
        { 'bright is day', r.bright.night < 0.01 },
        { 'space keeps 0 EV', near(r.space.ev, 0, 0.05) },
        { 'compensation adds 1 EV', near(r.compensated.ev, 1, 0.1) },
        { 'adapts to bright in about tauBright', near(r.bright.settle, cfg.tauBright, 0.3 * cfg.tauBright + 0.1) },
        { 'adapts to dark in about tauDark', near(r.neutral.settle, cfg.tauDark, 0.3 * cfg.tauDark + 0.1) },
    }
    local ok = true
    for _, c in ipairs(checks) do
        Log.Info('[AutoExposure] %-36s %s', c[1], c[2] and 'ok' or 'FAIL')
        ok = ok and c[2]
    end
    Log.Info('[AutoExposure] RESULT key=%.3f dark=%.3f bright=%.3f space=%.3f compensated=%.3f'
        .. ' settle_bright=%.3f settle_dark=%.3f', r.key.ev, r.dark.ev, r.bright.ev, r.space.ev, r.compensated.ev,
        r.bright.settle or -1, r.neutral.settle or -1)
    if self.gpuFrames > 0 then
        Log.Info('[AutoExposure] meter_gpu_ms=%.4f (mean of %d frames)', self.gpuUs / self.gpuFrames / 1000,
            self.gpuFrames)
    end
    Log.Info('[AutoExposure] %s', ok and 'PASS' or 'FAIL')
    self:quit()
end

return AutoExposure
