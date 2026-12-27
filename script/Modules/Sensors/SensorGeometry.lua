-- Directions and distances from a sensor: its objects' places are relative to
-- it, in metres.

local SensorGeometry = {}

--- How long a vector is.
---@param v SensorVec
---@return number
function SensorGeometry.length(v)
    return (math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z))
end

--- The angle between two directions from the sensor, in radians. atan2 of
--- the cross and dot products stays exact for small angles, where acos does not.
---@param a SensorVec
---@param b SensorVec
---@return number
function SensorGeometry.angleBetween(a, b)
    local cx = a.y * b.z - a.z * b.y
    local cy = a.z * b.x - a.x * b.z
    local cz = a.x * b.y - a.y * b.x
    return (math.atan2(math.sqrt(cx * cx + cy * cy + cz * cz), a.x * b.x + a.y * b.y + a.z * b.z))
end

--- The distance between two places.
---@param a SensorVec
---@param b SensorVec
---@return number
function SensorGeometry.separation(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return (math.sqrt(dx * dx + dy * dy + dz * dz))
end

return SensorGeometry
