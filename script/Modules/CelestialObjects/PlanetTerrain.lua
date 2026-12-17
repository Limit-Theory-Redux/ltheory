local ffi           = require("ffi")
local Cache         = require("Render.Cache")
local Pipelines     = require("Render.Pipelines")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PlanetHeight  = require("Modules.CelestialObjects.PlanetHeight")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")

-- The grid's quads a side, the tile's border (texels the vertex stage reads past the edge), a tile's side.
local N = 64
local BORDER = 2
local TILE = N + 1 + 2 * BORDER
-- The atlas (two floats a texel: altitude and morph): its size, tiles a row, rows, and tiles in all.
local ATLAS_W, ATLAS_H = 4096, 2048
local PER_ROW, ROWS = math.floor(ATLAS_W / TILE), math.floor(ATLAS_H / TILE)
local SLOTS = PER_ROW * ROWS
-- Tiles made a frame at most.
local GEN_PER_FRAME = 16
-- The quad a patch aims for on screen (pixels), and the least distance a patch splits at, in its own sizes.
local QUAD_PX = 7
local MIN_SPLIT = 2.5
-- The share of the atlas's slots a frame's tiles may fill before the patches coarsen (and below which they
-- refine again), and how fast either goes, a frame.
local SLOTS_HIGH, SLOTS_LOW, LOD_EASE = 0.85, 0.7, 0.03
-- Where a level's morph starts, as a share of where it ends.
local MORPH_START = 0.7
-- The finest vertices' spacing (metres).
local FINEST_M = 0.5
-- Colliders: the coarsest level whose vertices are this close (metres) has its heights read back.
local COLLIDER_M = 4.0
-- Tiles of this level and coarser are never given up while their terrain lives.
local KEEP_LEVEL = 1
-- The skirt's depth, in the patch's vertex spacings.
local SKIRT = 3
-- The geometry's relief per unit of the far body's (`PlanetHeight.scale`): mountains at a lifelike height
-- (include/planet_height's kPlanetTerrainRelief; the light is turned as the far body's from high up).
local RELIEF_SHARE = 0.25
--- A terrain planet's ground as geometry: a quadtree over the six faces of its cube (CDLOD). Each frame
--- the patches round the eye are chosen by distance, finer the nearer, each drawn as the shared grid mesh
--- moved to the ground its tile of the terrain atlas holds (vertex/terrain), shaded by the planet's own
--- surface material, so near and far are one surface (include/planet_height).
---
--- - A patch's tile is made once (gen/terrain_patch), when the patch is first wanted, at most
---   `GEN_PER_FRAME` a frame, coarse ones and near ones first; tiles are kept in a cache and the least
---   recently drawn ones reused. A patch whose children are not all made yet is drawn whole meanwhile.
--- - Vertices morph toward the parent patch's ground across the last part of their level's range, so
---   levels meet without cracks or pops; skirts hide what is left.
--- - Patches past the horizon (the ground's highest mountains included) or outside the view are not drawn.
--- - Positions: the patch's centre relative to the eye in double precision, the vertices' offsets from it
---   in single, so nothing jitters at a planet's scale.
--- - Colliders: when a patch fine enough for them first gets its tile, its heights are read back
---   (`colliderTile`), so they are there before a ship reaches it.
---
--- Units: the planet's frame in radii (1 the sphere), the world in game units.
---Design: doc/script/planets.md
---@class PlanetTerrain
---@overload fun(self: PlanetTerrain, look: PlanetLookValues, material: Material): PlanetTerrain class internal
---@overload fun(look: PlanetLookValues, material: Material): PlanetTerrain class external
local PlanetTerrain = Class("PlanetTerrain", function(self, look, material)
    self.look = look
    self.material = material
    -- Planet radii of height per unit of `h` (include/planet_height): the geometry's relief.
    self.relief = PlanetHeight.scale(look) * RELIEF_SHARE
    self.floorH = (look.ocean or 0) > 0 and 0.5 or -1
    -- The lowest ground (radii above the sphere): the sea's floor where there is one, else the deepest.
    self.lowest = (look.ocean or 0) > 0 and 0 or -0.5 * self.relief
    ---@type table<number, { slot: integer, used: integer, level: integer }>
    self.tiles = {}
    self.slotKey = {}
    self.free = {}
    self.queue = {}
    self.queued = {}
    self.frame = 0
    self.drawn = { n = 0 }
    ---@type table<number, { ticket: ReadbackTicket|nil, heights: table|nil }>
    self.colliders = {}
    self.stats = { drawn = 0, made = 0, wanted = 0, used = 0 }
    -- The patches' split distances, scaled down while the atlas is short of slots.
    self.lodScale = 1
end)

PlanetTerrain.TILE, PlanetTerrain.N, PlanetTerrain.BORDER = TILE, N, BORDER

---The geometry's relief (planet radii per unit of height) of a planet's look.
---@param look PlanetLookValues
---@return number
function PlanetTerrain.reliefOf(look)
    return PlanetHeight.scale(look) * RELIEF_SHARE
end

-- The faces (as `PlanetHeight.FACES`, TexGen.Cube's look and up) with their right, as plain numbers.
local FACES = {}
for i, f in ipairs(PlanetHeight.FACES) do
    local lx, ly, lz = f.look.x, f.look.y, f.look.z
    local ux, uy, uz = f.up.x, f.up.y, f.up.z
    -- right = normalize(cross(up, look))
    local rx, ry, rz = uy * lz - uz * ly, uz * lx - ux * lz, ux * ly - uy * lx
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    FACES[i] = { lx = lx, ly = ly, lz = lz, ux = ux, uy = uy, uz = uz, rx = rx / rl, ry = ry / rl, rz = rz / rl }
end

---A patch's key: its face (1..6), level and place in its level's grid.
local function keyOf(face, level, ix, iy)
    return ((face * 32 + level) * 1048576 + ix) * 1048576 + iy
end

---`x` as include/planet_height's `PlanetPoint` holds a coordinate: a high part with 12 significant bits (its
---products with the detail's frequencies exact in a float) and the rest.
local function split(x)
    if x == 0 then return 0, 0 end
    local m, e = math.frexp(x)
    local hi = math.ldexp(math.floor(m * 4096 + 0.5) / 4096, e)
    return hi, x - hi
end

---The unit direction at face coordinates `x`, `y` (-1..1) of face `f`, in doubles.
local function faceDir(f, x, y)
    local qx = f.lx + x * f.rx - y * f.ux
    local qy = f.ly + x * f.ry - y * f.uy
    local qz = f.lz + x * f.rz - y * f.uz
    local l = math.sqrt(qx * qx + qy * qy + qz * qz)
    return qx / l, qy / l, qz / l
end

-- The shared grid: (N + 1)^2 vertices and a skirt round them (uv: the vertex's place in the grid; the
-- normal's x 1 on the skirt), quads split from their first corner to their last.
local gridMesh
local function grid()
    if gridMesh then return gridMesh end
    local mesh = Mesh.Create()
    local function vertex(i, j, skirt)
        mesh:addVertex(0, 0, 0, skirt, 0, 1, i, j)
    end
    for j = 0, N do
        for i = 0, N do vertex(i, j, 0) end
    end
    local function at(i, j) return j * (N + 1) + i end
    for j = 0, N - 1 do
        for i = 0, N - 1 do
            local a, b, c, d = at(i, j), at(i + 1, j), at(i, j + 1), at(i + 1, j + 1)
            mesh:addTri(a, d, b)
            mesh:addTri(a, c, d)
        end
    end
    -- The skirt: each edge's vertices again, lowered, joined to the edge.
    local function skirt(edge)
        local first = mesh:getVertexCount()
        for k = 0, N do
            local i, j = edge(k)
            vertex(i, j, 1)
        end
        for k = 0, N - 1 do
            local i0, j0 = edge(k)
            local i1, j1 = edge(k + 1)
            local top0, top1 = at(i0, j0), at(i1, j1)
            local low0, low1 = first + k, first + k + 1
            mesh:addTri(top0, low0, low1)
            mesh:addTri(top0, low1, top1)
        end
    end
    skirt(function(k) return k, 0 end)
    skirt(function(k) return N, k end)
    skirt(function(k) return N - k, N end)
    skirt(function(k) return 0, N - k end)
    gridMesh = mesh
    return mesh
end

-- The atlas, and beside it one texel a slot: the altitudes its tile spans (gen/terrain_range).
local atlas, atlasDesc, ranges, rangesDesc
local function atlasTex()
    if not atlas then
        atlas = Tex2D.CreateDesc(Renderer, ATLAS_W, ATLAS_H, TexFormat.RG32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled, TexUsage.Data, TexUsage.CopySrc))
        atlasDesc = RenderPassDesc.Create("Terrain.patches")
        atlasDesc:color(0, atlas:view(), LoadOp.Load, 0, 0, 0, 0)
        ranges = Tex2D.CreateDesc(Renderer, PER_ROW, ROWS, TexFormat.RGBA32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.CopySrc))
        rangesDesc = RenderPassDesc.Create("Terrain.ranges")
        rangesDesc:color(0, ranges:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return atlas
end
-- The atlas is shared by every planet's terrain: its slots are handed out here.
local slotOwner = {}
local nextSlot = 0

---The texel the slot's tile starts at.
local function slotOrigin(slot)
    return (slot % PER_ROW) * TILE, math.floor(slot / PER_ROW) * TILE
end

---The level whose vertices' spacing is `metres` or finer, on a planet of radius `r` (game units).
local function levelFor(r, metres)
    local units = ScaleConfig:toGameUnits(metres, "planet")
    -- A level-L patch spans 2 / 2^L of the face, about as many radii.
    return math.max(0, math.ceil(math.log(2 * r / (N * units)) / math.log(2)))
end

---The rotation `q` (x, y, z, w) applied to `x`, `y`, `z`, in doubles.
local function rotate(q, x, y, z, inverse)
    local qx, qy, qz, qw = q.x, q.y, q.z, q.w
    if inverse then qx, qy, qz = -qx, -qy, -qz end
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + (qy * tz - qz * ty), y + qw * ty + (qz * tx - qx * tz), z + qw * tz + (qx * ty - qy * tx)
end

local scratchPos, scratchRot = Position(), Quat.Identity()
local function byNear(a, b) return a.near < b.near end
local worldScratch = Matrix.Identity()

---Chooses the patches to draw this frame and asks for the tiles they lack.
---@param rb RigidBody the planet's body
---@param resY number the view's height in pixels
---@return boolean ready whether every face has a tile (the terrain can stand for the sphere)
function PlanetTerrain:update(rb, resY)
    self.frame = self.frame + 1
    local eye = CameraManager:getEye()
    if not eye then return false end
    rb:getPos(scratchPos)
    rb:getRot(scratchRot)
    local r = rb:getScale()
    self.r = r
    -- The eye in the planet's frame (radii), and the view's forward.
    local ex, ey, ez = rotate(scratchRot, (eye.x - scratchPos.x) / r, (eye.y - scratchPos.y) / r,
        (eye.z - scratchPos.z) / r, true)
    local fwd = CameraManager:getForward()
    local fx, fy, fz = rotate(scratchRot, fwd.x, fwd.y, fwd.z, true)
    self.eyeLocal = { ex, ey, ez }
    local eyeDist = math.sqrt(ex * ex + ey * ey + ez * ez)
    local fov = CameraManager:getFov() * math.pi / 180
    local pxAngle = 2 * math.tan(fov * 0.5) / resY
    -- A patch's view cone: past the view's half diagonal (16:9) it is not seen.
    local coneCos = math.cos(math.atan(math.tan(fov * 0.5) * 2.05))
    local maxLevel = levelFor(r, FINEST_M)
    self.maxLevel = maxLevel
    self.colliderLevel = levelFor(r, COLLIDER_M)
    -- The highest ground (radii above the sphere) and the horizon seen past it.
    local top = 0.5 * self.relief
    local horizon = eyeDist > 1 and (math.acos(math.min(1, 1 / eyeDist)) + math.acos(1 / (1 + top))) or math.pi

    local drawn = self.drawn
    drawn.n = 0
    local tiles = self.tiles
    local frame = self.frame
    local wanted = 0

    local lodScale = self.lodScale
    local function splitDist(level)
        local size = 2 / 2 ^ level
        return lodScale * math.max(size / (N * QUAD_PX * pxAngle), MIN_SPLIT * size)
    end
    local used = 0

    local function want(face, level, ix, iy, dist)
        if self:queueTile(face, level, ix, iy, dist) then wanted = wanted + 1 end
    end

    local function touch(tile)
        if tile.used ~= frame then
            tile.used = frame
            used = used + 1
        end
    end

    -- A patch's place and bounds: its centre's direction, its tile if made, whether it is out of sight
    -- (past the horizon or outside the view), its bounding sphere's least distance from the eye, and the
    -- altitudes it spans (its own once known, else `lo`, `hi`: its parent's).
    local function bounds(face, level, ix, iy, lo, hi)
        local size = 2 / 2 ^ level
        local dx, dy, dz = faceDir(FACES[face], -1 + (ix + 0.5) * size, -1 + (iy + 0.5) * size)
        local tile = tiles[keyOf(face, level, ix, iy)]
        if tile then
            self:pollRange(tile)
            if tile.lo then lo, hi = tile.lo, tile.hi end
        end
        -- The sphere: about its span over the face (a face unit is up to a radian) and its ground's
        -- altitudes, centred between them.
        local mid = 1 + 0.5 * (lo + hi)
        local half = 0.5 * (hi - lo)
        local span = 0.75 * size * (1 + hi)
        local radius = math.sqrt(span * span + half * half)
        local vx, vy, vz = dx * mid - ex, dy * mid - ey, dz * mid - ez
        local dist = math.sqrt(vx * vx + vy * vy + vz * vz)
        local near = math.max(0, dist - radius)
        -- Past the horizon: the patch's centre is further round than the horizon and its own reach.
        local angle = math.acos(math.max(-1, math.min(1, (dx * ex + dy * ey + dz * ez) / eyeDist)))
        local hidden = angle - 0.75 * size > horizon
        -- Outside the view (unless the eye is within it).
        if not hidden and dist > radius then
            local c = (vx * fx + vy * fy + vz * fz) / dist
            local spread = math.asin(math.min(1, radius / dist))
            hidden = math.acos(math.max(-1, math.min(1, c))) - spread > math.acos(coneCos)
        end
        return hidden, near, tile, dx, dy, dz, lo, hi
    end

    -- Returns whether the patch (or what stands for it) was drawn or needs nothing.
    local function visit(face, level, ix, iy, lo, hi)
        local hidden, near, tile, dx, dy, dz
        hidden, near, tile, dx, dy, dz, lo, hi = bounds(face, level, ix, iy, lo, hi)
        if hidden then return true end
        if not tile then
            want(face, level, ix, iy, near)
            return false
        end
        touch(tile)

        local size = 2 / 2 ^ level
        if level < maxLevel and near < splitDist(level) then
            -- Its children: drawn in its place once every one in sight has its tile (one out of sight
            -- needs none). A child's ground lies within its parent's, give or take its own finer detail.
            local cl, pad = level + 1, 0.02 * size
            local clo, chi = lo - pad, hi + pad
            local all = true
            for c = 0, 3 do
                local cx, cy = 2 * ix + c % 2, 2 * iy + math.floor(c / 2)
                local chidden, cnear, ctile = bounds(face, cl, cx, cy, clo, chi)
                if ctile then
                    touch(ctile)
                elseif not chidden then
                    want(face, cl, cx, cy, cnear)
                    all = false
                end
            end
            if all then
                for c = 0, 3 do visit(face, cl, 2 * ix + c % 2, 2 * iy + math.floor(c / 2), clo, chi) end
                return true
            end
        end
        local n = drawn.n + 1
        drawn.n = n
        local d = drawn[n]
        if not d then
            d = {}
            drawn[n] = d
        end
        d.tile, d.level, d.dx, d.dy, d.dz, d.near = tile, level, dx, dy, dz, near
        d.face, d.firstX, d.firstY = face, -1 + ix * size, -1 + iy * size
        local morphEnd = level > 0 and splitDist(level - 1) or 1e30
        d.morphStart, d.morphEnd = MORPH_START * morphEnd, morphEnd
        d.spacing = size / N
        return true
    end

    local all = true
    for face = 1, 6 do
        if not visit(face, 0, 0, 0, self.lowest, top) then all = false end
    end
    -- Nearest first, so the depth test spares the shading of ground hidden behind nearer ground.
    for k = drawn.n + 1, #drawn do drawn[k] = nil end
    table.sort(drawn, byNear)
    self.stats.drawn, self.stats.wanted, self.stats.used = drawn.n, wanted, used
    -- Fewer, coarser patches while the tiles in use and wanted crowd the atlas, finer again once they
    -- leave room.
    local need = used + wanted
    if need > SLOTS_HIGH * SLOTS then
        self.lodScale = math.max(0.25, self.lodScale * (1 - LOD_EASE))
    elseif need < SLOTS_LOW * SLOTS then
        self.lodScale = math.min(1, self.lodScale * (1 + LOD_EASE))
    end
    return all
end

---Asks for patch `ix`, `iy` of level `level` on face `face` (1..6) to have its tile made (by `generate`),
---`dist` its distance from the eye (nearer ones first). Returns its key if it was not made or asked for yet.
---@return number|nil
function PlanetTerrain:queueTile(face, level, ix, iy, dist)
    local key = keyOf(face, level, ix, iy)
    if self.tiles[key] or self.queued[key] then return nil end
    self.queued[key] = true
    local size = 2 / 2 ^ level
    local cx, cy, cz = faceDir(FACES[face], -1 + (ix + 0.5) * size, -1 + (iy + 0.5) * size)
    self.queue[#self.queue + 1] = { key = key, face = face, level = level, ix = ix, iy = iy, dist = dist or 0,
        cx = cx, cy = cy, cz = cz }
    return key
end

---A made tile's texels, read now (tests, tools): for each of its `size` x `size` texels (the patch's grid
---with its border, row by row), the ground's altitude (planet radii above the sphere) and how far it moves
---for the parent's footprint, and the unit direction of its vertex; nil if it is not made.
---@param key number
---@return { size: integer, border: integer, altitude: number[], morph: number[], dirs: number[][] }|nil
function PlanetTerrain:readTile(key)
    local tile = self.tiles[key]
    if not tile or not atlas then return nil end
    local face, level, ix, iy = tile.face, tile.level, tile.ix, tile.iy
    local tx, ty = slotOrigin(tile.slot)
    local bytes = Renderer:readSync(atlas:view(), tx, ty, TILE, TILE, TexFormat.RG32F)
    if bytes:isEmpty() then return nil end
    bytes:rewind()
    local out = { size = TILE, border = BORDER, altitude = {}, morph = {}, dirs = {} }
    local size = 2 / 2 ^ level
    for j = 0, TILE - 1 do
        for i = 0, TILE - 1 do
            local k = j * TILE + i + 1
            out.altitude[k], out.morph[k] = bytes:readF32(), bytes:readF32()
            local x = -1 + ix * size + (i - BORDER) * size / N
            local y = -1 + iy * size + (j - BORDER) * size / N
            out.dirs[k] = { faceDir(FACES[face], x, y) }
        end
    end
    return out
end

---The altitudes a made tile spans (planet radii above the sphere), once read back; nil before.
---@param key number
---@return number|nil lo
---@return number|nil hi
function PlanetTerrain:tileRange(key)
    local tile = self.tiles[key]
    if not tile then return nil end
    self:pollRange(tile)
    return tile.lo, tile.hi
end

PlanetTerrain.keyOf = keyOf

---Makes up to `GEN_PER_FRAME` of the wanted tiles (coarse ones first, then near ones), outside any pass.
function PlanetTerrain:generate()
    local queue = self.queue
    self.stats.made = 0
    if #queue == 0 then return end
    table.sort(queue, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.dist < b.dist
    end)
    local tex = atlasTex()
    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_patch')
    self.paramsType = self.paramsType or shader:blockType('Params')
    local look = self.look
    local pass = Renderer:beginPass(atlasDesc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    local made = 0
    local reads = {}
    for k = 1, math.min(GEN_PER_FRAME, #queue) do
        local q = queue[k]
        local slot = self:claimSlot(q.key)
        if not slot then break end
        local tx, ty = slotOrigin(slot)
        pass:setViewport(tx, ty, TILE, TILE)
        local p = pass:alloc(self.paramsType)
        p.face.x, p.face.y, p.face.z = q.face - 1, tx, ty
        local size = 2 / 2 ^ q.level
        p.patchRect.x, p.patchRect.y = -1 + q.ix * size, -1 + q.iy * size
        p.patchRect.z, p.patchRect.w = size / N, N
        -- A vertex's footprint is its spacing over the sphere (a face unit is up to a radian).
        local spacing = size / N
        p.relief.x, p.relief.y, p.relief.z, p.relief.w = self.relief, self.floorH, spacing, 2 * spacing
        p.centreHi.x, p.centreLo.x = split(q.cx)
        p.centreHi.y, p.centreLo.y = split(q.cy)
        p.centreHi.z, p.centreLo.z = split(q.cz)
        p.seed, p.ocean, p.craters = look.seed or 0, look.ocean or 0, look.craters or 0
        p.maria, p.volcanoes = look.maria or 0, look.volcanoes or 0
        pass:drawFullscreen()
        self.tiles[q.key] = { slot = slot, used = self.frame, face = q.face, level = q.level, ix = q.ix, iy = q.iy }
        if q.level == self.colliderLevel and not self.colliders[q.key] then reads[#reads + 1] = q.key end
        made = made + 1
    end
    pass:finish()
    -- The altitudes each new tile spans, read back for its bounds.
    if made > 0 then
        local rangeShader = Cache.Shader('fullscreen_ndc', 'gen/terrain_range')
        self.rangeType = self.rangeType or rangeShader:blockType('Params')
        local rpass = Renderer:beginPass(rangesDesc)
        rpass:setPipeline(Pipelines.get(rangeShader, { vertex = VertexLayout.Fullscreen }))
        rpass:setInput(0, tex:view(), Samplers.Point)
        for k = 1, made do
            local q = queue[k]
            local slot = self.tiles[q.key].slot
            rpass:setViewport(slot % PER_ROW, math.floor(slot / PER_ROW), 1, 1)
            local p = rpass:alloc(self.rangeType)
            local tx, ty = slotOrigin(slot)
            p.tile.x, p.tile.y, p.tile.z = tx, ty, N
            rpass:drawFullscreen()
        end
        rpass:clearInput(0)
        rpass:finish()
        for k = 1, made do
            local t = self.tiles[queue[k].key]
            t.rangeTicket = Renderer:readAsync(ranges:view(), t.slot % PER_ROW, math.floor(t.slot / PER_ROW), 1, 1,
                TexFormat.RGBA32F)
        end
    end
    for k = 1, made do self.queued[queue[k].key] = nil end
    -- What was not made stays wanted only if it is asked for again.
    for k = made + 1, #queue do self.queued[queue[k].key] = nil end
    for k = #queue, 1, -1 do queue[k] = nil end
    for _, key in ipairs(reads) do
        local tx, ty = slotOrigin(self.tiles[key].slot)
        self.colliders[key] = { ticket = Renderer:readAsync(tex:view(), tx, ty, TILE, TILE, TexFormat.RG32F) }
    end
    self.stats.made = made
end

---A slot for `key`'s tile: a free one, or the least recently drawn tile's (not one drawn this frame or the
---last, nor one of the two coarsest levels', which every view starts from).
---@return integer|nil
function PlanetTerrain:claimSlot(key)
    if nextSlot < SLOTS then
        local slot = nextSlot
        nextSlot = nextSlot + 1
        slotOwner[slot] = { terrain = self, key = key }
        return slot
    end
    local oldest, oldestUsed
    for slot = 0, SLOTS - 1 do
        local owner = slotOwner[slot]
        local t = owner and owner.terrain.tiles[owner.key]
        local used = t and t.used or -1
        if owner and owner.terrain ~= self then used = used - 1e6 end
        local kept = t and t.level <= KEEP_LEVEL and owner.terrain == self
        if not kept and used < self.frame - 1 and (not oldestUsed or used < oldestUsed) then
            oldest, oldestUsed = slot, used
        end
    end
    if not oldest then return nil end
    local owner = slotOwner[oldest]
    if owner then
        local t = owner.terrain.tiles[owner.key]
        if t and t.rangeTicket then t.rangeTicket:release() end
        owner.terrain.tiles[owner.key] = nil
        -- Its collider goes with it; it is read again when its patch's tile is made again.
        local c = owner.terrain.colliders[owner.key]
        if c and c.ticket then c.ticket:release() end
        owner.terrain.colliders[owner.key] = nil
    end
    slotOwner[oldest] = { terrain = self, key = key }
    return oldest
end

---Takes a tile's altitudes (`lo`, `hi`, planet radii above the sphere) once they have arrived.
---@param tile table
function PlanetTerrain:pollRange(tile)
    local ticket = tile.rangeTicket
    if not ticket or not ticket:ready() then return end
    if not ticket:failed() then
        local bytes = ticket:data()
        bytes:rewind()
        tile.lo, tile.hi = bytes:readF32(), bytes:readF32()
    end
    ticket:release()
    tile.rangeTicket = nil
end

---A collider patch's heights once they have arrived, else nil: the tile's texels (RG32F, row by row with
---its border, as `readTile`): the ground's altitude in planet radii and its move to the parent's ground.
---@param key number
---@return table|nil
function PlanetTerrain:colliderTile(key)
    local c = self.colliders[key]
    if not c then return nil end
    if c.ticket and c.ticket:ready() then
        if not c.ticket:failed() then c.bytes = c.ticket:data() end
        c.ticket:release()
        c.ticket = nil
    end
    return c.bytes
end

---Draws the chosen patches in the open pass (the opaque scene pass).
---@param rb RigidBody the planet's body
---@param cloudTime number its clouds' time (the material's drawUser[0].x)
function PlanetTerrain:draw(rb, cloudTime)
    local drawn = self.drawn
    if drawn.n == 0 or not atlas then return end
    local mesh = grid()
    -- Upload first: an upload between `alloc` and the draw would flush the block early.
    mesh:resourceId(Renderer)
    local shader = Cache.Shader('terrain', 'material/planet')
    local DrawBlock = self.drawBlockType or shader:blockType('DrawBlock')
    self.drawBlockType = DrawBlock
    local eye = CameraManager:getEye()
    rb:getPos(scratchPos)
    rb:getRot(scratchRot)
    local r = rb:getScale()
    rb:getToWorldMatrixInto(eye, worldScratch)
    local m = worldScratch.m
    -- The inverse transpose of a rotation times a uniform scale: the matrix over the scale squared.
    local it = self.itScratch or ffi.new("float[16]")
    self.itScratch = it
    local s2 = r * r
    for i = 0, 15 do it[i] = 0 end
    for c = 0, 2 do
        for rr = 0, 2 do it[c * 4 + rr] = m[c * 4 + rr] / s2 end
    end
    it[15] = 1

    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, PlanetTerrain.pipelineState()))
    pass:setMaterial(self.material.handle)
    pass:setInput(0, atlas:view(), Samplers.Point)
    local px, py, pz = scratchPos.x - eye.x, scratchPos.y - eye.y, scratchPos.z - eye.z
    for k = 1, drawn.n do
        local d = drawn[k]
        local tx, ty = slotOrigin(d.tile.slot)
        local cx, cy, cz = rotate(scratchRot, d.dx * r, d.dy * r, d.dz * r)
        -- `drawUser` is a flat float array: vector k's component c at 4k + c.
        local b = pass:alloc(DrawBlock)
        ffi.copy(b.mWorld, m, 64)
        ffi.copy(b.mWorldIT, it, 64)
        b.drawScale.x = r
        b.drawUser[0] = cloudTime
        b.drawUser[4], b.drawUser[5], b.drawUser[6], b.drawUser[7] = tx, ty, N, SKIRT * d.spacing
        b.drawUser[8], b.drawUser[9] = 1, d.spacing
        b.drawUser[10], b.drawUser[11] = d.morphStart * r, d.morphEnd * r
        b.drawUser[12], b.drawUser[13], b.drawUser[14] = px + cx, py + cy, pz + cz
        b.drawUser[15], b.drawUser[19] = d.spacing, d.face - 1
        b.drawUser[22], b.drawUser[23] = d.firstX, d.firstY
        b.drawUser[16], b.drawUser[24] = split(d.dx)
        b.drawUser[17], b.drawUser[25] = split(d.dy)
        b.drawUser[18], b.drawUser[26] = split(d.dz)
        b.drawUser[20] = self.relief
        pass:drawMesh(mesh)
    end
    pass:clearInput(0)
end

local pipelineState
---The terrain's pipeline state: the opaque pass's, drawing both sides (the skirts face either way).
function PlanetTerrain.pipelineState()
    pipelineState = pipelineState or { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true,
        depthWrite = true }
    return pipelineState
end

---Gives back every tile of this terrain (the planet is gone).
function PlanetTerrain:release()
    for slot, owner in pairs(slotOwner) do
        if owner.terrain == self then slotOwner[slot] = nil end
    end
    for _, t in pairs(self.tiles) do
        if t.rangeTicket then t.rangeTicket:release() end
    end
    self.tiles = {}
    for _, c in pairs(self.colliders) do
        if c.ticket then c.ticket:release() end
    end
    self.colliders = {}
end

return PlanetTerrain
