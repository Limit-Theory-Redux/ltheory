local Registry = require("Core.ECS.Registry")
local CinematicShot = require("Modules.Cameras.Managers.CinematicShot")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")

local V = CinematicShot.vec
local cos, sin, tan, acos, pi = math.cos, math.sin, math.tan, math.acos, math.pi

---@class PlanetEdgePose a camera by its planet
---@field from Vec the unit way from the planet's middle to the camera
---@field distance number to the planet's middle
---@field x number where the planet's middle is in the picture: across, a unit ahead
---@field y number the same, up
---@field up Vec the camera's up, at right angles to `from`
---@field fov number vertical, degrees

---@alias Vec { x: number, y: number, z: number }

---The shot behind the main menu: close to a planet whose night side fills the picture's left, where the
---menu is, and whose sunlit edge runs down its middle; the camera drifts a little and stays. From another
---camera (`CinematicOpening`) it comes round the planet to its place. Its measures are
---`Config.render.cinematic.edge`.
---@class PlanetEdgeShot
---@field entity Entity the planet
---@overload fun(self: PlanetEdgeShot, planet: Entity, star: Entity, opening: CinematicOpening|nil): PlanetEdgeShot class internal
---@overload fun(planet: Entity, star: Entity, opening: CinematicOpening|nil): PlanetEdgeShot class external
local PlanetEdgeShot = Class("PlanetEdgeShot", function(self, planet, star, opening)
    self.entity, self.star = planet, star
    self.blend = opening and opening.blend or 0
    self.start = opening and self:poseOf(opening.eye, V.norm(V.sub(opening.look, opening.eye)), opening.fov)
    self.roll = self:chooseRoll()
end)

---@param entity Entity
---@return Vec
local function placeOf(entity)
    local p = entity:get(PhysicsComponents.Transform):getPos()
    return { x = p.x, y = p.y, z = p.z }
end

---The way the axis of a planet's rings points; nil without rings.
---@param planet Entity
---@return Vec|nil
local function ringAxis(planet)
    for ring in Registry:view(CelestialComponents.AsteroidRing) do
        local parent = ring:get(CoreComponents.Parent)
        local transform = ring:get(PhysicsComponents.Transform)
        if parent and transform and parent:getParent() == planet then
            local up = transform:getRot():getUp()
            return { x = up.x, y = up.y, z = up.z }
        end
    end
    return nil
end

---The scene's planet that shows best this way: one with air, whose edge glows, without rings to stand in,
---and large. Nil for a scene without planets.
---@return Entity|nil
function PlanetEdgeShot.choose()
    local best, bestScore, largest = nil, -math.huge, 1e-9
    for planet in Registry:view(CelestialComponents.Planet) do
        local transform = planet:get(PhysicsComponents.Transform)
        if transform then largest = math.max(largest, transform:getScale()) end
    end
    for planet in Registry:view(CelestialComponents.Planet) do
        local transform = planet:get(PhysicsComponents.Transform)
        if transform then
            local gen = planet:get(CelestialComponents.Gen.Planet)
            local look = gen and gen:getLook()
            local score = transform:getScale() / largest
            if look and (look.air or 0) > 0 then score = score + 1.5 end
            if ringAxis(planet) then score = score - 2 end
            if score > bestScore then best, bestScore = planet, score end
        end
    end
    return best
end

---The star the scene's light comes from; nil without one.
---@return Entity|nil
function PlanetEdgeShot.findStar()
    for star in Registry:view(CelestialComponents.Star) do
        if star:get(PhysicsComponents.Transform) then return star end
    end
    return nil
end

---Two directions at right angles to `axis` and to each other.
---@param axis Vec
---@return Vec a, Vec b
local function across(axis)
    local other = math.abs(axis.y) < 0.9 and { x = 0, y = 1, z = 0 } or { x = 1, y = 0, z = 0 }
    local a = V.norm(V.cross(axis, other))
    return a, V.cross(a, axis)
end

---The camera's place and up on its way round the star's direction: always the same angle off the star, with
---the light straight from the right, `roll` being which side of the planet it is on.
---@private
---@param roll number radians
---@param phase number the angle at the planet between the star and the camera, radians
---@return Vec from, Vec up
function PlanetEdgeShot:side(roll, phase)
    local sun = V.norm(V.sub(placeOf(self.star), placeOf(self.entity)), { x = 1, y = 0, z = 0 })
    local a, b = across(sun)
    local out = V.add(V.scale(a, cos(roll)), V.scale(b, sin(roll)))
    local from = V.add(V.scale(sun, cos(phase)), V.scale(out, sin(phase)))
    local right = V.norm(V.sub(sun, V.scale(from, V.dot(sun, from))))
    return from, V.cross(from, right)
end

---Which side of the planet the camera goes to: with the world upright in the picture, near where another
---camera leaves it, and clear of the planet's rings.
---@private
---@return number roll radians
function PlanetEdgeShot:chooseRoll()
    local phase, axis = math.rad(Config.render.cinematic.edge.phase), ringAxis(self.entity)
    local best, bestScore = 0, -math.huge
    for i = 0, 35 do
        local roll = i * pi / 18
        local from, up = self:side(roll, phase)
        local score = up.y
        if self.start then score = V.dot(from, self.start.from) + V.dot(up, self.start.up) end
        if axis then
            local above = math.abs(V.dot(from, axis))
            if above < 0.5 then score = score - 6 * (0.5 - above) end
        end
        if score > bestScore then best, bestScore = roll, score end
    end
    return best
end

---Another camera by the planet, upright as the world is.
---@private
---@param eye Vec
---@param forward Vec unit length
---@param fov number
---@return PlanetEdgePose
function PlanetEdgeShot:poseOf(eye, forward, fov)
    local out = V.sub(eye, placeOf(self.entity))
    local distance = V.len(out)
    local from = V.scale(out, 1 / distance)
    local to = V.scale(from, -1)
    local right = V.norm(V.cross(forward, { x = 0, y = 1, z = 0 }), { x = 1, y = 0, z = 0 })
    local up = V.cross(right, forward)
    local ahead = math.max(V.dot(to, forward), 1e-3)
    local level = V.norm(V.cross(right, to))
    if V.dot(level, up) < 0 then level = V.scale(level, -1) end
    return { from = from, distance = distance, x = V.dot(to, right) / ahead, y = V.dot(to, up) / ahead, up = level,
        fov = fov }
end

---Where the shot rests, `t` seconds into it.
---@private
---@param t number
---@return PlanetEdgePose
function PlanetEdgeShot:restPose(t)
    local cfg = Config.render.cinematic.edge
    local swing = sin(2 * pi * t / cfg.driftSeconds)
    local from, up = self:side(self.roll, math.rad(cfg.phase + cfg.drift * swing))
    local half = tan(math.rad(cfg.fov) / 2)
    local x, y = cfg.middle[1] * half, cfg.middle[2] * half
    -- The planet's size in the picture, from its middle to its edge, is how near the camera is.
    local size = math.atan(-x) + math.atan(cfg.rim * half)
    local radius = self.entity:get(PhysicsComponents.Transform):getScale()
    return { from = from, distance = radius / sin(size), x = x, y = y, up = up, fov = cfg.fov }
end

---The direction `u` of the way from `a` to `b`, round the shorter way.
---@param a Vec unit length
---@param b Vec unit length
---@param u number
---@return Vec
local function turn(a, b, u)
    local angle = acos(math.max(-1, math.min(1, V.dot(a, b))))
    if angle < 1e-4 or angle > pi - 1e-3 then return V.norm(V.add(V.scale(a, 1 - u), V.scale(b, u)), b) end
    local s = 1 / sin(angle)
    return V.add(V.scale(a, sin((1 - u) * angle) * s), V.scale(b, sin(u * angle) * s))
end

---The camera `t` seconds into the shot.
---@param t number
---@return Vec eye
---@return Vec look the point it looks at
---@return number fov degrees
---@return Vec up
---@return table state the planet, as the director's subjects are
function PlanetEdgeShot:pose(t)
    local pose = self:restPose(t)
    if self.start and t < self.blend then
        local a, u = self.start, CinematicShot.ease(t / self.blend)
        pose.from, pose.up = turn(a.from, pose.from, u), turn(a.up, pose.up, u)
        pose.distance = a.distance * (pose.distance / a.distance) ^ u
        pose.x, pose.y = a.x + (pose.x - a.x) * u, a.y + (pose.y - a.y) * u
        pose.fov = a.fov + (pose.fov - a.fov) * u
    end
    -- From looking at the planet's middle the camera turns by as much as puts that at (x, y).
    local to = V.scale(pose.from, -1)
    local right = V.norm(V.cross(to, pose.up), { x = 1, y = 0, z = 0 })
    local up = V.cross(right, to)
    local pitch = math.atan(-pose.y)
    local yaw = math.atan(-pose.x * cos(pitch))
    local ahead = V.add(V.scale(to, cos(yaw)), V.scale(right, sin(yaw)))
    local forward = V.add(V.scale(ahead, cos(pitch)), V.scale(up, sin(pitch)))
    local tilted = V.sub(V.scale(up, cos(pitch)), V.scale(ahead, sin(pitch)))
    local center = placeOf(self.entity)
    local eye = V.add(center, V.scale(pose.from, pose.distance))
    local radius = self.entity:get(PhysicsComponents.Transform):getScale()
    return eye, V.add(eye, V.scale(forward, pose.distance)), pose.fov, tilted, { center = center, radius = radius }
end

---@return boolean whether the planet and the star are still there
function PlanetEdgeShot:isValid()
    return Registry:hasEntity(self.entity) and Registry:hasEntity(self.star)
end

return PlanetEdgeShot
