---Weapon tracking: per-mount target-point sampling and intercept solutions.
---
---Consumes the AI-selected targets (battery focus or per-mount assignments)
---and produces ready/fireSolution state consumed by WeaponSystem:update.
---See AIWeaponSystem.lua header for the owned tick order.
local FieldMark = require("Shared.Helpers.FieldMark")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local GunRows = require("Modules.Constructs.Systems.GunRows")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local ProceduralCatalog = require("Shared.Content.ProceduralCatalog")
local clearTable = require("table.clear")

---@class WeaponTrackingSystem
---@overload fun(): WeaponTrackingSystem
local WeaponTrackingSystem = Class("WeaponTrackingSystem", function() end)

local ROOT_EPSILON = 0.000001
local DEFAULT_SAMPLE_RATE = 12.0
local DEFAULT_VELOCITY_RESPONSE = 0.75
local DEFAULT_ACCELERATION_RESPONSE = 0.35
local DEFAULT_PREDICTION_HORIZON = 8.0
-- The intercept solver's result (`Intercept.Solve`): time, point, next warm time.
local ffi = require("ffi")
local interceptOut = ffi.new("double[5]")
-- A track step's result (`Intercept.StepTrack`): position, velocity, acceleration, confidence.
local stepOut = ffi.new("double[10]")

-- One battery's entry for the engine, when it is tracked on its own (`WeaponTrackingSystem:update`).
local alone = GunRows.batteries(1)
local OUT, IN_TRACK, IN_YAW, IN_PITCH = GunRows.OUT, GunRows.IN.TRACK, GunRows.IN.YAW, GunRows.IN.PITCH
local OUT_POINT, OUT_LOCAL, OUT_NORMAL = OUT.POINT, OUT.LOCAL, OUT.NORMAL
local OUT_TRIANGLE, OUT_ON_SURFACE = OUT.TRIANGLE, OUT.ON_SURFACE
local OUT_TIME, OUT_AIM, OUT_OFFSET, OUT_ANGLES = OUT.TIME, OUT.AIM, OUT.OFFSET, OUT.ANGLES
local OUT_YAW, OUT_PITCH, OUT_DESIRED_YAW, OUT_DESIRED_PITCH = OUT.YAW, OUT.PITCH, OUT.DESIRED_YAW, OUT.DESIRED_PITCH
local OUT_RAW_YAW, OUT_RAW_PITCH = OUT.RAW_YAW, OUT.RAW_PITCH
local OUT_AIM_ERROR, OUT_WITHIN_LIMITS, OUT_READY = OUT.AIM_ERROR, OUT.WITHIN_LIMITS, OUT.READY

-- The target point's drift on its triangle and how far a triangle may face away, when the battery
-- sets none (`state.targetPointOptions`).
local DEFAULT_POINT_AMPLITUDE, DEFAULT_POINT_FREQUENCY, DEFAULT_MIN_FACING = 0.05, 0.5, 0.15

local EMPTY = {}
-- A missile's aimed point off its centre: none (read only).
local ZERO_OFFSET = Vec3f(0, 0, 0)

-- Values a call works with and nobody keeps.
local scratchPos, scratchVel, scratchOffset, scratchTurned = Position(), Vec3f(), Vec3f(), Vec3f()
local scratchParent, scratchMount, scratchAim, scratchRot = Quat(), Quat(), Quat(), Quat()

-- World positions stay in double precision: in a star system the ships are
-- millions of units from the origin, where a Vec3f is kilometres off.
local function copyPosition(value)
    return (Position(value.x, value.y, value.z))
end

-- A body's velocity, written into `out` (zero without one).
local function getBodyVelocity(body, out)
    if body and body.getVelocity then
        return (body:getVelocity(out))
    end
    out.x, out.y, out.z = 0, 0, 0
    return out
end

-- A body's spin, written into `out` (zero for one that has none, a missile's mark).
local function getBodyAngularVelocity(body, out)
    if body and body.getVelocityA then
        return (body:getVelocityA(out))
    end
    out.x, out.y, out.z = 0, 0, 0
    return out
end

---Turns a mount's body to its aim (`yaw`, `pitch`) on its base.
---@param mount table
---@param mountRotation Quat Its base's rotation in the world
---@param yaw number
---@param pitch number
local function turnMount(mount, mountRotation, yaw, pitch)
    mount.body:setRot(mountRotation:mul(Quat.FromEuler(yaw, pitch, 0, scratchAim), scratchRot))
end

---The rotation in the world a mount's turret turns from: its hull's, then its own on the hull. The value is
---refilled at the next call.
---@param mount table
---@return Quat
local function mountRotationOf(mount)
    local parent = mount.parentBody and mount.parentBody:getRot(scratchParent) or Quat.Identity()
    return (parent:mul(mount.component:getLocalRotation(), scratchMount))
end

---What a battery's turn of tracking writes, refilled each turn: a record for each mount (`mounts`), and the
---turn's answers by mount (`tracking`, `points`).
---@param state table The battery
---@return table
local function aimStoreOf(state)
    local store = state.aimStore
    if not store then
        store = { mounts = {}, tracking = {}, points = {} }
        state.aimStore = store
    end
    return store
end

---A mount's record in its battery's store: its tracking, solution, aim and target point, and the values they
---hold. They are the mount's until its next turn: what keeps one longer (a beam that was fired) copies it.
---@param store table
---@param mountId string
---@return table
local function mountRecordOf(store, mountId)
    local record = store.mounts[mountId]
    if not record then
        record = {
            tracking = {}, solution = {}, aim = {}, sample = {}, point = {},
            sourcePosition = Position(), targetPoint = Position(), aimPosition = Position(),
            targetPointLocal = Vec3f(), normal = Vec3f(), aimOffset = Vec3f(), aimAngles = Vec3f(),
            accuracy = { position = Position(), offset = Vec3f(), angles = Vec3f() },
            lead = { position = Position() },
        }
        store.mounts[mountId] = record
    end
    return record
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
        position = copyPosition(contactBody:getPos(scratchPos)),
        velocity = getBodyVelocity(contactBody, Vec3f()),
        acceleration = Vec3f(0, 0, 0),
        rotation = contactBody.getRot and contactBody:getRot() or Quat.Identity(),
        angularVelocity = getBodyAngularVelocity(contactBody, Vec3f()),
        age = 0,
        samples = 1,
        confidence = 0.2,
    }
end

-- One step of a contact's motion track (`Intercept.StepTrack`): its position now, and its velocity
-- and acceleration filtered over `dt`, the time since the track's last step. The track's vectors
-- are written in place: nothing is made.
local function stepTrack(track, contactBody, dt, config)
    local c = contactBody:getPos(scratchPos)
    local m = getBodyVelocity(contactBody, scratchVel)
    local p, v, a = track.position, track.velocity, track.acceleration
    local out = stepOut
    Intercept.StepTrack(p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, track.confidence or 0.2, c.x, c.y, c.z,
        m.x, m.y, m.z, dt, config.velocityResponse, config.accelerationResponse, config.sampleRate,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, out, 10)
    p.x, p.y, p.z = out[0], out[1], out[2]
    v.x, v.y, v.z = out[3], out[4], out[5]
    a.x, a.y, a.z = out[6], out[7], out[8]
    track.confidence = out[9]
    track.rotation = contactBody.getRot and contactBody:getRot(track.rotation) or track.rotation
    track.angularVelocity = getBodyAngularVelocity(contactBody, track.angularVelocity)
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

---What a contact without an entity's key goes by in its battery's tracks: a body's address, a mark itself.
---@param target RigidBody|FieldMark
---@return number|table
local function bodyKeyOf(target)
    if rawtype(target) ~= "cdata" then return target end
    return tonumber(ffi.cast("intptr_t", target))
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

---Where a shot at `projectileSpeed` from `origin` meets the point aimed at on a track's contact.
---@param out table|nil Written to if given (its `position` too), else a new table is returned
---@return table|nil solution time, position, confidence, model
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
    local offset = scratchOffset
    offset.x, offset.y, offset.z = targetPointLocal.x * targetScale, targetPointLocal.y * targetScale,
        targetPointLocal.z * targetScale
    if track.rotation then offset = track.rotation:mulV(offset, scratchTurned) end
    local p, v, a, w = track.position, track.velocity, track.acceleration, track.angularVelocity
    local solved = interceptOut
    local kind = Intercept.Solve(origin.x, origin.y, origin.z, originVelocity.x, originVelocity.y, originVelocity.z,
        p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z, offset.x, offset.y, offset.z,
        w and w.x or 0, w and w.y or 0, w and w.z or 0, projectileSpeed, config.predictionHorizon, range or 0,
        config.turnRateFloor, config.turnRateLimit, config.predictionDamping, warm and warm.time or 0, solved, 5)
    if kind == 0 then return nil end
    if warm then warm.time = solved[4] > 0 and solved[4] or nil end
    out = out or { position = Position() }
    local at = out.position
    at.x, at.y, at.z = solved[1], solved[2], solved[3]
    out.time, out.confidence = solved[0], track.confidence
    out.model = kind == 1 and "intercept" or "closest-approach"
    return out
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
    return (Position(p.x + (lead.x - p.x) * w, p.y + (lead.y - p.y) * w, p.z + (lead.z - p.z) * w))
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

---What each gun of a battery aims at this turn, by its place in `state.turrets`: its weapon, tracking config, target
---(false: none) and that one's track.
---@param store table The battery's (`aimStoreOf`)
---@return table weapons, table configs, table targets, table tracks
local function aimListsOf(store)
    if not store.weapons then store.weapons, store.configs, store.targets, store.tracks = {}, {}, {}, {} end
    return store.weapons, store.configs, store.targets, store.tracks
end

---Reads what a battery's guns aim at and fills its entry for `AimField.AimGuns`; `update`, after that call, takes the
---answers. For a battery aimed by hand, and one with nothing to aim at, there is no entry.
---@param state table The battery
---@param dt number
---@param entry ffi.cdata* A `GunBattery`
---@return boolean filled
function WeaponTrackingSystem:prepare(state, dt, entry)
    local component = state.weaponTrackingComponent
    if not state.control or not component or state.manualAim then return false end
    -- Multi-target: mounts may carry their own assignments even without a battery-wide focus. The gate passes if ANY
    -- engagement exists.
    -- JIT note: `next` instead of a loop that breaks at once; such a loop never compiles on its own, so the
    -- function's traces keep aborting at it ("leaving loop in root trace").
    local ownTargets, targetBody = state.mountTargetByMount, state.weaponTargetBody or state.targetBody
    if not targetBody and not (ownTargets ~= nil and next(ownTargets) ~= nil) then return false end

    component.sampleTime = (component.sampleTime or 0) + dt
    state.targetPointTime = (state.targetPointTime or 0) + dt
    state.aimStep = (state.aimStep or 0) + 1
    local store, rows, turrets = aimStoreOf(state), GunRows.of(state), state.turrets
    local weapons, configs, targets, tracks = aimListsOf(store)
    local surfaces, seeds, light = state.mountSurfaces, state.mountTargetPointSeeds, state.lightGuns
    local trackKeys, seed = state.contactTrackKeys, state.targetPointSeed or 0
    local count = turrets and #turrets or 0
    for i = 1, count do
        local mount, row = turrets[i], rows[i - 1]
        local turret, mountId = mount.component, mount.mountId
        local weapon = resolveWeapon(turret)
        local effect = weapon.effect
        if not effect then error("ship weapon has no effect definition: " .. tostring(turret.weaponId)) end
        -- Per-mount target: role groups may engage different contacts. A light gun (`LightGuns`) that chose none
        -- doesn't take the battery's.
        local target = ownTargets and ownTargets[mountId] or not (light and light[mountId]) and targetBody or nil
        row.target, targets[i] = nil, target or false
        if target then
            local config = getTrackingConfig(weapon, turret, component)
            if weapons[i] ~= weapon or configs[i] ~= config then
                GunRows.setWeapon(row, turret, weapon, config)
                row.pointOnly = effect.kind == Enums.Weapon.Effect.Beam and 1 or 0
            end
            configs[i] = config
            -- Each mount solves against ITS OWN target's motion track so role
            -- groups engaging different contacts get correct intercept leads.
            -- A contact with an entity (`contactTrackKeys`) has the track every battery shares.
            local key = trackKeys and trackKeys[target]
            local track = key and self:contactTrack(target, key, config)
                or self:updateContactTrack(state, target, bodyKeyOf(target), dt, config)
            tracks[i] = track
            -- (A missile in flight, `FieldMark`, has no body for the engine: `update` aims at it.)
            if not FieldMark.is(target) then
                row.target, row.surface = target, surfaces and surfaces[mountId] or nil
                row.pointSeed = seeds and seeds[mountId] or seed
                local inp, p, v, a = row.inp, track.position, track.velocity, track.acceleration
                inp[IN_TRACK], inp[IN_TRACK + 1], inp[IN_TRACK + 2] = p.x, p.y, p.z
                inp[IN_TRACK + 3], inp[IN_TRACK + 4], inp[IN_TRACK + 5] = v.x, v.y, v.z
                inp[IN_TRACK + 6], inp[IN_TRACK + 7], inp[IN_TRACK + 8] = a.x, a.y, a.z
                inp[IN_YAW], inp[IN_PITCH] = turret.yaw, turret.pitch
            end
        end
        weapons[i] = weapon
    end

    -- Every mount takes the battery's target-point stream's next seed, in order (`AimField`).
    local field = state.aimField
    if not field then
        field = AimField.Create()
        state.aimField = field
    end
    local options = state.targetPointOptions or EMPTY
    entry.guns, entry.count, entry.field = rows, count, field
    entry.seed, entry.step, entry.time, entry.dt = seed, state.aimStep, state.targetPointTime, dt
    entry.amplitude = options.motionAmplitude or DEFAULT_POINT_AMPLITUDE
    entry.frequency = options.motionFrequency or DEFAULT_POINT_FREQUENCY
    entry.minFacing = options.minFacingDot or DEFAULT_MIN_FACING
    store.prepared = true
    return true
end

---What a gun that can't fire this turn leaves for the firing step: it turns, loads or is out of reach.
---@param record table The mount's (`mountRecordOf`)
---@param weapon table
---@param target RigidBody
---@param ready boolean
---@param inRange boolean
---@return table tracking
local function waitingOf(record, weapon, target, ready, inRange)
    local waiting = record.waiting
    if not waiting then
        waiting = { waits = true }
        record.waiting = waiting
    end
    waiting.weapon, waiting.targetBody, waiting.ready, waiting.inRange = weapon, target, ready, inRange
    return waiting
end

---Each of a battery's guns' aim for this turn (`state.trackingByMount`): of the guns the engine aimed (`prepare`, and
---`AimField.AimGuns`; both done here for a battery nobody prepared), of its beams and of those that aim at a missile.
---A gun that shoots, but not this turn, gets no solution, only that it waits.
---@param state table The battery
---@param dt number
function WeaponTrackingSystem:update(state, dt)
    local component = state.weaponTrackingComponent
    if not state.control or not component then
        return
    end
    if state.manualAim then return self:updateManual(state, dt) end

    local store = aimStoreOf(state)
    if not store.prepared then
        if self:prepare(state, dt, alone[0]) then AimField.AimGuns(alone, 1) end
    end
    if not store.prepared then
        clearComponent(component, nil)
        clearTable(store.tracking)
        clearTable(store.points)
        state.trackingByMount = store.tracking
        state.targetPointByMount = store.points
        state.lastTargetPoint = nil
        if state.mountsAtRest then return end
        -- Drop per-turret solutions so nothing remains fireable.
        for _, mount in ipairs(state.turrets or {}) do
            mount.component.ready = false
            mount.component.fireSolution = nil
            mount.component.hasLineOfSight = false
            mount.component.inRange = false
        end
        return
    end

    store.prepared = false
    state.mountsAtRest = false
    state.beamSwayBasisByMount = state.beamSwayBasisByMount or {}

    local trackingByMount, targetPointByMount = store.tracking, store.points
    clearTable(trackingByMount)
    clearTable(targetPointByMount)
    local weapons, configs, targets, tracks = aimListsOf(store)
    local rows, targetEntities = GunRows.of(state), state.mountTargetEntities
    local beamSwayRng = streamOf(state, "beamSway", state.beamSwaySeed or 0)
    local time = state.targetPointTime
    for mountIndex, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local weapon = weapons[mountIndex]
        local effect = weapon.effect
        local isBeam = effect.kind == Enums.Weapon.Effect.Beam
        local mountTargetBody = targets[mountIndex]
        if not mountTargetBody then
            -- Nothing its role engages (another mount's missile, say): it holds, with no solution.
            turret.ready = false
            turret.aimError = math.huge
            goto continue
        end
        local trackingConfig, mountTrack = configs[mountIndex], tracks[mountIndex]
        local row = rows[mountIndex - 1]
        local out, kind = row.out, row.kind
        local marked = FieldMark.is(mountTargetBody)
        local record = mountRecordOf(store, mount.mountId)
        local targetRecord = targetEntities and targetEntities[mountTargetBody]
        local targetEntity = targetRecord and targetRecord.entity or nil
        local shoots = not (isBeam or marked) and kind ~= 0
        if shoots then
            turret.yaw, turret.pitch = out[OUT_YAW], out[OUT_PITCH]
            turret.desiredYaw, turret.desiredPitch = out[OUT_DESIRED_YAW], out[OUT_DESIRED_PITCH]
            turret.ready, turret.aimError = out[OUT_READY] ~= 0, out[OUT_AIM_ERROR]
            turret.withinAimLimits = out[OUT_WITHIN_LIMITS] ~= 0
            local inRange = row.distance <= weapon.range
            if not (turret.ready and inRange and WeaponSystem:isLoadedAfter(turret, dt)) then
                local waiting = waitingOf(record, weapon, mountTargetBody, turret.ready, inRange)
                waiting.targetEntity = targetEntity
                trackingByMount[mount.mountId] = waiting
                goto continue
            end
        end

        local sourcePosition = mount.body:getPos(record.sourcePosition)
        -- A missile in flight (`FieldMark`) has no body for the aim field: its centre is the point, and a
        -- shot's lead is solved here from its track.
        local markLead = nil
        if marked then
            local c = mountTargetBody:getPos(scratchPos)
            out[OUT_POINT], out[OUT_POINT + 1], out[OUT_POINT + 2] = c.x, c.y, c.z
            out[OUT_ON_SURFACE] = 0
            if not isBeam then
                markLead = self:solveIntercept(sourcePosition, getBodyVelocity(mount.body, scratchVel), mountTrack,
                    ZERO_OFFSET, 1, effect.speed, trackingConfig, weapon.range, self:warmOf(state, mount.mountId),
                    record.lead)
            end
        end

        local targetPoint = record.targetPoint
        targetPoint.x, targetPoint.y, targetPoint.z = out[OUT_POINT], out[OUT_POINT + 1], out[OUT_POINT + 2]
        local targetPointLocal, targetPointSample
        if out[OUT_ON_SURFACE] ~= 0 then
            targetPointLocal = record.targetPointLocal
            targetPointLocal.x, targetPointLocal.y, targetPointLocal.z = out[OUT_LOCAL], out[OUT_LOCAL + 1],
                out[OUT_LOCAL + 2]
            local normal, triangleIndex = record.normal, out[OUT_TRIANGLE]
            normal.x, normal.y, normal.z = out[OUT_NORMAL], out[OUT_NORMAL + 1], out[OUT_NORMAL + 2]
            targetPointSample = record.sample
            targetPointSample.position, targetPointSample.normal = targetPointLocal, normal
            targetPointSample.triangleIndex = triangleIndex
            local point = record.point
            point.position, point.triangleIndex, point.normal = targetPoint, triangleIndex, normal
            targetPointByMount[mount.mountId] = point
        end

        -- The mount's solution, every field set again (or none).
        local solution, aim = record.solution, record.aim
        solution.targetPoint, solution.targetPointLocal = targetPoint, targetPointLocal
        solution.swayPhase, solution.swayTime, solution.swayBasis = 0, time, nil
        local aimPosition = record.aimPosition
        if isBeam then
            local beamSwayPhase = beamSwayRng:getUniform() * math.pi * 2
            local beamSwayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                targetPoint,
                state.beamSwayBasisByMount[mount.mountId],
                state.beamSwayBasisByMount[mount.mountId])
            state.beamSwayBasisByMount[mount.mountId] = beamSwayBasis
            -- Beams are instantaneous: aim at the raw current surface point.
            -- Filtered-track prediction would make the beam lag fast ships.
            local accurateAim = WeaponSystem:applyAccuracy(sourcePosition, targetPoint, weapon, mountIndex,
                record.accuracy)
            BeamAimHelper.computeEndpoint(
                sourcePosition,
                targetPoint,
                effect,
                time,
                beamSwayPhase,
                accurateAim.angles,
                beamSwayBasis,
                aimPosition)
            solution.time, solution.position = 0, aimPosition
            solution.aimOffset, solution.aimAngles = accurateAim.offset, accurateAim.angles
            solution.swayPhase, solution.swayBasis = beamSwayPhase, beamSwayBasis
            solution.confidence, solution.model = 1.0, "beam-direct"
            local mountRotation = mountRotationOf(mount)
            aim = WeaponSystem:aimTurret(turret, sourcePosition, aimPosition, dt, weapon, mountRotation,
                trackingConfig, aim)
            turnMount(mount, mountRotation, aim.yaw, aim.pitch)
        elseif markLead then
            local accurateAim = WeaponSystem:applyAccuracy(sourcePosition, markLead.position, weapon, mountIndex,
                record.accuracy)
            aimPosition = accurateAim.position
            solution.time, solution.position = markLead.time, aimPosition
            solution.aimOffset, solution.aimAngles = accurateAim.offset, accurateAim.angles
            solution.confidence, solution.model = mountTrack.confidence, markLead.model
            local mountRotation = mountRotationOf(mount)
            aim = WeaponSystem:aimTurret(turret, sourcePosition, aimPosition, dt, weapon, mountRotation,
                trackingConfig, aim)
            turnMount(mount, mountRotation, aim.yaw, aim.pitch)
        elseif shoots then
            aimPosition.x, aimPosition.y, aimPosition.z = out[OUT_AIM], out[OUT_AIM + 1], out[OUT_AIM + 2]
            local aimOffset, aimAngles = record.aimOffset, record.aimAngles
            aimOffset.x, aimOffset.y, aimOffset.z = out[OUT_OFFSET], out[OUT_OFFSET + 1], out[OUT_OFFSET + 2]
            aimAngles.x, aimAngles.y, aimAngles.z = out[OUT_ANGLES], out[OUT_ANGLES + 1], 0
            solution.time, solution.position = out[OUT_TIME], aimPosition
            solution.aimOffset, solution.aimAngles = aimOffset, aimAngles
            solution.confidence = mountTrack.confidence
            solution.model = kind == 1 and "intercept" or "closest-approach"
            aim.yaw, aim.pitch = out[OUT_YAW], out[OUT_PITCH]
            aim.desiredYaw, aim.desiredPitch = out[OUT_DESIRED_YAW], out[OUT_DESIRED_PITCH]
            aim.rawDesiredYaw, aim.rawDesiredPitch = out[OUT_RAW_YAW], out[OUT_RAW_PITCH]
            aim.aimError, aim.withinLimits = out[OUT_AIM_ERROR], out[OUT_WITHIN_LIMITS] ~= 0
            aim.ready = out[OUT_READY] ~= 0
        else
            solution, aim = nil, nil
            mountTargetBody:getPos(aimPosition)
            turret.ready = false
            turret.aimError = math.huge
        end

        local tracking = record.tracking
        tracking.weapon, tracking.solution, tracking.aim = weapon, solution, aim
        tracking.aimPosition, tracking.sourcePosition = aimPosition, sourcePosition
        tracking.targetPoint, tracking.targetPointLocal = targetPoint, targetPointLocal
        tracking.targetPointSample = targetPointSample
        -- Per-mount engagement: LOS/damage validation must use the
        -- contact THIS mount is engaging, not the battery focus.
        tracking.targetBody = mountTargetBody
        tracking.targetEntity = targetEntity
        trackingByMount[mount.mountId] = tracking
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
