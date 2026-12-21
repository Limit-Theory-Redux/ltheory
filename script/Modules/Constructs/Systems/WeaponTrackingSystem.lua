---Weapon tracking: per-mount target-point sampling and intercept solutions.
---
---Consumes the AI-selected targets (battery focus or per-mount assignments)
---and produces ready/fireSolution state consumed by WeaponSystem:update.
---See AIWeaponSystem.lua header for the owned tick order.
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local ProceduralCatalog = require("Shared.Content.ProceduralCatalog")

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
local interceptOut = require("ffi").new("double[5]")
-- A track step's result (`Intercept.StepTrack`): position, velocity, acceleration, confidence.
---@type number[]
local stepOut = require("ffi").new("double[10]")

local EMPTY = {}
---@type Vec3f|nil
local zeroVec3 = nil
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

---Solve every mount's aim at its assigned contact (or the battery's focus).
---@param state WeaponBattery
---@param dt number
function WeaponTrackingSystem:update(state, dt)
    local control = state.control
    local focusBody = state.weaponTargetBody
    local component = state.weaponTrackingComponent
    if not control or not component then
        return
    end

    local turrets = state.turrets or EMPTY
    local turretCount = #turrets

    local trackingByMount = state._trackingByMountScratch
    if not trackingByMount then
        trackingByMount = {}
        state._trackingByMountScratch = trackingByMount
    end

    -- Multi-target: mounts may carry their own assignments even without a
    -- battery-wide focus. The gate passes if ANY engagement exists.
    local hasAssignments = state.mountTargetByMount ~= nil and next(state.mountTargetByMount) ~= nil
    local targetBody = focusBody
    if not targetBody and not hasAssignments then
        local targetKey = nil
        clearComponent(component, targetKey)
        for i = 1, turretCount do
            local mount = turrets[i]
            trackingByMount[mount.mountId] = nil
            mount.component.ready = false
            mount.component.fireSolution = nil
            mount.component.hasLineOfSight = false
            mount.component.inRange = false
        end
        state.trackingByMount = trackingByMount
        return
    end

    component.sampleTime = (component.sampleTime or 0) + dt
    state.targetPointTime = (state.targetPointTime or 0) + dt
    state.aimStep = (state.aimStep or 0) + 1
    local beamSwayBasisByMount = state.beamSwayBasisByMount
    if not beamSwayBasisByMount then
        beamSwayBasisByMount = {}
        state.beamSwayBasisByMount = beamSwayBasisByMount
    end

    local trackingEntryScratch = state._trackingEntryScratch
    if not trackingEntryScratch then
        trackingEntryScratch = {}
        state._trackingEntryScratch = trackingEntryScratch
    end
    local fireSolutionScratch = state._fireSolutionScratch
    if not fireSolutionScratch then
        fireSolutionScratch = {}
        state._fireSolutionScratch = fireSolutionScratch
    end
    local interceptScratch = state._interceptScratch
    if not interceptScratch then
        interceptScratch = {}
        state._interceptScratch = interceptScratch
    end
    local aimResultScratch = state._aimResultScratch
    if not aimResultScratch then
        aimResultScratch = {}
        state._aimResultScratch = aimResultScratch
    end
    local accuracyScratch = state._accuracyScratch
    if not accuracyScratch then
        accuracyScratch = {}
        state._accuracyScratch = accuracyScratch
    end
    local sampleScratch = state._sampleScratch
    if not sampleScratch then
        sampleScratch = {}
        state._sampleScratch = sampleScratch
    end
    local worldPointScratch = state._worldTargetPointScratch
    if not worldPointScratch then
        worldPointScratch = {}
        state._worldTargetPointScratch = worldPointScratch
    end

    if not zeroVec3 then
        zeroVec3 = Vec3f(0, 0, 0)
    end
    if not identityQuat then
        identityQuat = Quat.Identity()
    end

    -- Fixed seeds: each turn draws the same values; contacts vary them by their own point seed
    local targetPointRng = streamOf(state, "targetPoint", 0)
    local beamSwayRng = streamOf(state, "beamSway", 0)
    local mountTargetByMount = state.mountTargetByMount
    local mountSurfaces = state.mountSurfaces
    local mountTargetPointSeeds = state.mountTargetPointSeeds
    local contactTrackKeys = state.contactTrackKeys
    local beamEffectKind = Enums.Weapon.Effect.Beam
    for mountIndex = 1, turretCount do
        local mount = turrets[mountIndex]
        local mountId = mount.mountId
        local turret = mount.component
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        assert(effect, "ship weapon has no effect definition: " .. tostring(turret.weaponId))
        local sourcePosition = mount.body:getPos()
        local sourceVelocity = mount.body:getVelocity()
        -- Per-mount target: role groups may engage different contacts.
        local mountTargetBody = mountTargetByMount and mountTargetByMount[mountId]
            or targetBody
        if not mountTargetBody then
            -- Other mounts have contacts and this one has none: it holds fire
            turret.ready = false
            turret.fireSolution = nil
            trackingByMount[mountId] = nil
            goto continue
        end
        local targetPosition = mountTargetBody:getPos()
        local mountSurface = mountSurfaces and mountSurfaces[mountId]
        local pointSeed = mountTargetPointSeeds and mountTargetPointSeeds[mountId] or 0

        local outSample = sampleScratch[mountId]
        if not outSample then
            outSample = { position = Vec3f(0, 0, 0), normal = Vec3f(0, 0, 0), triangleIndex = 0 }
            sampleScratch[mountId] = outSample
        end
        local outWorldPoint = worldPointScratch[mountId]
        if not outWorldPoint then
            outWorldPoint = Position(0, 0, 0)
            worldPointScratch[mountId] = outWorldPoint
        end
        local targetPoint, targetPointLocal = self:getTargetPoint(
            state,
            sourcePosition,
            targetPosition,
            mountTargetBody,
            targetPointRng:get64() + (pointSeed % 1000),
            state.targetPointTime,
            mountSurface,
            self:pickCacheOf(state, mountId),
            outSample,
            outWorldPoint)

        local trackingConfig = getTrackingConfig(weapon, turret, component)
        -- Each mount solves against ITS OWN target's motion track so role
        -- groups engaging different contacts get correct intercept leads.
        -- A contact with an entity (`contactTrackKeys`) has the track every battery shares.
        local mountTrackKey = contactTrackKeys and contactTrackKeys[mountTargetBody]
        local mountTrack = mountTrackKey
            and self:contactTrack(mountTargetBody, mountTrackKey, trackingConfig)
            or self:updateContactTrack(state, mountTargetBody, tostring(mountTargetBody), dt, trackingConfig)
        local targetScale = mountTargetBody.getScale
            and mountTargetBody:getScale() or 1
        local outIntercept = interceptScratch[mountId]
        if not outIntercept then
            outIntercept = { time = 0, position = Position(0, 0, 0), confidence = 0, model = "" }
            interceptScratch[mountId] = outIntercept
        end
        local solution ---@type WeaponIntercept|nil
        local beamSwayPhase = 0
        ---@type BeamSwayBasis|nil
        local beamSwayBasis
        if effect.kind == beamEffectKind then
            beamSwayPhase = beamSwayRng:getUniform() * math.pi * 2
            local prevBasis = beamSwayBasisByMount[mountId]
            beamSwayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                targetPoint,
                prevBasis,
                prevBasis)
            beamSwayBasisByMount[mountId] = beamSwayBasis
            -- Beams are instantaneous: aim at the raw current surface point.
            -- Filtered-track prediction would make the beam lag fast ships.
            outIntercept.time = 0
            outIntercept.position.x = targetPoint.x
            outIntercept.position.y = targetPoint.y
            outIntercept.position.z = targetPoint.z
            outIntercept.confidence = 1.0
            outIntercept.model = "beam-direct"
            solution = outIntercept
        else
            solution = self:solveIntercept(
                sourcePosition,
                sourceVelocity,
                mountTrack,
                targetPointLocal or zeroVec3,
                targetScale,
                effect.speed,
                trackingConfig,
                weapon.range,
                -- The mount's last intercept, to start from.
                self:warmOf(state, mountId),
                outIntercept)
        end

        local aimPosition = solution and solution.position or targetPosition
        local aim = nil
        local fireSolution = nil ---@type WeaponFireSolution|nil
        if solution then
            local accuracySeed = effect.kind == beamEffectKind
                and mountIndex
                or state.aimStep * 17 + mountIndex
            local outAccuracy = accuracyScratch[mountId]
            if not outAccuracy then
                outAccuracy = {
                    position = Position(0, 0, 0),
                    offset = Vec3f(0, 0, 0),
                    angles = Vec3f(0, 0, 0),
                }
                accuracyScratch[mountId] = outAccuracy
            end
            local accurateAim = WeaponSystem:applyAccuracy(
                sourcePosition,
                solution.position,
                weapon,
                accuracySeed,
                outAccuracy)
            if effect.kind == beamEffectKind then
                BeamAimHelper.computeEndpoint(
                    sourcePosition,
                    targetPoint,
                    effect --[[@as BeamDefinition]],
                    state.targetPointTime,
                    beamSwayPhase,
                    accurateAim.angles,
                    beamSwayBasis,
                    accurateAim.position)
            end
            fireSolution = fireSolutionScratch[mountId]
            if fireSolution then
                fireSolution.time = solution.time
                fireSolution.position = accurateAim.position
                fireSolution.aimOffset = accurateAim.offset
                fireSolution.aimAngles = accurateAim.angles
                fireSolution.targetPoint = targetPoint
                fireSolution.targetPointLocal = targetPointLocal
                fireSolution.swayPhase = beamSwayPhase
                fireSolution.swayTime = state.targetPointTime
                fireSolution.swayBasis = beamSwayBasis
                fireSolution.confidence = solution.confidence
                fireSolution.model = solution.model
            else
                fireSolution = {
                    time = solution.time,
                    position = accurateAim.position,
                    aimOffset = accurateAim.offset,
                    aimAngles = accurateAim.angles,
                    targetPoint = targetPoint,
                    targetPointLocal = targetPointLocal,
                    swayPhase = beamSwayPhase,
                    swayTime = state.targetPointTime,
                    swayBasis = beamSwayBasis,
                    confidence = solution.confidence,
                    model = solution.model,
                }
                fireSolutionScratch[mountId] = fireSolution
            end
            aimPosition = fireSolution.position
            local parentRotation = mount.parentBody and mount.parentBody:getRot() or identityQuat
            local mountRotation = parentRotation * turret:getLocalRotation()
            aim = WeaponSystem:aimTurret(
                turret,
                sourcePosition,
                aimPosition,
                dt,
                weapon,
                mountRotation,
                trackingConfig,
                aimResultScratch[mountId])
            aimResultScratch[mountId] = aim
            local turretRotation = Quat.FromEuler(aim.yaw, aim.pitch, 0)
            mount.body:setRot(mountRotation * turretRotation)
        else
            turret.ready = false
            turret.fireSolution = nil
            turret.aimError = math.huge
        end

        local entry = trackingEntryScratch[mountId]
        if entry then
            entry.weapon = weapon
            entry.solution = fireSolution
            entry.aimPosition = aimPosition
            entry.aim = aim
            entry.sourcePosition = sourcePosition
            entry.targetPoint = targetPoint
            -- Per-mount engagement: LOS/damage validation must use the
            -- contact THIS mount is engaging, not the battery focus.
            entry.targetBody = mountTargetBody
        else
            entry = {
                weapon = weapon,
                solution = fireSolution,
                aimPosition = aimPosition,
                aim = aim,
                sourcePosition = sourcePosition,
                targetPoint = targetPoint,
                targetBody = mountTargetBody,
            }
            trackingEntryScratch[mountId] = entry
        end
        trackingByMount[mountId] = entry
        ::continue::
    end

    state.trackingByMount = trackingByMount
end

return WeaponTrackingSystem()
