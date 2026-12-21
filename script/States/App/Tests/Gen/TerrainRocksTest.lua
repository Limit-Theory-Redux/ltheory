-- The loose rocks of a terrain planet's ground (`TerrainRocks`), as they are placed over a square of its patches:
-- - each range of sizes holds only its own sizes;
-- - rockier rules give more rocks, a world without them none, and the share of the ground they cover lies within
--   what its rules allow;
-- - each rock stands on the ground the CPU reads back (`PlanetHeight`) there;
-- - placed again, a patch has the same rocks.
local Application   = require('States.Application')
local PlanetTerrain = require('Modules.CelestialObjects.PlanetTerrain')
local PlanetHeight  = require('Modules.CelestialObjects.PlanetHeight')
local TerrainRocks  = require('Modules.CelestialObjects.TerrainRocks')
local ScaleConfig   = require('Config.Gen.UniverseScaleConfig')

---@class TerrainRocksTest: Application
local TerrainRocksTest = Subclass('TerrainRocksTest', Application)

local EARTH_M = 6371e3
-- The finest level on an Earth-sized world, and a square of patches (a side) of each tier's level round one place.
local FINEST_LEVEL = 19
local SIDE = 3
local PLACE = { face = 3, x = 0.231, y = -0.318 }
-- How far a rock's point may lie off the ground read back (metres), and the rocks checked on each patch.
local OFF_GROUND_M = 0.1
local CHECKED = 6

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
end

---A terrain with its patches round `PLACE` made and their rocks placed.
local function place(look)
    local terrain = PlanetTerrain(look, nil)
    terrain.r = ScaleConfig:earthRadiiToGameUnits(1)
    terrain.maxLevel, terrain.colliderLevel = FINEST_LEVEL, 0
    local wanted = {}
    for _, tier in ipairs(TerrainRocks.TIERS) do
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
    -- As if each were drawn this frame, near the eye.
    terrain.drawn = { n = #wanted }
    for k, w in ipairs(wanted) do
        terrain.drawn[k] = { tile = terrain.tiles[w.key], level = w.level, face = PLACE.face, near = 0 }
    end
    terrain.rocks:update(terrain)
    while terrain.rocks.queue.n > 0 do
        terrain:makeRocks()
        terrain.rocks:update(terrain)
    end
    return terrain
end

---How many rocks of each tier a placed terrain has, and the share of the ground they cover.
function TerrainRocksTest:count(terrain, look)
    local counts, cover = {}, 0
    local seen = terrain.rocks.seen
    for t in ipairs(TerrainRocks.TIERS) do counts[t] = 0 end
    local worst, checked, inRange = 0, 0, true
    local relief = PlanetTerrain.reliefOf(look)
    local finestFoot = 2 / 2 ^ FINEST_LEVEL / PlanetTerrain.N
    local areas = {}
    for k = 1, seen.n do
        local s = seen[k]
        local tier = TerrainRocks.TIERS[s.tier]
        local rocks = terrain.rocks:read(s) or {}
        counts[s.tier] = counts[s.tier] + #rocks
        -- The patch's area, near enough: its side over the face, shortened toward the face's corners.
        local side = s.spacing * PlanetTerrain.N * EARTH_M / (1 + PLACE.x ^ 2 + PLACE.y ^ 2) ^ 0.75
        areas[s.tier] = (areas[s.tier] or 0) + side * side
        for i, rock in ipairs(rocks) do
            inRange = inRange and rock.size >= tier.least * 0.999 and rock.size <= tier.most * 1.001
            cover = cover + 0.25 * math.pi * rock.size ^ 2 / (side * side * SIDE * SIDE)
            if i % math.max(1, math.floor(#rocks / CHECKED)) == 0 then
                local x, y, z = s.dx + rock.x, s.dy + rock.y, s.dz + rock.z
                local l = math.sqrt(x * x + y * y + z * z)
                local h = PlanetHeight.heightNow(look, x / l, y / l, z / l, finestFoot)
                worst = math.max(worst, h and math.abs((h - 0.5) * relief - (l - 1)) * EARTH_M or math.huge)
                checked = checked + 1
            end
        end
    end
    return counts, cover, worst, checked, inRange
end

function TerrainRocksTest:run()
    local plain, rocky = world("Plain", 0.03, 0.03), world("Rocky", 0.3, 0.3)
    local bare = world("Bare", 0, 0)
    local a = place(rocky)
    local counts, cover, worst, checked, inRange = self:count(a, rocky)
    self:check(inRange, "every rock's size lies in its range")
    self:check(counts[1] > 0 and counts[2] > 0 and counts[3] > 0, "a rocky world has stones, rocks and boulders "
        .. "(%d, %d, %d)", counts[1], counts[2], counts[3])
    self:check(cover > 0.03 and cover < 0.54, "a rocky world's rocks cover %.3f of its ground (its rules' 0.3, "
        .. "in clusters of up to 1.8 times it)", cover)
    self:check(checked > 0 and worst <= OFF_GROUND_M, "%d rocks stand on the ground read back (off by %.3f m at most)",
        checked, worst)
    local again = place(rocky)
    local first, second = a.rocks:read(a.rocks.seen[1]), again.rocks:read(again.rocks.seen[1])
    local same = first ~= nil and second ~= nil and #first == #second
    for i, rock in ipairs(same and first or {}) do
        same = same and rock.size == second[i].size and rock.x == second[i].x and rock.y == second[i].y
    end
    self:check(same, "a patch placed again has the same rocks (%d)", first and #first or 0)
    local b = place(plain)
    local fewer, less = self:count(b, plain)
    self:check(less < cover and fewer[3] < counts[3], "a plain has fewer: %.4f of its ground, %d boulders (%d)",
        less, fewer[3], counts[3])
    local c = place(bare)
    self:check(c.rocks.seen.n == 0, "a world without rocks has none")
    for _, terrain in ipairs({ a, again, b, c }) do terrain:release() end
end

function TerrainRocksTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame ~= 3 then return end
    self:run()
    Log.Info("TerrainRocksTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit()
end

return TerrainRocksTest
