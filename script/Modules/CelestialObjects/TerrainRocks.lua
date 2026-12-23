local ffi             = require("ffi")
local Cache           = require("Render.Cache")
local Pipelines       = require("Render.Pipelines")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local ScaleConfig     = require("Config.Gen.UniverseScaleConfig")

-- The rocks by size, each range on patches of its own, `up` levels above the finest: the cells a patch's side is
-- parted into (each holds one rock at most), their least and most size (metres), how far they are drawn (metres
-- from the eye) and, for the mesh's finer balls, how near ({ metres, divisions }, nearest first; else a ball of
-- twenty faces); `across` the finest patches a side of the patch they lie on. include/terrain_rock_shade has the same.
local TIERS = {
    { up = 0, across = 1, cells = 48, least = 0.1, most = 0.35, far = 55, finer = { { 9, 1 } } },
    { up = 1, across = 2, cells = 32, least = 0.35, most = 1, far = 160, finer = { { 12, 2 }, { 45, 1 } } },
    { up = 3, across = 8, cells = 24, least = 1, most = 5, far = 650, finer = { { 60, 2 }, { 250, 1 } } },
}
-- Where a size's rocks start to shrink away, as a share of how far they are drawn.
local SHRINK_FROM = 0.75
-- The atlas: a tile's border (its neighbours' rocks, whose shade falls on it) and side (texels), tiles a row, rows;
-- tiles made a frame at most.
local BORDER = 1
local TILE = 48 + 2 * BORDER
local PER_ROW, ROWS = 12, 12
local SLOTS = PER_ROW * ROWS
local PER_FRAME = 4
-- Where each size's place starts in the bits `TerrainRocks:under` gives (the first has none to give).
local PLACE_BITS = { 0, 1, 4 }

-- The atlas is shared by every terrain. A slot's owner is the terrain tile its rocks lie on (`tile.rocks[tier]`
-- its slot while it holds it), and when it was last drawn (`tick`, counted by every terrain's update).
local atlas, atlasDesc
local owner, ownerTier, usedAt, tick = {}, {}, {}, 0

local function atlasTex()
    if not atlas then
        atlas = Tex2D.CreateDesc(Renderer, PER_ROW * TILE, ROWS * TILE, TexFormat.RGBA16F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled, TexUsage.CopySrc))
        atlasDesc = RenderPassDesc.Create("Terrain.rocks")
        atlasDesc:color(0, atlas:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return atlas
end

local function slotOrigin(slot)
    return (slot % PER_ROW) * TILE, math.floor(slot / PER_ROW) * TILE
end

-- The slot of `tile`'s rocks of tier `t`, if it holds one.
local function slotOf(tile, t)
    local slot = tile.rocks and tile.rocks[t]
    if slot and owner[slot] == tile and ownerTier[slot] == t then return slot end
end

-- Whether a patch's tile lies wholly under the sea, once its altitudes have been read back.
local function drowned(terrain, tile)
    return tile.hi ~= nil and tile.hi <= terrain:floorAltitude()
end

-- A slot for `tile`'s rocks of tier `t`: its own, else a free one, else the one drawn longest ago (not this frame or
-- the last).
local function claimSlot(tile, t)
    local own = slotOf(tile, t)
    if own then return own end
    local pick, pickUsed
    for slot = 0, SLOTS - 1 do
        local used = owner[slot] and usedAt[slot] or -1
        if used < tick - 1 and (not pickUsed or used < pickUsed) then pick, pickUsed = slot, used end
    end
    if not pick then return nil end
    owner[pick], ownerTier[pick], usedAt[pick] = tile, t, tick
    tile.rocks = tile.rocks or {}
    tile.rocks[t] = pick
    return pick
end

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

local function meshFor(tier, cells, nearM)
    for _, f in ipairs(tier.finer) do
        if nearM < f[1] then return rockMesh(cells, f[2]) end
    end
    return rockMesh(cells, 0)
end

--- The loose rocks on a terrain planet's ground near the eye (`PlanetTerrain`): stones, rocks and boulders, each
--- range of sizes on patches as wide as it is seen far. A patch's rocks are placed once on the GPU
--- (gen/terrain_rocks: how many of each size after counts on Mars and the Moon, by its look's `rocks` and
--- `rocksRough`), in a tile of an atlas of their own. Each patch of the terrain drawn there draws the rocks on it,
--- on its own ground, as one shared mesh of blocks (vertex/terrain_rock, material/planet_rock). The ground finds
--- their shade from the same tiles (include/terrain_rock_shade). They are only seen: nothing collides with them.
---Design: doc/script/planets.md
---@class TerrainRocks
---@overload fun(self: TerrainRocks, look: PlanetLookValues): TerrainRocks class internal
---@overload fun(look: PlanetLookValues): TerrainRocks class external
local TerrainRocks = Class("TerrainRocks", function(self, look)
    self.look = look
    -- The patches whose rocks are seen this frame, by tier, nearest first, and those still to be made.
    self.seen = { n = 0 }
    self.queue = { n = 0 }
    self.marked = {}
    self.stats = { seen = 0, made = 0 }
end)

TerrainRocks.TIERS = TIERS

---Chooses the patches whose rocks are seen from the eye: those the patches drawn this frame are, or lie in, but for
---those under the sea. Rocks placed by another climate than its material's now (none before its map was ready) keep
---that climate's snow until they are placed again.
---@param terrain PlanetTerrain updated this frame
function TerrainRocks:update(terrain)
    tick = tick + 1
    local seen, queue, marked = self.seen, self.queue, self.marked
    seen.n, queue.n = 0, 0
    for key in pairs(marked) do marked[key] = nil end
    local look = self.look
    self.stats.seen = 0
    if (look.rocks or 0) <= 0 and (look.rocksRough or 0) <= 0 then return end
    local radiusM = terrain.r / ScaleConfig:toGameUnits(1, "planet")
    local drawn = terrain.drawn
    local climate = terrain:groundClimate()
    for t, tier in ipairs(TIERS) do
        local level = terrain.maxLevel - tier.up
        for k = 1, drawn.n do
            local d = drawn[k]
            local nearM = d.near * radiusM
            if nearM >= tier.far then break end
            if level >= 0 and d.level >= level and not drowned(terrain, d.tile) then
                local tile = d.tile
                local over = 2 ^ (d.level - level)
                local ix, iy = math.floor(tile.ix / over), math.floor(tile.iy / over)
                local key = terrain.keyOf(d.face, level, ix, iy)
                local at = over > 1 and terrain.tiles[key] or tile
                if at and not marked[key] then
                    marked[key] = true
                    local n = seen.n + 1
                    seen.n = n
                    local s = seen[n] or {}
                    seen[n] = s
                    local size = 2 / 2 ^ level
                    s.tile, s.tier, s.nearM, s.face, s.level, s.ix, s.iy = at, t, nearM, d.face, level, ix, iy
                    s.firstX, s.firstY, s.spacing = -1 + ix * size, -1 + iy * size, size / terrain.N
                    s.dx, s.dy, s.dz = terrain.faceDir(d.face, s.firstX + 0.5 * size, s.firstY + 0.5 * size)
                    local slot = slotOf(at, t)
                    if slot then usedAt[slot] = tick end
                    if not slot or at.rocksClimate[t] ~= climate then
                        queue.n = queue.n + 1
                        queue[queue.n] = s
                    end
                end
            end
        end
        for key in pairs(marked) do marked[key] = nil end
    end
    self.stats.seen = seen.n
end

---Places the rocks of up to `PER_FRAME` of the patches that wait for them (after this frame's terrain tiles are
---made), outside any pass.
---@param terrain PlanetTerrain
---@param terrainAtlas Tex2D
function TerrainRocks:make(terrain, terrainAtlas)
    local queue = self.queue
    self.stats.made = 0
    if queue.n == 0 then return end
    atlasTex()
    local look = self.look
    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_rocks')
    self.paramsType = self.paramsType or shader:blockType('Params')
    local mat = terrain.material
    local climate = terrain:groundClimate()
    local mp = mat and mat:params()
    local pass = Renderer:beginPass(atlasDesc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, terrainAtlas:view(), Samplers.Point)
    pass:setInput(1, (climate or PlanetMaterials.emptyClimate()):view(), Samplers.LinearClamp)
    pass:setInput(2, (mat and mat.textures.surface or PlanetMaterials.emptyClimate()):view(), Samplers.LinearClamp)
    local split = terrain.split
    for k = 1, math.min(PER_FRAME, queue.n) do
        local s = queue[k]
        local slot = claimSlot(s.tile, s.tier)
        if not slot then break end
        s.tile.rocksClimate = s.tile.rocksClimate or {}
        s.tile.rocksClimate[s.tier] = climate
        local tier = TIERS[s.tier]
        local x, y = slotOrigin(slot)
        pass:setViewport(x, y, tier.cells + 2 * BORDER, tier.cells + 2 * BORDER)
        local p = pass:alloc(self.paramsType)
        p.face.x, p.face.y, p.face.z, p.face.w = s.face - 1, x, y, tier.cells
        p.patchRect.x, p.patchRect.y, p.patchRect.z, p.patchRect.w = s.firstX, s.firstY, s.spacing, terrain.N
        p.tile.x, p.tile.y = terrain.slotOrigin(s.tile.slot)
        p.relief.x, p.relief.y = terrain.relief, terrain.r / ScaleConfig:toGameUnits(1, "planet")
        p.relief.z = terrain:floorAltitude()
        p.centreHi.x, p.centreLo.x = split(s.dx)
        p.centreHi.y, p.centreLo.y = split(s.dy)
        p.centreHi.z, p.centreLo.z = split(s.dz)
        p.sizes.x, p.sizes.y = tier.least, tier.most
        p.sizes.z, p.sizes.w = look.rocks or 0, math.max(look.rocksRough or 0, look.rocks or 0)
        p.place.x, p.place.y, p.place.w = s.ix % 4096, s.iy % 4096, math.min(4096, 2 ^ s.level)
        p.place.z = (s.face - 1) * 65536 + math.floor(s.ix / 4096) * 256 + math.floor(s.iy / 4096)
        p.weather.x, p.weather.y = look.ice or 0, climate and 1 or 0
        p.weather.z, p.weather.w = mp and mp.climateRelief or 0, mp and mp.season or 0
        p.seed, p.ocean, p.craters, p.maria = look.seed or 0, look.ocean or 0, look.craters or 0, look.maria or 0
        p.volcanoes, p.dunes, p.lowlands = look.volcanoes or 0, look.dunes or 0, look.lowlands or 0
        p.earthRadii, p.lava = look.earthRadii or 1, look.lava or 0
        pass:drawFullscreen()
        self.stats.made = self.stats.made + 1
    end
    for k = 0, 2 do pass:clearInput(k) end
    pass:finish()
    queue.n = 0
end

---The rocks of tier `t` on the patch `d` drawn this frame: their slot in the atlas, if they are placed and seen from
---here (none under the sea), how many such patches a side the patch they lie on spans, and `d`'s place in it.
---@return integer|nil slot, number over, number px, number py
local function rocksOn(terrain, d, t, radiusM)
    local tier = TIERS[t]
    local above = d.level - (terrain.maxLevel - tier.up)
    if above < 0 or d.near * radiusM >= tier.far or drowned(terrain, d.tile) then return nil, 1, 0, 0 end
    local over = 2 ^ above
    local ix, iy = math.floor(d.tile.ix / over), math.floor(d.tile.iy / over)
    local tile = over > 1 and terrain.tiles[terrain.keyOf(d.face, d.level - above, ix, iy)] or d.tile
    return slotOf(tile, t), over, d.tile.ix - ix * over, d.tile.iy - iy * over
end

---Draws the rocks on the patches drawn this frame, each patch's on its own ground, into the open pass, its material
---the planet's (as the patches').
---@param pass RenderPass
---@param terrain PlanetTerrain
---@param terrainAtlas Tex2D
---@param f table the frame the patches were drawn in
---@param it ffi.cdata* the planet's inverse transpose (its normals' matrix)
function TerrainRocks:draw(pass, terrain, terrainAtlas, f, it)
    if self.seen.n == 0 or not atlas then return end
    local shader = Cache.Shader('terrain_rock', 'material/planet_rock')
    local DrawBlock = self.drawBlockType or shader:blockType('DrawBlock')
    self.drawBlockType = DrawBlock
    local drawn = terrain.drawn
    local open = false
    for t, tier in ipairs(TIERS) do
        for k = 1, drawn.n do
            local d = drawn[k]
            local nearM = d.near * f.radiusM
            if nearM >= tier.far then break end
            local slot, over, px, py = rocksOn(terrain, d, t, f.radiusM)
            if slot then
                local cells = tier.cells / over
                local mesh = meshFor(tier, cells, nearM)
                -- Upload first: an upload between `alloc` and the draw would flush the block early.
                mesh:resourceId(Renderer)
                if not open then
                    pass:setPipeline(Pipelines.get(shader, terrain.pipelineState()))
                    pass:setInput(0, terrainAtlas:view(), Samplers.Point)
                    pass:setInput(1, atlas:view(), Samplers.Point)
                    terrain:bindShadow(pass, 2)
                    open = true
                end
                local b = pass:alloc(DrawBlock)
                terrain.fillPatch(b, d, f)
                ffi.copy(b.mWorldIT, it, 64)
                local x, y = slotOrigin(slot)
                local u = b.drawUser
                u[0], u[1], u[2] = x + BORDER + px * cells, y + BORDER + py * cells, cells
                -- A salt for their shapes, the same each time they are placed and whichever patch draws them.
                u[3] = ((d.tile.ix - px) / over * 13 + (d.tile.iy - py) / over * 7 + d.face * 31 + t * 17) % 97
                u[7] = terrain.pxAngle or 1e-3
                u[24] = f.cloudTime
                u[8], u[9] = SHRINK_FROM * tier.far, tier.far
                pass:drawMesh(mesh)
            end
        end
    end
    if open then
        for k = 0, 3 do pass:clearInput(k) end
    end
end

---What the ground of the patch `d` needs to find the rocks on it (include/terrain_rock_shade's drawUser[0] y, z, w):
---their slots in the atlas by size, its place in the patches they lie on, and its level over the finest.
---@param terrain PlanetTerrain
---@param d table a patch drawn this frame
---@param radiusM number the planet's radius (metres)
---@return number slots, number places, number coarser
function TerrainRocks:under(terrain, d, radiusM)
    local coarser = terrain.maxLevel - d.level
    if self.seen.n == 0 or coarser > TIERS[#TIERS].up then return 0, 0, 0 end
    local slots, places, base = 0, 0, 1
    for t in ipairs(TIERS) do
        local slot, _, px, py = rocksOn(terrain, d, t, radiusM)
        if slot then
            slots = slots + (slot + 1) * base
            places = places + PLACE_BITS[t] * (px + TIERS[t].across * py)
        end
        base = base * 160
    end
    return slots, places, coarser
end

---The atlas the rocks' places are kept in (outside any pass).
---@return Tex2D
function TerrainRocks.atlas()
    return atlasTex()
end

---A patch's rocks, read now (tests): each { i, j its cell, x, y its place over the patch (0..1), size (metres), snow
---(0..1) }; nil if they are not placed.
---@param s table an entry of `seen`
---@param border boolean|nil its border's as well (cells -1 and `cells`), its neighbours' rocks
---@return { i: integer, j: integer, x: number, y: number, size: number, snow: number }[]|nil
function TerrainRocks:read(s, border)
    local slot = slotOf(s.tile, s.tier)
    if not slot then return nil end
    local cells = TIERS[s.tier].cells
    local out = border and BORDER or 0
    local side = cells + 2 * out
    local x, y = slotOrigin(slot)
    local bytes = Renderer:readSync(atlas:view(), x + BORDER - out, y + BORDER - out, side, side, TexFormat.RGBA32F)
    if bytes:isEmpty() then return nil end
    bytes:rewind()
    local rocks = {}
    for j = -out, cells - 1 + out do
        for i = -out, cells - 1 + out do
            local cx, cy, size, snow = bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32()
            if size > 0 then
                rocks[#rocks + 1] = { i = i, j = j, x = (i + cx) / cells, y = (j + cy) / cells, size = size,
                    snow = snow }
            end
        end
    end
    return rocks
end

return TerrainRocks
