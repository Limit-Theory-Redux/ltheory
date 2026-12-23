-- The loose rocks of a terrain planet's ground (`TerrainRocks`), as they are placed over a square of its patches:
-- - each range of sizes holds only its own sizes;
-- - rockier rules give more rocks, a world without them none, and the share of the ground they cover lies within
--   what its rules allow;
-- - each lies on its patch, and a patch's border holds its neighbours' rocks;
-- - what stands on a patch stands on the triangles it is drawn as, part way to its parent's (include/terrain_place's
--   `drawnGround`, by gen/terrain_ground_debug);
-- - placed again, a patch has the same rocks;
-- - none lies on molten lava, and none is placed on a patch wholly under the sea;
-- - once its world's climate map comes, a patch's rocks are placed again, so their snow is that climate's.
local Application   = require('States.Application')
local PlanetTerrain = require('Modules.CelestialObjects.PlanetTerrain')
local TerrainRocks  = require('Modules.CelestialObjects.TerrainRocks')
local ScaleConfig   = require('Config.Gen.UniverseScaleConfig')
local Cache         = require('Render.Cache')
local Pipelines     = require('Render.Pipelines')
local PlanetMaterials = require('Shared.Rendering.PlanetMaterials')
local ffi           = require('ffi')

---@class TerrainRocksTest: Application
local TerrainRocksTest = Subclass('TerrainRocksTest', Application)

local EARTH_M = 6371e3
-- The finest level on an Earth-sized world, and a square of patches (a side) of each tier's level round one place.
local FINEST_LEVEL = 19
local SIDE = 3
local PLACE = { face = 3, x = 0.231, y = -0.318 }
-- The places a side the ground is compared at, and how far apart it may lie (metres).
local PLACES = 37
local OFF_M = 0.005
-- The share of a border's rocks its neighbour must have too (all but those a rounding of the ground turns).
local SHARED = 0.98
local function world(name, rocks, rough)
    return {
        name = name, seed = 0.37, style = 0, craters = 0.2, bands = 0, storms = 0, ocean = 0, cracks = 0,
        maria = 0, rays = 0, lava = 0, volcanoes = 0, relief = 1, rocks = rocks, rocksRough = rough,
    }
end

function TerrainRocksTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function TerrainRocksTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("TerrainRocksTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("TerrainRocksTest: FAILED: %s", text)
    end
    return ok
end

---Places the rocks of all the patches that wait for them; returns how many waited at first.
local function placeRocks(terrain)
    terrain.rocks:update(terrain)
    local waited = terrain.rocks.queue.n
    while terrain.rocks.queue.n > 0 do
        terrain:makeRocks()
        terrain.rocks:update(terrain)
    end
    return waited
end

---A terrain with its patches round `at` (`PLACE` when nil) made and their rocks placed.
local function place(look, material, at)
    at = at or PLACE
    local terrain = PlanetTerrain(look, material)
    terrain.r = ScaleConfig:earthRadiiToGameUnits(1)
    terrain.maxLevel, terrain.colliderLevel = FINEST_LEVEL, 0
    local wanted = {}
    for _, tier in ipairs(TerrainRocks.TIERS) do
        local level = FINEST_LEVEL - tier.up
        local size = 2 / 2 ^ level
        local ix, iy = math.floor((at.x + 1) / size), math.floor((at.y + 1) / size)
        for k = 0, SIDE * SIDE - 1 do
            local x, y = ix + k % SIDE, iy + math.floor(k / SIDE)
            wanted[#wanted + 1] = { key = PlanetTerrain.keyOf(at.face, level, x, y), level = level, ix = x, iy = y }
        end
    end
    -- A frame makes some of what is asked for and forgets the rest: asked again until all are made.
    for _ = 1, #wanted do
        for _, w in ipairs(wanted) do terrain:queueTile(at.face, w.level, w.ix, w.iy, 0) end
        if #terrain.queue == 0 then break end
        terrain:generate()
    end
    -- As if each were drawn this frame, near the eye.
    terrain.drawn = { n = #wanted }
    for k, w in ipairs(wanted) do
        terrain.drawn[k] = { tile = terrain.tiles[w.key], level = w.level, face = at.face, near = 0 }
    end
    placeRocks(terrain)
    return terrain
end

---A place on the shore of a lava world's lava, the crust on its right: from tile to finer tile, each round the last
---one's vertex nearest such a shore.
---@param face integer
---@return table|nil
local function lavaShore(look, face)
    local terrain = PlanetTerrain(look)
    terrain.r = ScaleConfig:earthRadiiToGameUnits(1)
    terrain.maxLevel, terrain.colliderLevel = FINEST_LEVEL, 0
    local at
    for level = 0, FINEST_LEVEL - 1, 3 do
        local size = 2 / 2 ^ level
        local ix = at and math.floor((at.x + 1) / size) or 0
        local iy = at and math.floor((at.y + 1) / size) or 0
        terrain:queueTile(face, level, ix, iy, 0)
        terrain:generate()
        local tile = terrain:readTile(PlanetTerrain.keyOf(face, level, ix, iy))
        local least
        for j = 0, PlanetTerrain.N - 1 do
            for i = 0, PlanetTerrain.N - 1 do
                local k = (j + tile.border) * tile.size + i + tile.border + 1
                local here, beside = tile.water[k], tile.water[k + 1]
                if here > 0 and beside <= 0 and (not least or here < least) then
                    least = here
                    local f = here / (here - beside)
                    at = { face = face, x = -1 + (ix + (i + f) / PlanetTerrain.N) * size,
                        y = -1 + (iy + j / PlanetTerrain.N) * size }
                end
            end
        end
        if not at then break end
    end
    terrain:release()
    return at
end

---Of the vertices of a placed terrain's patches the share under lava, and how many of its rocks lie at one.
local function onLava(terrain, face)
    local seen, under, vertices, rocks = terrain.rocks.seen, 0, 0, 0
    for k = 1, seen.n do
        local s = seen[k]
        local level = FINEST_LEVEL - TerrainRocks.TIERS[s.tier].up
        local tile = terrain:readTile(PlanetTerrain.keyOf(face, level, s.ix, s.iy))
        local function water(i, j) return tile.water[(j + tile.border) * tile.size + i + tile.border + 1] end
        for j = 0, PlanetTerrain.N do
            for i = 0, PlanetTerrain.N do
                vertices = vertices + 1
                if water(i, j) > 0 then under = under + 1 end
            end
        end
        for _, rock in ipairs(terrain.rocks:read(s) or {}) do
            local i, j = math.floor(rock.x * PlanetTerrain.N), math.floor(rock.y * PlanetTerrain.N)
            -- Among four vertices under it.
            if math.min(water(i, j), water(i + 1, j), water(i, j + 1), water(i + 1, j + 1)) > 0 then
                rocks = rocks + 1
            end
        end
    end
    return under / math.max(vertices, 1), rocks
end

---How many rocks of each tier a placed terrain has, the share of the ground they cover, and whether each has a size
---of its range and a place on its patch.
function TerrainRocksTest:count(terrain)
    local counts, cover = {}, 0
    local seen = terrain.rocks.seen
    for t in ipairs(TerrainRocks.TIERS) do counts[t] = 0 end
    local inRange, onPatch = true, true
    for k = 1, seen.n do
        local s = seen[k]
        local tier = TerrainRocks.TIERS[s.tier]
        local rocks = terrain.rocks:read(s) or {}
        counts[s.tier] = counts[s.tier] + #rocks
        -- The patch's area, near enough: its side over the face, shortened toward the face's corners.
        local side = s.spacing * PlanetTerrain.N * EARTH_M / (1 + PLACE.x ^ 2 + PLACE.y ^ 2) ^ 0.75
        for _, rock in ipairs(rocks) do
            inRange = inRange and rock.size >= tier.least * 0.999 and rock.size <= tier.most * 1.001
            cover = cover + 0.25 * math.pi * rock.size ^ 2 / (side * side * SIDE * SIDE)
            onPatch = onPatch and rock.x > 0 and rock.x < 1 and rock.y > 0 and rock.y < 1
        end
    end
    return counts, cover, inRange, onPatch
end

---How many rocks the borders of a terrain's patches hold of the patches beside them, and how many of those the
---patches beside them have as well.
local function borders(terrain)
    local seen, patches = terrain.rocks.seen, {}
    local function keyOf(s, dx, dy) return s.tier .. ':' .. (s.ix + dx) .. ':' .. (s.iy + dy) end
    for k = 1, seen.n do
        local s, own = seen[k], {}
        for _, rock in ipairs(terrain.rocks:read(s) or {}) do own[rock.i .. ':' .. rock.j] = rock.size end
        patches[keyOf(s, 0, 0)] = own
    end
    local held, shared = 0, 0
    for k = 1, seen.n do
        local s = seen[k]
        local cells = TerrainRocks.TIERS[s.tier].cells
        for _, rock in ipairs(terrain.rocks:read(s, true) or {}) do
            local dx, dy = math.floor(rock.i / cells), math.floor(rock.j / cells)
            local beside = (dx ~= 0 or dy ~= 0) and patches[keyOf(s, dx, dy)]
            if beside then
                held = held + 1
                local size = beside[(rock.i - dx * cells) .. ':' .. (rock.j - dy * cells)]
                if size and math.abs(size - rock.size) < 0.01 * rock.size then shared = shared + 1 end
            end
        end
    end
    return held, shared
end

---How far `drawnGround` lies off the triangles the patch `s` is drawn as (metres, at most), the eye 30 m over its
---centre and its morph running from `from` to `to` metres off.
local function offGround(terrain, s, from, to)
    local r, n = terrain.r, PlanetTerrain.N
    local eyeUp = 1 + 30 / EARTH_M
    local f = {
        rot = Quat.Identity(), m = ffi.new('float[16]'), r = r, cloudTime = 0, relief = terrain.relief,
        floorAlt = terrain:floorAltitude(), radiusM = EARTH_M,
        px = -s.dx * eyeUp * r, py = -s.dy * eyeUp * r, pz = -s.dz * eyeUp * r,
    }
    f.m[0], f.m[5], f.m[10], f.m[15] = r, r, r, 1
    s.morphStart, s.morphEnd = from / EARTH_M, to / EARTH_M

    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_ground_debug')
    local out = Tex2D.Create(PLACES, PLACES, TexFormat.RGBA32F)
    local desc = RenderPassDesc.Create('TerrainRocksTest.ground')
    desc:color(0, out:view(), LoadOp.Clear, 0, 0, 0, 0)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, PlanetTerrain.atlas():view(), Samplers.Point)
    local b = pass:alloc(shader:blockType('DrawBlock'))
    terrain.fillPatch(b, s, f)
    b.drawUser[0] = PLACES
    pass:drawFullscreen()
    pass:clearInput(0)
    pass:finish()
    local bytes = Renderer:readSync(out:view(), 0, 0, PLACES, PLACES, TexFormat.RGBA32F)
    if bytes:isEmpty() then return math.huge end
    bytes:rewind()

    -- The patch's vertices, from its tile: its own ground, its parent's, and the place between the two.
    local tile = terrain:readTile(PlanetTerrain.keyOf(s.face, s.level, s.ix, s.iy))
    local function ground(i, j, parent)
        local k = (j + tile.border) * tile.size + i + tile.border + 1
        local d = tile.dirs[k]
        local up = 1 + math.max(tile.altitude[k] + (parent and tile.morph[k] or 0), f.floorAlt)
        return { d[1] * up - s.dx, d[2] * up - s.dy, d[3] * up - s.dz }
    end
    local function mix(p, q, t)
        return { p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t, p[3] + (q[3] - p[3]) * t }
    end
    local function vertex(i, j)
        local oi, oj = i % 2, j % 2
        local coarse = mix(ground(i - oi, j - oj, true), ground(i + oi, j + oj, true), 0.5)
        local x, y, z = coarse[1] + s.dx * (1 - eyeUp), coarse[2] + s.dy * (1 - eyeUp), coarse[3] + s.dz * (1 - eyeUp)
        local far = math.sqrt(x * x + y * y + z * z) * EARTH_M
        return mix(ground(i, j), coarse, math.max(0, math.min(1, (far - from) / (to - from))))
    end
    local worst = 0
    for row = 0, PLACES - 1 do
        for col = 0, PLACES - 1 do
            local gx, gy = (col + 0.5) / PLACES * n, (row + 0.5) / PLACES * n
            local i, j = math.floor(gx), math.floor(gy)
            local u, v = gx - i, gy - j
            local first, last = vertex(i, j), vertex(i + 1, j + 1)
            local p
            if u > v then
                local side = vertex(i + 1, j)
                p = mix(mix(first, side, u), mix(first, last, u), v / math.max(u, 1e-9))
            else
                local side = vertex(i, j + 1)
                p = mix(mix(first, side, v), mix(first, last, v), u / math.max(v, 1e-9))
            end
            local x, y, z = bytes:readF32(), bytes:readF32(), bytes:readF32()
            bytes:readF32()
            local dx, dy, dz = x - p[1], y - p[2], z - p[3]
            worst = math.max(worst, math.sqrt(dx * dx + dy * dy + dz * dz) * EARTH_M)
        end
    end
    return worst
end

function TerrainRocksTest:run()
    local plain, rocky = world("Plain", 0.03, 0.03), world("Rocky", 0.3, 0.3)
    local bare = world("Bare", 0, 0)
    local a = place(rocky)
    local counts, cover, inRange, onPatch = self:count(a)
    self:check(inRange, "every rock's size lies in its range")
    self:check(counts[1] > 0 and counts[2] > 0 and counts[3] > 0, "a rocky world has stones, rocks and boulders "
        .. "(%d, %d, %d)", counts[1], counts[2], counts[3])
    self:check(cover > 0.03 and cover < 0.54, "a rocky world's rocks cover %.3f of its ground (its rules' 0.3, "
        .. "in clusters of up to 1.8 times it)", cover)
    self:check(onPatch, "every rock lies on its patch")
    local held, shared = borders(a)
    self:check(held > 100 and shared >= SHARED * held, "%d of the %d rocks in patches' borders are their neighbours'",
        shared, held)
    -- The morph's names, and where it starts and ends (metres from the eye).
    local morphs = { { 'as it is', 1e6, 2e6 }, { 'part way to its parent', 25, 45 }, { 'as its parent', 1, 2 } }
    for _, morph in ipairs(morphs) do
        local worst = 0
        for k = 1, a.rocks.seen.n, SIDE * SIDE do
            worst = math.max(worst, offGround(a, a.rocks.seen[k], morph[2], morph[3]))
        end
        self:check(worst <= OFF_M, "what stands on a patch drawn %s is on its ground (off by %.4f m at most)", morph[1],
            worst)
    end
    local again = place(rocky)
    local first, second = a.rocks:read(a.rocks.seen[1]), again.rocks:read(again.rocks.seen[1])
    local same = first ~= nil and second ~= nil and #first == #second
    for i, rock in ipairs(same and first or {}) do
        same = same and rock.size == second[i].size and rock.x == second[i].x and rock.y == second[i].y
    end
    self:check(same, "a patch placed again has the same rocks (%d)", first and #first or 0)
    local b = place(plain)
    local fewer, less = self:count(b)
    self:check(less < cover and fewer[3] < counts[3], "a plain has fewer: %.4f of its ground, %d boulders (%d)",
        less, fewer[3], counts[3])
    local c = place(bare)
    self:check(c.rocks.seen.n == 0, "a world without rocks has none")

    -- On a lava world's shore.
    local molten = world("Molten", 0.3, 0.3)
    molten.lava = 0.6
    local params = { hasClimate = 0, climateRelief = 0, season = 0 }
    local material = { textures = {}, params = function() return params end }
    -- The first of the faces' shores with enough of both lava and crust to tell; no shore looked at has a rock on lava.
    local d, share, astray = nil, 0, 0
    for face = 1, 6 do
        local shore = lavaShore(molten, face)
        if shore then
            if d then d:release() end
            d = place(molten, material, shore)
            local under, wrong = onLava(d, face)
            share, astray = under, astray + wrong
            if share > 0.05 and share < 0.95 then break end
        end
    end
    if not self:check(d ~= nil, "a lava world has a shore") then return end
    local crust = self:count(d)
    self:check(share > 0.02 and share < 0.98 and crust[1] + crust[2] + crust[3] > 0 and astray == 0,
        "rocks lie on the crust beside lava (%d, %d, %d), none on it (%d; it covers %.2f)", crust[1], crust[2],
        crust[3], astray, share)

    -- The same world's climate map comes: every patch's rocks once more, and then no more.
    material.textures.climate, params.hasClimate = PlanetMaterials.emptyClimate(), 1
    local seen = d.rocks.seen.n
    local waited = placeRocks(d)
    self:check(seen > 0 and waited == seen and d.rocks.queue.n == 0,
        "a climate that comes later places the rocks again: %d of %d patches", waited, seen)

    -- A patch whose highest ground is the sea's level.
    for _, tile in pairs(a.tiles) do tile.hi = a:floorAltitude() end
    a.rocks:update(a)
    self:check(a.rocks.seen.n == 0, "patches under the sea have none (%d seen)", a.rocks.seen.n)
    for _, terrain in ipairs({ a, again, b, c, d }) do terrain:release() end
end

function TerrainRocksTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame ~= 3 then return end
    self:run()
    Log.Info("TerrainRocksTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TerrainRocksTest
