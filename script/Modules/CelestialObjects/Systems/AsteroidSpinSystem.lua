local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")

--- AsteroidSpinSystem — asteroids turn on their own axes. A rock's spin follows
--- from its seed: an axis (any direction: rocks tumble rather than turn upright)
--- and a period by its size (Config.gen.asteroids.spin). Belt rocks drawn
--- instanced turn in the vertex shader from the same numbers
--- (wvp_instanced_asteroid); a rock that becomes an entity carries a `Spin` and is
--- turned here, or by the system that places it (`Spin.driven`).
---@class AsteroidSpinSystem
local AsteroidSpinSystem = {}

-- The streams a rock's numbers are drawn from, started over for each: a load draws them for hundreds of thousands
-- of rocks, and a generator is an object of the engine's to make and free.
local rotationStream, spinStream = nil, nil

--- The rotation a belt rock starts with, from its seed (the instanced draw's).
---@param rotSeed integer
---@return Quat, RNG the rotation, and the stream it was drawn from (`ownOf` follows); the next call starts it over
function AsteroidSpinSystem.baseRotation(rotSeed)
    rotationStream = rotationStream or RNG.Create(rotSeed)
    local rng = rotationStream
    rng:reseed(rotSeed)
    local ax, ay, az = rng:getUniform() - 0.5, rng:getUniform() - 0.5, rng:getUniform() - 0.5
    local len = math.sqrt(ax * ax + ay * ay + az * az)
    if len > 0.001 then ax, ay, az = ax / len, ay / len, az / len else ax, ay, az = 0, 1, 0 end
    return Quat.FromAxisAngle(Vec3f(ax, ay, az), rng:getUniform() * math.pi * 2), rng
end

--- A belt rock's own number (-1 to 1): what its ground and tint differ by from others of its variant.
---@param rng RNG the stream `baseRotation` returned
---@return number
function AsteroidSpinSystem.ownOf(rng) return rng:getUniform() * 2 - 1 end

--- A rock's spin from its seed and radius: unit axis (x, y, z) and rate (rad/s);
--- small rocks turn in minutes, large ones over an hour or more.
---@param rotSeed integer
---@param scale number the rock's radius (game units)
---@return number, number, number, number
function AsteroidSpinSystem.spinOf(rotSeed, scale)
    local c = Config.gen.asteroids.spin
    spinStream = spinStream or RNG.Create(rotSeed)
    local rng = spinStream
    rng:reseed(rotSeed * 3 + 101)
    local x, y, z = rng:getGaussian(), rng:getGaussian(), rng:getGaussian()
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-6 then x, y, z, l = 0, 1, 0, 1 end
    local cuts = Config.gen.asteroids.sizeClass
    local band = scale < cuts.small and c.periodMinutes.small
        or (scale >= cuts.large and c.periodMinutes.large or c.periodMinutes.medium)
    local minutes = band[1] * (band[2] / band[1]) ^ rng:getUniform()
    -- A whole number of turns per cycle, so time can wrap at the cycle
    local turns = math.max(1, math.floor(c.cycleSeconds / (minutes * 60) + 0.5))
    local rate = 2 * math.pi * turns / c.cycleSeconds
    if rng:getUniform() < 0.5 then rate = -rate end
    return x / l, y / l, z / l, rate
end

--- The spin clock: seconds into the current cycle (every rock's period divides it).
---@return number
function AsteroidSpinSystem.clock()
    return Engine:getTime() % Config.gen.asteroids.spin.cycleSeconds
end

--- A `Spin` for a belt rock (its seed and radius), as the instanced draw turns it.
---@param rotSeed integer
---@param scale number
---@param driven boolean|nil
---@return SpinComponent
function AsteroidSpinSystem.spinFor(rotSeed, scale, driven)
    local base = AsteroidSpinSystem.baseRotation(rotSeed)
    local x, y, z, rate = AsteroidSpinSystem.spinOf(rotSeed, scale)
    return CelestialComponents.Spin(base, Vec3f(x, y, z), rate, driven)
end

--- Turn every spinning body that nothing else places to where it is now.
function AsteroidSpinSystem:update()
    local t = AsteroidSpinSystem.clock()
    for entity in Registry:view(CelestialComponents.Spin) do
        local spin = entity:get(CelestialComponents.Spin)
        if not spin.driven then
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb then rb:setKinematicTarget(rb:getPos(), spin:rotationAt(t)) end
        end
    end
end

return AsteroidSpinSystem
