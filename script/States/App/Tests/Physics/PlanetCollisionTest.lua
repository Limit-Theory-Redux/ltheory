-- Flies a player's hull and an independent hauler's into materialized planets, gas giants and moons through
-- the flight and drive systems: slow, at full boost and under the travel drive. Each flight logs how far the
-- ship's centre stayed over the body's sphere and over the ground drawn under it (below 0: inside). Ends with
-- a failure exit code when a centre got under either.
local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local PhysicsComponents     = require("Modules.Physics.Components")
local CoreComponents        = require("Modules.Core.Components")
local CelestialComponents   = require("Modules.CelestialObjects.Components")
local CelestialEntities     = require("Modules.CelestialObjects.Entities")
local ConstructComponents   = require("Modules.Constructs.Components")
local SpatialComponents     = require("Modules.Spatial.Components")
local SpatialEntities       = require("Modules.Spatial.Entities")
local SolarSystemVisualizer = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local PlanetHeight          = require("Modules.CelestialObjects.PlanetHeight")
local PlanetLook            = require("Modules.CelestialObjects.PlanetLook")
local ShipGenerator         = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem     = require("Modules.Physics.Systems.GravityWellSystem")
local SpawnerSystem         = require("Modules.Spawning.Systems.SpawnerSystem")
local ShipKinds             = require("Shared.Definitions.ShipKindDefs")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")

---@class PlanetCollisionTest: Application
local PlanetCollisionTest   = Subclass("PlanetCollisionTest", Application)

local STEP                  = 1 / 60
local DRIVE_SECONDS         = 120
local GRID                  = 128 -- heights a side of each cube face searched for a body's highest ground
local METRE                 = ScaleConfig:toGameUnits(1, "starSystem")

local BODIES                = {
    { name = "rocky planet", kind = "Planet", type = "Rocky",    radii = 1,    seed = 7 },
    { name = "gas giant",    kind = "Planet", type = "GasGiant", radii = 11,   seed = 11 },
    { name = "moon",         kind = "Moon",   type = "Barren",   radii = 0.27, seed = 3 },
}

local MODES                 = { "slow", "boost", "drive" }

---A body of `spec` materialized at `at`, with a gravity well; a body of a lumpy shape is drawn again from
---the next seed.
function PlanetCollisionTest:makeBody(spec, at)
    local radius = ScaleConfig:earthRadiiToGameUnits(spec.radii)
    local seed, entity, look = spec.seed, nil, nil
    repeat
        entity = CelestialEntities[spec.kind](seed)
        entity:add(CoreComponents.Type(spec.type))
        local transform = entity:get(PhysicsComponents.Transform)
        transform:setPos(at)
        transform:setScale(radius)
        SolarSystemVisualizer:materializeEntity(entity, self.world)
        local gen = entity:get(CelestialComponents.Gen.Planet) or entity:get(CelestialComponents.Gen.Moon)
        look = gen:getLook()
        local lumpy = (look.lumpy or 0) > 0
        if lumpy then
            Log.Info("PlanetCollisionTest: %s seed %d is lumpy, drawing another", spec.name, seed)
            self.world:removeRigidBody(entity:get(PhysicsComponents.RigidBody):getRigidBody())
            Registry:destroyEntity(entity)
            seed = seed + 1
        end
    until not lumpy
    local zone = SpatialEntities.Zone()
    zone:get(SpatialComponents.Shape):setRadius(radius * 40)
    Registry:attachEntity(entity, zone)
    return { radius = radius, look = look, rb = entity:get(PhysicsComponents.RigidBody):getRigidBody() }
end

---The drawn surface's distance from a body's centre in a unit direction.
function PlanetCollisionTest:ground(body, x, y, z)
    if body.look.style ~= PlanetLook.Styles.Terrain then return body.radius end
    local h = PlanetHeight.heightNow(body.look, x, y, z, 1e-6) or 0.5
    return body.radius * (1 + (h - 0.5) * PlanetHeight.terrainScale(body.look))
end

---The direction of a terrain body's highest ground.
function PlanetCollisionTest:peak(look)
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
    return dir.x, dir.y, dir.z
end

---A hull in the world with what flying needs, resting at `park`.
function PlanetCollisionTest:addShip(name, seed, config, park)
    config.position = park
    local entity = ShipGenerator:createFighter(seed, config)
    local profile = ConstructComponents.FlightProfile.ProfileOf(entity)
    entity:add(ConstructComponents.TravelDrive())
    entity:add(ConstructComponents.ControlInput())
    entity:add(PhysicsComponents.GravityWell(profile.linearDrag))
    local rb = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    self.world:addRigidBody(rb)
    Log.Info("PlanetCollisionTest: %s, hull radius %.0f m, top speed %.0f m/s, boost gain %.1f", name,
        rb:getScale() / METRE, profile.maxSpeed / METRE, profile.boostGain)
    return { name = name, entity = entity, rb = rb, profile = profile, park = park }
end

---Flies `ship` at a body's centre from direction `d` and returns the least distances of its centre over the
---sphere and over the ground, its speed where it was lowest over the sphere and its drive's state at the end.
function PlanetCollisionTest:fly(ship, body, dx, dy, dz, mode)
    local rb, profile, center = ship.rb, ship.profile, body.center
    local input = ship.entity:get(ConstructComponents.ControlInput)
    local drive = ship.entity:get(ConstructComponents.TravelDrive)
    local ground = self:ground(body, dx, dy, dz)
    local top = math.max(ground, body.radius)

    local speed, gap, seconds, throttle, boost = 0, body.radius * 2, DRIVE_SECONDS, 1, 0
    if mode == "slow" then
        speed = 100 * METRE
        gap, throttle = 0.02, speed / profile.maxSpeed
        seconds = gap / speed + 8
    elseif mode == "boost" then
        speed = profile.maxSpeed * (1 + profile.boostGain)
        gap, boost, seconds = speed * 2, 1, 10
    end

    local from = top + gap
    rb:setPos(Position(center.x + dx * from, center.y + dy * from, center.z + dz * from))
    rb:setRot(Quat.FromRotateTo(Quat.Identity():getForward(), Vec3f(-dx, -dy, -dz)))
    rb:setVelocity(Vec3f(-dx * speed, -dy * speed, -dz * speed), Vec3f(0, 0, 0))
    input:setThrustForward(throttle)
    input:setBoost(boost)
    if mode == "drive" then input:setDriveRequest(Enums.TravelDriveRequest.Engage) end

    local overSphere, overGround, at = math.huge, math.huge, 0
    for _ = 1, math.ceil(seconds / STEP) do
        ShipFlightSystem:update()
        TravelDriveSystem:update(STEP)
        self.world:update(STEP)
        local p = rb:getPos()
        local x, y, z = p.x - center.x, p.y - center.y, p.z - center.z
        local r = math.sqrt(x * x + y * y + z * z)
        if r - body.radius < overSphere then
            local v = rb:getVelocity()
            overSphere, at = r - body.radius, math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
        end
        overGround = math.min(overGround, r - ground)
        if r < body.radius * 0.5 then break end
    end

    local state = drive:getState()
    input:setThrustForward(0)
    input:setBoost(0)
    input:setDriveRequest(Enums.TravelDriveRequest.None)
    drive:setState("idle")
    drive:setCurrentMult(1)
    drive:setSettleTime(0)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    rb:setPos(ship.park)
    return overSphere, overGround, at, state
end

function PlanetCollisionTest:onInit()
    local passed, failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    local hauler = SpawnerSystem.hullConfigOf(ShipKinds.Hauler, {})
    hauler.scale = SpawnerSystem.scaleOf(hauler, 29)
    local ships = {
        self:addShip("player hull", 17, {
            scale = Config.game.shipHulls.scale[Enums.ShipHulls.Solo], flightProfile = Enums.FlightProfile.Solo,
        }, Position(0, 1000, 0)),
        self:addShip("AI hauler", 29, hauler, Position(0, 2000, 0)),
    }

    local bodies = {}
    for n, spec in ipairs(BODIES) do
        -- As far from the origin as a planet stands from its star.
        local center = Position(ScaleConfig:auToGameUnits(1), 0, n * 1e5)
        local body = self:makeBody(spec, center)
        body.name, body.center = spec.name, center
        bodies[#bodies + 1] = body
    end
    GravityWellSystem:collectZones()

    for _, body in ipairs(bodies) do
        Log.Info("PlanetCollisionTest: %s radius %.1f, collider bounds %.1f, scale %.1f", body.name, body.radius,
            body.rb:getBoundingRadius(), body.rb:getScale())
        local targets = { { name = "open spot", x = 0.6, y = 0.64, z = 0.48 } }
        if body.look.style == PlanetLook.Styles.Terrain then
            local x, y, z = self:peak(body.look)
            targets[#targets + 1] = { name = "highest ground", x = x, y = y, z = z }
        end
        for _, target in ipairs(targets) do
            local height = self:ground(body, target.x, target.y, target.z) - body.radius
            for _, ship in ipairs(ships) do
                for _, mode in ipairs(MODES) do
                    local sphere, ground, at, state = self:fly(ship, body, target.x, target.y, target.z, mode)
                    local ok = sphere >= 0 and ground >= 0
                    passed, failed = passed + (ok and 1 or 0), failed + (ok and 0 or 1)
                    Log.Info("PlanetCollisionTest: %s %s, %s (ground %+.0f m), %s, %s: over sphere %.0f m, "
                        .. "over ground %.0f m, %.0f m/s there, drive %s", ok and "pass" or "FAIL", body.name,
                        target.name, height / METRE, ship.name, mode, sphere / METRE, ground / METRE, at / METRE,
                        state)
                end
            end
        end
    end

    Log.Info("PlanetCollisionTest: %d cases passed, %d failed", passed, failed)
    self:quit(failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlanetCollisionTest
