local ffi             = require("ffi")
local Cache           = require("Render.Cache")
local Pipelines       = require("Render.Pipelines")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local ScaleConfig     = require("Config.Gen.UniverseScaleConfig")

-- Where a tier's objects start to shrink away, as a share of how far they are drawn.
local SHRINK_FROM = 0.75
-- The atlas: a tile's side (texels: the most cells a side and the widest border, its neighbours' objects whose shade
-- falls on it), tiles a row, rows; tiles made a frame at most by each kind.
local TILE = 80
local PER_ROW, ROWS = 12, 16
local SLOTS = PER_ROW * ROWS
local PER_FRAME = 4

-- The atlas is shared by every terrain and kind. A slot's owner is the terrain tile its objects lie on
-- (`tile.objects[tier.id]` its slot while it holds it), and when it was last drawn (`tick`, counted by every update).
local atlas, atlasDesc
local owner, ownerTier, usedAt, tick = {}, {}, {}, 0
local tiersMade = 0

local function atlasTex()
    if not atlas then
        atlas = Tex2D.CreateDesc(Renderer, PER_ROW * TILE, ROWS * TILE, TexFormat.RGBA16F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled, TexUsage.CopySrc))
        atlasDesc = RenderPassDesc.Create("Terrain.objects")
        atlasDesc:color(0, atlas:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return atlas
end

local function slotOrigin(slot)
    return (slot % PER_ROW) * TILE, math.floor(slot / PER_ROW) * TILE
end

-- The slot of `tile`'s objects of `tier`, if it holds one.
local function slotOf(tile, tier)
    local slot = tile.objects and tile.objects[tier.id]
    if slot and owner[slot] == tile and ownerTier[slot] == tier.id then return slot end
end

-- Whether a patch's tile lies wholly under the sea, once its altitudes have been read back.
local function drowned(terrain, tile)
    return tile.hi ~= nil and tile.hi <= terrain:floorAltitude()
end

-- A slot for `tile`'s objects of `tier`: its own, else a free one, else the one drawn longest ago (not within the last
-- few updates).
local function claimSlot(tile, tier)
    local own = slotOf(tile, tier)
    if own then return own end
    local pick, pickUsed
    for slot = 0, SLOTS - 1 do
        local used = owner[slot] and usedAt[slot] or -1
        if used < tick - 4 and (not pickUsed or used < pickUsed) then pick, pickUsed = slot, used end
    end
    if not pick then return nil end
    owner[pick], ownerTier[pick], usedAt[pick] = tile, tier.id, tick
    tile.objects = tile.objects or {}
    tile.objects[tier.id] = pick
    return pick
end

--- What lies or stands on a terrain planet's ground near the eye (`PlanetTerrain`), a kind of it at a time
--- (`TerrainRocks`, `TerrainTrees`): each of a kind's tiers on patches as wide as it is seen far. A patch's objects
--- are placed once on the GPU (the kind's `placing` shader), one a cell of a grid at most, in a tile of an atlas all
--- kinds share. Each patch of the terrain drawn there draws the objects on it, on its own ground, as one shared mesh
--- (the kind's `shaders`). The ground finds their shade from the same tiles. They are only seen: nothing collides
--- with them.
---
--- A tier: { up = the level it lies on above the finest, across = the finest patches a side of the patch it lies on
--- (2^up), cells = a patch's cells a side, border = the cells of its neighbours' round them (1), far = how far it is
--- drawn (metres from the eye) }.
---Design: doc/script/planets.md
---@class TerrainObjects
---@field kind { name: string, tiers: table[], placing: string, shaders: string[], inputs: integer|nil } its kind, the
---same for every world: its placing shader, those it is drawn with and the last input they read (3)
---@overload fun(self: TerrainObjects): TerrainObjects class internal
---@overload fun(): TerrainObjects class external
local TerrainObjects = Class("TerrainObjects", function(self)
    -- The patches whose objects are seen this frame, by tier, nearest first, and those still to be made.
    self.seen = { n = 0 }
    self.queue = { n = 0 }
    self.marked = {}
    self.stats = { seen = 0, made = 0 }
end)

---`tiers`, each with an id of its own among all kinds'.
---@param tiers table[]
---@return table[]
function TerrainObjects.tiers(tiers)
    for _, tier in ipairs(tiers) do
        tiersMade = tiersMade + 1
        tier.id = tiersMade
        tier.border = tier.border or 1
        assert(tier.cells + 2 * tier.border <= TILE)
    end
    return tiers
end

---Whether its world has any of the kind.
---@param terrain PlanetTerrain
---@return boolean
function TerrainObjects:grows(terrain)
    return true
end

---What the kind's placing shader takes besides the patch's place: `p` its parameters.
---@param p table
---@param tier table
---@param terrain PlanetTerrain
---@param s table the patch, one of `seen`
function TerrainObjects:fillPlacing(p, tier, terrain, s) end

---Whether a patch whose objects are placed is to have them placed again, as more is known round it now.
---@param terrain PlanetTerrain
---@param tier table
---@param s table the patch, one of `seen`
---@return boolean
function TerrainObjects:outdated(terrain, tier, s)
    return false
end

---The shared mesh of `cells` x `cells` objects of `tier`, seen from `nearM` metres.
---@param tier table
---@param cells number
---@param nearM number
---@return Mesh
function TerrainObjects:meshFor(tier, cells, nearM)
    error(self.kind.name .. " has no meshes")
end

---Chooses the patches whose objects are seen from the eye: those the patches drawn this frame are, or lie in, but for
---those under the sea. Objects placed by another climate than its material's now (none before its map was ready) stay
---as that climate had them until they are placed again.
---@param terrain PlanetTerrain updated this frame
function TerrainObjects:update(terrain)
    tick = tick + 1
    local seen, queue, marked = self.seen, self.queue, self.marked
    seen.n, queue.n = 0, 0
    for key in pairs(marked) do marked[key] = nil end
    self.stats.seen = 0
    if not self:grows(terrain) then return end
    local radiusM = terrain.r / ScaleConfig:toGameUnits(1, "planet")
    local drawn = terrain.drawn
    local climate = terrain:groundClimate()
    for t, tier in ipairs(self.kind.tiers) do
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
                    local slot = slotOf(at, tier)
                    if slot then usedAt[slot] = tick end
                    if not slot or at.objectsClimate[tier.id] ~= climate or self:outdated(terrain, tier, s) then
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

---Places the objects of up to `PER_FRAME` of the patches that wait for them (after this frame's terrain tiles are
---made), outside any pass.
---@param terrain PlanetTerrain
---@param terrainAtlas Tex2D
function TerrainObjects:make(terrain, terrainAtlas)
    local queue = self.queue
    self.stats.made = 0
    if queue.n == 0 then return end
    atlasTex()
    local shader = Cache.Shader('fullscreen_ndc', self.kind.placing)
    self.paramsType = self.paramsType or shader:blockType('Params')
    local climate = terrain:groundClimate()
    local pass = Renderer:beginPass(atlasDesc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, terrainAtlas:view(), Samplers.Point)
    pass:setInput(1, (climate or PlanetMaterials.emptyClimate()):view(), Samplers.LinearClamp)
    self:bindPlacing(pass, 2)
    local split = terrain.split
    for k = 1, math.min(PER_FRAME, queue.n) do
        local s = queue[k]
        local tier = self.kind.tiers[s.tier]
        local slot = claimSlot(s.tile, tier)
        if not slot then break end
        s.tile.objectsClimate = s.tile.objectsClimate or {}
        s.tile.objectsClimate[tier.id] = climate
        local x, y = slotOrigin(slot)
        pass:setViewport(x, y, tier.cells + 2 * tier.border, tier.cells + 2 * tier.border)
        local p = pass:alloc(self.paramsType)
        p.face.x, p.face.y, p.face.z, p.face.w = s.face - 1, x, y, tier.cells
        p.patchRect.x, p.patchRect.y, p.patchRect.z, p.patchRect.w = s.firstX, s.firstY, s.spacing, terrain.N
        p.tile.x, p.tile.y = terrain.slotOrigin(s.tile.slot)
        p.relief.x, p.relief.y = terrain.relief, terrain.r / ScaleConfig:toGameUnits(1, "planet")
        p.relief.z = terrain:floorAltitude()
        p.centreHi.x, p.centreLo.x = split(s.dx)
        p.centreHi.y, p.centreLo.y = split(s.dy)
        p.centreHi.z, p.centreLo.z = split(s.dz)
        p.place.x, p.place.y, p.place.w = s.ix % 4096, s.iy % 4096, math.min(4096, 2 ^ s.level)
        p.place.z = (s.face - 1) * 65536 + math.floor(s.ix / 4096) * 256 + math.floor(s.iy / 4096)
        self:fillPlacing(p, tier, terrain, s)
        pass:drawFullscreen()
        self.stats.made = self.stats.made + 1
    end
    for k = 0, 2 do pass:clearInput(k) end
    pass:finish()
    queue.n = 0
end

---The objects of `tier` on the patch `d` drawn this frame: their slot in the atlas, if they are placed and seen from
---here (none under the sea), how many such patches a side the patch they lie on spans, and `d`'s place in it.
---@return integer|nil slot, number over, number px, number py
local function objectsOn(terrain, d, tier, radiusM)
    local above = d.level - (terrain.maxLevel - tier.up)
    if above < 0 or d.near * radiusM >= tier.far or drowned(terrain, d.tile) then return nil, 1, 0, 0 end
    local over = 2 ^ above
    local ix, iy = math.floor(d.tile.ix / over), math.floor(d.tile.iy / over)
    local tile = over > 1 and terrain.tiles[terrain.keyOf(d.face, d.level - above, ix, iy)] or d.tile
    return slotOf(tile, tier), over, d.tile.ix - ix * over, d.tile.iy - iy * over
end

---Draws the objects on the patches drawn this frame, each patch's on its own ground, into the open pass, its material
---the planet's (as the patches').
---@param pass RenderPass
---@param terrain PlanetTerrain
---@param terrainAtlas Tex2D
---@param f table the frame the patches were drawn in
---@param it ffi.cdata* the planet's inverse transpose (its normals' matrix)
function TerrainObjects:draw(pass, terrain, terrainAtlas, f, it)
    if self.seen.n == 0 or not atlas then return end
    local shader = Cache.Shader(self.kind.shaders[1], self.kind.shaders[2])
    local DrawBlock = self.drawBlockType or shader:blockType('DrawBlock')
    self.drawBlockType = DrawBlock
    local drawn = terrain.drawn
    local open = false
    for _, tier in ipairs(self.kind.tiers) do
        for k = 1, drawn.n do
            local d = drawn[k]
            local nearM = d.near * f.radiusM
            if nearM >= tier.far then break end
            local slot, over, px, py = objectsOn(terrain, d, tier, f.radiusM)
            if slot then
                local cells = tier.cells / over
                local mesh = self:meshFor(tier, cells, nearM)
                -- Upload first: an upload between `alloc` and the draw would flush the block early.
                mesh:resourceId(Renderer)
                if not open then
                    pass:setPipeline(Pipelines.get(shader, terrain.pipelineState()))
                    pass:setInput(0, terrainAtlas:view(), Samplers.Point)
                    pass:setInput(1, atlas:view(), Samplers.Point)
                    self:bindDrawing(pass, terrain)
                    open = true
                end
                local b = pass:alloc(DrawBlock)
                terrain.fillPatch(b, d, f)
                ffi.copy(b.mWorldIT, it, 64)
                local x, y = slotOrigin(slot)
                local u = b.drawUser
                u[0], u[1], u[2] = x + tier.border + px * cells, y + tier.border + py * cells, cells
                -- A salt for their shapes, the same each time they are placed and whichever patch draws them.
                u[3] = ((d.tile.ix - px) / over * 13 + (d.tile.iy - py) / over * 7 + d.face * 31 + tier.id * 17) % 97
                u[7] = terrain.pxAngle or 1e-3
                u[24] = f.cloudTime
                u[8], u[9] = SHRINK_FROM * tier.far, tier.far
                pass:drawMesh(mesh)
            end
        end
    end
    if open then
        for k = 0, self.kind.inputs or 3 do pass:clearInput(k) end
    end
end

---What the ground of the patch `d` needs to find the kind's objects on it: for each tier in turn `take(slot, place)`,
---their slot in the atlas plus 1 (0: none) and the patch's place in the patches they lie on. False when none is near.
---@param terrain PlanetTerrain
---@param d table a patch drawn this frame
---@param radiusM number the planet's radius (metres)
---@param take fun(t: integer, slot: integer, place: integer)
---@return boolean
function TerrainObjects:eachUnder(terrain, d, radiusM, take)
    local tiers = self.kind.tiers
    if self.seen.n == 0 or terrain.maxLevel - d.level > tiers[#tiers].up then return false end
    for t, tier in ipairs(tiers) do
        local slot, _, px, py = objectsOn(terrain, d, tier, radiusM)
        if slot then take(t, slot + 1, px + tier.across * py) end
    end
    return true
end

---Binds what the kind's shaders read besides the two atlases, as inputs from 2 to its `inputs`.
---@param pass RenderPass
---@param terrain PlanetTerrain
function TerrainObjects:bindDrawing(pass, terrain)
    terrain:bindShadow(pass, 2)
end

---Binds what the kind's placing shader reads besides the terrain's atlas and its climate, as inputs from `first`.
---@param pass RenderPass
---@param first integer
function TerrainObjects:bindPlacing(pass, first) end

---The atlas the objects' places are kept in (outside any pass).
---@return Tex2D
function TerrainObjects.atlas()
    return atlasTex()
end

---A patch's objects, read now (tests): each { i, j its cell, x, y its place over the patch (0..1), size (metres), w the
---last of its texel }; nil if they are not placed.
---@param s table an entry of `seen`
---@param border boolean|nil its border's as well (cells under 0 and from `cells` on), its neighbours'
---@return { i: integer, j: integer, x: number, y: number, size: number, w: number }[]|nil
function TerrainObjects:read(s, border)
    local tier = self.kind.tiers[s.tier]
    local slot = slotOf(s.tile, tier)
    if not slot then return nil end
    local cells = tier.cells
    local out = border and tier.border or 0
    local side = cells + 2 * out
    local x, y = slotOrigin(slot)
    local bytes = Renderer:readSync(atlas:view(), x + tier.border - out, y + tier.border - out, side, side,
        TexFormat.RGBA32F)
    if bytes:isEmpty() then return nil end
    bytes:rewind()
    local objects = {}
    for j = -out, cells - 1 + out do
        for i = -out, cells - 1 + out do
            local cx, cy, size, w = bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32()
            if size > 0 then
                objects[#objects + 1] = { i = i, j = j, x = (i + cx) / cells, y = (j + cy) / cells, size = size,
                    w = w }
            end
        end
    end
    return objects
end

return TerrainObjects
