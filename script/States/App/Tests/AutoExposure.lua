--- Auto-exposure test (ExposureManager, include/exposure.glsl).
--- Feeds the meter uniform scenes (the scene buffer and the linear depth cleared to one value) at a fixed time
--- step and reads the adapted state back every frame. Checks:
---   - a surface at the key's luminance asks for 0 EV;
---   - black ground (a lava world's) is brightened blackDrop EV less than other ground, and none darkened;
---   - white ground (the G-buffer's lane, `meterWhite`) is exposed whiteLift EV over the same light on other ground,
---     by half of it where it fills half the view, but its highlights no further than whiteHeadroom over the key;
---   - a surface as dim as a night's asks for more (darkAdaptation of what it needs) and the exposure stops at
---     evMax, with the night look full;
---   - a surface as bright as a dusk's (cones seeing fully: over photopicLuminance) asks for all it needs, with no
---     night look;
---   - a bright surface stops at evMin;
---   - the backdrop alone (no depth: space) keeps 0 EV however dark it is;
---   - without a planet's ground in view, or with a small disc of one, a dark surface (a rock in space) is brightened
---     by spaceEvMax at most;
---   - with the config's strength the exposure goes only that share of the way in space, groundStrength of it over a
---     planet's ground (the other phases run at 1), and none with the player's setting at 0;
---   - the exposure adapts faster toward a brighter scene than toward a darker one (the time to go most
---     of the way, 1 - 1/e, is about tauBright and tauDark);
---   - the scene's compensation adds its EV;
---   - the local exposure (filter/exposure_local) leaves a uniform scene and space alone, and in a split scene
---     (a bright sky over dark ground) holds the sky down without moving the ground.
--- Logs `[AutoExposure]` lines, then PASS/FAIL. (Its cost: LTHEORY_EXPOSURE_AB in a real scene, see ExposureManager.)
---
--- Run: `ltr -e ./script/Main.lua AutoExposure` (tools/render_validation/auto_exposure_test.py)
local Application = require('States.Application')
local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
local ExposureManager = require('Modules.Rendering.Managers.ExposureManager')

---@class AutoExposure: Application
local AutoExposure = Subclass('AutoExposure', Application)

function AutoExposure:getTitle() return 'Auto-exposure' end

local DT = 1 / 60
-- The split scene: its size, and its halves' log2 luminance over the key
local SPLIT_W, SPLIT_H = 256, 144
local SPLIT_SKY, SPLIT_GROUND = 2, -4
local cfg -- Config.render.postFx.autoExposure, at init

-- The phases: each a uniform scene (its log2 luminance over the key, on a surface or on the backdrop) shown
-- for `frames`; `reset` starts it without adapting, `compensation` is the scene's bias.
local function phases()
    return {
        { name = 'key', lum = 0, surface = true, frames = 30, reset = true },
        -- Under dimLuminance (cd/m^2): a night
        { name = 'dark', lum = -16, surface = true, frames = 1200 },
        { name = 'bright', lum = 8, surface = true, frames = 300 },
        { name = 'neutral', lum = 0, surface = true, frames = 600 },
        { name = 'space', lum = -10, surface = false, frames = 30, reset = true },
        { name = 'compensated', lum = 0, surface = true, frames = 30, reset = true, compensation = 1 },
        -- White ground in the full light, a surface as bright that is none, and white over half of it
        { name = 'snow', lum = 1.5, surface = true, white = 1, frames = 30, reset = true },
        { name = 'cloud', lum = 1.5, surface = true, white = 0, frames = 30, reset = true },
        { name = 'space snow', lum = 1.5, surface = true, white = 1, ground = false, frames = 30, reset = true },
        { name = 'patches', lum = 1.5, surface = true, white = 0.5, frames = 30, reset = true },
        -- Ground under the key, black ground in the same light, and black ground over the key
        { name = 'dim ground', lum = -2.5, surface = true, white = 0, frames = 30, reset = true },
        { name = 'lava', lum = -2.5, surface = true, white = -1, frames = 30, reset = true },
        { name = 'lit lava', lum = 1.5, surface = true, white = -1, frames = 30, reset = true },
        -- Over photopicLuminance: a dusk
        { name = 'dusk', lum = -4, surface = true, frames = 30, reset = true },
        -- The same light on a rock in space, and one bright enough to be darkened
        { name = 'rock', lum = -4, surface = true, ground = false, frames = 30, reset = true },
        { name = 'rock and planet', lum = -4, surface = true, ground = 0.15, frames = 30, reset = true },
        { name = 'lit rock', lum = 3, surface = true, ground = false, frames = 30, reset = true },
        -- The bright rock at the config's own strength, over ground too, and with the player's setting at 0
        { name = 'calm rock', lum = 3, surface = true, ground = false, calm = 1, frames = 30, reset = true },
        { name = 'calm dark rock', lum = -4, surface = true, ground = false, calm = 1, frames = 30, reset = true },
        { name = 'calm ground', lum = 3, surface = true, calm = 1, frames = 30, reset = true },
        { name = 'steady', lum = 3, surface = true, calm = 0, frames = 30, reset = true },
        -- The upper half backdrop SPLIT_SKY EV over the key, the lower half a surface SPLIT_GROUND EV under it
        { name = 'split', split = true, frames = 60, reset = true },
    }
end

function AutoExposure:onInit()
    cfg = Config.render.postFx.autoExposure
    self.strength, self.groundStrength = cfg.strength, cfg.groundStrength
    self.rc = RenderCoreSystem
    self.phases = phases()
    self.phase, self.phaseFrame = 1, 0
    self.results = {}
    self.passDesc = RenderPassDesc.Create('AutoExposure')
    self.passDesc:backbuffer(self.resX, self.resY, LoadOp.Clear, 0, 0, 0, 1)
    self:makeSplit()
end

---The split scene's colour and linear depth: rows from the first, the first half backdrop (no depth), the
---second a surface.
function AutoExposure:makeSplit()
    local colour, depth = Bytes.Create(SPLIT_W * SPLIT_H * 16), Bytes.Create(SPLIT_W * SPLIT_H * 4)
    local sky, ground = 2 ^ (cfg.key + SPLIT_SKY), 2 ^ (cfg.key + SPLIT_GROUND)
    for y = 0, SPLIT_H - 1 do
        local isSky = y < SPLIT_H / 2
        local v = isSky and sky or ground
        for _ = 1, SPLIT_W do
            colour:writeF32(v)
            colour:writeF32(v)
            colour:writeF32(v)
            colour:writeF32(1)
            depth:writeF32(isSky and 0 or 10)
        end
    end
    self.splitScene = Tex2D.Create(SPLIT_W, SPLIT_H, TexFormat.RGBA32F)
    self.splitScene:setDataBytes(colour, PixelFormat.RGBA, DataFormat.Float)
    self.splitDepth = Tex2D.Create(SPLIT_W, SPLIT_H, TexFormat.R32F)
    self.splitDepth:setDataBytes(depth, PixelFormat.Red, DataFormat.Float)
end

---The local exposure's cell `x`, `y` (from 0): { surface EV, surface weight, backdrop EV, backdrop weight }.
local function readLocal(view, x, y)
    local bytes = Renderer:readSync(view, x, y, 1, 1, TexFormat.RGBA32F)
    bytes:setCursor(0)
    return { bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32() }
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

    cfg.strength = ph.calm and self.strength or 1
    cfg.groundStrength = ph.calm and self.groundStrength or 1
    GameState.render.autoExposure = ph.calm or 1
    local rc = self.rc
    local scene = rc.buffers[Enums.BufferName.buffer0]
    local depth = rc.buffers[Enums.BufferName.zBufferL]
    local w, h = rc.ssResX, rc.ssResY
    if ph.split then
        scene, depth, w, h = self.splitScene, self.splitDepth, SPLIT_W, SPLIT_H
    else
        local v = 2 ^ (cfg.key + ph.lum)
        scene:clear(v, v, v, 1)
        depth:clear(ph.surface and 10 or 0, 0, 0, 0)
    end
    -- A planet's ground (include/deferred: Material_NoShade, `setGroundWhite`)
    local normalMat = rc.buffers[Enums.BufferName.buffer1]
    local white = ph.white or 0
    normalMat:clear(0, 0, white < 0 and 3 - white or 2 + white, 0.375)
    if ph.surface ~= false and ph.ground ~= false then ExposureManager:groundInView(ph.ground) end
    ExposureManager:meterWhite(normalMat:mipView(0), w, h)
    if self.phaseFrame == 1 then
        if ph.reset then ExposureManager:reset() end
        ExposureManager:setCompensation(ph.compensation or 0)
        ph.start = self.last and self.last[2] or 0
    end

    local view, localView = ExposureManager:update(scene:mipView(0), depth:mipView(0), w, h, DT)
    local s = readState(view)
    self.last = s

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
        local gx = cfg.grid
        local gy = math.max(1, math.floor(gx * h / w + 0.5))
        self.results[ph.name] = { ev = s[2], target = s[4], night = s[3], settle = ph.settle,
            -- the local exposure in the middle of the upper and the lower quarter
            upper = readLocal(localView, math.floor(gx / 2), math.floor(gy / 4)),
            lower = readLocal(localView, math.floor(gx / 2), math.floor(3 * gy / 4)) }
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
        -- (in the full light its lift ends where its highlights are whiteHeadroom over the key)
        { 'white ground stays bright', near(r.snow.ev, math.min(cfg.whiteLift, cfg.whiteHeadroom) - 1.5, 0.05) },
        { 'none is looked for without ground', near(r['space snow'].ev, -1.5, 0.05) },
        { 'cloud tops do not', near(r.cloud.ev, -1.5, 0.05) },
        { 'half as white, half as much', near(r.patches.ev, 0.5 * cfg.whiteLift - 1.5, 0.05) },
        { 'black ground stays black', near(r['dim ground'].ev - r.lava.ev, cfg.blackDrop, 0.05) },
        { 'none is darkened for it', near(r['lit lava'].ev, -1.5, 0.05) },
        { 'dark stops at evMax', near(r.dark.ev, cfg.evMax, 0.05) },
        { 'dark is night', r.dark.night > 0.99 },
        { 'bright stops at evMin', near(r.bright.ev, cfg.evMin, 0.05) },
        { 'bright is day', r.bright.night < 0.01 },
        { 'space keeps 0 EV', near(r.space.ev, 0, 0.05) },
        { 'compensation adds 1 EV', near(r.compensated.ev, 1, 0.1) },
        -- (the highlights' level falls a little over the mean in its histogram bin: a few tenths short of 4)
        { 'dusk asks for all it needs', near(r.dusk.ev, 4, 0.3) },
        { 'dusk is day', r.dusk.night < 0.01 },
        { 'a rock in space stops at spaceEvMax', near(r.rock.ev, cfg.spaceEvMax, 0.05) },
        { 'a planet far behind it changes nothing', near(r['rock and planet'].ev, cfg.spaceEvMax, 0.05) },
        { 'a bright one is darkened as ever', near(r['lit rock'].ev, -3, 0.1) },
        { 'space follows by strength', near(r['calm rock'].ev, -3 * self.strength, 0.1) },
        { 'a dark one is brightened by strength', near(r['calm dark rock'].ev, cfg.spaceEvMax * self.strength, 0.05) },
        { 'ground follows by groundStrength', near(r['calm ground'].ev, -3 * self.groundStrength, 0.1) },
        { 'the setting at 0 keeps it steady', near(r.steady.ev, 0, 0.02) },
        { 'adapts to bright in about tauBright', near(r.bright.settle, cfg.tauBright, 0.3 * cfg.tauBright + 0.1) },
        { 'adapts to dark in about tauDark', near(r.neutral.settle, cfg.tauDark, 0.3 * cfg.tauDark + 0.1) },
    }
    if ExposureManager:isLocalEnabled() then
        local l = cfg.localExposure
        -- The split's level is the ground's (the backdrop counts by skyWeight), the sky SPLIT_SKY - SPLIT_GROUND
        -- EV over it, of which the local exposure takes off what is past the headroom, by highlightContrast
        local skyEv = -math.min((SPLIT_SKY - SPLIT_GROUND - cfg.headroom) * (1 - l.highlightContrast), l.maxDrop)
        local list = {
            { 'local: a uniform scene keeps its exposure', near(r.neutral.lower[1], 0, 0.02) },
            { 'local: space keeps its exposure', near(r.space.upper[3], 0, 0.02) },
            { 'local: the split sky is held down', near(r.split.upper[3], skyEv, 0.35) },
            { 'local: the split ground keeps its exposure', near(r.split.lower[1], 0, 0.2) },
        }
        for _, c in ipairs(list) do checks[#checks + 1] = c end
        Log.Info('[AutoExposure] LOCAL split sky=%.3f (expected %.3f) ground=%.3f ev=%.3f', r.split.upper[3], skyEv,
            r.split.lower[1], r.split.ev)
    end
    local ok = true
    for _, c in ipairs(checks) do
        Log.Info('[AutoExposure] %-36s %s', c[1], c[2] and 'ok' or 'FAIL')
        ok = ok and c[2]
    end
    Log.Info('[AutoExposure] RESULT key=%.3f snow=%.3f dark=%.3f bright=%.3f space=%.3f'
        .. ' compensated=%.3f settle_bright=%.3f settle_dark=%.3f', r.key.ev, r.snow.ev, r.dark.ev,
        r.bright.ev, r.space.ev, r.compensated.ev, r.bright.settle or -1, r.neutral.settle or -1)
    Log.Info('[AutoExposure] %s', ok and 'PASS' or 'FAIL')
    self:quit()
end

return AutoExposure
