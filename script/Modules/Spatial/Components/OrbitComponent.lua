local Component = require("Core.ECS.Component")
local OrbitMath = require("Shared.Helpers.OrbitMath")

---@alias RadiansPerSecond number An angular speed in radians per second

---A Kepler orbit around the entity's parent, in the parent's frame (`OrbitMath`): its semi-major axis
---(the orbit radius), eccentricity, inclination, longitude of the ascending node and argument of
---periapsis, its mean anomaly (the phase) and how fast that advances. Angles are in radians. A body
---generated from orbital elements has them all (`setElements`); one placed otherwise has a circle,
---tilted about the x axis, through where it is.
---@class OrbitComponent: Component
---@overload fun(self: OrbitComponent, orbitRadius: gameunit): OrbitComponent subclass internal
---@overload fun(orbitRadius: gameunit): OrbitComponent subclass external
local OrbitComponent = Subclass("OrbitComponent", Component, function(self, orbitRadius)
    self:setComponentName("CelestialOrbitComponent")
    self:setOrbitRadius(orbitRadius)
    self.phase = 0
    self.angularSpeed = 0
    self.inclination = 0
    self.node = 0
    self.periapsis = 0
    self.eccentricity = 0
    ---@type boolean Whether the orbit's elements were set (`setElements`), not taken from the body's place
    self.fromElements = false
    self.running = false
end)

---Sets the orbit's shape and its place on it from orbital elements, as the body was generated.
---@param elements { inclination: number, node: number, periapsis: number, eccentricity: number, meanAnomaly: number } Radians
function OrbitComponent:setElements(elements)
    self.inclination = elements.inclination
    self.node = elements.node
    self.periapsis = elements.periapsis
    self.eccentricity = elements.eccentricity
    self.phase = elements.meanAnomaly
    self.fromElements = true
end

---@return boolean
function OrbitComponent:hasElements()
    return self.fromElements
end

---@return number node Longitude of the ascending node, radians
function OrbitComponent:getNode()
    return self.node
end

---@return number periapsis Argument of periapsis, radians
function OrbitComponent:getPeriapsis()
    return self.periapsis
end

---@return number eccentricity
function OrbitComponent:getEccentricity()
    return self.eccentricity
end

---Whether the orbit is in use: its phase and speed are set up from the body's place. An orbit that is
---not leaves the body where it is: it neither moves nor is predicted to.
---@param running boolean
function OrbitComponent:setRunning(running)
    self.running = running
end

---@return boolean running
function OrbitComponent:isRunning()
    return self.running
end

---@param orbitRadius gameunit
function OrbitComponent:setOrbitRadius(orbitRadius)
    self.orbitRadius = orbitRadius
end

---@return gameunit|nil orbitRadius
function OrbitComponent:getOrbitRadius()
    return self.orbitRadius
end

---@param phase number Mean anomaly, radians
function OrbitComponent:setPhase(phase)
    self.phase = phase
end

---@return number phase Radians
function OrbitComponent:getPhase()
    return self.phase
end

---@param angularSpeed RadiansPerSecond
function OrbitComponent:setAngularSpeed(angularSpeed)
    self.angularSpeed = angularSpeed
end

---@return RadiansPerSecond angularSpeed
function OrbitComponent:getAngularSpeed()
    return self.angularSpeed
end

---@param inclination number Radians
function OrbitComponent:setInclination(inclination)
    self.inclination = inclination
end

---@return number inclination Radians
function OrbitComponent:getInclination()
    return self.inclination
end

---Advance the phase by `dt` seconds.
---@param dt number
function OrbitComponent:advance(dt)
    self.phase = self.phase + self.angularSpeed * dt
end

---Where the body is relative to its parent `t` seconds from now, assuming the orbit keeps its speed.
---@param t number Seconds from now, may be negative
---@return gameunit x, gameunit y, gameunit z
function OrbitComponent:offsetAt(t)
    return OrbitMath.offsetAt(self.orbitRadius or 0, self.phase, self.angularSpeed, self.inclination, t,
        self.node, self.periapsis, self.eccentricity)
end

---The body's velocity relative to its parent `t` seconds from now.
---@param t number Seconds from now, may be negative
---@return gameunit vx, gameunit vy, gameunit vz Game units per second
function OrbitComponent:relativeVelocityAt(t)
    return OrbitMath.velocityAt(self.orbitRadius or 0, self.phase, self.angularSpeed, self.inclination, t,
        self.node, self.periapsis, self.eccentricity)
end

return OrbitComponent
