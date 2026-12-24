local TerrainObjects   = require("Modules.CelestialObjects.TerrainObjects")
local PlanetChannelMap = require("Modules.CelestialObjects.PlanetChannelMap")

-- Trees, then shrubs: the patches they lie on (as `TerrainObjects` has a tier), and how many quads a crown is of by how
-- near it is ({ metres, quads }, nearest first; else one, the crown whole); the trees' border as wide as the shade the
-- ground looks for reaches. include/terrain_tree_shade has the same.
local TIERS = TerrainObjects.tiers {
    { up = 2, across = 4, cells = 48, shrubs = 1, far = 150, finer = { { 14, 14 }, { 45, 5 } } },
    { up = 4, across = 16, cells = 64, border = 8, shrubs = 0, far = 900, finer = { { 35, 36 }, { 110, 12 } } },
}

-- The most quads a mesh is made of, but for its crowns drawn whole: a coarse patch near the eye is about to be parted.
local MOST_QUADS = 16384

-- The shared mesh of `cells` x `cells` trees (vertex/terrain_tree), each a trunk and a crown of `quads`.
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
local meshes = {}
local function treeMesh(cells, quads)
    local key = cells * 64 + quads
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    local first = 0
    for j = 0, cells - 1 do
        for i = 0, cells - 1 do
            for k = 0, quads do
                for _, c in ipairs(CORNERS) do mesh:addVertex(c[1], c[2], k, quads, 0, 0, i, j) end
                mesh:addTri(first, first + 1, first + 2)
                mesh:addTri(first, first + 2, first + 3)
                first = first + 4
            end
        end
    end
    meshes[key] = mesh
    return mesh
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
        shaders = { "terrain_tree", "material/planet_tree" } }
end)

TerrainTrees.TIERS = TIERS

-- None before its climate is known, which has them.
function TerrainTrees:grows(terrain)
    return (self.look.plants or 0) > 0 and terrain:groundClimate() ~= false
end

function TerrainTrees:bindPlacing(pass, first)
    pass:setInput(first, (PlanetChannelMap.of(self.look)):view(), Samplers.Point)
end

function TerrainTrees:fillPlacing(p, tier, terrain)
    local look, mp = self.look, terrain.material:params()
    p.weather.z, p.weather.w = mp.climateRelief, mp.season
    p.seed, p.ocean, p.dunes, p.earthRadii = look.seed or 0, look.ocean or 0, look.dunes or 0, look.earthRadii or 1
    p.plants, p.shrubs, p.border = look.plants or 0, tier.shrubs, tier.border
end

function TerrainTrees:meshFor(tier, cells, nearM)
    for _, f in ipairs(tier.finer) do
        if nearM < f[1] and cells * cells * f[2] <= MOST_QUADS then return treeMesh(cells, f[2]) end
    end
    return treeMesh(cells, 1)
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
