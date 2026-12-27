local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local FrameScheduler    = require("Shared.Tools.FrameScheduler")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidMeshPool  = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local Pipelines = require("Render.Pipelines")
local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
local AsteroidSpinSystem = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local GroundNoise       = require("Modules.CelestialObjects.GroundNoise")

--- AsteroidBeltRenderer — performant batch renderer for asteroid belts/rings.
--- Chunked instancing (article-derived): asteroids are partitioned into
--- angular chunks at generation time; per frame each chunk is culled by
--- its bounding sphere, survivors are LOD-selected and collected into per-LOD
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
    maxDrawnOverride = n
end

--- Allow benchmarks/tests to override the render-distance cutoff.
---@param distSq number Squared distance; asteroids beyond this are not drawn
function AsteroidBeltRenderer.setRenderDistSq(distSq)
    benchRenderDistSq = distSq
end

--- Generate asteroid transforms for a belt
---@param params table { orbitRadius, width, count, inclination, seed, minScale, maxScale, sizePower, sigma }
--- (sigma: the rocks' spread across the plane; 8% of the width without)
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
    local sigma = params.sigma or width * 0.08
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
        -- A ring has up to 100k rocks: built in a task (New Game, a load), it spreads over frames.
        if i % 1024 == 0 then FrameScheduler:checkpoint() end
    end

    return asteroids
end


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

    --- The field's origin (AsteroidFieldSystem.originOf), camera-relative.
    local function originRelEye(entity, eye)
        local x, y, z = AsteroidFieldSystem.originOf(entity)
        return x - eye.x, y - eye.y, z - eye.z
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
--- (`n` of them) index the static data texture bound in `bindGroup`
--- (buildStaticTex), the rocks turned by `spinClock`.
local function drawShadowCasters(pass, shader, bindGroup, paramsType, spinClock, casters, cascade, mesh, indices, n)
    -- Upload first: an upload between `alloc` and the draw would flush the block early
    mesh:resourceId(Renderer)
    pass:setPipeline(Pipelines.get(shader, Pipelines.ShadowCaster))
    pass:setBindGroup(2, bindGroup)
    local p = pass:alloc(paramsType)
    p.originRelEye.x, p.originRelEye.y, p.originRelEye.z = casters.ox, casters.oy, casters.oz
    p.shadowR.x, p.shadowR.y, p.shadowR.z, p.shadowR.w = cascade.rx, cascade.ry, cascade.rz, cascade.x
    p.shadowU.x, p.shadowU.y, p.shadowU.z, p.shadowU.w = cascade.ux, cascade.uy, cascade.uz, cascade.y
    p.shadowF.x, p.shadowF.y, p.shadowF.z, p.shadowF.w = cascade.fx, cascade.fy, cascade.fz, cascade.range
    p.shadowExtent.x, p.shadowExtent.y = cascade.half, spinClock
    pass:drawInstancedIndices(mesh, indices, n)
end

--- The chunk each rock of `list` (indices into asteroidData) is culled with, and how many chunks there are:
--- its sector round the field's axis, or with `cell` its box of a grid of that size, for rocks that lie
--- round the field's middle.
---@param asteroidData table
---@param list integer[]
---@param cell number|nil
---@return integer[] chunkOf
---@return integer count
function AsteroidBeltRenderer.chunksOf(asteroidData, list, cell)
    local chunkOf, count = {}, CHUNK_COUNT
    if cell then
        local numbers = {}
        count = 0
        for k = 1, #list do
            local a = asteroidData[list[k]]
            local key = math.floor(a.px / cell) .. ":" .. math.floor(a.py / cell) .. ":" .. math.floor(a.pz / cell)
            if not numbers[key] then
                count = count + 1
                numbers[key] = count
            end
            chunkOf[k] = numbers[key]
        end
        return chunkOf, math.max(1, count)
    end
    local chunkSize = (math.pi * 2) / CHUNK_COUNT
    for k = 1, #list do
        local a = asteroidData[list[k]]
        local c = math.floor((math.atan2(a.pz, a.px) + math.pi) / chunkSize) + 1
        chunkOf[k] = math.max(1, math.min(CHUNK_COUNT, c))
    end
    return chunkOf, count
end

--- One InstanceField over the rocks of `list` (indices into asteroidData; 0-based local indices in the
--- field), culled by chunk (`chunksOf`).
---@param asteroidData table
---@param list integer[]
---@param cell number|nil
---@return InstanceField field
local function buildField(asteroidData, list, cell)
    local n = #list
    local chunkOf, chunkCount = AsteroidBeltRenderer.chunksOf(asteroidData, list, cell)
    local counts, sums = {}, {}
    for c = 1, chunkCount do counts[c] = 0; sums[c] = { 0, 0, 0 } end
    for k = 1, n do
        local a = asteroidData[list[k]]
        local c = chunkOf[k]
        counts[c] = counts[c] + 1
        local sm = sums[c]
        sm[1], sm[2], sm[3] = sm[1] + a.px, sm[2] + a.py, sm[3] + a.pz
    end
    local fOffsets = ffi.new('uint32_t[?]', chunkCount + 1)
    local fill = {}
    local total = 0
    for c = 1, chunkCount do
        fOffsets[c - 1] = total
        fill[c] = total
        total = total + counts[c]
    end
    fOffsets[chunkCount] = total
    local fIndices = ffi.new('uint32_t[?]', total + 1)
    for k = 1, n do
        local c = chunkOf[k]
        fIndices[fill[c]] = k - 1
        fill[c] = fill[c] + 1
    end
    local fCentroids = ffi.new('float[?]', chunkCount * 3)
    for c = 1, chunkCount do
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
    return InstanceField.Create(fPos, n * 3, fScales, n, fOffsets, chunkCount + 1,
        fIndices, total, fCentroids, chunkCount * 3)
end

--- The static instance texture of `list` (indices into asteroidData): 5 RGBA32F
--- texels per rock (W = 4095, a multiple of 5, so a rock never straddles a row):
---   0..2  rotScale columns at spin time 0; w: its own number (`AsteroidSpinSystem.ownOf`), ore look (AsteroidOre,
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
    local looks = {} -- ore -> its look's number in the texture
    for k = 1, n do
        local a = asteroidData[list[k]]
        local rot, rng = AsteroidSpinSystem.baseRotation(a.rotSeed)
        local sx, sy, sz, rate = AsteroidSpinSystem.spinOf(a.rotSeed, a.scale)
        local lookNumber = 0
        if a.ore then
            lookNumber = looks[a.ore]
            if not lookNumber then
                local look = AsteroidOre.lookOf(a.ore)
                lookNumber = look and look.index + 1 or 0
                looks[a.ore] = lookNumber
            end
        end
        -- The columns Matrix.FromPosRotScale gives, without making a matrix for each of up to 100k rocks
        local x, y, z, w, s = rot.x, rot.y, rot.z, rot.w, a.scale
        local b = (k - 1) * 20
        f[b + 0], f[b + 1], f[b + 2], f[b + 3] =
            (1 - 2 * (y * y + z * z)) * s, 2 * (x * y + w * z) * s, 2 * (x * z - w * y) * s, AsteroidSpinSystem.ownOf(rng)
        f[b + 4], f[b + 5], f[b + 6], f[b + 7] =
            2 * (x * y - w * z) * s, (1 - 2 * (x * x + z * z)) * s, 2 * (y * z + w * x) * s, lookNumber
        f[b + 8], f[b + 9], f[b + 10], f[b + 11] =
            2 * (x * z + w * y) * s, 2 * (y * z - w * x) * s, (1 - 2 * (x * x + y * y)) * s, a.richness or 0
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
--- surfA..E) through material/asteroid_proc_instanced: one instanced draw per
--- variant and LOD.
---@param asteroidData table
---@param set AsteroidVariantSet
---@param options { cell: number|nil, reach: number|nil }|nil For rocks that lie round the field's middle
--- (`cell`: the size of the boxes they are culled in), and how far off the field is drawn (`reach`; three
--- times its radius without one)
---@return function renderFn
---@return function shadowFn draws the rocks into one star shadow cascade, in view or not
function AsteroidBeltRenderer.createRenderFn(asteroidData, set, options)
    options = options or {}
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local libphx = require('libphx').lib
    local shader = Cache.Shader('wvp_instanced_asteroid', 'material/asteroid_proc_instanced')
    local params = shader:blockType('InstanceParams')
    -- The ores' looks, the same in every draw: written once, copied into each block
    local template = ffi.new(params)
    AsteroidOre.writeLooks(template.oreLooks, ORE_LOOKS)
    local blockSize = ffi.sizeof(params)

    -- Split the rocks by variant; a rock cleared from the field (`AsteroidBeltDataComponent:setCleared`)
    -- is in none, so neither drawn nor casting
    local nAst = #asteroidData
    local lists, localOf = {}, {}
    for i = 1, nAst do
        local a = asteroidData[i]
        if not a.cleared then
            local v = set:pick(a.rotSeed, a.scale, a.ore)
            local l = lists[v.index]
            if not l then l = {}; lists[v.index] = l end
            l[#l + 1] = i
            localOf[i] = #l - 1
        end
        if i % 1024 == 0 then FrameScheduler:checkpoint() end
    end

    local nLods = #AsteroidMeshPool.getLodRanges()
    local groups = {}
    for vi, list in pairs(lists) do
        local v = set.variants[vi]
        local matGroup = BindGroupDesc.Create(shader, 1)
        local veinTex = (v.veins and v.veins.tex) or AsteroidOre.noVeins()
        matGroup:texture('texVeins', veinTex:view(), Samplers.LinearClamp)
        matGroup:texture('texNoise', GroundNoise.volume():view(), Samplers.LinearMipRepeat)
        local instGroup = BindGroupDesc.Create(shader, 2)
        local staticTex = buildStaticTex(asteroidData, list)
        instGroup:texture('instanceDataTex', staticTex:view(), Samplers.Point)
        local field = buildField(asteroidData, list, options.cell)
        local lodMeshes = {}
        for i = 1, nLods do lodMeshes[i] = AsteroidMeshPool.meshAt(v.lodMesh, i) end
        -- InstanceField picks a level by the rock's size on screen (a radius of 32 px and up
        -- for the first, halving each level); each level draws the mesh whose grid matches
        -- that size (`beltLodMap`), not the same-numbered one: the procedural meshes' finest
        -- grids are far finer than a rock that size needs
        local rawLods = lodMeshes
        local map = Config.gen.asteroids.beltLodMap
        if map then
            local byLod = lodMeshes
            lodMeshes = {}
            for i = 1, #byLod do lodMeshes[i] = byLod[math.min(map[i] or i, #byLod)] end
        end
        libphx.InstanceField_SetLodCount(field, #lodMeshes)
        -- Level switches that change the mesh cross-fade (Config.render.belt.lodBlend).
        local mask = 0
        for li = 1, #lodMeshes - 1 do
            if lodMeshes[li] ~= lodMeshes[li + 1] then mask = mask + 2 ^ (li - 1) end
        end
        libphx.InstanceField_SetLodBlend(field, Config.render.belt.lodBlend or 1, mask)
        groups[#groups + 1] = {
            variant = v,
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
        FrameScheduler:checkpoint()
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
    if not renderDistSq and options.reach then renderDistSq = options.reach ^ 2 end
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
    --- (RenderCoreSystem:starShadows calls it per cascade).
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
            -- A cleared rock is in no variant's group: it casts nothing
            if g then
                -- The coarsest LOD whose grid still has a cell every `perCell` texels across it,
                -- never finer than `beltCasterFinestLod` (a big rock in the small cascade would
                -- otherwise want the finest mesh)
                local nl = #g.rawLods
                local li = math.max(math.min(finestLod, nl), AsteroidMeshPool.lodFor(across[k] / perCell, nl))
                local list = g.shadowDraw[li]
                if not list then
                    list = ffi.new('uint32_t[?]', g.shadowCap)
                    g.shadowDraw[li], g.shadowN[li] = list, 0
                end
                local m = g.shadowN[li]
                list[m] = localOf[gi]
                g.shadowN[li] = m + 1
            end
        end
        local spinClock = AsteroidSpinSystem.clock()
        for _, g in ipairs(groups) do
            for li, m in pairs(g.shadowN) do
                if m > 0 then
                    drawShadowCasters(pass, shadowShader, g.shadowBindGroup, ShadowParams, spinClock,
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
        local entPosX, entPosY, entPosZ = AsteroidFieldSystem.originOf(entity)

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

    return renderFn, shadowFn
end

return AsteroidBeltRenderer
