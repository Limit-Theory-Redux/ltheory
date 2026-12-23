--- Carved-Cave Asteroid Base Models ("hideout" Pirate Den & "miningOutpost").
--- Combines a real GPU SDF-carved hollow asteroid (sdf/asteroid_cave) with
--- cave-aligned interior docking bays, lit tunnel guide rails, recessed
--- blast-door/headframe mouth structures, and bolted exterior surface modules.
---
--- Local footprint spans ~9.5 units radius to match StationModels and existing
--- station scale, docking distances, and CapitalBerths framing.
local GenUtil     = require("Core.ECS.Mesh.Util.GenUtil")
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")
local Materials   = require("Shared.Registries.Materials")

local AsteroidBaseModels = {}

-- Local scale mapping unit [-1, 1] SDF coordinates to station local units (~9.5 radius)
local ROCK_SCALE = 10.2
local SDF_RES    = 64

local PALETTES = {
    hideout = {
        paint   = { 0.78, 0.22, 0.16, 0.62 },
        glow    = { 1.00, 0.34, 0.16 },
        beacon  = { 1.00, 0.58, 0.20 },
        hullTex = "03",
        trimTex = "01",
    },
    miningOutpost = {
        paint   = { 0.88, 0.58, 0.18, 0.58 },
        glow    = { 0.32, 0.90, 0.84 },
        beacon  = { 1.00, 0.78, 0.28 },
        hullTex = "02_tan",
        trimTex = "03",
    },
}

--- Where the carved tunnel and cavern sit, in station local units.
---@class (exact) AsteroidCaveGeom
---@field mouthZ number
---@field elbowX number
---@field elbowZ number
---@field cavernX number
---@field cavernY number
---@field cavernZ number
---@field tunnelR number
---@field cavernRx number
---@field cavernRy number
---@field cavernRz number
---@field hasShaft boolean
---@field seed number

--- A moving part before materials are applied.
---@class (exact) AsteroidRawPart
---@field hull Mesh|nil
---@field trim Mesh|nil
---@field glow Mesh|nil
---@field beacon Mesh|nil
---@field pivot Vec3f
---@field axis Vec3f
---@field sign number
---@field phase number
---@field rate number

--- Build the unbaked host asteroid mesh and SDF volume from sdf/asteroid_cave.glsl.
---@param rng RNG
---@param archetype string "hideout"|"miningOutpost"
---@return Mesh rockMesh, Tex3D density, AsteroidCaveGeom caveGeom
local function buildCarvedRockUnbaked(rng, archetype)
    local isMining = (archetype == "miningOutpost")
    local seed = rng:getUniformRange(1.0, 999.0)

    -- Tunnel & cavern layout in SDF [-1, 1] coordinates (mouth opens along -Z)
    local bendX = isMining and 0.0 or ((rng:getUniform() > 0.5 and 1 or -1) * 0.10)
    local tunnelR = isMining and 0.23 or 0.19
    local flare = isMining and 0.12 or 0.09
    local shaftR = isMining and 0.11 or 0.0

    local mouthA = Vec4f(0.0, 0.0, -1.18, tunnelR)
    local elbowB = Vec4f(bendX, 0.0, -0.42, flare)
    local entryC = Vec4f(bendX * 0.5, 0.0, 0.04, 0.14)
    local cavernC = Vec4f(bendX * 0.35, 0.0, 0.12, shaftR)
    local cavernR = isMining
        and Vec4f(0.42, 0.30, 0.44, 0.024)
        or  Vec4f(0.38, 0.26, 0.40, 0.024)

    local args = {
        rockParams   = Vec4f(seed, isMining and 0.86 or 0.84, 0.85, isMining and 0.45 or 0.70),
        tunnelA      = mouthA,
        tunnelB      = elbowB,
        tunnelC      = entryC,
        cavernCenter = cavernC,
        cavernRadii  = cavernR,
    }

    local density = GenUtil.ShaderToTex3D("sdf/asteroid_cave", SDF_RES, TexFormat.R32F, args)
    local field = SDF.FromTex3D(density)
    field:computeNormals()
    local mesh = field:toMesh()

    ---@type AsteroidCaveGeom
    local caveGeom = {
        mouthZ   = -0.78 * ROCK_SCALE,
        elbowX   = bendX * ROCK_SCALE,
        elbowZ   = -0.42 * ROCK_SCALE,
        cavernX  = cavernC.x * ROCK_SCALE,
        cavernY  = cavernC.y * ROCK_SCALE,
        cavernZ  = cavernC.z * ROCK_SCALE,
        tunnelR  = tunnelR * ROCK_SCALE,
        cavernRx = cavernR.x * ROCK_SCALE,
        cavernRy = cavernR.y * ROCK_SCALE,
        cavernRz = cavernR.z * ROCK_SCALE,
        hasShaft = shaftR > 0.005,
        seed     = seed,
    }
    return mesh, density, caveGeom
end

--- Build the carved host asteroid mesh from sdf/asteroid_cave.glsl synchronously.
---@param rng RNG
---@param archetype string "hideout"|"miningOutpost"
---@return Mesh rockMesh, AsteroidCaveGeom caveGeom
local function buildCarvedRock(rng, archetype)
    local mesh, density, caveGeom = buildCarvedRockUnbaked(rng, archetype)
    mesh:computeOcclusion(density, 0.12)
    mesh:scaleUniform(ROCK_SCALE)
    return mesh, caveGeom
end

--- Add interior docking bay deck, gantry ribs, and runway guide lights along the cave tunnel.
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param cave AsteroidCaveGeom
local function buildCaveInterior(hull, glow, beacon, trim, cave)
    local cx, cy, cz = cave.cavernX, cave.cavernY, cave.cavernZ
    local floorY = cy - cave.cavernRy * 0.68
    local padW = cave.cavernRx * 0.95
    local padL = cave.cavernRz * 1.05

    -- Interior cavern landing deck slab + edge bumper rails
    hull:addBeveledBox({ cx, floorY, cz }, { padW, 0.28, padL }, 0.08, { ao = 0.72 })
    trim:addBox({ cx - padW * 0.48, floorY + 0.18, cz }, { 0.16, 0.18, padL * 0.94 }, { ao = 0.68 })
    trim:addBox({ cx + padW * 0.48, floorY + 0.18, cz }, { 0.16, 0.18, padL * 0.94 }, { ao = 0.68 })

    -- Lit interior berth guidance strips on the cavern floor
    glow:addBox({ cx - padW * 0.36, floorY + 0.16, cz }, { 0.10, 0.06, padL * 0.82 })
    glow:addBox({ cx + padW * 0.36, floorY + 0.16, cz }, { 0.10, 0.06, padL * 0.82 })
    beacon:addBox({ cx, floorY + 0.16, cz + padL * 0.36 }, { padW * 0.60, 0.06, 0.12 })

    -- Overhead cavern gantry ribs bracing the ceiling
    local ceilY = cy + cave.cavernRy * 0.62
    for i = -1, 1 do
        local rz = cz + i * (padL * 0.32)
        trim:addBox({ cx, ceilY, rz }, { padW * 0.88, 0.22, 0.24 }, { ao = 0.66 })
        beacon:addBox({ cx, ceilY - 0.14, rz }, { padW * 0.42, 0.08, 0.10 })
    end

    -- Tunnel guide lamps leading from outer mouth down the carved tunnel into the cavern
    local steps = 5
    local rGuide = cave.tunnelR * 0.78
    for i = 0, steps do
        local u = i / steps
        local tz = cave.mouthZ + (cz - cave.mouthZ) * u
        local tx = cave.elbowX * math.sin(u * math.pi)
        -- Paired port & starboard tunnel runway lights
        glow:addBox({ tx - rGuide, cy - rGuide * 0.35, tz }, { 0.18, 0.14, 0.32 })
        glow:addBox({ tx + rGuide, cy - rGuide * 0.35, tz }, { 0.18, 0.14, 0.32 })
        if i == 0 or i == steps then
            beacon:addBox({ tx, cy + rGuide * 0.75, tz }, { 0.55, 0.14, 0.20 })
        end
    end
end

--- Add Pirate Den ("hideout") recessed blast-door mouth & scrap-built exterior surface modules.
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param cave AsteroidCaveGeom
---@param rng RNG
local function buildPirateDenKit(hull, glow, beacon, trim, cave, rng)
    local mz = cave.mouthZ
    local rM = cave.tunnelR * 1.18

    -- 1. Recessed blast-door frame & cracked-open armored leaves around the cave mouth
    trim:addTorus({ 0, 0, mz + 0.4 }, rM, 0.42, {
        minorRy = 0.38, ringSegs = 8, tubeSegs = 6, axis = "z", ao = 0.74,
    })
    -- Half-retracted armored blast door jaws (top/bottom) framing the entrance
    hull:addBeveledBox({ 0, rM * 0.92, mz + 0.2 }, { rM * 1.35, 0.62, 0.75 }, 0.12, { ao = 0.76 })
    hull:addBeveledBox({ 0, -rM * 0.92, mz + 0.2 }, { rM * 1.35, 0.62, 0.75 }, 0.12, { ao = 0.76 })
    beacon:addBox({ -rM * 1.05, 0.0, mz - 0.15 }, { 0.22, 1.35, 0.22 })
    beacon:addBox({  rM * 1.05, 0.0, mz - 0.15 }, { 0.22, 1.35, 0.22 })

    -- 2. Half-sunk armored command bunker perched above the cave mouth
    hull:addBeveledBox({ 0.4, 5.4, -4.6 }, { 3.6, 1.9, 3.2 }, 0.32, { ao = 0.78, pitch = 0.22 })
    trim:addHullRibs({ 0.4, 5.4, -4.6 }, { 3.7, 1.95, 2.8 }, 3, { axis = "z", ao = 0.70 })
    glow:addBox({ 0.4, 5.55, -6.22 }, { 1.85, 0.24, 0.12 })

    -- 3. Twin scrap-built gun batteries behind angled blast walls flanking the rock
    local flanks = { { -6.6, 1.2, -3.2, -0.45 }, { 6.5, -1.4, -2.8, 0.42 } }
    for _, f in ipairs(flanks) do
        hull:addPrism({ f[1], f[2], f[3] }, 1.4, { radiusA = 1.35, radiusB = 1.55, sides = 8, axis = "y", ao = 0.76 })
        trim:addBox({ f[1], f[2] + 0.55, f[3] - 1.15 }, { 2.2, 0.85, 0.32 }, { ao = 0.70, yaw = f[4] })
        glow:addBox({ f[1], f[2] + 0.75, f[3] - 1.32 }, { 0.9, 0.16, 0.10 }, { yaw = f[4] })
    end

    -- 4. Salvaged cargo containers & armor plating bolted to the flank rock
    trim:addBeveledBox({ -5.8, -3.6, 2.6 }, { 2.8, 1.4, 1.5 }, 0.18, { ao = 0.74, yaw = 0.52, roll = -0.18 })
    hull:addBeveledBox({  5.6,  3.8, 2.4 }, { 2.6, 1.3, 1.6 }, 0.18, { ao = 0.76, yaw = -0.48, roll = 0.15 })

    -- 5. Jagged smuggler antenna needles with dim crimson strobes
    for i = 1, 4 do
        local ang = (i - 1) * 1.55 + rng:getUniformRange(0.15, 0.55)
        local rx, rz = math.cos(ang) * 5.8, math.sin(ang) * 5.2
        local h = rng:getUniformRange(2.4, 4.2)
        trim:addStrut({ rx, 4.4, rz }, { rx * 1.12, 4.4 + h, rz * 1.12 }, 0.11, { sides = 5, ao = 0.68 })
        beacon:addBox({ rx * 1.12, 4.4 + h + 0.15, rz * 1.12 }, { 0.22, 0.22, 0.22 })
    end
end

--- Add Industrial Mining Outpost ("miningOutpost") headframe, smelter, hoppers, pipes & radar.
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param cave AsteroidCaveGeom
---@param parts AsteroidRawPart[]
local function buildMiningOutpostKit(hull, glow, beacon, trim, cave, parts)
    local mz = cave.mouthZ
    local rM = cave.tunnelR * 1.24

    -- 1. Heavy industrial headframe straddling the cave mouth
    trim:addStrut({ -rM, -rM, mz }, { -rM, rM * 1.25, mz }, 0.28, { sides = 6, ao = 0.74 })
    trim:addStrut({  rM, -rM, mz }, {  rM, rM * 1.25, mz }, 0.28, { sides = 6, ao = 0.74 })
    trim:addStrut({ -rM * 1.1, rM * 1.25, mz }, { rM * 1.1, rM * 1.25, mz }, 0.30, { sides = 6, ao = 0.74 })
    trim:addStrut({ -rM * 1.1, -rM, mz }, { rM * 1.1, -rM, mz }, 0.26, { sides = 6, ao = 0.74 })
    -- Approach floodlight masts on the headframe corners
    beacon:addBox({ -rM, rM * 1.28, mz - 0.18 }, { 0.38, 0.32, 0.24 })
    beacon:addBox({  rM, rM * 1.28, mz - 0.18 }, { 0.38, 0.32, 0.24 })
    glow:addBox({ 0, rM * 1.25, mz - 0.22 }, { rM * 1.35, 0.18, 0.14 })

    -- 2. External ore smelter block + radiator fins bolted to starboard flank
    hull:addBeveledBox({ 6.4, 1.4, -0.8 }, { 3.2, 2.4, 3.8 }, 0.28, { ao = 0.80 })
    for i = -1, 1 do
        trim:addBox({ 6.4 + i * 0.9, 3.2, -0.8 }, { 0.16, 1.8, 3.2 }, { ao = 0.72 })
    end
    glow:addBox({ 8.05, 1.4, -0.8 }, { 0.14, 1.1, 2.2 })

    -- 3. Ore hoppers, storage tanks & piping diving straight into the asteroid rock (port flank)
    hull:addPrism({ -6.4, 0.8, -1.2 }, 3.8, { radiusA = 1.45, radiusB = 1.25, sides = 8, axis = "y", ao = 0.80 })
    hull:addPrism({ -6.2, 0.5,  2.2 }, 3.2, { radiusA = 1.20, radiusB = 1.20, sides = 8, axis = "y", ao = 0.78 })
    trim:addStrut({ -6.4, 2.2, -1.2 }, { -3.2, 1.8, -1.0 }, 0.32, { sides = 6, ao = 0.72 })
    trim:addStrut({ -6.2, 1.6,  2.2 }, { -3.4, 1.2,  1.8 }, 0.28, { sides = 6, ao = 0.72 })

    -- 4. Exhaust collar & glowing skylight vent rim on top of the asteroid
    if cave.hasShaft then
        trim:addTorus({ cave.cavernX, 6.8, cave.cavernZ }, 1.65, 0.30, {
            minorRy = 0.26, ringSegs = 10, tubeSegs = 6, axis = "y", ao = 0.74,
        })
        glow:addTorus({ cave.cavernX, 6.85, cave.cavernZ }, 1.35, 0.10, {
            minorRy = 0.10, ringSegs = 10, tubeSegs = 4, axis = "y",
        })
    end

    -- 5. Rotating industrial radar mast on the aft dorsal ridge (animated by StationMotionSystem)
    trim:addStrut({ 0.0, 5.2, 4.2 }, { 0.0, 8.6, 4.2 }, 0.20, { sides = 6, ao = 0.74 })
    local dishTrim = MeshBuilder.new()
    local dishBeacon = MeshBuilder.new()
    dishTrim:addBox({ 0, 0, 0 }, { 2.8, 0.32, 0.22 }, { ao = 0.76 })
    dishBeacon:addBox({ -1.35, 0, 0 }, { 0.18, 0.18, 0.18 })
    dishBeacon:addBox({  1.35, 0, 0 }, { 0.18, 0.18, 0.18 })
    parts[#parts + 1] = {
        trim   = dishTrim:getMesh(),
        beacon = dishBeacon:getMesh(),
        pivot  = Vec3f(0.0, 8.8, 4.2),
        axis   = Vec3f(0, 1, 0),
        sign   = 1,
        phase  = 0.0,
        rate   = 0.55,
    }
end

---@class (exact) AsteroidBaseModelResult
---@field mesh Mesh
---@field meshes MeshWithMaterial[]
---@field archetype string
---@field parts { meshes: MeshWithMaterial[], pivot: Vec3f, axis: Vec3f, sign: number, phase: number, rate: number }[]
---@field cave AsteroidCaveGeom

--- Assemble interior structures, surface kits, materials, and animated parts
--- around a finished carved rock mesh.
---@param rockMesh Mesh
---@param cave AsteroidCaveGeom
---@param archetype string "hideout"|"miningOutpost"
---@param rng RNG
---@param config { material?: MaterialInstance, paintColor?: number[] }
---@return AsteroidBaseModelResult
local function assembleAsteroidBase(rockMesh, cave, archetype, rng, config)
    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local beacon = (MeshBuilder.newBeacon or MeshBuilder.new)()
    ---@type AsteroidRawPart[]
    local rawParts = {}

    buildCaveInterior(hull, glow, beacon, trim, cave)
    if archetype == "miningOutpost" then
        buildMiningOutpostKit(hull, glow, beacon, trim, cave, rawParts)
    else
        buildPirateDenKit(hull, glow, beacon, trim, cave, rng)
    end

    local pal = PALETTES[archetype]
    local rockMat = Materials.Asteroid:instance()
    local rockParams = rockMat:params() --[[@as { tintSeed: number }]]
    rockParams.tintSeed = (cave.seed % 100.0) / 100.0
    rockMat:commit()

    local hullMesh = hull:getMesh()
    local hullMat = config.material or MeshBuilder.metalMaterial(
        config.paintColor or pal.paint, { 0.22, 3.2, 0.4, 0.0 }, pal.hullTex)
    local trimMat = MeshBuilder.trimMaterial(pal.trimTex)
    local glowMat = MeshBuilder.emissiveMaterial(pal.glow[1], pal.glow[2], pal.glow[3])
    local beaconMat = MeshBuilder.beaconMaterial(pal.beacon[1], pal.beacon[2], pal.beacon[3])

    local meshes = MeshBuilder.assemble({
        { mesh = rockMesh, material = rockMat },
        { mesh = hullMesh, material = hullMat },
        { mesh = trim,     material = trimMat },
        { mesh = glow,     material = glowMat },
        { mesh = beacon,   material = beaconMat },
    })

    ---@type { meshes: MeshWithMaterial[], pivot: Vec3f, axis: Vec3f, sign: number, phase: number, rate: number }[]
    local parts = {}
    for _, rp in ipairs(rawParts) do
        ---@type { mesh: Mesh|MeshBuilder, material: MaterialInstance }[]
        local partEntries = {}
        if rp.hull then partEntries[#partEntries + 1] = { mesh = rp.hull, material = hullMat } end
        if rp.trim then partEntries[#partEntries + 1] = { mesh = rp.trim, material = trimMat } end
        if rp.glow then partEntries[#partEntries + 1] = { mesh = rp.glow, material = glowMat } end
        if rp.beacon then partEntries[#partEntries + 1] = { mesh = rp.beacon, material = beaconMat } end
        local pMeshes = MeshBuilder.assemble(partEntries)
        if #pMeshes > 0 then
            parts[#parts + 1] = {
                meshes = pMeshes,
                pivot  = rp.pivot,
                axis   = rp.axis,
                sign   = rp.sign,
                phase  = rp.phase,
                rate   = rp.rate,
            }
        end
    end

    return {
        mesh      = rockMesh,
        meshes    = meshes,
        archetype = archetype,
        parts     = parts,
        cave      = cave,
    }
end

---@class (exact) AsteroidBaseModelJob
---@field __index AsteroidBaseModelJob
---@field result AsteroidBaseModelResult|nil
---@field _rockMesh Mesh|nil
---@field _density Tex3D|nil
---@field _cave AsteroidCaveGeom
---@field _archetype string
---@field _rng RNG
---@field _config { material?: MaterialInstance, paintColor?: number[] }
---@field _bakeJob MeshBakeJob|nil
local AsteroidBaseModelJob = {}
AsteroidBaseModelJob.__index = AsteroidBaseModelJob

function AsteroidBaseModelJob:_finalizeAssembly()
    if self.result then
        return
    end
    local rockMesh = self._rockMesh
    if rockMesh then
        rockMesh:scaleUniform(ROCK_SCALE)
        self.result = assembleAsteroidBase(rockMesh, self._cave, self._archetype, self._rng, self._config)
    end
    self._rockMesh = nil
    self._density = nil
    self._bakeJob = nil
end

--- Advance carved-rock SDF occlusion baking by up to `budget` seconds of
--- estimated GPU work without blocking. Returns `true` once `self.result` is ready.
---@param budget? number
---@return boolean
function AsteroidBaseModelJob:step(budget)
    if self.result then
        return true
    end
    local job = self._bakeJob
    if not job or job:step(budget or 0.004) then
        self:_finalizeAssembly()
        return true
    end
    return false
end

---@return number
function AsteroidBaseModelJob:progress()
    if self.result then
        return 1.0
    end
    local job = self._bakeJob
    return job and (job:progress() * 0.95) or 0.0
end

--- Finish any remaining occlusion baking synchronously and return the model bundle.
---@return AsteroidBaseModelResult
function AsteroidBaseModelJob:finish()
    if not self.result then
        local job = self._bakeJob
        if job then
            job:finish()
        end
        self:_finalizeAssembly()
    end
    return assert(self.result, "AsteroidBaseModelJob:finish produced no result")
end

--- Start a non-blocking carved-cave asteroid base generation job.
---@param seed GameSeed
---@param archetype string "hideout"|"miningOutpost"
---@param config { material?: MaterialInstance, paintColor?: number[] }|nil { material?, paintColor? }
---@return AsteroidBaseModelJob
function AsteroidBaseModels.generateJob(seed, archetype, config)
    local resolvedConfig = config or {}
    local resolvedArchetype = (archetype == "miningOutpost") and "miningOutpost" or "hideout"
    local rng = RNG.Create(seed or 1)
    local rockMesh, density, cave = buildCarvedRockUnbaked(rng, resolvedArchetype)
    local bakeJob = rockMesh:occlusionJob(density, 0.12)
    return setmetatable({
        result     = nil,
        _rockMesh  = rockMesh,
        _density   = density,
        _cave      = cave,
        _archetype = resolvedArchetype,
        _rng       = rng,
        _config    = resolvedConfig,
        _bakeJob   = bakeJob,
    }, AsteroidBaseModelJob)
end

--- Generate a carved-cave asteroid base model bundle matching StationModels.generate's return shape.
---@param seed GameSeed
---@param archetype string "hideout"|"miningOutpost"
---@param config { material?: MaterialInstance, paintColor?: number[] }|nil { material?, paintColor? }
---@return AsteroidBaseModelResult
function AsteroidBaseModels.generate(seed, archetype, config)
    local resolvedConfig = config or {}
    local resolvedArchetype = (archetype == "miningOutpost") and "miningOutpost" or "hideout"
    local rng = RNG.Create(seed or 1)

    local rockMesh, cave = buildCarvedRock(rng, resolvedArchetype)
    return assembleAsteroidBase(rockMesh, cave, resolvedArchetype, rng, resolvedConfig)
end

return AsteroidBaseModels
