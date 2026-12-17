-- A terrain planet's ground as geometry (`PlanetTerrain`), tile by tile, on several worlds:
-- - neighbouring patches of one level put their shared edge's vertices on the same ground, on one face
--   and across a cube's edge, so the mesh has no cracks;
-- - a patch's vertices morph to its parent's ground: each even vertex's target is where the parent has it;
-- - a tile's altitudes read back for its bounds are the lowest and highest of its vertices';
-- - the ground stays within the relief the terrain is drawn with.
-- Vertices are paired by their direction, worked out in double precision from the patches' places.
local Application   = require('States.Application')
local PlanetTerrain = require('Modules.CelestialObjects.PlanetTerrain')

---@class PlanetTerrainTest: Application
local PlanetTerrainTest = Subclass('PlanetTerrainTest', Application)

-- The most two vertices meant to meet may differ (planet radii): about a centimetre on an Earth-sized world.
local SEAM = 2e-9
-- The most a morph target may miss its parent's ground: the two are different sums of the same octaves
-- (the child's ground less the band between the two footprints, the parent's ground), so they agree to
-- their rounding, a few centimetres on an Earth-sized world, where the vertices are hundreds of metres apart.
local MORPH = 8e-9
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
}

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
---`value(a)` from `b`'s altitude there.
local function compare(a, b, value)
    local byDir = {}
    for _, v in ipairs(b) do byDir[v.key] = v end
    local count, worst, at = 0, 0, nil
    for _, v in ipairs(a) do
        local w = byDir[v.key]
        if w then
            count = count + 1
            local diff = math.abs(value(v) - w.altitude)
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
        local terrain = PlanetTerrain(look, nil)
        local keys = {}
        for name, p in pairs(PATCHES) do
            terrain:queueTile(p[1], p[2], p[3], p[4], 0)
            keys[name] = PlanetTerrain.keyOf(p[1], p[2], p[3], p[4])
        end
        terrain:generate()
        self.terrains[#self.terrains + 1] = { look = look, terrain = terrain, keys = keys }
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

    count, worst, at = compare(vertices(tiles.child, true), vertices(tiles.left), morphTarget)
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
        for _, entry in ipairs(self.terrains) do self:checkTiles(entry) end
        self.waitFrom = self.frame
    elseif self.terrains then
        local pending = {}
        for _, entry in ipairs(self.terrains) do
            if not entry.ranged then entry.ranged = self:checkRanges(entry) end
            if not entry.ranged then pending[#pending + 1] = entry.look.name end
        end
        if #pending > 0 and self.frame - self.waitFrom < 120 then return end
        self:check(#pending == 0, "every tile's range arrived (%s missing)", table.concat(pending, ", "))
        for _, entry in ipairs(self.terrains) do entry.terrain:release() end
        self.terrains = nil
        Log.Info("PlanetTerrainTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit()
    end
end

return PlanetTerrainTest
