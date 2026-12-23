-- A terrain planet's one height function (include/planet_height) as the bake, the shading and the CPU
-- see it (`PlanetHeight`):
-- - a patch over a whole face at the bake's size, with no detail, holds the baked face's height and
--   variation texel for texel (both drawn as RGBA16F), on every face of several worlds, a world carved by its
--   drainage's valleys among them (`PlanetDrainage`);
-- - the detail: none at the bake's footprint; close up, relief round the terrain's height, more of it on
--   high ground than on low, and 0 on average over a face's land (so fading it in leaves the ground
--   where it was);
-- - the ground with its detail runs on without a step where a lake's shore, or a river's mouth, crosses the terrain
--   under it (`checkShores`), on a wet world and a dry one, whose lakes leave playas;
-- - a valley's even floor ends by the lake it runs into, the ground's own relief beyond (`checkMouths`): no causeway
--   across the water;
-- - the first patch a process reads holds what a later read of it does (`checkFirst`);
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
-- A half float's step over the heights of land (`h` from 0.5 to 1): how far apart the two may round a carved world's,
-- whose valleys and lakes are more arithmetic than the terrain itself.
local HALF_STEP = 2 ^ -11
-- A footprint far past every detail octave's wavelength: the bake's surface.
local NO_DETAIL = 1e9
-- A close patch: its size over the face's uv, its texels and their footprint (radians).
local CLOSE_SPAN, CLOSE_N, CLOSE_FOOT = 0.002, 32, 1e-6
-- The shores looked at: how many of a world's, the texels a side of each look, how many times closer each look is than
-- the last (the last's texels a few metres on an Earth), and the largest step there (metres on an Earth, as the terrain
-- stands): how much more the ground climbs from one texel to the next than it does right beside, on either side, so a
-- cliff's face is none and a break in the ground is.
local SHORES, SHORE_N, SHORE_LOOKS, SHORE_STEP_M = 48, 64, 3, 5
-- How many of a face's lowest places, and of its highest, the detail is looked at on.
local PLACES = 4
-- The valleys' mouths looked at: how far of the way to its lake's cell, how much of its valley's half-width across, and
-- the texels a side.
local MOUTH_AT, MOUTH_SPAN, MOUTH_N = 0.85, 0.2, 16
-- And on the way to it, for floors under water.
local MOUTH_WAY = { 0.5, 0.6, 0.7, 0.8 }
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

-- Worlds that exercise every part of the terrain: seas and mountains, craters and maria, volcanoes, lava.
local WORLDS = {
    world("Terran", { seed = 0.21, ocean = 0.62 }),
    world("Cratered", { seed = 0.58, craters = 0.9, maria = 0.6 }),
    world("Volcanic", { seed = 0.83, craters = 0.2, volcanoes = 0.7 }),
    world("Rivers", { seed = 0.21, ocean = 0.62, lowlands = 1, rain = 1, evaporation = 0.8, erodibility = 1 }),
    world("Playas", { seed = 0.21, ocean = 0.4, lowlands = 1, rain = 0.35, evaporation = 1.6, erodibility = 1 }),
    world("Molten", { seed = 0.47, ocean = 0.12, lava = 0.45, volcanoes = 0.6 }),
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

---The first patch read, before anything else is drawn or bound, against the same one read again.
function PlanetHeightTest:checkFirst(look)
    local rect = { x = 0, y = 0, w = 1, h = 1 }
    local first = PlanetHeight.readNow(look, 1, rect, 16, NO_DETAIL)
    local again = PlanetHeight.readNow(look, 1, rect, 16, NO_DETAIL)
    local differ = 0
    for i = 1, 16 * 16 do
        if not (first and again and first.heights[i] == again.heights[i]) then differ = differ + 1 end
    end
    self:check(differ == 0, "the first patch read is as read again (%d texels differ)", differ)
end

---The bake and the patch over each face: the largest difference in height and in variation.
function PlanetHeightTest:compareBake(look)
    local cube = PlanetLook.bake(look, SIZE)
    local worstH, worstV, count, where = 0, 0, SIZE * SIZE, "none"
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
            if dh > worstH then
                worstH, where = dh, string.format("face %d texel %d, %d: %.5f and %.5f", face, (i - 1) % SIZE,
                    math.floor((i - 1) / SIZE), h, patch.heights[i])
            end
            worstV = math.max(worstV, dv)
        end
    end
    return worstH, worstV, where
end

---Close patches on a world's land: the detail's mean and spread round the terrain, on low and high ground.
function PlanetHeightTest:checkDetail(look)
    local coarse = PlanetHeight.readNow(look, 1, { x = 0, y = 0, w = 1, h = 1 }, 16, NO_DETAIL)
    if not self:check(coarse ~= false, "%s: a coarse patch reads back", look.name) then return end
    -- The lowest and the highest places of a coarse look over one face's land: some of each, as how rough the land is
    -- varies by region as well.
    local land = {}
    for i, h in ipairs(coarse.heights) do
        if h > 0.52 then land[#land + 1] = i end
    end
    table.sort(land, function(a, b) return coarse.heights[a] < coarse.heights[b] end)
    if not self:check(#land >= 2 * PLACES, "%s: the face has land", look.name) then return end
    local spread = { 0, 0 }
    for place = 1, 2 * PLACES do
        local at = place <= PLACES and land[place] or land[#land + PLACES + 1 - place]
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
        local side = place <= PLACES and 1 or 2
        spread[side] = spread[side] + sd / PLACES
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

---The place a lake's level crosses the terrain with no detail, near the middle of `rect` of `face`: two texels side by
---side, one under water and one over it; the square twice as wide round them.
---@return table|nil rect
local function shoreIn(look, face, rect)
    local patch = PlanetHeight.readNow(look, face, rect, SHORE_N, NO_DETAIL)
    if not patch then return nil end
    local best, at
    for j = 0, SHORE_N - 1 do
        for i = 0, SHORE_N - 2 do
            local k = j * SHORE_N + i + 1
            local a, b = patch.water[k], patch.water[k + 1]
            if a > -1 and b > -1 and (a > 0) ~= (b > 0) then
                local off = (i + 1 - SHORE_N / 2) ^ 2 + (j + 0.5 - SHORE_N / 2) ^ 2
                if not best or off < best then best, at = off, { i, j } end
            end
        end
    end
    if not at then return nil end
    local w = 2 * rect.w / SHORE_N
    return { x = rect.x + (at[1] + 1) / SHORE_N * rect.w - w / 2, y = rect.y + (at[2] + 0.5) / SHORE_N * rect.w - w / 2,
        w = w, h = w }
end

---Where the terrain under a lake crosses its level the ground's detail runs on: no step from one texel to the next.
function PlanetHeightTest:checkShores(look, map)
    local shore, dry, seen, worst, where = {}, 0, 0, 0, "none"
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        if map.lake[c] > 0 then shore[#shore + 1] = c end
    end
    local n, metres = map.n, PlanetHeight.terrainScale(look) * 6371000
    for s = 1, SHORES do
        local c = shore[math.floor((s - 0.5) / SHORES * #shore) + 1]
        if not c then break end
        local face, x, y = math.floor(c / (n * n)), c % n, math.floor(c / n) % n
        local rect = { x = Math.Clamp(x - 1, 0, n - 3) / n, y = Math.Clamp(y - 1, 0, n - 3) / n, w = 3 / n, h = 3 / n }
        for _ = 1, SHORE_LOOKS - 1 do rect = rect and shoreIn(look, face + 1, rect) end
        local patch = rect and PlanetHeight.readNow(look, face + 1, rect, SHORE_N, CLOSE_FOOT)
        if patch then
            seen = seen + 1
            local lake = map.lakes[map.lake[c]]
            if lake.closed then dry = dry + 1 end
            local h = patch.heights
            -- The step from texel `k` to the next along `to` (1 a row, `SHORE_N` a column).
            local function step(k, to)
                local climb = math.abs(h[k + to] - h[k])
                return climb - math.max(math.abs(h[k] - h[k - to]), math.abs(h[k + 2 * to] - h[k + to]))
            end
            for j = 1, SHORE_N - 3 do
                for i = 1, SHORE_N - 3 do
                    local k = j * SHORE_N + i + 1
                    local most = math.max(step(k, 1), step(k, SHORE_N)) * metres
                    if most > worst then
                        worst, where = most, string.format("face %d at %.6f, %.6f", face + 1, rect.x, rect.y)
                    end
                end
            end
        end
    end
    self:check(seen >= SHORES / 4 and worst <= SHORE_STEP_M, "%s: the ground runs on without a step over %d shores, "
        .. "%d of closed lakes (%.1f m at most from one texel to the next: %s)", look.name, seen, dry, worst, where)
    return dry
end

---Where a valley runs into a lake its floor, with none of the ground's detail, ends by the shore: most of the ground
---most of the way to the lake's cell has its detail. And no such floor lies under the lake's water on the way there: it
---would be a pool with straight sides.
function PlanetHeightTest:checkMouths(look, map)
    local grid, n = PlanetDrainage.grid(map.n), map.n
    local links, bare, seen, sunk, places = {}, 0, 0, 0, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local r = map.channelTo[c]
        -- On one face, where a place between two cells is one between their columns and rows.
        if r >= 0 and map.lake[c] == 0 and map.lake[r] > 0 and math.floor(c / (n * n)) == math.floor(r / (n * n)) then
            links[#links + 1] = c
        end
    end
    for s = 1, math.min(SHORES, #links) do
        local c = links[math.floor((s - 0.5) / math.min(SHORES, #links) * #links) + 1]
        local r = map.channelTo[c]
        local w = map.halfWidth[c] / math.sqrt(4 * math.pi / grid.count) * MOUTH_SPAN
        -- The ground on the valley's middle, `at` of the way to the lake's cell.
        local function read(at)
            local x = Math.Lerp(c % n, r % n, at) + 0.5
            local y = Math.Lerp(math.floor(c / n) % n, math.floor(r / n) % n, at) + 0.5
            return PlanetHeight.readNow(look, math.floor(c / (n * n)) + 1,
                { x = (x - w / 2) / n, y = (y - w / 2) / n, w = w / n, h = w / n }, MOUTH_N, CLOSE_FOOT)
        end
        for _, at in ipairs(MOUTH_WAY) do
            local way = read(at)
            for k = 1, way and MOUTH_N * MOUTH_N or 0 do
                places = places + 1
                if way.water[k] > 0 and way.heights[k] == way.base[k] then sunk = sunk + 1 end
            end
        end
        local patch = read(MOUTH_AT)
        if patch then
            seen = seen + 1
            local even = 0
            for k = 1, MOUTH_N * MOUTH_N do
                if patch.heights[k] == patch.base[k] then even = even + 1 end
            end
            if even > MOUTH_N * MOUTH_N / 2 then bare = bare + 1 end
        end
    end
    self:check(seen > 0 and bare == 0, "%s: no valley's even floor runs on into the lake at its end (%d of %d do)",
        look.name, bare, seen)
    self:check(places > 0 and sunk == 0, "%s: and none lies under its water on the way (%d of %d places)", look.name,
        sunk, places)
end

function PlanetHeightTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkFirst(WORLDS[1])
        local dry = 0
        for _, look in ipairs(WORLDS) do
            local map = look.rain and PlanetDrainage.prepare(look)
            if look.rain and self:check(map, "%s: its drainage solved", look.name) then
                dry = dry + self:checkShores(look, map)
                self:checkMouths(look, map)
            end
            local dh, dv, where = self:compareBake(look)
            self:check(dh <= (look.rain and HALF_STEP or 0) and dv == 0,
                "%s: the patch over each face is the bake, texel for texel (height %.3g, variation %.3g: %s)",
                look.name, dh, dv, where)
            self:checkDetail(look)
        end
        self:check(dry > 0, "closed lakes are among the shores looked at (%d)", dry)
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
