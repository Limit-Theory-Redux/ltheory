---Weapon tracking: per-mount target-point sampling and intercept solutions.
---
---Consumes the AI-selected targets (battery focus or per-mount assignments)
---and produces ready/fireSolution state consumed by WeaponSystem:update.
---See AIWeaponSystem.lua header for the owned tick order.
local FieldMark = require("Shared.Helpers.FieldMark")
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

-- A mount's aim (`AimField`): its inputs and its outputs, refilled for every mount. The indices are
-- the field's `AIM_*` and `OUT_*` (engine/lib/phx/src/physics/aim_field.rs), from 0.
local AIM_INPUTS, OUT_SIZE = 34, 29
local aimIn = require("ffi").new("double[?]", AIM_INPUTS)
local aimOut = require("ffi").new("double[?]", OUT_SIZE)
local IN_TIME, IN_AMPLITUDE, IN_FREQUENCY, IN_MIN_FACING, IN_TRACK = 0, 1, 2, 3, 4
local IN_SHOT_SPEED, IN_HORIZON, IN_RANGE, IN_TURN_FLOOR, IN_TURN_LIMIT, IN_DAMPING = 13, 14, 15, 16, 17, 18
local IN_SPREAD, IN_JITTER, IN_LOCAL_ROT = 19, 20, 21
local IN_YAW_MIN, IN_YAW_MAX, IN_PITCH_MIN, IN_PITCH_MAX, IN_YAW, IN_PITCH = 25, 26, 27, 28, 29, 30
local IN_TRAVERSE, IN_TOLERANCE, IN_DT = 31, 32, 33
local OUT_POINT, OUT_LOCAL, OUT_NORMAL, OUT_TRIANGLE, OUT_ON_SURFACE = 0, 3, 6, 9, 10
local OUT_TIME, OUT_AIM, OUT_OFFSET, OUT_ANGLES = 11, 12, 15, 18
local OUT_YAW, OUT_PITCH, OUT_DESIRED_YAW, OUT_DESIRED_PITCH, OUT_RAW_YAW, OUT_RAW_PITCH = 20, 21, 22, 23, 24, 25
local OUT_AIM_ERROR, OUT_WITHIN_LIMITS, OUT_READY = 26, 27, 28

-- The target point's drift on its triangle and how far a triangle may face away, when the battery
-- sets none (`state.targetPointOptions`).
local DEFAULT_POINT_AMPLITUDE, DEFAULT_POINT_FREQUENCY, DEFAULT_MIN_FACING = 0.05, 0.5, 0.15

local EMPTY = {}
-- A missile's aimed point off its centre: none (read only).
local ZERO_OFFSET = Vec3f(0, 0, 0)

local function copyVector(value)
    return Vec3f(value.x, value.y, value.z)
end

-- World positions stay in double precision: in a star system the ships are
-- millions of units from the origin, where a Vec3f is kilometres off.
local function copyPosition(value)
    return Position(value.x, value.y, value.z)
end

local function scale(value, amount)
    return Vec3f(value.x * amount, value.y * amount, value.z * amount)
end

local function getBodyVelocity(body)
    if body and body.getVelocity then
        return (copyVector(body:getVelocity()))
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
    if cached and cached.weapon == weapon and cached.component == component
            and cached.moduleStats == component.moduleStats and cached.turretStats == turret.trackingModuleStats
            and cached.module == turret.trackingModule then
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
    return (WeaponSystem:resolveWeapon(turret))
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

---The distance between two points.
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return (math.sqrt(dx * dx + dy * dy + dz * dz))
end

---A hand-aimed mount's lead on the aim's target, and its shot's flight time: none without a track
---(or an intercept); a beam's is the target itself; else where the gun points for the shot, with what it
---takes of the ship's velocity (`carry`), to meet the target.
---@param system WeaponTrackingSystem
---@param state table The battery
---@param mount table
---@param weapon table
---@param source Position
---@param track table|nil
---@param targetBody RigidBody|nil
---@param carry Vec3f|nil
---@return Position|nil lead
---@return number time
local function manualLead(system, state, mount, weapon, source, track, targetBody, carry)
    if not track then return nil, 0 end
    local effect = weapon.effect
    if effect.kind == Enums.Weapon.Effect.Beam then
        local p = targetBody:getPos()
        return Position(p.x, p.y, p.z), 0
    end
    local v = carry or ZERO_OFFSET
    local solution = system:solveIntercept(source, v, track, Vec3f(0, 0, 0),
        targetBody.getScale and targetBody:getScale() or 1, effect.speed, track.config, weapon.range,
        system:warmOf(state, mount.mountId))
    if not solution then return nil, 0 end
    local at, t = solution.position, solution.time
    return Position(at.x - v.x * t, at.y - v.y * t, at.z - v.z * t), t
end

---Where a hand-aimed mount is asked to point: the aim ray's point at the lead's depth (else at the
---aim's free depth), pulled toward the lead by the aim's assist (`aim.weightOf`) for the weapon's kind.
---@param aim table
---@param lead Position|nil
---@param kind string
---@return Position
local function manualAimPoint(aim, lead, kind)
    local o, d = aim.origin, aim.dir
    local depth = lead and distance(o, lead) or aim.depth
    local p = Position(o.x + d.x * depth, o.y + d.y * depth, o.z + d.z * depth)
    if not lead then return p end
    local w = aim.weightOf and aim.weightOf(kind, lead) or 0
    return Position(p.x + (lead.x - p.x) * w, p.y + (lead.y - p.y) * w, p.z + (lead.z - p.z) * w)
end

---What a hand-aimed mount fires at: the aim's target, but a beam's only while its line (from `source`
---along `fireDir`, as far as `range`) passes the target.
---@param targetBody RigidBody|nil
---@param isBeam boolean
---@param source Position
---@param fireDir Vec3f
---@param range number
---@return RigidBody|nil
local function manualTarget(targetBody, isBeam, source, fireDir, range)
    if not (isBeam and targetBody) then return targetBody end
    local c = targetBody:getPos()
    local along = (c.x - source.x) * fireDir.x + (c.y - source.y) * fireDir.y + (c.z - source.z) * fireDir.z
    local px, py, pz = source.x + fireDir.x * along, source.y + fireDir.y * along, source.z + fireDir.z * along
    local miss = math.sqrt((c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2)
    if along <= 0 or along > range or miss > targetBody:getBoundingRadius() then return nil end
    return targetBody
end

---Aimed by hand (`state.manualAim`, `WeaponBattery:setManualAim`): every mount points at the aim
---ray's point at the target's depth (else at the aim's free depth), pulled toward its own lead by
---the aim's assist (`aim.weightOf`). Its lead is solved from the mount on the aim's track of the
---target. A shot takes `aim.carry` of the ship's velocity (a beam none, and a homing missile needs
---none), and the lead is solved with the same. A mount fires along where its gun points now, within
---the turret's limits, once it is within the fire tolerance of where it was asked to point, and only
---when the aim fires it (`aim.firing`, the mounts by name; nil: every mount). A point further outside
---its arcs than that tolerance it does not fire at; a launcher with a locked missile still does, the
---missile turning after its target. A beam keeps its target only when its line passes the target;
---else it is a free beam. `state.gunPoint` is where the guns that fire and can reach converge, else
---where those that fire point, at their arcs' edge (the HUD's gun pip).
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
    local trackingByMount = {}
    local byMount = state.mountTargetByMount or {}
    state.mountTargetByMount = byMount
    local gx, gy, gz, gn = 0, 0, 0, 0
    -- The guns whose arcs keep them from where they are asked to point.
    local ex, ey, ez, en = 0, 0, 0, 0
    for _, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        local isBeam = effect.kind == Enums.Weapon.Effect.Beam
        local kind = isBeam and "beam" or (effect.guidance and "missile" or "projectile")
        local source = mount.body:getPos()
        local trackingConfig = getTrackingConfig(weapon, turret, component)
        local homing = kind == "missile" and aim.lock and aim.lock.locked
        local carry = not (isBeam or homing) and aim.carry or nil
        local lead, time = manualLead(self, state, mount, weapon, source, track, targetBody, carry)
        local aimPoint = manualAimPoint(aim, lead, kind)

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
        local fires = not aim.firing or aim.firing[mount.mountId] == true
        local tolerance = math.max(trackingConfig.aimTolerance, fireTolerance)
        -- How far the gun points from where it was asked to, its arcs apart (`aimError`); a homing
        -- missile is launched from as near as the arcs allow.
        local off = turned.aimError
        if homing then
            off = math.max(math.abs(turned.desiredYaw - turned.yaw), math.abs(turned.desiredPitch - turned.pitch))
        end
        turret.ready = fires and off <= tolerance
        turned.ready = turret.ready
        if fires then
            local beyond = math.max(math.abs(turned.rawDesiredYaw - turned.desiredYaw),
                math.abs(turned.rawDesiredPitch - turned.desiredPitch))
            if homing or beyond <= tolerance then
                gx, gy, gz, gn = gx + shotPoint.x, gy + shotPoint.y, gz + shotPoint.z, gn + 1
            else
                ex, ey, ez, en = ex + shotPoint.x, ey + shotPoint.y, ez + shotPoint.z, en + 1
            end
        end

        local mountTarget = manualTarget(targetBody, isBeam, source, fireDir, weapon.range)
        byMount[mount.mountId] = mountTarget
        local targetPoint = mountTarget and lead or shotPoint
        if isBeam and not mountTarget then
            -- A free beam reaches as far as the weapon does.
            targetPoint = Position(source.x + fireDir.x * weapon.range, source.y + fireDir.y * weapon.range,
                source.z + fireDir.z * weapon.range)
            shotPoint = targetPoint
        end
        local solution = {
            time = time, position = shotPoint, targetPoint = targetPoint, aimAngles = Vec3f(0, 0, 0), carry = carry,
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
    if gn == 0 then gx, gy, gz, gn = ex, ey, ez, en end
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
    -- Every mount takes the battery's target-point stream's next seed, in order (`AimField`).
    local field = state.aimField
    if not field then
        field = AimField.Create()
        state.aimField = field
    end
    field:beginFrame(state.targetPointSeed or 0)
    local beamSwayRng = streamOf(state, "beamSway", state.beamSwaySeed or 0)
    local pointOptions = state.targetPointOptions or EMPTY
    local amplitude = pointOptions.motionAmplitude or DEFAULT_POINT_AMPLITUDE
    local frequency = pointOptions.motionFrequency or DEFAULT_POINT_FREQUENCY
    local minFacing = pointOptions.minFacingDot or DEFAULT_MIN_FACING
    local time = state.targetPointTime
    local out = aimOut
    for mountIndex, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        assert(effect, "ship weapon has no effect definition: " .. tostring(turret.weaponId))
        local isBeam = effect.kind == Enums.Weapon.Effect.Beam
        -- Per-mount target: role groups may engage different contacts. A light gun (`LightGuns`) that chose none
        -- doesn't take the battery's.
        local mountTargetBody = state.mountTargetByMount
            and state.mountTargetByMount[mount.mountId]
            or not (state.lightGuns and state.lightGuns[mount.mountId]) and targetBody or nil
        if not mountTargetBody then
            -- Nothing its role engages (another mount's missile, say): it holds, with no solution.
            turret.ready = false
            turret.aimError = math.huge
            goto continue
        end
        local mountSurface = state.mountSurfaces
            and state.mountSurfaces[mount.mountId]
        local pointSeed = state.mountTargetPointSeeds
            and state.mountTargetPointSeeds[mount.mountId]
            or state.targetPointSeed or 0
        local trackingConfig = getTrackingConfig(weapon, turret, component)
        -- Each mount solves against ITS OWN target's motion track so role
        -- groups engaging different contacts get correct intercept leads.
        -- A contact with an entity (`contactTrackKeys`) has the track every battery shares.
        local mountTrackKey = state.contactTrackKeys and state.contactTrackKeys[mountTargetBody]
        local mountTrack = mountTrackKey
            and self:contactTrack(mountTargetBody, mountTrackKey, trackingConfig)
            or self:updateContactTrack(state, mountTargetBody, tostring(mountTargetBody), dt, trackingConfig)

        local sourcePosition = mount.body:getPos()
        local kind
        -- A missile in flight (`FieldMark`) has no body for the aim field: its centre is the point, and a
        -- shot's lead is solved here from its track.
        local markLead = nil
        local marked = FieldMark.is(mountTargetBody)
        if marked then
            local c = mountTargetBody:getPos()
            out[OUT_POINT], out[OUT_POINT + 1], out[OUT_POINT + 2] = c.x, c.y, c.z
            out[OUT_ON_SURFACE] = 0
            if not isBeam then
                markLead = self:solveIntercept(sourcePosition, getBodyVelocity(mount.body), mountTrack, ZERO_OFFSET,
                    1, effect.speed, trackingConfig, weapon.range, self:warmOf(state, mount.mountId))
            end
        elseif isBeam then
            field:point(mountIndex - 1, sourcePosition, mountTargetBody, mountSurface, pointSeed, time, amplitude,
                frequency, minFacing, out, OUT_SIZE)
        else
            local inp = aimIn
            inp[IN_TIME], inp[IN_AMPLITUDE], inp[IN_FREQUENCY], inp[IN_MIN_FACING] = time, amplitude, frequency,
                minFacing
            local p, v, a = mountTrack.position, mountTrack.velocity, mountTrack.acceleration
            inp[IN_TRACK], inp[IN_TRACK + 1], inp[IN_TRACK + 2] = p.x, p.y, p.z
            inp[IN_TRACK + 3], inp[IN_TRACK + 4], inp[IN_TRACK + 5] = v.x, v.y, v.z
            inp[IN_TRACK + 6], inp[IN_TRACK + 7], inp[IN_TRACK + 8] = a.x, a.y, a.z
            inp[IN_SHOT_SPEED], inp[IN_HORIZON], inp[IN_RANGE] = effect.speed or 0,
                trackingConfig.predictionHorizon, weapon.range or 0
            inp[IN_TURN_FLOOR], inp[IN_TURN_LIMIT], inp[IN_DAMPING] = trackingConfig.turnRateFloor,
                trackingConfig.turnRateLimit, trackingConfig.predictionDamping
            local accuracy = weapon.accuracy or EMPTY
            inp[IN_SPREAD], inp[IN_JITTER] = accuracy.spread or 0, accuracy.trackingJitter or 0
            local q = turret:getLocalRotation()
            inp[IN_LOCAL_ROT], inp[IN_LOCAL_ROT + 1], inp[IN_LOCAL_ROT + 2], inp[IN_LOCAL_ROT + 3] = q.x, q.y, q.z, q.w
            inp[IN_YAW_MIN], inp[IN_YAW_MAX] = turret.yawMin, turret.yawMax
            inp[IN_PITCH_MIN], inp[IN_PITCH_MAX] = turret.pitchMin, turret.pitchMax
            inp[IN_YAW], inp[IN_PITCH] = turret.yaw, turret.pitch
            inp[IN_TRAVERSE] = trackingConfig.traverseRate or turret.traverseRate
            inp[IN_TOLERANCE] = trackingConfig.aimTolerance or 0.01
            inp[IN_DT] = dt
            kind = field:aim(mountIndex - 1, mount.body, mount.parentBody, mountTargetBody, mountSurface, pointSeed,
                state.aimStep * 17 + mountIndex, inp, AIM_INPUTS, out, OUT_SIZE)
        end

        local targetPoint = Position(out[OUT_POINT], out[OUT_POINT + 1], out[OUT_POINT + 2])
        local targetPointLocal, targetPointSample
        if out[OUT_ON_SURFACE] ~= 0 then
            targetPointLocal = Vec3f(out[OUT_LOCAL], out[OUT_LOCAL + 1], out[OUT_LOCAL + 2])
            targetPointSample = {
                position = targetPointLocal,
                normal = Vec3f(out[OUT_NORMAL], out[OUT_NORMAL + 1], out[OUT_NORMAL + 2]),
                triangleIndex = out[OUT_TRIANGLE],
            }
            targetPointByMount[mount.mountId] = {
                position = targetPoint,
                triangleIndex = targetPointSample.triangleIndex,
                normal = targetPointSample.normal,
            }
        end

        local solution, aim
        local aimPosition = mountTargetBody:getPos()
        if isBeam then
            local beamSwayPhase = beamSwayRng:getUniform() * math.pi * 2
            local beamSwayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                targetPoint,
                state.beamSwayBasisByMount[mount.mountId])
            state.beamSwayBasisByMount[mount.mountId] = beamSwayBasis
            -- Beams are instantaneous: aim at the raw current surface point.
            -- Filtered-track prediction would make the beam lag fast ships.
            local accurateAim = WeaponSystem:applyAccuracy(sourcePosition, targetPoint, weapon, mountIndex)
            solution = {
                time = 0,
                position = BeamAimHelper.computeEndpoint(
                    sourcePosition,
                    targetPoint,
                    effect,
                    time,
                    beamSwayPhase,
                    accurateAim.angles,
                    beamSwayBasis),
                aimOffset = accurateAim.offset,
                aimAngles = accurateAim.angles,
                targetPoint = targetPoint,
                targetPointLocal = targetPointLocal,
                swayPhase = beamSwayPhase,
                swayTime = time,
                swayBasis = beamSwayBasis,
                confidence = 1.0,
                model = "beam-direct",
            }
            aimPosition = solution.position
            local parentRotation = mount.parentBody and mount.parentBody:getRot() or Quat.Identity()
            local mountRotation = parentRotation * turret:getLocalRotation()
            aim = WeaponSystem:aimTurret(turret, sourcePosition, aimPosition, dt, weapon, mountRotation,
                trackingConfig)
            mount.body:setRot(mountRotation * Quat.FromEuler(aim.yaw, aim.pitch, 0))
        elseif markLead then
            local accurateAim = WeaponSystem:applyAccuracy(sourcePosition, markLead.position, weapon, mountIndex)
            solution = {
                time = markLead.time,
                position = accurateAim.position,
                aimOffset = accurateAim.offset,
                aimAngles = accurateAim.angles,
                targetPoint = targetPoint,
                swayPhase = 0,
                swayTime = time,
                confidence = mountTrack.confidence,
                model = markLead.model,
            }
            aimPosition = solution.position
            local parentRotation = mount.parentBody and mount.parentBody:getRot() or Quat.Identity()
            local mountRotation = parentRotation * turret:getLocalRotation()
            aim = WeaponSystem:aimTurret(turret, sourcePosition, aimPosition, dt, weapon, mountRotation,
                trackingConfig)
            mount.body:setRot(mountRotation * Quat.FromEuler(aim.yaw, aim.pitch, 0))
        elseif not marked and kind ~= 0 then
            solution = {
                time = out[OUT_TIME],
                position = Position(out[OUT_AIM], out[OUT_AIM + 1], out[OUT_AIM + 2]),
                aimOffset = Vec3f(out[OUT_OFFSET], out[OUT_OFFSET + 1], out[OUT_OFFSET + 2]),
                aimAngles = Vec3f(out[OUT_ANGLES], out[OUT_ANGLES + 1], 0),
                targetPoint = targetPoint,
                targetPointLocal = targetPointLocal,
                swayPhase = 0,
                swayTime = time,
                confidence = mountTrack.confidence,
                model = kind == 1 and "intercept" or "closest-approach",
            }
            aimPosition = solution.position
            aim = {
                yaw = out[OUT_YAW],
                pitch = out[OUT_PITCH],
                desiredYaw = out[OUT_DESIRED_YAW],
                desiredPitch = out[OUT_DESIRED_PITCH],
                rawDesiredYaw = out[OUT_RAW_YAW],
                rawDesiredPitch = out[OUT_RAW_PITCH],
                aimError = out[OUT_AIM_ERROR],
                withinLimits = out[OUT_WITHIN_LIMITS] ~= 0,
                ready = out[OUT_READY] ~= 0,
            }
            turret.yaw, turret.pitch = aim.yaw, aim.pitch
            turret.desiredYaw, turret.desiredPitch = aim.desiredYaw, aim.desiredPitch
            turret.ready, turret.aimError, turret.withinAimLimits = aim.ready, aim.aimError, aim.withinLimits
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
        ::continue::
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
