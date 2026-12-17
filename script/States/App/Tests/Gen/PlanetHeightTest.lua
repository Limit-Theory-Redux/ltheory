-- A terrain planet's one height function (include/planet_height) as the bake, the shading and the CPU
-- see it (`PlanetHeight`):
-- - a patch over a whole face at the bake's size, with no detail, holds the baked face's height and
--   variation texel for texel (both drawn as RGBA16F), on every face of several worlds, a world carved by its
--   drainage's valleys among them (`PlanetDrainage`);
-- - the detail: none at the bake's footprint; close up, relief round the terrain's height, more of it on
--   high ground than on low, and 0 on average over a face's land (so fading it in leaves the ground
--   where it was);
-- - a request read a few frames later (`request`, `poll`) gives the heights read at once (`readNow`).
--
--   LTHEORY_PLANET_HEIGHT_SIZE   the bake's size (default 64)
local Application  = require('States.Application')
local PlanetLook   = require('Modules.CelestialObjects.PlanetLook')
local PlanetHeight = require('Modules.CelestialObjects.PlanetHeight')
local PlanetDrainage = require('Modules.CelestialObjects.PlanetDrainage')

---@class PlanetHeightTest: Application
local PlanetHeightTest = Subclass('PlanetHeightTest', Application)

local SIZE = tonumber(os.getenv('LTHEORY_PLANET_HEIGHT_SIZE')) or 64
-- A footprint far past every detail octave's wavelength: the bake's surface.
local NO_DETAIL = 1e9
-- A close patch: its size over the face's uv, its texels and their footprint (radians).
local CLOSE_SPAN, CLOSE_N, CLOSE_FOOT = 0.002, 32, 1e-6
-- Texels a side of the face whose land the detail's mean is taken over.
local MEAN_N = 96

local function world(name, over)
    local look = {
        name = name, seed = 0.37, style = 0, craters = 0, bands = 0, storms = 0, ocean = 0, cracks = 0,
        maria = 0, rays = 0, lava = 0, volcanoes = 0, relief = 1,
    }
    for k, v in pairs(over) do look[k] = v end
    return look
end

-- Worlds that exercise every part of the terrain: seas and mountains, craters and maria, volcanoes.
local WORLDS = {
    world("Terran", { seed = 0.21, ocean = 0.62 }),
    world("Cratered", { seed = 0.58, craters = 0.9, maria = 0.6 }),
    world("Volcanic", { seed = 0.83, craters = 0.2, volcanoes = 0.7 }),
    world("Rivers", { seed = 0.21, ocean = 0.62, lowlands = 1, rain = 1, evaporation = 0.8, erodibility = 1 }),
}

local function mean(list)
    local sum = 0
    for _, v in ipairs(list) do sum = sum + v end
    return sum / math.max(#list, 1)
end

function PlanetHeightTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function PlanetHeightTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlanetHeightTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("PlanetHeightTest: FAILED: %s", text)
    end
    return ok
end

---The bake and the patch over each face: the largest difference in height and in variation.
function PlanetHeightTest:compareBake(look)
    local cube = PlanetLook.bake(look, SIZE)
    local worstH, worstV, count = 0, 0, SIZE * SIZE
    for face = 1, 6 do
        local baked = Renderer:readSync(cube:faceMipView(face - 1, 0), 0, 0, SIZE, SIZE, TexFormat.RGBA32F)
        local patch = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, SIZE, NO_DETAIL,
            TexFormat.RGBA16F)
        if baked:isEmpty() or not patch then return math.huge, math.huge end
        baked:rewind()
        for i = 1, count do
            local h, v = baked:readF32(), baked:readF32()
            baked:readF32()
            baked:readF32()
            local dh, dv = math.abs(h - patch.heights[i]), math.abs(v - patch.variation[i])
            if dh ~= dh then dh = math.huge end
            if dv ~= dv then dv = math.huge end
            worstH, worstV = math.max(worstH, dh), math.max(worstV, dv)
        end
    end
    return worstH, worstV
end

---Close patches on a world's land: the detail's mean and spread round the terrain, on low and high ground.
function PlanetHeightTest:checkDetail(look)
    local coarse = PlanetHeight.readNow(look, 1, { x = 0, y = 0, w = 1, h = 1 }, 16, NO_DETAIL)
    if not self:check(coarse ~= false, "%s: a coarse patch reads back", look.name) then return end
    -- The lowest and the highest land of a coarse look over one face.
    local low, high
    for i, h in ipairs(coarse.heights) do
        if h > 0.52 and (not low or h < coarse.heights[low]) then low = i end
        if not high or h > coarse.heights[high] then high = i end
    end
    if not self:check(low ~= nil and high ~= nil, "%s: the face has land", look.name) then return end
    local spread = {}
    for _, at in ipairs({ low, high }) do
        local i, j = (at - 1) % 16, math.floor((at - 1) / 16)
        local rect = { x = (i + 0.5) / 16 - CLOSE_SPAN / 2, y = (j + 0.5) / 16 - CLOSE_SPAN / 2,
            w = CLOSE_SPAN, h = CLOSE_SPAN }
        local close = PlanetHeight.readNow(look, 1, rect, CLOSE_N, CLOSE_FOOT)
        local none = PlanetHeight.readNow(look, 1, rect, CLOSE_N, NO_DETAIL)
        if not (close and none) then
            self:check(false, "%s: close patches read back", look.name)
            return
        end
        local detail, same = {}, true
        for k = 1, CLOSE_N * CLOSE_N do
            detail[k] = close.heights[k] - close.base[k]
            same = same and none.heights[k] == none.base[k] and none.base[k] == close.base[k]
        end
        self:check(same, "%s: no detail at the bake's footprint, the same terrain beneath", look.name)
        local m = mean(detail)
        local sq = {}
        for k, d in ipairs(detail) do sq[k] = (d - m) ^ 2 end
        local sd = math.sqrt(mean(sq))
        spread[#spread + 1] = sd
        self:check(sd > 1e-5, "%s: close up the detail adds relief (spread %.2e)", look.name, sd)
    end
    self:check(spread[2] >= spread[1], "%s: high ground is rougher than low (%.2e >= %.2e)", look.name,
        spread[2], spread[1])
    -- The texels of a whole face lie far apart against the detail's wavelengths: independent samples.
    local face = PlanetHeight.readNow(look, 1, { x = 0, y = 0, w = 1, h = 1 }, MEAN_N, CLOSE_FOOT)
    local detail, sq = {}, {}
    for k, base in ipairs(face and face.base or {}) do
        if base > 0.52 then detail[#detail + 1] = face.heights[k] - base end
    end
    local m = mean(detail)
    for k, d in ipairs(detail) do sq[k] = (d - m) ^ 2 end
    local sd = math.sqrt(mean(sq))
    self:check(#detail > 100 and math.abs(m) < 0.1 * sd,
        "%s: over %d samples of land the detail averages 0 (mean %.2e, spread %.2e)", look.name, #detail, m, sd)
end

function PlanetHeightTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        for _, look in ipairs(WORLDS) do
            if look.rain then self:check(PlanetDrainage.prepare(look) ~= nil, "%s: its drainage solved", look.name) end
            local dh, dv = self:compareBake(look)
            self:check(dh == 0 and dv == 0,
                "%s: the patch over each face is the bake, texel for texel (height %.3g, variation %.3g)",
                look.name, dh, dv)
            self:checkDetail(look)
        end
        local look = WORLDS[1]
        self.rect = { x = 0.4, y = 0.3, w = 0.01, h = 0.01 }
        self.now = PlanetHeight.readNow(look, 3, self.rect, 8, 1e-5)
        self.request = PlanetHeight.request(look, 3, self.rect, 8, 1e-5)
        self.waitFrom = self.frame
    elseif self.request then
        local got = PlanetHeight.poll(self.request)
        if got == nil and self.frame - self.waitFrom < 120 then return end
        local same = got and self.now and #got.heights == #self.now.heights
        if same then
            for k, h in ipairs(got.heights) do same = same and h == self.now.heights[k] end
        end
        self:check(same, "a request polled %d frames later gives the heights read at once",
            self.frame - self.waitFrom)
        self.request = nil
        Log.Info("PlanetHeightTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit()
    end
end

return PlanetHeightTest
