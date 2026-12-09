--- Orbit maths on plain numbers: no entities and no globals, so it runs in a worker or a test state.
--- An orbit is a Kepler ellipse in its parent's frame, given by its elements: the semi-major axis
--- (`radius`), the eccentricity, the inclination, the longitude of the ascending node and the
--- argument of periapsis, and the mean anomaly (`phase`) and its rate (`angularSpeed`, the mean
--- motion). The reference plane is the system's x–z plane with y up; angles are in radians. With the
--- node and the periapsis at zero the periapsis lies on +x, the orbit runs from +x toward +z and its
--- plane is tilted about the x axis by the inclination; with the eccentricity zero as well it is the
--- circle of that radius.
--- Design: doc/script/orbits.md.
local sin, cos, sqrt, abs = math.sin, math.cos, math.sqrt, math.abs

local OrbitMath = {}

-- Newton steps of Kepler's equation at most, and the change below which it has converged.
local KEPLER_ITERATIONS = 8
local KEPLER_TOLERANCE = 1e-10

--- The eccentric anomaly of mean anomaly `meanAnomaly` (Kepler's equation `E - e sin E = M`).
---@param meanAnomaly number Radians
---@param eccentricity number 0 to below 1
---@return number eccentricAnomaly Radians
function OrbitMath.eccentricAnomaly(meanAnomaly, eccentricity)
    if eccentricity == 0 then return meanAnomaly end
    local E = meanAnomaly + eccentricity * sin(meanAnomaly)
    for _ = 1, KEPLER_ITERATIONS do
        local dE = (E - eccentricity * sin(E) - meanAnomaly) / (1 - eccentricity * cos(E))
        E = E - dE
        if abs(dE) < KEPLER_TOLERANCE then break end
    end
    return E
end

--- The orbit plane's axes in the parent's frame: `p` toward the periapsis and `q` a quarter turn
--- ahead of it, in the direction of motion. Both are unit vectors.
---@param inclination number Radians
---@param node number|nil Longitude of the ascending node, radians
---@param periapsis number|nil Argument of periapsis, radians
---@return number px, number py, number pz, number qx, number qy, number qz
function OrbitMath.axes(inclination, node, periapsis)
    local ci, si = cos(inclination), sin(inclination)
    local cn, sn = cos(node or 0), sin(node or 0)
    local cw, sw = cos(periapsis or 0), sin(periapsis or 0)
    -- The elements' reference plane is their x–y with z up; the system's is its x–z with y up.
    local px, pz, py = cn * cw - sn * sw * ci, sn * cw + cn * sw * ci, sw * si
    local qx, qz, qy = -cn * sw - sn * cw * ci, -sn * sw + cn * cw * ci, cw * si
    return px, py, pz, qx, qy, qz
end

--- The body's offset from its parent `t` seconds after the phase was taken.
---@param radius number Semi-major axis, game units
---@param phase number Mean anomaly at t = 0, radians
---@param angularSpeed number Mean motion, radians per second
---@param inclination number Radians
---@param t number Seconds, may be negative
---@param node number|nil Longitude of the ascending node, radians (0)
---@param periapsis number|nil Argument of periapsis, radians (0)
---@param eccentricity number|nil 0 to below 1 (0)
---@return number x, number y, number z
function OrbitMath.offsetAt(radius, phase, angularSpeed, inclination, t, node, periapsis, eccentricity)
    local e = eccentricity or 0
    local E = OrbitMath.eccentricAnomaly(phase + angularSpeed * t, e)
    local a, b = radius * (cos(E) - e), radius * sqrt(1 - e * e) * sin(E)
    local px, py, pz, qx, qy, qz = OrbitMath.axes(inclination, node, periapsis)
    return a * px + b * qx, a * py + b * qy, a * pz + b * qz
end

--- The body's velocity relative to its parent `t` seconds after the phase was taken.
---@param radius number Semi-major axis, game units
---@param phase number Mean anomaly at t = 0, radians
---@param angularSpeed number Mean motion, radians per second
---@param inclination number Radians
---@param t number Seconds, may be negative
---@param node number|nil Radians (0)
---@param periapsis number|nil Radians (0)
---@param eccentricity number|nil (0)
---@return number vx, number vy, number vz Game units per second
function OrbitMath.velocityAt(radius, phase, angularSpeed, inclination, t, node, periapsis, eccentricity)
    local e = eccentricity or 0
    local E = OrbitMath.eccentricAnomaly(phase + angularSpeed * t, e)
    local rate = angularSpeed / (1 - e * cos(E))
    local a, b = -radius * sin(E) * rate, radius * sqrt(1 - e * e) * cos(E) * rate
    local px, py, pz, qx, qy, qz = OrbitMath.axes(inclination, node, periapsis)
    return a * px + b * qx, a * py + b * qy, a * pz + b * qz
end

--- The fastest the body moves relative to its parent: at the periapsis.
---@param radius number Semi-major axis
---@param angularSpeed number Mean motion, radians per second
---@param eccentricity number|nil
---@return number speed Game units per second
function OrbitMath.topSpeed(radius, angularSpeed, eccentricity)
    local e = eccentricity or 0
    return abs(radius * angularSpeed) * sqrt((1 + e) / (1 - e))
end

--- The ellipse of an orbit, to draw it: its centre's offset from the parent, a unit axis `u`
--- toward the periapsis, and `v` a quarter turn ahead, `b / a` long (the semi-minor over the
--- semi-major axis). The point at eccentric anomaly E is `centre + radius · (cos E · u + sin E · v)`.
---@param radius number Semi-major axis
---@param inclination number Radians
---@param node number|nil Radians
---@param periapsis number|nil Radians
---@param eccentricity number|nil
---@return number[] centre, number[] u, number[] v
function OrbitMath.ellipse(radius, inclination, node, periapsis, eccentricity)
    local e = eccentricity or 0
    local px, py, pz, qx, qy, qz = OrbitMath.axes(inclination, node, periapsis)
    local minor = sqrt(1 - e * e)
    return { -radius * e * px, -radius * e * py, -radius * e * pz },
        { px, py, pz }, { qx * minor, qy * minor, qz * minor }
end

return OrbitMath
