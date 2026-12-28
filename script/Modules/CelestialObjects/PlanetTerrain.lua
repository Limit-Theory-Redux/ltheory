local ffi           = require("ffi")
local Cache         = require("Render.Cache")
local Pipelines     = require("Render.Pipelines")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PlanetHeight  = require("Modules.CelestialObjects.PlanetHeight")
local GroundNoise   = require("Modules.CelestialObjects.GroundNoise")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local PlanetChannelMap = require("Modules.CelestialObjects.PlanetChannelMap")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")
local TerrainRocks  = require("Modules.CelestialObjects.TerrainRocks")
local TerrainTrees  = require("Modules.CelestialObjects.TerrainTrees")

-- The grid's quads a side, the tile's border (texels the vertex stage reads past the edge), a tile's side.
local N = 64
local BORDER = 2
local TILE = N + 1 + 2 * BORDER
-- The atlas (two floats a texel: altitude; morph, water and the share of the sky in one): its size, tiles a row,
-- rows, and tiles in all.
local ATLAS_W, ATLAS_H = 4096, 2048
local PER_ROW, ROWS = math.floor(ATLAS_W / TILE), math.floor(ATLAS_H / TILE)
local SLOTS = PER_ROW * ROWS
-- Tiles made a frame at most.
local GEN_PER_FRAME = 16
-- The texels past a tile's border gen/terrain_sky reads for the terrain round each vertex (its `kReach`), the
-- staged tile's side with them, and the staged tiles a row (of `GEN_PER_FRAME`).
local SKY_REACH = 8
local STAGED = TILE + 2 * SKY_REACH
local STAGED_PER_ROW = 4
-- The quad a patch aims for on screen (pixels), and the least distance a patch splits at, in its own sizes.
local QUAD_PX = 7
local MIN_SPLIT = 2.5
-- The coarsest grid a patch is drawn with (every `DRAWN_COARSEST`th vertex of its own).
local DRAWN_COARSEST = 4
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
-- Grass (gen/terrain_scatter, vertex/terrain_grass) on the finest patches near the eye: a tile of tufts a
-- side for each, in an atlas of its own (slots a row, rows); tiles made a frame at most; blades a tuft;
-- where it thins and where none is left (metres from the eye); and how far each of the coarser meshes (a
-- tuft of the tile's in 2, 4) takes over from (metres).
local GRASS_TUFTS = 48
local GRASS_PER_ROW, GRASS_ROWS = 12, 12
local GRASS_SLOTS = GRASS_PER_ROW * GRASS_ROWS
local GRASS_PER_FRAME = 6
local GRASS_BLADES = 10
local GRASS_THIN_M, GRASS_FAR_M = 25, 70
local GRASS_STEP_M = { 14, 35 }
-- The skirt's depth, in the patch's vertex spacings.
local SKIRT = 3
-- The coarsest grid a patch casts its shadow with (every `SHADOW_COARSEST`th vertex of its own).
local SHADOW_COARSEST = 16

--- A terrain planet's ground as geometry: a quadtree over the six faces of its cube (CDLOD). Each frame
--- the patches round the eye are chosen by distance, finer the nearer, each drawn as the shared grid mesh
--- moved to the ground its tile of the terrain atlas holds (vertex/terrain), shaded by the planet's own
--- surface material, so near and far are one surface (include/planet_height).
---
--- - A patch's tile is made once (gen/terrain_patch), when the patch is first wanted, at most
---   `GEN_PER_FRAME` a frame, coarse ones and near ones first; tiles are kept in a cache and the least
---   recently drawn ones reused. A patch whose children are not all made yet is drawn whole meanwhile.
--- - A patch is drawn with the coarsest grid (every 4th, every 2nd or each vertex) that moves its ground by less than
---   `errorPx` on screen, from how far it does at most over the patch (gen/terrain_range): triangles smaller than the
---   pixels they fill cost far more than they show. Its shading reads the tile by the pixel (include/terrain_slope),
---   the same on every grid.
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
    self.relief = PlanetHeight.terrainScale(look)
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
    self.stats = { drawn = 0, quads = 0, made = 0, wanted = 0, used = 0, grass = 0 }
    -- What the terrain has cost the CPU since `cpu` was last reset (ms, summed): its walk (`update`), its tiles'
    -- generation (`generate`), its draw and its shadow's draws submitted; and the shadow's patch draws and their
    -- grids' quads.
    self.cpu = { update = 0, generate = 0, draw = 0, shadow = 0, shadowDraws = 0, shadowQuads = 0 }
    -- The finest patches near the eye that want their grass made (`generate`), nearest first.
    self.grassQueue = { n = 0 }
    self.rocks, self.trees = TerrainRocks(look), TerrainTrees(look)
    -- The patches' split distances, scaled down while the atlas is short of slots.
    self.lodScale = 1
end)

PlanetTerrain.TILE, PlanetTerrain.N, PlanetTerrain.BORDER = TILE, N, BORDER

-- How far off a coarser grid may show a patch's ground (pixels).
PlanetTerrain.errorPx = 1

---The geometry's relief (planet radii per unit of height) of a planet's look.
---@param look PlanetLookValues
---@return number
function PlanetTerrain.reliefOf(look)
    return PlanetHeight.terrainScale(look)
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

-- The shared grids: (N / step + 1)^2 vertices and a skirt round them (uv: the vertex's place in the tile, every
-- `step`th; the normal's x 1 on the skirt), quads split from their first corner to their last. Step 1 is the
-- patch's own grid; the coarser ones read the same tile at every `step`th texel, for a shadow's casters.
local gridMeshes = {}
local function makeGrid(step)
    local mesh = Mesh.Create()
    local n = math.floor(N / step)
    local function vertex(i, j, skirt)
        mesh:addVertex(0, 0, 0, skirt, 0, 1, i * step, j * step)
    end
    for j = 0, n do
        for i = 0, n do vertex(i, j, 0) end
    end
    local function at(i, j) return j * (n + 1) + i end
    for j = 0, n - 1 do
        for i = 0, n - 1 do
            local a, b, c, d = at(i, j), at(i + 1, j), at(i, j + 1), at(i + 1, j + 1)
            mesh:addTri(a, d, b)
            mesh:addTri(a, c, d)
        end
    end
    -- The skirt: each edge's vertices again, lowered, joined to the edge.
    local function skirt(edge)
        local first = mesh:getVertexCount()
        for k = 0, n do
            local i, j = edge(k)
            vertex(i, j, 1)
        end
        for k = 0, n - 1 do
            local i0, j0 = edge(k)
            local i1, j1 = edge(k + 1)
            local top0, top1 = at(i0, j0), at(i1, j1)
            local low0, low1 = first + k, first + k + 1
            mesh:addTri(top0, low0, low1)
            mesh:addTri(top0, low1, top1)
        end
    end
    skirt(function(k) return k, 0 end)
    skirt(function(k) return n, k end)
    skirt(function(k) return n - k, n end)
    skirt(function(k) return 0, n - k end)
    gridMeshes[step] = mesh
    return mesh
end

-- JIT note: apart from the making, whose closures would keep LuaJIT from compiling every loop that asks for a grid.
local function grid(step)
    return gridMeshes[step or 1] or makeGrid(step or 1)
end

-- The atlas, and beside it one texel a slot: the altitudes its tile spans, and how far off the coarser grids lie
-- (gen/terrain_range).
local atlas, ranges, rangesDesc
local function atlasTex()
    if not atlas then
        atlas = Tex2D.CreateDesc(Renderer, ATLAS_W, ATLAS_H, TexFormat.RG32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled, TexUsage.Data, TexUsage.CopySrc))
        ranges = Tex2D.CreateDesc(Renderer, PER_ROW, ROWS, TexFormat.RGBA32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.CopySrc))
        rangesDesc = RenderPassDesc.Create("Terrain.ranges")
        rangesDesc:color(0, ranges:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return atlas
end
-- Where a frame's tiles are made before they reach the atlas: gen/terrain_patch's with their reach round them,
-- and gen/terrain_sky's finished ones (a texture can't be read while it is drawn to, and terrain_sky reads what
-- the parents' tiles keep for it in `carry`).
local staged, stagedWater, stagedDesc, finished, finishedDesc, carry, copyDesc
local function stagedTex()
    if not staged then
        local rows = math.ceil(GEN_PER_FRAME / STAGED_PER_ROW)
        staged = Tex2D.CreateDesc(Renderer, STAGED_PER_ROW * STAGED, rows * STAGED, TexFormat.RG32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled))
        stagedDesc = RenderPassDesc.Create("Terrain.staged")
        stagedDesc:color(0, staged:view(), LoadOp.Load, 0, 0, 0, 0)
        -- And the water over their ground.
        stagedWater = Tex2D.CreateDesc(Renderer, STAGED_PER_ROW * STAGED, rows * STAGED, TexFormat.R16F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled))
        stagedDesc:color(1, stagedWater:view(), LoadOp.Load, 0, 0, 0, 0)
        finished = Tex2D.CreateDesc(Renderer, STAGED_PER_ROW * TILE, rows * TILE, TexFormat.RGBA32F, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled))
        finishedDesc = RenderPassDesc.Create("Terrain.sky")
        finishedDesc:color(0, finished:view(), LoadOp.Load, 0, 0, 0, 0)
        -- Beside the atlas, the share of the sky each tile keeps for its children (gen/terrain_sky), copied with
        -- it (gen/terrain_copy).
        carry = Tex2D.CreateDesc(Renderer, ATLAS_W, ATLAS_H, TexFormat.R8, 1,
            bit.bor(TexUsage.Attachment, TexUsage.Sampled))
        copyDesc = RenderPassDesc.Create("Terrain.copy")
        copyDesc:color(0, atlas:view(), LoadOp.Load, 0, 0, 0, 0)
        copyDesc:color(1, carry:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return staged
end

-- The atlas is shared by every planet's terrain: its slots are handed out here.
local slotOwner = {}
local nextSlot = 0

---The texel the slot's tile starts at.
local function slotOrigin(slot)
    return (slot % PER_ROW) * TILE, math.floor(slot / PER_ROW) * TILE
end

-- The grass's atlas: a tile of tufts for each finest patch near the eye, shared by every terrain. A slot's
-- owner is the tile table of the patch it grows on (`tile.grass` its slot while it holds it), and when it
-- was last drawn (`grassTick`, counted by every terrain's update).
local grassAtlas, grassDesc
local grassOwner, grassUsed, grassTick = {}, {}, 0
local grassMeshes = {}

local function grassAtlasTex()
    if not grassAtlas then
        grassAtlas = Tex2D.CreateDesc(Renderer, GRASS_PER_ROW * GRASS_TUFTS, GRASS_ROWS * GRASS_TUFTS,
            TexFormat.RGBA32F, 1, bit.bor(TexUsage.Attachment, TexUsage.Sampled, TexUsage.CopySrc))
        grassDesc = RenderPassDesc.Create("Terrain.grass")
        grassDesc:color(0, grassAtlas:view(), LoadOp.Load, 0, 0, 0, 0)
    end
    return grassAtlas
end

local function grassOrigin(slot)
    return (slot % GRASS_PER_ROW) * GRASS_TUFTS, math.floor(slot / GRASS_PER_ROW) * GRASS_TUFTS
end

-- A slot for a patch's grass: a free one, else the one drawn longest ago (not this frame or the last).
local function claimGrassSlot(tile)
    local pick, pickUsed
    for slot = 0, GRASS_SLOTS - 1 do
        local used = grassOwner[slot] and grassUsed[slot] or -1
        if used < grassTick - 1 and (not pickUsed or used < pickUsed) then pick, pickUsed = slot, used end
    end
    if not pick then return nil end
    local old = grassOwner[pick]
    if old and old.grass == pick then old.grass = nil end
    grassOwner[pick], grassUsed[pick] = tile, grassTick
    tile.grass = pick
    return pick
end

-- The grass mesh drawing every `step`th tuft of a tile each way (vertex/terrain_grass): each tuft a fan of
-- `GRASS_BLADES` blades, each a strip of two quads and a tip.
local function grassMesh(step)
    if grassMeshes[step] then return grassMeshes[step] end
    local mesh = Mesh.Create()
    local tufts = GRASS_TUFTS / step
    local v = 0
    for j = 0, tufts - 1 do
        for i = 0, tufts - 1 do
            for b = 0, GRASS_BLADES - 1 do
                for k = 0, 2 do
                    mesh:addVertex(i, j, b, k / 3, -1, 0, 0, 0)
                    mesh:addVertex(i, j, b, k / 3, 1, 0, 0, 0)
                end
                mesh:addVertex(i, j, b, 1, 0, 0, 0, 0)
                for k = 0, 1 do
                    local l0, r0, l1, r1 = v + 2 * k, v + 2 * k + 1, v + 2 * k + 2, v + 2 * k + 3
                    mesh:addTri(l0, r0, r1)
                    mesh:addTri(l0, r1, l1)
                end
                mesh:addTri(v + 4, v + 5, v + 6)
                v = v + 7
            end
        end
    end
    grassMeshes[step] = mesh
    return mesh
end

---The level whose vertices' spacing is `metres` or finer, on a planet of radius `r` (game units).
local function levelFor(r, metres)
    local units = ScaleConfig:toGameUnits(metres, "planet")
    -- A level-L patch spans 2 / 2^L of the face, about as many radii.
    return (math.max(0, math.ceil(math.log(2 * r / (N * units)) / math.log(2))))
end

---The rotation `q` (x, y, z, w) applied to `x`, `y`, `z`, in doubles.
local function rotate(q, x, y, z, inverse)
    local qx, qy, qz, qw = q.x, q.y, q.z, q.w
    if inverse then qx, qy, qz = -qx, -qy, -qz end
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + (qy * tz - qz * ty), y + qw * ty + (qz * tx - qx * tz), z + qw * tz + (qx * ty - qy * tx)
end

-- From afar (`PlanetTerrain:isAfar`) a frame's patches are the last one's until the eye has moved by this share of its
-- height over the planet, or turned by this angle (radians).
local KEPT_MOVE, KEPT_TURN = 1e-3, math.rad(3)

local scratchPos, scratchRot = Position(), Quat.Identity()
local function byNear(a, b) return a.near < b.near end
local worldScratch = Matrix.Identity()

---Chooses the patches to draw this frame and asks for the tiles they lack.
---@param rb RigidBody the planet's body
---@param resY number the view's height in pixels
---@return boolean ready whether every face has a tile (the terrain can stand for the sphere)
function PlanetTerrain:update(rb, resY)
    local started = TimeStamp.Now()
    local all = self:walk(rb, resY)
    self.cpu.update = self.cpu.update + started:getDifference(TimeStamp.Now()) * 1000
    return all
end

---`update`'s body: the patches' walk.
---@param rb RigidBody
---@param resY number
---@return boolean
function PlanetTerrain:walk(rb, resY)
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
    self.pxAngle = pxAngle
    local kept = self.keptView
    if kept and self.afar and kept.pxAngle == pxAngle and kept.errorPx == self.errorPx then
        local dx, dy, dz = ex - kept.ex, ey - kept.ey, ez - kept.ez
        if dx * dx + dy * dy + dz * dz < (KEPT_MOVE * (eyeDist - 1)) ^ 2
            and fx * kept.fx + fy * kept.fy + fz * kept.fz > math.cos(KEPT_TURN) then
            return true
        end
    end
    self.keptView = nil
    -- A patch's view cone: past the view's half diagonal (16:9) it is not seen (nor as the view may turn while its
    -- patches are kept).
    local coneCos = math.cos(math.atan(math.tan(fov * 0.5) * 2.05) + (self.afar and KEPT_TURN or 0))
    local maxLevel = levelFor(r, FINEST_M)
    self.maxLevel = maxLevel
    self.colliderLevel = levelFor(r, COLLIDER_M)
    -- The highest ground (radii above the sphere). The horizon is the sphere through the lowest ground's, which
    -- every ground stands on or above: how far round it the eye sees (radians), past which a patch shows only
    -- if its own highest ground rises over the horizon (`bounds`).
    local top = 0.5 * self.relief
    local floorR = 1 + self.lowest
    local horizon = eyeDist > floorR and math.acos(floorR / eyeDist) or math.pi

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
    local used, quads = 0, 0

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
        -- Past the horizon: the patch's centre is further round than the horizon, its own reach, and as far
        -- again as its highest ground sees over the horizon (Cozzi & Ring's horizon culling, per patch).
        local angle = math.acos(math.max(-1, math.min(1, (dx * ex + dy * ey + dz * ez) / eyeDist)))
        local hidden = horizon < math.pi
            and angle - 0.75 * size > horizon + math.acos(math.min(1, floorR / (1 + math.max(hi, self.lowest))))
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
            local cl, pad = level + 1, 0.05 * size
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
        -- The grid: the patch's nearest ground decides, as far as it has morphed; the parent's is every 2nd vertex.
        local allowed = self.errorPx * pxAngle * near
        local kept = 1 - math.max(0, math.min(1, (near - d.morphStart) / (d.morphEnd - d.morphStart)))
        d.step = not tile.off2 and 1 or tile.off4 <= allowed and 4 or tile.off2 * kept <= allowed and 2 or 1
        quads = quads + (N / d.step) ^ 2
        return true
    end

    local all = true
    for face = 1, 6 do
        if not visit(face, 0, 0, 0, self.lowest, top) then all = false end
    end
    -- Nearest first, so the depth test spares the shading of ground hidden behind nearer ground.
    for k = drawn.n + 1, #drawn do drawn[k] = nil end
    table.sort(drawn, byNear)
    self.stats.drawn, self.stats.wanted, self.stats.used, self.stats.quads = drawn.n, wanted, used, quads
    self:wantGrass(r, maxLevel)
    self.rocks:update(self)
    self.trees:update(self)
    -- Fewer, coarser patches while the tiles in use and wanted crowd the atlas, finer again once they
    -- leave room.
    local need = used + wanted
    if need > SLOTS_HIGH * SLOTS then
        self.lodScale = math.max(0.25, self.lodScale * (1 - LOD_EASE))
    elseif need < SLOTS_LOW * SLOTS then
        self.lodScale = math.min(1, self.lodScale * (1 + LOD_EASE))
    end
    if self.afar and all and wanted == 0 and self.lodScale == lodScale and self:rangesKnown() then
        self.keptView = { ex = ex, ey = ey, ez = ez, fx = fx, fy = fy, fz = fz, pxAngle = pxAngle,
            errorPx = self.errorPx }
    end
    return all
end

---Whether every patch drawn has its ground's altitudes (`pollRange`).
---@return boolean
function PlanetTerrain:rangesKnown()
    local drawn = self.drawn
    for k = 1, drawn.n do
        if drawn[k].tile.rangeTicket then return false end
    end
    return true
end

---Its material's climate map once it has one (`PlanetMaterials.climate`), else false: what its grass grows by, and
---the snow lies by on its rocks, and its trees stand by.
---@return TexCube|false
function PlanetTerrain:groundClimate()
    local mat = self.material
    local climate = mat and mat.textures.climate
    local mp = climate and mat:params()
    return (mp and mp.hasClimate or 0) > 0.5 and climate or false
end

---Marks the grass of the finest patches drawn near the eye as in use, and queues those whose grass is not
---made yet (`makeGrass`), or was made by another climate than its material's now (none before its map was
---ready: grass everywhere, deserts too), nearest first (`drawn` is sorted so).
---@param r number the planet's radius (world units)
---@param maxLevel integer the finest level
function PlanetTerrain:wantGrass(r, maxLevel)
    grassTick = grassTick + 1
    local q = self.grassQueue
    q.n = 0
    if (self.look.plants or 0) <= 0 then return end
    local radiusM = r / ScaleConfig:toGameUnits(1, "planet")
    local drawn = self.drawn
    local climate = self:groundClimate()
    for k = 1, drawn.n do
        local d = drawn[k]
        if d.level == maxLevel and d.near * radiusM < GRASS_FAR_M then
            local t = d.tile
            local owned = t.grass and grassOwner[t.grass] == t
            if owned and t.grassClimate == climate then
                grassUsed[t.grass] = grassTick
            else
                -- Its slot is free for any patch's grass, its own made anew included.
                if owned then grassOwner[t.grass] = nil end
                t.grass = nil
                q.n = q.n + 1
                q[q.n] = d
            end
        end
    end
end

---Makes the grass of up to `GRASS_PER_FRAME` of the patches `wantGrass` queued: their tufts, read from
---their tiles of the terrain atlas (after this frame's tiles are made).
function PlanetTerrain:makeGrass()
    local q = self.grassQueue
    self.stats.grass = math.min(GRASS_PER_FRAME, q.n)
    if q.n == 0 or not atlas then return end
    local tex = grassAtlasTex()
    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_scatter')
    self.grassParamsType = self.grassParamsType or shader:blockType('Params')
    local look = self.look
    local r = self.r
    local radiusM = r / ScaleConfig:toGameUnits(1, "planet")
    local noise = GroundNoise.volume()  -- its first use bakes it, in passes of its own
    local pass = Renderer:beginPass(grassDesc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, noise:view(), Samplers.LinearMipRepeat)
    pass:setInput(1, atlas:view(), Samplers.Point)
    -- Its climate, as its material has it (`PlanetMaterials.climate`), else none yet.
    local climate = self:groundClimate()
    local mp = self.material and self.material:params()
    pass:setInput(2, (climate or PlanetMaterials.emptyClimate()):view(), Samplers.LinearClamp)
    for k = 1, self.stats.grass do
        local d = q[k]
        local slot = claimGrassSlot(d.tile)
        if not slot then break end
        local gx, gy = grassOrigin(slot)
        pass:setViewport(gx, gy, GRASS_TUFTS, GRASS_TUFTS)
        local p = pass:alloc(self.grassParamsType)
        p.face.x, p.face.y, p.face.z, p.face.w = d.face - 1, gx, gy, GRASS_TUFTS
        p.patchRect.x, p.patchRect.y, p.patchRect.z, p.patchRect.w = d.firstX, d.firstY, d.spacing, N
        p.tile.x, p.tile.y = slotOrigin(d.tile.slot)
        p.relief.x, p.relief.y, p.relief.z = self.relief, radiusM, self:floorAltitude()
        p.centreHi.x, p.centreLo.x = split(d.dx)
        p.centreHi.y, p.centreLo.y = split(d.dy)
        p.centreHi.z, p.centreLo.z = split(d.dz)
        p.seed, p.plants, p.ice = look.seed or 0, look.plants or 0, look.ice or 0
        p.hasClimate = climate and 1 or 0
        d.tile.grassClimate = climate
        p.climateRelief, p.season = mp and mp.climateRelief or 0, mp and mp.season or 0
        p.dunes, p.earthRadii = look.dunes or 0, look.earthRadii or 1
        pass:drawFullscreen()
    end
    pass:clearInput(0)
    pass:clearInput(1)
    pass:clearInput(2)
    pass:finish()
    q.n = 0
end

---The share of a patch's ground the grass's tile has under trees (gen/terrain_scatter), read now (tests); nil without.
---@return number|nil
function PlanetTerrain:readWood(tile)
    if not tile.grass or grassOwner[tile.grass] ~= tile then return nil end
    local x, y = grassOrigin(tile.grass)
    local bytes = Renderer:readSync(grassAtlas:view(), x, y, GRASS_TUFTS, GRASS_TUFTS, TexFormat.RGBA32F)
    bytes:rewind()
    local sum, tufts = 0, GRASS_TUFTS * GRASS_TUFTS
    for _ = 1, tufts do
        for _ = 1, 3 do bytes:readF32() end
        sum = sum + math.floor(math.abs(bytes:readF32()) / 3200) / 15
    end
    return sum / tufts
end

---Places the rocks and trees the patches drawn near the eye still lack (`TerrainRocks`, `TerrainTrees`), after this
---frame's tiles are made.
function PlanetTerrain:makeRocks()
    if not atlas then return end
    self.rocks:make(self, atlas)
    self.trees:make(self, atlas)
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

---gen/terrain_patch's inputs for tile `q`, drawn with its reach round it from texel `sx`, `sy`.
---@param q { face: integer, level: integer, ix: integer, iy: integer, cx: number, cy: number, cz: number }
local function patchParams(p, look, relief, carve, q, sx, sy)
    p.face.x, p.face.y, p.face.z = q.face - 1, sx, sy
    local size = 2 / 2 ^ q.level
    p.patchRect.x, p.patchRect.y = -1 + q.ix * size, -1 + q.iy * size
    p.patchRect.z, p.patchRect.w = size / N, N
    -- A vertex's footprint is its spacing over the sphere (a face unit is up to a radian).
    local spacing = size / N
    p.relief.x, p.relief.y, p.relief.z, p.relief.w = relief, BORDER + SKY_REACH, spacing, 2 * spacing
    p.centreHi.x, p.centreLo.x = split(q.cx)
    p.centreHi.y, p.centreLo.y = split(q.cy)
    p.centreHi.z, p.centreLo.z = split(q.cz)
    p.seed, p.ocean, p.craters = look.seed or 0, look.ocean or 0, look.craters or 0
    p.maria, p.volcanoes, p.dunes = look.maria or 0, look.volcanoes or 0, look.dunes or 0
    p.lowlands, p.earthRadii = look.lowlands or 0, look.earthRadii or 1
    p.lava, p.carve = look.lava or 0, carve
end

-- The targets ground patches are drawn into off screen, a staged tile and the water beside it each, between uses.
local groundTargets, groundParams = {}, nil

local function groundTarget()
    local target = table.remove(groundTargets)
    if target then return target end
    local usage = bit.bor(TexUsage.Attachment, TexUsage.CopySrc)
    local ground = Tex2D.CreateDesc(Renderer, STAGED, STAGED, TexFormat.RG32F, 1, usage)
    local water = Tex2D.CreateDesc(Renderer, STAGED, STAGED, TexFormat.R16F, 1, usage)
    local desc = RenderPassDesc.Create("Terrain.ground")
    desc:color(0, ground:view(), LoadOp.Load, 0, 0, 0, 0)
    desc:color(1, water:view(), LoadOp.Load, 0, 0, 0, 0)
    return { ground = ground, water = water, desc = desc }
end

---Starts reading a tile of the ground off screen, as the atlas's tiles are made (for tiles nothing draws):
---poll it with `pollGround`.
---@param look PlanetLookValues a terrain planet's look
---@param relief number planet radii per unit of height (`PlanetHeight.terrainScale`)
---@return table request
function PlanetTerrain.requestGround(look, relief, face, level, ix, iy)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_patch')
    groundParams = groundParams or shader:blockType('Params')
    local drainage, carve = PlanetChannelMap.of(look)
    local target = groundTarget()
    local size = 2 / 2 ^ level
    local cx, cy, cz = faceDir(FACES[face], -1 + (ix + 0.5) * size, -1 + (iy + 0.5) * size)
    local q = { face = face, level = level, ix = ix, iy = iy, cx = cx, cy = cy, cz = cz }
    local pass = Renderer:beginPass(target.desc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, drainage:view(), Samplers.Point)
    pass:setViewport(0, 0, STAGED, STAGED)
    patchParams(pass:alloc(groundParams), look, relief, carve, q, 0, 0)
    pass:drawFullscreen()
    pass:clearInput(0)
    pass:finish()
    local ticket = Renderer:readAsync(target.ground:view(), SKY_REACH, SKY_REACH, TILE, TILE, TexFormat.RG32F)
    return { target = target, ticket = ticket }
end

---A ground request's texels once they have arrived (as `colliderTile`'s), else nil; false if the read failed.
---@param request table from `requestGround`
---@return Bytes|nil|false
function PlanetTerrain.pollGround(request)
    if not request.ticket:ready() then return nil end
    local bytes = not request.ticket:failed() and request.ticket:data()
    request.ticket:release()
    groundTargets[#groundTargets + 1] = request.target
    return bytes or false
end

-- A texel's second value as include/terrain_grid's `terrainPack` holds it: its bits, and its morph's float.
local packed = ffi.new("union { float f; uint32_t u; }")

---The morph (planet radii) and the water over a vertex (metres; below 0 how far the ground stands over it) in the
---second value of its texel.
---@param value number
---@return number morph, number waterM
local function unpackTexel(value)
    packed.f = value
    local bits = packed.u
    local size = 0.05 * (2 ^ (bit.band(bit.rshift(bits, 5), 1023) * 0.0182) - 1)
    local wet = bit.band(bits, 0x8000) ~= 0
    packed.u = bit.band(bits, 0xffff0000)
    return packed.f, wet and size or -size
end

---A made tile's texels, read now (tests, tools), row by row with its border: the ground's altitude (planet radii above
---the sphere), how far it moves for the parent's footprint, the lake or river over it (metres deep; below 0 how far the
---ground stands over one) and the unit direction of its vertex; nil if it is not made.
---@param key number
---@return { size: integer, border: integer, altitude: number[], morph: number[], water: number[],
---dirs: number[][] }|nil
function PlanetTerrain:readTile(key)
    local tile = self.tiles[key]
    if not tile or not atlas then return nil end
    local face, level, ix, iy = tile.face, tile.level, tile.ix, tile.iy
    local tx, ty = slotOrigin(tile.slot)
    local bytes = Renderer:readSync(atlas:view(), tx, ty, TILE, TILE, TexFormat.RG32F)
    if bytes:isEmpty() then return nil end
    bytes:rewind()
    local out = { size = TILE, border = BORDER, altitude = {}, morph = {}, water = {}, dirs = {} }
    local size = 2 / 2 ^ level
    for j = 0, TILE - 1 do
        for i = 0, TILE - 1 do
            local k = j * TILE + i + 1
            out.altitude[k] = bytes:readF32()
            out.morph[k], out.water[k] = unpackTexel(bytes:readF32())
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

PlanetTerrain.keyOf, PlanetTerrain.split, PlanetTerrain.slotOrigin = keyOf, split, slotOrigin

---The unit direction at `x`, `y` (-1..1) over face `face` (1..6).
function PlanetTerrain.faceDir(face, x, y)
    return faceDir(FACES[face], x, y)
end


local function coarseFirst(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return a.dist < b.dist
end

---Makes up to `GEN_PER_FRAME` of the wanted tiles (coarse ones first, then near ones), outside any pass.
function PlanetTerrain:generate()
    local queue = self.queue
    self.stats.made = 0
    if #queue == 0 then return end
    table.sort(queue, coarseFirst)
    local tex = atlasTex()
    local shader = Cache.Shader('fullscreen_ndc', 'gen/terrain_patch')
    self.paramsType = self.paramsType or shader:blockType('Params')
    local look = self.look
    local drainage, carve = PlanetChannelMap.of(look)
    -- Each tile made with its reach round it into the staged texture, then (gen/terrain_sky) given the sky's share
    -- its vertices see, then copied into its slot of the atlas.
    local stage = stagedTex()
    local pass = Renderer:beginPass(stagedDesc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, drainage:view(), Samplers.Point)
    local made = 0
    local reads = {}
    for k = 1, math.min(GEN_PER_FRAME, #queue) do
        local q = queue[k]
        local slot = self:claimSlot(q.key)
        if not slot then break end
        local sx, sy = (k - 1) % STAGED_PER_ROW * STAGED, math.floor((k - 1) / STAGED_PER_ROW) * STAGED
        pass:setViewport(sx, sy, STAGED, STAGED)
        patchParams(pass:alloc(self.paramsType), look, self.relief, carve, q, sx, sy)
        pass:drawFullscreen()
        self.tiles[q.key] = { slot = slot, used = self.frame, face = q.face, level = q.level, ix = q.ix, iy = q.iy }
        if q.level == self.colliderLevel and not self.colliders[q.key] then reads[#reads + 1] = q.key end
        made = made + 1
    end
    pass:clearInput(0)
    pass:finish()
    if made > 0 then self:finishTiles(made, stage) end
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
            p.tile.x, p.tile.y, p.tile.z, p.tile.w = tx, ty, N, self:floorAltitude()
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

---Gives the frame's `made` staged tiles the sky's share their vertices see (gen/terrain_sky) and copies them into
---their slots of the atlas (gen/terrain_copy): a level at a time, coarse first, so a tile made this frame is in
---the atlas before its children read it.
function PlanetTerrain:finishTiles(made, stage)
    local queue = self.queue
    local skyShader = Cache.Shader('fullscreen_ndc', 'gen/terrain_sky')
    local copyShader = Cache.Shader('fullscreen_ndc', 'gen/terrain_copy')
    self.skyType = self.skyType or skyShader:blockType('Params')
    self.copyType = self.copyType or copyShader:blockType('Params')
    local floorAlt = self:floorAltitude()
    local k = 1
    while k <= made do
        local level = queue[k].level
        local last = k
        while last < made and queue[last + 1].level == level do last = last + 1 end
        local spass = Renderer:beginPass(finishedDesc)
        spass:setPipeline(Pipelines.get(skyShader, { vertex = VertexLayout.Fullscreen }))
        spass:setInput(0, stage:view(), Samplers.Point)
        spass:setInput(1, stagedWater:view(), Samplers.Point)
        spass:setInput(2, carry:view(), Samplers.Point)
        for i = k, last do
            local q = queue[i]
            local fx, fy = (i - 1) % STAGED_PER_ROW * TILE, math.floor((i - 1) / STAGED_PER_ROW) * TILE
            spass:setViewport(fx, fy, TILE, TILE)
            local p = spass:alloc(self.skyType)
            p.tile.x = (i - 1) % STAGED_PER_ROW * STAGED
            p.tile.y = math.floor((i - 1) / STAGED_PER_ROW) * STAGED
            p.tile.z, p.tile.w = N, floorAlt
            local size = 2 / 2 ^ q.level
            p.target.x, p.target.y, p.target.z = fx, fy, size / N
            p.grid.x, p.grid.y = -1 + q.ix * size, -1 + q.iy * size
            local up = q.level > 0
                and self.tiles[keyOf(q.face, q.level - 1, math.floor(q.ix / 2), math.floor(q.iy / 2))]
            p.target.w = up and 1 or 0
            if up then
                p.parent.x, p.parent.y = slotOrigin(up.slot)
                p.parent.z, p.parent.w = q.ix % 2, q.iy % 2
            end
            spass:drawFullscreen()
        end
        spass:clearInput(0)
        spass:clearInput(1)
        spass:clearInput(2)
        spass:finish()
        local cpass = Renderer:beginPass(copyDesc)
        cpass:setPipeline(Pipelines.get(copyShader, { vertex = VertexLayout.Fullscreen }))
        cpass:setInput(0, finished:view(), Samplers.Point)
        for i = k, last do
            local tx, ty = slotOrigin(self.tiles[queue[i].key].slot)
            cpass:setViewport(tx, ty, TILE, TILE)
            local p = cpass:alloc(self.copyType)
            p.tile.x, p.tile.y = (i - 1) % STAGED_PER_ROW * TILE, math.floor((i - 1) / STAGED_PER_ROW) * TILE
            p.tile.z, p.tile.w = tx, ty
            cpass:drawFullscreen()
        end
        cpass:clearInput(0)
        cpass:finish()
        k = last + 1
    end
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
        owner.terrain.keptView = nil
        -- Its collider goes with it; it is read again when its patch's tile is made again.
        local c = owner.terrain.colliders[owner.key]
        if c and c.ticket then c.ticket:release() end
        owner.terrain.colliders[owner.key] = nil
    end
    slotOwner[oldest] = { terrain = self, key = key }
    return oldest
end

---Takes a tile's altitudes (`lo`, `hi`, planet radii above the sphere) once they have arrived, and how far its ground
---lies at most from its grids of every 2nd and every 4th vertex (`off2`, `off4`, planet radii).
---@param tile table
function PlanetTerrain:pollRange(tile)
    local ticket = tile.rangeTicket
    if not ticket or not ticket:ready() then return end
    if not ticket:failed() then
        local bytes = ticket:data()
        bytes:rewind()
        tile.lo, tile.hi = bytes:readF32(), bytes:readF32()
        tile.off2, tile.off4 = bytes:readF32(), bytes:readF32()
    end
    ticket:release()
    tile.rangeTicket = nil
end

---A collider patch's heights once they have arrived, else nil: the tile's texels (RG32F, row by row with
---its border, as `readTile`): the ground's altitude in planet radii (the sea floor's under the sea: the ground
---stops at `floorAltitude`) and its move to the parent's ground.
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
-- Patch `d`'s centre relative to the eye (world units), in the frame `f` (`PlanetTerrain:draw`'s).
local function patchCentre(d, f)
    local cx, cy, cz = rotate(f.rot, d.dx * f.r, d.dy * f.r, d.dz * f.r)
    return f.px + cx, f.py + cy, f.pz + cz
end

-- The draw block of patch `d`: vertex/terrain's per-draw values, in the frame `f` (`PlanetTerrain:draw`'s).
local function fillPatch(b, d, f)
    local r = f.r
    local tx, ty = slotOrigin(d.tile.slot)
    local cx, cy, cz = patchCentre(d, f)
    -- `drawUser` is a flat float array: vector k's component c at 4k + c.
    ffi.copy(b.mWorld, f.m, 64)
    b.drawScale.x = r
    b.drawUser[0] = f.cloudTime
    b.drawUser[4], b.drawUser[5], b.drawUser[6], b.drawUser[7] = tx, ty, N, SKIRT * d.spacing
    b.drawUser[8], b.drawUser[9] = 1, d.spacing
    b.drawUser[10], b.drawUser[11] = d.morphStart * r, d.morphEnd * r
    b.drawUser[12], b.drawUser[13], b.drawUser[14] = cx, cy, cz
    b.drawUser[15], b.drawUser[19] = d.spacing, d.face - 1
    b.drawUser[22], b.drawUser[23] = d.firstX, d.firstY
    b.drawUser[16], b.drawUser[24] = split(d.dx)
    b.drawUser[17], b.drawUser[25] = split(d.dy)
    b.drawUser[18], b.drawUser[26] = split(d.dz)
    b.drawUser[20], b.drawUser[21] = f.relief, f.radiusM
    b.drawUser[27] = f.floorAlt
end
PlanetTerrain.fillPatch = fillPatch

---The atlas every terrain's tiles lie in, nil before any is made (tests).
---@return Tex2D|nil
function PlanetTerrain.atlas()
    return atlas
end

-- The patches one frame's terrains may draw together.
local MAX_SEEN = 2047
-- What the terrain's draws read of this frame, a texture of 8 texels a row: its first row the star's shadow's frame
-- (include/planet_sun_shadow), then a row a patch seen (its drawUser[0..6], material/planet_terrain).
local noShadow, frameTex
-- The rows `frameTex` has: it goes up to the card whole each frame, so it is only as long as the patches seen need.
local frameTexRows = 256
local frameRows = ffi.new("float[?]", 32 * (MAX_SEEN + 1))
---The star's shadow map the terrain reads (the last frame's: RenderCoreSystem:starShadows); its frame for this
---frame's eye goes into `frameRows`.
local function shadowInputs()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    if not noShadow then
        noShadow = Tex2D.Create(1, 1, TexFormat.R32F)
        noShadow:clear(1e30, 0, 0, 0)
        frameTex = Tex2D.Create(8, frameTexRows, TexFormat.RGBA32F)
    end
    local frame = RenderCoreSystem.shadowFrameData
    local map = RenderCoreSystem.shadowMap
    local eye = CameraManager:getEye()
    local t = frameRows
    if not (frame and map and frame.eyeX and eye) then
        ffi.fill(t, 128)
        return noShadow
    end
    t[0], t[1], t[2], t[3] = frame.rx, frame.ry, frame.rz, frame.count
    t[4], t[5], t[6], t[7] = frame.ux, frame.uy, frame.uz, frame.size
    t[8], t[9], t[10], t[11] = frame.fx, frame.fy, frame.fz, 0
    t[12], t[13], t[14], t[15] = eye.x - frame.eyeX, eye.y - frame.eyeY, eye.z - frame.eyeZ, 0
    for k = 1, frame.count do
        local cas, at = frame.cascades[k], 12 + 4 * k
        t[at], t[at + 1], t[at + 2], t[at + 3] = cas.x, cas.y, cas.half, cas.texel
    end
    return map
end

---Readies what the terrain's draw reads this frame: the star's shadow (outside any pass).
--- The altitude the ground stops at (planet radii above the sphere): the sea's level, or far below any ground
--- on a world without a sea. The atlas keeps the sea floor beneath it.
---@return number
function PlanetTerrain:floorAltitude()
    return (self.floorH - 0.5) * self.relief
end

function PlanetTerrain:prepareDraw()
    self.shadowMap = shadowInputs()
    GroundNoise.volume()
    GroundNoise.cells()
    TerrainRocks.atlas()
end

-- The frame a terrain's patches are drawn in, kept for the shadow's draw later in the frame (`drawShadow`).
local function frameOf(self, rb, cloudTime)
    local eye = CameraManager:getEye()
    rb:getPos(scratchPos)
    rb:getRot(scratchRot)
    local r = rb:getScale()
    rb:getToWorldMatrixInto(eye, worldScratch)
    local m = worldScratch.m
    local f = self.drawFrame or { rot = Quat.Identity(), m = ffi.new("float[16]"), it = ffi.new("float[16]") }
    self.drawFrame = f
    -- The inverse transpose of a rotation times a uniform scale: the matrix over the scale squared.
    local it, s2 = f.it, r * r
    for c = 0, 2 do
        for rr = 0, 2 do it[c * 4 + rr] = m[c * 4 + rr] / s2 end
    end
    it[15] = 1
    -- Its own copies: another terrain's draw reuses the scratch values before the shadow's.
    f.rot.x, f.rot.y, f.rot.z, f.rot.w = scratchRot.x, scratchRot.y, scratchRot.z, scratchRot.w
    ffi.copy(f.m, m, 64)
    f.r, f.cloudTime, f.relief = r, cloudTime, self.relief
    f.floorAlt = self:floorAltitude()
    f.radiusM = r / ScaleConfig:toGameUnits(1, "planet")
    f.px, f.py, f.pz = scratchPos.x - eye.x, scratchPos.y - eye.y, scratchPos.z - eye.z
    return f
end

-- The terrains' own passes before the scene's, and what they draw into, for the scene's size (`seenTarget`).
local seen
-- The pixel of every two by two shaded in a frame, by turns, diagonals apart.
local TURNS = { { 0, 0 }, { 1, 1 }, { 1, 0 }, { 0, 1 } }
-- A view turned by more than this (its cosine) since the last frame, or moved by more than this share of the way to
-- the planet's ground, is another view: its whole ground is shaded at once.
local CUT_TURN, CUT_MOVE = math.cos(math.rad(20)), 0.5
-- The ground's shaders (include/planet_terrain_shade): one with all it shows from near by, one for an eye over `AFAR_M`
-- metres (include/planet_surface's `kFarShade`) whose pixels are all wider than `AFAR_PIXEL_M` there (`kGroundNear`).
local NEAR_SHADER, AFAR_SHADER = 'material/planet_terrain', 'material/planet_terrain_afar'
local AFAR_M, AFAR_PIXEL_M = 4e5, 300
-- Where every pixel is wider than this (metres), a frame shades an eighth of them; nearer, a turning view would show
-- it.
local SPARSE_PIXEL_M = 2000

---@param core RenderCoreSystem
---@return table
local function seenTarget(core)
    local w, h, zBuffer = core.ssResX, core.ssResY, core.buffers[Enums.BufferName.zBuffer]
    if seen and seen.w == w and seen.h == h and seen.zBuffer == zBuffer then return seen end
    local tex = Tex2D.Create(w, h, TexFormat.RG32F)
    local desc = RenderPassDesc.Create("Terrain.seen")
    desc:color(0, tex:view(), LoadOp.Clear, 0, 0, 0, 0)
    -- (The scene's own depth, which it clears before it draws.)
    desc:depth(zBuffer:view(), LoadOp.Clear, Pipelines.SceneDepthClear)

    local hw, hh = math.ceil(w / 2), math.ceil(h / 2)
    local color, normal = Tex2D.Create(hw, hh, TexFormat.RGBA16F), Tex2D.Create(hw, hh, TexFormat.RGBA16F)
    local shade = RenderPassDesc.Create("Terrain.shade")
    shade:color(0, color:view(), LoadOp.Clear, 0, 0, 0, 0)
    shade:color(1, normal:view(), LoadOp.Clear, 0, 0, 0, 0)
    local shadeGroups = {}
    for _, name in ipairs({ NEAR_SHADER, AFAR_SHADER }) do
        local group = BindGroupDesc.Create(Cache.Shader('fullscreen_ray', name), 2)
        group:texture("terrainSeen", tex:view(), Samplers.Point)
        shadeGroups[name] = Renderer:createBindGroup(group)
    end

    -- The ground's whole picture (material/planet_terrain_kept), this frame's and the last's by turns.
    local kept = {}
    for i = 1, 2 do
        local k = { color = Tex2D.Create(w, h, TexFormat.RGBA16F), more = Tex2D.Create(w, h, TexFormat.RGBA8) }
        k.desc = RenderPassDesc.Create("Terrain.kept")
        k.desc:color(0, k.color:view(), LoadOp.Clear, 0, 0, 0, 0)
        -- Empty, the ground is neither white nor black (include/ground_white: 0 is 128 of 255).
        k.desc:color(1, k.more:view(), LoadOp.Clear, 0, 0, 128 / 255, 0)
        kept[i] = k
    end
    seen = {
        w = w, h = h, zBuffer = zBuffer, tex = tex, desc = desc,
        color = color, normal = normal, shadeDesc = shade, shadeGroups = shadeGroups,
        kept = kept, cur = 1,
        frame = 0,  -- frames drawn: which pixels are shaded, and whether a terrain was in the last
        rows = nil, -- the last frame's view-projection, by rows
        look = nil, -- the way it looked
    }
    return seen
end

---Has the pipelines the ground is shaded with made ahead, in passes of their own (they draw into targets the scene's
---passes don't).
---@param core RenderCoreSystem
function PlanetTerrain.warmGround(core)
    local t = seenTarget(core)
    local made = { { t.shadeDesc, NEAR_SHADER }, { t.shadeDesc, AFAR_SHADER },
        { t.kept[1].desc, 'material/planet_terrain_kept' } }
    for _, one in ipairs(made) do
        local pass = Renderer:beginPass(one[1])
        pass:warmPipeline(Pipelines.get(Cache.Shader('fullscreen_ray', one[2]), PlanetTerrain.shadeState()))
        pass:finish()
    end
end

---Whether the planet's turn `rot` is another than the last frame's, `was`: its ground's places moved with it.
---@param rot Quat
---@param was table a terrain's `keptFrom`
---@return boolean
local function turned(rot, was)
    return math.max(math.abs(rot.x - was.rx), math.abs(rot.y - was.ry), math.abs(rot.z - was.rz),
        math.abs(rot.w - was.rw)) > 1e-7
end

---Whether this frame's view of the terrains `shown` is another than the last's (a cut, the first, another size).
---@param t table `seenTarget`'s
---@param shown table[] as `PlanetTerrain.see` takes them
---@param look Vec3f the way the eye looks
---@return boolean
local function isCut(t, shown, look)
    local last = t.look
    if not last or last.x * look.x + last.y * look.y + last.z * look.z < CUT_TURN then return true end
    for _, one in ipairs(shown) do
        local self = one.terrain
        local f, was = self.drawFrame, self.keptFrom
        if self.drawn.n > 0 and was and was.frame == t.frame - 1 then
            local dx, dy, dz = was.x - f.px, was.y - f.py, was.z - f.pz
            local far = math.max(math.sqrt(f.px * f.px + f.py * f.py + f.pz * f.pz) - f.r, 1e-3 * f.r)
            if dx * dx + dy * dy + dz * dz > (CUT_MOVE * far) ^ 2 then return true end
        end
    end
    return false
end

---Shades a quarter of the pixels the ground is seen in, those of the turn `turn`, and makes its picture of them and
---of the last one (material/planet_terrain, material/planet_terrain_kept).
---@param t table `seenTarget`'s
---@param shown table[] as `PlanetTerrain.see` takes them
---@param turn integer 1..4
---@param again boolean the last picture is this very frame's
---@param cut boolean the view is another than the last's: of the ground far off, too, all of them
local function shadeGround(t, shown, turn, again, cut)
    local sub = TURNS[turn]
    -- (Far off the ground hardly changes from frame to frame: every other square of them, by turns.)
    local function squaresOf(terrain)
        return terrain.sparse and not cut and 1 + math.floor(t.frame / 4) % 2 or 0
    end
    local pass = Renderer:beginPass(t.shadeDesc)
    for _, one in ipairs(shown) do
        local self = one.terrain
        if self.drawn.n > 0 then self:shade(pass, sub, squaresOf(self)) end
    end
    for slot = 0, 6 do pass:clearInput(slot) end
    pass:finish()

    local last = t.kept[t.cur]
    t.cur = 3 - t.cur
    local shader = Cache.Shader('fullscreen_ray', 'material/planet_terrain_kept')
    local Params = PlanetTerrain.keptParams or shader:blockType('Params')
    PlanetTerrain.keptParams = Params
    pass = Renderer:beginPass(t.kept[t.cur].desc)
    pass:setPipeline(Pipelines.get(shader, PlanetTerrain.shadeState()))
    pass:setInputs(t.tex:view(), Samplers.Point, t.color:view(), Samplers.Point, t.normal:view(), Samplers.Point,
        last.color:view(), Samplers.Point, last.more:view(), Samplers.Point)
    local rows = again and t.rowsNow or t.rows
    for _, one in ipairs(shown) do
        local self = one.terrain
        local f, was = self.drawFrame, self.keptFrom
        if self.drawn.n > 0 then
            local p = pass:alloc(Params)
            for r = 0, 3 do
                local row, b = (rows or t.rowsNow)[r + 1], 4 * r
                p.prevViewProj[b], p.prevViewProj[b + 1], p.prevViewProj[b + 2], p.prevViewProj[b + 3] =
                    row.x, row.y, row.z, row.w
            end
            if again then
                p.eyeMove.x, p.eyeMove.y, p.eyeMove.z, p.eyeMove.w = 0, 0, 0, 1
            elseif rows and was and was.frame == t.frame - 1 and not turned(f.rot, was) then
                p.eyeMove.x, p.eyeMove.y, p.eyeMove.z, p.eyeMove.w = was.x - f.px, was.y - f.py, was.z - f.pz, 1
            else
                p.eyeMove.x, p.eyeMove.y, p.eyeMove.z, p.eyeMove.w = 0, 0, 0, 0
            end
            p.turn.x, p.turn.y, p.turn.z, p.turn.w = sub[1], sub[2], self.firstRow, self.pastRow
            p.squares.x = squaresOf(self)
            pass:drawFullscreen()
        end
    end
    pass:finish()
end

---Whether the eye stands so far over this terrain that its ground shows none of what `AFAR_SHADER` leaves out, and so
---far that an eighth of its pixels a frame are enough.
---@param f table its frame (`frameOf`)
---@param height number the height in pixels the ground is seen at
---@return boolean afar
---@return boolean sparse
function PlanetTerrain:isAfar(f, height)
    local up = math.sqrt(f.px * f.px + f.py * f.py + f.pz * f.pz) / f.r - 1
    if up * f.radiusM < AFAR_M then return false, false end
    local pixel = 2 * math.tan(math.rad(CameraManager:getFov()) * 0.5) / height
    local across = (up - 0.5 * self.relief) * f.radiusM * pixel
    return across > AFAR_PIXEL_M, across > SPARSE_PIXEL_M
end

---Draws the ground of these terrains, before the scene's passes: which patch each pixel shows, and how far off
---(material/planet_terrain_seen), then its light, each pixel shaded once every four frames (`shadeGround`), or all of
---them where the view is another than the last frame's. `draw` puts its picture into the scene.
---@param core RenderCoreSystem
---@param shown table[] { terrain, rb, cloudTime } each
function PlanetTerrain.see(core, shown)
    if not atlas then return end
    -- Upload first: an upload between `alloc` and the draw would flush the block early.
    local s = 1
    while s <= DRAWN_COARSEST do
        grid(s):resourceId(Renderer)
        s = 2 * s
    end
    local shader = Cache.Shader('terrain', 'material/planet_terrain_seen')
    local DrawBlock = PlanetTerrain.seenBlockType or shader:blockType('DrawBlock')
    PlanetTerrain.seenBlockType = DrawBlock
    local pass = Renderer:beginPass(seenTarget(core).desc)
    pass:setPipeline(Pipelines.get(shader, PlanetTerrain.pipelineState()))
    pass:setInput(0, atlas:view(), Samplers.Point)
    local row = 1
    for _, one in ipairs(shown) do
        local self = one.terrain
        local started = TimeStamp.Now()
        local f, drawn = frameOf(self, one.rb, one.cloudTime), self.drawn
        self.firstRow = row
        self.afar, self.sparse = self:isAfar(f, core.ssResY)
        for k = 1, math.min(drawn.n, MAX_SEEN + 1 - row) do
            local d = drawn[k]
            local b = pass:alloc(DrawBlock)
            fillPatch(b, d, f)
            -- (From afar the shader looks for neither rocks nor trees.)
            local slots, places, coarser, trees = 0, 0, 0, 0
            if not self.afar then
                slots, places, coarser = self.rocks:under(self, d, f.radiusM)
                trees = self.trees:under(self, d, f.radiusM)
            end
            local rowAt = frameRows + 32 * row
            ffi.copy(rowAt, b.drawUser, 112)
            rowAt[1], rowAt[3] = slots, coarser
            rowAt[2] = places + 256 * trees
            b.drawUser[1] = row
            ffi.copy(b.mWorldIT, f.it, 64)
            pass:drawMesh(grid(d.step))
            row = row + 1
        end
        self.pastRow = row
        self.cpu.draw = self.cpu.draw + started:getDifference(TimeStamp.Now()) * 1000
    end
    pass:finish()
    if row > frameTexRows then
        while row > frameTexRows do frameTexRows = 2 * frameTexRows end
        frameTex = Tex2D.Create(8, frameTexRows, TexFormat.RGBA32F)
    end
    frameTex:setDataBytes(Bytes.FromData(ffi.cast("const uint8_t*", frameRows), 128 * frameTexRows), PixelFormat.RGBA,
        DataFormat.Float)
    if row == 1 then return end

    local t = seen
    t.frame = t.frame + 1
    local viewProj = CameraManager:getProjectionMatrix():product(CameraManager:getViewMatrix())
    t.rowsNow = t.rowsNow or { Vec4f(), Vec4f(), Vec4f(), Vec4f() }
    for r = 0, 3 do viewProj:getRow(r, t.rowsNow[r + 1]) end
    local look = CameraManager:getViewRot():getForward()
    if isCut(t, shown, look) then
        t.rows = nil
        for turn = 1, 4 do shadeGround(t, shown, turn, turn > 1, true) end
    else
        shadeGround(t, shown, t.frame % 4 + 1, false, false)
    end
    t.rows, t.rowsNow = t.rowsNow, t.rows
    t.look = t.look or Vec3f()
    t.look.x, t.look.y, t.look.z = look.x, look.y, look.z
    for _, one in ipairs(shown) do
        local self = one.terrain
        if self.drawn.n > 0 then
            local f, was = self.drawFrame, self.keptFrom or {}
            was.x, was.y, was.z, was.frame = f.px, f.py, f.pz, t.frame
            was.rx, was.ry, was.rz, was.rw = f.rot.x, f.rot.y, f.rot.z, f.rot.w
            self.keptFrom = was
        end
    end
end

---Shades the pixels `sub` of every two by two of the ground seen of this terrain, into the open pass.
---@param pass RenderPass
---@param sub integer[] x and y, 0 or 1
---@param squares integer which squares of two by two of those pixels, as on a chessboard: 1 or 2; 0 all
function PlanetTerrain:shade(pass, sub, squares)
    local f = self.drawFrame
    local name = self.afar and AFAR_SHADER or NEAR_SHADER
    local shader = Cache.Shader('fullscreen_ray', name)
    pass:setPipeline(Pipelines.get(shader, PlanetTerrain.shadeState()))
    local DrawBlock = PlanetTerrain.shadeBlockType or shader:blockType('DrawBlock')
    PlanetTerrain.shadeBlockType = DrawBlock
    pass:setMaterial(self.material.handle)
    pass:setBindGroup(2, seen.shadeGroups[name])
    self:bindShadow(pass, 0)
    pass:setInput(2, GroundNoise.volume():view(), Samplers.LinearMipRepeat)
    pass:setInput(3, GroundNoise.cells():view(), Samplers.LinearMipRepeat)
    pass:setInput(4, (PlanetChannelMap.of(self.look)):view(), Samplers.Point)
    pass:setInput(5, TerrainRocks.atlas():view(), Samplers.Point)
    pass:setInput(6, atlas:view(), Samplers.Point)
    local b = pass:alloc(DrawBlock)
    ffi.copy(b.mWorld, f.m, 64)
    ffi.copy(b.mWorldIT, f.it, 64)
    b.drawScale.x, b.drawScale.z, b.drawScale.w = f.r, self.firstRow, self.pastRow
    b.drawUser[0], b.drawUser[1], b.drawUser[2] = sub[1], sub[2], squares
    pass:drawFullscreen()
end

---Draws the ground's picture (`see`) of this terrain and what stands on it, into the open pass, before anything else
---of the scene covers it or stands behind it.
function PlanetTerrain:draw()
    local f = self.drawFrame
    if self.drawn.n == 0 or not atlas or not f then return end
    local started = TimeStamp.Now()
    local shader = Cache.Shader('fullscreen_ray', 'material/planet_terrain_shown')
    local DrawBlock = PlanetTerrain.shownBlockType or shader:blockType('DrawBlock')
    PlanetTerrain.shownBlockType = DrawBlock
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, PlanetTerrain.groundState()))
    local kept = seen.kept[seen.cur]
    pass:setInput(0, seen.tex:view(), Samplers.Point)
    pass:setInput(1, kept.color:view(), Samplers.Point)
    pass:setInput(2, kept.more:view(), Samplers.Point)
    local b = pass:alloc(DrawBlock)
    b.drawScale.z, b.drawScale.w = self.firstRow, self.pastRow
    pass:drawFullscreen()
    pass:clearInput(0)
    -- What stands on it is coloured and lit by the planet's own settings, which the ground's picture does not read.
    pass:setMaterial(self.material.handle)
    self:bindShadow(pass, 1)
    self:drawGrass(pass, f, f.it)
    pass:clearInput(1)
    pass:clearInput(2)
    self.rocks:draw(pass, self, atlas, f, f.it)
    self.trees:draw(pass, self, atlas, f, f.it)
    self.cpu.draw = self.cpu.draw + started:getDifference(TimeStamp.Now()) * 1000
end

---Binds the star's shadow (include/planet_sun_shadow's two textures) as the open pass's inputs from `first`.
---@param pass RenderPass
---@param first integer
function PlanetTerrain:bindShadow(pass, first)
    pass:setInput(first, (self.shadowMap or noShadow):view(), Samplers.Point)
    pass:setInput(first + 1, frameTex:view(), Samplers.Point)
end

---Draws the grass of the patches drawn this frame that have it (`makeGrass`), into the open pass, its
---inputs 1 and 2 the star's shadow (as the patches'): a coarser mesh for the farther ones.
---@param pass RenderPass
---@param f table the frame the patches were drawn in
---@param it ffi.cdata* the planet's inverse transpose (its normals' matrix)
function PlanetTerrain:drawGrass(pass, f, it)
    if not grassAtlas then return end
    local drawn = self.drawn
    local shader = Cache.Shader('terrain_grass', 'material/planet_grass')
    local DrawBlock = self.grassBlockType or shader:blockType('DrawBlock')
    self.grassBlockType = DrawBlock
    local radiusM, r = f.radiusM, f.r
    local worldMetre = r / radiusM
    local count = 0
    for k = 1, drawn.n do
        local d = drawn[k]
        local slot = d.tile.grass
        local nearM = d.near * radiusM
        if slot and grassOwner[slot] == d.tile and nearM < GRASS_FAR_M then
            if count == 0 then
                -- Upload the meshes first: an upload between `alloc` and the draw would flush the block early.
                for _, step in ipairs({ 1, 2, 4 }) do grassMesh(step):resourceId(Renderer) end
                pass:setPipeline(Pipelines.get(shader, PlanetTerrain.pipelineState()))
                pass:setInput(0, grassAtlas:view(), Samplers.Point)
            end
            count = count + 1
            local step = nearM < GRASS_STEP_M[1] and 1 or nearM < GRASS_STEP_M[2] and 2 or 4
            local gx, gy = grassOrigin(slot)
            local cx, cy, cz = patchCentre(d, f)
            local b = pass:alloc(DrawBlock)
            ffi.copy(b.mWorld, f.m, 64)
            ffi.copy(b.mWorldIT, it, 64)
            b.drawScale.x = r
            local u = b.drawUser
            u[0], u[1], u[2], u[3] = Engine:getTime(), GRASS_STEP_M[1], GRASS_STEP_M[2], nearM
            u[4], u[5], u[6], u[7] = gx, gy, GRASS_TUFTS, step
            u[8], u[9], u[10], u[11] = d.spacing, 1 / radiusM, GRASS_THIN_M, GRASS_FAR_M
            u[12], u[13], u[14], u[15] = cx, cy, cz, self.pxAngle or 1e-3
            u[16], u[17], u[18] = d.dx, d.dy, d.dz
            -- A salt for its blades, the same each time its grass is made.
            u[19] = (d.firstX * 3.1e5 + d.firstY * 1.7e5 + d.face * 13) % 97
            u[20] = worldMetre
            u[21], u[22], u[23] = (d.dx * radiusM) % 4096, (d.dy * radiusM) % 4096, (d.dz * radiusM) % 4096
            u[25] = radiusM
            pass:drawMesh(grassMesh(step))
        end
    end
    if count > 0 then pass:clearInput(0) end
end

---Draws the patches drawn this frame that cast into cascade `cas` of the star's shadow map, into the open
---shadow pass (a render function's `shadowFn`): those across more than a few of its texels, within it.
---@param pass RenderPass
---@param cas table the cascade (RenderCoreSystem:starShadows): its centre, half extent, texel and depth range
---@param light table the shadow's frame: its axes R, U, F
function PlanetTerrain:drawShadow(pass, cas, light)
    local drawn, f = self.drawn, self.drawFrame
    if drawn.n == 0 or not atlas or not f then return end
    -- It lies beside the cascade, or past its far end: it casts nothing there. (Before it, toward the star, it does,
    -- however far off.)
    local top = f.r * (1 + 0.5 * self.relief)
    if math.abs(f.px * light.rx + f.py * light.ry + f.pz * light.rz - cas.x) > cas.half + top
        or math.abs(f.px * light.ux + f.py * light.uy + f.pz * light.uz - cas.y) > cas.half + top
        or f.px * light.fx + f.py * light.fy + f.pz * light.fz > cas.range + top then
        return
    end
    local started = TimeStamp.Now()
    local cpu = self.cpu
    local shader = Cache.Shader('terrain_shadow', 'light/shadow_depth')
    local DrawBlock = self.shadowBlockType or shader:blockType('DrawBlock')
    self.shadowBlockType = DrawBlock
    local frame = self.shadowFrameScratch or ffi.new("float[16]")
    self.shadowFrameScratch = frame
    frame[0], frame[1], frame[2], frame[3] = light.rx, light.ry, light.rz, cas.x
    frame[4], frame[5], frame[6], frame[7] = light.ux, light.uy, light.uz, cas.y
    frame[8], frame[9], frame[10], frame[11] = light.fx, light.fy, light.fz, cas.range
    frame[12] = cas.half
    pass:setPipeline(Pipelines.get(shader, Pipelines.ShadowCaster))
    pass:setInput(0, atlas:view(), Samplers.Point)
    -- Upload first: an upload between `alloc` and the draw would flush the block early.
    local s = 1
    while s <= SHADOW_COARSEST do
        grid(s):resourceId(Renderer)
        s = 2 * s
    end
    for k = 1, drawn.n do
        local d = drawn[k]
        local across = d.spacing * N * f.r
        if across > 4 * cas.texel then
            -- About a quad a texel of the cascade: finer geometry casts no finer shadow.
            local step = 1
            while step < SHADOW_COARSEST and N / (2 * step) >= across / cas.texel do step = 2 * step end
            local mesh = grid(step)
            local cx, cy, cz = patchCentre(d, f)
            local lx = cx * light.rx + cy * light.ry + cz * light.rz - cas.x
            local ly = cx * light.ux + cy * light.uy + cz * light.uz - cas.y
            local lz = cx * light.fx + cy * light.fy + cz * light.fz
            local reach = cas.half + across
            if math.abs(lx) <= reach and math.abs(ly) <= reach and lz <= cas.range + across then
                local b = pass:alloc(DrawBlock)
                fillPatch(b, d, f)
                ffi.copy(b.mWorldIT, frame, 64)
                pass:drawMesh(mesh)
                cpu.shadowDraws = cpu.shadowDraws + 1
                cpu.shadowQuads = cpu.shadowQuads + (N / step) ^ 2
            end
        end
    end
    pass:clearInput(0)
    cpu.shadow = cpu.shadow + started:getDifference(TimeStamp.Now()) * 1000
end

local pipelineState
---The terrain's pipeline state: the opaque pass's, drawing both sides (the skirts face either way).
function PlanetTerrain.pipelineState()
    pipelineState = pipelineState or { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true,
        depthWrite = true, depthFunc = Pipelines.SceneDepthFunc }
    return pipelineState
end

local shadeState
---The fixed-function state of the ground's own passes (`shadeGround`): over the whole target, without a depth.
function PlanetTerrain.shadeState()
    shadeState = shadeState or { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = false,
        depthWrite = false, vertex = VertexLayout.Fullscreen }
    return shadeState
end

local groundState
---The fixed-function state the ground's picture is drawn into the scene with (`draw`).
function PlanetTerrain.groundState()
    groundState = groundState or { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true,
        depthWrite = true, depthFunc = Pipelines.SceneDepthFunc, vertex = VertexLayout.Fullscreen }
    return groundState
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
