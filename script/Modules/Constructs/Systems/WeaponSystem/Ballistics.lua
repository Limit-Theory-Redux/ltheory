-- WeaponSystem submodule: Ballistics
-- Attached onto WeaponSystem by Modules/Constructs/Systems/WeaponSystem.lua.

---@param WeaponSystemClass WeaponSystem
---@param D WeaponSystemDeps
return function(WeaponSystemClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) WeaponSystem
    local WeaponSystem = WeaponSystemClass
    local ffi = D.ffi
    local RaycastHelper = D.RaycastHelper
    local NULL_RIGID_BODY = D.NULL_RIGID_BODY
    local ROOT_EPSILON = D.ROOT_EPSILON

-- Cached per hull mesh (ships of a design share their hull mesh).
---@type table<Mesh, TargetSurface>
local surfaceOfMesh = setmetatable({}, { __mode = "k" })

---The sampleable triangles of a target's hull: aim points for the weapons
---(Rust `TargetSurface`, which holds the triangles and their cumulative
---areas so a sample costs a facing pass and a binary search; it used to be
---a Lua loop over every triangle on every call).
---@param mesh Mesh
---@return TargetSurface
function WeaponSystem:buildTargetSurface(mesh)
    assert(mesh and mesh.getVertexCount and mesh.getIndexCount,
        "target surface sampling requires a generated mesh")
    local cached = surfaceOfMesh[mesh]
    if cached then
        return cached
    end
    local surface = TargetSurface.Create(mesh)
    assert(surface:getTriangleCount() > 0,
        "target surface sampling requires non-degenerate mesh triangles")
    surfaceOfMesh[mesh] = surface
    return surface
end

-- One buffer for every sample: local position (0..2), the triangle's normal
-- (3..5) and its 1-based index (6). Nothing holds onto it (the sample table
-- gets its own vectors), so one is enough.
local SAMPLE_POINT_FLOATS = 7
local samplePointOut = ffi.new("float[?]", SAMPLE_POINT_FLOATS)
local DEFAULT_MOTION_AMPLITUDE = 0.05
local DEFAULT_MOTION_FREQUENCY = 0.5
local EMPTY = {}

---@class (exact) TargetPointSampleOptions
---@field motionAmplitude number|nil
---@field motionFrequency number|nil
---@field viewDirection Vec3f|nil
---@field view Vec3f|nil
---@field minFacingDot number|nil

---@class (exact) TargetPointSample
---@field position Vec3f
---@field normal Vec3f
---@field triangleIndex integer

---Scalar-return surface point sampler for hot tracking loops (zero allocations).
---@param surface TargetSurface
---@param seed GameSeed
---@param time number
---@param viewX number
---@param viewY number
---@param viewZ number
---@param minFacingDot number
---@param motionAmplitude number|nil
---@param motionFrequency number|nil
---@return number x, number y, number z
function WeaponSystem:sampleTargetPointScalar(
    surface,
    seed,
    time,
    viewX,
    viewY,
    viewZ,
    minFacingDot,
    motionAmplitude,
    motionFrequency)
    surface:sample(
        seed or 0,
        time or 0,
        viewX or 0,
        viewY or 0,
        viewZ or 0,
        minFacingDot or 0,
        motionAmplitude or DEFAULT_MOTION_AMPLITUDE,
        motionFrequency or DEFAULT_MOTION_FREQUENCY,
        samplePointOut, SAMPLE_POINT_FLOATS)
    return samplePointOut[0], samplePointOut[1], samplePointOut[2]
end

---@param surface TargetSurface
---@param seed GameSeed deterministic mount seed
---@param time number smooth sample time
---@param options TargetPointSampleOptions|nil {motionAmplitude, motionFrequency, viewDirection, minFacingDot}
---@param out TargetPointSample|nil optional scratch output table reused in place
---@return TargetPointSample {position, normal, triangleIndex}
function WeaponSystem:sampleTargetPoint(surface, seed, time, options, out)
    assert(surface and surface.sample, "target surface needs triangles")
    options = options or EMPTY
    local view = options.viewDirection
    surface:sample(
        seed or 0,
        time or 0,
        view and view.x or 0,
        view and view.y or 0,
        view and view.z or 0,
        options.minFacingDot or 0,
        options.motionAmplitude or DEFAULT_MOTION_AMPLITUDE,
        options.motionFrequency or DEFAULT_MOTION_FREQUENCY,
        samplePointOut, SAMPLE_POINT_FLOATS)
    if out then
        local pos = out.position
        if pos then
            pos.x, pos.y, pos.z = samplePointOut[0], samplePointOut[1], samplePointOut[2]
        else
            out.position = Vec3f(samplePointOut[0], samplePointOut[1], samplePointOut[2])
        end
        local norm = out.normal
        if norm then
            norm.x, norm.y, norm.z = samplePointOut[3], samplePointOut[4], samplePointOut[5]
        else
            out.normal = Vec3f(samplePointOut[3], samplePointOut[4], samplePointOut[5])
        end
        out.triangleIndex = math.floor(samplePointOut[6])
        return out
    end
    return {
        position = Vec3f(samplePointOut[0], samplePointOut[1], samplePointOut[2]),
        normal = Vec3f(samplePointOut[3], samplePointOut[4], samplePointOut[5]),
        triangleIndex = math.floor(samplePointOut[6]),
    }
end

---@param sample TargetPointSample target point sample in local target coordinates
---@param targetBody RigidBody
---@return Position world target point (double precision: far from the origin a Vec3f is kilometres off)
function WeaponSystem:targetPointToWorld(sample, targetBody)
    assert(sample and sample.position and targetBody and targetBody.getPos)
    local scale = targetBody.getScale and targetBody:getScale() or 1
    local localPosition = Vec3f(
        sample.position.x * scale,
        sample.position.y * scale,
        sample.position.z * scale)
    local rotation = targetBody.getRot and targetBody:getRot() or nil
    local rotated = rotation and rotation:mulV(localPosition) or localPosition
    local center = targetBody:getPos()
    return Position(
        center.x + rotated.x,
        center.y + rotated.y,
        center.z + rotated.z)
end

--- Something a line of sight is tested against besides the target: a hull
--- (`kind = "hull"`) is a sphere the shot may leave, at `position` (else the
--- body's) with `radius` (else the body's bounding radius).
---@class (exact) LineOfSightObstacle
---@field body RigidBody
---@field kind "hull"|nil
---@field position Position|nil
---@field radius number|nil
---@field reason string|nil why it blocks, for the debug readout (default "other")

---@param world Physics
---@param sourceBody RigidBody
---@param targetBody RigidBody
---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param obstacles LineOfSightObstacle[]|nil
---@return boolean hasSight
---@return string reason what the ray met: "target", "none", "source", "hull" or an obstacle's reason
---@return Position|Vec3f|nil hitPosition
function WeaponSystem:hasLineOfSight(world, sourceBody, targetBody, sourcePosition, targetPosition, obstacles)
    assert(world and sourceBody and targetBody and sourcePosition and targetPosition)

    local dx = targetPosition.x - sourcePosition.x
    local dy = targetPosition.y - sourcePosition.y
    local dz = targetPosition.z - sourcePosition.z
    local distanceSquared = dx * dx + dy * dy + dz * dz
    if distanceSquared < ROOT_EPSILON then
        return true, "target"
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local nx = dx * invDistance
    local ny = dy * invDistance
    local nz = dz * invDistance

    local hit = RaycastHelper:castSegment(
        world,
        sourcePosition,
        targetPosition,
        {
            ignoreBody = sourceBody,
        })
    if not hit or hit.body == nil or hit.body == NULL_RIGID_BODY then
        return false, "none"
    end
    local hitBody = hit.body

    if hitBody == sourceBody then
        return false, "source", hit.position
    end

    local hitPosition = hit.position
    if hitBody == targetBody then
        return true, "target", hitPosition
    end

    for _, obstacle in ipairs(obstacles or {}) do
        local obstacleBody = obstacle.body
        if hitBody == obstacleBody then
            if obstacle.kind == "hull" then
                local center = obstacle.position or obstacleBody:getPos()
                local radius = obstacle.radius or obstacleBody:getBoundingRadius()
                do
                    local sourceOffsetX = sourcePosition.x - center.x
                    local sourceOffsetY = sourcePosition.y - center.y
                    local sourceOffsetZ = sourcePosition.z - center.z
                    local sourceRadiusSquared = sourceOffsetX * sourceOffsetX
                        + sourceOffsetY * sourceOffsetY
                        + sourceOffsetZ * sourceOffsetZ
                    local outwardDot = sourceOffsetX * nx
                        + sourceOffsetY * ny
                        + sourceOffsetZ * nz
                    local targetOffsetX = targetPosition.x - center.x
                    local targetOffsetY = targetPosition.y - center.y
                    local targetOffsetZ = targetPosition.z - center.z
                    local targetRadiusSquared = targetOffsetX * targetOffsetX
                        + targetOffsetY * targetOffsetY
                        + targetOffsetZ * targetOffsetZ
                    local radiusSquared = radius * radius

                    local hullExitNormal = hit.normal
                    local hullExitDot = hullExitNormal
                        and (hullExitNormal.x * nx
                            + hullExitNormal.y * ny
                            + hullExitNormal.z * nz)
                    local isOutwardHullHit = hullExitDot == nil
                        or hullExitDot > ROOT_EPSILON
                    if sourceRadiusSquared < radiusSquared
                        and targetRadiusSquared > radiusSquared
                        and outwardDot > ROOT_EPSILON
                        and isOutwardHullHit
                        and hit.position
                    then
                        local discriminant = outwardDot * outwardDot
                            + radiusSquared - sourceRadiusSquared
                        local exitDistance = -outwardDot + math.sqrt(math.max(0, discriminant))
                        if exitDistance < distance - ROOT_EPSILON then
                            local continuationHit = RaycastHelper:castSegment(
                                world,
                                hit.position,
                                targetPosition,
                                {
                                    ignoredBodies = { sourceBody, obstacleBody },
                                })
                            if continuationHit then
                                if continuationHit.body == targetBody then
                                    return true, "target", continuationHit.position
                                end
                                for _, continuationObstacle in ipairs(obstacles or {}) do
                                    local continuationObstacleBody = continuationObstacle.body
                                    if continuationHit.body == continuationObstacleBody then
                                        return false,
                                            continuationObstacle.reason or continuationObstacle.kind or "other",
                                            continuationHit.position
                                    end
                                end
                                return false, "other",
                                    continuationHit.position
                            end
                        end
                    end
                end
                return false, "hull", hitPosition
            end
            return false, obstacle.reason or "other", hitPosition
        end
    end

    return false, "other", hit.position
end

---@param origin Position|Vec3f
---@param originVelocity Vec3f
---@param targetPosition Position|Vec3f
---@param targetVelocity Vec3f
---@param projectileSpeed number
---@param maxPredictionTime number|nil
---@return { time: number, position: Position }|nil
function WeaponSystem:solveIntercept(
    origin,
    originVelocity,
    targetPosition,
    targetVelocity,
    projectileSpeed,
    maxPredictionTime)
    assert(origin and originVelocity and targetPosition and targetVelocity)
    assert(projectileSpeed and projectileSpeed >= 0)
    assert(maxPredictionTime == nil or maxPredictionTime >= 0)

    local rx = targetPosition.x - origin.x
    local ry = targetPosition.y - origin.y
    local rz = targetPosition.z - origin.z

    local vx = targetVelocity.x - originVelocity.x
    local vy = targetVelocity.y - originVelocity.y
    local vz = targetVelocity.z - originVelocity.z

    local a = vx * vx + vy * vy + vz * vz - projectileSpeed * projectileSpeed
    local b = 2 * (rx * vx + ry * vy + rz * vz)
    local c = rx * rx + ry * ry + rz * rz

    ---@type number|nil
    local time

    if math.abs(a) < ROOT_EPSILON then
        if math.abs(b) < ROOT_EPSILON then
            if c < ROOT_EPSILON then
                time = 0
            else
                return nil
            end
        else
            local candidate = -c / b
            if candidate >= 0 then
                time = candidate
            else
                return nil
            end
        end
    else
        local discriminant = b * b - 4 * a * c
        if discriminant < 0 then
            return nil
        end

        local root = math.sqrt(math.max(0, discriminant))
        local first = (-b - root) / (2 * a)
        local second = (-b + root) / (2 * a)

        if first >= 0 then
            time = first
        end
        if second >= 0 and (not time or second < time) then
            time = second
        end
        if not time then
            return nil
        end
    end

    if maxPredictionTime ~= nil and time > maxPredictionTime then
        return nil
    end

    return {
        time = time,
        position = Position(
            targetPosition.x + targetVelocity.x * time,
            targetPosition.y + targetVelocity.y * time,
            targetPosition.z + targetVelocity.z * time
        )
    }
end

---@param origin Vec3f
---@param time number
---@param motion { enabled?: boolean, mode?: string, center?: Position|{ x?: number, y?: number, z?: number }, radius?: number, plane?: string, tilt?: number, direction?: integer, angularSpeed?: number, frequency?: number, phase?: number, speed?: number, amplitude?: number, axis?: string }|nil
---@return { position: Position, velocity: Vec3f }
function WeaponSystem:sampleTargetMotion(origin, time, motion)
    assert(origin and time and motion)
    local position = Position(origin.x, origin.y, origin.z)
    local velocity = Vec3f()
    if motion.enabled == false then
        return { position = position, velocity = velocity }
    end

    if motion.mode == "orbit" then
        local center = motion.center or { x = 0, y = 0, z = 0 }
        local centerX = center.x or 0
        local centerY = center.y or 0
        local centerZ = center.z or 0
        local radiusX = origin.x - centerX
        local radiusY = origin.y - centerY
        local radiusZ = origin.z - centerZ
        local radius = motion.radius or math.sqrt(
            radiusX * radiusX + radiusY * radiusY + radiusZ * radiusZ)
        assert(radius > ROOT_EPSILON, "orbit target motion requires a positive radius")

        local plane = motion.plane or "xz"
        local axisA = { x = 1, y = 0, z = 0 }
        ---@type { x: number, y: number, z: number }
        local axisB
        if plane == "xz" or plane == "horizontal" then
            axisB = { x = 0, y = 0, z = 1 }
        elseif plane == "xy" or plane == "vertical" then
            axisB = { x = 0, y = 1, z = 0 }
        elseif plane == "yz" then
            axisA = { x = 0, y = 1, z = 0 }
            axisB = { x = 0, y = 0, z = 1 }
        elseif plane == "tilted" then
            local tilt = motion.tilt or math.rad(35)
            axisB = { x = 0, y = math.cos(tilt), z = math.sin(tilt) }
        else
            error("unsupported target orbit plane: " .. tostring(plane))
        end

        local direction = motion.direction or 1
        assert(direction == 1 or direction == -1,
            "target orbit direction must be 1 or -1")
        local angularSpeed = motion.angularSpeed
        if angularSpeed == nil then
            angularSpeed = (motion.frequency or 0) * 2 * math.pi
        end
        local phase = (motion.phase or 0) + time * angularSpeed * direction
        local cosine = math.cos(phase)
        local sine = math.sin(phase)
        local orbitX = radius * (axisA.x * cosine + axisB.x * sine)
        local orbitY = radius * (axisA.y * cosine + axisB.y * sine)
        local orbitZ = radius * (axisA.z * cosine + axisB.z * sine)
        position.x = centerX + orbitX
        position.y = centerY + orbitY
        position.z = centerZ + orbitZ
        if plane == "xz" or plane == "horizontal" then
            position.y = origin.y
        elseif plane == "xy" or plane == "vertical" then
            position.z = origin.z
        end

        local angularVelocity = angularSpeed * direction
        velocity = Vec3f(
            radius * angularVelocity * (-axisA.x * sine + axisB.x * cosine),
            radius * angularVelocity * (-axisA.y * sine + axisB.y * cosine),
            radius * angularVelocity * (-axisA.z * sine + axisB.z * cosine))
        if plane == "xz" or plane == "horizontal" then
            velocity.y = 0
        elseif plane == "xy" or plane == "vertical" then
            velocity.z = 0
        elseif plane == "yz" then
            velocity.x = 0
        end
        return {
            position = position,
            velocity = velocity,
            phase = phase,
            radius = radius,
            plane = plane,
        }
    end

    local amplitude = math.abs(motion.amplitude or 0)
    local frequency = motion.frequency or 0
    local phase = (motion.phase or 0) + time * 2 * math.pi * frequency
    local offset = amplitude * math.sin(phase)
    local speed = amplitude * 2 * math.pi * frequency * math.cos(phase)
    local axis = motion.axis or "y"
    if axis == "x" then
        position.x = position.x + offset
        velocity.x = speed
    elseif axis == "y" then
        position.y = position.y + offset
        velocity.y = speed
    elseif axis == "z" then
        position.z = position.z + offset
        velocity.z = speed
    else
        error("unsupported target motion axis: " .. tostring(axis))
    end

    return { position = position, velocity = velocity, phase = phase }
end

---Scalar-return accuracy perturbation for hot tracking loops (zero allocations).
---@param sx number
---@param sy number
---@param sz number
---@param tx number
---@param ty number
---@param tz number
---@param weapon WeaponDefinition
---@param seed GameSeed
---@return number aimX, number aimY, number aimZ, number offX, number offY, number offZ, number angleRight, number angleUp
function WeaponSystem:applyAccuracyScalar(sx, sy, sz, tx, ty, tz, weapon, seed)
    local dx = tx - sx
    local dy = ty - sy
    local dz = tz - sz
    local distanceSquared = dx * dx + dy * dy + dz * dz
    if distanceSquared < ROOT_EPSILON then
        return tx, ty, tz, 0, 0, 0, 0, 0
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local lookX = dx * invDistance
    local lookY = dy * invDistance
    local lookZ = dz * invDistance
    ---@type number
    local rightX
    ---@type number
    local rightY
    ---@type number
    local rightZ
    if math.abs(lookY) < 0.9 then
        rightX = -lookZ
        rightY = 0
        rightZ = lookX
    else
        rightX = 0
        rightY = lookZ
        rightZ = -lookY
    end
    local rightLength = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)
    rightX = rightX / rightLength
    rightY = rightY / rightLength
    rightZ = rightZ / rightLength
    local upX = rightY * lookZ - rightZ * lookY
    local upY = rightZ * lookX - rightX * lookZ
    local upZ = rightX * lookY - rightY * lookX

    local accuracy = weapon.accuracy or EMPTY
    local spread = math.max(0, accuracy.spread or 0)
    local trackingJitter = math.max(0, accuracy.trackingJitter or 0)
    -- One generator for every aim, started over from the aim's seed: the values `RNG.Create(seed)`
    -- gives, without making one an aim.
    local accuracyRng = self._accuracyRng
    if not accuracyRng then
        accuracyRng = RNG.Create(0)
        self._accuracyRng = accuracyRng
    end
    accuracyRng:reseed(math.floor(tonumber(seed) or 0))
    local angleRight = (accuracyRng:getUniform() * 2 - 1) * spread
        + (accuracyRng:getUniform() * 2 - 1) * trackingJitter
    local angleUp = (accuracyRng:getUniform() * 2 - 1) * spread
        + (accuracyRng:getUniform() * 2 - 1) * trackingJitter
    local rightOffset = math.tan(angleRight) * distance
    local upOffset = math.tan(angleUp) * distance
    local offX = rightX * rightOffset + upX * upOffset
    local offY = rightY * rightOffset + upY * upOffset
    local offZ = rightZ * rightOffset + upZ * upOffset

    return tx + offX, ty + offY, tz + offZ, offX, offY, offZ, angleRight, angleUp
end

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param weapon WeaponDefinition
---@param seed GameSeed
---@param out {position: Position, offset: Vec3f, angles: Vec3f}|nil optional scratch output table reused in place
---@return {position: Position, offset: Vec3f, angles: Vec3f}
function WeaponSystem:applyAccuracy(sourcePosition, targetPosition, weapon, seed, out)
    assert(sourcePosition and targetPosition and weapon)
    local aimX, aimY, aimZ, offX, offY, offZ, angleRight, angleUp = self:applyAccuracyScalar(
        sourcePosition.x,
        sourcePosition.y,
        sourcePosition.z,
        targetPosition.x,
        targetPosition.y,
        targetPosition.z,
        weapon,
        seed)
    if out then
        local pos = out.position
        if pos then
            pos.x, pos.y, pos.z = aimX, aimY, aimZ
        else
            out.position = Position(aimX, aimY, aimZ)
        end
        local off = out.offset
        if off then
            off.x, off.y, off.z = offX, offY, offZ
        else
            out.offset = Vec3f(offX, offY, offZ)
        end
        local ang = out.angles
        if ang then
            ang.x, ang.y, ang.z = angleRight, angleUp, 0
        else
            out.angles = Vec3f(angleRight, angleUp, 0)
        end
        return out
    end
    return {
        position = Position(aimX, aimY, aimZ),
        offset = Vec3f(offX, offY, offZ),
        angles = Vec3f(angleRight, angleUp, 0),
    }
end

end
