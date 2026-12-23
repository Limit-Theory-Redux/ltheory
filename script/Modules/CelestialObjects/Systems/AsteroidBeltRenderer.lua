local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidMeshPool  = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local CoreComponents = require("Modules.Core.Components")
local Pipelines = require("Render.Pipelines")
local AsteroidMotion = require("Modules.CelestialObjects.Systems.AsteroidMotion")

--- AsteroidBeltRenderer — performant batch renderer for asteroid belts/rings.
--- Chunked instancing (article-derived): asteroids are partitioned into
--- angular chunks at generation time; per frame each chunk is culled by
--- its centroid, survivors are LOD-selected and collected into per-LOD
--- index lists (all in Rust: InstanceField), then flushed with ONE
--- instanced draw per group instead of one draw per
--- asteroid. Producer cost: ~chunk-count cull tests + per-visible-asteroid
--- LOD lookup + matrix fill, no per-asteroid draw/start/stop.
---@class (exact) AsteroidBeltRenderer
---@field getLodRanges fun(): { [1]: number, [2]: number }[]
---@field setMaxDrawnPerFrame fun(n: number)
---@field setRenderDistSq fun(distSq: number)
---@field generateBeltAsteroids fun(params: { orbitRadius: number, width?: number, count?: integer, inclination?: number, seed?: GameSeed, minScale?: number, maxScale?: number, fields?: AsteroidFieldSpec|nil }): BeltAsteroidRecord[], AsteroidField[]
---@field createRenderFn fun(asteroidData: BeltAsteroidRecord[], lodMesh: LodMesh, beltEntity?: Entity|nil): RenderComponentFn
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
---@type number|nil
local benchRenderDistSq = nil
--- Chunk count (angular sectors)
local CHUNK_COUNT = 32

--- Worker threads for the Rust belt cull: env MERIDIAN_BELT_WORKERS wins
--- (testing), else Config.render.belt.workers. 0 or 1 = single-threaded.
local envWorkers = tonumber(os.getenv('MERIDIAN_BELT_WORKERS') or '')
local function beltWorkers()
    if envWorkers then return envWorkers end
    local cfg = Config.render.belt
    return cfg and cfg.workers or 0
end

-- LOD distance ranges (RAW units) live in AsteroidMeshPool.LOD_RANGES
-- (single source of truth shared by the pool, generator and this file).

--- Expose the LOD ranges so the belt renderer can compute a stable LOD
--- index per asteroid (the LodMesh get() returns a fresh mesh clone each
--- call - unusable as a group key).
---@return { [1]: number, [2]: number }[] Array of { min, max } raw-unit ranges (LOD 0 first)
function AsteroidBeltRenderer.getLodRanges()
    return AsteroidMeshPool.getLodRanges()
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

---@class (exact) AsteroidFieldSpec
---@field count integer how many dense fields the belt holds
---@field rocksPerField integer rocks gathered into each field (at most)
---@field maxShare number at most this fraction of the belt's rocks go into fields
---@field radiusMin number a field's radius, in game units
---@field radiusMax number
---@field flatten number a field's vertical spread, as a fraction of its radius

--- A dense cluster of a belt's rocks: somewhere to fly to and mine.
---@class (exact) AsteroidField
---@field index integer 1-based, in the belt's field list
---@field px number centre, relative to the belt's render origin
---@field py number
---@field pz number
---@field radius number
---@field count integer rocks in it

--- A rock's size: mostly gravel and boulders (a steep power law), a
--- share of middling rocks, and about one in a hundred a giant up to
--- 2.5x the belt's usual largest.
---@param rng RNG
---@param minScale number
---@param maxScale number
---@return number
local function rockScale(rng, minScale, maxScale)
    local u = rng:getUniform()
    local kind = rng:getUniform()
    if kind < 0.01 then
        return maxScale * (1.2 + 1.3 * u)
    elseif kind < 0.12 then
        return minScale + (maxScale - minScale) * (0.35 + 0.65 * u)
    end
    return minScale + (maxScale - minScale) * u * u * u * 0.6
end

---@class (exact) BeltAsteroidRecord
---@field px? number
---@field py? number
---@field pz? number
---@field rotSeed? integer
---@field scale number
---@field field integer|nil
---@field mineStage integer|nil
---@field mineTargetScale number|nil
---@field mineScale number|nil
---@field depleted boolean|nil
---@field spawned boolean|nil

---@class (exact) AsteroidBeltBucket
---@field count integer
---@field field InstanceField
---@field staticTex Tex2D
---@field instanceBindGroup BindGroup
---@field lodMeshes Mesh[]
---@field spawnedBuf integer[]
---@field spawnedCap integer
---@field spawnedLen integer
---@field groupOrder integer[]
---@field seenLod table<integer, boolean>

--- Generate asteroid transforms for a belt
---@param params { orbitRadius: number, width?: number, count?: integer, inclination?: number, seed?: GameSeed, minScale?: number, maxScale?: number, fields?: AsteroidFieldSpec|nil }
---@return BeltAsteroidRecord[] asteroids Array of { px, py, pz, rotSeed, scale, field? }
---@return AsteroidField[] fields the dense clusters (empty without `params.fields`)
function AsteroidBeltRenderer.generateBeltAsteroids(params)
    local rng = RNG.Create(params.seed or 12345)
    ---@type BeltAsteroidRecord[]
    local asteroids = {}

    local orbitRadius = params.orbitRadius
    local width = params.width or orbitRadius * 0.1
    local count = params.count or 500
    local inclination = params.inclination or 0
    local minScale = params.minScale or 10
    local maxScale = params.maxScale or 200

    -- Dense fields take their rocks out of the belt's total, so the belt
    -- draws as many rocks as before; the rest stay scattered along it.
    ---@type AsteroidField[]
    local fields = {}
    local spec = params.fields
    local perField = 0
    if spec and spec.count > 0 then
        perField = math.min(spec.rocksPerField,
            math.floor(count * (spec.maxShare or 0.6) / spec.count))
    end
    if spec and perField > 0 then
        -- Their own stream: the scattered rocks keep the seeds they had
        -- (mined-rock state is keyed by rotSeed)
        local fRng = RNG.Create((params.seed or 12345) + 0x5F1E1D)
        local n = spec.count
        for f = 1, n do
            -- Spread around the belt (one per arc, jittered) so there is
            -- always a field within reach of any stretch of it
            local angle = (f - 1 + 0.2 + fRng:getUniform() * 0.6) / n * math.pi * 2
            local r = orbitRadius + (fRng:getUniform() * 2 - 1) * width * 0.3
            fields[f] = {
                index = f,
                px = math.cos(angle) * r,
                py = math.sin(angle) * math.sin(inclination) * r,
                pz = math.sin(angle) * r,
                radius = spec.radiusMin + (spec.radiusMax - spec.radiusMin) * fRng:getUniform(),
                count = perField,
            }
        end
        local flatten = spec.flatten or 0.4
        for _, field in ipairs(fields) do
            -- A gaussian core thinning to its edge, flattened to the belt's plane
            local sigma = field.radius * 0.45
            for _ = 1, perField do
                table.insert(asteroids, {
                    px = field.px + fRng:getGaussian() * sigma,
                    py = field.py + fRng:getGaussian() * sigma * flatten,
                    pz = field.pz + fRng:getGaussian() * sigma,
                    rotSeed = fRng:get31(),
                    scale = rockScale(fRng, minScale, maxScale),
                    field = field.index,
                })
            end
        end
        count = math.max(0, count - perField * n)
    end

    -- Vertical profile: a uniform offset (flat slab) looks uncanny; real
    -- rings are a gaussian core with a long sparse tail. ~1.5% of rocks
    -- get a 3-8x sigma boost -> a few visible outliers above/below the
    -- plane, the rest hug the mid-plane (engine RNG provides gaussian).
    local sigma = width * 0.08
    for _ = 1, count do
        local angle = rng:getUniform() * math.pi * 2
        local radialOffset = (rng:getUniform() + rng:getUniform() - 1.0) * width * 0.5
        local vertOffset = rng:getGaussian() * sigma
        if rng:getUniform() < 0.015 then
            vertOffset = vertOffset * (3 + rng:getUniform() * 5) -- outlier tail
        end
        vertOffset = vertOffset + math.sin(angle) * math.sin(inclination) * (orbitRadius + radialOffset)

        local r = orbitRadius + radialOffset
        local px = math.cos(angle) * r
        local py = vertOffset
        local pz = math.sin(angle) * r

        local scale = rockScale(rng, minScale, maxScale)
        local rotSeed = rng:get31()

        table.insert(asteroids, {
            px = px, py = py, pz = pz,
            rotSeed = rotSeed,
            scale = scale,
        })
    end

    return asteroids, fields
end

local AsteroidVisuals = require("Shared.Helpers.AsteroidVisuals")

--- Build one instanced draw bucket (static texture + Rust InstanceField +
--- cached LOD meshes) for a subset of a belt's asteroids sharing one LodMesh.
---@param subset BeltAsteroidRecord[] array of asteroid records
---@param beltEntity Entity|nil belt/ring entity for ore-matched mineral tints
---@param bucketLodMesh LodMesh
---@param inst_shader Shader
---@param libphx LibPhx
---@return AsteroidBeltBucket bucket
local function buildBucket(subset, beltEntity, bucketLodMesh, inst_shader, libphx)
    local nAst = #subset
    local staticTexData = ffi.new('float[?]', math.max(1, nAst) * 16)
    for i = 1, nAst do
        local a = subset[i]
        local motion = AsteroidMotion.of(a)
        local m = Matrix.FromPosRotScale(Vec3f(0, 0, 0), motion.rot, a.scale)
        local r, g, b, _, sx, sy, sz = AsteroidVisuals.forAsteroid(beltEntity, a)
        -- Pack 4 texels per asteroid (each RGBA32F texel = 4 floats):
        --   texel 0 = rotScale column 0, w = spin
        --   texel 1 = rotScale column 1, w = phase
        --   texel 2 = rotScale column 2, w = drift
        --   texel 3 = packed (tintRGB, shapeXYZ) in xyz, w = uniform scale
        local tbase = (i - 1) * 16
        staticTexData[tbase + 0] = m.m[0]
        staticTexData[tbase + 1] = m.m[1]
        staticTexData[tbase + 2] = m.m[2]
        staticTexData[tbase + 3] = motion.spin
        staticTexData[tbase + 4] = m.m[4]
        staticTexData[tbase + 5] = m.m[5]
        staticTexData[tbase + 6] = m.m[6]
        staticTexData[tbase + 7] = motion.phase
        staticTexData[tbase + 8] = m.m[8]
        staticTexData[tbase + 9] = m.m[9]
        staticTexData[tbase + 10] = m.m[10]
        staticTexData[tbase + 11] = motion.drift
        staticTexData[tbase + 12] = AsteroidVisuals.packTintShape(r, sx)
        staticTexData[tbase + 13] = AsteroidVisuals.packTintShape(g, sy)
        staticTexData[tbase + 14] = AsteroidVisuals.packTintShape(b, sz)
        staticTexData[tbase + 15] = a.scale
    end

    -- 2D layout: W is a multiple of 4 so an asteroid's 4 texels never straddle a row.
    local STATIC_TEX_W = nAst > 4096 and 4096 or 1024
    local staticTexH = math.max(1, math.ceil(math.max(1, nAst) * 4 / STATIC_TEX_W))
    local staticTexBytes = ffi.new('uint8_t[?]', STATIC_TEX_W * staticTexH * 16)
    if nAst > 0 then
        ffi.copy(staticTexBytes, staticTexData, nAst * 64)
    end
    local staticTex = Tex2D.Create(STATIC_TEX_W, staticTexH, TexFormat.RGBA32F,
        { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })
    staticTex:setDataBytes(
        Bytes.FromData(staticTexBytes, STATIC_TEX_W * staticTexH * 16),
        PixelFormat.RGBA, DataFormat.Float)

    local instanceGroup = BindGroupDesc.Create(inst_shader, 2)
    instanceGroup:texture('instanceDataTex', staticTex:view(), Samplers.Point)
    local instanceBindGroup = Renderer:createBindGroup(instanceGroup)

    -- Angular chunking for bulk Rust culling
    local chunkCounts = ffi.new('int32_t[?]', CHUNK_COUNT + 1)
    local chunkSize = (math.pi * 2) / CHUNK_COUNT
    local chunkOf = ffi.new('int32_t[?]', nAst + 1)
    for i = 1, nAst do
        local a = subset[i]
        local ang = math.atan2(a.pz, a.px)
        local c = math.floor((ang + math.pi) / chunkSize) + 1
        c = math.max(1, math.min(CHUNK_COUNT, c))
        chunkOf[i] = c
        chunkCounts[c] = chunkCounts[c] + 1
    end

    local chunkOffsets = ffi.new('int32_t[?]', CHUNK_COUNT + 2)
    local chunkCx = ffi.new('double[?]', CHUNK_COUNT + 1)
    local chunkCy = ffi.new('double[?]', CHUNK_COUNT + 1)
    local chunkCz = ffi.new('double[?]', CHUNK_COUNT + 1)
    local total = 0
    for c = 1, CHUNK_COUNT do
        chunkOffsets[c] = total
        total = total + chunkCounts[c]
    end
    chunkOffsets[CHUNK_COUNT + 1] = total
    local chunkIndices = ffi.new('int32_t[?]', total + 1)
    local chunkFill = ffi.new('int32_t[?]', CHUNK_COUNT + 1)
    local chunkSumX = ffi.new('double[?]', CHUNK_COUNT + 1)
    local chunkSumY = ffi.new('double[?]', CHUNK_COUNT + 1)
    local chunkSumZ = ffi.new('double[?]', CHUNK_COUNT + 1)
    for i = 1, nAst do
        local a = subset[i]
        local c = chunkOf[i]
        local p = chunkOffsets[c] + chunkFill[c]
        chunkIndices[p] = i
        chunkFill[c] = chunkFill[c] + 1
        chunkSumX[c] = chunkSumX[c] + a.px
        chunkSumY[c] = chunkSumY[c] + a.py
        chunkSumZ[c] = chunkSumZ[c] + a.pz
    end
    for c = 1, CHUNK_COUNT do
        local n = chunkCounts[c]
        if n > 0 then
            chunkCx[c] = chunkSumX[c] / n
            chunkCy[c] = chunkSumY[c] / n
            chunkCz[c] = chunkSumZ[c] / n
        end
    end

    local fPos = ffi.new('double[?]', math.max(1, nAst) * 3 + 1)
    local fScales = ffi.new('float[?]', math.max(1, nAst) + 1)
    for i = 1, nAst do
        local a = subset[i]
        fPos[(i - 1) * 3 + 0] = a.px
        fPos[(i - 1) * 3 + 1] = a.py
        fPos[(i - 1) * 3 + 2] = a.pz
        fScales[i - 1] = a.scale
    end
    local fOffsets = ffi.new('uint32_t[?]', CHUNK_COUNT + 1)
    for k = 0, CHUNK_COUNT do fOffsets[k] = chunkOffsets[k + 1] end
    local fIndices = ffi.new('uint32_t[?]', total + 1)
    for p = 0, total - 1 do fIndices[p] = chunkIndices[p] - 1 end
    local fCentroids = ffi.new('double[?]', CHUNK_COUNT * 3)
    for c = 1, CHUNK_COUNT do
        fCentroids[(c - 1) * 3 + 0] = chunkCx[c]
        fCentroids[(c - 1) * 3 + 1] = chunkCy[c]
        fCentroids[(c - 1) * 3 + 2] = chunkCz[c]
    end
    local field = InstanceField.Create(fPos, nAst * 3, fScales, nAst, fOffsets, CHUNK_COUNT + 1,
        fIndices, total, fCentroids, CHUNK_COUNT * 3)

    ---@type Mesh[]
    local lodMeshes = {}
    local ranges = AsteroidMeshPool.getLodRanges()
    for i = 1, #ranges do
        local r = ranges[i]
        local midRaw = (r[1] + r[2]) * 0.5
        lodMeshes[i] = bucketLodMesh:get(midRaw * midRaw)
    end
    libphx.InstanceField_SetLodCount(field, #lodMeshes)
    local blendMask = 0
    for li = 1, #lodMeshes - 1 do
        if lodMeshes[li] ~= lodMeshes[li + 1] then
            blendMask = blendMask + 2 ^ (li - 1)
        end
    end
    libphx.InstanceField_SetLodBlend(field, Config.render.belt.lodBlend or 1, blendMask)

    return {
        count = nAst,
        field = field,
        staticTex = staticTex,
        instanceBindGroup = instanceBindGroup,
        lodMeshes = lodMeshes,
        spawnedBuf = ffi.new('uint32_t[?]', 32),
        spawnedCap = 32,
        spawnedLen = 0,
        groupOrder = {},
        seenLod = {},
    }
end

--- Create a render function for a belt entity.
--- Partition asteroids across mesh variants and angular chunks at generation
--- time; per frame cull chunks by centroid, collect survivors into LOD-keyed
--- index groups, flush one instanced draw per (mesh variant, LOD) group.
---@param asteroidData BeltAsteroidRecord[]
---@param lodMesh LodMesh
---@param beltEntity Entity|nil optional belt/ring entity for ore colors & multi-mesh diversity
---@return RenderComponentFn renderFn
function AsteroidBeltRenderer.createRenderFn(asteroidData, lodMesh, beltEntity)
    local inst_shader = Cache.Shader('wvp_instanced_tex', 'material/asteroid_instanced')
    local asteroid_tex = Cache.Texture('rock', false, true)
    asteroid_tex:genMipmap() -- sampled with `Samplers.LinearMipRepeatAniso`

    local libphx = require('libphx').lib
    local InstanceParams = inst_shader:blockType('InstanceParams')
    local materialGroup = BindGroupDesc.Create(inst_shader, 1)
    materialGroup:texture('texDiffuse', asteroid_tex:view(), Samplers.LinearMipRepeatAniso)
    local materialBindGroup = Renderer:createBindGroup(materialGroup)

    local nAst = #asteroidData
    local poolSize = beltEntity and math.floor(AsteroidMeshPool:getSize()) or 0
    local useMultiMesh = beltEntity ~= nil and poolSize >= 2 and nAst >= 16
    ---@type integer
    local numBuckets = useMultiMesh and poolSize or 1

    -- Map each global asteroid index -> (bucket index, 0-based local index)
    local bucketOf = ffi.new('uint8_t[?]', nAst + 1)
    local localIdxOf = ffi.new('uint32_t[?]', nAst + 1)
    ---@type BeltAsteroidRecord[][]
    local subsets = {}
    for b = 1, numBuckets do subsets[b] = {} end
    for i = 1, nAst do
        local a = asteroidData[i]
        local b = useMultiMesh and AsteroidVisuals.meshIndexOf(a.rotSeed, numBuckets) or 1
        local sub = subsets[b]
        sub[#sub + 1] = a
        bucketOf[i] = b
        localIdxOf[i] = #sub - 1
    end

    ---@type table<integer, AsteroidBeltBucket>
    local buckets = {}
    for b = 1, numBuckets do
        if #subsets[b] > 0 then
            local bLodMesh = useMultiMesh and AsteroidMeshPool:get(b) or lodMesh
            buckets[b] = buildBucket(subsets[b], beltEntity, bLodMesh, inst_shader, libphx)
        end
    end

    -- Render distance proportional to belt spread (capped), or the
    -- benchmark override when set (camera orbits far outside the belt)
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

    local PhysicsComponents = require("Modules.Physics.Components")

    ---@param entity Entity
    ---@param blendMode BlendMode
    return function(entity, blendMode)
        if blendMode ~= BlendMode.Disabled then return end
        if not lodMesh then return end

        local eye = CameraManager:getEye()
        if not eye then return end
        local eyeX, eyeY, eyeZ = eye.x, eye.y, eye.z

        local fovRad = CameraManager:getFov() * 0.5 * (math.pi / 180)
        local REF_H = 720
        local pxPerUnitSq = (REF_H / (2 * math.tan(fovRad))) ^ 2

        local entPosX, entPosY, entPosZ = 0, 0, 0
        local originEntity = entity
        local parentCmp = entity:get(CoreComponents.Parent)
        if parentCmp then
            local p = parentCmp:getParent()
            if p and p:get(PhysicsComponents.Transform) then
                originEntity = p
            end
        end
        local transform = originEntity:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            entPosX, entPosY, entPosZ = p.x, p.y, p.z
        end

        -- Scatter spawned + depleted global asteroid indices into each bucket's skip buffer
        for b = 1, numBuckets do
            local bk = buckets[b]
            if bk then bk.spawnedLen = 0 end
        end
        local spawnedIdx = AsteroidFieldSystem:getSpawnedIndices(entity)
        for s = 1, #spawnedIdx do
            local gIdx = spawnedIdx[s]
            if gIdx >= 1 and gIdx <= nAst then
                local bk = buckets[bucketOf[gIdx]]
                if bk then
                    local len = bk.spawnedLen
                    if len >= bk.spawnedCap then
                        bk.spawnedCap = bk.spawnedCap * 2
                        local nb = ffi.new('uint32_t[?]', bk.spawnedCap)
                        ffi.copy(nb, bk.spawnedBuf, len * 4)
                        bk.spawnedBuf = nb
                    end
                    bk.spawnedBuf[len] = localIdxOf[gIdx]
                    bk.spawnedLen = len + 1
                end
            end
        end

        local fwdX, fwdY, fwdZ = 0, 0, -1
        local camForward = CameraManager:getForward()
        if camForward then fwdX, fwdY, fwdZ = camForward.x, camForward.y, camForward.z end

        local workers = beltWorkers()
        local capPerBucket = math.max(64, math.ceil(MAX_DRAWN_PER_FRAME / numBuckets))
        ---@type RenderPass|nil
        local pass = nil
        local relX, relY, relZ = entPosX - eyeX, entPosY - eyeY, entPosZ - eyeZ
        local clock = AsteroidMotion.clock

        for b = 1, numBuckets do
            local bk = buckets[b]
            if bk then
                local field = bk.field
                libphx.InstanceField_SetWorkers(field, workers)
                libphx.InstanceField_SetSpawned(field, bk.spawnedBuf, bk.spawnedLen)
                libphx.InstanceField_Cull(field, eyeX, eyeY, eyeZ, fwdX, fwdY, fwdZ,
                    entPosX, entPosY, entPosZ, pxPerUnitSq, renderDistSq, capPerBucket)

                local groupOrder = bk.groupOrder
                local seenLod = bk.seenLod
                for k = 0, libphx.InstanceField_GetLodOrderLen(field) - 1 do
                    local lod = libphx.InstanceField_GetLodOrder(field, k) --[[@as integer]]
                    if not seenLod[lod] then
                        seenLod[lod] = true
                        groupOrder[#groupOrder + 1] = lod
                    end
                end

                if #groupOrder > 0 then
                    if not pass then
                        pass = Renderer:currentPass()
                        pass:setPipeline(Pipelines.get(inst_shader, Pipelines.Opaque))
                        pass:setBindGroup(1, materialBindGroup)
                    end
                    pass:setBindGroup(2, bk.instanceBindGroup)
                    local params = pass:alloc(InstanceParams)
                    params.originRelEye.x = relX
                    params.originRelEye.y = relY
                    params.originRelEye.z = relZ
                    params.time = clock
                    local lodMeshes = bk.lodMeshes
                    for i = 1, #groupOrder do
                        local lod = groupOrder[i]
                        if libphx.InstanceField_GetCount(field, lod) > 0 then
                            libphx.InstanceField_Draw(field, pass, Renderer, lod, lodMeshes[lod + 1])
                        end
                    end
                end
            end
        end
    end
end

return AsteroidBeltRenderer
