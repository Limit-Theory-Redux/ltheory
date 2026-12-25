local TerrainObjects = require("Modules.CelestialObjects.TerrainObjects")

-- The rocks by size, each range on patches of its own, `up` levels above the finest: the cells a patch's side is
-- parted into (each holds one rock at most), their least and most size (metres), how far they are drawn (metres
-- from the eye) and, for the mesh's finer balls, how near ({ metres, divisions }, nearest first; else a ball of
-- twenty faces); `across` the finest patches a side of the patch they lie on. include/terrain_rock_shade has the same.
local TIERS = TerrainObjects.tiers {
    { up = 0, across = 1, cells = 48, least = 0.1, most = 0.35, far = 55, finer = { { 9, 1 } } },
    { up = 1, across = 2, cells = 32, least = 0.35, most = 1, far = 160, finer = { { 12, 2 }, { 45, 1 } } },
    { up = 3, across = 8, cells = 24, least = 1, most = 5, far = 650, finer = { { 60, 2 }, { 250, 1 } } },
}
-- Where each size's place starts in the bits `TerrainRocks:under` gives (the first has none to give).
local PLACE_BITS = { 0, 1, 4 }

-- A unit ball of twenty faces, each parted in four `divisions` times: its vertices { x, y, z } and triangles.
local balls = {}
local function ball(divisions)
    if balls[divisions] then return balls[divisions] end
    local b
    if divisions == 0 then
        local g = (1 + math.sqrt(5)) / 2
        b = {
            vertices = { { -1, g, 0 }, { 1, g, 0 }, { -1, -g, 0 }, { 1, -g, 0 }, { 0, -1, g }, { 0, 1, g },
                { 0, -1, -g }, { 0, 1, -g }, { g, 0, -1 }, { g, 0, 1 }, { -g, 0, -1 }, { -g, 0, 1 } },
            triangles = { { 1, 12, 6 }, { 1, 6, 2 }, { 1, 2, 8 }, { 1, 8, 11 }, { 1, 11, 12 }, { 2, 6, 10 },
                { 6, 12, 5 }, { 12, 11, 3 }, { 11, 8, 7 }, { 8, 2, 9 }, { 4, 10, 5 }, { 4, 5, 3 }, { 4, 3, 7 },
                { 4, 7, 9 }, { 4, 9, 10 }, { 5, 10, 6 }, { 3, 5, 12 }, { 7, 3, 11 }, { 9, 7, 8 }, { 10, 9, 2 } },
        }
    else
        local from = ball(divisions - 1)
        b = { vertices = {}, triangles = {} }
        for i, v in ipairs(from.vertices) do b.vertices[i] = v end
        local middles = {}
        local function middle(i, j)
            local key = math.min(i, j) * 65536 + math.max(i, j)
            if not middles[key] then
                local p, q = from.vertices[i], from.vertices[j]
                b.vertices[#b.vertices + 1] = { p[1] + q[1], p[2] + q[2], p[3] + q[3] }
                middles[key] = #b.vertices
            end
            return middles[key]
        end
        for _, t in ipairs(from.triangles) do
            local ab, bc, ca = middle(t[1], t[2]), middle(t[2], t[3]), middle(t[3], t[1])
            for _, u in ipairs({ { t[1], ab, ca }, { t[2], bc, ab }, { t[3], ca, bc }, { ab, bc, ca } }) do
                b.triangles[#b.triangles + 1] = u
            end
        end
    end
    for _, v in ipairs(b.vertices) do
        local l = math.sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
        v[1], v[2], v[3] = v[1] / l, v[2] / l, v[3] / l
    end
    balls[divisions] = b
    return b
end

-- The shared mesh of `cells` x `cells` rocks (include/terrain_rock), each a ball parted `divisions` times.
local meshes = {}
local function rockMesh(cells, divisions)
    local key = cells * 8 + divisions
    if meshes[key] then return meshes[key] end
    local b = ball(divisions)
    local mesh = Mesh.Create()
    local first = 0
    for j = 0, cells - 1 do
        for i = 0, cells - 1 do
            for _, v in ipairs(b.vertices) do mesh:addVertex(v[1], v[2], v[3], 0, 1, 0, i, j) end
            for _, t in ipairs(b.triangles) do mesh:addTri(first + t[1] - 1, first + t[2] - 1, first + t[3] - 1) end
            first = first + #b.vertices
        end
    end
    meshes[key] = mesh
    return mesh
end

--- The loose rocks on a terrain planet's ground near the eye: stones, rocks and boulders, each range of sizes a tier
--- (`TerrainObjects`). gen/terrain_rocks places as many of each size as counts on Mars and the Moon find, by its look's
--- `rocks` and `rocksRough`; vertex/terrain_rock and material/planet_rock draw them as blocks. The ground finds
--- their shade from their tiles (include/terrain_rock_shade).
---@class TerrainRocks: TerrainObjects
---@overload fun(self: TerrainRocks, look: PlanetLookValues): TerrainRocks class internal
---@overload fun(look: PlanetLookValues): TerrainRocks class external
local TerrainRocks = Subclass("TerrainRocks", TerrainObjects, function(self, look)
    self.look = look
    self.kind = { name = "rocks", tiers = TIERS, placing = "gen/terrain_rocks",
        shaders = { "terrain_rock", "material/planet_rock" } }
end)

TerrainRocks.TIERS = TIERS

function TerrainRocks:grows(terrain)
    return (self.look.rocks or 0) > 0 or (self.look.rocksRough or 0) > 0
end

function TerrainRocks:fillPlacing(p, tier, terrain)
    local look = self.look
    local climate, mp = terrain:groundClimate(), terrain.material and terrain.material:params()
    p.sizes.x, p.sizes.y = tier.least, tier.most
    p.sizes.z, p.sizes.w = look.rocks or 0, math.max(look.rocksRough or 0, look.rocks or 0)
    p.weather.x, p.weather.y = look.ice or 0, climate and 1 or 0
    p.weather.z, p.weather.w = mp and mp.climateRelief or 0, mp and mp.season or 0
    p.seed, p.ocean, p.craters, p.maria = look.seed or 0, look.ocean or 0, look.craters or 0, look.maria or 0
    p.volcanoes, p.dunes, p.lowlands = look.volcanoes or 0, look.dunes or 0, look.lowlands or 0
    p.earthRadii, p.lava = look.earthRadii or 1, look.lava or 0
end

function TerrainRocks:meshFor(tier, cells, nearM)
    for _, f in ipairs(tier.finer) do
        if nearM < f[1] then return rockMesh(cells, f[2]) end
    end
    return rockMesh(cells, 0)
end

local slots, places
local function take(t, slot, place)
    slots = slots + slot * 200 ^ (t - 1)
    places = places + PLACE_BITS[t] * place
end

---What the ground of the patch `d` needs to find the rocks on it (include/terrain_rock_shade's drawUser[0] y, z, w):
---their slots in the atlas by size, its place in the patches they lie on, and its level over the finest.
---@param terrain PlanetTerrain
---@param d table a patch drawn this frame
---@param radiusM number the planet's radius (metres)
---@return number slots, number places, number coarser
function TerrainRocks:under(terrain, d, radiusM)
    slots, places = 0, 0
    self:eachUnder(terrain, d, radiusM, take)
    return slots, places, terrain.maxLevel - d.level
end

return TerrainRocks
