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
--- Maximum drawn asteroids per frame per belt/ring: Config.render.belt.maxDrawnPerFrame.
--- The per-asteroid work is a single 4-byte index write, so the real limiter
--- is the GPU vertex budget, not this counter. The benchmark overrides it via
--- setMaxDrawnPerFrame to hold frame time constant across scenes.
local maxDrawnOverride = nil
local function maxDrawnPerFrame()
    return maxDrawnOverride or Config.render.belt.maxDrawnPerFrame
end
--- Render-distance override (benchmark: camera orbits far outside the belt).
--- nil = derive from belt spread (game default).
local benchRenderDistSq = nil
--- Chunk count (angular sectors)
local CHUNK_COUNT = 32

--- Worker threads for the Rust belt cull: env LTHEORY_BELT_WORKERS wins
--- (testing), else Config.render.belt.workers. 0 or 1 = single-threaded.
local envWorkers = tonumber(os.getenv('LTHEORY_BELT_WORKERS') or '')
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
---@return table Array of { min, max } raw-unit ranges (LOD 0 first)
function AsteroidBeltRenderer.getLodRanges()
    return AsteroidMeshPool.getLodRanges()
end

--- Allow benchmarks/tests to raise the per-frame draw cap (module-local).
---@param n number
function AsteroidBeltRenderer.setMaxDrawnPerFrame(n)
    maxDrawnOverride = n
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

-- The star's shadow casters (RenderCoreSystem:starShadows): the rocks drawn
-- with the cascade's orthographic projection, writing their depth along the light.
---@type PipelineState
local ShadowCasterState = { blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true }

--- A field's star shadow casters, picked apart from the view (a rock off
--- screen still throws its shaft across it): once per frame the rocks inside
--- the shadow map's outermost cascade, then per cascade the ones in it and
--- more than a texel across. To find them without walking the whole field,
--- the rocks are bucketed by angle round the field's axis (y, as
--- generateBeltAsteroids measures it) at generation. Rocks spawned as
--- entities are left out: they cast as scene meshes.
---@param asteroidData table
---@param rockReach number how far a rock reaches past its centre per unit of its scale
local function newShadowCasters(asteroidData, rockReach)
    local SHADOW_BUCKETS = 720
    local nAst = #asteroidData
    local pos = ffi.new('float[?]', nAst * 3 + 1)
    local scales = ffi.new('float[?]', nAst + 1)
    local bucketStart = ffi.new('int32_t[?]', SHADOW_BUCKETS + 1)
    local bucketRocks = ffi.new('uint32_t[?]', math.max(1, nAst))
    do
        local bucketOf = ffi.new('int32_t[?]', math.max(1, nAst))
        local counts = ffi.new('int32_t[?]', SHADOW_BUCKETS)
        for i = 1, nAst do
            local a = asteroidData[i]
            pos[(i - 1) * 3], pos[(i - 1) * 3 + 1], pos[(i - 1) * 3 + 2] = a.px, a.py, a.pz
            scales[i - 1] = a.scale
            local b = math.floor((math.atan2(a.pz, a.px) + math.pi) / (2 * math.pi) * SHADOW_BUCKETS) % SHADOW_BUCKETS
            bucketOf[i - 1] = b
            counts[b] = counts[b] + 1
        end
        local at = 0
        for b = 0, SHADOW_BUCKETS - 1 do
            bucketStart[b] = at
            at = at + counts[b]
            counts[b] = 0
        end
        bucketStart[SHADOW_BUCKETS] = at
        for i = 0, nAst - 1 do
            local b = bucketOf[i]
            bucketRocks[bucketStart[b] + counts[b]] = i
            counts[b] = counts[b] + 1
        end
    end

    local self = {
        -- this cascade's rocks (0-based indices into asteroidData), from select
        draw = ffi.new('uint32_t[?]', math.max(1, nAst)),
        -- and how many texels of it each is across
        across = ffi.new('float[?]', math.max(1, nAst)),
        -- the field's origin relative to the eye, from the frame's select
        ox = 0, oy = 0, oz = 0,
    }
    local candidates = ffi.new('uint32_t[?]', math.max(1, nAst))
    local candidateCount, serial = 0, nil
    local PhysicsComponents = require("Modules.Physics.Components")

    --- The field's origin, camera-relative: rings and belts follow the body
    --- they orbit (see the render functions).
    local function originRelEye(entity, eye)
        local originEntity = entity
        local parentCmp = entity:get(CoreComponents.Parent)
        if parentCmp then
            local parent = parentCmp:getParent()
            if parent and parent:get(PhysicsComponents.Transform) then originEntity = parent end
        end
        local transform = originEntity:get(PhysicsComponents.Transform)
        if not transform then return -eye.x, -eye.y, -eye.z end
        local p = transform:getPos()
        return p.x - eye.x, p.y - eye.y, p.z - eye.z
    end

    --- The rocks that can cast into `outer` (the outermost cascade): within
    --- its square across the light and its range along it, from the angular
    --- buckets round the eye.
    local function collect(entity, cascade, outer)
        local eye = CameraManager:getEye()
        local ox, oy, oz = originRelEye(entity, eye)
        self.ox, self.oy, self.oz = ox, oy, oz
        local rx, ry, rz = cascade.rx, cascade.ry, cascade.rz
        local ux, uy, uz = cascade.ux, cascade.uy, cascade.uz
        local fx, fy, fz = cascade.fx, cascade.fy, cascade.fz
        local half, cx, cy, range = outer.half, outer.x, outer.y, cascade.range

        -- The eye in the field's frame, and the buckets a sphere round the
        -- whole shadow box covers
        local ex, ez = -ox, -oz
        local reach = math.sqrt(2 * half * half + range * range)
        local re = math.sqrt(ex * ex + ez * ez)
        local b0, b1
        if re <= reach then
            b0, b1 = 0, SHADOW_BUCKETS - 1
        else
            local theta = math.atan2(ez, ex)
            local span = math.asin(reach / re)
            b0 = math.floor((theta - span + math.pi) / (2 * math.pi) * SHADOW_BUCKETS)
            b1 = math.floor((theta + span + math.pi) / (2 * math.pi) * SHADOW_BUCKETS)
        end

        local spawned = {}
        for _, idx in ipairs(AsteroidFieldSystem:getSpawnedIndices(entity)) do spawned[idx - 1] = true end

        local n = 0
        for bb = b0, b1 do
            local b = bb % SHADOW_BUCKETS
            for k = bucketStart[b], bucketStart[b + 1] - 1 do
                local i = bucketRocks[k]
                local x, y, z = pos[i * 3] + ox, pos[i * 3 + 1] + oy, pos[i * 3 + 2] + oz
                local r = scales[i] * rockReach
                local lr = x * rx + y * ry + z * rz - cx
                local lu = x * ux + y * uy + z * uz - cy
                local lf = x * fx + y * fy + z * fz
                if math.abs(lr) <= half + r and math.abs(lu) <= half + r and math.abs(lf) <= range + r
                    and not spawned[i] then
                    candidates[n] = i
                    n = n + 1
                end
            end
        end
        candidateCount = n
    end

    --- The rocks in `cascade` (one of `frame.cascades`) at least `casterMinTexels`
    --- texels across, into self.draw, and how many texels across each is into
    --- self.across; returns how many.
    ---@param cascade StarShadowCascade
    ---@param frame table { cascades: StarShadowCascade[], count: integer, serial: integer }
    function self:select(entity, cascade, frame)
        if serial ~= frame.serial then
            serial = frame.serial
            collect(entity, cascade, frame.cascades[frame.count])
        end
        local rx, ry, rz = cascade.rx, cascade.ry, cascade.rz
        local ux, uy, uz = cascade.ux, cascade.uy, cascade.uz
        local half, cx, cy, texel = cascade.half, cascade.x, cascade.y, cascade.texel
        local ox, oy, oz = self.ox, self.oy, self.oz
        local out, across = self.draw, self.across
        local minR = 0.5 * (Config.render.spaceLight.shadows.casterMinTexels or 2) * texel
        local n = 0
        for k = 0, candidateCount - 1 do
            local i = candidates[k]
            local r = scales[i] * rockReach
            if r >= minR then
                local x, y, z = pos[i * 3] + ox, pos[i * 3 + 1] + oy, pos[i * 3 + 2] + oz
                if math.abs(x * rx + y * ry + z * rz - cx) <= half + r
                    and math.abs(x * ux + y * uy + z * uz - cy) <= half + r then
                    out[n] = i
                    across[n] = 2 * r / texel
                    n = n + 1
                end
            end
        end
        return n
    end

    return self
end

--- One instanced draw of shadow casters into the open cascade: `indices`
--- (`n` of them) index the static data texture bound in `bindGroup`, whose
--- rocks take `stride` texels each (4, or 5 with a spin texel, turned by
--- `spinClock`).
local function drawShadowCasters(pass, shader, bindGroup, paramsType, stride, spinClock, casters, cascade, mesh, indices, n)
    -- Upload first: an upload between `alloc` and the draw would flush the block early
    mesh:resourceId(Renderer)
    pass:setPipeline(Pipelines.get(shader, ShadowCasterState))
    pass:setBindGroup(2, bindGroup)
    local p = pass:alloc(paramsType)
    p.originRelEye.x, p.originRelEye.y, p.originRelEye.z = casters.ox, casters.oy, casters.oz
    p.shadowR.x, p.shadowR.y, p.shadowR.z, p.shadowR.w = cascade.rx, cascade.ry, cascade.rz, cascade.x
    p.shadowU.x, p.shadowU.y, p.shadowU.z, p.shadowU.w = cascade.ux, cascade.uy, cascade.uz, cascade.y
    p.shadowF.x, p.shadowF.y, p.shadowF.z, p.shadowF.w = cascade.fx, cascade.fy, cascade.fz, cascade.range
    p.shadowExtent.x, p.shadowExtent.y, p.shadowExtent.z = cascade.half, stride, spinClock
    pass:drawInstancedIndices(mesh, indices, n)
end

--- Create a render function for a belt entity.
--- Partition asteroids into angular chunks at generation time; per frame
--- cull chunks by centroid, collect survivors into LOD-keyed index
--- groups, flush one instanced draw per group.
--- Given an AsteroidVariantSet instead of a LodMesh, the belt draws each rock
--- with the variant the set picks for it (createVariantRenderFn).
---@param asteroidData table
---@param lodMesh LodMesh|AsteroidVariantSet
---@return function renderFn
---@return function shadowFn draws the rocks the last render culled into a star shadow cascade
function AsteroidBeltRenderer.createRenderFn(asteroidData, lodMesh)
    if rawtype(lodMesh) == 'table' and lodMesh.pick then
        return AsteroidBeltRenderer.createVariantRenderFn(asteroidData, lodMesh)
    end
    local inst_shader = Cache.Shader('wvp_instanced_tex', 'material/asteroid_instanced')
    local asteroid_tex = Cache.Texture('rock')
    asteroid_tex:genMipmap() -- sampled with `Samplers.LinearMipRepeatAniso`

    -- Texture-fetch instancing: precompute each asteroid's static data ONCE
    -- (rotation*scale mat3 + world position + scale) into a flat float
    -- texture, 4 RGBA32F texels per asteroid (3 rotScale columns + pos/scale
    -- texel). The per-frame producer only writes 4-byte u32 INDICES into the
    -- static texture; the vertex shader texelFetches the transform and
    -- composes wp = rotScale*v + (worldPos - eye) itself. This is what lets
    -- 100k+ asteroids run on the main thread (4 B/instance vs 84 B).
    -- NOTE: cdata arrays are 0-indexed; texel base = (i-1)*4 for 1-based i.
    local nAst = #asteroidData
    local staticTexData = ffi.new('float[?]', nAst * 16)
    for i = 1, nAst do
        local a = asteroidData[i]
        local rng = RNG.Create(a.rotSeed)
        local ax = rng:getUniform() - 0.5
        local ay = rng:getUniform() - 0.5
        local az = rng:getUniform() - 0.5
        local len = math.sqrt(ax * ax + ay * ay + az * az)
        if len > 0.001 then ax, ay, az = ax / len, ay / len, az / len end
        local rot = Quat.FromAxisAngle(Vec3f(ax, ay, az), rng:getUniform() * math.pi * 2)
        local m = Matrix.FromPosRotScale(Vec3f(0, 0, 0), rot, a.scale)
        -- Pack 4 texels per asteroid (each RGBA32F texel = 4 floats):
        --   texel 0 = rotScale column 0 (m.m is column-major: m[0..2])
        --   texel 1 = rotScale column 1 (m[4..6])
        --   texel 2 = rotScale column 2 (m[8..10])
        --   texel 3 = world pos xyz + scale
        local tbase = (i - 1) * 4 * 4  -- float index of texel (i-1)*4
        staticTexData[tbase + 0] = m.m[0]
        staticTexData[tbase + 1] = m.m[1]
        staticTexData[tbase + 2] = m.m[2]
        staticTexData[tbase + 3] = 0
        staticTexData[tbase + 4] = m.m[4]
        staticTexData[tbase + 5] = m.m[5]
        staticTexData[tbase + 6] = m.m[6]
        staticTexData[tbase + 7] = 0
        staticTexData[tbase + 8] = m.m[8]
        staticTexData[tbase + 9] = m.m[9]
        staticTexData[tbase + 10] = m.m[10]
        staticTexData[tbase + 11] = 0
        staticTexData[tbase + 12] = a.px
        staticTexData[tbase + 13] = a.py
        staticTexData[tbase + 14] = a.pz
        staticTexData[tbase + 15] = a.scale
    end
    -- Upload: Bytes.FromData's generated Lua wrapper drops the size arg
    -- (slice bind bug), so call the raw C symbol directly with the byte
    -- view of the float buffer. One copy at generation time.
    --
    -- 2D layout: GL max texture width is 32k; 4 texels * 100k asteroids =
    -- 400k texels would be clamped to a 1D row. Use W x H with W = 4096
    -- (multiple of 4, so an asteroid's 4 texels never straddle a row) and
    -- texel index t -> (t % W, t / W). The shader computes the same via
    -- textureSize(). The byte buffer is zero-padded to W*H*16 so the GL
    -- upload never reads past it (400k texels vs 401,408 allocated).
    local STATIC_TEX_W = 4096
    local staticTexH = math.max(1, math.ceil(nAst * 4 / STATIC_TEX_W))
    local staticTexBytes = ffi.new('uint8_t[?]', STATIC_TEX_W * staticTexH * 16)
    ffi.copy(staticTexBytes, staticTexData, nAst * 64)
    local libphx = require('libphx').lib
    -- Data usage: only read with texelFetch, so the floats stay 32-bit even
    -- on adapters that cannot filter 32-bit float textures (16-bit would
    -- turn positions beyond 65504 into infinity).
    local staticTex = Tex2D.Create(STATIC_TEX_W, staticTexH, TexFormat.RGBA32F,
        { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })
    staticTex:setDataBytes(
        Bytes.FromData(staticTexBytes, STATIC_TEX_W * staticTexH * 16),
        PixelFormat.RGBA, DataFormat.Float)

    -- Bind groups, created once: group 1 has the rock texture, group 2 the
    -- instance data texture (`texelFetch` ignores filtering). The per-draw
    -- block (`InstanceParams`) is allocated from the pass every frame.
    local InstanceParams = inst_shader:blockType('InstanceParams')
    local materialGroup = BindGroupDesc.Create(inst_shader, 1)
    materialGroup:texture('texDiffuse', asteroid_tex:view(), Samplers.LinearMipRepeatAniso)
    local materialBindGroup = Renderer:createBindGroup(materialGroup)
    local instanceGroup = BindGroupDesc.Create(inst_shader, 2)
    instanceGroup:texture('instanceDataTex', staticTex:view(), Samplers.Point)
    local instanceBindGroup = Renderer:createBindGroup(instanceGroup)

    -- The same rocks into the star's shadow map (RenderCoreSystem:starShadows)
    local shadowShader = Cache.Shader('shadow_instanced', 'light/shadow_depth')
    local ShadowParams = shadowShader:blockType('ShadowInstanceParams')
    local shadowGroup = BindGroupDesc.Create(shadowShader, 2)
    shadowGroup:texture('instanceDataTex', staticTex:view(), Samplers.Point)
    local shadowBindGroup = Renderer:createBindGroup(shadowGroup)

    -- Render distance proportional to belt spread (capped), or the
    -- benchmark override when set (camera orbits far outside the belt)
    local renderDistSq = benchRenderDistSq
    if not renderDistSq then
        local maxOrbitR = 0
        for i = 1, math.min(100, #asteroidData) do
            local a = asteroidData[i]
            local r = math.sqrt(a.px * a.px + a.pz * a.pz)
            if r > maxOrbitR then maxOrbitR = r end
        end
        renderDistSq = math.min(MAX_RENDER_DIST_SQ, (maxOrbitR * 3) ^ 2)
    end

    -- Generation-time chunks: angular sectors. Structure-of-arrays for the
    -- hot loop: chunk membership as a flat int32 index array + prefix-sum
    -- offsets (no per-asteroid Lua table in the per-frame loop), centroids
    -- as flat float arrays.
    local chunkCounts = ffi.new('int32_t[?]', CHUNK_COUNT + 1)
    local chunkSize = (math.pi * 2) / CHUNK_COUNT
    local chunkOf = ffi.new('int32_t[?]', nAst + 1)
    for i = 1, nAst do
        local a = asteroidData[i]
        local ang = math.atan2(a.pz, a.px) -- -pi..pi
        local c = math.floor((ang + math.pi) / chunkSize) + 1
        c = math.max(1, math.min(CHUNK_COUNT, c))
        chunkOf[i] = c
        chunkCounts[c] = chunkCounts[c] + 1
    end

    -- Prefix-sum offsets into a flat index array, plus centroids
    local chunkOffsets = ffi.new('int32_t[?]', CHUNK_COUNT + 2)
    local chunkCx = ffi.new('float[?]', CHUNK_COUNT + 1)
    local chunkCy = ffi.new('float[?]', CHUNK_COUNT + 1)
    local chunkCz = ffi.new('float[?]', CHUNK_COUNT + 1)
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
        local a = asteroidData[i]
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

    -- Hand the flat per-asteroid data to the Rust bulk culler (InstanceField,
    -- engine/lib/phx/src/render/instance_field.rs). It copies the arrays
    -- once; the per-frame chunk cull, screen-size LOD selection, sub-pixel
    -- culling and draw cap all run there (optionally on worker threads).
    -- Asteroid and chunk indices are 0-based on the Rust side.
    local fPos = ffi.new('float[?]', nAst * 3 + 1)
    local fScales = ffi.new('float[?]', nAst + 1)
    for i = 1, nAst do
        local a = asteroidData[i]
        fPos[(i - 1) * 3 + 0] = a.px
        fPos[(i - 1) * 3 + 1] = a.py
        fPos[(i - 1) * 3 + 2] = a.pz
        fScales[i - 1] = a.scale
    end
    local fOffsets = ffi.new('uint32_t[?]', CHUNK_COUNT + 1)
    for k = 0, CHUNK_COUNT do fOffsets[k] = chunkOffsets[k + 1] end
    local fIndices = ffi.new('uint32_t[?]', total + 1)
    for p = 0, total - 1 do fIndices[p] = chunkIndices[p] - 1 end
    local fCentroids = ffi.new('float[?]', CHUNK_COUNT * 3)
    for c = 1, CHUNK_COUNT do
        fCentroids[(c - 1) * 3 + 0] = chunkCx[c]
        fCentroids[(c - 1) * 3 + 1] = chunkCy[c]
        fCentroids[(c - 1) * 3 + 2] = chunkCz[c]
    end
    local field = InstanceField.Create(fPos, nAst * 3, fScales, nAst, fOffsets, CHUNK_COUNT + 1,
        fIndices, total, fCentroids, CHUNK_COUNT * 3)
    -- 0-based spawned indices, refilled each frame
    local spawnedBuf = ffi.new('uint32_t[?]', 64)
    local spawnedCap = 64

    -- groupOrder: LOD indices (0-based) in the order they first had instances.
    local groupOrder = {}
    -- Mesh per LOD index, fetched once per level (LodMesh:get clones; cache
    -- the clone per level instead of per asteroid). Query at the RANGE
    -- MIDPOINT, never at a boundary: LodMesh:get() is inclusive at both
    -- bounds and ranges share boundaries (e.g. LOD0 max 2000^2 == LOD1 min),
    -- so a boundary query would resolve to the PREVIOUS level's mesh.
    local lodMeshes = {}
    -- Screen-size LOD thresholds live in Rust (instance_field.rs): geometric
    -- bands (32, 16, 8, 4, 2, 1, 0.5, 0.25 px), sub-pixel rocks are culled.
    for i = 1, #AsteroidMeshPool.getLodRanges() do
        local r = AsteroidMeshPool.getLodRanges()[i]
        local midRaw = (r[1] + r[2]) * 0.5
        lodMeshes[i] = lodMesh:get(midRaw * midRaw)
    end
    libphx.InstanceField_SetLodCount(field, #lodMeshes)
    local seenLod = {}

    local PhysicsComponents = require("Modules.Physics.Components")

    -- The star's shadow casters (see newShadowCasters); a coarse level is
    -- enough for a silhouette
    local casters = newShadowCasters(asteroidData, lodMeshes[1]:getRadius())
    local shadowMesh = lodMeshes[math.min(3, #lodMeshes)]

    local function renderFn(entity, blendMode)
        if blendMode ~= BlendMode.Disabled then return end
        if not lodMesh then return end

        local eye = CameraManager:getEye()
        if not eye then return end
        local eyeX, eyeY, eyeZ = eye.x, eye.y, eye.z

        -- Angular-size LOD factor: projected pixels per game-unit at
        -- distance 1, computed at a FIXED reference height (720p). LOD
        -- selection is then a pure function of the object's angular size
        -- (scale/dist), independent of the actual window resolution -
        -- rendering at 1080p does NOT push every asteroid one LOD band
        -- higher (2.3x more verts each) and does not let more rocks pass
        -- the sub-pixel cull. This keeps GPU vertex load ~constant across
        -- resolutions (same technique as GPU-driven LOD selection, done
        -- on CPU since we're GL 3.3). Squared: no sqrt/div in the loop.
        local fovRad = CameraManager:getFov() * 0.5 * (math.pi / 180)
        local REF_H = 720
        local pxPerUnitSq = (REF_H / (2 * math.tan(fovRad))) ^ 2

        -- Origin = entity world position. Rings/belts attach to a parent
        -- body (planet) that ORBITS, so the render origin must track the
        -- parent's CURRENT transform every frame - the entity's own
        -- transform was set once at generation and goes stale as the
        -- parent moves (a static origin visibly detaches the ring from a
        -- moving planet). Standalone belts (no parent) use their own.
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

        -- Spawned asteroids are real entities, not drawn here (0-based
        -- indices into the field). O(spawned) per frame.
        local spawnedIdx = AsteroidFieldSystem:getSpawnedIndices(entity)
        local nSpawned = #spawnedIdx
        if nSpawned > spawnedCap then
            while spawnedCap < nSpawned do spawnedCap = spawnedCap * 2 end
            spawnedBuf = ffi.new('uint32_t[?]', spawnedCap)
        end
        for s = 1, nSpawned do
            spawnedBuf[s - 1] = spawnedIdx[s] - 1
        end

        local fwdX, fwdY, fwdZ = 0, 0, -1
        local camForward = CameraManager:getForward()
        if camForward then fwdX, fwdY, fwdZ = camForward.x, camForward.y, camForward.z end

        -- Chunk cull (distance + view cone), screen-size LOD, draw cap:
        -- all in Rust, in f64, in chunk order. Worker threads fill their
        -- own lists; the join happens inside this call.
        libphx.InstanceField_SetWorkers(field, beltWorkers())
        libphx.InstanceField_SetSpawned(field, spawnedBuf, nSpawned)
        libphx.InstanceField_Cull(field, eyeX, eyeY, eyeZ, fwdX, fwdY, fwdZ,
            entPosX, entPosY, entPosZ, pxPerUnitSq, renderDistSq, maxDrawnPerFrame())

        -- Groups keep the order in which a LOD first produced instances.
        for k = 0, libphx.InstanceField_GetLodOrderLen(field) - 1 do
            local lod = libphx.InstanceField_GetLodOrder(field, k)
            if not seenLod[lod] then
                seenLod[lod] = true
                groupOrder[#groupOrder + 1] = lod
            end
        end

        -- Flush: one instanced draw per (mesh variant, LOD level), all
        -- instances pulled from the static data texture by index
        if #groupOrder > 0 then
            local pass = Renderer:currentPass()
            pass:setPipeline(Pipelines.get(inst_shader, Pipelines.Opaque))
            pass:setBindGroup(1, materialBindGroup)
            pass:setBindGroup(2, instanceBindGroup)
            -- Camera-relative origin, subtracted in DOUBLE precision here
            -- (Lua numbers are f64): at AU-scale coordinates the origin
            -- and eye are ~1e7 GU, and float32 cannot represent
            -- (1e7 - 1e7 + 1000) - the ULP at 1e7 is ~1 GU, so the shader
            -- doing origin - eye itself would jitter every asteroid by up
            -- to a GU per frame (larger than a 1 GU rock). The shader
            -- receives ONE small-magnitude vec3 and adds the baked
            -- position on top - no cancellation.
            local params = pass:alloc(InstanceParams)
            params.originRelEye.x = entPosX - eyeX
            params.originRelEye.y = entPosY - eyeY
            params.originRelEye.z = entPosZ - eyeZ
            for i = 1, #groupOrder do
                local lod = groupOrder[i]
                if libphx.InstanceField_GetCount(field, lod) > 0 then
                    libphx.InstanceField_Draw(field, pass, Renderer, lod, lodMeshes[lod + 1])
                end
            end
        end
    end

    --- The rocks in one cascade of the star's shadow map, in view or not:
    --- `pass` is the open shadow pass with the cascade's viewport set,
    --- `cascade` the cascade and `frame` all of them (RenderCoreSystem:starShadows).
    ---@param pass RenderPass
    ---@param cascade StarShadowCascade
    ---@param frame table { cascades: StarShadowCascade[], count: integer, serial: integer }
    local function shadowFn(entity, pass, cascade, frame)
        if not shadowMesh then return end
        local n = casters:select(entity, cascade, frame)
        if n == 0 then return end
        drawShadowCasters(pass, shadowShader, shadowBindGroup, ShadowParams, 4, 0, casters, cascade, shadowMesh, casters.draw, n)
    end

    return renderFn, shadowFn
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

--- createRenderFn for a belt of several mesh variants (an AsteroidVariantSet):
--- the rocks are split by the variant the set picks for them, each variant has
--- its own InstanceField and static texture, and each draws its LODs with its
--- own surface (InstanceParams surfA..C). Procedural variants shade with
--- material/asteroid_proc_instanced, legacy ones with material/asteroid_instanced.
---@param asteroidData table
---@param set AsteroidVariantSet
---@return function renderFn
function AsteroidBeltRenderer.createVariantRenderFn(asteroidData, set)
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local libphx = require('libphx').lib
    local PhysicsComponents = require("Modules.Physics.Components")
    local procShader = Cache.Shader('wvp_instanced_asteroid', 'material/asteroid_proc_instanced')
    local legacyShader = Cache.Shader('wvp_instanced_tex', 'material/asteroid_instanced')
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
        local shader = v.spec and procShader or legacyShader
        local matGroup = BindGroupDesc.Create(shader, 1)
        -- A procedural shader that failed to compile (the error shader has no
        -- samplers) falls back to the legacy one, as a failed mesh does
        if not pcall(matGroup.texture, matGroup, 'texDiffuse', rockTex:view(), Samplers.LinearMipRepeatAniso) then
            Log.Warn("AsteroidBeltRenderer: procedural asteroid shader unusable, drawing with the legacy one")
            shader = legacyShader
            matGroup = BindGroupDesc.Create(shader, 1)
            matGroup:texture('texDiffuse', rockTex:view(), Samplers.LinearMipRepeatAniso)
        end
        if shader == procShader then
            local veinTex = (v.veins and v.veins.tex) or AsteroidOre.noVeins()
            matGroup:texture('texVeins', veinTex:view(), Samplers.LinearClamp)
        end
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
        local rawLods = lodMeshes
        local map = Config.gen.asteroids.beltLodMap
        if map and v.spec then
            local byLod = lodMeshes
            lodMeshes = {}
            for i = 1, #byLod do lodMeshes[i] = byLod[math.min(map[i] or i, #byLod)] end
        end
        libphx.InstanceField_SetLodCount(field, #lodMeshes)
        groups[#groups + 1] = {
            variant = v,
            shader = shader,
            params = shader:blockType('InstanceParams'),
            matBindGroup = Renderer:createBindGroup(matGroup),
            instBindGroup = Renderer:createBindGroup(instGroup),
            staticTex = staticTex,
            field = field,
            lodMeshes = lodMeshes,
            rawLods = rawLods,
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

    Log.Info("AsteroidBeltRenderer: %d rocks in %d variants (%s)", nAst, #groups, set.style)

    -- The same rocks into the star's shadow map (RenderCoreSystem:starShadows):
    -- per variant its static texture and a draw list per LOD, each rock with the
    -- coarsest LOD whose grid has a cell every `casterTexelsPerCell` texels across
    -- it in the cascade
    local shadowShader = Cache.Shader('shadow_instanced', 'light/shadow_depth')
    local ShadowParams = shadowShader:blockType('ShadowInstanceParams')
    local rockReach = 0
    for _, g in ipairs(groups) do
        local sg = BindGroupDesc.Create(shadowShader, 2)
        sg:texture('instanceDataTex', g.staticTex:view(), Samplers.Point)
        g.shadowBindGroup = Renderer:createBindGroup(sg)
        g.shadowDraw, g.shadowN = {}, {}
        g.shadowCap = math.max(1, math.floor(g.share * nAst + 0.5))
        rockReach = math.max(rockReach, g.lodMeshes[1]:getRadius())
    end
    local casters = newShadowCasters(asteroidData, rockReach)

    --- The rocks in one cascade of the star's shadow map, in view or not
    --- (see createRenderFn's shadowFn).
    local resolutions = Config.gen.asteroids.lodResolutions
    local perCell = Config.render.spaceLight.shadows.casterTexelsPerCell or 2
    local shadowCfg = Config.render.spaceLight.shadows
    local finestLod = shadowCfg.beltCasterFinestLod or 6
    local function shadowFn(entity, pass, cascade, frame)
        local n = casters:select(entity, cascade, frame)
        if n == 0 then return end
        for _, g in ipairs(groups) do
            for li in pairs(g.shadowN) do g.shadowN[li] = 0 end
        end
        local draw, across = casters.draw, casters.across
        for k = 0, n - 1 do
            local gi = draw[k] + 1
            local g = groupOf[variantOf[gi]]
            -- The coarsest LOD whose grid still has a cell every `perCell` texels across it,
            -- never finer than `beltCasterFinestLod` (a big rock in the small cascade would
            -- otherwise want the finest mesh)
            local lods = g.rawLods
            local want = across[k] / perCell
            local li = #lods
            if shadowCfg.beltCasterLods == false then
                li = finestLod
            else
                while li > finestLod and (resolutions[li] or 0) < want do li = li - 1 end
            end
            local list = g.shadowDraw[li]
            if not list then
                list = ffi.new('uint32_t[?]', g.shadowCap)
                g.shadowDraw[li], g.shadowN[li] = list, 0
            end
            local m = g.shadowN[li]
            list[m] = localOf[gi]
            g.shadowN[li] = m + 1
        end
        local spinClock = AsteroidSpinSystem.clock()
        for _, g in ipairs(groups) do
            for li, m in pairs(g.shadowN) do
                if m > 0 then
                    drawShadowCasters(pass, shadowShader, g.shadowBindGroup, ShadowParams, 5, spinClock,
                        casters, cascade, g.rawLods[li], g.shadowDraw[li], m)
                end
            end
        end
    end

    local function renderFn(entity, blendMode)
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
            local cap = math.max(1, math.ceil(maxDrawnPerFrame() * g.share))
            local drawn = libphx.InstanceField_Cull(field, eyeX, eyeY, eyeZ, fwdX, fwdY, fwdZ,
                entPosX, entPosY, entPosZ, pxPerUnitSq, renderDistSq, cap)
            if drawn > 0 then
                pass = pass or Renderer:currentPass()
                pass:setPipeline(Pipelines.get(g.shader, Pipelines.Opaque))
                pass:setBindGroup(1, g.matBindGroup)
                pass:setBindGroup(2, g.instBindGroup)
                local params = pass:alloc(g.params)
                params.originRelEye.x = entPosX - eyeX
                params.originRelEye.y = entPosY - eyeY
                params.originRelEye.z = entPosZ - eyeZ
                if g.shader == procShader then
                    AsteroidProcMesh.writeSurface(params, g.variant.spec)
                    params.spinClock.x = spinClock
                    local x = g.variant.veins and g.variant.veins.xform
                    if x then
                        params.veinXform.x, params.veinXform.y, params.veinXform.z, params.veinXform.w = x[1], x[2], x[3], x[4]
                    else
                        params.veinXform.w = 0
                    end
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

    return renderFn, shadowFn
end

return AsteroidBeltRenderer
