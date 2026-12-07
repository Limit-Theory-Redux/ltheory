local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidMeshPool  = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local CoreComponents = require("Modules.Core.Components")
local Pipelines = require("Render.Pipelines")
local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
local AsteroidSpinSystem = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")

--- AsteroidBeltRenderer — performant batch renderer for asteroid belts/rings.
--- Chunked instancing (article-derived): asteroids are partitioned into
--- angular chunks at generation time; per frame each chunk is culled by
--- its centroid, survivors are LOD-selected and collected into per-LOD
--- index lists (all in Rust: InstanceField), then flushed with ONE
--- instanced draw per group instead of one draw per
--- asteroid. Producer cost: ~chunk-count cull tests + per-visible-asteroid
--- LOD lookup + matrix fill, no per-asteroid draw/start/stop.
---@class AsteroidBeltRenderer
local AsteroidBeltRenderer = {}

local ffi = require('ffi')

--- Maximum render distance (squared)
local MAX_RENDER_DIST_SQ = 4e12
--- Maximum drawn asteroids per frame per belt/ring. Generous: the ring
--- alone has 1000 rocks and the belt 20000; the per-asteroid work is a
--- single 4-byte index write, so the real limiter is the GPU vertex
--- budget, not this counter. The benchmark lowers it via setMaxDrawnPerFrame
--- to hold frame time constant across scenes.
local MAX_DRAWN_PER_FRAME = 5000
--- Render-distance override (benchmark: camera orbits far outside the belt).
--- nil = derive from belt spread (game default).
local benchRenderDistSq = nil
--- Chunk count (angular sectors)
local CHUNK_COUNT = 32
--- Ore looks the belt shader's block holds (include/asteroid_instance AS_ORE_LOOKS)
local ORE_LOOKS = 8

--- Worker threads for the Rust belt cull: env LTHEORY_BELT_WORKERS wins
--- (testing), else Config.render.belt.workers. 0 or 1 = single-threaded.
local envWorkers = tonumber(os.getenv('LTHEORY_BELT_WORKERS') or '')
local function beltWorkers()
    if envWorkers then return envWorkers end
    local cfg = Config.render.belt
    return cfg and cfg.workers or 0
end

--- Allow benchmarks/tests to raise the per-frame draw cap (module-local).
---@param n number
function AsteroidBeltRenderer.setMaxDrawnPerFrame(n)
    MAX_DRAWN_PER_FRAME = n or 200
end

--- Allow benchmarks/tests to override the render-distance cutoff.
---@param distSq number Squared distance; asteroids beyond this are not drawn
function AsteroidBeltRenderer.setRenderDistSq(distSq)
    benchRenderDistSq = distSq
end

--- Generate asteroid transforms for a belt
---@param params table { orbitRadius, width, count, inclination, seed, minScale, maxScale, sizePower }
---@return table asteroids Array of { px, py, pz, rotSeed, scale }
function AsteroidBeltRenderer.generateBeltAsteroids(params)
    local rng = RNG.Create(params.seed or 12345)
    local asteroids = {}

    local orbitRadius = params.orbitRadius
    local width = params.width or orbitRadius * 0.1
    local count = params.count or 500
    local inclination = params.inclination or 0
    local minScale = params.minScale or 10
    local maxScale = params.maxScale or 200

    -- Vertical profile: a uniform offset (flat slab) looks uncanny; real
    -- rings are a gaussian core with a long sparse tail. ~1.5% of rocks
    -- get a 3-8x sigma boost -> a few visible outliers above/below the
    -- plane, the rest hug the mid-plane (engine RNG provides gaussian).
    local sigma = width * 0.08
    local cosIncl, sinIncl = math.cos(inclination), math.sin(inclination)
    for i = 1, count do
        local angle = rng:getUniform() * math.pi * 2
        local radialOffset = (rng:getUniform() + rng:getUniform() - 1.0) * width * 0.5
        local vertOffset = rng:getGaussian() * sigma
        if rng:getUniform() < 0.015 then
            vertOffset = vertOffset * (3 + rng:getUniform() * 5) -- outlier tail
        end

        -- The belt's plane is turned about +x by the inclination, the same
        -- rotation as a ring band's (Quat.FromAxisAngle(x, inclination)), so
        -- the rocks of a planetary ring lie in its band.
        local r = orbitRadius + radialOffset
        local flatZ = math.sin(angle) * r
        local px = math.cos(angle) * r
        local py = vertOffset * cosIncl - flatZ * sinIncl
        local pz = vertOffset * sinIncl + flatZ * cosIncl

        -- Skewed small: u^power (two uniforms multiplied by default, as before)
        local u = params.sizePower and rng:getUniform() ^ params.sizePower or rng:getUniform() * rng:getUniform()
        local scale = minScale + (maxScale - minScale) * u
        local rotSeed = rng:get31()

        table.insert(asteroids, {
            px = px, py = py, pz = pz,
            rotSeed = rotSeed,
            scale = scale,
        })
    end

    return asteroids
end

--- Angular chunking of `list` (indices into asteroidData) for one InstanceField:
--- the field over those rocks (0-based local indices) and the render distance.
---@return InstanceField field
local function buildField(asteroidData, list)
    local n = #list
    local chunkSize = (math.pi * 2) / CHUNK_COUNT
    local counts, sums = {}, {}
    for c = 1, CHUNK_COUNT do counts[c] = 0; sums[c] = { 0, 0, 0 } end
    local chunkOf = {}
    for k = 1, n do
        local a = asteroidData[list[k]]
        local c = math.floor((math.atan2(a.pz, a.px) + math.pi) / chunkSize) + 1
        c = math.max(1, math.min(CHUNK_COUNT, c))
        chunkOf[k] = c
        counts[c] = counts[c] + 1
        local sm = sums[c]
        sm[1], sm[2], sm[3] = sm[1] + a.px, sm[2] + a.py, sm[3] + a.pz
    end
    local fOffsets = ffi.new('uint32_t[?]', CHUNK_COUNT + 1)
    local fill = {}
    local total = 0
    for c = 1, CHUNK_COUNT do
        fOffsets[c - 1] = total
        fill[c] = total
        total = total + counts[c]
    end
    fOffsets[CHUNK_COUNT] = total
    local fIndices = ffi.new('uint32_t[?]', total + 1)
    for k = 1, n do
        local c = chunkOf[k]
        fIndices[fill[c]] = k - 1
        fill[c] = fill[c] + 1
    end
    local fCentroids = ffi.new('float[?]', CHUNK_COUNT * 3)
    for c = 1, CHUNK_COUNT do
        if counts[c] > 0 then
            for j = 1, 3 do fCentroids[(c - 1) * 3 + j - 1] = sums[c][j] / counts[c] end
        end
    end
    local fPos = ffi.new('float[?]', n * 3 + 1)
    local fScales = ffi.new('float[?]', n + 1)
    for k = 1, n do
        local a = asteroidData[list[k]]
        fPos[(k - 1) * 3 + 0], fPos[(k - 1) * 3 + 1], fPos[(k - 1) * 3 + 2] = a.px, a.py, a.pz
        fScales[k - 1] = a.scale
    end
    return InstanceField.Create(fPos, n * 3, fScales, n, fOffsets, CHUNK_COUNT + 1,
        fIndices, total, fCentroids, CHUNK_COUNT * 3)
end

--- The static instance texture of `list` (indices into asteroidData): 5 RGBA32F
--- texels per rock (W = 4095, a multiple of 5, so a rock never straddles a row):
---   0..2  rotScale columns at spin time 0; w: tint jitter, ore look (AsteroidOre,
---         index + 1; 0 none), richness
---   3     position xyz, scale
---   4     spin axis xyz (the body's axes), rate (rad/s; AsteroidSpinSystem)
---@return Tex2D
local function buildStaticTex(asteroidData, list)
    local n = #list
    local W = 4095
    local H = math.max(1, math.ceil(n * 5 / W))
    local bytes = ffi.new('uint8_t[?]', W * H * 16)
    local f = ffi.cast('float*', bytes)
    for k = 1, n do
        local a = asteroidData[list[k]]
        local rot, rng = AsteroidSpinSystem.baseRotation(a.rotSeed)
        local m = Matrix.FromPosRotScale(Vec3f(0, 0, 0), rot, a.scale)
        local sx, sy, sz, rate = AsteroidSpinSystem.spinOf(a.rotSeed, a.scale)
        local look = a.ore and AsteroidOre.lookOf(a.ore)
        local b = (k - 1) * 20
        f[b + 0], f[b + 1], f[b + 2], f[b + 3] = m.m[0], m.m[1], m.m[2], rng:getUniform() * 2 - 1
        f[b + 4], f[b + 5], f[b + 6], f[b + 7] = m.m[4], m.m[5], m.m[6], look and look.index + 1 or 0
        f[b + 8], f[b + 9], f[b + 10], f[b + 11] = m.m[8], m.m[9], m.m[10], a.richness or 0
        f[b + 12], f[b + 13], f[b + 14], f[b + 15] = a.px, a.py, a.pz, a.scale
        f[b + 16], f[b + 17], f[b + 18], f[b + 19] = sx, sy, sz, rate
    end
    local tex = Tex2D.Create(W, H, TexFormat.RGBA32F, { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })
    tex:setDataBytes(Bytes.FromData(bytes, W * H * 16), PixelFormat.RGBA, DataFormat.Float)
    return tex
end

--- A render function for a belt or ring entity drawn from an AsteroidVariantSet.
--- The rocks are split by the variant the set picks for them; each variant has
--- its own InstanceField (chunk cull, screen-size LOD and draw cap, in Rust) and
--- static texture, and draws its LODs with its own surface (InstanceParams
--- surfA..C) through material/asteroid_proc_instanced: one instanced draw per
--- variant and LOD.
---@param asteroidData table
---@param set AsteroidVariantSet
---@return function renderFn
function AsteroidBeltRenderer.createRenderFn(asteroidData, set)
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local libphx = require('libphx').lib
    local PhysicsComponents = require("Modules.Physics.Components")
    local shader = Cache.Shader('wvp_instanced_asteroid', 'material/asteroid_proc_instanced')
    local params = shader:blockType('InstanceParams')
    -- The ores' looks, the same in every draw: written once, copied into each block
    local template = ffi.new(params)
    AsteroidOre.writeLooks(template.oreLooks, ORE_LOOKS)
    local blockSize = ffi.sizeof(params)
    local rockTex = Cache.Texture('rock')
    rockTex:genMipmap()

    -- Split the rocks by variant
    local nAst = #asteroidData
    local lists, localOf = {}, {}
    for i = 1, nAst do
        local a = asteroidData[i]
        local v = set:pick(a.rotSeed, a.scale, a.ore)
        local l = lists[v.index]
        if not l then l = {}; lists[v.index] = l end
        l[#l + 1] = i
        localOf[i] = #l - 1
    end

    local lodRanges = AsteroidMeshPool.getLodRanges()
    local groups = {}
    for vi, list in pairs(lists) do
        local v = set.variants[vi]
        local matGroup = BindGroupDesc.Create(shader, 1)
        matGroup:texture('texDiffuse', rockTex:view(), Samplers.LinearMipRepeatAniso)
        local veinTex = (v.veins and v.veins.tex) or AsteroidOre.noVeins()
        matGroup:texture('texVeins', veinTex:view(), Samplers.LinearClamp)
        local instGroup = BindGroupDesc.Create(shader, 2)
        local staticTex = buildStaticTex(asteroidData, list)
        instGroup:texture('instanceDataTex', staticTex:view(), Samplers.Point)
        local field = buildField(asteroidData, list)
        local lodMeshes = {}
        for i = 1, #lodRanges do
            local mid = (lodRanges[i][1] + lodRanges[i][2]) * 0.5
            lodMeshes[i] = v.lodMesh:get(mid * mid)
        end
        -- InstanceField picks a level by the rock's size on screen (a radius of 32 px and up
        -- for the first, halving each level); each level draws the mesh whose grid matches
        -- that size (`beltLodMap`), not the same-numbered one: the procedural meshes' finest
        -- grids are far finer than a rock that size needs
        local map = Config.gen.asteroids.beltLodMap
        if map then
            local byLod = lodMeshes
            lodMeshes = {}
            for i = 1, #byLod do lodMeshes[i] = byLod[math.min(map[i] or i, #byLod)] end
        end
        libphx.InstanceField_SetLodCount(field, #lodMeshes)
        groups[#groups + 1] = {
            variant = v,
            matBindGroup = Renderer:createBindGroup(matGroup),
            instBindGroup = Renderer:createBindGroup(instGroup),
            staticTex = staticTex,
            field = field,
            lodMeshes = lodMeshes,
            share = #list / math.max(1, nAst),
            spawnedBuf = ffi.new('uint32_t[?]', 64),
            spawnedCap = 64,
            spawnedN = 0,
        }
    end
    table.sort(groups, function(a, b) return a.variant.index < b.variant.index end)
    local groupOf = {}
    for _, g in ipairs(groups) do groupOf[g.variant.index] = g end
    -- Variant of each rock (for the spawned list)
    local variantOf = {}
    for vi, list in pairs(lists) do
        for k = 1, #list do variantOf[list[k]] = vi end
    end

    local renderDistSq = benchRenderDistSq
    if not renderDistSq then
        local maxOrbitR = 0
        for i = 1, math.min(100, nAst) do
            local a = asteroidData[i]
            local r = math.sqrt(a.px * a.px + a.pz * a.pz)
            if r > maxOrbitR then maxOrbitR = r end
        end
        renderDistSq = math.min(MAX_RENDER_DIST_SQ, (maxOrbitR * 3) ^ 2)
    end

    Log.Info("AsteroidBeltRenderer: %d rocks in %d variants", nAst, #groups)

    return function(entity, blendMode)
        if blendMode ~= BlendMode.Disabled then return end
        local eye = CameraManager:getEye()
        if not eye then return end
        local eyeX, eyeY, eyeZ = eye.x, eye.y, eye.z
        local fovRad = CameraManager:getFov() * 0.5 * (math.pi / 180)
        local pxPerUnitSq = (720 / (2 * math.tan(fovRad))) ^ 2

        -- Render origin: the parent body's current position when there is one
        local entPosX, entPosY, entPosZ = 0, 0, 0
        local originEntity = entity
        local parentCmp = entity:get(CoreComponents.Parent)
        if parentCmp then
            local p = parentCmp:getParent()
            if p and p:get(PhysicsComponents.Transform) then originEntity = p end
        end
        local transform = originEntity:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            entPosX, entPosY, entPosZ = p.x, p.y, p.z
        end

        -- Spawned rocks, sorted into their variant's field (local indices)
        for _, g in ipairs(groups) do g.spawnedN = 0 end
        local spawnedIdx = AsteroidFieldSystem:getSpawnedIndices(entity)
        for s = 1, #spawnedIdx do
            local gi = spawnedIdx[s]
            local g = groupOf[variantOf[gi]]
            if g then
                if g.spawnedN >= g.spawnedCap then
                    local nb = ffi.new('uint32_t[?]', g.spawnedCap * 2)
                    ffi.copy(nb, g.spawnedBuf, g.spawnedCap * 4)
                    g.spawnedBuf, g.spawnedCap = nb, g.spawnedCap * 2
                end
                g.spawnedBuf[g.spawnedN] = localOf[gi]
                g.spawnedN = g.spawnedN + 1
            end
        end

        local fwdX, fwdY, fwdZ = 0, 0, -1
        local camForward = CameraManager:getForward()
        if camForward then fwdX, fwdY, fwdZ = camForward.x, camForward.y, camForward.z end

        local pass = nil
        local workers = beltWorkers()
        local spinClock = AsteroidSpinSystem.clock()
        for _, g in ipairs(groups) do
            local field = g.field
            libphx.InstanceField_SetWorkers(field, workers)
            libphx.InstanceField_SetSpawned(field, g.spawnedBuf, g.spawnedN)
            local cap = math.max(1, math.ceil(MAX_DRAWN_PER_FRAME * g.share))
            local drawn = libphx.InstanceField_Cull(field, eyeX, eyeY, eyeZ, fwdX, fwdY, fwdZ,
                entPosX, entPosY, entPosZ, pxPerUnitSq, renderDistSq, cap)
            if drawn > 0 then
                pass = pass or Renderer:currentPass()
                pass:setPipeline(Pipelines.get(shader, Pipelines.Opaque))
                pass:setBindGroup(1, g.matBindGroup)
                pass:setBindGroup(2, g.instBindGroup)
                local p = pass:alloc(params)
                ffi.copy(p, template, blockSize)
                p.originRelEye.x = entPosX - eyeX
                p.originRelEye.y = entPosY - eyeY
                p.originRelEye.z = entPosZ - eyeZ
                AsteroidProcMesh.writeSurface(p, g.variant.spec)
                p.spinClock.x = spinClock
                local x = g.variant.veins and g.variant.veins.xform
                if x then
                    p.veinXform.x, p.veinXform.y, p.veinXform.z, p.veinXform.w = x[1], x[2], x[3], x[4]
                else
                    p.veinXform.w = 0
                end
                for k = 0, libphx.InstanceField_GetLodOrderLen(field) - 1 do
                    local lod = libphx.InstanceField_GetLodOrder(field, k)
                    if libphx.InstanceField_GetCount(field, lod) > 0 then
                        libphx.InstanceField_Draw(field, pass, Renderer, lod, g.lodMeshes[lod + 1])
                    end
                end
            end
        end
    end
end

return AsteroidBeltRenderer
