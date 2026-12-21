---Beam aiming math shared by WeaponSystem and BeamSystem.
---Builds a stable right/up basis along source->target (reusing the previous
---basis so it cannot flip mid-frame) and computes the beam endpoint from aim
---angles plus optional per-effect sway, so a beam tracks its solved target
---point each frame.
local BeamAimHelper = {}

local ROOT_EPSILON = 0.000001
local TWO_PI = math.pi * 2

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param previousBasis BeamSwayBasis|nil
---@return BeamSwayBasis|nil
local function getBasis(sourcePosition, targetPosition, previousBasis)
    local dx = targetPosition.x - sourcePosition.x
    local dy = targetPosition.y - sourcePosition.y
    local dz = targetPosition.z - sourcePosition.z
    local distanceSquared = dx * dx + dy * dy + dz * dz
    if distanceSquared <= ROOT_EPSILON then
        return nil
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local lookX = dx * invDistance
    local lookY = dy * invDistance
    local lookZ = dz * invDistance
    local rightX
    local rightY
    local rightZ
    if previousBasis then
        local projection = previousBasis.rightX * lookX
            + previousBasis.rightY * lookY
            + previousBasis.rightZ * lookZ
        rightX = previousBasis.rightX - lookX * projection
        rightY = previousBasis.rightY - lookY * projection
        rightZ = previousBasis.rightZ - lookZ * projection
        local rightLength = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)
        if rightLength <= ROOT_EPSILON then
            rightX = nil
        else
            rightX = rightX / rightLength
            rightY = rightY / rightLength
            rightZ = rightZ / rightLength
        end
    end
    if not rightX then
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
    end

    return {
        distance = distance,
        lookX = lookX,
        lookY = lookY,
        lookZ = lookZ,
        rightX = rightX,
        rightY = rightY,
        rightZ = rightZ,
        upX = rightY * lookZ - rightZ * lookY,
        upY = rightZ * lookX - rightX * lookZ,
        upZ = rightX * lookY - rightY * lookX,
    }
end

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param previousBasis BeamSwayBasis|nil
---@return BeamSwayBasis|nil
function BeamAimHelper.getBasis(sourcePosition, targetPosition, previousBasis)
    assert(sourcePosition and targetPosition)
    return getBasis(sourcePosition, targetPosition, previousBasis)
end

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@param aimAngles Vec3f|nil angular right/up offsets in radians
---@param previousBasis BeamSwayBasis|nil
---@return Position the endpoint (double precision, like the world positions)
function BeamAimHelper.computeEndpoint(
    sourcePosition,
    targetPosition,
    effect,
    time,
    phase,
    aimAngles,
    previousBasis)
    assert(sourcePosition and targetPosition)
    local basis = getBasis(sourcePosition, targetPosition, previousBasis)
    if not basis then
        return Position(targetPosition.x, targetPosition.y, targetPosition.z)
    end

    aimAngles = aimAngles or Vec3f()
    local angleRight = aimAngles.x or 0
    local angleUp = aimAngles.y or 0
    local sway = type(effect) == "table" and (effect --[[@as table]]).sway or nil
    if sway then
        local amplitude = math.max(0, sway.amplitude or 0)
        if amplitude > 0 then
            local frequency = math.max(0, sway.frequency or 0)
            local secondaryFrequency = math.max(
                0,
                sway.secondaryFrequency or frequency * 0.73)
            local secondaryAmplitude = math.max(0, sway.secondaryAmplitude or 0.5)
            local swayPhase = phase or 0
            local swayTime = time or 0
            angleRight = angleRight + amplitude
                * math.sin(swayTime * frequency * TWO_PI + swayPhase)
            angleUp = angleUp + amplitude * secondaryAmplitude
                * math.sin(swayTime * secondaryFrequency * TWO_PI + swayPhase * 1.37)
        end
    end

    local rightOffset = math.tan(angleRight) * basis.distance
    local upOffset = math.tan(angleUp) * basis.distance
    return Position(
        targetPosition.x + basis.rightX * rightOffset + basis.upX * upOffset,
        targetPosition.y + basis.rightY * rightOffset + basis.upY * upOffset,
        targetPosition.z + basis.rightZ * rightOffset + basis.upZ * upOffset)
end

---Update `outBasis` in place from scalar source and target coordinates (zero allocations).
---@param sx number
---@param sy number
---@param sz number
---@param tx number
---@param ty number
---@param tz number
---@param outBasis BeamSwayBasis
---@param hasPrevious boolean
---@return boolean valid
function BeamAimHelper.updateBasisScalar(sx, sy, sz, tx, ty, tz, outBasis, hasPrevious)
    local dx = tx - sx
    local dy = ty - sy
    local dz = tz - sz
    local distanceSquared = dx * dx + dy * dy + dz * dz
    if distanceSquared <= ROOT_EPSILON then
        return false
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local lookX = dx * invDistance
    local lookY = dy * invDistance
    local lookZ = dz * invDistance
    ---@type number|nil
    local rightX
    ---@type number
    local rightY = 0
    ---@type number
    local rightZ = 0
    if hasPrevious then
        local projection = outBasis.rightX * lookX
            + outBasis.rightY * lookY
            + outBasis.rightZ * lookZ
        rightX = outBasis.rightX - lookX * projection
        rightY = outBasis.rightY - lookY * projection
        rightZ = outBasis.rightZ - lookZ * projection
        local rightLength = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)
        if rightLength <= ROOT_EPSILON then
            rightX = nil
        else
            rightX = rightX / rightLength
            rightY = rightY / rightLength
            rightZ = rightZ / rightLength
        end
    end
    if not rightX then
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
    end

    outBasis.distance = distance
    outBasis.lookX = lookX
    outBasis.lookY = lookY
    outBasis.lookZ = lookZ
    outBasis.rightX = rightX
    outBasis.rightY = rightY
    outBasis.rightZ = rightZ
    outBasis.upX = rightY * lookZ - rightZ * lookY
    outBasis.upY = rightZ * lookX - rightX * lookZ
    outBasis.upZ = rightX * lookY - rightY * lookX
    return true
end

---Compute a beam endpoint in scalar coordinates using an already-updated basis (zero allocations).
---@param tx number
---@param ty number
---@param tz number
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@param angleRight number
---@param angleUp number
---@param basis BeamSwayBasis|nil
---@param basisValid boolean
---@return number x, number y, number z
function BeamAimHelper.computeEndpointScalar(
    tx,
    ty,
    tz,
    effect,
    time,
    phase,
    angleRight,
    angleUp,
    basis,
    basisValid)
    if not basis or not basisValid then
        return tx, ty, tz
    end

    local aRight = angleRight or 0
    local aUp = angleUp or 0
    local sway = type(effect) == "table" and (effect --[[@as table]]).sway or nil
    if sway then
        local amplitude = math.max(0, sway.amplitude or 0)
        if amplitude > 0 then
            local frequency = math.max(0, sway.frequency or 0)
            local secondaryFrequency = math.max(
                0,
                sway.secondaryFrequency or frequency * 0.73)
            local secondaryAmplitude = math.max(0, sway.secondaryAmplitude or 0.5)
            local swayPhase = phase or 0
            local swayTime = time or 0
            aRight = aRight + amplitude
                * math.sin(swayTime * frequency * TWO_PI + swayPhase)
            aUp = aUp + amplitude * secondaryAmplitude
                * math.sin(swayTime * secondaryFrequency * TWO_PI + swayPhase * 1.37)
        end
    end

    local rightOffset = math.tan(aRight) * basis.distance
    local upOffset = math.tan(aUp) * basis.distance
    return tx + basis.rightX * rightOffset + basis.upX * upOffset,
        ty + basis.rightY * rightOffset + basis.upY * upOffset,
        tz + basis.rightZ * rightOffset + basis.upZ * upOffset
end

return BeamAimHelper
