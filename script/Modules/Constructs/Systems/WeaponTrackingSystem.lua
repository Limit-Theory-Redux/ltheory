---Weapon tracking: per-mount target-point sampling and intercept solutions.
---
---Consumes the AI-selected targets (battery focus or per-mount assignments)
---and produces ready/fireSolution state consumed by WeaponSystem:update.
---See AIWeaponSystem.lua header for the owned tick order.
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local ProceduralCatalog = require("Shared.Content.ProceduralCatalog")

---@class WeaponTrackingSystem
---@overload fun(): WeaponTrackingSystem
local WeaponTrackingSystem = Class("WeaponTrackingSystem", function() end)

local ROOT_EPSILON = 0.000001
local DEFAULT_SAMPLE_RATE = 12.0
local DEFAULT_VELOCITY_RESPONSE = 0.75
local DEFAULT_ACCELERATION_RESPONSE = 0.35
local DEFAULT_PREDICTION_HORIZON = 8.0
-- The intercept solver's result (`Intercept.Solve`): time, point, next warm time.
local interceptOut = require("ffi").new("double[5]")
-- A track step's result (`Intercept.StepTrack`): position, velocity, acceleration, confidence.
local stepOut = require("ffi").new("double[10]")

local EMPTY = {}

-- (x, y, z) turned by the unit quaternion (qx, qy, qz, qw).
local function rotate(qx, qy, qz, qw, x, y, z)
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + (qy * tz - qz * ty), y + qw * ty + (qz * tx - qx * tz), z + qw * tz + (qx * ty - qy * tx)
end

local function copyVector(value)
    return Vec3f(value.x, value.y, value.z)
end

-- World positions stay in double precision: in a star system the ships are
-- millions of units from the origin, where a Vec3f is kilometres off.
local function copyPosition(value)
    return Position(value.x, value.y, value.z)
end

local function subtract(a, b)
    return Vec3f(a.x - b.x, a.y - b.y, a.z - b.z)
end

local function scale(value, amount)
    return Vec3f(value.x * amount, value.y * amount, value.z * amount)
end

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function length(value)
    return math.sqrt(dot(value, value))
end

local function getBodyVelocity(body)
    if body and body.getVelocity then
        return copyVector(body:getVelocity())
    end
    return Vec3f(0, 0, 0)
end

local function getBodyAngularVelocity(body)
    if body and body.getVelocityA then
        return copyVector(body:getVelocityA())
    end
    return Vec3f(0, 0, 0)
end

-- A turret's merged tracking config, while its weapon, its own module stats and its component's
-- stay the same tables: merging them anew for every mount each frame was a large share of tracking.
local configCache = setmetatable({}, { __mode = "k" })

local function buildTrackingConfig(weapon, turret, component)
    local config = {}
    for key, value in pairs(weapon.tracking or {}) do
        config[key] = value
    end
    local moduleRecord = turret.trackingModuleRef
        and ProceduralCatalog:resolve(turret.trackingModuleRef)
    for key, value in pairs(moduleRecord and moduleRecord.stats or {}) do
        config[key] = value
    end
    for key, value in pairs(turret.trackingModule or {}) do
        config[key] = value
    end
    for key, value in pairs(turret.trackingModuleStats or {}) do
        config[key] = value
    end
    for key, value in pairs(component.moduleStats or {}) do
        config[key] = value
    end

    config.sampleRate = config.sampleRate or DEFAULT_SAMPLE_RATE
    config.velocityResponse = config.velocityResponse or DEFAULT_VELOCITY_RESPONSE
    config.accelerationResponse = config.accelerationResponse or DEFAULT_ACCELERATION_RESPONSE
    config.predictionHorizon = config.predictionHorizon or DEFAULT_PREDICTION_HORIZON
    config.aimTolerance = config.aimTolerance or math.rad(0.5)
    config.traverseRate = config.traverseRate or math.rad(90)
    config.confidenceFloor = config.confidenceFloor or 0.05
    config.turnRateFloor = config.turnRateFloor or 0.0005
    config.turnRateLimit = config.turnRateLimit or 8.0
    config.predictionDamping = config.predictionDamping or 0.35
    return config
end

local function getTrackingConfig(weapon, turret, component)
    local cached = configCache[turret]
    if cached and cached.weapon == weapon and cached.component == component and cached.moduleStats == component.moduleStats
            and cached.turretStats == turret.trackingModuleStats and cached.module == turret.trackingModule then
        return cached.config
    end
    local config = buildTrackingConfig(weapon, turret, component)
    configCache[turret] = {
        weapon = weapon, component = component, moduleStats = component.moduleStats,
        turretStats = turret.trackingModuleStats, module = turret.trackingModule, config = config,
    }
    return config
end

local resolveWeapon = function(turret)
    return WeaponSystem:resolveWeapon(turret)
end

local function clearComponent(component, targetKey)
    if component.reset then
        component:reset(targetKey)
        return
    end
    component.track = nil
    component.targetKey = targetKey
    component.sampleTime = 0
    component.confidence = 0
    component.mountSolutions = {}
    component.targetPointByMount = {}
    component.lastTargetPoint = nil
end

-- A new motion track for a contact, from its body as it is now.
local function newTrack(contactBody)
    return {
        position = copyPosition(contactBody:getPos()),
        velocity = getBodyVelocity(contactBody),
        acceleration = Vec3f(0, 0, 0),
        rotation = contactBody.getRot and contactBody:getRot() or Quat.Identity(),
        angularVelocity = getBodyAngularVelocity(contactBody),
        age = 0,
        samples = 1,
        confidence = 0.2,
    }
end

-- One step of a contact's motion track (`Intercept.StepTrack`): its position now, and its velocity
-- and acceleration filtered over `dt`, the time since the track's last step. The track's vectors
-- are written in place: nothing is made.
local function stepTrack(track, contactBody, dt, config)
    local c = contactBody:getPos()
    local m = getBodyVelocity(contactBody)
    local p, v, a = track.position, track.velocity, track.acceleration
    local out = stepOut
    Intercept.StepTrack(p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, track.confidence or 0.2, c.x, c.y, c.z,
        m.x, m.y, m.z, dt, config.velocityResponse, config.accelerationResponse, config.sampleRate,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, out, 10)
    p.x, p.y, p.z = out[0], out[1], out[2]
    v.x, v.y, v.z = out[3], out[4], out[5]
    a.x, a.y, a.z = out[6], out[7], out[8]
    track.confidence = out[9]
    track.rotation = contactBody.getRot and contactBody:getRot() or track.rotation
    track.angularVelocity = getBodyAngularVelocity(contactBody)
    track.age = 0
    track.samples = (track.samples or 1) + 1
end

-- Update (or create) the motion track for one contact in `state`'s own track store
-- (`state.contactTracks`). Returns the track table.
function WeaponTrackingSystem:updateContactTrack(state, contactBody, contactKey, dt, config)
    if not state.contactTracks then
        state.contactTracks = {}
    end
    local store = state.contactTracks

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
---@return table track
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
    for _, tracks in pairs(self.shared or {}) do tracks[contactKey] = nil end
end

---Drops every shared track and starts the clock over (a new scene).
function WeaponTrackingSystem:clear()
    self.shared, self.time, self.frame = nil, 0, 0
end

-- A battery's mount RNG stream `name` for `seed`, from its start: the values a new generator gives,
-- the same each turn, without making one a turn.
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
---@param state table The battery
---@param mountId string
---@return table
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

function WeaponTrackingSystem:solveIntercept(
    origin,
    originVelocity,
    track,
    targetPointLocal,
    targetScale,
    projectileSpeed,
    config,
    range,
    warm)
    assert(origin and originVelocity and track and targetPointLocal and config)
    if projectileSpeed == nil or projectileSpeed <= ROOT_EPSILON then
        return nil
    end

    -- The aimed point off the track's centre, in world axes (its spin carries it round, `Intercept`).
    local offset = scale(targetPointLocal, targetScale)
    if track.rotation then offset = track.rotation:mulV(offset) end
    local p, v, a, w = track.position, track.velocity, track.acceleration, track.angularVelocity
    local out = interceptOut
    local kind = Intercept.Solve(origin.x, origin.y, origin.z, originVelocity.x, originVelocity.y, originVelocity.z,
        p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, offset.x, offset.y, offset.z,
        w and w.x or 0, w and w.y or 0, w and w.z or 0, projectileSpeed, config.predictionHorizon, range or 0,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, warm and warm.time or 0, out, 5)
    if kind == 0 then return nil end
    if warm then warm.time = out[4] > 0 and out[4] or nil end
    return {
        time = out[0],
        position = Position(out[1], out[2], out[3]),
        confidence = track.confidence,
        model = kind == 1 and "intercept" or "closest-approach",
    }
end

---@param cache table|nil the mount's own table, where the pick of the target's triangles is kept
function WeaponTrackingSystem:getTargetPoint(state, sourcePosition, targetPosition, targetBody, seed, time, surfaceOverride, cache)
    local surface = surfaceOverride or state.targetSurface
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
    local sample = WeaponSystem:sampleTargetPoint(surface, seed, time, options, cache)
    -- Into the world: scaled, turned with the target, from its centre.
    local p = sample.position
    local s = targetBody.getScale and targetBody:getScale() or 1
    local wx, wy, wz = p.x * s, p.y * s, p.z * s
    if q then wx, wy, wz = rotate(q.x, q.y, q.z, q.w, wx, wy, wz) end
    return Position(targetPosition.x + wx, targetPosition.y + wy, targetPosition.z + wz), p, sample
end

---The table where a mount keeps its pick of the target's triangles (`WeaponSystem:sampleTargetPoint`).
---@param state table
---@param mountId string
---@return table
function WeaponTrackingSystem:pickCacheOf(state, mountId)
    state.trackingPickByMount = state.trackingPickByMount or {}
    local cache = state.trackingPickByMount[mountId]
    if not cache then
        cache = {}
        state.trackingPickByMount[mountId] = cache
    end
    return cache
end

---The distance between two points.
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---Aimed by hand (`state.manualAim`, `WeaponBattery:setManualAim`): every mount points at the aim
---ray's point at the target's depth (else at the aim's free depth), pulled toward its own lead by
---the aim's assist (`aim.weightOf`). Its lead is solved from the mount on the aim's track of the
---target, as the AI's is. A mount fires along where its gun points now, within the turret's limits,
---once it is within the fire tolerance of where it was asked to point. A beam keeps its target only
---when its line passes the target; else it is a free beam. `state.gunPoint` is where the guns
---converge (the HUD's gun pip).
---@param state table The battery
---@param dt number
function WeaponTrackingSystem:updateManual(state, dt)
    local aim = state.manualAim
    local component = state.weaponTrackingComponent
    local target = aim.target
    local targetBody = target and target.body
    local track = targetBody and aim.track
    state.aimStep = (state.aimStep or 0) + 1
    state.targetPointTime = (state.targetPointTime or 0) + dt
    local fireTolerance = math.rad(Config.game.playerAim.fireToleranceDeg)
    local o, d = aim.origin, aim.dir
    local trackingByMount = {}
    local byMount = state.mountTargetByMount or {}
    state.mountTargetByMount = byMount
    local gx, gy, gz, gn = 0, 0, 0, 0
    for _, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        local isBeam = effect.kind == Enums.Weapon.Effect.Beam
        local kind = isBeam and "beam" or (effect.guidance and "missile" or "projectile")
        local source = mount.body:getPos()
        local sourceVelocity = getBodyVelocity(mount.body)
        local trackingConfig = getTrackingConfig(weapon, turret, component)

        local lead, time = nil, 0
        if track then
            if isBeam then
                local p = targetBody:getPos()
                lead = Position(p.x, p.y, p.z)
            else
                local solution = self:solveIntercept(source, sourceVelocity, track, Vec3f(0, 0, 0),
                    targetBody.getScale and targetBody:getScale() or 1, effect.speed, track.config,
                    weapon.range, self:warmOf(state, mount.mountId))
                if solution then lead, time = solution.position, solution.time end
            end
        end
        local depth = lead and distance(o, lead) or aim.depth
        local aimPoint = Position(o.x + d.x * depth, o.y + d.y * depth, o.z + d.z * depth)
        if lead then
            local w = aim.weightOf and aim.weightOf(kind, lead) or 0
            aimPoint = Position(aimPoint.x + (lead.x - aimPoint.x) * w, aimPoint.y + (lead.y - aimPoint.y) * w,
                aimPoint.z + (lead.z - aimPoint.z) * w)
        end

        local parentRotation = mount.parentBody and mount.parentBody:getRot() or Quat.Identity()
        local mountRotation = parentRotation * turret:getLocalRotation()
        local turned = WeaponSystem:aimTurret(turret, source, aimPoint, dt, weapon, mountRotation, trackingConfig)
        mount.body:setRot(mountRotation * Quat.FromEuler(turned.yaw, turned.pitch, 0))
        -- Where the gun points now (`WeaponSystem:directionToAngles` the other way), in the world.
        local cosPitch = math.cos(turned.pitch)
        local fireDir = mountRotation:mulV(Vec3f(-math.sin(turned.yaw) * cosPitch, math.sin(turned.pitch),
            -math.cos(turned.yaw) * cosPitch))
        local reach = distance(source, aimPoint)
        local shotPoint = Position(source.x + fireDir.x * reach, source.y + fireDir.y * reach,
            source.z + fireDir.z * reach)
        local settled = math.max(math.abs(turned.desiredYaw - turned.yaw), math.abs(turned.desiredPitch - turned.pitch))
        turret.ready = settled <= math.max(trackingConfig.aimTolerance, fireTolerance)
        turned.ready = turret.ready
        gx, gy, gz, gn = gx + shotPoint.x, gy + shotPoint.y, gz + shotPoint.z, gn + 1

        -- The contact this mount fires at: a beam only when its line passes the target.
        local mountTarget = targetBody
        if isBeam and targetBody then
            local c = targetBody:getPos()
            local along = (c.x - source.x) * fireDir.x + (c.y - source.y) * fireDir.y + (c.z - source.z) * fireDir.z
            local px, py, pz = source.x + fireDir.x * along, source.y + fireDir.y * along, source.z + fireDir.z * along
            local miss = math.sqrt((c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2)
            if along <= 0 or along > weapon.range or miss > targetBody:getBoundingRadius() then mountTarget = nil end
        end
        byMount[mount.mountId] = mountTarget
        local targetPoint = mountTarget and lead or shotPoint
        if isBeam and not mountTarget then
            -- A free beam reaches as far as the weapon does.
            targetPoint = Position(source.x + fireDir.x * weapon.range, source.y + fireDir.y * weapon.range,
                source.z + fireDir.z * weapon.range)
            shotPoint = targetPoint
        end
        local solution = {
            time = time, position = shotPoint, targetPoint = targetPoint, aimAngles = Vec3f(0, 0, 0),
            swayPhase = 0, swayTime = state.targetPointTime, confidence = 1, model = "manual",
            fireDirection = fireDir,
            -- A beam on its target follows the target's centre.
            targetPointLocal = isBeam and mountTarget and Vec3f(0, 0, 0) or nil,
        }
        trackingByMount[mount.mountId] = {
            weapon = weapon, solution = solution, aimPosition = shotPoint, aim = turned, aimPoint = aimPoint,
            sourcePosition = source, targetPoint = targetPoint, targetBody = mountTarget,
            targetEntity = mountTarget and target.entity or nil,
        }
    end
    state.gunPoint = gn > 0 and Position(gx / gn, gy / gn, gz / gn) or nil
    component.mountSolutions = trackingByMount
    state.trackingByMount = trackingByMount
    state.targetPointByMount = {}
    state.lastTargetPoint = nil
end

function WeaponTrackingSystem:update(state, dt)
    local control = state.control
    local focusBody = state.weaponTargetBody or state.targetBody
    local component = state.weaponTrackingComponent
    if not control or not component then
        return
    end
    if state.manualAim then return self:updateManual(state, dt) end

    -- Multi-target: mounts may carry their own assignments even without a
    -- battery-wide focus. The gate passes if ANY engagement exists.
    -- JIT note: `next` instead of a loop that breaks at once; such a loop never compiles on its own, so the
    -- function's traces keep aborting at it ("leaving loop in root trace").
    local hasAssignments = state.mountTargetByMount ~= nil and next(state.mountTargetByMount) ~= nil
    local targetBody = focusBody
    if not targetBody and not hasAssignments then
        local targetKey = nil
        clearComponent(component, targetKey)
        state.trackingByMount = {}
        state.targetPointByMount = {}
        state.lastTargetPoint = nil
        -- Drop per-turret solutions so nothing remains fireable.
        for _, mount in ipairs(state.turrets or {}) do
            mount.component.ready = false
            mount.component.fireSolution = nil
            mount.component.hasLineOfSight = false
            mount.component.inRange = false
        end
        return
    end

    component.sampleTime = (component.sampleTime or 0) + dt
    state.targetPointTime = (state.targetPointTime or 0) + dt
    state.aimStep = (state.aimStep or 0) + 1
    state.beamSwayBasisByMount = state.beamSwayBasisByMount or {}

    local trackingByMount = {}
    local targetPointByMount = {}
    local targetPointRng = streamOf(state, "targetPoint", state.targetPointSeed or 0)
    local beamSwayRng = streamOf(state, "beamSway", state.beamSwaySeed or 0)
    for mountIndex, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        assert(effect, "ship weapon has no effect definition: " .. tostring(turret.weaponId))
        local sourcePosition = mount.body:getPos()
        local sourceVelocity = getBodyVelocity(mount.body)
        -- Per-mount target: role groups may engage different contacts.
        local mountTargetBody = state.mountTargetByMount
            and state.mountTargetByMount[mount.mountId]
            or targetBody
        local targetPosition = mountTargetBody:getPos()
        local mountSurface = state.mountSurfaces
            and state.mountSurfaces[mount.mountId]
        local pointSeed = state.mountTargetPointSeeds
            and state.mountTargetPointSeeds[mount.mountId]
            or state.targetPointSeed or 0
        local targetPoint, targetPointLocal, targetPointSample = self:getTargetPoint(
            state,
            sourcePosition,
            targetPosition,
            mountTargetBody,
            targetPointRng:get64() + (pointSeed % 1000),
            state.targetPointTime,
            mountSurface,
            self:pickCacheOf(state, mount.mountId))
        if targetPointSample then
            targetPointByMount[mount.mountId] = {
                position = targetPoint,
                triangleIndex = targetPointSample.triangleIndex,
                normal = targetPointSample.normal,
            }
        end

        local trackingConfig = getTrackingConfig(weapon, turret, component)
        -- Each mount solves against ITS OWN target's motion track so role
        -- groups engaging different contacts get correct intercept leads.
        -- A contact with an entity (`contactTrackKeys`) has the track every battery shares.
        local mountTrackKey = state.contactTrackKeys and state.contactTrackKeys[mountTargetBody]
        local mountTrack = mountTrackKey
            and self:contactTrack(mountTargetBody, mountTrackKey, trackingConfig)
            or self:updateContactTrack(state, mountTargetBody, tostring(mountTargetBody), dt, trackingConfig)
        local targetScale = mountTargetBody.getScale
            and mountTargetBody:getScale() or 1
        local solution
        local beamSwayPhase = 0
        local beamSwayBasis
        if effect.kind == Enums.Weapon.Effect.Beam then
            beamSwayPhase = beamSwayRng:getUniform() * math.pi * 2
            beamSwayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                targetPoint,
                state.beamSwayBasisByMount[mount.mountId])
            state.beamSwayBasisByMount[mount.mountId] = beamSwayBasis
            -- Beams are instantaneous: aim at the raw current surface point.
            -- Filtered-track prediction would make the beam lag fast ships.
            solution = {
                time = 0,
                position = targetPoint,
                confidence = 1.0,
                model = "beam-direct",
            }
        else
            solution = self:solveIntercept(
                sourcePosition,
                sourceVelocity,
                mountTrack,
                targetPointLocal or Vec3f(0, 0, 0),
                targetScale,
                effect.speed,
                trackingConfig,
                weapon.range,
                -- The mount's last intercept, to start from.
                self:warmOf(state, mount.mountId))
        end

        local aimPosition = solution and solution.position or targetPosition
        local aim = nil
        if solution then
            local accuracySeed = effect.kind == Enums.Weapon.Effect.Beam
                and mountIndex
                or state.aimStep * 17 + mountIndex
            local accurateAim = WeaponSystem:applyAccuracy(
                sourcePosition,
                solution.position,
                weapon,
                accuracySeed)
            if effect.kind == Enums.Weapon.Effect.Beam then
                accurateAim.position = BeamAimHelper.computeEndpoint(
                    sourcePosition,
                    targetPoint,
                    effect,
                    state.targetPointTime,
                    beamSwayPhase,
                    accurateAim.angles,
                    beamSwayBasis)
            end
            solution = {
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
            aimPosition = solution.position
            local parentRotation = mount.parentBody and mount.parentBody:getRot() or Quat.Identity()
            local mountRotation = parentRotation * turret:getLocalRotation()
            aim = WeaponSystem:aimTurret(
                turret,
                sourcePosition,
                aimPosition,
                dt,
                weapon,
                mountRotation,
                trackingConfig)
            local turretRotation = Quat.FromEuler(aim.yaw, aim.pitch, 0)
            mount.body:setRot(mountRotation * turretRotation)
        else
            turret.ready = false
            turret.aimError = math.huge
        end

        trackingByMount[mount.mountId] = {
            weapon = weapon,
            solution = solution,
            aimPosition = aimPosition,
            aim = aim,
            sourcePosition = sourcePosition,
            targetPoint = targetPoint,
            targetPointLocal = targetPointLocal,
            targetPointSample = targetPointSample,
            -- Per-mount engagement: LOS/damage validation must use the
            -- contact THIS mount is engaging, not the battery focus.
            targetBody = mountTargetBody,
            targetEntity = state.mountTargetEntities
                and state.mountTargetEntities[mountTargetBody]
                and state.mountTargetEntities[mountTargetBody].entity
                or nil,
        }
    end

    component.mountSolutions = trackingByMount
    component.targetPointByMount = targetPointByMount
    component.lastTargetPoint = state.mountIds
        and targetPointByMount[state.mountIds[1]]
        or nil
    state.trackingByMount = trackingByMount
    state.targetPointByMount = targetPointByMount
    state.lastTargetPoint = component.lastTargetPoint
end

return WeaponTrackingSystem()
