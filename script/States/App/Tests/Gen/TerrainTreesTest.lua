-- The trees and shrubs of a planet's ground (`TerrainTrees`), as they are placed over a square of its patches under
-- one climate at a time:
-- - a wet temperate land is closed forest, its crowns over about as much of the ground as include/planet_plants has;
--   its trees' heights lie in their range;
-- - a dry one has few trees and more shrubs, a desert and a polar land none;
-- - a cold one's are conifers, a temperate one's mostly not;
-- - a patch's border holds its neighbours' trees, and a patch placed again has the same;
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

---A material with that climate, or none.
local function material(map)
    local params = { hasClimate = map and 1 or 0, climateRelief = 0, season = 0 }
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

---A terrain with its patches round `PLACE` made and their trees placed.
local function place(look, mat)
    local terrain = PlanetTerrain(look, mat)
    terrain.r = ScaleConfig:earthRadiiToGameUnits(1)
    terrain.maxLevel, terrain.colliderLevel = FINEST_LEVEL, 0
    local wanted = {}
    for _, tier in ipairs(TerrainTrees.TIERS) do
        local level = FINEST_LEVEL - tier.up
        local size = 2 / 2 ^ level
        local ix, iy = math.floor((PLACE.x + 1) / size), math.floor((PLACE.y + 1) / size)
        for k = 0, SIDE * SIDE - 1 do
            local x, y = ix + k % SIDE, iy + math.floor(k / SIDE)
            wanted[#wanted + 1] = { key = PlanetTerrain.keyOf(PLACE.face, level, x, y), level = level, ix = x, iy = y }
        end
    end
    -- A frame makes some of what is asked for and forgets the rest: asked again until all are made.
    for _ = 1, #wanted do
        for _, w in ipairs(wanted) do terrain:queueTile(PLACE.face, w.level, w.ix, w.iy, 0) end
        if #terrain.queue == 0 then break end
        terrain:generate()
    end
    terrain.drawn = { n = #wanted }
    for k, w in ipairs(wanted) do
        terrain.drawn[k] = { tile = terrain.tiles[w.key], level = w.level, face = PLACE.face, near = 0 }
    end
    placeTrees(terrain)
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
    for k = 1, terrain.trees.seen.n do
        local s = terrain.trees.seen[k]
        local of = TerrainTrees.TIERS[s.tier].shrubs > 0 and 'shrubs' or 'trees'
        local side = s.spacing * PlanetTerrain.N * EARTH_M / (1 + PLACE.x ^ 2 + PLACE.y ^ 2) ^ 0.75
        for _, t in ipairs(terrain.trees:read(s) or {}) do
            local kind = math.floor(t.w / 256)
            found[of] = found[of] + 1
            area[of] = area[of] + 0.85 * math.pi * (BREADTH[kind] * t.size) ^ 2 / (side * side * SIDE * SIDE)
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
    local none = {
        { "a desert", wooded, climate(298, 6, 25) }, { "a polar land", wooded, climate(255, 12, 300) },
        { "a world without plants", world(0), wet }, { "a world whose climate is not known", wooded, nil },
    }
    local placed = { forest, again, steppe, boreal }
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
