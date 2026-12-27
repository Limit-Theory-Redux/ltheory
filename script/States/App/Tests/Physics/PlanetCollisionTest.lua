-- Flies ships into materialized planets, gas giants and moons, from walking pace to travel-drive speeds, and
-- checks that they stay outside: over the sphere, and over the highest ground where a body has terrain. Ships
-- are held on their course by a force, as thrust holds them. Ends with a failure exit code on any failed case.
local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local PhysicsComponents     = require("Modules.Physics.Components")
local CoreComponents        = require("Modules.Core.Components")
local CelestialComponents   = require("Modules.CelestialObjects.Components")
local CelestialEntities     = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local PlanetHeight          = require("Modules.CelestialObjects.PlanetHeight")
local PlanetLook            = require("Modules.CelestialObjects.PlanetLook")
local ShipGenerator         = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local FlightScene           = require("States.App.Tests.Support.FlightScene")

---@class PlanetCollisionTest: Application
local PlanetCollisionTest   = Subclass("PlanetCollisionTest", Application)

local STEP                  = 1 / 60
local HOLD                  = 10 -- per second: how hard the force holds the course
local MAX_STEPS             = 900
local GRID                  = 128 -- heights a side of each cube face searched for a body's highest ground

local BODIES                = {
    { name = "rocky planet", kind = "Planet", type = "Rocky",    radii = 1,    seed = 7 },
    { name = "gas giant",    kind = "Planet", type = "GasGiant", radii = 11,   seed = 11 },
    { name = "moon",         kind = "Moon",   type = "Barren",   radii = 0.27, seed = 3 },
}

---@return Entity entity, RigidBody rb, gameunit radius
function PlanetCollisionTest:makeBody(spec, at)
    local radius = ScaleConfig:earthRadiiToGameUnits(spec.radii)
    local entity = CelestialEntities[spec.kind](spec.seed)
    entity:add(CoreComponents.Type(spec.type))
    local transform = entity:get(PhysicsComponents.Transform)
    transform:setPos(at)
    transform:setScale(radius)
    SolarSystemVisualizer:materializeEntity(entity, self.world)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return entity, rbCmp and rbCmp:getRigidBody(), radius
end

---The highest ground of a terrain body: the direction to it and how far it stands from the centre.
function PlanetCollisionTest:peak(look, radius)
    local best, dir = -math.huge, nil
    for face = 1, 6 do
        local got = assert(PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, GRID, 1e-3))
        for k = 1, GRID * GRID do
            if got.heights[k] > best then
                local i, j = (k - 1) % GRID, math.floor((k - 1) / GRID)
                best, dir = got.heights[k], PlanetHeight.direction(face, (i + 0.5) / GRID, (j + 0.5) / GRID)
            end
        end
    end
    local h = PlanetHeight.heightNow(look, dir.x, dir.y, dir.z, 1e-6) or best
    return dir.x, dir.y, dir.z, radius * (1 + (math.max(h, 0.5) - 0.5) * PlanetHeight.terrainScale(look))
end

---Flies `ship` from above toward the centre at `speed` and returns the least height of its centre over
---`surface` (below 0: inside).
function PlanetCollisionTest:fly(ship, center, dx, dy, dz, surface, speed)
    local rb = ship.rb
    local gap = math.max(speed * 0.5, 0.02)
    local from = surface + gap
    rb:setPos(Position(center.x + dx * from, center.y + dy * from, center.z + dz * from))
    local course = Vec3f(-dx * speed, -dy * speed, -dz * speed)
    rb:setVelocity(course, Vec3f(0, 0, 0))
    local steps = math.min(MAX_STEPS, math.ceil(2 * gap / (speed * STEP)) + 60)
    local least = math.huge
    for _ = 1, steps do
        local v = rb:getVelocity()
        local m = rb:getMass()
        rb:applyForce(Vec3f(m * HOLD * (course.x - v.x), m * HOLD * (course.y - v.y), m * HOLD * (course.z - v.z)))
        self.world:update(STEP)
        local p = rb:getPos()
        local x, y, z = p.x - center.x, p.y - center.y, p.z - center.z
        least = math.min(least, math.sqrt(x * x + y * y + z * z) - surface)
    end
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    rb:setPos(Position(center.x + dx * (surface + 50), center.y + dy * (surface + 50), center.z + dz * (surface + 50)))
    return least
end

function PlanetCollisionTest:ships()
    local hullRadius = Config.game.shipHulls.scale[Enums.ShipHulls.Solo]
    local ball = FlightScene.spawnShip(self.world, Position(0, 0, 0))
    local entity = ShipGenerator:createFighter(17, {
        position = Position(100, 0, 0), scale = hullRadius, flightProfile = Enums.FlightProfile.Solo,
    })
    local rb = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    self.world:addRigidBody(rb)
    return { { name = "sphere ship", rb = ball.rb }, { name = "hull ship", rb = rb } }
end

function PlanetCollisionTest:onInit()
    local passed, failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    local profile = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    local speeds = {
        { name = "slow", speed = ScaleConfig:toGameUnits(100, "starSystem") },
        { name = "cruise", speed = profile.maxSpeed },
        { name = "boost", speed = profile.maxSpeed * (1 + profile.boostGain) },
        { name = "drive 100 km/s", speed = ScaleConfig:toGameUnits(1e5, "starSystem") },
        { name = "drive 1000 km/s", speed = ScaleConfig:toGameUnits(1e6, "starSystem") },
    }
    local ships = self:ships()

    for n, spec in ipairs(BODIES) do
        -- As far from the origin as a planet stands from its star.
        local center = Position(ScaleConfig:auToGameUnits(1), 0, n * 1e5)
        local entity, body, radius = self:makeBody(spec, center)
        if not body then
            failed = failed + 1
            Log.Error("PlanetCollisionTest: %s has no rigid body", spec.name)
        else
            local gen = entity:get(CelestialComponents.Gen.Planet) or entity:get(CelestialComponents.Gen.Moon)
            local look = gen:getLook()
            Log.Info("PlanetCollisionTest: %s radius %.1f, body scale %.1f, lumpy %.2f, style %s", spec.name, radius,
                body:getScale(), look.lumpy or 0, tostring(look.style))
            local targets = {}
            if (look.lumpy or 0) == 0 then
                targets[#targets + 1] = { name = "sphere", x = 0.6, y = 0.64, z = 0.48, surface = radius }
            end
            if look.style == PlanetLook.Styles.Terrain and (look.lumpy or 0) == 0 then
                local x, y, z, surface = self:peak(look, radius)
                Log.Info("PlanetCollisionTest: %s highest ground %.0f m over the sphere", spec.name,
                    (surface - radius) / ScaleConfig:toGameUnits(1, "planet"))
                targets[#targets + 1] = { name = "highest ground", x = x, y = y, z = z, surface = surface }
            end
            for _, target in ipairs(targets) do
                for _, ship in ipairs(ships) do
                    for _, s in ipairs(speeds) do
                        local least = self:fly(ship, center, target.x, target.y, target.z, target.surface, s.speed)
                        local ok = least >= 0
                        passed, failed = passed + (ok and 1 or 0), failed + (ok and 0 or 1)
                        Log.Info("PlanetCollisionTest: %s %s, %s, %s, %s: least height %.0f m", ok and "pass" or "FAIL",
                            spec.name, target.name, ship.name, s.name, least / ScaleConfig:toGameUnits(1, "planet"))
                    end
                end
            end
        end
    end

    Log.Info("PlanetCollisionTest: %d cases passed, %d failed", passed, failed)
    self:quit(failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlanetCollisionTest
