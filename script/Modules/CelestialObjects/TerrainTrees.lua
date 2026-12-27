local TerrainObjects   = require("Modules.CelestialObjects.TerrainObjects")
local TreeImages       = require("Modules.CelestialObjects.TreeImages")
local PlanetChannelMap = require("Modules.CelestialObjects.PlanetChannelMap")
local ScaleConfig      = require("Config.Gen.UniverseScaleConfig")

-- Trees, then shrubs: the patches they lie on (as `TerrainObjects` has a tier), and how many quads one is of by how
-- near it is ({ metres, quads }, nearest first; else one, its picture); the trees' border as wide as the shade the
-- ground looks for reaches. include/terrain_tree_shade has the same.
local TIERS = TerrainObjects.tiers {
    { up = 2, across = 4, cells = 48, shrubs = 1, far = 150, finer = { { 12, 150 }, { 40, 50 } } },
    { up = 4, across = 16, cells = 64, border = 8, shrubs = 0, far = 900,
        finer = { { 22, 1400 }, { 50, 900 }, { 110, 450 }, { 110, 200 } } },
}

-- The most quads a mesh is made of, but for its trees drawn as pictures: a coarse patch near the eye is about to be
-- parted.
local MOST_QUADS = 60000
-- How near the eye is to wooded ground when the trees' pictures are made (metres).
local MAKE_FROM = 6000

-- How many quads a tree is of on a patch of `cells` x `cells`, `nearM` from the eye: the first of its tier's near
-- enough that don't make its mesh too large.
local function quadsFor(tier, cells, nearM)
    for _, f in ipairs(tier.finer) do
        if nearM < f[1] and cells * cells * f[2] <= MOST_QUADS then return f[2] end
    end
    return 1
end

-- Their meshes, for the patches a tier's tile lies under.
for _, tier in ipairs(TIERS) do
    for above = 0, tier.up do
        local cells = tier.cells / 2 ^ above
        for _, f in ipairs(tier.finer) do TreeImages.want(cells, quadsFor(tier, cells, f[1] - 1)) end
        TreeImages.want(cells, 1)
    end
end

--- The trees and shrubs on a planet's ground near the eye (`TerrainObjects`), where its climate has them
--- (gen/terrain_trees, include/planet_plants); vertex/terrain_tree and material/planet_tree draw them. The ground finds
--- the trees' shade from their tiles (include/terrain_tree_shade), and shows the woods past them itself.
---@class TerrainTrees: TerrainObjects
---@overload fun(self: TerrainTrees, look: PlanetLookValues): TerrainTrees class internal
---@overload fun(look: PlanetLookValues): TerrainTrees class external
local TerrainTrees = Subclass("TerrainTrees", TerrainObjects, function(self, look)
    self.look = look
    self.kind = { name = "trees", tiers = TIERS, placing = "gen/terrain_trees",
        shaders = { "terrain_tree", "material/planet_tree" }, inputs = 6 }
end)

TerrainTrees.TIERS = TIERS

-- None before its climate is known, which has them, nor before their pictures are made.
function TerrainTrees:grows(terrain)
    self.wanted = false
    if (self.look.plants or 0) <= 0 or terrain:groundClimate() == false then return false end
    local nearest = terrain.drawn[1]
    self.wanted = terrain.drawn.n > 0 and nearest.near * terrain.r < ScaleConfig:toGameUnits(MAKE_FROM, "planet")
    return TreeImages.ready()
end

function TerrainTrees:make(terrain, terrainAtlas)
    if self.wanted then TreeImages.step() end
    TerrainObjects.make(self, terrain, terrainAtlas)
end

function TerrainTrees:bindDrawing(pass, terrain)
    local look, form = TreeImages.pictures()
    pass:setInput(2, TreeImages.shapes():view(), Samplers.Point)
    terrain:bindShadow(pass, 3)
    pass:setInput(5, look:view(), Samplers.LinearMipClamp)
    pass:setInput(6, form:view(), Samplers.LinearMipClamp)
end

function TerrainTrees:bindPlacing(pass, first)
    pass:setInput(first, (PlanetChannelMap.of(self.look)):view(), Samplers.Point)
end

-- The tile of the patch `dx`, `dy` patches beside `s` on its face, once it is made.
local function tileBeside(terrain, s, dx, dy)
    local x, y, across = s.ix + dx, s.iy + dy, 2 ^ s.level
    if x < 0 or y < 0 or x >= across or y >= across then return nil end
    return terrain.tiles[terrain.keyOf(s.face, s.level, x, y)]
end

-- How many of the eight patches round `s` have their tiles.
local function countBeside(terrain, s)
    local n = 0
    for k = 0, 8 do
        if k ~= 4 and tileBeside(terrain, s, k % 3 - 1, math.floor(k / 3) - 1) then n = n + 1 end
    end
    return n
end

-- The trees in a patch's border shade its ground: they are placed again once more of the ground they stand on is made.
function TerrainTrees:outdated(terrain, tier, s)
    if tier.shrubs > 0 then return false end
    local had = s.tile.treesBeside or 0
    return had < 8 and countBeside(terrain, s) > had
end

function TerrainTrees:fillPlacing(p, tier, terrain, s)
    local look, mp = self.look, terrain.material:params()
    p.weather.z, p.weather.w = mp.climateRelief, mp.season
    p.seed, p.ocean, p.dunes, p.earthRadii = look.seed or 0, look.ocean or 0, look.dunes or 0, look.earthRadii or 1
    p.plants, p.shrubs, p.border = look.plants or 0, tier.shrubs, tier.border
    for k = 0, 8 do
        local tile = tileBeside(terrain, s, k % 3 - 1, math.floor(k / 3) - 1)
        if tile then
            p.around[4 * k], p.around[4 * k + 1] = terrain.slotOrigin(tile.slot)
            p.around[4 * k + 2] = 1
        end
    end
    if tier.shrubs == 0 then s.tile.treesBeside = countBeside(terrain, s) end
end

function TerrainTrees:meshFor(tier, cells, nearM)
    return TreeImages.mesh(cells, quadsFor(tier, cells, nearM))
end

local found
local function take(t, slot, place)
    if TIERS[t].shrubs == 0 then found = slot + 200 * place end
end

---What the ground of the patch `d` needs to find the trees round it (include/terrain_tree_shade): their slot in the
---atlas plus 1, and 200 times its place in the patch they lie on; 0 without any.
---@param terrain PlanetTerrain
---@param d table a patch drawn this frame
---@param radiusM number the planet's radius (metres)
---@return number
function TerrainTrees:under(terrain, d, radiusM)
    found = 0
    self:eachUnder(terrain, d, radiusM, take)
    return found
end

return TerrainTrees
