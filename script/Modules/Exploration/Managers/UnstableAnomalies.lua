local ffi = require("ffi")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local SceneDepth = require("Render.SceneDepth")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local ShipVoice = require("Shared.Audio.ShipVoice")
local Primitive = require("Shared.Gen.Primitive")
local Copy = require("Shared.Copy")

--- Unstable Anomalies (Wormholes): temporary deep-space shortcuts linking
--- distant star systems (often bridging Secure/Guarded <-> Contested/Lawless).
---
--- Heard from far off as a signal that swells and fades (Config.game.
--- anomalies); charted by scanning it (Modules/Sensors/SignalTracker), or by
--- coming right up to it, or from reverse-engineered data leads. Analysed
--- (scanned again from close), it reads its stability, the risk of going
--- through, and what is on the far side. Rendered as a black hole with a
--- swirling accretion disk (shader/fragment/effect/blackhole_draw.glsl), and traversable by approaching within `transitRange` and pressing
--- Jump (or "Enter Anomaly" in Overview).
--- A wormhole to another system that collapses after a while.
---@class (exact) UnstableAnomaly
---@field id integer its pair id
---@field pairId integer the backing galaxy wormhole pair id
---@field isSideA boolean true when materialized in pair.sysA, false for pair.sysB
---@field key string "sysId:pairId", the persisted state's key
---@field seed GameSeed
---@field position { x: number, y: number, z: number }
---@field destId integer the system it leads to
---@field destName string
---@field destHostilityName string
---@field remaining number seconds until it collapses
---@field discovered boolean
---@field analysed boolean|nil scanned for its stability and far side
---@field collapsed boolean
---@field anchorEntity Entity|nil
---@field anchorBody RigidBody|nil
---@field visualEntity Entity|nil

---@class (exact) WormholePair
---@field id integer unique pair identifier
---@field sysA integer first linked system id
---@field sysB integer second linked system id
---@field seedA integer deterministic placement/signal seed for sysA endpoint
---@field seedB integer deterministic placement/signal seed for sysB endpoint
---@field remaining number shared seconds remaining until collapse
---@field discoveredA boolean whether sysA endpoint has been discovered
---@field discoveredB boolean whether sysB endpoint has been discovered
---@field analysedA boolean whether sysA endpoint has been analysed
---@field analysedB boolean whether sysB endpoint has been analysed
---@field collapsed boolean whether the pair has collapsed
---@field respawnRemaining number|nil seconds left after collapse before pruning and replacement

---@class (exact) UnstableAnomalyPersisted
---@field discovered boolean
---@field analysed boolean
---@field remaining number
---@field collapsed boolean

---@class (exact) UnstableAnomaliesSave
---@field version integer
---@field epoch integer
---@field nextId integer
---@field lastSimTime number|nil
---@field pairs WormholePair[]

---@class (exact) UnstableAnomalyMapEntry
---@field entity Entity
---@field position { x: number, y: number, z: number }
---@field label string
---@field color number[]
---@field anomaly boolean
---@field discovered boolean|nil
---@field signature boolean|nil
---@field resourceZone boolean|nil
---@field loudness number|nil
---@field offset { x: number, y: number, z: number }|nil
---@field uncertainty number|nil
---@field trackKey string|nil

---@class (exact) UnstableAnomalies
---@field anomalies UnstableAnomaly[] anomalies in the current star system
---@field pairs WormholePair[] galaxy-wide wormhole pairs
---@field persisted table<string, UnstableAnomalyPersisted> persisted discovery/stability state keyed by "sysId:id"
---@field epoch integer
---@field nextId integer
---@field lastSimTime number|nil
---@field currentSystemId integer|nil
---@field clock number
---@field scanTimer number
---@field IDENTIFY_RANGE number
---@field transitRisk fun(anom: UnstableAnomaly): number
local UnstableAnomalies = {
    anomalies = {},
    pairs = {},
    persisted = {},
    epoch = 0,
    nextId = 1,
    lastSimTime = nil,
    currentSystemId = nil,
    clock = 0,
    scanTimer = 0,
}

local Units = require("Shared.Units")
local DETECT_RANGE   = Units.au(2.5) -- passive signature range
local IDENTIFY_RANGE = 2.8e5   -- ~2.8M km auto-discovery range
local STREAM_RANGE   = 2.0e5   -- drawn (the black hole) within this distance
local TRANSIT_RANGE  = 1.2     -- 12 km approach range to enter wormhole
local BASE_LIFETIME  = 1800    -- 30 min game time before collapse

UnstableAnomalies.IDENTIFY_RANGE = IDENTIFY_RANGE

---@type Mesh
local quadMesh
---@type Shader
local quadShader
---@type ShaderBlockType<DrawBlockData>
local QuadDrawBlock
---@type Mesh
local beamMesh

---@param sysId integer|nil
---@param id integer|nil
---@return string
local function anomKey(sysId, id)
    return string.format("%d:%d", sysId or 1, id or 1)
end

---@param sysA integer
---@param sysB integer
---@return string
local function pairEdgeKey(sysA, sysB)
    if sysA > sysB then sysA, sysB = sysB, sysA end
    return string.format("%d:%d", sysA, sysB)
end

---@param hA integer
---@param hB integer
---@return boolean
local function isOppositeTier(hA, hB)
    return (hA <= 2 and hB >= 3) or (hA >= 3 and hB <= 2)
end

---@param sys GalaxySystem|nil
---@param totalSystems integer
---@return integer
local function targetDegree(sys, totalSystems)
    local h = sys and sys.hostility or 1
    local want = h >= 3 and 2 or 1
    return math.min(want, math.max(0, totalSystems - 1))
end

---@param list integer[]
---@param rng RNG
local function shuffleInts(list, rng)
    for i = #list, 2, -1 do
        local j = rng:getInt(1, i)
        list[i], list[j] = list[j], list[i]
    end
end

---@param seed GameSeed|nil
---@return integer
local function seedNumber(seed)
    if seed == nil then return 42 end
    if type(seed) == "number" then
        return math.floor(math.abs(seed) % 2147483647)
    end
    local n = tonumber(seed % 2147483647)
    return n and math.floor(n) or 42
end

---@param a Position|{ x: number, y: number, z: number }
---@param b Position|{ x: number, y: number, z: number }
---@return number
local function distance3(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function ensureShaders()
    if not quadMesh then
        quadMesh = Primitive.Billboard(-1, -1, 1, 1)
        quadShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        QuadDrawBlock = quadShader:blockType("DrawBlock")
    end
    if not beamMesh then
        beamMesh = Primitive.Billboard(-1, 0, 1, 1)
    end
end

---@param pass RenderPass
---@param eye Position
---@param wx number
---@param wy number
---@param wz number
---@param r number
---@param g number
---@param b number
---@param alpha number
---@param size number
local function drawBillboard(pass, eye, wx, wy, wz, r, g, b, alpha, size)
    local m = Matrix.Translation(wx - eye.x, wy - eye.y, wz - eye.z)
    local d = pass:alloc(QuadDrawBlock)
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, alpha
    u[4] = size
    pass:drawMesh(quadMesh)
end

--- The black hole: one ray-traced billboard in the alpha pass (its shadow
--- hides what is behind it), and a soft glow in the additive pass that keeps
--- it a point of light from far off.
---@type Shader
local holeShader
---@type ShaderBlockType<DrawBlockData>
local HoleDrawBlock
---@type PipelineState
local HOLE_PIPELINE
local HOLE_SIZE = 1.6   -- the disk's outer radius (game units); the shadow is about a ninth of it

local function ensureHoleShader()
    if not holeShader then
        holeShader = Cache.Shader("billboard/explosion_draw", "effect/blackhole_draw")
        HoleDrawBlock = holeShader:blockType("DrawBlock")
        HOLE_PIPELINE = { blend = BlendMode.Alpha, cull = CullFace.None, depthTest = false, depthWrite = false }
    end
end

--- The disk's tilt, from the seed: mostly edge-on to the system's plane, so
--- the far side arches over the shadow as ships come in.
---@param seed GameSeed|ffi.cdata* (a uint64 cdata seed: tonumber before float maths)
---@return number, number, number
local function diskNormal(seed)
    local a = tonumber(seed % 360) * math.pi / 180
    local tilt = 0.15 + tonumber((seed / 7) % 30) / 100
    local x, y, z = math.sin(tilt) * math.cos(a), math.cos(tilt), math.sin(tilt) * math.sin(a)
    return x, y, z
end

---@param anom UnstableAnomaly
---@return fun(_entity: Entity, blendMode: integer)
local function makeHoleRenderer(anom)
    return function(_entity, blendMode)
        if anom.collapsed then return end
        if blendMode ~= BlendMode.Alpha and blendMode ~= BlendMode.Additive then return end
        ensureShaders()
        local eye = CameraManager:getEye()
        local pass = Renderer:currentPass()
        local t = UnstableAnomalies.clock
        local stab = math.max(0.25, anom.remaining / BASE_LIFETIME)
        local x, y, z = anom.position.x, anom.position.y, anom.position.z

        if blendMode == BlendMode.Alpha then
            ensureHoleShader()
            local camUp = Vec3f(0, 1, 0)
            local cam = CameraManager:getActiveCameraEntity()
            local ct = cam and cam:get(PhysicsComponents.Transform)
            if ct then camUp = ct:getRot():getUp() end
            pass:setPipeline(Pipelines.get(holeShader, HOLE_PIPELINE))
            SceneDepth.bind(pass, 0)
            local d = pass:alloc(HoleDrawBlock)
            local m = d.mWorld
            m[0], m[5], m[10], m[15] = 1, 1, 1, 1
            local u = d.drawUser
            u[0], u[1], u[2] = t, tonumber(anom.seed % 997), stab        -- time, seed, strength
            u[4], u[5], u[6], u[7] = x - eye.x, y - eye.y, z - eye.z, HOLE_SIZE -- origin, size
            u[8], u[9], u[10] = camUp.x, camUp.y, camUp.z                  -- camera up
            u[12], u[13], u[14] = diskNormal(anom.seed)                    -- disk normal
            pass:drawMesh(quadMesh)
        elseif blendMode == BlendMode.Additive then
            -- A faint warm glow round it, seen from far off
            pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
            drawBillboard(pass, eye, x, y, z, 1.0, 0.86, 0.68, 0.22 * stab, HOLE_SIZE * 0.9)
        end
    end
end

function UnstableAnomalies:reset()
    self:clear()
    self.pairs = {}
    self.persisted = {}
    self.epoch = 0
    self.nextId = 1
    self.lastSimTime = nil
    self.currentSystemId = nil
    self.clock = 0
    self.scanTimer = 0
end

function UnstableAnomalies:clear()
    for _, a in ipairs(self.anomalies) do
        if a.visualEntity and a.visualEntity:isValid() then
            Registry:destroyEntity(a.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        if a.anchorEntity then
            if a.anchorEntity:isValid() then
                Registry:destroyEntity(a.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
        end
        a.visualEntity, a.anchorEntity, a.anchorBody = nil, nil, nil
    end
    self.anomalies = {}
end

---@param pairId integer
---@return WormholePair|nil
function UnstableAnomalies:findPair(pairId)
    for _, p in ipairs(self.pairs) do
        if p.id == pairId then return p end
    end
    return nil
end

---@param pair WormholePair
function UnstableAnomalies:syncPairPersisted(pair)
    self.persisted[anomKey(pair.sysA, pair.id)] = {
        discovered = pair.discoveredA == true,
        analysed = pair.analysedA == true,
        remaining = pair.remaining,
        collapsed = pair.collapsed == true,
    }
    self.persisted[anomKey(pair.sysB, pair.id)] = {
        discovered = pair.discoveredB == true,
        analysed = pair.analysedB == true,
        remaining = pair.remaining,
        collapsed = pair.collapsed == true,
    }
end

---@param anom UnstableAnomaly
function UnstableAnomalies:syncPersisted(anom)
    local pair = self:findPair(anom.pairId)
    if pair then
        if anom.isSideA then
            pair.discoveredA = anom.discovered == true
            pair.analysedA = anom.analysed == true
        else
            pair.discoveredB = anom.discovered == true
            pair.analysedB = anom.analysed == true
        end
        pair.remaining = anom.remaining
        pair.collapsed = anom.collapsed == true
        self:syncPairPersisted(pair)
    else
        self.persisted[anom.key] = {
            discovered = anom.discovered,
            analysed = anom.analysed == true,
            remaining = anom.remaining,
            collapsed = anom.collapsed,
        }
    end
end

--- How loud its signal is now, 0..1: it swells and fades on a cycle of its
--- own (Config.game.anomalies), loud for a share of it.
---@param anom UnstableAnomaly
---@return number
function UnstableAnomalies:loudnessOf(anom)
    local c = Config.game.anomalies
    -- tonumber: the seed may be uint64 cdata, whose % and / stay integer cdata
    local seed = anom.seed or 0
    local period = c.period + tonumber(seed % 997) / 997 * c.periodSpread
    local phase = tonumber(seed % 101) / 101
    local x = math.sin(2 * math.pi * (self.clock / period + phase))
    -- x is above this for `loudShare` of the cycle
    local edge = math.cos(math.pi * c.loudShare)
    local swell = math.max(0, math.min(1, (x - edge) / math.max(1e-3, 1 - edge) * 2))
    return c.quietLoudness + (1 - c.quietLoudness) * swell
end

--- The risk, 0..1, of a rough transit through it now.
---@param anom UnstableAnomaly
---@return number
function UnstableAnomalies.transitRisk(anom)
    local c = Config.game.anomalies
    return c.maxRisk * math.max(0, math.min(1, 1 - anom.remaining / c.riskBelow))
end

--- Analysed: its stability, the risk of going through, and the far side.
---@param anom UnstableAnomaly
---@param game Meridian
---@return string[]
function UnstableAnomalies:analyse(anom, game)
    anom.analysed = true
    self:syncPersisted(anom)
    local lines = {
        "leads to: " .. anom.destName,
        "far side: " .. anom.destHostilityName .. " space",
        string.format("stable for: %d:%02d", math.floor(anom.remaining / 60), math.floor(anom.remaining % 60)),
        string.format("transit risk: %d%%", math.floor(UnstableAnomalies.transitRisk(anom) * 100 + 0.5)),
    }
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local jumps = game and game.galaxy and BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, anom.destId)
    if jumps and jumps > 1 then
        lines[#lines + 1] = "shortcut: saves " .. Copy.plural(jumps - 1, "jump")
    elseif jumps then
        lines[#lines + 1] = "shortcut: next door (1 jump by gate)"
    end
    return lines
end

---@param anom UnstableAnomaly|nil
---@param game Meridian|nil
---@param silent boolean|nil
function UnstableAnomalies:discover(anom, game, silent)
    if not anom or anom.discovered or anom.collapsed then return end
    anom.discovered = true
    require("Modules.Progression.Academy"):note("anomaly")
    if game and game.currentSystemId then
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordAnomaly(game.currentSystemId, anom, game)
    end
    self:syncPersisted(anom)
    if not silent and game then
        FeedbackCue.emit("discovery_anomaly")
        ShipVoice.play("anomaly_detected", { skipCue = true })
        require("Modules.Progression.ProfessionTracks"):addXp("explorer", 25, game)
        game:notify(string.format("An unstable anomaly: it leads to %s (%s space), until it collapses.",
            anom.destName, anom.destHostilityName), { 0.68, 0.50, 1.00 })
    end
end

--- Reveal the first undiscovered anomaly in this system (e.g. from Reverse Engineering data).
---@param game Meridian|nil
function UnstableAnomalies:revealOne(game)
    for _, a in ipairs(self.anomalies) do
        if not a.discovered and not a.collapsed then
            self:discover(a, game, true)
            return a
        end
    end
    return nil
end

--- Materialize one active endpoint of `pair` in `game.currentSystemId`.
---@param game Meridian
---@param pair WormholePair
---@return UnstableAnomaly|nil
function UnstableAnomalies:materializePair(game, pair)
    if pair.collapsed then return nil end
    local sysId = self.currentSystemId or game.currentSystemId or 1
    local isSideA = (pair.sysA == sysId)
    if not isSideA and pair.sysB ~= sysId then return nil end

    for _, existing in ipairs(self.anomalies) do
        if existing.pairId == pair.id and not existing.collapsed then
            return existing
        end
    end

    local systems = game.galaxy and game.galaxy.systems or {}
    local destId = isSideA and pair.sysB or pair.sysA
    local destSys = systems[destId]
    if not destSys then return nil end

    ---@type table<integer, { name: string }>
    local levels = Config.game.hostility.levels
    local destLevel = levels[destSys.hostility or 1] or levels[1]
    local seed = isSideA and pair.seedA or pair.seedB
    local rng = RNG.Create(seed)
    local AU = Units.au(1)
    local r = AU * (1.4 + rng:getUniform() * 3.8)
    local ang = rng:getUniform() * math.pi * 2
    local y = (rng:getUniform() * 2 - 1) * AU * 0.14
    local pos = StarHazard.keepOut(game, { x = math.cos(ang) * r, y = y, z = math.sin(ang) * r })
    local key = anomKey(sysId, pair.id)

    local entity = PhysicalEntity("UnstableAnomaly", seed, PhysicsComponents.RigidBody())
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setCollidable(false)
    rb:setPos(Position(pos.x, pos.y, pos.z))
    rb:setScale(0.35)
    entity:get(PhysicsComponents.RigidBody):setRigidBody(rb)
    local tr = entity:get(PhysicsComponents.Transform)
    if tr then
        tr:setPos(Position(pos.x, pos.y, pos.z))
        tr:setScale(0.35)
    end

    ---@type UnstableAnomaly
    local anom = {
        id = pair.id,
        pairId = pair.id,
        isSideA = isSideA,
        key = key,
        seed = seed,
        position = pos,
        destId = destId,
        destName = destSys.name or ("System " .. destId),
        destHostilityName = destLevel.name or "Unknown",
        remaining = pair.remaining,
        discovered = isSideA and pair.discoveredA == true or pair.discoveredB == true,
        analysed = isSideA and pair.analysedA == true or pair.analysedB == true,
        collapsed = false,
        anchorEntity = entity,
        anchorBody = rb,
        visualEntity = nil,
    }
    self.anomalies[#self.anomalies + 1] = anom
    self:syncPairPersisted(pair)
    return anom
end

--- Populate galaxy-wide wormhole pairs so every system has at least one active
--- link (up to 2 in Contested/Lawless), preferring opposite security tiers and
--- forbidding duplicate `(sysA, sysB)` edges within an epoch.
---@param game Meridian
---@return WormholePair[]
function UnstableAnomalies:spawnReplacementPairs(game)
    ---@type WormholePair[]
    local spawned = {}
    local systems = game and game.galaxy and game.galaxy.systems or nil
    if not systems or #systems < 2 then return spawned end

    local n = #systems
    ---@type table<integer, integer>
    local degree = {}
    ---@type table<string, boolean>
    local activeEdges = {}
    for id = 1, n do degree[id] = 0 end

    for _, p in ipairs(self.pairs) do
        if not p.collapsed and p.sysA ~= p.sysB and systems[p.sysA] and systems[p.sysB] then
            degree[p.sysA] = (degree[p.sysA] or 0) + 1
            degree[p.sysB] = (degree[p.sysB] or 0) + 1
            activeEdges[pairEdgeKey(p.sysA, p.sysB)] = true
        end
    end

    local rngSeed = (seedNumber(game.seed) + 773191 + self.epoch * 7919 + self.nextId * 4993) % 2147483647
    local rng = RNG.Create(rngSeed)

    ---@param sysA integer
    ---@return integer|nil
    local function pickPartner(sysA)
        local hA = systems[sysA].hostility or 1
        ---@type integer[]
        local oppZero, oppUnder, oppAny = {}, {}, {}
        ---@type integer[]
        local sameZero, sameUnder, sameAny = {}, {}, {}
        local oppMinDeg, sameMinDeg = math.huge, math.huge

        for sysB = 1, n do
            if sysB ~= sysA and not activeEdges[pairEdgeKey(sysA, sysB)] then
                local hB = systems[sysB].hostility or 1
                local degB = degree[sysB] or 0
                local tgtB = targetDegree(systems[sysB], n)
                if isOppositeTier(hA, hB) then
                    if degB == 0 then
                        oppZero[#oppZero + 1] = sysB
                    elseif degB < tgtB then
                        oppUnder[#oppUnder + 1] = sysB
                    end
                    if degB < oppMinDeg then
                        oppMinDeg = degB
                        oppAny = { sysB }
                    elseif degB == oppMinDeg then
                        oppAny[#oppAny + 1] = sysB
                    end
                else
                    if degB == 0 then
                        sameZero[#sameZero + 1] = sysB
                    elseif degB < tgtB then
                        sameUnder[#sameUnder + 1] = sysB
                    end
                    if degB < sameMinDeg then
                        sameMinDeg = degB
                        sameAny = { sysB }
                    elseif degB == sameMinDeg then
                        sameAny[#sameAny + 1] = sysB
                    end
                end
            end
        end

        local pool = (#oppZero > 0 and oppZero)
            or (#oppUnder > 0 and oppUnder)
            or (#oppAny > 0 and oppAny)
            or (#sameZero > 0 and sameZero)
            or (#sameUnder > 0 and sameUnder)
            or (#sameAny > 0 and sameAny)
            or nil
        if not pool or #pool == 0 then return nil end
        return pool[rng:getInt(1, #pool)]
    end

    ---@param sysA integer
    ---@param sysB integer
    local function addPair(sysA, sysB)
        local id = self.nextId
        self.nextId = id + 1
        ---@type WormholePair
        local pair = {
            id = id,
            sysA = sysA,
            sysB = sysB,
            seedA = rng:getInt(1, 2147483646),
            seedB = rng:getInt(1, 2147483646),
            remaining = BASE_LIFETIME,
            discoveredA = false,
            discoveredB = false,
            analysedA = false,
            analysedB = false,
            collapsed = false,
            respawnRemaining = nil,
        }
        self.pairs[#self.pairs + 1] = pair
        spawned[#spawned + 1] = pair
        degree[sysA] = (degree[sysA] or 0) + 1
        degree[sysB] = (degree[sysB] or 0) + 1
        activeEdges[pairEdgeKey(sysA, sysB)] = true
        self:syncPairPersisted(pair)
    end

    -- Phase 1: guarantee every system has at least one active wormhole pair
    ---@type integer[]
    local orphans = {}
    for id = 1, n do
        if degree[id] == 0 then orphans[#orphans + 1] = id end
    end
    shuffleInts(orphans, rng)
    for _, sysA in ipairs(orphans) do
        if degree[sysA] == 0 then
            local sysB = pickPartner(sysA)
            if sysB then addPair(sysA, sysB) end
        end
    end

    -- Phase 2: fill Contested/Lawless systems up to their target degree (2)
    ---@type integer[]
    local under = {}
    for id = 1, n do
        if degree[id] < targetDegree(systems[id], n) then
            under[#under + 1] = id
        end
    end
    shuffleInts(under, rng)
    for _, sysA in ipairs(under) do
        local tgt = targetDegree(systems[sysA], n)
        while degree[sysA] < tgt do
            local sysB = pickPartner(sysA)
            if not sysB then break end
            addPair(sysA, sysB)
        end
    end

    return spawned
end

--- Advance all galaxy wormhole pair timers globally via `game.simTime` (with `dt`
--- fallback), collapsing expired pairs, destroying their anchors, and pruning &
--- replacing pairs whose respawn cooldown has elapsed.
---@param game Meridian
---@param dt number
---@param materializeNew boolean
function UnstableAnomalies:advancePairs(game, dt, materializeNew)
    local now = game.simTime
    local elapsed = dt or 0
    if now ~= nil then
        if self.lastSimTime ~= nil and now > self.lastSimTime then
            elapsed = now - self.lastSimTime
        end
        self.lastSimTime = now
    end
    if elapsed < 0 then elapsed = 0 end

    -- Sync any direct external mutation on materialized anomalies back to their pair
    ---@type table<integer, UnstableAnomaly>
    local matByPair = {}
    for _, a in ipairs(self.anomalies) do
        if not a.collapsed then
            matByPair[a.pairId] = a
            local pair = self:findPair(a.pairId)
            if pair and not pair.collapsed and a.remaining ~= pair.remaining then
                pair.remaining = a.remaining
            end
        end
    end

    local cooldown = Config.game.anomalies.respawnCooldown
    local prunedAny = false
    ---@type WormholePair[]
    local kept = {}

    for _, pair in ipairs(self.pairs) do
        local mat = matByPair[pair.id]
        if not pair.collapsed then
            pair.remaining = pair.remaining - elapsed
            if pair.remaining <= 0 then
                local overage = -pair.remaining
                pair.remaining = 0
                pair.collapsed = true
                pair.respawnRemaining = math.max(0, cooldown - overage)
                if mat then
                    mat.remaining = 0
                    mat.collapsed = true
                    if mat.visualEntity and mat.visualEntity:isValid() then
                        Registry:destroyEntity(mat.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                    end
                    if mat.anchorEntity and mat.anchorEntity:isValid() then
                        Registry:destroyEntity(mat.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                    end
                    mat.visualEntity, mat.anchorEntity, mat.anchorBody = nil, nil, nil
                    local trackKey = "anomaly:" .. mat.key
                    SignalTracker.tracks[trackKey] = nil
                    if SignalTracker.selected == trackKey then
                        SignalTracker.selected = nil
                        SignalTracker.scanning = false
                    end
                    if mat.discovered then
                        game:alert("ANOMALY", Copy.anomalyDestinationLabel(mat.destName) .. " has collapsed.",
                            { 0.75, 0.55, 0.95 })
                        ShipVoice.play("anomaly_collapsed")
                    end
                end
                self:syncPairPersisted(pair)
            elseif mat then
                mat.remaining = pair.remaining
            end
        else
            pair.respawnRemaining = (pair.respawnRemaining or cooldown) - elapsed
        end

        if pair.collapsed and (pair.respawnRemaining or 0) <= 0 then
            prunedAny = true
            self.persisted[anomKey(pair.sysA, pair.id)] = nil
            self.persisted[anomKey(pair.sysB, pair.id)] = nil
        else
            kept[#kept + 1] = pair
        end
    end

    self.pairs = kept

    -- Drop collapsed stubs from the active in-system list
    local writeIdx = 1
    for readIdx = 1, #self.anomalies do
        local a = self.anomalies[readIdx]
        if not a.collapsed then
            self.anomalies[writeIdx] = a
            writeIdx = writeIdx + 1
        end
    end
    for i = writeIdx, #self.anomalies do
        self.anomalies[i] = nil
    end

    if prunedAny or #self.pairs == 0 then
        self.epoch = self.epoch + 1
        local spawned = self:spawnReplacementPairs(game)
        if materializeNew and self.currentSystemId then
            for _, pair in ipairs(spawned) do
                if pair.sysA == self.currentSystemId or pair.sysB == self.currentSystemId then
                    self:materializePair(game, pair)
                end
            end
        end
    end
end

--- Materialize only active galaxy wormhole pairs touching `game.currentSystemId`,
--- generating or rotating the galaxy network as needed.
---@param game Meridian
function UnstableAnomalies:enterSystem(game)
    self:clear()
    if not game or not game:isTravelGame() or not game.galaxy then return end
    local systems = game.galaxy.systems or {}
    if #systems < 2 then return end

    self.currentSystemId = game.currentSystemId or 1

    if #self.pairs == 0 then
        self.epoch = self.epoch + 1
        self:spawnReplacementPairs(game)
    end
    self:advancePairs(game, 0, false)

    for _, pair in ipairs(self.pairs) do
        if not pair.collapsed and (pair.sysA == self.currentSystemId or pair.sysB == self.currentSystemId) then
            self:materializePair(game, pair)
        end
    end
end

--- Return the discovered Unstable Anomaly within transitRange, or nil.
---@param shipPos Position|nil
---@return UnstableAnomaly|nil
function UnstableAnomalies:inRange(shipPos)
    if not shipPos then return nil end
    for _, a in ipairs(self.anomalies) do
        if a.discovered and not a.collapsed and distance3(shipPos, a.position) <= TRANSIT_RANGE then
            return a
        end
    end
    return nil
end

--- Enter an Unstable Anomaly: jumps directly to its linked destination system!
---@param game Meridian|nil
---@param anom UnstableAnomaly|nil
---@return boolean
function UnstableAnomalies:enter(game, anom)
    if not game or not anom or anom.collapsed then return false end
    local dest = game.galaxy and game.galaxy.systems and game.galaxy.systems[anom.destId]
    if not dest then return false end
    require("Modules.Progression.ProfessionTracks"):addXp("explorer", 30, game)
    FeedbackCue.emit("anomaly_enter")
    -- Late in its life the way through is rough
    local risk = UnstableAnomalies.transitRisk(anom)
    if risk > 0 and math.random() < risk and not game.debugGod then
        local CoreComponents = require("Modules.Core.Components")
        local ship = game.playerShip
        local health = ship and ship:get(CoreComponents.Health)
        local hit = 0
        if health then
            local hp = health:getCurrentHealth()
            hit = health:getMaxHealth() * Config.game.anomalies.damage
            local nextHp = math.max(1, hp - hit)
            health:setCurrentHealth(nextHp)
            local applied = hp - nextHp
            if applied > 0 and ship then
                CombatLog:reportHazard(ship, "Rough transit", applied, applied, false, game.simTime)
            end
        end
        FeedbackCue.emit("anomaly_rough_transit", hit > 0 and hit or nil)
        game:notify("Rough transit: the anomaly's collapse tore at the hull.", { 1.0, 0.4, 0.35 })
    end
    local syntheticGate = {
        destination = { id = anom.destId, name = dest.name },
        position = anom.position,
        entity = anom.anchorEntity,
    }
    game:startJump(syntheticGate, true)
    return true
end

---@param game Meridian|nil
---@param dt number
function UnstableAnomalies:update(game, dt)
    if not game or not game:isTravelGame() then return end
    self.clock = self.clock + (dt or 0)
    self:advancePairs(game, dt or 0, true)

    if #self.anomalies == 0 then return end
    local shipPos = game:shipPosition()
    if not shipPos then return end

    self.scanTimer = self.scanTimer - dt
    if self.scanTimer > 0 then return end
    self.scanTimer = 0.35

    -- Listening alone charts only what is close; further out it takes a scan
    local identifyAt = IDENTIFY_RANGE * game:fitStat("scanRange", 1) * Config.game.sensors.scan.passiveShare
    for _, a in ipairs(self.anomalies) do
        if not a.collapsed then
            local d = distance3(shipPos, a.position)
            if not a.discovered and d <= identifyAt then
                self:discover(a, game, false)
            end
            if d <= STREAM_RANGE and not (a.visualEntity and a.visualEntity:isValid()) then
                local ve = PhysicalEntity("UnstableAnomalyVisual", a.seed + 9000,
                    RenderingComponents.PointLight(Color(1.0, 0.85, 0.65, 1.0), 3.0, 4.0),
                    RenderingComponents.Render(makeHoleRenderer(a)))
                local tr = ve:get(PhysicsComponents.Transform)
                if tr then tr:setPos(Position(a.position.x, a.position.y, a.position.z)) end
                a.visualEntity = ve
            elseif d > STREAM_RANGE * 1.4 and a.visualEntity and a.visualEntity:isValid() then
                Registry:destroyEntity(a.visualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                a.visualEntity = nil
            end
        end
    end
end

--- Where the anomalies not found yet roughly are, for the system map.
---@return MapArea[]
function UnstableAnomalies:mapAreas()
    local MapAreas = require("Modules.Exploration.MapAreas")
    ---@type MapArea[]
    local out = {}
    for _, a in ipairs(self.anomalies) do
        if not a.discovered and not a.collapsed then
            out[#out + 1] = MapAreas.around(a.position, a.seed, "Anomalous readings", { 0.65, 0.48, 1.00 })
        end
    end
    return out
end

---@param game Meridian|nil
---@return UnstableAnomalyMapEntry[]
function UnstableAnomalies:mapEntries(game)
    ---@type UnstableAnomalyMapEntry[]
    local out = {}
    if not game or #self.anomalies == 0 then return out end
    local here = game:shipPosition()
    if not here then return out end
    local scan = game:fitStat("scanRange", 1)
    local reach = game:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, game:fitStat("signatureAccuracy", 1))
    local sCfg = Config.game.sensors

    for _, a in ipairs(self.anomalies) do
        if not a.collapsed and a.anchorEntity and a.anchorEntity:isValid() then
            local d = distance3(here, a.position)
            if a.discovered then
                out[#out + 1] = {
                    entity = a.anchorEntity,
                    position = a.position,
                    label = Copy.anomalyDestinationLabel(a.destName),
                    color = { 0.65, 0.48, 1.00 },
                    anomaly = true,
                    discovered = true,
                }
            else
                -- Heard further while it swells; once heard, followed through
                -- its quiet spells
                local loud = self:loudnessOf(a)
                local key = "anomaly:" .. a.key
                local heard = SignalTracker:get(key) ~= nil
                local detectAt = DETECT_RANGE * scan * reach * (heard and 1 or (0.35 + 0.65 * loud))
                if d <= detectAt then
                    local noise = math.min(d * sCfg.noiseShare * 0.7, sCfg.maxNoise) / accuracy
                    local offset, track = SignalTracker:observe({
                        key = key, kind = "anomaly", entity = a.anchorEntity, subject = a, pos = a.position,
                        here = here, noise = noise, identifyAt = IDENTIFY_RANGE * scan, seed = a.seed,
                        label = Copy.anomalySignalLabel(), loudness = loud, now = game.simTime or 0,
                    })
                    out[#out + 1] = {
                        entity = a.anchorEntity,
                        position = a.position,
                        signature = true,
                        anomaly = true,
                        resourceZone = true,
                        loudness = loud,
                        label = Copy.anomalySignalLabel(loud),
                        color = { 0.65, 0.48, 1.00 },
                        offset = offset,
                        uncertainty = track.shownSigma or track.sigma,
                        trackKey = key,
                    }
                end
            end
        end
    end
    return out
end

---@param shipPos Position|nil
---@return OverviewEntry[]
function UnstableAnomalies:overviewEntries(shipPos)
    ---@type OverviewEntry[]
    local out = {}
    if not shipPos then return out end
    for _, a in ipairs(self.anomalies) do
        if a.discovered and not a.collapsed and a.anchorEntity and a.anchorEntity:isValid() then
            local d = distance3(shipPos, a.position)
            out[#out + 1] = {
                entity = a.anchorEntity,
                name = Copy.anomalyDestinationLabel(a.destName),
                kind = Copy.ANOMALY_KIND,
                category = "gate",
                distance = math.max(0, d - 0.35),
                radius = 0.35,
                color = { 0.65, 0.48, 1.00 },
                anomaly = a,
            }
        end
    end
    return out
end

---@return UnstableAnomaliesSave
function UnstableAnomalies:save()
    ---@type WormholePair[]
    local pairsOut = {}
    for _, p in ipairs(self.pairs) do
        pairsOut[#pairsOut + 1] = {
            id = p.id,
            sysA = p.sysA,
            sysB = p.sysB,
            seedA = p.seedA,
            seedB = p.seedB,
            remaining = p.remaining,
            discoveredA = p.discoveredA == true,
            discoveredB = p.discoveredB == true,
            analysedA = p.analysedA == true,
            analysedB = p.analysedB == true,
            collapsed = p.collapsed == true,
            respawnRemaining = p.respawnRemaining,
        }
    end
    return {
        version = 2,
        epoch = self.epoch,
        nextId = self.nextId,
        lastSimTime = self.lastSimTime,
        pairs = pairsOut,
    }
end

---@param data UnstableAnomaliesSave|table<string, UnstableAnomalyPersisted>|nil
function UnstableAnomalies:restore(data)
    self.pairs = {}
    self.persisted = {}
    self.epoch = 0
    self.nextId = 1
    self.lastSimTime = nil
    if type(data) ~= "table" then return end

    -- New galaxy-wide wormhole pair layout (version 2); legacy per-system saves
    -- omit `pairs` and fall back cleanly to generating a fresh network on enterSystem.
    local savedPairs = data.pairs
    if type(savedPairs) ~= "table" then return end

    local savedEpoch = data.epoch
    local savedNextId = data.nextId
    local savedLastSimTime = data.lastSimTime
    self.epoch = type(savedEpoch) == "number" and math.floor(savedEpoch) or 0
    self.nextId = type(savedNextId) == "number" and math.floor(savedNextId) or 1
    self.lastSimTime = type(savedLastSimTime) == "number" and savedLastSimTime or nil

    local maxId = 0
    for _, p in ipairs(savedPairs) do
        if type(p) == "table" and type(p.sysA) == "number" and type(p.sysB) == "number" and p.sysA ~= p.sysB then
            local id = type(p.id) == "number" and math.floor(p.id) or (maxId + 1)
            if id > maxId then maxId = id end
            ---@type WormholePair
            local pair = {
                id = id,
                sysA = math.floor(p.sysA),
                sysB = math.floor(p.sysB),
                seedA = type(p.seedA) == "number" and math.floor(p.seedA) or (id * 31 + 1),
                seedB = type(p.seedB) == "number" and math.floor(p.seedB) or (id * 31 + 2),
                remaining = type(p.remaining) == "number" and p.remaining or BASE_LIFETIME,
                discoveredA = p.discoveredA == true,
                discoveredB = p.discoveredB == true,
                analysedA = p.analysedA == true,
                analysedB = p.analysedB == true,
                collapsed = p.collapsed == true,
                respawnRemaining = type(p.respawnRemaining) == "number" and p.respawnRemaining or nil,
            }
            self.pairs[#self.pairs + 1] = pair
            self:syncPairPersisted(pair)
        end
    end
    if self.nextId <= maxId then self.nextId = maxId + 1 end
end

return UnstableAnomalies
