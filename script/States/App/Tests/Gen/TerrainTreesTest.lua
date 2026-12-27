-- The trees and shrubs of a planet's ground (`TerrainTrees`), as they are placed over a square of its patches under
-- one climate at a time:
-- - a wet temperate land is closed forest, its crowns over about as much of the ground as include/planet_plants has;
--   its trees' heights lie in their range;
-- - a dry one has few trees and more shrubs, a desert and a polar land none;
-- - a cold one's are conifers, a temperate one's mostly not;
-- - land between wet and dry is forest in some places and open in others, and the grass's tiles, whose shader reads the
--   ground's noise from its volume, have each in the same places as the trees;
-- - a patch's border holds its neighbours' trees, in closed forest as on hilly land with patches of woods, and a patch
--   placed again has the same;
-- - none before its climate is known, on a world without plants, or under the sea.
local Application   = require('States.Application')
local PlanetTerrain = require('Modules.CelestialObjects.PlanetTerrain')
local TerrainTrees  = require('Modules.CelestialObjects.TerrainTrees')
local TreeImages    = require('Modules.CelestialObjects.TreeImages')
local ScaleConfig   = require('Config.Gen.UniverseScaleConfig')

---@class TerrainTreesTest: Application
local TerrainTreesTest = Subclass('TerrainTreesTest', Application)

local EARTH_M = 6371e3
-- The finest level on an Earth-sized world, and a square of patches (a side) of each tier's level round one place.
local FINEST_LEVEL = 19
local SIDE = 2
local PLACE = { face = 3, x = 0.231, y = -0.318 }
-- The share of a border's trees its neighbour must have too (all but those a rounding of the ground turns).
local SHARED = 0.98
-- Metres of height a unit of a hilly world's climate map, about as an Earth's.
local HILLS_M = 30000
-- Places far apart (a row over a face, some 370 km each) to look for forest and open land in, and how many of them must
-- agree: a stretch's edge may run through one's patches.
local PLACES, AGREE = 16, 14
-- A crown's half breadth over its height (include/terrain_tree_shape `treeCrown`), by kind; the conifers.
local BREADTH = { [0] = 0.31, 0.3, 0.17, 0.21, 0.48, 0.65, 0.65, 0.75 }
local SPRUCE, PINE = 2, 3

local function world(plants)
    return {
        name = "Wooded", seed = 0.37, style = 0, craters = 0, bands = 0, storms = 0, ocean = 0, cracks = 0,
        maria = 0, rays = 0, lava = 0, volcanoes = 0, relief = 0.4, lowlands = 1, plants = plants,
    }
end

---A climate map that is the same all over: `mean` (K) and its swing through the year, `rain` (mm a year).
local function climate(mean, swing, rain)
    local map = TexCube.Create(4, TexFormat.RGBA16F)
    for face = 0, 5 do
        local desc = RenderPassDesc.Create('TerrainTreesTest.climate')
        desc:color(0, map:faceView(CubeFace.Get(face)), LoadOp.Clear, mean, swing, 0, rain)
        Renderer:beginPass(desc):finish()
    end
    return map
end

---A material with that climate, or none; `relief` its map's metres of height a unit (0).
local function material(map, relief)
    local params = { hasClimate = map and 1 or 0, climateRelief = relief or 0, season = 0 }
    return { textures = { climate = map }, params = function() return params end }
end

---Places the trees of all the patches that wait for them.
local function placeTrees(terrain)
    terrain.trees:update(terrain)
    while terrain.trees.queue.n > 0 do
        terrain:makeRocks()
        terrain.trees:update(terrain)
    end
end

---A terrain with its patches round `at` made (`side` a side; as `PLACE` without) and their trees placed. With `grass`
---the finest patch there has its grass too.
local function place(look, mat, at, side, grass)
    at, side = at or PLACE, side or SIDE
    local terrain = PlanetTerrain(look, mat)
    terrain.r = ScaleConfig:earthRadiiToGameUnits(1)
    terrain.maxLevel, terrain.colliderLevel = FINEST_LEVEL, 0
    terrain.at, terrain.side = at, side
    local wanted, levels = {}, {}
    for i, tier in ipairs(TerrainTrees.TIERS) do levels[i] = FINEST_LEVEL - tier.up end
    if grass then levels[#levels + 1] = FINEST_LEVEL end
    for _, level in ipairs(levels) do
        local size = 2 / 2 ^ level
        local ix, iy = math.floor((at.x + 1) / size), math.floor((at.y + 1) / size)
        for k = 0, side * side - 1 do
            local x, y = ix + k % side, iy + math.floor(k / side)
            wanted[#wanted + 1] = { key = PlanetTerrain.keyOf(at.face, level, x, y), level = level, ix = x, iy = y }
        end
    end
    -- A frame makes some of what is asked for and forgets the rest: asked again until all are made.
    for _ = 1, #wanted do
        for _, w in ipairs(wanted) do terrain:queueTile(at.face, w.level, w.ix, w.iy, 0) end
        if #terrain.queue == 0 then break end
        terrain:generate()
    end
    terrain.drawn = { n = #wanted }
    for k, w in ipairs(wanted) do
        local size = 2 / 2 ^ w.level
        local x, y = -1 + w.ix * size, -1 + w.iy * size
        local dx, dy, dz = PlanetTerrain.faceDir(at.face, x + 0.5 * size, y + 0.5 * size)
        terrain.drawn[k] = { tile = terrain.tiles[w.key], level = w.level, face = at.face, near = 0, firstX = x,
            firstY = y, spacing = size / PlanetTerrain.N, dx = dx, dy = dy, dz = dz }
    end
    placeTrees(terrain)
    if grass then
        terrain:wantGrass(terrain.r, FINEST_LEVEL)
        terrain:makeGrass()
        terrain.wood = terrain:readWood(terrain.drawn[#wanted].tile)
    end
    return terrain
end

function TerrainTreesTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function TerrainTreesTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("TerrainTreesTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("TerrainTreesTest: FAILED: %s", text)
    end
    return ok
end

---What stands on a placed terrain: the trees' and the shrubs' number, the share of the ground under crowns of each (at
---chance over it, they overlap), the share of the trees that are conifers, and the least and most high tree (metres).
local function count(terrain)
    local found = { trees = 0, shrubs = 0, conifers = 0, least = math.huge, most = 0 }
    local area = { trees = 0, shrubs = 0 }
    local at = terrain.at
    for k = 1, terrain.trees.seen.n do
        local s = terrain.trees.seen[k]
        local of = TerrainTrees.TIERS[s.tier].shrubs > 0 and 'shrubs' or 'trees'
        local side = s.spacing * PlanetTerrain.N * EARTH_M / (1 + at.x ^ 2 + at.y ^ 2) ^ 0.75
        for _, t in ipairs(terrain.trees:read(s) or {}) do
            local kind = math.floor(t.w / 256)
            found[of] = found[of] + 1
            area[of] = area[of] + 0.85 * math.pi * (BREADTH[kind] * t.size) ^ 2 / (side * terrain.side) ^ 2
            if of == 'trees' then
                if kind == SPRUCE or kind == PINE then found.conifers = found.conifers + 1 end
                found.least, found.most = math.min(found.least, t.size), math.max(found.most, t.size)
            end
        end
    end
    found.wooded, found.bushy = 1 - math.exp(-area.trees), 1 - math.exp(-area.shrubs)
    found.conifers = found.conifers / math.max(found.trees, 1)
    return found
end

---How many trees the borders of a terrain's patches hold of the patches beside them, and how many of those the
---patches beside them have as well.
local function borders(terrain)
    local trees, patches = terrain.trees, {}
    local function keyOf(s, dx, dy) return s.tier .. ':' .. (s.ix + dx) .. ':' .. (s.iy + dy) end
    for k = 1, trees.seen.n do
        local s, own = trees.seen[k], {}
        for _, t in ipairs(trees:read(s) or {}) do own[t.i .. ':' .. t.j] = t.size end
        patches[keyOf(s, 0, 0)] = own
    end
    local held, shared = 0, 0
    for k = 1, trees.seen.n do
        local s = trees.seen[k]
        local cells = TerrainTrees.TIERS[s.tier].cells
        for _, t in ipairs(trees:read(s, true) or {}) do
            local dx, dy = math.floor(t.i / cells), math.floor(t.j / cells)
            local beside = (dx ~= 0 or dy ~= 0) and patches[keyOf(s, dx, dy)]
            if beside then
                held = held + 1
                if beside[(t.i - dx * cells) .. ':' .. (t.j - dy * cells)] == t.size then shared = shared + 1 end
            end
        end
    end
    return held, shared
end

function TerrainTreesTest:run()
    TreeImages.finish()
    local wooded = world(1)
    local wet = climate(285, 9, 2600)
    local forest = place(wooded, material(wet))
    local f = count(forest)
    self:check(f.trees > 1000 and f.wooded > 0.7 and f.wooded <= 0.95,
        "a wet temperate land is forest: %d trees, crowns over %.2f of it (its rule's 0.72 to 0.92)", f.trees, f.wooded)
    self:check(f.least >= 8 and f.most <= 38, "its trees stand %.1f to %.1f m high", f.least, f.most)
    self:check(f.conifers < 0.5, "%.2f of them are conifers", f.conifers)
    local held, shared = borders(forest)
    self:check(held > 100 and shared >= SHARED * held, "%d of the %d trees in patches' borders are their neighbours'",
        shared, held)
    local again = place(wooded, material(wet))
    local last = forest.trees.seen.n  -- a patch of the trees': the shrubs' come first
    local first, second = forest.trees:read(forest.trees.seen[last]), again.trees:read(again.trees.seen[last])
    local same = first ~= nil and second ~= nil and #first > 100 and #first == #second
    for i, t in ipairs(same and first or {}) do
        same = same and t.size == second[i].size and t.x == second[i].x and t.y == second[i].y and t.w == second[i].w
    end
    self:check(same, "a patch placed again has the same trees (%d)", first and #first or 0)

    local steppe = place(wooded, material(climate(289, 11, 330)))
    local s = count(steppe)
    self:check(s.wooded < 0.25 and s.wooded < 0.4 * f.wooded and s.shrubs > 0,
        "a dry land has few trees (crowns over %.2f) and shrubs (%d, over %.2f)", s.wooded, s.shrubs, s.bushy)
    local boreal = place(wooded, material(climate(272, 17, 900)))
    local b = count(boreal)
    self:check(b.trees > 300 and b.conifers > 0.8 and b.wooded > 0.35 and b.wooded < 0.7,
        "a cold land's woods are conifers, more open: %d trees over %.2f of it (0.55), %.2f of them conifers", b.trees,
        b.wooded, b.conifers)
    -- 12 C and 780 mm: about as much of it forest as savanna.
    local between = material(climate(285, 9, 780))
    local agree, forests, seen = 0, 0, {}
    for k = 1, PLACES do
        local terrain = place(wooded, between, { face = PLACE.face, x = -0.93 + 0.116 * (k - 1), y = PLACE.y }, 1, true)
        local trees, grass = count(terrain).wooded, terrain.wood or -1
        if trees > 0.5 then forests = forests + 1 end
        if (trees > 0.5) == (grass > 0.5) then agree = agree + 1 end
        seen[k] = string.format("%.2f %.2f", trees, grass)
        terrain:release()
    end
    self:check(forests >= 3 and forests <= PLACES - 3 and agree >= AGREE,
        "land between wet and dry is forest in %d of %d places, and the grass has the trees' woods in %d (%s)", forests,
        PLACES, agree, table.concat(seen, ", "))
    -- Woods in patches on hills: whether a tree stands there goes by its own ground's height and slope.
    local hilly = place(wooded, material(climate(285, 9, 780), HILLS_M))
    held, shared = borders(hilly)
    self:check(held > 30 and shared >= SHARED * held,
        "%d of the %d trees in the borders of hilly patches are their neighbours'", shared, held)
    local none = {
        { "a desert", wooded, climate(298, 6, 25) }, { "a polar land", wooded, climate(255, 12, 300) },
        { "a world without plants", world(0), wet }, { "a world whose climate is not known", wooded, nil },
    }
    local placed = { forest, again, steppe, boreal, hilly }
    for _, case in ipairs(none) do
        local terrain = place(case[2], material(case[3]))
        placed[#placed + 1] = terrain
        local n = count(terrain)
        self:check(n.trees + n.shrubs == 0, "%s has none (%d, %d)", case[1], n.trees, n.shrubs)
    end

    -- A patch whose highest ground is the sea's level.
    for _, tile in pairs(forest.tiles) do tile.hi = forest:floorAltitude() end
    forest.trees:update(forest)
    self:check(forest.trees.seen.n == 0, "patches under the sea have none (%d seen)", forest.trees.seen.n)
    for _, terrain in ipairs(placed) do terrain:release() end
end

function TerrainTreesTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame ~= 3 then return end
    self:run()
    Log.Info("TerrainTreesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TerrainTreesTest
