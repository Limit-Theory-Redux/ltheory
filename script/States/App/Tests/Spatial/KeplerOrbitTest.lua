-- Checks that a generated system's orbits are the Kepler orbits of their elements everywhere they are
-- used: starts the Galaxy scenario and checks that every planet and moon has its generated elements
-- (and that they differ: tilted every way, some eccentric), that each body stands where its orbit
-- puts it and that the map's ellipse passes through it. Then it runs the orbits (the scenario keeps
-- its bodies still) and checks that each body moves at its orbit's velocity and that the planner's
-- snapshot predicts the bodies where the game does.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Spatial/KeplerOrbitTest
-- Design: doc/script/orbits.md

local ffi = require('ffi')
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local SpatialComponents = require('Modules.Spatial.Components')
local CoreComponents = require('Modules.Core.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local OrbitalSystem = require('Modules.CelestialObjects.Systems.OrbitalSystem')
local OrbitMath = require('Shared.Helpers.OrbitMath')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local PlannerSnapshot = require('Shared.Helpers.PlannerSnapshot')
local SystemPlanner = require('Shared.Helpers.SystemPlanner')
local Scene = require('Shared.Helpers.SystemPlannerScene')
local Game = require('States.App.LTheoryRedux')

---@class KeplerOrbitTest: LimitTheoryRedux
local KeplerOrbitTest = Subclass("KeplerOrbitTest", Game)

local SETTLE_FRAMES = 60
-- Errors allowed, as a share of the orbit's semi-major axis (positions) or its top speed.
local POSITION_SHARE = 1e-6
local VELOCITY_SHARE = 1e-4
-- Half-width of the central difference that approximates a velocity, as a share of the period.
local DIFF_SHARE = 1e-5
-- Seconds ahead the planner's prediction is compared at.
local AHEAD_S = { 0, 60, 3600 }

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
KeplerOrbitTest.autostartScenario = scenario
KeplerOrbitTest.autostartSeed = 7

function KeplerOrbitTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("KeplerOrbitTest: FAILED: " .. what, ...)
    end
    return ok
end

function KeplerOrbitTest:finish()
    Log.Info("KeplerOrbitTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function gap(ax, ay, az, bx, by, bz)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end

---The planets and moons of the live system, with their orbits and parents.
---@return { entity: Entity, orbit: OrbitComponent, parent: Entity, moon: boolean }[]
function KeplerOrbitTest:bodies()
    local list = {}
    for entity, orbit in Registry:view(SpatialComponents.Orbit) do
        local parent = entity:get(CoreComponents.Parent)
        parent = parent and parent:getParent()
        if parent and orbit:hasElements() then
            list[#list + 1] = { entity = entity, orbit = orbit, parent = parent }
        end
    end
    return list
end

---@param data EventData
function KeplerOrbitTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end

    local bodies = self:bodies()
    self:check(#bodies >= 3, "the system has planets and moons with orbital elements (%d)", #bodies)
    local nodes, eccentric, tilted = {}, 0, 0
    for _, b in ipairs(bodies) do
        local o = b.orbit
        nodes[string.format("%.3f", o:getNode())] = true
        if o:getEccentricity() > 0 then eccentric = eccentric + 1 end
        if math.abs(o:getInclination()) > 1e-6 then tilted = tilted + 1 end
        self:checkPlace(b)
    end
    local distinct = 0
    for _ in pairs(nodes) do distinct = distinct + 1 end
    self:check(distinct >= math.min(3, #bodies), "the orbits cross the system's plane in different places (%d nodes)", distinct)
    self:check(eccentric > 0, "some orbits are ellipses")
    self:check(tilted > 0, "some orbits are tilted")
    -- Run the orbits, as a scenario with `orbits` does: the elements keep each body where it is.
    OrbitalSystem:collectOrbiters(self.universe)
    for _, b in ipairs(bodies) do
        self:checkPlace(b)
        self:checkVelocity(b)
    end
    self:checkPlanner(bodies)
    self:finish()
end

---The body stands where its orbit puts it, and lies on the ellipse the map draws.
function KeplerOrbitTest:checkPlace(b)
    local o = b.orbit
    local a = o:getOrbitRadius()
    local p, pp = EntityPosition.Get(b.entity), EntityPosition.Get(b.parent)
    local ox, oy, oz = o:offsetAt(0)
    local off = gap(p.x - pp.x, p.y - pp.y, p.z - pp.z, ox, oy, oz)
    self:check(off <= POSITION_SHARE * a, "%s is on its orbit (%.3g of its axis off)", tostring(b.entity), off / a)

    local centre, u, v = OrbitMath.ellipse(a, o:getInclination(), o:getNode(), o:getPeriapsis(), o:getEccentricity())
    local E = OrbitMath.eccentricAnomaly(o:getPhase(), o:getEccentricity())
    local ex = centre[1] + a * (math.cos(E) * u[1] + math.sin(E) * v[1])
    local ey = centre[2] + a * (math.cos(E) * u[2] + math.sin(E) * v[2])
    local ez = centre[3] + a * (math.cos(E) * u[3] + math.sin(E) * v[3])
    self:check(gap(ex, ey, ez, ox, oy, oz) <= POSITION_SHARE * a, "%s lies on the ellipse the map draws", tostring(b.entity))
end

---The body's velocity is its orbit's (the change of its place over time).
function KeplerOrbitTest:checkVelocity(b)
    local o = b.orbit
    local a = o:getOrbitRadius()
    local h = DIFF_SHARE * 2 * math.pi / o:getAngularSpeed()
    local x1, y1, z1 = o:offsetAt(-h)
    local x2, y2, z2 = o:offsetAt(h)
    local vx, vy, vz = o:relativeVelocityAt(0)
    local top = OrbitMath.topSpeed(a, o:getAngularSpeed(), o:getEccentricity())
    local verr = gap((x2 - x1) / (2 * h), (y2 - y1) / (2 * h), (z2 - z1) / (2 * h), vx, vy, vz)
    self:check(verr <= VELOCITY_SHARE * top, "%s moves at its orbit's velocity (%.3g of its top speed off)",
        tostring(b.entity), verr / top)
end

---Whether a body belongs in the planner's snapshot. Gas clouds orbit too, but have no hull to fly round.
---@param entity Entity
---@return boolean
local function isPlanned(entity)
    return entity:get(CelestialComponents.Planet) ~= nil or entity:get(CelestialComponents.Moon) ~= nil
        or entity:get(CelestialComponents.Star) ~= nil or entity:get(ConstructComponents.SpaceStation) ~= nil
end

---The planner's snapshot holds every orbiting planet, moon and station, and predicts it where the game does.
function KeplerOrbitTest:checkPlanner(bodies)
    local snapshot = PlannerSnapshot.take(nil)
    local n = #snapshot.bodies
    local buffer = ffi.new("double[?]", n)
    for i = 1, n do buffer[i - 1] = snapshot.bodies[i] end
    Scene.begin(buffer, n / SystemPlanner.BODY_STRIDE, nil, 0, 1)
    for _, b in ipairs(bodies) do
        local index = snapshot.index[b.entity.id]
        if isPlanned(b.entity)
            and self:check(index ~= nil, "%s is in the planner's snapshot", tostring(b.entity)) then
            for _, t in ipairs(AHEAD_S) do
                local x, y, z = Scene.bodyPosition(index - 1, t)
                local q = OrbitalSystem:predictPos(b.entity, t)
                local off = gap(x, y, z, q.x, q.y, q.z)
                self:check(off <= POSITION_SHARE * b.orbit:getOrbitRadius() * 10,
                    "the planner predicts %s where the game does %d s ahead (%.3g off)", tostring(b.entity), t, off)
            end
        end
    end
end

return KeplerOrbitTest
