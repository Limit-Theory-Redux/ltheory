---Weapon tracking: per-mount target-point sampling and intercept solutions.
---
---Consumes the AI-selected targets (battery focus or per-mount assignments)
---and produces ready/fireSolution state consumed by WeaponSystem:update.
---See AIWeaponSystem.lua header for the owned tick order.
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local ProceduralCatalog = require("Shared.Content.ProceduralCatalog")
local ffi = require("ffi")

---@class WeaponTrackingSystem
---@field time number|nil
---@field frame integer|nil
---@field shared table<string, table<string, ContactTrack>>|nil
---@overload fun(): WeaponTrackingSystem
local WeaponTrackingSystem = Class("WeaponTrackingSystem", function() end)

local ROOT_EPSILON = 0.000001
local DEFAULT_SAMPLE_RATE = 12.0
local DEFAULT_VELOCITY_RESPONSE = 0.75
local DEFAULT_ACCELERATION_RESPONSE = 0.35
local DEFAULT_PREDICTION_HORIZON = 8.0
-- The intercept solver's result (`Intercept.Solve`): time, point, next warm time.
---@type number[]
local interceptOut = ffi.new("double[5]")
-- A track step's result (`Intercept.StepTrack`): position, velocity, acceleration, confidence.
---@type number[]
local stepOut = ffi.new("double[10]")

-- Reusable FFI scratch buffers for `AimField:aim` / `AimField:point` (zero per-mount allocations).
-- Input layout (34 doubles): [0..3] point time/facing/motion, [4..16] track pos/vel/acc/angVel/conf,
-- [17..22] shotSpeed/horizon/range/turnFloor/turnLimit/damping, [23..24] spread/jitter,
-- [25..33] dt/yaw/pitch/yawMin/yawMax/pitchMin/pitchMax/traverseRate/aimTolerance.
-- Output layout (29 doubles): [0..2] src, [3..5] tgt, [6] hasLocal, [7..9] loc, [10] hasSolution,
-- [11..12] solTime/solConf, [13..15] aim, [16..18] off, [19..20] ang, [21..27] turret state, [28] warmTime.
local AIM_INPUTS = 34
local OUT_SIZE = 29
local IN_RANGE = 19

local DEFAULT_MOTION_AMPLITUDE = 0.05
local DEFAULT_MOTION_FREQUENCY = 0.5

---@type number[]
local aimIn = ffi.new("double[?]", AIM_INPUTS)
---@type number[]
local aimOut = ffi.new("double[?]", OUT_SIZE)

---Return the battery's `AimField`, lazily creating it when `AimField` is available
---(or returning `nil` in minimal headless harnesses that do not load `libphx`).
---@param state WeaponBattery
---@return AimField|nil
local function getAimField(state)
    local field = state.aimField
    if field ~= nil then
        return field
    end
    if AimField and AimField.Create then
        field = AimField.Create()
        state.aimField = field
        return field
    end
    return nil
end

local EMPTY = {}
---@type Quat|nil
local identityQuat = nil

---A contact's filtered motion (`Intercept.StepTrack`), kept per battery or shared by filter settings.
---@class ContactTrack
---@field position Position
---@field velocity Vec3f
---@field acceleration Vec3f
---@field rotation Quat
---@field angularVelocity Vec3f
---@field age number
---@field samples integer
---@field confidence number
---@field frameSerial integer|nil the battery turn it last stepped on (a battery's own tracks)
---@field time number|nil the weapons' clock when it last stepped (shared tracks)
---@field frame integer|nil the weapons' frame it last stepped on (shared tracks)

---A turret's tracking settings: its weapon's, overridden by its tracking module's and its component's.
---@class WeaponTrackingConfig
---@field sampleRate number
---@field velocityResponse number
---@field accelerationResponse number
---@field predictionHorizon number
---@field aimTolerance number
---@field traverseRate number
---@field confidenceFloor number
---@field turnRateFloor number
---@field turnRateLimit number
---@field predictionDamping number
---@field filterKey string|nil its filter settings as one key (filterKeyOf)

---Where a shot meets its target (`WeaponTrackingSystem:solveIntercept`).
---@class WeaponIntercept
---@field time number
---@field position Position
---@field confidence number
---@field model string

---Where a mount's next shot goes: the intercept with the weapon's spread, and a beam's sway.
---@class WeaponFireSolution
---@field time number seconds to the intercept
---@field position Position the aimed point, spread applied
---@field aimOffset Vec3f the spread's offset
---@field aimAngles Vec3f the spread's angles
---@field targetPoint Position the point on the contact aimed at
---@field targetPointLocal Vec3f|nil that point in the contact's own axes
---@field swayPhase number
---@field swayTime number|nil
---@field swayBasis BeamSwayBasis|nil
---@field confidence number
---@field model string how it was solved (WeaponIntercept.model)

---A mount's last intercept time, to start the next solve from.
---@class WeaponInterceptWarm
---@field time number|nil

-- (x, y, z) turned by the unit quaternion (qx, qy, qz, qw).
---@param qx number
---@param qy number
---@param qz number
---@param qw number
---@param x number
---@param y number
---@param z number
---@return number, number, number
local function rotate(qx, qy, qz, qw, x, y, z)
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + (qy * tz - qz * ty), y + qw * ty + (qz * tx - qx * tz), z + qw * tz + (qx * ty - qy * tx)
end

---@param value Vec3f
---@return Vec3f
local function copyVector(value)
    return Vec3f(value.x, value.y, value.z)
end

-- World positions stay in double precision: in a star system the ships are
-- millions of units from the origin, where a Vec3f is kilometres off.
---@param value Position
---@return Position
local function copyPosition(value)
    return Position(value.x, value.y, value.z)
end

---@param body RigidBody
---@return Vec3f
local function getBodyVelocity(body)
    return copyVector(body:getVelocity())
end

---@param body RigidBody
---@return Vec3f
local function getBodyAngularVelocity(body)
    return copyVector(body:getVelocityA())
end

-- A turret's merged tracking config, while its weapon, its own module stats and its component's
-- stay the same tables: merging them anew for every mount each frame was a large share of tracking.
---@type table<TurretComponent, { weapon: WeaponDefinition, component: WeaponTrackingComponent, moduleStats: table<string, number>|nil, turretStats: table<string, number>|nil, config: WeaponTrackingConfig }>
local configCache = setmetatable({}, { __mode = "k" })

---@param weapon WeaponDefinition
---@param turret TurretComponent
---@param component WeaponTrackingComponent
---@return WeaponTrackingConfig
local function buildTrackingConfig(weapon, turret, component)
    ---@type table<string, number>
    local merged = {}
    if weapon.tracking then
        for key, value in pairs(weapon.tracking --[[@as table<string, number>]]) do
            merged[key] = value
        end
    end
    local moduleRecord = turret.trackingModuleRef
        and ProceduralCatalog:resolve(turret.trackingModuleRef)
    if moduleRecord and moduleRecord.stats then
        for key, value in pairs(moduleRecord.stats --[[@as table<string, number>]]) do
            merged[key] = value
        end
    end
    for key, value in pairs(turret.trackingModuleStats or {}) do
        merged[key] = value
    end
    for key, value in pairs(component.moduleStats or {}) do
        merged[key] = value
    end

    ---@type WeaponTrackingConfig
    return {
        sampleRate = merged.sampleRate or DEFAULT_SAMPLE_RATE,
        velocityResponse = merged.velocityResponse or DEFAULT_VELOCITY_RESPONSE,
        accelerationResponse = merged.accelerationResponse or DEFAULT_ACCELERATION_RESPONSE,
        predictionHorizon = merged.predictionHorizon or DEFAULT_PREDICTION_HORIZON,
        aimTolerance = merged.aimTolerance or math.rad(0.5),
        traverseRate = merged.traverseRate or math.rad(90),
        confidenceFloor = merged.confidenceFloor or 0.05,
        turnRateFloor = merged.turnRateFloor or 0.0005,
        turnRateLimit = merged.turnRateLimit or 8.0,
        predictionDamping = merged.predictionDamping or 0.35,
    }
end

---@param weapon WeaponDefinition
---@param turret TurretComponent
---@param component WeaponTrackingComponent
---@return WeaponTrackingConfig
local function getTrackingConfig(weapon, turret, component)
    local cached = configCache[turret]
    if cached and cached.weapon == weapon and cached.component == component and cached.moduleStats == component.moduleStats
            and cached.turretStats == turret.trackingModuleStats then
        return cached.config
    end
    local config = buildTrackingConfig(weapon, turret, component)
    configCache[turret] = {
        weapon = weapon, component = component, moduleStats = component.moduleStats,
        turretStats = turret.trackingModuleStats, config = config,
    }
    return config
end

---@param turret TurretComponent
---@return WeaponDefinition|nil
local resolveWeapon = function(turret)
    return WeaponSystem:resolveWeapon(turret)
end

---@param component WeaponTrackingComponent
---@param targetKey string|nil
local function clearComponent(component, targetKey)
    component:reset(targetKey)
end

-- A new motion track for a contact, from its body as it is now.
---@param contactBody RigidBody
---@return ContactTrack
local function newTrack(contactBody)
    return {
        position = copyPosition(contactBody:getPos()),
        velocity = getBodyVelocity(contactBody),
        acceleration = Vec3f(0, 0, 0),
        rotation = contactBody:getRot(),
        angularVelocity = getBodyAngularVelocity(contactBody),
        age = 0,
        samples = 1,
        confidence = 0.2,
    }
end

-- One step of a contact's motion track (`Intercept.StepTrack`): its position now, and its velocity
-- and acceleration filtered over `dt`, the time since the track's last step. The track's vectors
-- are written in place: nothing is made.
---@param track ContactTrack
---@param contactBody RigidBody
---@param dt number
---@param config WeaponTrackingConfig
local function stepTrack(track, contactBody, dt, config)
    local c = contactBody:getPos()
    local m = contactBody:getVelocity()
    local p, v, a = track.position, track.velocity, track.acceleration
    local out = stepOut
    Intercept.StepTrack(p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, track.confidence or 0.2, c.x, c.y, c.z,
        m.x, m.y, m.z, dt, config.velocityResponse, config.accelerationResponse, config.sampleRate,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, out, 10)
    p.x, p.y, p.z = out[0], out[1], out[2]
    v.x, v.y, v.z = out[3], out[4], out[5]
    a.x, a.y, a.z = out[6], out[7], out[8]
    track.confidence = out[9]
    track.rotation = contactBody:getRot()
    local av = contactBody:getVelocityA()
    local trackAv = track.angularVelocity
    if trackAv then
        trackAv.x, trackAv.y, trackAv.z = av.x, av.y, av.z
    else
        track.angularVelocity = copyVector(av)
    end
    track.age = 0
    track.samples = (track.samples or 1) + 1
end

---Update (or create) the motion track for one contact in `state`'s own track store
---(`state.contactTracks`).
---@param state WeaponBattery
---@param contactBody RigidBody
---@param contactKey string
---@param dt number
---@param config WeaponTrackingConfig
---@return ContactTrack
function WeaponTrackingSystem:updateContactTrack(state, contactBody, contactKey, dt, config)
    local store = state.contactTracks
    if not store then
        store = {}
        state.contactTracks = store
    end

    -- Multiple mounts share contacts; the track must advance ONCE per sim
    -- frame or repeated same-frame calls see zero position delta and lerp
    -- velocity toward zero, destroying intercept leading.
    local frameSerial = state.aimStep or 0
    local track = store[contactKey]
    if track and track.frameSerial == frameSerial then
        return track
    end
    if not track then
        track = newTrack(contactBody)
        track.frameSerial = frameSerial
        store[contactKey] = track
        local keyList = state.contactTrackKeyList
        if not keyList then
            keyList = {}
            state.contactTrackKeyList = keyList
        end
        keyList[#keyList + 1] = contactKey
        return track
    end
    stepTrack(track, contactBody, dt, config)
    track.frameSerial = frameSerial
    return track
end

-- Seconds a shared track no battery asked for is kept, and how often (frames) they are looked over.
local SHARED_TRACK_TTL = 2.0
local SHARED_PRUNE_FRAMES = 120

-- A tracking config's filter settings as one key: tracks filtered alike are shared.
---@param config WeaponTrackingConfig
---@return string
local function filterKeyOf(config)
    local key = config.filterKey
    if not key then
        key = string.format("%g|%g|%g|%g|%g|%g", config.velocityResponse, config.accelerationResponse,
            config.sampleRate, config.predictionDamping or 0, config.turnRateFloor or 0, config.turnRateLimit or 0)
        config.filterKey = key
    end
    return key
end

---The weapons' clock, a frame on (`WeaponCombatSystem:update`, once a frame): the shared contact
---tracks step by it, and the ones no battery asked for in a while are dropped.
---@param dt number
function WeaponTrackingSystem:advance(dt)
    self.time = (self.time or 0) + dt
    self.frame = (self.frame or 0) + 1
    if self.shared and self.frame % SHARED_PRUNE_FRAMES == 0 then
        for _, tracks in pairs(self.shared) do
            for key, track in pairs(tracks) do
                if self.time - track.time > SHARED_TRACK_TTL then tracks[key] = nil end
            end
        end
    end
end

---The motion track of the contact `contactKey` (its entity's id), shared by every battery that
---aims at it with the same filter settings: a contact's motion is its own, so it is filtered once a
---frame for all of them (over the time since its last step: the batteries take turns), not once
---per battery.
---@param contactBody RigidBody
---@param contactKey string
---@param config WeaponTrackingConfig
---@return ContactTrack track
function WeaponTrackingSystem:contactTrack(contactBody, contactKey, config)
    local shared = self.shared
    if not shared then
        shared = {}
        self.shared = shared
    end
    local filterKey = filterKeyOf(config)
    local tracks = shared[filterKey]
    if not tracks then
        tracks = {}
        shared[filterKey] = tracks
    end
    local now, frame = self.time or 0, self.frame or 0
    local track = tracks[contactKey]
    if not track then
        track = newTrack(contactBody)
        track.time, track.frame = now, frame
        tracks[contactKey] = track
    elseif track.frame ~= frame then
        stepTrack(track, contactBody, now - track.time, config)
        track.time, track.frame = now, frame
    end
    return track
end

---A contact is gone: its shared tracks go.
---@param contactKey string
function WeaponTrackingSystem:forgetContact(contactKey)
    if not self.shared then return end
    for _, tracks in pairs(self.shared) do tracks[contactKey] = nil end
end

---Drops every shared track and starts the clock over (a new scene).
function WeaponTrackingSystem:clear()
    self.shared, self.time, self.frame = nil, 0, 0
end

-- A battery's mount RNG stream `name` for `seed`, from its start: the values a new generator gives,
-- the same each turn, without making one a turn.
---@param state WeaponBattery
---@param name string
---@param seed integer
---@return RNG
local function streamOf(state, name, seed)
    local streams = state.trackingStreams
    if not streams then
        streams = {}
        state.trackingStreams = streams
    end
    local stream = streams[name]
    if stream and stream.seed == seed then
        stream.rng:rewind()
        return stream.rng
    end
    local rng = RNG.Create(seed)
    assert(rng, "weapon tracking could not create deterministic mount RNG streams")
    streams[name] = { seed = seed, rng = rng }
    return rng
end

---A mount's warm-start record for the intercept solver (its last intercept's time), kept on the battery.
---@param state WeaponBattery
---@param mountId string
---@return WeaponInterceptWarm
function WeaponTrackingSystem:warmOf(state, mountId)
    local byMount = state.interceptWarm
    if not byMount then
        byMount = {}
        state.interceptWarm = byMount
    end
    local warm = byMount[mountId]
    if not warm then
        warm = {}
        byMount[mountId] = warm
    end
    return warm
end

---Where a shot from `origin` meets the tracked contact's aimed point, else nil (too slow, out of reach).
---@param origin Position
---@param originVelocity Vec3f
---@param track ContactTrack
---@param targetPointLocal Vec3f the aimed point on the contact, in its own axes
---@param targetScale number
---@param projectileSpeed number|nil
---@param config WeaponTrackingConfig
---@param range number|nil
---@param warm WeaponInterceptWarm|nil
---@param out WeaponIntercept|nil optional scratch intercept table reused in place
---@return WeaponIntercept|nil
function WeaponTrackingSystem:solveIntercept(
    origin,
    originVelocity,
    track,
    targetPointLocal,
    targetScale,
    projectileSpeed,
    config,
    range,
    warm,
    out)
    assert(origin and originVelocity and track and targetPointLocal and config)
    if projectileSpeed == nil or projectileSpeed <= ROOT_EPSILON then
        return nil
    end

    -- The aimed point off the track's centre, in world axes (its spin carries it round, `Intercept`).
    local ox = targetPointLocal.x * targetScale
    local oy = targetPointLocal.y * targetScale
    local oz = targetPointLocal.z * targetScale
    local q = track.rotation
    if q then
        ox, oy, oz = rotate(q.x, q.y, q.z, q.w, ox, oy, oz)
    end
    local p, v, a, w = track.position, track.velocity, track.acceleration, track.angularVelocity
    ---@type table<integer, number>
    local solveOut = interceptOut
    local kind = Intercept.Solve(origin.x, origin.y, origin.z, originVelocity.x, originVelocity.y, originVelocity.z,
        p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, ox, oy, oz,
        w and w.x or 0, w and w.y or 0, w and w.z or 0, projectileSpeed, config.predictionHorizon, range or 0,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, warm and warm.time or 0, solveOut, 5)
    if kind == 0 then return nil end
    if warm then warm.time = solveOut[4] > 0 and solveOut[4] or nil end
    local model = kind == 1 and "intercept" or "closest-approach"
    if out then
        out.time = solveOut[0]
        local pos = out.position
        if pos then
            pos.x, pos.y, pos.z = solveOut[1], solveOut[2], solveOut[3]
        else
            out.position = Position(solveOut[1], solveOut[2], solveOut[3])
        end
        out.confidence = track.confidence
        out.model = model
        return out
    end
    return {
        time = solveOut[0],
        position = Position(solveOut[1], solveOut[2], solveOut[3]),
        confidence = track.confidence,
        model = model,
    }
end

---@param state WeaponBattery
---@param sourcePosition Position
---@param targetPosition Position
---@param targetBody RigidBody
---@param seed GameSeed
---@param time number
---@param surfaceOverride TargetSurface|nil
---@param _cache table<string, unknown>|nil
---@param outSample TargetPointSample|nil optional scratch sample table reused in place
---@param outWorldPoint Position|nil optional scratch world Position reused in place
---@return Position worldPoint, Vec3f|nil localPoint, TargetPointSample|nil sample
function WeaponTrackingSystem:getTargetPoint(
    state, sourcePosition, targetPosition, targetBody, seed, time, surfaceOverride, _cache, outSample, outWorldPoint)
    local surface = surfaceOverride
    if not surface then
        -- No known surface: aim at body center.
        return targetPosition, nil, nil
    end
    -- The battery's sampling options, kept and refilled: nothing is made a mount.
    local options = state.trackingPointOptions
    if not options then
        options = { view = Vec3f(0, 0, 0) }
        state.trackingPointOptions = options
    end
    local pointOptions = state.targetPointOptions or EMPTY
    options.motionAmplitude = pointOptions.motionAmplitude
    options.motionFrequency = pointOptions.motionFrequency
    options.minFacingDot = pointOptions.minFacingDot or 0.15
    -- The view (target to source) in the target's own axes, which its surface's normals are in.
    local q = targetBody.getRot and targetBody:getRot() or nil
    local dx, dy, dz = sourcePosition.x - targetPosition.x, sourcePosition.y - targetPosition.y,
        sourcePosition.z - targetPosition.z
    local toSourceLength = math.sqrt(dx * dx + dy * dy + dz * dz)
    if toSourceLength > ROOT_EPSILON then
        dx, dy, dz = dx / toSourceLength, dy / toSourceLength, dz / toSourceLength
        if q then dx, dy, dz = rotate(-q.x, -q.y, -q.z, q.w, dx, dy, dz) end
        local view = options.view
        view.x, view.y, view.z = dx, dy, dz
        options.viewDirection = view
    else
        options.viewDirection = nil
    end
    local sample = WeaponSystem:sampleTargetPoint(surface, seed, time, options, outSample)
    -- Into the world: scaled, turned with the target, from its centre.
    local p = sample.position
    local s = targetBody.getScale and targetBody:getScale() or 1
    local wx, wy, wz = p.x * s, p.y * s, p.z * s
    if q then wx, wy, wz = rotate(q.x, q.y, q.z, q.w, wx, wy, wz) end
    if outWorldPoint then
        outWorldPoint.x = targetPosition.x + wx
        outWorldPoint.y = targetPosition.y + wy
        outWorldPoint.z = targetPosition.z + wz
        return outWorldPoint, p, sample
    end
    return Position(targetPosition.x + wx, targetPosition.y + wy, targetPosition.z + wz), p, sample
end

---The table where a mount keeps its pick of the target's triangles (`WeaponSystem:sampleTargetPoint`).
---@param state WeaponBattery
---@param mountId string
---@return table<string, unknown>
function WeaponTrackingSystem:pickCacheOf(state, mountId)
    state.trackingPickByMount = state.trackingPickByMount or {}
    local cache = state.trackingPickByMount[mountId]
    if not cache then
        cache = {}
        state.trackingPickByMount[mountId] = cache
    end
    return cache
end

---Scalar-return intercept solver for hot tracking loops (zero allocations).
---@param sx number
---@param sy number
---@param sz number
---@param svx number
---@param svy number
---@param svz number
---@param track ContactTrack
---@param hasLocal boolean
---@param lx number
---@param ly number
---@param lz number
---@param targetScale number
---@param projectileSpeed number|nil
---@param config WeaponTrackingConfig
---@param range number|nil
---@param warmTime number
---@return integer kind, number time, number ix, number iy, number iz, number confidence, number nextWarm
function WeaponTrackingSystem:solveInterceptScalar(
    sx,
    sy,
    sz,
    svx,
    svy,
    svz,
    track,
    hasLocal,
    lx,
    ly,
    lz,
    targetScale,
    projectileSpeed,
    config,
    range,
    warmTime)
    if projectileSpeed == nil or projectileSpeed <= ROOT_EPSILON then
        return 0, 0, 0, 0, 0, 0, 0
    end

    local ox, oy, oz = 0, 0, 0
    if hasLocal then
        ox = lx * targetScale
        oy = ly * targetScale
        oz = lz * targetScale
        local q = track.rotation
        if q then
            ox, oy, oz = rotate(q.x, q.y, q.z, q.w, ox, oy, oz)
        end
    end

    local p, v, a, w = track.position, track.velocity, track.acceleration, track.angularVelocity
    local out = interceptOut
    local kind = Intercept.Solve(
        sx, sy, sz, svx, svy, svz,
        p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, ox, oy, oz,
        w and w.x or 0, w and w.y or 0, w and w.z or 0,
        projectileSpeed, config.predictionHorizon, range or 0,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping,
        warmTime or 0, out, 5)
    if kind == 0 or kind == false then
        return 0, 0, 0, 0, 0, 0, 0
    end
    local kindCode = kind == true and 1 or kind
    return kindCode, out[0], out[1], out[2], out[3], track.confidence, out[4] > 0 and out[4] or 0
end

---Scalar-return surface target point sampler for hot tracking loops (zero allocations).
---@param state WeaponBattery
---@param sx number
---@param sy number
---@param sz number
---@param tx number
---@param ty number
---@param tz number
---@param targetBody RigidBody
---@param seed GameSeed
---@param time number
---@param surfaceOverride TargetSurface|nil
---@return number wx, number wy, number wz, boolean hasLocal, number lx, number ly, number lz
function WeaponTrackingSystem:getTargetPointScalar(
    state,
    sx,
    sy,
    sz,
    tx,
    ty,
    tz,
    targetBody,
    seed,
    time,
    surfaceOverride)
    if not surfaceOverride then
        return tx, ty, tz, false, 0, 0, 0
    end
    local pointOptions = state.targetPointOptions or EMPTY
    local q = targetBody.getRot and targetBody:getRot() or nil
    local dx, dy, dz = sx - tx, sy - ty, sz - tz
    local toSourceLength = math.sqrt(dx * dx + dy * dy + dz * dz)
    local vx, vy, vz = 0, 0, 0
    if toSourceLength > ROOT_EPSILON then
        vx, vy, vz = dx / toSourceLength, dy / toSourceLength, dz / toSourceLength
        if q then
            vx, vy, vz = rotate(-q.x, -q.y, -q.z, q.w, vx, vy, vz)
        end
    end
    local lx, ly, lz = WeaponSystem:sampleTargetPointScalar(
        surfaceOverride,
        seed,
        time,
        vx,
        vy,
        vz,
        pointOptions.minFacingDot or 0.15,
        pointOptions.motionAmplitude,
        pointOptions.motionFrequency)
    local s = targetBody.getScale and targetBody:getScale() or 1
    local wx, wy, wz = lx * s, ly * s, lz * s
    if q then
        wx, wy, wz = rotate(q.x, q.y, q.z, q.w, wx, wy, wz)
    end
    return tx + wx, ty + wy, tz + wz, true, lx, ly, lz
end

---Ensure flat SoA tracking buffers exist on `state` with capacity >= `mountCount`.
---@param state WeaponBattery
---@param mountCount integer
---@return WeaponTrackingBuffers
local function ensureTrackingBuffers(state, mountCount)
    if state.ensureTrackingBuffers then
        return state:ensureTrackingBuffers(mountCount)
    end
    local cap = math.max(1, mountCount or 0)
    local buf = state.trackingBuffers
    if buf and buf.capacity >= cap then
        return buf
    end
    local size = cap + 1
    ---@type WeaponTrackingBuffers
    local newBuf = {
        capacity = cap,
        active = false,
        generation = 0,
        weapon = {},
        targetBody = {},
        swayBasis = {},
        hasSolution = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        aimReady = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        modelCode = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        hasTargetPointLocal = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        hasSwayBasis = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        ready = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        fireable = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        warmTime = ffi.new("double[?]", size) --[[@as number[] ]],
        srcX = ffi.new("double[?]", size) --[[@as number[] ]],
        srcY = ffi.new("double[?]", size) --[[@as number[] ]],
        srcZ = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtX = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtY = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtZ = ffi.new("double[?]", size) --[[@as number[] ]],
        locX = ffi.new("double[?]", size) --[[@as number[] ]],
        locY = ffi.new("double[?]", size) --[[@as number[] ]],
        locZ = ffi.new("double[?]", size) --[[@as number[] ]],
        aimX = ffi.new("double[?]", size) --[[@as number[] ]],
        aimY = ffi.new("double[?]", size) --[[@as number[] ]],
        aimZ = ffi.new("double[?]", size) --[[@as number[] ]],
        offX = ffi.new("double[?]", size) --[[@as number[] ]],
        offY = ffi.new("double[?]", size) --[[@as number[] ]],
        offZ = ffi.new("double[?]", size) --[[@as number[] ]],
        angX = ffi.new("double[?]", size) --[[@as number[] ]],
        angY = ffi.new("double[?]", size) --[[@as number[] ]],
        solTime = ffi.new("double[?]", size) --[[@as number[] ]],
        solConf = ffi.new("double[?]", size) --[[@as number[] ]],
        swayPhase = ffi.new("double[?]", size) --[[@as number[] ]],
        swayTime = ffi.new("double[?]", size) --[[@as number[] ]],
        pdShotIndices = {},
        planShotIndices = {},
        planShots = {},
        pdPlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        firePlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        weaponByMount = {},
        losSrc = Position(0, 0, 0),
        losTgt = Position(0, 0, 0),
    }
    state.trackingBuffers = newBuf
    return newBuf
end

---Run the `AimField` fast path for one battery (low register pressure so LuaJIT
---compiles the per-mount loop without spill-slot aborts).
---@param self WeaponTrackingSystem
---@param state WeaponBattery
---@param dt number
---@param component WeaponTrackingComponent
---@param aimField AimField
---@param buf WeaponTrackingBuffers
---@param targetBody RigidBody|nil
---@param targetPointTime number
---@param aimStep integer
---@param rangeScale number
---@param beamSwayRng RNG
---@param legacySeeds table<string, integer>|nil
local function updateWithAimField(
    self,
    state,
    dt,
    component,
    aimField,
    buf,
    targetBody,
    targetPointTime,
    aimStep,
    rangeScale,
    beamSwayRng,
    legacySeeds)
    aimField:beginFrame(0)
    local turrets = state.turrets
    local mountCount = state.mountCount or (turrets and #turrets or 0)
    local mountTargetBodies = state.mountTargetBodies
    local mountTargetSurfaces = state.mountTargetSurfaces
    local mountTargetPointSeeds = state.mountTargetPointSeeds
    local mountTargetTrackKeys = state.mountTargetTrackKeys
    local legacyMountTargets = state.mountTargetByMount
    local legacySurfaces = state.mountSurfaces
    local legacyTrackKeys = state.contactTrackKeys
    local getResolvedWeapon = state.getResolvedWeapon
    local beamEffectKind = Enums.Weapon.Effect.Beam
    local twoPi = math.pi * 2
    local pointOptions = state.targetPointOptions or EMPTY
    local minFacingDot = pointOptions.minFacingDot or 0.15
    local motionAmplitude = pointOptions.motionAmplitude or DEFAULT_MOTION_AMPLITUDE
    local motionFrequency = pointOptions.motionFrequency or DEFAULT_MOTION_FREQUENCY
    local inBuf = aimIn
    local outBuf = aimOut

    for mountIndex = 1, mountCount do
        local mount = turrets[mountIndex]
        local turret = mount.component
        local weapon = getResolvedWeapon and getResolvedWeapon(state, mountIndex) or resolveWeapon(turret)
        local effect = weapon.effect
        assert(effect, "ship weapon has no effect definition: " .. tostring(turret.weaponId))

        ---@type RigidBody|nil
        local mountTargetBody
        if mountTargetBodies ~= nil then
            mountTargetBody = mountTargetBodies[mountIndex] or targetBody
        else
            mountTargetBody = (legacyMountTargets and legacyMountTargets[mount.mountId]) or targetBody
        end

        buf.weapon[mountIndex] = weapon
        buf.targetBody[mountIndex] = mountTargetBody

        if not mountTargetBody then
            local sourcePosition = mount.body:getPos()
            buf.srcX[mountIndex] = sourcePosition.x
            buf.srcY[mountIndex] = sourcePosition.y
            buf.srcZ[mountIndex] = sourcePosition.z
            aimField:resetSlot(mountIndex - 1)
            turret.ready = false
            turret.fireSolution = nil
            buf.hasSolution[mountIndex] = 0
            buf.aimReady[mountIndex] = 0
            buf.modelCode[mountIndex] = 0
            buf.hasTargetPointLocal[mountIndex] = 0
            buf.hasSwayBasis[mountIndex] = 0
            buf.warmTime[mountIndex] = 0
            goto continue_aimfield
        end

        ---@type TargetSurface|nil
        local mountSurface
        ---@type integer
        local pointSeed
        ---@type string|nil
        local mountTrackKey
        if mountTargetBodies ~= nil then
            mountSurface = mountTargetSurfaces[mountIndex]
            pointSeed = mountTargetPointSeeds[mountIndex] or 0
            mountTrackKey = mountTargetTrackKeys[mountIndex]
        else
            mountSurface = legacySurfaces and legacySurfaces[mount.mountId]
            pointSeed = (legacySeeds and legacySeeds[mount.mountId]) or 0
            mountTrackKey = legacyTrackKeys and legacyTrackKeys[mountTargetBody]
        end

        local trackingConfig = getTrackingConfig(weapon, turret, component)
        local mountTrack = mountTrackKey
            and self:contactTrack(mountTargetBody, mountTrackKey, trackingConfig)
            or self:updateContactTrack(state, mountTargetBody, tostring(mountTargetBody), dt, trackingConfig)

        if effect.kind == beamEffectKind then
            aimField:point(
                mountIndex - 1,
                mount.body,
                mountTargetBody,
                mountSurface,
                pointSeed,
                targetPointTime,
                minFacingDot,
                motionAmplitude,
                motionFrequency,
                outBuf,
                OUT_SIZE)

            local sx, sy, sz = outBuf[0], outBuf[1], outBuf[2]
            local tgtX, tgtY, tgtZ = outBuf[3], outBuf[4], outBuf[5]
            buf.srcX[mountIndex] = sx
            buf.srcY[mountIndex] = sy
            buf.srcZ[mountIndex] = sz
            buf.tgtX[mountIndex] = tgtX
            buf.tgtY[mountIndex] = tgtY
            buf.tgtZ[mountIndex] = tgtZ
            buf.hasTargetPointLocal[mountIndex] = outBuf[6] ~= 0 and 1 or 0
            buf.locX[mountIndex] = outBuf[7]
            buf.locY[mountIndex] = outBuf[8]
            buf.locZ[mountIndex] = outBuf[9]

            local beamSwayPhase = beamSwayRng:getUniform() * twoPi
            local swayBasis = buf.swayBasis[mountIndex]
            if not swayBasis then
                swayBasis = {
                    distance = 0,
                    lookX = 0, lookY = 0, lookZ = 1,
                    rightX = 1, rightY = 0, rightZ = 0,
                    upX = 0, upY = 1, upZ = 0,
                }
                buf.swayBasis[mountIndex] = swayBasis
            end
            local basisValid = BeamAimHelper.updateBasisScalar(
                sx, sy, sz, tgtX, tgtY, tgtZ, swayBasis, buf.hasSwayBasis[mountIndex] == 1)
            buf.hasSwayBasis[mountIndex] = basisValid and 1 or 0

            local _, _, _, offX, offY, offZ, angX, angY = WeaponSystem:applyAccuracyScalar(
                sx, sy, sz, tgtX, tgtY, tgtZ, weapon, mountIndex)
            local aimX, aimY, aimZ = BeamAimHelper.computeEndpointScalar(
                tgtX, tgtY, tgtZ,
                effect,
                targetPointTime,
                beamSwayPhase,
                angX,
                angY,
                swayBasis,
                basisValid)

            buf.hasSolution[mountIndex] = 1
            buf.modelCode[mountIndex] = 3
            buf.solTime[mountIndex] = 0
            buf.solConf[mountIndex] = 1.0
            buf.aimX[mountIndex] = aimX
            buf.aimY[mountIndex] = aimY
            buf.aimZ[mountIndex] = aimZ
            buf.offX[mountIndex] = offX
            buf.offY[mountIndex] = offY
            buf.offZ[mountIndex] = offZ
            buf.angX[mountIndex] = angX
            buf.angY[mountIndex] = angY
            buf.swayPhase[mountIndex] = beamSwayPhase
            buf.swayTime[mountIndex] = targetPointTime

            local parentRotation = mount.parentBody and mount.parentBody:getRot() or identityQuat
            local mountRotation = parentRotation * turret:getLocalRotation()
            local yaw, pitch, aimReady = WeaponSystem:aimTurretScalar(
                turret,
                sx, sy, sz,
                aimX, aimY, aimZ,
                dt,
                weapon,
                mountRotation,
                trackingConfig)
            buf.aimReady[mountIndex] = aimReady and 1 or 0
            local turretRotation = Quat.FromEuler(yaw, pitch, 0)
            mount.body:setRot(mountRotation * turretRotation)
        else
            local tp = mountTrack.position
            local tv = mountTrack.velocity
            local ta = mountTrack.acceleration
            local tw = mountTrack.angularVelocity
            local accuracy = weapon.accuracy or EMPTY

            inBuf[0] = targetPointTime
            inBuf[1] = minFacingDot
            inBuf[2] = motionAmplitude
            inBuf[3] = motionFrequency
            inBuf[4] = tp.x
            inBuf[5] = tp.y
            inBuf[6] = tp.z
            inBuf[7] = tv.x
            inBuf[8] = tv.y
            inBuf[9] = tv.z
            inBuf[10] = ta.x
            inBuf[11] = ta.y
            inBuf[12] = ta.z
            if tw then
                inBuf[13] = tw.x
                inBuf[14] = tw.y
                inBuf[15] = tw.z
            else
                inBuf[13] = 0
                inBuf[14] = 0
                inBuf[15] = 0
            end
            inBuf[16] = mountTrack.confidence
            inBuf[17] = effect.speed or 0
            inBuf[18] = trackingConfig.predictionHorizon
            inBuf[IN_RANGE] = (weapon.range or 0) * rangeScale
            inBuf[20] = trackingConfig.turnRateFloor
            inBuf[21] = trackingConfig.turnRateLimit
            inBuf[22] = trackingConfig.predictionDamping
            inBuf[23] = accuracy.spread or 0
            inBuf[24] = accuracy.trackingJitter or 0
            inBuf[25] = dt
            inBuf[26] = turret.yaw
            inBuf[27] = turret.pitch
            inBuf[28] = turret.yawMin
            inBuf[29] = turret.yawMax
            inBuf[30] = turret.pitchMin
            inBuf[31] = turret.pitchMax
            inBuf[32] = trackingConfig.traverseRate or turret.traverseRate
            inBuf[33] = trackingConfig.aimTolerance or 0.01

            local kind = aimField:aim(
                mountIndex - 1,
                mount.body,
                mount.parentBody,
                mountTargetBody,
                mountSurface,
                turret:getLocalRotation(),
                pointSeed,
                aimStep * 17 + mountIndex,
                inBuf,
                AIM_INPUTS,
                outBuf,
                OUT_SIZE)

            buf.srcX[mountIndex] = outBuf[0]
            buf.srcY[mountIndex] = outBuf[1]
            buf.srcZ[mountIndex] = outBuf[2]
            buf.tgtX[mountIndex] = outBuf[3]
            buf.tgtY[mountIndex] = outBuf[4]
            buf.tgtZ[mountIndex] = outBuf[5]
            buf.hasTargetPointLocal[mountIndex] = outBuf[6] ~= 0 and 1 or 0
            buf.locX[mountIndex] = outBuf[7]
            buf.locY[mountIndex] = outBuf[8]
            buf.locZ[mountIndex] = outBuf[9]
            buf.hasSwayBasis[mountIndex] = 0
            buf.warmTime[mountIndex] = outBuf[28]

            if kind ~= 0 then
                buf.hasSolution[mountIndex] = 1
                buf.modelCode[mountIndex] = kind
                buf.solTime[mountIndex] = outBuf[11]
                buf.solConf[mountIndex] = outBuf[12]
                buf.aimX[mountIndex] = outBuf[13]
                buf.aimY[mountIndex] = outBuf[14]
                buf.aimZ[mountIndex] = outBuf[15]
                buf.offX[mountIndex] = outBuf[16]
                buf.offY[mountIndex] = outBuf[17]
                buf.offZ[mountIndex] = outBuf[18]
                buf.angX[mountIndex] = outBuf[19]
                buf.angY[mountIndex] = outBuf[20]
                buf.swayPhase[mountIndex] = 0
                buf.swayTime[mountIndex] = targetPointTime

                turret.yaw = outBuf[21]
                turret.pitch = outBuf[22]
                turret.desiredYaw = outBuf[23]
                turret.desiredPitch = outBuf[24]
                turret.aimError = outBuf[25]
                turret.withinAimLimits = outBuf[26] ~= 0
                local aimReady = outBuf[27] ~= 0
                turret.ready = aimReady
                buf.aimReady[mountIndex] = aimReady and 1 or 0
            else
                buf.hasSolution[mountIndex] = 0
                buf.aimReady[mountIndex] = 0
                buf.modelCode[mountIndex] = 0
                buf.aimX[mountIndex] = outBuf[13]
                buf.aimY[mountIndex] = outBuf[14]
                buf.aimZ[mountIndex] = outBuf[15]
                turret.ready = false
                turret.fireSolution = nil
                turret.aimError = math.huge
            end
        end
        ::continue_aimfield::
    end
end

---Solve every mount's aim at its assigned contact (or the battery's focus),
---writing results into `state.trackingBuffers` with zero per-mount allocations.
---@param state WeaponBattery
---@param dt number
function WeaponTrackingSystem:update(state, dt)
    local control = state.control
    local focusBody = state.weaponTargetBody
    local component = state.weaponTrackingComponent
    if not control or not component then
        return
    end

    local turrets = state.turrets
    local mountCount = state.mountCount or (turrets and #turrets or 0)
    local mountTargetBodies = state.mountTargetBodies

    -- Multi-target: mounts may carry their own assignments even without a
    -- battery-wide focus. The gate passes if ANY engagement exists.
    ---@type boolean
    local hasAssignments
    if mountTargetBodies ~= nil then
        hasAssignments = state.hasMountTargets == true
    else
        hasAssignments = state.mountTargetByMount ~= nil and next(state.mountTargetByMount) ~= nil
    end
    local targetBody = focusBody
    local aimField = getAimField(state)
    if not targetBody and not hasAssignments then
        clearComponent(component, nil)
        if aimField then
            aimField:clear()
        end
        if state.trackingBuffers then
            state.trackingBuffers.active = false
        else
            state.trackingByMount = {}
        end
        -- Drop per-turret solutions so nothing remains fireable.
        if turrets then
            for i = 1, mountCount do
                local turret = turrets[i].component
                turret.ready = false
                turret.fireSolution = nil
                turret.hasLineOfSight = false
                turret.inRange = false
            end
        end
        return
    end

    component.sampleTime = (component.sampleTime or 0) + dt
    local targetPointTime = (state.targetPointTime or 0) + dt
    state.targetPointTime = targetPointTime
    local aimStep = (state.aimStep or 0) + 1
    state.aimStep = aimStep

    local buf = ensureTrackingBuffers(state, mountCount)
    buf.active = true
    buf.generation = buf.generation + 1

    if not identityQuat then
        identityQuat = Quat.Identity()
    end

    local rangeScale = LoadoutRangePolicy.batteryRangeScale(state)
    local beamSwayRng = streamOf(state, "beamSway", 0)
    local legacySeeds = state.mountTargetPointSeeds --[[@as table<string, integer>|nil]]

    if aimField then
        updateWithAimField(
            self,
            state,
            dt,
            component,
            aimField,
            buf,
            targetBody,
            targetPointTime,
            aimStep,
            rangeScale,
            beamSwayRng,
            legacySeeds)
        return
    end

    local bufWeapon = buf.weapon
    local bufTargetBody = buf.targetBody
    local bufSwayBasis = buf.swayBasis
    local bufHasSolution = buf.hasSolution
    local bufAimReady = buf.aimReady
    local bufModelCode = buf.modelCode
    local bufHasLocal = buf.hasTargetPointLocal
    local bufHasSwayBasis = buf.hasSwayBasis
    local bufWarmTime = buf.warmTime
    local bufSrcX, bufSrcY, bufSrcZ = buf.srcX, buf.srcY, buf.srcZ
    local bufTgtX, bufTgtY, bufTgtZ = buf.tgtX, buf.tgtY, buf.tgtZ
    local bufLocX, bufLocY, bufLocZ = buf.locX, buf.locY, buf.locZ
    local bufAimX, bufAimY, bufAimZ = buf.aimX, buf.aimY, buf.aimZ
    local bufOffX, bufOffY, bufOffZ = buf.offX, buf.offY, buf.offZ
    local bufAngX, bufAngY = buf.angX, buf.angY
    local bufSolTime, bufSolConf = buf.solTime, buf.solConf
    local bufSwayPhase, bufSwayTime = buf.swayPhase, buf.swayTime

    local mountTargetSurfaces = state.mountTargetSurfaces
    local mountTargetPointSeeds = state.mountTargetPointSeeds
    local mountTargetTrackKeys = state.mountTargetTrackKeys
    local legacyMountTargets = state.mountTargetByMount
    local legacySurfaces = state.mountSurfaces
    local legacyTrackKeys = state.contactTrackKeys
    local getResolvedWeapon = state.getResolvedWeapon
    local beamEffectKind = Enums.Weapon.Effect.Beam
    local twoPi = math.pi * 2

    -- Fallback path when `AimField` is unavailable (minimal headless Lua harnesses).
    -- Fixed seeds: each turn draws the same values; contacts vary them by their own point seed
    local targetPointRng = streamOf(state, "targetPoint", 0)

    for mountIndex = 1, mountCount do
        local mount = turrets[mountIndex]
        local turret = mount.component
        local weapon = getResolvedWeapon and getResolvedWeapon(state, mountIndex) or resolveWeapon(turret)
        local effect = weapon.effect
        assert(effect, "ship weapon has no effect definition: " .. tostring(turret.weaponId))

        local sourcePosition = mount.body:getPos()
        local sx, sy, sz = sourcePosition.x, sourcePosition.y, sourcePosition.z
        local sv = mount.body:getVelocity()
        local svx, svy, svz = sv.x, sv.y, sv.z

        -- Per-mount target: role groups may engage different contacts.
        ---@type RigidBody|nil
        local mountTargetBody
        if mountTargetBodies ~= nil then
            mountTargetBody = mountTargetBodies[mountIndex] or targetBody
        else
            mountTargetBody = (legacyMountTargets and legacyMountTargets[mount.mountId]) or targetBody
        end

        bufWeapon[mountIndex] = weapon
        bufTargetBody[mountIndex] = mountTargetBody
        bufSrcX[mountIndex] = sx
        bufSrcY[mountIndex] = sy
        bufSrcZ[mountIndex] = sz

        if not mountTargetBody then
            -- Other mounts have contacts and this one has none: it holds fire
            turret.ready = false
            turret.fireSolution = nil
            bufHasSolution[mountIndex] = 0
            bufAimReady[mountIndex] = 0
            bufModelCode[mountIndex] = 0
            bufHasLocal[mountIndex] = 0
            bufHasSwayBasis[mountIndex] = 0
            goto continue
        end

        local targetPosition = mountTargetBody:getPos()
        local tpx, tpy, tpz = targetPosition.x, targetPosition.y, targetPosition.z
        ---@type TargetSurface|nil
        local mountSurface
        ---@type integer
        local pointSeed
        ---@type string|nil
        local mountTrackKey
        if mountTargetBodies ~= nil then
            mountSurface = mountTargetSurfaces[mountIndex]
            pointSeed = mountTargetPointSeeds[mountIndex] or 0
            mountTrackKey = mountTargetTrackKeys[mountIndex]
        else
            mountSurface = legacySurfaces and legacySurfaces[mount.mountId]
            pointSeed = (legacySeeds and legacySeeds[mount.mountId]) or 0
            mountTrackKey = legacyTrackKeys and legacyTrackKeys[mountTargetBody]
        end

        local tgtX, tgtY, tgtZ, hasLocal, locX, locY, locZ = self:getTargetPointScalar(
            state,
            sx,
            sy,
            sz,
            tpx,
            tpy,
            tpz,
            mountTargetBody,
            targetPointRng:get64() + (pointSeed % 1000),
            targetPointTime,
            mountSurface)

        bufTgtX[mountIndex] = tgtX
        bufTgtY[mountIndex] = tgtY
        bufTgtZ[mountIndex] = tgtZ
        bufHasLocal[mountIndex] = hasLocal and 1 or 0
        bufLocX[mountIndex] = locX
        bufLocY[mountIndex] = locY
        bufLocZ[mountIndex] = locZ

        local trackingConfig = getTrackingConfig(weapon, turret, component)
        -- Each mount solves against ITS OWN target's motion track so role
        -- groups engaging different contacts get correct intercept leads.
        local mountTrack = mountTrackKey
            and self:contactTrack(mountTargetBody, mountTrackKey, trackingConfig)
            or self:updateContactTrack(state, mountTargetBody, tostring(mountTargetBody), dt, trackingConfig)
        local targetScale = mountTargetBody.getScale and mountTargetBody:getScale() or 1

        local isBeam = effect.kind == beamEffectKind
        ---@type integer, number, number, number, number, number
        local kind, solTime, solX, solY, solZ, solConf
        local beamSwayPhase = 0
        local basisValid = false
        local swayBasis = nil

        if isBeam then
            beamSwayPhase = beamSwayRng:getUniform() * twoPi
            swayBasis = bufSwayBasis[mountIndex]
            if not swayBasis then
                swayBasis = {
                    distance = 0,
                    lookX = 0, lookY = 0, lookZ = 1,
                    rightX = 1, rightY = 0, rightZ = 0,
                    upX = 0, upY = 1, upZ = 0,
                }
                bufSwayBasis[mountIndex] = swayBasis
            end
            basisValid = BeamAimHelper.updateBasisScalar(
                sx, sy, sz, tgtX, tgtY, tgtZ, swayBasis, bufHasSwayBasis[mountIndex] == 1)
            bufHasSwayBasis[mountIndex] = basisValid and 1 or 0
            -- Beams are instantaneous: aim at the raw current surface point.
            kind = 3
            solTime = 0
            solX, solY, solZ = tgtX, tgtY, tgtZ
            solConf = 1.0
        else
            bufHasSwayBasis[mountIndex] = 0
            local nextWarm
            kind, solTime, solX, solY, solZ, solConf, nextWarm = self:solveInterceptScalar(
                sx, sy, sz, svx, svy, svz,
                mountTrack,
                hasLocal, locX, locY, locZ,
                targetScale,
                effect.speed,
                trackingConfig,
                (weapon.range or 0) * LoadoutRangePolicy.batteryRangeScale(state),
                bufWarmTime[mountIndex])
            bufWarmTime[mountIndex] = nextWarm
        end

        if kind ~= 0 then
            local accuracySeed = isBeam and mountIndex or (aimStep * 17 + mountIndex)
            local aimX, aimY, aimZ, offX, offY, offZ, angX, angY = WeaponSystem:applyAccuracyScalar(
                sx, sy, sz, solX, solY, solZ, weapon, accuracySeed)
            if isBeam then
                aimX, aimY, aimZ = BeamAimHelper.computeEndpointScalar(
                    tgtX, tgtY, tgtZ,
                    effect --[[@as BeamDefinition]],
                    targetPointTime,
                    beamSwayPhase,
                    angX,
                    angY,
                    swayBasis,
                    basisValid)
            end

            bufHasSolution[mountIndex] = 1
            bufModelCode[mountIndex] = kind
            bufSolTime[mountIndex] = solTime
            bufSolConf[mountIndex] = solConf
            bufAimX[mountIndex] = aimX
            bufAimY[mountIndex] = aimY
            bufAimZ[mountIndex] = aimZ
            bufOffX[mountIndex] = offX
            bufOffY[mountIndex] = offY
            bufOffZ[mountIndex] = offZ
            bufAngX[mountIndex] = angX
            bufAngY[mountIndex] = angY
            bufSwayPhase[mountIndex] = beamSwayPhase
            bufSwayTime[mountIndex] = targetPointTime

            local parentRotation = mount.parentBody and mount.parentBody:getRot() or identityQuat
            local mountRotation = parentRotation * turret:getLocalRotation()
            local yaw, pitch, aimReady = WeaponSystem:aimTurretScalar(
                turret,
                sx, sy, sz,
                aimX, aimY, aimZ,
                dt,
                weapon,
                mountRotation,
                trackingConfig)
            bufAimReady[mountIndex] = aimReady and 1 or 0
            local turretRotation = Quat.FromEuler(yaw, pitch, 0)
            mount.body:setRot(mountRotation * turretRotation)
        else
            bufHasSolution[mountIndex] = 0
            bufAimReady[mountIndex] = 0
            bufModelCode[mountIndex] = 0
            bufAimX[mountIndex] = tpx
            bufAimY[mountIndex] = tpy
            bufAimZ[mountIndex] = tpz
            turret.ready = false
            turret.fireSolution = nil
            turret.aimError = math.huge
        end
        ::continue::
    end
end

return WeaponTrackingSystem()
