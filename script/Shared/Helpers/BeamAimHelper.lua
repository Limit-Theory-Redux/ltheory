---Beam aiming math shared by WeaponSystem and BeamSystem.
---Builds a stable right/up basis along source->target (reusing the previous
---basis so it cannot flip mid-frame) and computes the beam endpoint from aim
---angles plus optional per-effect sway, so a beam tracks its solved target
---point each frame.
local BeamAimHelper = {}

local ROOT_EPSILON = 0.000001
local TWO_PI = math.pi * 2

-- The basis `computeEndpoint` works with, refilled at every call.
local endpointBasis = {}

local function getBasis(sourcePosition, targetPosition, previousBasis, out)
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

    -- Everything is read by now: `out` may be the previous basis.
    local basis = out or {}
    basis.distance = distance
    basis.lookX, basis.lookY, basis.lookZ = lookX, lookY, lookZ
    basis.rightX, basis.rightY, basis.rightZ = rightX, rightY, rightZ
    basis.upX = rightY * lookZ - rightZ * lookY
    basis.upY = rightZ * lookX - rightX * lookZ
    basis.upZ = rightX * lookY - rightY * lookX
    return basis
end

---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@param previousBasis table|nil
---@param out table|nil The basis is written into it (it may be `previousBasis`), else into a new table
---@return table|nil
function BeamAimHelper.getBasis(sourcePosition, targetPosition, previousBasis, out)
    assert(sourcePosition and targetPosition)
    return (getBasis(sourcePosition, targetPosition, previousBasis, out))
end

---A basis of its own with the values of `basis` (what keeps one that is refilled each turn takes a copy).
---@param basis table|nil
---@return table|nil
function BeamAimHelper.copyBasis(basis)
    if not basis then return nil end
    return {
        distance = basis.distance,
        lookX = basis.lookX, lookY = basis.lookY, lookZ = basis.lookZ,
        rightX = basis.rightX, rightY = basis.rightY, rightZ = basis.rightZ,
        upX = basis.upX, upY = basis.upY, upZ = basis.upZ,
    }
end

---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@param effect BeamDefinition|nil
---@param time number
---@param phase number
---@param aimAngles Vec3f|nil angular right/up offsets in radians
---@param previousBasis table|nil
---@param out Position|nil Written to if given, else a new position is returned
---@return Position the endpoint (double precision, like the world positions)
function BeamAimHelper.computeEndpoint(
    sourcePosition,
    targetPosition,
    effect,
    time,
    phase,
    aimAngles,
    previousBasis,
    out)
    assert(sourcePosition and targetPosition)
    out = out or Position()
    local basis = getBasis(sourcePosition, targetPosition, previousBasis, endpointBasis)
    if not basis then
        out.x, out.y, out.z = targetPosition.x, targetPosition.y, targetPosition.z
        return out
    end

    local angleRight = aimAngles and aimAngles.x or 0
    local angleUp = aimAngles and aimAngles.y or 0
    local sway = type(effect) == "table" and effect.sway or nil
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
    local x = targetPosition.x + basis.rightX * rightOffset + basis.upX * upOffset
    local y = targetPosition.y + basis.rightY * rightOffset + basis.upY * upOffset
    local z = targetPosition.z + basis.rightZ * rightOffset + basis.upZ * upOffset
    out.x, out.y, out.z = x, y, z
    return out
end

return BeamAimHelper
