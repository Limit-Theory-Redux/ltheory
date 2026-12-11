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
local INTERCEPT_SAMPLES = 24
local INTERCEPT_ITERATIONS = 20
-- A warm start (the last intercept's time): steps out from it, doubling, to bracket the intercept,
-- then this many halvings; a target's intercept time moves little from one frame to the next.
local WARM_STEPS = 8
local WARM_ITERATIONS = 16

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

local function copyVector(value)
    return Vec3f(value.x, value.y, value.z)
end

-- World positions stay in double precision: in a star system the ships are
-- millions of units from the origin, where a Vec3f is kilometres off.
local function copyPosition(value)
    return Position(value.x, value.y, value.z)
end

---@return Position position moved by offset
local function offsetPosition(position, offset)
    return Position(position.x + offset.x, position.y + offset.y, position.z + offset.z)
end

local function add(a, b)
    return Vec3f(a.x + b.x, a.y + b.y, a.z + b.z)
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

local function cross(a, b)
    return Vec3f(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x)
end

local function length(value)
    return math.sqrt(dot(value, value))
end

local function normalize(value)
    local magnitude = length(value)
    if magnitude <= ROOT_EPSILON then
        return nil
    end
    return scale(value, 1 / magnitude)
end

local function lerp(a, b, amount)
    return add(a, scale(subtract(b, a), amount))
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

local function getTargetKey(state, targetBody)
    if state.targetGeneration ~= nil then
        return state.targetGeneration
    end
    if state.weaponTargetEntity and state.weaponTargetEntity.getId then
        return state.weaponTargetEntity:getId()
    end
    if state.targetEntity and state.targetEntity.getId then
        return state.targetEntity:getId()
    end
    return targetBody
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

-- Update (or create) the motion track for one contact in the shared
-- per-contact track store. Returns the track table.
function WeaponTrackingSystem:updateContactTrack(state, contactBody, contactKey, dt, config)
    if not state.contactTracks then
        state.contactTracks = {}
    end
    local store = state.contactTracks

    -- Multiple mounts share contacts; the track must advance ONCE per sim
    -- frame or repeated same-frame calls see zero position delta and lerp
    -- velocity toward zero, destroying intercept leading.
    local frameSerial = state.aimStep or 0
    local existing = store[contactKey]
    if existing and existing.frameSerial == frameSerial then
        return existing
    end

    local track = store[contactKey]
    if not track then
        store[contactKey] = {
            position = copyPosition(contactBody:getPos()),
            velocity = getBodyVelocity(contactBody),
            acceleration = Vec3f(0, 0, 0),
            rotation = contactBody.getRot and contactBody:getRot() or Quat.Identity(),
            angularVelocity = getBodyAngularVelocity(contactBody),
            age = 0,
            samples = 1,
            confidence = 0.2,
            frameSerial = frameSerial,
        }
        return store[contactKey]
    end

    local currentPosition = contactBody:getPos()
    local finiteVelocity = getBodyVelocity(contactBody)
    if dt > ROOT_EPSILON then
        finiteVelocity = scale(subtract(currentPosition, track.position), 1 / dt)
    end
    local velocityResponse = clamp(
        config.velocityResponse * dt * config.sampleRate, 0, 1)
    local accelerationResponse = clamp(
        config.accelerationResponse * dt * config.sampleRate, 0, 1)
    local rawAcceleration = Vec3f(0, 0, 0)
    if dt > ROOT_EPSILON then
        rawAcceleration = scale(subtract(finiteVelocity, track.velocity), 1 / dt)
    end
    local predictedPosition = self:predictPosition(track, dt, config)
    local residual = length(subtract(currentPosition, predictedPosition))
    local expectedStep = math.max(0.05,
        length(finiteVelocity) * math.max(dt, ROOT_EPSILON) * 2)
    local delta = residual <= expectedStep and 0.045 or -0.08
    track.confidence = clamp((track.confidence or 0.2) + delta, 0, 1)

    track.position = copyPosition(currentPosition)
    track.velocity = lerp(track.velocity, finiteVelocity, velocityResponse)
    track.acceleration = lerp(track.acceleration, rawAcceleration, accelerationResponse)
    track.rotation = contactBody.getRot and contactBody:getRot() or track.rotation
    track.angularVelocity = getBodyAngularVelocity(contactBody)
    track.age = 0
    track.samples = (track.samples or 1) + 1
    track.frameSerial = frameSerial
    return track
end

function WeaponTrackingSystem:updateMotionTrack(component, state, targetBody, targetKey, dt, config)
    local currentPosition = targetBody:getPos()
    local currentRotation = targetBody.getRot and targetBody:getRot() or Quat.Identity()
    local currentAngularVelocity = getBodyAngularVelocity(targetBody)
    local track = component.track

    if not track or component.targetKey ~= targetKey then
        component.targetKey = targetKey
        component.sampleTime = 0
        component.confidence = 0.2
        component.track = {
            position = copyPosition(currentPosition),
            velocity = getBodyVelocity(targetBody),
            acceleration = Vec3f(0, 0, 0),
            rotation = currentRotation,
            angularVelocity = currentAngularVelocity,
            age = 0,
            samples = 1,
            confidence = component.confidence,
        }
        return component.track
    end

    local previousPosition = track.position
    local measuredVelocity = getBodyVelocity(targetBody)
    local finiteVelocity = measuredVelocity
    if dt > ROOT_EPSILON then
        finiteVelocity = scale(subtract(currentPosition, previousPosition), 1 / dt)
    end

    local velocityResponse = clamp(
        config.velocityResponse * dt * config.sampleRate,
        0,
        1)
    local accelerationResponse = clamp(
        config.accelerationResponse * dt * config.sampleRate,
        0,
        1)
    local rawAcceleration = Vec3f(0, 0, 0)
    if dt > ROOT_EPSILON then
        rawAcceleration = scale(subtract(finiteVelocity, track.velocity), 1 / dt)
    end

    local predictedPosition = self:predictPosition(track, dt, config)
    local residual = length(subtract(currentPosition, predictedPosition))
    local expectedStep = math.max(0.05, length(finiteVelocity) * math.max(dt, ROOT_EPSILON) * 2)
    local confidenceDelta = residual <= expectedStep and 0.045 or -0.08

    track.position = copyPosition(currentPosition)
    track.velocity = lerp(track.velocity, finiteVelocity, velocityResponse)
    track.acceleration = lerp(track.acceleration, rawAcceleration, accelerationResponse)
    track.rotation = currentRotation
    track.angularVelocity = currentAngularVelocity
    track.age = 0
    track.samples = (track.samples or 1) + 1
    component.confidence = clamp((component.confidence or 0) + confidenceDelta, 0, 1)
    track.confidence = component.confidence
    return track
end

---@param track table
---@param time number
---@param config table
---@return Position
function WeaponTrackingSystem:predictPosition(track, time, config)
    assert(track and time >= 0 and config)
    local position = track.position
    local velocity = track.velocity
    local acceleration = track.acceleration
    local speed = length(velocity)
    local accelerationAlongVelocity = 0
    local perpendicularAcceleration = acceleration
    if speed > ROOT_EPSILON then
        local direction = scale(velocity, 1 / speed)
        accelerationAlongVelocity = dot(acceleration, direction)
        perpendicularAcceleration = subtract(
            acceleration,
            scale(direction, accelerationAlongVelocity))
    end

    local perpendicularMagnitude = length(perpendicularAcceleration)
    local turnRate = speed > ROOT_EPSILON and perpendicularMagnitude / speed or 0
    if turnRate >= config.turnRateFloor and turnRate <= config.turnRateLimit then
        local axis = normalize(cross(velocity, acceleration))
        if axis then
            local parallelVelocity = speed > ROOT_EPSILON
                and scale(velocity, accelerationAlongVelocity / math.max(speed, ROOT_EPSILON))
                or Vec3f(0, 0, 0)
            local perpendicularVelocity = subtract(velocity, parallelVelocity)
            local rotatedVelocity = cross(axis, perpendicularVelocity)
            local angle = turnRate * time
            local sine = math.sin(angle)
            local cosine = math.cos(angle)
            local integratedPerpendicular = add(
                scale(perpendicularVelocity, sine / turnRate),
                scale(rotatedVelocity, (1 - cosine) / turnRate))
            local displacement = add(
                scale(parallelVelocity, time),
                integratedPerpendicular)
            if math.abs(accelerationAlongVelocity) > ROOT_EPSILON then
                displacement = add(
                    displacement,
                    scale(normalize(velocity) or Vec3f(0, 0, 0),
                        0.5 * accelerationAlongVelocity * time * time))
            end
            return offsetPosition(position, displacement)
        end
    end

    local damping = config.predictionDamping
    local dampedAcceleration = time > ROOT_EPSILON
        and scale(acceleration, (1 - math.exp(-damping * time)) / damping)
        or Vec3f(0, 0, 0)
    return offsetPosition(position, add(
        scale(velocity, time),
        scale(dampedAcceleration, 0.5 * time)))
end

---Where the track's target point will be, as a function of time alone, for the intercept solver
---(which asks it dozens of times a mount a frame): what does not depend on the time is worked out
---once, and each call is plain arithmetic, making no vectors. The model: the turn (or damped
---acceleration) of the track's centre (`predictPosition`), and the target point carried round by the
---track's spin.
---@return fun(time: number): number, number, number
local function predictorOf(track, targetPointLocal, targetScale, config)
    local p, v, a = track.position, track.velocity, track.acceleration
    local px, py, pz = p.x, p.y, p.z
    local vx, vy, vz = v.x, v.y, v.z
    local ax, ay, az = a.x, a.y, a.z
    local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
    local along, qx, qy, qz = 0, ax, ay, az
    local dx, dy, dz = 0, 0, 0
    if speed > ROOT_EPSILON then
        dx, dy, dz = vx / speed, vy / speed, vz / speed
        along = ax * dx + ay * dy + az * dz
        qx, qy, qz = ax - dx * along, ay - dy * along, az - dz * along
    end
    local turnRate = speed > ROOT_EPSILON and math.sqrt(qx * qx + qy * qy + qz * qz) / speed or 0
    -- The centre's motion: a turn at a steady rate, else damped acceleration.
    local centre
    if turnRate >= config.turnRateFloor and turnRate <= config.turnRateLimit then
        local kx, ky, kz = vy * az - vz * ay, vz * ax - vx * az, vx * ay - vy * ax
        local kl = math.sqrt(kx * kx + ky * ky + kz * kz)
        if kl > ROOT_EPSILON then
            kx, ky, kz = kx / kl, ky / kl, kz / kl
            local f = along / math.max(speed, ROOT_EPSILON)
            local wx, wy, wz = vx * f, vy * f, vz * f -- along the velocity
            local ux, uy, uz = vx - wx, vy - wy, vz - wz -- across it
            local rx, ry, rz = ky * uz - kz * uy, kz * ux - kx * uz, kx * uy - ky * ux
            local accelerates = math.abs(along) > ROOT_EPSILON
            centre = function(t)
                local angle = turnRate * t
                local si, co = math.sin(angle) / turnRate, (1 - math.cos(angle)) / turnRate
                local x = px + wx * t + ux * si + rx * co
                local y = py + wy * t + uy * si + ry * co
                local z = pz + wz * t + uz * si + rz * co
                if accelerates then
                    local h = 0.5 * along * t * t
                    x, y, z = x + dx * h, y + dy * h, z + dz * h
                end
                return x, y, z
            end
        end
    end
    if not centre then
        local damping = config.predictionDamping
        centre = function(t)
            local g = t > ROOT_EPSILON and (1 - math.exp(-damping * t)) / damping * 0.5 * t or 0
            return px + vx * t + ax * g, py + vy * t + ay * g, pz + vz * t + az * g
        end
    end
    -- The target point off the centre, now and carried round by the spin (Rodrigues' rotation).
    local o = track.rotation and track.rotation:mulV(scale(targetPointLocal, targetScale)) or scale(targetPointLocal, targetScale)
    local ox, oy, oz = o.x, o.y, o.z
    local w = track.angularVelocity
    local spin = w and math.sqrt(w.x * w.x + w.y * w.y + w.z * w.z) or 0
    if spin <= ROOT_EPSILON then
        return function(t)
            local x, y, z = centre(t)
            return x + ox, y + oy, z + oz
        end
    end
    local kx, ky, kz = w.x / spin, w.y / spin, w.z / spin
    local cx, cy, cz = ky * oz - kz * oy, kz * ox - kx * oz, kx * oy - ky * ox
    local kd = kx * ox + ky * oy + kz * oz
    return function(t)
        local x, y, z = centre(t)
        local angle = spin * t
        local co, si = math.cos(angle), math.sin(angle)
        local m = kd * (1 - co)
        return x + ox * co + cx * si + kx * m, y + oy * co + cy * si + ky * m, z + oz * co + cz * si + kz * m
    end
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

    local predict = predictorOf(track, targetPointLocal, targetScale, config)
    local ox, oy, oz = origin.x, origin.y, origin.z
    local svx, svy, svz = originVelocity.x, originVelocity.y, originVelocity.z
    local cx, cy, cz = predict(0)
    local initialDistance = math.sqrt((cx - ox) ^ 2 + (cy - oy) ^ 2 + (cz - oz) ^ 2)
    local physicalTime = initialDistance / projectileSpeed
    local horizon = math.max(
        config.predictionHorizon,
        physicalTime * 1.5,
        range and range / projectileSpeed or 0)
    local function residual(time)
        local x, y, z = predict(time)
        x, y, z = x - (ox + svx * time), y - (oy + svy * time), z - (oz + svz * time)
        return math.sqrt(x * x + y * y + z * z) - projectileSpeed * time
    end
    local function at(time)
        local x, y, z = predict(time)
        return Position(x, y, z)
    end

    -- Warm: bracket the intercept round the last one's time, and halve the bracket.
    if warm and warm.time and warm.time > 0 and warm.time < horizon then
        local t0 = warm.time
        local r0 = residual(t0)
        local step = math.max(t0 * 0.05, 1e-3)
        local lo, hi
        if r0 > 0 then
            local t = t0
            for _ = 1, WARM_STEPS do
                local nextT = math.min(t + step, horizon)
                if residual(nextT) <= 0 then lo, hi = t, nextT break end
                if nextT >= horizon then break end
                t, step = nextT, step * 2
            end
        else
            local t = t0
            for _ = 1, WARM_STEPS do
                local prevT = math.max(t - step, 0)
                if residual(prevT) > 0 then lo, hi = prevT, t break end
                if prevT <= 0 then break end
                t, step = prevT, step * 2
            end
        end
        if lo then
            for _ = 1, WARM_ITERATIONS do
                local middle = (lo + hi) * 0.5
                if residual(middle) > 0 then lo = middle else hi = middle end
            end
            local time = (lo + hi) * 0.5
            warm.time = time
            return {
                time = time,
                position = at(time),
                confidence = track.confidence,
                model = "intercept",
            }
        end
    end

    local previousTime = 0
    local previousResidual = residual(0)
    local bestTime = 0
    local bestError = math.abs(previousResidual)
    local lowerTime
    local upperTime
    for sampleIndex = 1, INTERCEPT_SAMPLES do
        local sampleTime = horizon * sampleIndex / INTERCEPT_SAMPLES
        local sampleResidual = residual(sampleTime)
        local sampleError = math.abs(sampleResidual)
        if sampleError < bestError then
            bestTime = sampleTime
            bestError = sampleError
        end
        if previousResidual >= 0 and sampleResidual <= 0 then
            lowerTime = previousTime
            upperTime = sampleTime
            break
        end
        previousTime = sampleTime
        previousResidual = sampleResidual
    end

    local time = bestTime
    if lowerTime then
        for _ = 1, INTERCEPT_ITERATIONS do
            local middleTime = (lowerTime + upperTime) * 0.5
            if residual(middleTime) > 0 then
                lowerTime = middleTime
            else
                upperTime = middleTime
            end
        end
        time = (lowerTime + upperTime) * 0.5
    end

    if warm then warm.time = lowerTime and time or nil end
    local predicted = at(time)
    return {
        time = time,
        position = predicted,
        confidence = track.confidence,
        model = lowerTime and "intercept" or "closest-approach",
    }
end

---@param cache table|nil the mount's own table, where the pick of the target's triangles is kept
function WeaponTrackingSystem:getTargetPoint(state, sourcePosition, targetPosition, targetBody, seed, time, surfaceOverride, cache)
    local surface = surfaceOverride or state.targetSurface
    if not surface then
        -- No known surface: aim at body center.
        return targetPosition, nil, nil
    end
    local toSource = subtract(sourcePosition, targetPosition)
    local toSourceLength = length(toSource)
    local pointOptions = state.targetPointOptions or {}
    local sampledOptions = {
        motionAmplitude = pointOptions.motionAmplitude,
        motionFrequency = pointOptions.motionFrequency,
        minFacingDot = pointOptions.minFacingDot or 0.15,
    }
    if toSourceLength > ROOT_EPSILON then
        sampledOptions.viewDirection = scale(toSource, 1 / toSourceLength)
    end
    local sample = WeaponSystem:sampleTargetPoint(
        surface,
        seed,
        time,
        sampledOptions,
        cache)
    local worldPoint = WeaponSystem:targetPointToWorld(sample, targetBody)
    return worldPoint, Vec3f(sample.position.x, sample.position.y, sample.position.z), sample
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
    local hasAssignments = false
    for _, _ in pairs(state.mountTargetByMount or {}) do
        hasAssignments = true
        break
    end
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

    local firstWeapon = state.turrets and state.turrets[1]
        and resolveWeapon(state.turrets[1].component)
    local trackConfig = getTrackingConfig(
        firstWeapon or {},
        state.turrets and state.turrets[1] and state.turrets[1].component or {},
        component)
    component.sampleTime = (component.sampleTime or 0) + dt
    local track
    if targetBody then
        local focusKey = getTargetKey(state, targetBody)
        track = self:updateMotionTrack(component, state, targetBody, focusKey, dt, trackConfig)
        track.config = trackConfig
        state.targetTrack = track
        state.targetTrackConfidence = component.confidence
    end
    state.targetPointTime = (state.targetPointTime or 0) + dt
    state.aimStep = (state.aimStep or 0) + 1
    state.beamSwayBasisByMount = state.beamSwayBasisByMount or {}

    local trackingByMount = {}
    local targetPointByMount = {}
    local targetPointRng = RNG.Create(state.targetPointSeed or 0)
    local beamSwayRng = RNG.Create(state.beamSwaySeed or 0)
    assert(targetPointRng and beamSwayRng,
        "weapon tracking could not create deterministic mount RNG streams")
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
        local mountTrackKey = tostring(state.contactTrackKeys
            and state.contactTrackKeys[mountTargetBody]
            or mountTargetBody)
        local mountTrack = self:updateContactTrack(
            state, mountTargetBody, mountTrackKey, dt, trackingConfig)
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
