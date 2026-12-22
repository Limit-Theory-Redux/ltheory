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
---@param outBasis BeamSwayBasis|nil
---@return BeamSwayBasis|nil
local function getBasis(sourcePosition, targetPosition, previousBasis, outBasis)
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
    ---@type number|nil
    local rightX
    ---@type number
    local rightY
    ---@type number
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

    local basis = outBasis or {}
    basis.distance = distance
    basis.lookX = lookX
    basis.lookY = lookY
    basis.lookZ = lookZ
    basis.rightX = rightX
    basis.rightY = rightY
    basis.rightZ = rightZ
    basis.upX = rightY * lookZ - rightZ * lookY
    basis.upY = rightZ * lookX - rightX * lookZ
    basis.upZ = rightX * lookY - rightY * lookX
    return basis
end

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param previousBasis BeamSwayBasis|nil
---@param outBasis BeamSwayBasis|nil
---@return BeamSwayBasis|nil
function BeamAimHelper.getBasis(sourcePosition, targetPosition, previousBasis, outBasis)
    assert(sourcePosition and targetPosition)
    return getBasis(sourcePosition, targetPosition, previousBasis, outBasis)
end

---@type BeamSwayBasis
local endpointBasisScratch = {
    distance = 0,
    lookX = 0, lookY = 0, lookZ = 0,
    rightX = 0, rightY = 0, rightZ = 0,
    upX = 0, upY = 0, upZ = 0,
}

---@param sourcePosition Position|Vec3f
---@param targetPosition Position|Vec3f
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@param aimAngles Vec3f|nil angular right/up offsets in radians
---@param previousBasis BeamSwayBasis|nil
---@param outPosition Position|nil
---@return Position the endpoint (double precision, like the world positions)
function BeamAimHelper.computeEndpoint(
    sourcePosition,
    targetPosition,
    effect,
    time,
    phase,
    aimAngles,
    previousBasis,
    outPosition)
    assert(sourcePosition and targetPosition)
    local basis = getBasis(sourcePosition, targetPosition, previousBasis, endpointBasisScratch)
    if not basis then
        if outPosition then
            outPosition.x = targetPosition.x
            outPosition.y = targetPosition.y
            outPosition.z = targetPosition.z
            return outPosition
        end
        return Position(targetPosition.x, targetPosition.y, targetPosition.z)
    end

    local angleRight = aimAngles and aimAngles.x or 0
    local angleUp = aimAngles and aimAngles.y or 0
    local sway = type(effect) == "table"
        and (effect --[[@as { sway?: { amplitude?: number, frequency?: number, secondaryFrequency?: number, secondaryAmplitude?: number } }]]).sway
        or nil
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
    local ex = targetPosition.x + basis.rightX * rightOffset + basis.upX * upOffset
    local ey = targetPosition.y + basis.rightY * rightOffset + basis.upY * upOffset
    local ez = targetPosition.z + basis.rightZ * rightOffset + basis.upZ * upOffset
    if outPosition then
        outPosition.x = ex
        outPosition.y = ey
        outPosition.z = ez
        return outPosition
    end
    return Position(ex, ey, ez)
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
---@param effect BeamDefinition|ProjectileDefinition|nil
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
    local sway = type(effect) == "table"
        and (effect --[[@as { sway?: { amplitude?: number, frequency?: number, secondaryFrequency?: number, secondaryAmplitude?: number } }]]).sway
        or nil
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
