local ffi = require("ffi")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Items = require("Shared.Registries.Items")
local ExplorationData = require("Shared.Data.ExplorationData")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local ShipVoice = require("Shared.Audio.ShipVoice")
local Primitive = require("Shared.Gen.Primitive")

--- Non-asteroid Resource Zones:
---   * Gas Fields: luminous nebulous clouds harvested with a Nebula Siphon while
---     flying/orbiting inside the cloud. Moving through the dense core boosts
---     intake speed.
---   * Pulsar / Cosmic Radiation Anomalies: pulsing relativistic vents
---     harvested with a Sunwell Collector. Yield and cycle speed climb
---     sharply closer to the core. The outer band is harmless (anyone can
---     harvest there); only the hot core drains shields (and scorches hull if
---     shields fail), for the better yield.
---   * Rifts: tears in deep space crusted with Raw Remnant, raked with a Rift
---     Harrow. What is particular to them (waking, closing, opening) is in
---     Modules/Exploration/Managers/Rifts.lua.
---@class (exact) ResourceZonePersisted
---@field discovered boolean
---@field remaining number
---@field spentAt number|nil
---@field gen integer
---@field fadesAt number|nil

--- A rift a jump tore open (ResourceZones:tear), beside those the system
--- has of its own. It doesn't form again once it is gone.
---@class (exact) TornRift
---@field id integer
---@field systemId integer
---@field x number
---@field y number
---@field z number
---@field radius number
---@field capacity integer
---@field typeName string
---@field fadesAt number

---@class (exact) TornRiftsSave
---@field seq integer
---@field list TornRift[]

---@alias ZoneKind "gas"|"radiation"|"rift"

--- What a kind of zone is called, and what works it.
---@class (exact) ZoneKindInfo
---@field label string
---@field signal string its name while only heard
---@field reading string its circle on the system map before it is found
---@field gone string what it does when it is spent
---@field letter string of its name
---@field survey string its kind in the survey log
---@field tool string the tool kind that works it
---@field toolName string
---@field enter string flying into it, on the menus
---@field prompt string what to do from outside
---@field verb string
---@field working string
---@field loudness number

---@class (exact) ResourceZone
---@field id integer
---@field key string
---@field systemId integer
---@field seed GameSeed
---@field kind ZoneKind
---@field name string
---@field typeName string
---@field names string[]|nil proper names its kind draws from
---@field baseSeed GameSeed
---@field gen integer
---@field spentAt number|nil
---@field primaryItem string
---@field secondaryItem string|nil
---@field color number[]
---@field accent number[]|nil
---@field position { x: number, y: number, z: number }
---@field baseRadius number
---@field radius number
---@field currentRadius number
---@field targetRadius number
---@field gasStage integer
---@field harvestPulse number
---@field coreRadius number
---@field capacity number
---@field remaining number
---@field discovered boolean
---@field loudness number
---@field anchorEntity Entity|nil
---@field anchorBody RigidBody|nil
---@field visualEntity Entity|nil
---@field visualBody RigidBody|nil
---@field lightIntensity number|nil
---@field fade number|nil
---@field restless number a rift: 0 (calm) to 1 (it opens)
---@field rakedAt number|nil a rift: when it was last raked
---@field rock MiningRock|nil a rift: as its system's miners see it (Rifts.rockOf)
---@field flash number|nil a rift: the flash as it opens, 1 to 0
---@field fadesAt number|nil a rift: when it closes by itself
---@field torn boolean|nil a rift a jump tore open
---@field bounty number a rift: what is paid for closing it, before what is left in it
---@field relics number a rift: the chance of what closing one leaves behind

---@class (exact) ResourceZoneMapEntry
---@field entity Entity
---@field position { x: number, y: number, z: number }
---@field label string
---@field color number[]
---@field resourceZone boolean
---@field zoneKind ZoneKind
---@field discovered boolean|nil
---@field signature boolean|nil
---@field loudness number|nil
---@field offset { x: number, y: number, z: number }|nil
---@field uncertainty number|nil
---@field trackKey string|nil
---@field zone ResourceZone

---@class (exact) ResourceZones
---@field zones ResourceZone[] zones in the current star system
---@field persisted table<string, ResourceZonePersisted> persisted state keyed by "sysId:zoneId"
---@field torn TornRiftsSave
---@field currentSystemId integer|nil
---@field scanTimer number
---@field clock number
---@field radWarnTimer number
---@field radSafeSaid boolean whether the "outer band is safe" note was given since entering
---@field radReportTimer number
---@field radPendingDamage number
---@field radPendingHull number
---@field siphonVisualEntity Entity|nil
---@field KINDS table<ZoneKind, ZoneKindInfo>
---@field gasVisualParams fun(entity: Entity): number, number, number, number
local ResourceZones = {
    zones = {},
    persisted = {},
    torn = { seq = 0, list = {} },
    currentSystemId = nil,
    scanTimer = 0,
    clock = 0,
    radWarnTimer = 0,
    radSafeSaid = false,
    radReportTimer = 0,
    radPendingDamage = 0,
    radPendingHull = 0,
    siphonVisualEntity = nil,
    KINDS = {
        gas = {
            label = "Gas field", signal = "Gas Pocket Signal", reading = "Gas readings", gone = "the cloud disperses",
            letter = "G", survey = "gas", tool = "scoop", toolName = "Nebula Siphon", enter = "Fly into the cloud",
            prompt = "Fly inside to scoop", verb = "scoop", working = "Scooping...", loudness = 0.45,
        },
        radiation = {
            label = "Radiation anomaly", signal = "Radiation Signal", reading = "Radiation readings",
            gone = "the anomaly disperses", letter = "P", survey = "solar", tool = "collector",
            toolName = "Sunwell Collector", enter = "Fly into the zone", prompt = "Fly inside to collect",
            verb = "collect", working = "Collecting...", loudness = 0.85,
        },
        rift = {
            label = "Rift", signal = "Repeating Signal", reading = "A signal that repeats", gone = "the rift is shut",
            letter = "R", survey = "rift", tool = "harrow", toolName = "Rift Harrow", enter = "Fly up to the rift",
            prompt = "Fly closer to rake", verb = "rake", working = "Raking...", loudness = 0.55,
        },
    },
}

---@type Mesh
local quadMesh
---@type Shader
local quadShader
---@type ShaderBlockType<DrawBlockData>
local QuadDrawBlock
---@type Mesh
local beamMesh
---@type Shader
local beamShader
---@type ShaderBlockType<DrawBlockData>
local BeamDrawBlock
---@type Mesh
local gasSphereMesh
---@type table<Entity, ResourceZone>
local gasZonesByEntity = {}
setmetatable(gasZonesByEntity, { __mode = "k" })

--- Torn rifts are numbered from here, clear of a system's own zones.
local TORN_ID = 1000
--- Seconds a zone takes to fade away once it's harvested dry.
local FADE_TIME = 2.8

--- Harvested dry: nothing left a cycle can take. Gone from the HUD, the
--- overview and the map; its cloud or jets fade out (`zone.fade`, 1 to 0).
---@param zone ResourceZone
---@return boolean
local function spent(zone)
    return zone.remaining < 1
end

--- Compute quarter-interval depletion stage (0..4) and target radius multiplier
--- for a gas cloud as it is harvested.
---@param remaining number
---@param capacity number
---@return integer stage, number scaleMult
local function gasStageAndScale(remaining, capacity)
    if (remaining or 0) < 1 then
        return 4, 0.22
    end
    local frac = math.max(0, math.min(1, remaining / math.max(1, capacity or 1)))
    ---@type integer
    local stage
    if frac <= 0.25 then
        stage = 3
    elseif frac <= 0.50 then
        stage = 2
    elseif frac <= 0.75 then
        stage = 1
    else
        stage = 0
    end
    -- Volume-inspired smooth contraction from 1.00x down to ~0.46x right before depletion
    local scaleMult = 0.45 + 0.55 * (frac ^ 0.48)
    return stage, scaleMult
end

--- Per-draw volumetric parameters read by `Materials.GasCloud.perDraw`.
---@param entity Entity
---@return number time, number fill, number fade, number harvestPulse
function ResourceZones.gasVisualParams(entity)
    local zone = entity and gasZonesByEntity[entity]
    if not zone then
        return ResourceZones.clock, 1.0, 1.0, 0.0
    end
    local fill = math.max(0.18, zone.remaining / math.max(1, zone.capacity))
    local fade = spent(zone) and math.max(0, zone.fade or 0) or 1.0
    return ResourceZones.clock, fill, fade, zone.harvestPulse or 0.0
end

local function cfg()
    return ExplorationData.zones()
end

--- The game clock (`simTime`): when a zone ran dry, and when it re-forms.
---@return number
local function now()
    return Meridian and Meridian.simTime or 0
end

--- How long after running dry zone `key`'s `gen`-th cloud re-forms: its own
--- draw from the config's range, the same each time it is asked.
---@param key string
---@param gen integer
---@return number
local function respawnDelay(key, gen)
    local range = cfg().respawnAfter
    local h = 0
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 2147483647 end
    local rng = RNG.Create(h + gen * 7919 + 1)
    return range[1] + rng:getUniform() * (range[2] - range[1])
end

---@param systemId integer|nil
---@param zoneId integer|nil
---@return string
local function zoneKey(systemId, zoneId)
    return string.format("%d:%d", systemId or 1, zoneId or 1)
end

---@param name string|nil
---@return ItemDefinition|nil
local function itemByName(name)
    if not name then return nil end
    local def = Items:getByName(name)
    if def then return def end
    return Items.byName and Items.byName[name:gsub("[^%w]", "")]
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
        beamShader = Cache.Shader("billboard/axis_draw", "effect/beam_draw")
        BeamDrawBlock = beamShader:blockType("DrawBlock")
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

---@param pass RenderPass
---@param eye Position
---@param ox number
---@param oy number
---@param oz number
---@param dx number
---@param dy number
---@param dz number
---@param length number
---@param width number
---@param r number
---@param g number
---@param b number
---@param alpha number
---@param seed number
local function drawJet(pass, eye, ox, oy, oz, dx, dy, dz, length, width, r, g, b, alpha, seed)
    local startRel = Vec3f(ox - eye.x, oy - eye.y, oz - eye.z)
    local dir = Vec3f(dx, dy, dz):normalize()
    local m = Matrix.LookUp(startRel, -dir, Math.OrthoVector(dir))
    local d = pass:alloc(BeamDrawBlock)
    ffi.copy(d.mWorld, m, 64)
    local u = d.drawUser
    u[0], u[1], u[2], u[3] = r, g, b, alpha
    u[4], u[5], u[6] = width, length, seed
    pass:drawMesh(beamMesh)
end

---@param pass RenderPass
---@param eye Position
---@param ax number
---@param ay number
---@param az number
---@param bx number
---@param by number
---@param bz number
---@param width number
---@param r number
---@param g number
---@param b number
---@param alpha number
---@param seed number
local function drawSegmentBeam(pass, eye, ax, ay, az, bx, by, bz, width, r, g, b, alpha, seed)
    local dx, dy, dz = bx - ax, by - ay, bz - az
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 1e-6 then return end
    drawJet(pass, eye, ax, ay, az, dx / len, dy / len, dz / len, len, width, r, g, b, alpha, seed)
end

--- Build the additive render callback for a streamed Pulsar / Radiation Anomaly.
--- Realistic astrophysical / sci-fi visual:
---   * Dense white-blue ionized core + layered corona glow
---   * Tilted equatorial accretion disk with differential Keplerian plasma arcs
---   * Magnetic dipole flux loops arching from pole to pole
---   * Collimated two-layer relativistic jets (core + sheath) with outward-streaming plasma knots
---@param zone ResourceZone
---@return fun(_entity: Entity, blendMode: integer)
local function makeRadiationRenderer(zone)
    local phase = tonumber(zone.seed % 65536) or 0
    -- Deterministic tilted spin axis for this pulsar/anomaly
    ---@type number
    local tiltA = 0.35 + ((zone.seed % 100) / 100) * 0.45
    ---@type number
    local tiltAz = ((zone.seed % 360) / 360) * math.pi * 2
    local ax = math.sin(tiltA) * math.cos(tiltAz)
    local ay = math.cos(tiltA)
    local az = math.sin(tiltA) * math.sin(tiltAz)
    -- Orthonormal equatorial basis (u, v) perpendicular to spin axis (ax, ay, az)
    local refX, refY, refZ = 0, 1, 0
    if math.abs(ay) > 0.92 then refX, refY, refZ = 1, 0, 0 end
    local ux = ay * refZ - az * refY
    local uy = az * refX - ax * refZ
    local uz = ax * refY - ay * refX
    local uLen = math.max(1e-6, math.sqrt(ux * ux + uy * uy + uz * uz))
    ux, uy, uz = ux / uLen, uy / uLen, uz / uLen
    local vx = ay * uz - az * uy
    local vy = az * ux - ax * uz
    local vz = ax * uy - ay * ux

    return function(_entity, blendMode)
        if blendMode ~= BlendMode.Additive then return end
        local fade = spent(zone) and (zone.fade or 0) or 1
        if fade <= 0 then return end
        ensureShaders()
        local eye = CameraManager:getEye()
        local pass = Renderer:currentPass()
        local t = ResourceZones.clock
        local c = zone.color
        local ac = zone.accent or {
            math.min(1.0, c[1] * 0.55 + 0.45),
            math.min(1.0, c[2] * 0.65 + 0.35),
            math.min(1.0, c[3] * 0.60 + 0.40),
        }
        local fill = math.max(0.25, zone.remaining / math.max(1, zone.capacity))
        local ox, oy, oz = zone.position.x, zone.position.y, zone.position.z
        local pulse = 0.82 + 0.18 * math.sin(t * 3.4 + phase)
        local diskR = zone.radius * 0.58 * (0.45 + 0.55 * fade)

        -- 1. Core + multi-layered magnetospheric corona + orbiting accretion plasma motes
        pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
        drawBillboard(pass, eye, ox, oy, oz,
            c[1], c[2], c[3], 0.24 * fill * pulse * fade, zone.radius * 0.85)
        drawBillboard(pass, eye, ox, oy, oz,
            ac[1], ac[2], ac[3], 0.48 * fill * pulse * fade, zone.coreRadius * 1.15 * fade)
        drawBillboard(pass, eye, ox, oy, oz,
            0.94, 0.96, 1.00, 0.95 * pulse * fade * fade, zone.coreRadius * 0.42 * fade)

        -- Outward-streaming relativistic plasma knots along both polar jets
        local jetLen = zone.radius * 1.25 * (0.4 + 0.6 * fade)
        for k = 0, 4 do
            local uFrac = ((t * 0.55 + k * 0.20 + phase * 0.01) % 1.0)
            local knotDist = zone.coreRadius * 0.35 + uFrac * jetLen * 0.92
            local knotA = (1.0 - uFrac) * 0.72 * fill * fade
            local knotSz = zone.coreRadius * (0.28 + 0.38 * uFrac) * fade
            drawBillboard(pass, eye, ox + ax * knotDist, oy + ay * knotDist, oz + az * knotDist,
                ac[1], ac[2], ac[3], knotA, knotSz)
            drawBillboard(pass, eye, ox - ax * knotDist, oy - ay * knotDist, oz - az * knotDist,
                ac[1], ac[2], ac[3], knotA, knotSz)
        end

        -- Equatorial accretion plasma clouds orbiting with Keplerian shear
        for i = 0, 15 do
            local ringFrac = 0.42 + ((i * 37) % 100) / 100 * 0.65
            local ang = (i / 16) * math.pi * 2 + t * (0.45 / math.max(0.35, ringFrac)) + phase
            local rr = diskR * ringFrac
            local ca, sa = math.cos(ang), math.sin(ang)
            local px = ox + (ux * ca + vx * sa) * rr
            local py = oy + (uy * ca + vy * sa) * rr
            local pz = oz + (uz * ca + vz * sa) * rr
            local shimmer = 0.55 + 0.45 * math.sin(t * 2.8 + i * 1.7)
            local mSize = zone.coreRadius * (0.26 + 0.22 * (1.0 - ringFrac * 0.5)) * fade
            drawBillboard(pass, eye, px, py, pz,
                c[1], c[2], c[3], 0.32 * fill * shimmer * fade, mSize)
        end

        -- 2. Equatorial accretion filaments + magnetic dipole flux arcs + collimated polar jets
        pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))

        -- Segmented glowing equatorial accretion ring (inner hot ring + outer shear ring)
        local segs = 16
        for ring = 1, 2 do
            local rr = diskR * (ring == 1 and 0.48 or 0.82)
            local rot = t * (ring == 1 and 0.55 or 0.24) + phase + ring * 1.1
            local segW = zone.coreRadius * (ring == 1 and 0.085 or 0.055) * fade
            local segA = (ring == 1 and 0.36 or 0.20) * fill * fade
            ---@type number, number, number
            local prevX, prevY, prevZ
            for s = 0, segs do
                local ang = rot + (s / segs) * math.pi * 2
                local ca, sa = math.cos(ang), math.sin(ang)
                local px = ox + (ux * ca + vx * sa) * rr
                local py = oy + (uy * ca + vy * sa) * rr
                local pz = oz + (uz * ca + vz * sa) * rr
                if prevX then
                    drawSegmentBeam(pass, eye, prevX, prevY, prevZ, px, py, pz,
                        segW, ring == 1 and ac[1] or c[1], ring == 1 and ac[2] or c[2], ring == 1 and ac[3] or c[3],
                        segA, phase + s + ring * 31)
                end
                prevX, prevY, prevZ = px, py, pz
            end
        end

        -- 2 dipole magnetic flux arcs looping from north pole to south pole (r = R * sin^2(theta))
        local loopSteps = 10
        local loopR = diskR * 1.05
        for loopIdx = 0, 1 do
            local loopAz = loopIdx * math.pi + t * 0.18 + phase
            local dx = ux * math.cos(loopAz) + vx * math.sin(loopAz)
            local dy = uy * math.cos(loopAz) + vy * math.sin(loopAz)
            local dz = uz * math.cos(loopAz) + vz * math.sin(loopAz)
            ---@type number, number, number
            local prevX, prevY, prevZ
            for s = 0, loopSteps do
                local theta = (s / loopSteps) * math.pi
                local sinT = math.sin(theta)
                local cosT = math.cos(theta)
                local rField = loopR * sinT * sinT
                local radOut = rField * sinT
                local axial = rField * cosT
                local px = ox + dx * radOut + ax * axial
                local py = oy + dy * radOut + ay * axial
                local pz = oz + dz * radOut + az * axial
                if prevX then
                    drawSegmentBeam(pass, eye, prevX, prevY, prevZ, px, py, pz,
                        zone.coreRadius * 0.045 * fade, ac[1], ac[2], ac[3], 0.24 * fill * pulse * fade, phase + s * 7)
                end
                prevX, prevY, prevZ = px, py, pz
            end
        end

        -- Collimated polar relativistic jets: tight white-hot core + softer outer plasma sheath
        local coreW = zone.coreRadius * 0.11 * pulse * fade
        local sheathW = zone.coreRadius * 0.34 * pulse * fade
        drawJet(pass, eye, ox, oy, oz, ax, ay, az, jetLen * 0.85, coreW, 0.92, 0.95, 1.0, 0.72 * fill * fade, phase)
        drawJet(pass, eye, ox, oy, oz, -ax, -ay, -az, jetLen * 0.85, coreW, 0.92, 0.95, 1.0, 0.72 * fill * fade, phase + 5)
        drawJet(pass, eye, ox, oy, oz, ax, ay, az, jetLen, sheathW, c[1], c[2], c[3], 0.34 * fill * pulse * fade, phase + 11)
        drawJet(pass, eye, ox, oy, oz, -ax, -ay, -az, jetLen, sheathW, c[1], c[2], c[3], 0.34 * fill * pulse * fade, phase + 17)
    end
end

--- Additive vacuum-vortex renderer for active Nebula Siphon gas harvesting:
--- draws inward-spiraling luminous gas tendrils and accelerating mist motes
--- being vacuumed from the cloud straight into the player's siphon mount.
---@param _entity Entity
---@param blendMode BlendMode
local function renderGasSiphonVortex(_entity, blendMode)
    if blendMode ~= BlendMode.Additive then return end
    local game = Meridian
    local job = game and game.scoopJobInfo and game:scoopJobInfo() or nil
    if not game or not job or game.docked or (game.isMapOpen and game:isMapOpen()) then return end
    local zone = job.zone
    if not zone or not game.playerShip or not game.playerShip:isValid() then return end

    local intake = game.mountPosition and game:mountPosition(job.mountId) or game:shipPosition()
    if not intake then return end
    local eye = CameraManager:getEye()
    if not eye then return end
    ensureShaders()

    local pass = Renderer:currentPass()
    local t = ResourceZones.clock
    local c = zone.color or { 0.35, 0.85, 1.0 }
    local ac = zone.accent or { 0.75, 0.96, 1.0 }
    local ix, iy, iz = intake.x, intake.y, intake.z

    -- Build a ship-oriented basis (forward = nose) so the vacuum funnel opens ahead/around the scoop
    local rbCmp = game.playerShip:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local rot = rb and rb:getRot()
    local shipR = math.max(rb and rb:getBoundingRadius() or 0.025, 0.018)
    local fwd = rot and rot:mulV(Vec3f(0, 0, -1)) or Vec3f(0, 0, -1)
    local right = rot and rot:mulV(Vec3f(1, 0, 0)) or Vec3f(1, 0, 0)
    local up = rot and rot:mulV(Vec3f(0, 1, 0)) or Vec3f(0, 1, 0)

    local funnelLen = shipR * 12.0
    local funnelRad = shipR * 4.2

    -- 1. Spiraling inward gas tendrils (6 curved multi-segment streams pulled into the intake)
    pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))
    local streams = 6
    local segs = 5
    for s = 0, streams - 1 do
        local baseAng = (s / streams) * math.pi * 2 + t * 2.2
        ---@type number, number, number
        local prevX, prevY, prevZ
        for k = 0, segs do
            -- u = 0 at intake nozzle, u = 1 out in the cloud
            local u = k / segs
            local swirl = baseAng + u * 2.4 - t * 1.4
            local r = funnelRad * (u ^ 1.15) * (0.85 + 0.15 * math.sin(t * 3.5 + s))
            local distFwd = funnelLen * u
            local px = ix + fwd.x * distFwd + (right.x * math.cos(swirl) + up.x * math.sin(swirl)) * r
            local py = iy + fwd.y * distFwd + (right.y * math.cos(swirl) + up.y * math.sin(swirl)) * r
            local pz = iz + fwd.z * distFwd + (right.z * math.cos(swirl) + up.z * math.sin(swirl)) * r
            if prevX then
                local segAlpha = (1.0 - u * 0.72) * 0.42
                local segW = shipR * (0.14 + 0.22 * (1.0 - u))
                drawSegmentBeam(pass, eye, prevX, prevY, prevZ, px, py, pz,
                    segW, c[1], c[2], c[3], segAlpha, s * 13 + k)
            end
            prevX, prevY, prevZ = px, py, pz
        end
    end

    -- 2. Luminous gas motes accelerating inward along the funnel + glowing intake halo
    pass:setPipeline(Pipelines.get(quadShader, Pipelines.Additive))
    local pulse = 0.75 + 0.25 * math.sin(t * 8.0)
    drawBillboard(pass, eye, ix, iy, iz, ac[1], ac[2], ac[3], 0.75 * pulse, shipR * 1.15)
    local motes = 18
    for m = 1, motes do
        -- phase goes 1 -> 0 so motes visibly accelerate inward into the nozzle!
        local life = 1.0 - ((t * (1.15 + (m % 4) * 0.18) + m * 0.173) % 1.0)
        local u = life * life -- accelerates as it nears the nozzle
        local ang = m * 2.39996 + t * 3.8 + u * 3.2
        local r = funnelRad * (u ^ 1.05) * (0.55 + 0.45 * ((m * 29) % 10) / 10)
        local distFwd = funnelLen * u
        local mx = ix + fwd.x * distFwd + (right.x * math.cos(ang) + up.x * math.sin(ang)) * r
        local my = iy + fwd.y * distFwd + (right.y * math.cos(ang) + up.y * math.sin(ang)) * r
        local mz = iz + fwd.z * distFwd + (right.z * math.cos(ang) + up.z * math.sin(ang)) * r
        local alpha = math.sin(life * math.pi) * 0.85
        local mSize = shipR * (0.28 + 0.35 * (1.0 - u))
        drawBillboard(pass, eye, mx, my, mz, ac[1], ac[2], ac[3], alpha, mSize)
    end
end

---@param pos { x: number, y: number, z: number }
---@param avoid { pos: Position|{ x: number, y: number, z: number }, radius: number }[]
---@param existing ResourceZone[]
---@return boolean
local function isClear(pos, avoid, existing)
    for _, a in ipairs(avoid) do
        if distance3(pos, a.pos) < a.radius then return false end
    end
    for _, other in ipairs(existing) do
        if distance3(pos, other.position) < 4.0e6 then return false end
    end
    return true
end

---@param game Meridian
---@param rng RNG
---@param existing ResourceZone[]
---@param kind ZoneKind
---@return { x: number, y: number, z: number }
local function pickZonePosition(game, rng, existing, kind)
    local isRadiation = kind == "radiation"
    local avoid = { { pos = { x = 0, y = 0, z = 0 }, radius = 3.5e6 } }
    local docks = game.npcs and game.npcs.places and game.npcs.places.docks or {}
    for _, d in ipairs(docks) do
        if d.position then avoid[#avoid + 1] = { pos = d.position, radius = 3.5e4 } end
    end
    local AU = 1.5e7
    -- Gravity holds the wall: a rift opens only out of every planet's reach
    if kind == "rift" then
        for _, planet in ipairs(game.planets or {}) do
            local t = planet:isValid() and planet:get(PhysicsComponents.Transform)
            if t then avoid[#avoid + 1] = { pos = t:getPos(), radius = cfg().rift.clearance } end
        end
    end

    -- Gas clouds gather preferentially at planetary L4/L5 Trojan Lagrange points
    -- (+/- 60 deg ahead or behind a planet along its orbital ring, upstream #788 concept).
    if kind == "gas" and game.planets and #game.planets > 0 then
        ---@type { x: number, y: number, z: number }[]
        local candidates = {}
        local cos60, sin60 = 0.5, 0.8660254
        for _, planet in ipairs(game.planets) do
            local t = planet and planet:isValid() and planet:get(PhysicsComponents.Transform)
            local p = t and t:getPos()
            if p then
                local r2 = p.x * p.x + p.z * p.z
                if r2 > (AU * 0.4) * (AU * 0.4) then
                    -- L4 (+60 deg) and L5 (-60 deg) in the XZ orbital plane
                    candidates[#candidates + 1] = {
                        x = p.x * cos60 - p.z * sin60,
                        y = p.y,
                        z = p.x * sin60 + p.z * cos60,
                    }
                    candidates[#candidates + 1] = {
                        x = p.x * cos60 + p.z * sin60,
                        y = p.y,
                        z = -p.x * sin60 + p.z * cos60,
                    }
                end
            end
        end
        -- Shuffle candidate Trojan slots deterministically and pick the first clear one
        for i = #candidates, 2, -1 do
            local j = rng:getInt(1, i)
            candidates[i], candidates[j] = candidates[j], candidates[i]
        end
        for _, c in ipairs(candidates) do
            local jitterR = AU * 0.04
            local ang = rng:getUniform() * math.pi * 2
            local pos = {
                x = c.x + math.cos(ang) * jitterR * rng:getUniform(),
                y = c.y + (rng:getUniform() * 2 - 1) * AU * 0.03,
                z = c.z + math.sin(ang) * jitterR * rng:getUniform(),
            }
            if isClear(pos, avoid, existing) then
                return StarHazard.keepOut(game, pos)
            end
        end
    end

    local minAU = isRadiation and 0.45 or kind == "rift" and 1.6 or 1.0
    local maxAU = isRadiation and 2.8 or 6.2
    for _ = 1, 24 do
        local r = AU * (minAU + rng:getUniform() * (maxAU - minAU))
        local ang = rng:getUniform() * math.pi * 2
        local y = (rng:getUniform() * 2 - 1) * AU * 0.10
        local pos = { x = math.cos(ang) * r, y = y, z = math.sin(ang) * r }
        if isClear(pos, avoid, existing) then
            return StarHazard.keepOut(game, pos)
        end
    end
    local r = AU * (minAU + rng:getUniform() * 2.0)
    local ang = rng:getUniform() * math.pi * 2
    return StarHazard.keepOut(game, { x = math.cos(ang) * r, y = 0, z = math.sin(ang) * r })
end

function ResourceZones:reset()
    self:clear()
    self.persisted = {}
    self.torn = { seq = 0, list = {} }
    self.currentSystemId = nil
end

--- A jump tears a rift open at a place of the system being played. It
--- stands for `lasts` seconds, the player there or not.
---@param game Meridian
---@param pos { x: number, y: number, z: number }
---@param lasts number
function ResourceZones:tear(game, pos, lasts)
    local c = cfg().rift
    local types = ExplorationData.filterByHostility(c.types, 1)
    local td = types[1]
    if not td then return end
    local cap = td.capacity or { 8, 16 }
    self.torn.seq = self.torn.seq + 1
    ---@type TornRift
    local rift = {
        id = self.torn.seq, systemId = game.currentSystemId or 1, x = pos.x, y = pos.y, z = pos.z,
        radius = c.radius[1] + math.random() * (c.radius[2] - c.radius[1]),
        capacity = math.random(cap[1], cap[2]), typeName = td.name, fadesAt = now() + lasts,
    }
    table.insert(self.torn.list, rift)
    if self.currentSystemId == rift.systemId then self:placeTorn(game, rift) end
end

--- The torn rifts of a system that are still open; those that aren't are
--- forgotten.
---@param systemId integer
---@return TornRift[]
function ResourceZones:tornIn(systemId)
    ---@type TornRift[]
    local out = {}
    local list = self.torn.list
    for i = #list, 1, -1 do
        local t = list[i]
        local key = zoneKey(t.systemId, TORN_ID + t.id)
        local saved = self.persisted[key]
        if now() >= t.fadesAt or (saved and saved.spentAt) then
            table.remove(list, i)
            self.persisted[key] = nil
        elseif t.systemId == systemId then
            out[#out + 1] = t
        end
    end
    return out
end

function ResourceZones:clear()
    for _, z in ipairs(self.zones) do
        self:despawnVisuals(z)
        if z.anchorEntity then
            if z.anchorEntity:isValid() then
                Registry:destroyEntity(z.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
            z.anchorEntity = nil
            z.anchorBody = nil
        end
    end
    self.zones = {}
    if self.siphonVisualEntity then
        if self.siphonVisualEntity:isValid() then
            Registry:destroyEntity(self.siphonVisualEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        self.siphonVisualEntity = nil
    end
end

---@param zone ResourceZone
function ResourceZones:syncPersisted(zone)
    if zone.remaining < 1 and not zone.spentAt then zone.spentAt = now() end
    self.persisted[zone.key] = {
        discovered = zone.discovered,
        remaining = zone.remaining,
        spentAt = zone.spentAt,
        gen = zone.gen,
        fadesAt = zone.fadesAt,
    }
end

--- Whether a zone that ran dry has been gone long enough to re-form.
---@param key string
---@param gen integer
---@param spentAt number|nil
---@return boolean
local function respawnDue(key, gen, spentAt)
    return spentAt ~= nil and now() - spentAt >= respawnDelay(key, gen)
end

--- Where a zone's `gen`-th cloud lies: the first is the system's own draw
--- (`pos`); each one after re-forms somewhere new.
---@param game Meridian
---@param baseSeed GameSeed
---@param zone ResourceZone|nil the zone itself, left out of the clearance check
---@param id integer
---@param gen integer
---@param kind ZoneKind
---@param pos { x: number, y: number, z: number } the first cloud's place
---@return { x: number, y: number, z: number }
function ResourceZones:placeFor(game, baseSeed, zone, id, gen, kind, pos)
    if gen <= 0 then return pos end
    ---@type ResourceZone[]
    local others = {}
    for _, z in ipairs(self.zones) do
        if z ~= zone then others[#others + 1] = z end
    end
    return pickZonePosition(game, RNG.Create(baseSeed + id * 104729 + gen * 7919), others, kind)
end

---@param kind ZoneKind
---@param typeName string
---@param names string[]|nil
---@param seed GameSeed the zone's own
---@param id integer
---@param gen integer
---@return string
local function zoneName(kind, typeName, names, seed, id, gen)
    if names and #names > 0 then return names[RNG.Create(seed):getInt(1, #names)] end
    return string.format("%s %s-%d", typeName, ResourceZones.KINDS[kind].letter, id + gen * 10)
end

--- When a rift that opened at `openedAt` closes by itself.
---@param seed GameSeed
---@param openedAt number
---@return number
local function riftFadesAt(seed, openedAt)
    local life = cfg().rift.lifetime
    return openedAt + life[1] + RNG.Create(seed + 5):getUniform() * (life[2] - life[1])
end

--- A spent zone re-forms: a fresh cloud of the same kind somewhere else in
--- the system, full and uncharted.
---@param zone ResourceZone
---@param game Meridian
function ResourceZones:reform(zone, game)
    self:despawnVisuals(zone)
    if zone.anchorEntity and zone.anchorEntity:isValid() then
        Registry:destroyEntity(zone.anchorEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    zone.anchorEntity, zone.anchorBody = nil, nil
    zone.gen = (zone.gen or 0) + 1
    zone.position = self:placeFor(game, zone.baseSeed, zone, zone.id, zone.gen, zone.kind, zone.position)
    zone.seed = zone.baseSeed + zone.id * 43 + zone.gen * 977
    zone.name = zoneName(zone.kind, zone.typeName, zone.names, zone.seed, zone.id, zone.gen)
    zone.remaining = zone.capacity
    zone.restless, zone.rakedAt = 0, nil
    zone.fadesAt = zone.kind == "rift" and riftFadesAt(zone.seed, now()) or nil
    zone.spentAt = nil
    zone.fade = nil
    zone.discovered = false
    zone.gasStage = 0
    zone.radius, zone.currentRadius, zone.targetRadius = zone.baseRadius, zone.baseRadius, zone.baseRadius
    self:ensureAnchor(zone)
    self:syncPersisted(zone)
end

---@param zone ResourceZone
function ResourceZones:ensureAnchor(zone)
    if not (zone.anchorEntity and zone.anchorEntity:isValid()) then
        local entity = PhysicalEntity(
            zone.kind == "gas" and "GasField" or zone.kind == "rift" and "Rift" or "RadiationAnomaly",
            zone.seed,
            PhysicsComponents.RigidBody()
        )
        local rb = RigidBody.CreateSphere()
        rb:setKinematic(true)
        rb:setCollidable(false)
        rb:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
        rb:setScale(zone.radius * 0.25)
        entity:get(PhysicsComponents.RigidBody):setRigidBody(rb)
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
            tr:setScale(zone.radius * 0.25)
        end
        zone.anchorEntity = entity
        zone.anchorBody = rb
    end
end

---@param zone ResourceZone
function ResourceZones:spawnVisuals(zone)
    if zone.visualEntity and zone.visualEntity:isValid() then return end
    -- Harvested dry (and done fading): nothing to see
    if spent(zone) and not zone.fade then return end
    local c = zone.color
    local lightColor = Color(c[1], c[2], c[3], 1.0)
    local curRad = zone.currentRadius or zone.radius
    local lightRadius = curRad * 1.45
    local lightIntensity = zone.kind == "gas" and 2.6 or 4.5

    ---@type Entity
    local entity
    if zone.kind == "gas" then
        if not gasSphereMesh then
            gasSphereMesh = Primitive.IcoSphere(3, 1.0)
        end
        local Materials = require("Shared.Registries.Materials")
        local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
        local mat = Materials.GasCloud:instance()
        local p = mat:params()
        local ac = zone.accent or {
            math.min(1.0, c[1] * 0.6 + 0.45),
            math.min(1.0, c[2] * 0.6 + 0.45),
            math.min(1.0, c[3] * 0.6 + 0.45),
        }
        p.primaryColor = Vec3f(c[1], c[2], c[3])
        p.accentColor  = Vec3f(ac[1], ac[2], ac[3])
        p.seed         = tonumber(zone.seed % 65536) + 1.0
        p.density      = 1.10
        PlanetMaterials.bindSceneDepth(mat)

        entity = PhysicalEntity(
            "GasCloudVisual",
            zone.seed + 5000,
            PhysicsComponents.RigidBody(),
            RenderingComponents.PointLight(lightColor, lightRadius, lightIntensity),
            RenderingComponents.Render({ { mesh = gasSphereMesh, material = mat } })
        )
        local vpos = Position(zone.position.x, zone.position.y, zone.position.z)
        local vrb = RigidBody.CreateSphere()
        vrb:setKinematic(true)
        vrb:setCollidable(false)
        vrb:setPos(vpos)
        vrb:setScale(curRad)
        entity:get(PhysicsComponents.RigidBody):setRigidBody(vrb)
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(vpos)
            tr:setScale(curRad)
        end
        zone.visualBody = vrb
        gasZonesByEntity[entity] = zone
    else
        local rift = zone.kind == "rift"
        entity = PhysicalEntity(
            rift and "RiftVisual" or "PulsarVisual",
            zone.seed + 5000,
            RenderingComponents.PointLight(lightColor, lightRadius, lightIntensity),
            RenderingComponents.Render(rift and require("Modules.Exploration.Managers.Rifts").renderer(zone)
                or makeRadiationRenderer(zone))
        )
        local tr = entity:get(PhysicsComponents.Transform)
        if tr then
            tr:setPos(Position(zone.position.x, zone.position.y, zone.position.z))
        end
    end

    zone.visualEntity = entity
    zone.lightIntensity = lightIntensity
end

--- A zone just harvested dry: it starts to fade (`update`), and its label
--- goes now.
---@param zone ResourceZone
---@param game Meridian|nil nil: nothing is said of it
function ResourceZones:beginFade(zone, game)
    if zone.fade then return end
    zone.fade = 1
    if zone.kind == "gas" then
        zone.targetRadius = (zone.baseRadius or zone.radius) * 0.22
        zone.harvestPulse = 1.0
    end
    if game then
        game:notify(string.format("%s is spent: %s.", zone.name, ResourceZones.KINDS[zone.kind].gone),
            { 0.70, 0.78, 0.85 })
    end
end

--- Each frame: smoothly contract gas clouds toward their harvested target
--- radius, decay siphon filament pulses, and fade out spent zones.
---@param dt number
function ResourceZones:updateFades(dt)
    local step = dt > 0 and (1.0 - math.exp(-3.2 * dt)) or 1.0
    for _, z in ipairs(self.zones) do
        local visual = z.visualEntity and z.visualEntity:isValid() and z.visualEntity
        if z.kind == "gas" then
            if (z.harvestPulse or 0) > 0 then
                z.harvestPulse = math.max(0.0, z.harvestPulse - 1.35 * dt)
            end
            local target = z.targetRadius or z.radius
            local cur = z.currentRadius or z.radius
            if math.abs(cur - target) > 0.002 then
                cur = cur + (target - cur) * step
                if math.abs(cur - target) < 0.004 then cur = target end
                z.currentRadius = cur
                z.radius = cur
                if z.visualBody then z.visualBody:setScale(cur) end
                if visual then
                    local tr = visual:get(PhysicsComponents.Transform)
                    if tr then tr:setScale(cur) end
                end
                if z.anchorBody then z.anchorBody:setScale(cur * 0.25) end
                if z.anchorEntity and z.anchorEntity:isValid() then
                    local atr = z.anchorEntity:get(PhysicsComponents.Transform)
                    if atr then atr:setScale(cur * 0.25) end
                end
            end
            if visual and not z.fade then
                local light = visual:get(RenderingComponents.PointLight)
                if light then
                    local fill = math.max(0.25, z.remaining / math.max(1, z.capacity))
                    local pulseBoost = 1.0 + 0.35 * (z.harvestPulse or 0)
                    light:setIntensity((z.lightIntensity or 2.6) * fill * pulseBoost)
                end
            end
        end
        if z.fade then
            z.fade = z.fade - dt / FADE_TIME
            if z.fade <= 0 then
                z.fade = nil
                self:despawnVisuals(z)
            elseif visual then
                local light = visual:get(RenderingComponents.PointLight)
                if light then light:setIntensity((z.lightIntensity or 1) * z.fade * z.fade) end
            end
        end
    end
end

---@param zone ResourceZone
function ResourceZones:despawnVisuals(zone)
    local ve = zone.visualEntity
    if ve and ve:isValid() then
        gasZonesByEntity[ve] = nil
        Registry:destroyEntity(ve, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    zone.visualEntity = nil
    zone.visualBody = nil
end

---@param zone ResourceZone|nil
---@param game Meridian|nil
---@param silent boolean|nil
function ResourceZones:discoverZone(zone, game, silent)
    if not zone or zone.discovered then return end
    zone.discovered = true
    self:ensureAnchor(zone)
    self:syncPersisted(zone)
    local def = itemByName(zone.primaryItem)
    local sysId = zone.systemId or (game and game.currentSystemId) or self.currentSystemId
    if def and sysId then
        local surveyKind = ResourceZones.KINDS[zone.kind].survey
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(sysId, def.id, surveyKind, 0, game)
    end
    if not silent and game then
        FeedbackCue.emit("discovery_zone")
        require("Modules.Progression.ProfessionTracks"):addXp("explorer", 12, game)
        game:notify(string.format("%s discovered: %s (%s)", ResourceZones.KINDS[zone.kind].label, zone.name,
            zone.primaryItem), zone.color)
    end
end

--- The seed a system's zones come from.
---@param game Meridian
---@param systemId integer
---@return GameSeed
local function zoneSeed(game, systemId)
    local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[systemId]
    return (sys and sys.seed or game.seed or 42) + 441299 + systemId * 6133
end

--- Put a zone into the system being played, as it was left.
---@param game Meridian
---@param z SurveyedZone
---@param id integer
---@param pos { x: number, y: number, z: number } its first cloud's place
---@param torn TornRift|nil
function ResourceZones:place(game, z, id, pos, torn)
    local kind, typeDef, radius, coreRadius, capacity = z.kind, z.type, z.radius, z.coreRadius, z.capacity
    local baseSeed = zoneSeed(game, self.currentSystemId)
    local key = zoneKey(self.currentSystemId, id)
    local saved = self.persisted[key]
    local gen = saved and saved.gen or 0
    -- A rift nobody worked closed by itself in the meantime
    if saved and saved.fadesAt and not saved.spentAt and now() >= saved.fadesAt then
        saved.remaining, saved.spentAt = 0, saved.fadesAt
    end
    -- Run dry long enough ago: a new cloud has formed somewhere else
    if saved and respawnDue(key, gen, saved.spentAt) then
        gen = gen + 1
        saved = { discovered = false, remaining = capacity, gen = gen }
        self.persisted[key] = saved
    end
    pos = self:placeFor(game, baseSeed, nil, id, gen, kind, pos)
    local remaining = saved and saved.remaining ~= nil and saved.remaining or capacity

    local stage, scaleMult = 0, 1.0
    if kind == "gas" then
        stage, scaleMult = gasStageAndScale(remaining, capacity)
    end
    local liveRadius = kind == "gas" and (radius * scaleMult) or radius
    local seed = baseSeed + id * 43 + gen * 977

    ---@type ResourceZone
    local zone = {
        id = id,
        key = key,
        systemId = self.currentSystemId,
        seed = seed,
        kind = kind,
        name = zoneName(kind, typeDef.name, typeDef.names, seed, id, gen),
        typeName = typeDef.name,
        names = typeDef.names,
        baseSeed = baseSeed,
        gen = gen,
        spentAt = saved and saved.spentAt or nil,
        primaryItem = typeDef.item,
        secondaryItem = typeDef.secondary,
        color = typeDef.color,
        accent = typeDef.accent,
        position = pos,
        baseRadius = radius,
        radius = liveRadius,
        currentRadius = liveRadius,
        targetRadius = liveRadius,
        gasStage = stage,
        harvestPulse = 0.0,
        coreRadius = coreRadius,
        capacity = capacity,
        remaining = remaining,
        discovered = saved and saved.discovered == true or false,
        loudness = ResourceZones.KINDS[kind].loudness,
        restless = 0,
        fadesAt = kind == "rift" and (torn and torn.fadesAt or saved and saved.fadesAt or riftFadesAt(seed, now()))
            or nil,
        torn = torn and true or nil,
        bounty = typeDef.bounty,
        relics = typeDef.relics,
        anchorEntity = nil,
        anchorBody = nil,
        visualEntity = nil,
    }
    self:ensureAnchor(zone)
    self.zones[#self.zones + 1] = zone
    if kind == "rift" then self:syncPersisted(zone) end
end

---@param game Meridian
---@param t TornRift
function ResourceZones:placeTorn(game, t)
    for _, td in ipairs(ExplorationData.zones().rift.types) do
        if td.name == t.typeName then
            self:place(game, { kind = "rift", type = td, radius = t.radius, coreRadius = 0.3, capacity = t.capacity },
                TORN_ID + t.id, { x = t.x, y = t.y, z = t.z }, t)
        end
    end
end

--- Populate deterministic Gas Fields and Pulsar/Radiation Anomalies for this system.
---@param game Meridian
function ResourceZones:enterSystem(game)
    self:clear()
    if not game or not game:isTravelGame() then return end
    self.currentSystemId = game.currentSystemId or 1
    self.siphonVisualEntity = PhysicalEntity(
        "GasSiphonVortexVisual",
        (game.seed or 42) + 88123,
        RenderingComponents.Render(renderGasSiphonVortex)
    )

    local rng = RNG.Create(zoneSeed(game, self.currentSystemId))

    local hostility = 0
    if game.currentHostility then
        local _, h = game:currentHostility()
        hostility = math.floor(tonumber(h) or 0)
    end

    -- What is here comes from the system's survey (known from anywhere);
    -- where each lies, from this system's own draw
    local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[self.currentSystemId]
    for i, z in ipairs(ExplorationData.survey(sys and sys.seed or game.seed or 42, self.currentSystemId, hostility)) do
        self:place(game, z, i, pickZonePosition(game, rng, self.zones, z.kind))
    end
    -- And what jumps have torn open since
    for _, t in ipairs(self:tornIn(self.currentSystemId)) do self:placeTorn(game, t) end
end

--- Return the Gas Field the ship is currently inside (plus 0..1 core depth).
---@param shipPos Position|nil
---@return ResourceZone|nil, number
function ResourceZones:activeGasZone(shipPos)
    if not shipPos then return nil, 0 end
    for _, z in ipairs(self.zones) do
        if z.kind == "gas" and z.remaining > 0 then
            local liveRad = z.currentRadius or z.radius
            local d = distance3(shipPos, z.position)
            -- Small 8% wispy fringe buffer so shrinking clouds tighten smoothly
            if d <= liveRad * 1.08 then
                local depth = math.max(0, math.min(1, 1 - d / math.max(0.1, liveRad)))
                return z, depth
            end
        end
    end
    return nil, 0
end

--- Return the Radiation Anomaly the ship is currently inside (plus 1..maxYieldMult intensity and 0..1 heat).
---@param shipPos Position|nil
---@return ResourceZone|nil, number, number
function ResourceZones:activeRadiationZone(shipPos)
    if not shipPos then return nil, 1, 0 end
    local rc = cfg().radiation
    for _, z in ipairs(self.zones) do
        if z.kind == "radiation" and z.remaining > 0 then
            local d = distance3(shipPos, z.position)
            if d <= z.radius then
                local span = math.max(0.1, z.radius - z.coreRadius)
                local heat = math.max(0.05, math.min(1, 1 - math.max(0, d - z.coreRadius) / span))
                local intensity = 1.0 + (rc.maxYieldMult - 1.0) * heat
                return z, intensity, heat
            end
        end
    end
    return nil, 1, 0
end

--- Execute one Nebula Siphon harvest cycle.
---@param game Meridian
---@param zone ResourceZone the gas cloud
---@param units integer|nil units a cycle
---@return boolean ok, integer|nil take units of the cloud's gas taken
function ResourceZones:scoopCycle(game, zone, units)
    if not zone or zone.remaining < 1 then return false end
    local def = itemByName(zone.primaryItem)
    if not def then return false end
    local hold = PlayerCargo:get()
    local room = hold:getRoomFor(def.id)
    if room < 1 then
        game:notify("Nebula Siphon paused: cargo hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return false
    end
    local take = math.min(units or 2, math.floor(zone.remaining), room)
    if take < 1 then return false end
    PlayerCargo:add(def.id, take)
    local survey = require("Modules.Exploration.Managers.SystemSurveyLog")
    local sysId = game and game.currentSystemId or 1
    survey:recordResource(sysId, def.id, "gas", take, game)
    zone.remaining = math.max(0, zone.remaining - take)

    -- Shrink cloud radius smoothly & pulse luminous filaments on every harvest
    -- cycle (with a stronger surge whenever crossing a 25% depletion interval)
    local prevStage = zone.gasStage or 0
    local newStage, scaleMult = gasStageAndScale(zone.remaining, zone.capacity)
    zone.gasStage = newStage
    zone.targetRadius = (zone.baseRadius or zone.radius) * scaleMult
    if newStage > prevStage and newStage < 4 then
        zone.harvestPulse = 1.0
    else
        zone.harvestPulse = math.max(zone.harvestPulse or 0, 0.42)
    end
    if spent(zone) then self:beginFade(zone, game) end

    -- Occasional secondary gas trace
    local extraMsg = ""
    if zone.secondaryItem and math.random() < 0.35 then
        local sec = itemByName(zone.secondaryItem)
        if sec and hold:getRoomFor(sec.id) >= 1 then
            PlayerCargo:add(sec.id, 1)
            survey:recordResource(sysId, sec.id, "gas", 1, game)
            extraMsg = string.format(", +1 %s", sec.displayName)
        end
    end

    self:syncPersisted(zone)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(4, take * 2), game)
    -- The harvest readout shows the take; only a trace of something else is logged
    if extraMsg ~= "" then game:logMessage("Trace caught" .. extraMsg .. ".", zone.color) end
    return true, take
end

--- Execute one Sunwell Collector harvest cycle.
---@param game Meridian
---@param zone ResourceZone the radiation zone
---@param units integer|nil units a cycle, before intensity
---@param intensity number|nil how deep in the zone (1 = the edge)
---@return boolean ok, integer|nil take units taken
function ResourceZones:collectCycle(game, zone, units, intensity)
    if not zone or zone.remaining < 1 then return false end
    local def = itemByName(zone.primaryItem)
    if not def then return false end
    local hold = PlayerCargo:get()
    local room = hold:getRoomFor(def.id)
    if room < 1 then
        game:notify("Sunwell Collector paused: cargo hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return false
    end
    local scaled = math.max(1, math.floor((units or 1) * (intensity or 1) + 0.5))
    local take = math.min(scaled, math.floor(zone.remaining), room)
    if take < 1 then return false end
    PlayerCargo:add(def.id, take)
    local survey = require("Modules.Exploration.Managers.SystemSurveyLog")
    local sysId = game and game.currentSystemId or 1
    survey:recordResource(sysId, def.id, "solar", take, game)
    zone.remaining = math.max(0, zone.remaining - take)
    if spent(zone) then self:beginFade(zone, game) end

    local extraMsg = ""
    if zone.secondaryItem and math.random() < (0.25 + 0.25 * math.min(1, (intensity or 1) - 1)) then
        local sec = itemByName(zone.secondaryItem)
        if sec and hold:getRoomFor(sec.id) >= 1 then
            PlayerCargo:add(sec.id, 1)
            survey:recordResource(sysId, sec.id, "solar", 1, game)
            extraMsg = string.format(", +1 %s", sec.displayName)
        end
    end

    self:syncPersisted(zone)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(8, take * 4), game)
    -- The harvest readout shows the take; only a trace of something else is logged
    if extraMsg ~= "" then game:logMessage("Trace caught" .. extraMsg .. ".", zone.color) end
    return true, take
end

--- Per-frame update: discovery, visual streaming, and cosmic radiation hazard.
---@param game Meridian|nil
---@param dt number
function ResourceZones:update(game, dt)
    if not game or not game:isTravelGame() or #self.zones == 0 then return end
    self.clock = self.clock + (dt or 0)
    self:updateFades(dt or 0)
    local shipPos = game:shipPosition()
    if not shipPos then return end

    -- Radiation hazard when inside a Pulsar / Radiation Anomaly
    if not game.docked and not game.jump and not game.playerDead and not game.debugGod then
        local radZone, _, heat = self:activeRadiationZone(shipPos)
        if radZone then
            local rc = cfg().radiation
            local ship = game.playerShip
            local defense = ship and ship:get(ConstructComponents.Defense)
            local health = ship and ship:get(CoreComponents.Health)
            -- How far into the burning core: 0 anywhere in the safe outer band
            local burning = math.max(0, (heat - rc.safeHeat) / (1 - rc.safeHeat))
            local shieldLeft = defense and defense:getCurrentShield() or 0
            if burning > 0 and ship then
                local drain = rc.shieldDrain * (burning ^ 1.4) * dt
                local damage, hullDamage = 0, 0
                local shieldBroke, hullCrossed = false, false
                if defense and shieldLeft > 0 then
                    local nextShield = math.max(0, shieldLeft - drain)
                    defense:setCurrentShield(nextShield)
                    damage = shieldLeft - nextShield
                    shieldBroke = nextShield <= 0
                elseif health then
                    local burn = rc.hullBurn * burning * dt
                    local hp = health:getCurrentHealth()
                    local maxHp = health:getMaxHealth()
                    local nextHp = math.max(1, hp - burn)
                    health:setCurrentHealth(nextHp)
                    damage = hp - nextHp
                    hullDamage = damage
                    if maxHp > 0 then
                        local prevFrac = hp / maxHp
                        local nextFrac = nextHp / maxHp
                        for _, th in ipairs({ 0.75, 0.5, 0.25 }) do
                            if prevFrac > th and nextFrac <= th then
                                hullCrossed = true
                                break
                            end
                        end
                    end
                end
                if damage > 0 then
                    self.radPendingDamage = self.radPendingDamage + damage
                    self.radPendingHull = self.radPendingHull + hullDamage
                    self.radReportTimer = self.radReportTimer - dt
                    if shieldBroke or hullCrossed or self.radReportTimer <= 0 then
                        CombatLog:reportHazard(ship, "Cosmic radiation", self.radPendingDamage,
                            self.radPendingHull, false, game.simTime)
                        self.radPendingDamage = 0
                        self.radPendingHull = 0
                        self.radReportTimer = 0.5
                    end
                end
            else
                self.radReportTimer = 0
                self.radPendingDamage = 0
                self.radPendingHull = 0
            end
            self.radWarnTimer = self.radWarnTimer - dt
            if burning <= 0 then
                -- Say once on the way in that out here is safe
                if not self.radSafeSaid then
                    self.radSafeSaid = true
                    game:notify("A radiation zone: the outer band is safe, the core burns through shields.",
                        { 0.85, 0.55, 1.00 })
                end
                self.radWarnTimer = 0
            elseif self.radWarnTimer <= 0 then
                self.radWarnTimer = 4.5
                if shieldLeft <= 5 then
                    game:notify("Radiation: the shields are down and the hull is burning. Get out of the core.",
                        { 1.0, 0.28, 0.25 })
                    ShipVoice.play("radiation_critical")
                else
                    game:notify("The radiation core: your shields are soaking it up, for now.", { 0.85, 0.55, 1.00 })
                    ShipVoice.play("radiation_high")
                end
            end
        else
            self.radWarnTimer = 0
            self.radSafeSaid = false
            self.radReportTimer = 0
            self.radPendingDamage = 0
            self.radPendingHull = 0
        end
    end

    -- Periodic sensor discovery & visual streaming
    self.scanTimer = self.scanTimer - dt
    if self.scanTimer > 0 then return end
    self.scanTimer = cfg().scanInterval

    local c = cfg()
    -- Listening alone charts only what is close; further out it takes a scan
    local identifyAt = c.identifyRange * game:fitStat("scanRange", 1) * Config.game.sensors.scan.passiveShare
    for _, z in ipairs(self.zones) do
        -- A cloud that ran dry long enough ago forms again elsewhere
        if z.remaining < 1 and not z.fade and not z.torn and respawnDue(z.key, z.gen or 0, z.spentAt) then
            self:reform(z, game)
        end
        local d = distance3(shipPos, z.position)
        local spectrometer = z.kind == "rift" and game:fitStat("riftSight", 0) > 0
        if not z.discovered and not spent(z) and d <= identifyAt * (spectrometer and c.rift.spectrometerReach or 1) then
            self:discoverZone(z, game, false)
        end
        if d <= c.streamRange then
            self:spawnVisuals(z)
        elseif d > c.streamRange * 1.4 then
            self:despawnVisuals(z)
        end
    end
end

--- The base range it is charted from by a scan's strength 1 (Config:
--- the exploration data's identify_range), before the fit's scanRange.
---@return number
function ResourceZones:identifyRange()
    return cfg().identifyRange
end

--- Where the zones not found yet roughly are, for the system map.
---@return MapArea[]
function ResourceZones:mapAreas()
    local MapAreas = require("Modules.Exploration.MapAreas")
    ---@type MapArea[]
    local out = {}
    for _, z in ipairs(self.zones) do
        if not z.discovered and not spent(z) then
            out[#out + 1] = MapAreas.around(z.position, z.seed, ResourceZones.KINDS[z.kind].reading, z.color)
        end
    end
    return out
end

--- Sensor signatures & discovered zone entries for SystemMap and HUD markers.
---@param game Meridian|nil
---@return ResourceZoneMapEntry[]
function ResourceZones:mapEntries(game)
    ---@type ResourceZoneMapEntry[]
    local out = {}
    if not game or #self.zones == 0 then return out end
    local here = game:shipPosition()
    if not here then return out end
    local c = cfg()
    local scan = game:fitStat("scanRange", 1)
    local reach = game:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, game:fitStat("signatureAccuracy", 1))
    local sCfg = Config.game.sensors

    for _, z in ipairs(self.zones) do
        if z.anchorEntity and z.anchorEntity:isValid() and not spent(z) then
            local d = distance3(here, z.position)
            if z.discovered then
                out[#out + 1] = {
                    entity = z.anchorEntity,
                    position = z.position,
                    label = z.remaining > 0 and z.name or (z.name .. " (Depleted)"),
                    color = z.remaining > 0 and z.color or { 0.45, 0.50, 0.55 },
                    resourceZone = true,
                    zoneKind = z.kind,
                    discovered = true,
                    zone = z,
                }
            else
                local detectAt = c.detectRange * scan * reach * (0.4 + z.loudness)
                if d <= detectAt then
                    local noise = math.min(d * sCfg.noiseShare * 0.8, sCfg.maxNoise) / accuracy
                    local trackKey = "zone:" .. z.key
                    local offset, track = SignalTracker:observe({
                        key = trackKey, kind = "zone", entity = z.anchorEntity, subject = z, pos = z.position,
                        here = here, noise = noise, identifyAt = c.identifyRange * scan, seed = z.seed,
                        label = ResourceZones.KINDS[z.kind].signal,
                        loudness = z.loudness, now = game.simTime or 0,
                    })
                    out[#out + 1] = {
                        entity = z.anchorEntity,
                        position = z.position,
                        signature = true,
                        resourceZone = true,
                        zoneKind = z.kind,
                        loudness = z.loudness,
                        label = ResourceZones.KINDS[z.kind].signal,
                        color = z.color,
                        offset = offset,
                        uncertainty = track.shownSigma or track.sigma,
                        trackKey = trackKey,
                        zone = z,
                    }
                end
            end
        end
    end
    return out
end

--- Overview entries for discovered gas fields & radiation anomalies.
---@param shipPos Position|nil
---@return OverviewEntry[]
function ResourceZones:overviewEntries(shipPos)
    ---@type OverviewEntry[]
    local out = {}
    if not shipPos then return out end
    for _, z in ipairs(self.zones) do
        if z.discovered and z.anchorEntity and z.anchorEntity:isValid() and not spent(z) then
            local d = distance3(shipPos, z.position)
            out[#out + 1] = {
                entity = z.anchorEntity,
                name = z.remaining > 0
                    and string.format("%s (%s)", z.name, z.primaryItem)
                    or (z.name .. " (Depleted)"),
                kind = z.kind == "gas" and "Gas Field" or z.kind == "rift" and "Rift" or "Radiation",
                category = "resource",
                distance = math.max(0, d - z.radius),
                radius = z.radius,
                color = z.remaining > 0 and z.color or { 0.45, 0.50, 0.55 },
                resourceZone = z,
            }
        end
    end
    return out
end

---@return table<string, ResourceZonePersisted>
function ResourceZones:save()
    ---@type table<string, ResourceZonePersisted>
    local out = {}
    for k, v in pairs(self.persisted) do
        out[k] = {
            discovered = v.discovered == true,
            remaining = v.remaining,
            spentAt = v.spentAt,
            gen = v.gen,
            fadesAt = v.fadesAt,
        }
    end
    return out
end

---@param data table<string, { discovered: boolean, remaining: number|nil, spentAt: number|nil, gen: integer|nil, fadesAt: number|nil }>
function ResourceZones:restore(data)
    self.persisted = {}
    for k, v in pairs(data) do
        self.persisted[k] = {
            discovered = v.discovered, remaining = v.remaining, spentAt = v.spentAt, gen = v.gen, fadesAt = v.fadesAt,
        }
    end
end

---@return TornRiftsSave
function ResourceZones:saveTorn()
    ---@type TornRift[]
    local list = {}
    for i, t in ipairs(self.torn.list) do
        list[i] = {
            id = t.id, systemId = t.systemId, x = t.x, y = t.y, z = t.z, radius = t.radius,
            capacity = t.capacity, typeName = t.typeName, fadesAt = t.fadesAt,
        }
    end
    return { seq = self.torn.seq, list = list }
end

---@param data TornRiftsSave
function ResourceZones:restoreTorn(data)
    self.torn = { seq = data.seq, list = {} }
    for i, t in ipairs(data.list) do self.torn.list[i] = t end
end

return ResourceZones
