-- A terrain planet's ground as geometry (`PlanetTerrain`), tile by tile, on several worlds:
-- - neighbouring patches of one level put their shared edge's vertices on the same ground, on one face
--   and across a cube's edge, so the mesh has no cracks;
-- - a patch's vertices morph to its parent's ground: each even vertex's target is where the parent has it;
-- - a tile's altitudes read back for its bounds are the lowest and highest of its vertices';
-- - the ground stays within the relief the terrain is drawn with;
-- - a patch's vertices are the ground the CPU reads back (`PlanetHeight`) at their directions, on a world carved by
--   its drainage's valleys (`PlanetDrainage`) as closely as on the others;
-- - a carved valley's wall climbs evenly at the finest spacing, without steps: hardly rougher from vertex to vertex
--   than the ground it was cut from;
-- - a lake lies flat at its level, on one patch as on the next, and its water is as deep as its texels say.
-- Vertices are paired by their direction, worked out in double precision from the patches' places.
local Application   = require('States.Application')
local PlanetTerrain = require('Modules.CelestialObjects.PlanetTerrain')
local PlanetHeight  = require('Modules.CelestialObjects.PlanetHeight')
local PlanetDrainage = require('Modules.CelestialObjects.PlanetDrainage')

---@class PlanetTerrainTest: Application
local PlanetTerrainTest = Subclass('PlanetTerrainTest', Application)

-- The most two vertices meant to meet may differ (planet radii): about a centimetre on an Earth-sized world.
local SEAM = 2e-9
-- The most a morph target may miss its parent's ground: the two are different sums of the same octaves
-- (the child's ground less the band between the two footprints, the parent's ground), so they agree to
-- their rounding, a few centimetres on an Earth-sized world, where the vertices are hundreds of metres apart; and a
-- texel keeps a morph to one part in 256 (include/terrain_grid's `terrainPack`).
local MORPH, MORPH_STEP = 8e-9, 1 / 256
-- The most a lake's surface may stand off its level (planet radii): a texel's rounding.
local LEVEL = 2e-9
local EARTH_M = 6371e3

local function world(name, over)
    local look = {
        name = name, seed = 0.37, style = 0, craters = 0, bands = 0, storms = 0, ocean = 0, cracks = 0,
        maria = 0, rays = 0, lava = 0, volcanoes = 0, relief = 1,
    }
    for k, v in pairs(over) do look[k] = v end
    return look
end

local WORLDS = {
    world("Terran", { seed = 0.21, ocean = 0.62 }),
    world("Cratered", { seed = 0.58, craters = 0.9, maria = 0.6 }),
    world("Volcanic", { seed = 0.83, craters = 0.2, volcanoes = 0.7 }),
    world("Rivers", { seed = 0.21, ocean = 0.62, lowlands = 1, rain = 1, evaporation = 0.8, erodibility = 1 }),
    world("Molten", { seed = 0.47, ocean = 0.12, lava = 0.45, volcanoes = 0.6 }),
}
-- Every this many of the root patch's vertices is read back.
local READ_STRIDE = 97

-- The patches compared (face, level, x, y): two neighbours on a face, two across the cube's edge between
-- +x (its right edge) and -z (its left edge), and a child of the first.
local PATCHES = {
    left = { 1, 7, 40, 50 },
    right = { 1, 7, 41, 50 },
    edgePX = { 1, 5, 31, 12 },
    edgeNZ = { 6, 5, 0, 12 },
    child = { 1, 8, 81, 100 },
    root = { 3, 0, 0, 0 },
}

-- The finest level on an Earth-sized world (its vertices about half a metre apart), and the most a valley's wall
-- may bend from vertex to vertex there beyond the same ground uncarved, as a share of how much it climbs: an even
-- slope adds next to nothing, one that climbs in steps bends as much as it climbs. And the least the valley cuts into
-- the patch (metres on an Earth), so there is a wall to look at.
local FINEST_LEVEL = 19
local WALL_BEND = 0.05
local WALL_CUT_M = 20

---The finest patch on the wall of `look`'s deepest valley: beside its channel at a cell's centre, where the
---channel passes whatever its bends.
---@return table|nil patch as `PATCHES`'
local function wallPatch(look)
    local map = PlanetDrainage.prepare(look)
    if not map then return nil end
    local grid = PlanetDrainage.grid(map.n)
    local perFace = map.n * map.n
    local best, deepest = nil, 0
    for c = 0, map.count - 1 do
        local to = map.channelTo[c]
        if to >= 0 and math.floor(to / perFace) == math.floor(c / perFace) and map.depth[c] > deepest then
            best, deepest = c, map.depth[c]
        end
    end
    if not best then return nil end
    local face = PlanetHeight.FACES[math.floor(best / perFace) + 1]
    local a = Vec3f(grid.x[best], grid.y[best], grid.z[best]):normalize()
    local to = map.channelTo[best]
    local b = Vec3f(grid.x[to], grid.y[to], grid.z[to]):normalize()
    local d = (a + a:cross(b - a):normalize() * (0.6 * map.halfWidth[best])):normalize()
    local right = face.up:cross(face.look):normalize()
    local ahead, tiles = d:dot(face.look), 2 ^ FINEST_LEVEL
    return { math.floor(best / perFace) + 1, FINEST_LEVEL,
        math.floor((d:dot(right) / ahead + 1) * 0.5 * tiles), math.floor((-d:dot(face.up) / ahead + 1) * 0.5 * tiles) }
end

---Two patches side by side over the middle of `look`'s largest lake that has one: round a cell of its water whose
---neighbours are all its water's. (The largest by its water: a closed lake's basin is far wider.)
---@return table|nil left as `PATCHES`'
---@return table|nil right
---@return PlanetDrainageLake|nil lake
local function lakePatches(look)
    local map = PlanetDrainage.prepare(look)
    if not map then return nil end
    local n = map.n
    local function wet(c, lake) return map.lake[c] == lake and map.h[c] <= map.lakes[lake].level end
    local size, middle = {}, {}
    for c = 0, map.count - 1 do
        local lake = map.lake[c]
        if lake > 0 and wet(c, lake) then
            size[lake] = (size[lake] or 0) + 1
            local x, y = c % n, math.floor(c / n) % n
            local whole = not middle[lake] and x > 0 and x < n - 1 and y > 0 and y < n - 1
            for dy = -1, 1 do
                for dx = -1, 1 do whole = whole and wet(c + dy * n + dx, lake) end
            end
            if whole then middle[lake] = c end
        end
    end
    local largest
    for lake in pairs(middle) do
        if not largest or size[lake] > size[largest] or size[lake] == size[largest] and lake < largest then
            largest = lake
        end
    end
    if not largest then return nil end
    -- Four of its patches a cell: the two in its first row.
    local c = middle[largest]
    local face, level = math.floor(c / (n * n)) + 1, math.floor(math.log(2 * n) / math.log(2) + 0.5)
    local x, y = c % n, math.floor(c / n) % n
    return { face, level, 2 * x, 2 * y }, { face, level, 2 * x + 1, 2 * y }, map.lakes[largest]
end

function PlanetTerrainTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function PlanetTerrainTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlanetTerrainTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("PlanetTerrainTest: FAILED: %s", text)
    end
    return ok
end

local function dirKey(d)
    return string.format("%.10f,%.10f,%.10f", d[1], d[2], d[3])
end

---The grid's vertices of a read tile (its border left out), each with its direction's key.
local function vertices(tile, evenOnly)
    local out = {}
    local n = tile.size - 2 * tile.border - 1
    for j = 0, n do
        for i = 0, n do
            if not evenOnly or (i % 2 == 0 and j % 2 == 0) then
                local k = (j + tile.border) * tile.size + i + tile.border + 1
                out[#out + 1] = { key = dirKey(tile.dirs[k]), altitude = tile.altitude[k], morph = tile.morph[k] }
            end
        end
    end
    return out
end

---The vertices of `a` that `b` has as well (by direction): how many, and the largest difference of
---`value(a)` from `b`'s altitude there, beyond the share `slack` of `a`'s morph.
local function compare(a, b, value, slack)
    local byDir = {}
    for _, v in ipairs(b) do byDir[v.key] = v end
    local count, worst, at = 0, 0, nil
    for _, v in ipairs(a) do
        local w = byDir[v.key]
        if w then
            count = count + 1
            local diff = math.max(math.abs(value(v) - w.altitude) - (slack or 0) * math.abs(v.morph), 0)
            if diff ~= diff then diff = math.huge end
            if diff > worst then worst, at = diff, string.format("%.9g vs %.9g", value(v), w.altitude) end
        end
    end
    return count, worst, at or "none apart"
end

local function altitude(v) return v.altitude end
local function morphTarget(v) return v.altitude + v.morph end

function PlanetTerrainTest:makeAll()
    self.terrains = {}
    for _, look in ipairs(WORLDS) do
        if look.rain then self:check(PlanetDrainage.prepare(look) ~= nil, "%s: its drainage solved", look.name) end
        local terrain = PlanetTerrain(look, nil)
        local keys = {}
        for name, p in pairs(PATCHES) do
            terrain:queueTile(p[1], p[2], p[3], p[4], 0)
            keys[name] = PlanetTerrain.keyOf(p[1], p[2], p[3], p[4])
        end
        local wall = look.rain and wallPatch(look)
        if wall then
            terrain:queueTile(wall[1], wall[2], wall[3], wall[4], 0)
            keys.wall = PlanetTerrain.keyOf(wall[1], wall[2], wall[3], wall[4])
        end
        local lakeLeft, lakeRight, lake
        if look.rain then lakeLeft, lakeRight, lake = lakePatches(look) end
        for name, p in pairs({ lakeLeft = lakeLeft, lakeRight = lakeRight }) do
            terrain:queueTile(p[1], p[2], p[3], p[4], 0)
            keys[name] = PlanetTerrain.keyOf(p[1], p[2], p[3], p[4])
        end
        terrain:generate()
        local entry = { look = look, terrain = terrain, keys = keys, lake = lake }
        if wall then
            -- The same world without its rain, so without valleys.
            entry.uncarved = PlanetTerrain(world(look.name .. " uncarved", { seed = look.seed, ocean = look.ocean,
                lowlands = look.lowlands }), nil)
            entry.uncarved:queueTile(wall[1], wall[2], wall[3], wall[4], 0)
            entry.uncarved:generate()
        end
        self.terrains[#self.terrains + 1] = entry
    end
end

function PlanetTerrainTest:checkTiles(entry)
    local name, terrain, keys = entry.look.name, entry.terrain, entry.keys
    local tiles = {}
    for k, key in pairs(keys) do tiles[k] = terrain:readTile(key) end
    for k in pairs(PATCHES) do
        if not self:check(tiles[k] ~= nil, "%s: the %s patch's tile is made", name, k) then return end
    end
    local n = PlanetTerrain.N

    local count, worst, at = compare(vertices(tiles.left), vertices(tiles.right), altitude)
    self:check(count == n + 1 and worst <= SEAM,
        "%s: neighbours on a face share their edge's %d vertices (largest gap %.2g radii, %.3g m on Earth: %s)",
        name, count, worst, worst * EARTH_M, at)

    count, worst, at = compare(vertices(tiles.edgePX), vertices(tiles.edgeNZ), altitude)
    self:check(count == n + 1 and worst <= SEAM,
        "%s: neighbours across the cube's edge share %d vertices (largest gap %.2g radii, %.3g m on Earth: %s)",
        name, count, worst, worst * EARTH_M, at)

    count, worst, at = compare(vertices(tiles.child, true), vertices(tiles.left), morphTarget, MORPH_STEP)
    local half = n / 2 + 1
    self:check(count == half * half and worst <= MORPH,
        "%s: a child's %d even vertices morph to its parent's ground (largest gap %.2g radii, %.3g m: %s)",
        name, count, worst, worst * EARTH_M, at)

    local relief = PlanetTerrain.reliefOf(entry.look)
    local lowest, highest = math.huge, -math.huge
    for _, v in ipairs(vertices(tiles.root)) do
        lowest, highest = math.min(lowest, v.altitude), math.max(highest, v.altitude)
    end
    self:check(lowest >= -0.6 * relief and highest <= 0.6 * relief and highest > lowest,
        "%s: a face's ground spans %.3g..%.3g radii, within the relief's +-%.3g", name, lowest, highest,
        0.5 * relief)
end

---How much a tile's ground bends from vertex to vertex, and how much it climbs (planet radii, summed).
local function roughness(tile)
    local h, side = tile.altitude, tile.size
    local bend, climb = 0, 0
    for j = tile.border, side - tile.border - 1 do
        for i = tile.border, side - tile.border - 1 do
            local k = j * side + i + 1
            for _, step in ipairs({ 1, side }) do
                bend = bend + math.abs(h[k + step] - 2 * h[k] + h[k - step])
                climb = climb + 0.5 * math.abs(h[k + step] - h[k - step])
            end
        end
    end
    return bend, climb
end

---A valley's wall at the finest spacing against the same ground uncarved.
function PlanetTerrainTest:checkWall(entry)
    local tile = entry.keys.wall and entry.terrain:readTile(entry.keys.wall)
    local before = tile and entry.uncarved:readTile(entry.keys.wall)
    if not self:check(before ~= nil, "%s: a patch on a valley's wall is made", entry.look.name) then return end
    local cut = 0
    for k, altitude in ipairs(tile.altitude) do cut = math.max(cut, math.abs(altitude - before.altitude[k])) end
    self:check(cut * EARTH_M >= WALL_CUT_M, "%s: the patch on a valley's wall is carved (%.0f m at most, on Earth)",
        entry.look.name, cut * EARTH_M)
    local bend, climb = roughness(tile)
    local own = roughness(before)
    self:check(climb > 0 and bend - own <= WALL_BEND * climb,
        "%s: a valley's wall climbs evenly (from vertex to vertex it bends %.3f of its climb, uncarved %.3f)",
        entry.look.name, bend / math.max(climb, 1e-30), own / math.max(climb, 1e-30))
end

---A lake's water over two patches of it.
function PlanetTerrainTest:checkLake(entry)
    local name, terrain, keys = entry.look.name, entry.terrain, entry.keys
    if not self:check(entry.lake ~= nil, "%s: a world with rain has a lake", name) then return end
    local surface = (entry.lake.level - 0.5) * PlanetTerrain.reliefOf(entry.look)
    local wet, all, worst, deepest = 0, 0, 0, 0
    for _, key in ipairs({ keys.lakeLeft, keys.lakeRight }) do
        local tile = terrain:readTile(key)
        if not self:check(tile ~= nil, "%s: a patch over its lake is made", name) then return end
        for k, water in ipairs(tile.water) do
            all = all + 1
            if water > 0 then
                wet = wet + 1
                worst = math.max(worst, math.abs(tile.altitude[k] - surface))
                deepest = math.max(deepest, water)
            end
        end
    end
    self:check(wet > 0.2 * all and worst <= LEVEL, "%s: its lake is flat over %.2f of two patches (off by %.2g radii), "
        .. "%.0f m deep at most", name, wet / all, worst, deepest)
end

---The largest gap (radii) between the root patch's vertices and the ground read back at their directions.
function PlanetTerrainTest:readGap(entry)
    local tile = entry.terrain:readTile(entry.keys.root)
    if not tile then return math.huge end
    local relief = PlanetTerrain.reliefOf(entry.look)
    local foot = 2 / PlanetTerrain.N
    local worst = 0
    local n = tile.size - 2 * tile.border - 1
    for v = 0, (n + 1) * (n + 1) - 1, READ_STRIDE do
        local i, j = v % (n + 1), math.floor(v / (n + 1))
        local k = (j + tile.border) * tile.size + i + tile.border + 1
        local d = tile.dirs[k]
        local h = PlanetHeight.heightNow(entry.look, d[1], d[2], d[3], foot)
        local gap = h and math.abs((h - 0.5) * relief - tile.altitude[k]) or math.huge
        if gap ~= gap then gap = math.huge end
        worst = math.max(worst, gap)
    end
    return worst
end

function PlanetTerrainTest:checkRanges(entry)
    local name, terrain = entry.look.name, entry.terrain
    local key = entry.keys.left
    local lo, hi = terrain:tileRange(key)
    if not lo then return false end
    local tile = terrain:readTile(key)
    local low, high = math.huge, -math.huge
    for _, v in ipairs(vertices(tile)) do
        low, high = math.min(low, v.altitude), math.max(high, v.altitude)
    end
    self:check(lo == low and hi == high, "%s: the range read back (%.6g..%.6g) is the tile's (%.6g..%.6g)",
        name, lo, hi, low, high)
    return true
end

function PlanetTerrainTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:makeAll()
        local uncarved, carved = 0, nil
        for _, entry in ipairs(self.terrains) do
            self:checkTiles(entry)
            if entry.look.rain then
                self:checkWall(entry)
                self:checkLake(entry)
            end
            local gap = self:readGap(entry)
            Log.Info("PlanetTerrainTest: %s: the patch and the read-back ground differ by up to %.3g radii (%.3g m)",
                entry.look.name, gap, gap * EARTH_M)
            if entry.look.rain then carved = gap else uncarved = math.max(uncarved, gap) end
        end
        self:check(carved and carved <= 2 * uncarved + 1e-7,
            "a carved world's patches are its read-back ground as closely as the others' (%.3g radii, others %.3g)",
            carved or math.huge, uncarved)
        self.waitFrom = self.frame
    elseif self.terrains then
        local pending = {}
        for _, entry in ipairs(self.terrains) do
            if not entry.ranged then entry.ranged = self:checkRanges(entry) end
            if not entry.ranged then pending[#pending + 1] = entry.look.name end
        end
        if #pending > 0 and self.frame - self.waitFrom < 120 then return end
        self:check(#pending == 0, "every tile's range arrived (%s missing)", table.concat(pending, ", "))
        for _, entry in ipairs(self.terrains) do
            entry.terrain:release()
            if entry.uncarved then entry.uncarved:release() end
        end
        self.terrains = nil
        Log.Info("PlanetTerrainTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit()
    end
end

return PlanetTerrainTest
