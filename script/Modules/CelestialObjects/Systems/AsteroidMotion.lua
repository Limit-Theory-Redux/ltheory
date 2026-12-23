--- How a belt's rocks move: each turns slowly about an axis of its own and
--- drifts a little to and fro along it, so a field is not a still picture.
---
--- The far rocks do this on the GPU (res/shader/vertex/wvp_instanced_tex.glsl,
--- from the spin, phase and drift AsteroidBeltRenderer packs for each); the
--- near ones, made real by AsteroidFieldSystem, do the same sums here, so a
--- rock does not jump when it changes from one to the other.
---@alias AsteroidMotionTarget BeltAsteroidRecord|{ motion?: AsteroidMotionParams }

---@class (exact) AsteroidMotion
---@field clock number
---@field DRIFT_SHARE number
---@field advance fun(dt: number)
---@field of fun(a: AsteroidMotionTarget): AsteroidMotionParams
---@field at fun(a: AsteroidMotionTarget): number, number, number, Quat
---@field atInto fun(a: AsteroidMotionTarget, outRot: Quat): number, number, number
---@field offset fun(a: AsteroidMotionTarget): number, number, number, AsteroidMotionParams
local AsteroidMotion = {
    --- Seconds of motion so far: advanced with the simulation, so a paused
    --- game holds its rocks still.
    clock = 0,
    --- How far a rock drifts each way from its resting place, of its size
    DRIFT_SHARE = 0.04,
}

local TWO_PI = math.pi * 2
local SPIN_MIN, SPIN_MAX = 0.015, 0.09 -- rad/s: a turn in about 1 to 7 minutes
local DRIFT_SHARE = AsteroidMotion.DRIFT_SHARE

---@class (exact) AsteroidMotionParams
---@field rot Quat the rock's resting orientation
---@field spin number rad/s, either way
---@field phase number 0..2pi
---@field drift number how far it drifts each way, game units
---@field axis Vec3f the axis it turns about and drifts along (unit)

--- Advance the clock.
---@param dt number
function AsteroidMotion.advance(dt)
    AsteroidMotion.clock = AsteroidMotion.clock + (dt or 0)
end

--- A rock's motion, from its seed: the resting orientation the renderer
--- has always drawn it at, then its spin and drift. Worked out afresh
--- unless `at` has cached it (only the few near rocks are: a belt has
--- up to a hundred thousand).
---@param a AsteroidMotionTarget a belt asteroid { rotSeed, scale, ... }
---@return AsteroidMotionParams
function AsteroidMotion.of(a)
    local m = a.motion
    if m then return m end
    local rng = RNG.Create(a.rotSeed)
    -- The resting orientation: these draws are as they always were
    local ax = rng:getUniform() - 0.5
    local ay = rng:getUniform() - 0.5
    local az = rng:getUniform() - 0.5
    local len = math.sqrt(ax * ax + ay * ay + az * az)
    if len > 0.001 then ax, ay, az = ax / len, ay / len, az / len end
    local rot = Quat.FromAxisAngle(Vec3f(ax, ay, az), rng:getUniform() * TWO_PI)
    -- The motion: drawn after, so the resting orientation is unchanged
    local spin = (SPIN_MIN + (SPIN_MAX - SPIN_MIN) * rng:getUniform()) * (rng:getUniform() < 0.5 and -1 or 1)
    local phase = rng:getUniform() * TWO_PI
    -- The same axis the shader works out from the phase
    local ux, uy, uz = math.sin(phase * 1.7 + 0.3), math.cos(phase * 2.3), math.sin(phase * 3.1 + 1.1)
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    m = {
        rot = rot,
        spin = spin,
        phase = phase,
        drift = (a.scale or 1) * DRIFT_SHARE,
        axis = Vec3f(ux / ul, uy / ul, uz / ul),
    }
    return m
end

---@type LibPhx|nil
local libphx = nil
---@type Quat|nil
local scratchSpin = nil

--- Where a rock is now, as an offset from its resting place, and how it is
--- turned: the shader's sums.
---@param a AsteroidMotionTarget a belt asteroid
---@return number dx, number dy, number dz
---@return Quat rot
function AsteroidMotion.at(a)
    local dx, dy, dz, m = AsteroidMotion.offset(a)
    -- The tumble first (in the rock's own frame), then its resting turn
    local rot = m.rot * Quat.FromAxisAngle(m.axis, m.spin * AsteroidMotion.clock)
    return dx, dy, dz, rot
end

--- Allocation-free variant of `AsteroidMotion.at`: writes the rock's current
--- orientation into `outRot` using a module-local scratch quaternion.
---@param a AsteroidMotionTarget a belt asteroid
---@param outRot Quat destination quaternion mutated in place
---@return number dx, number dy, number dz
function AsteroidMotion.atInto(a, outRot)
    local dx, dy, dz, m = AsteroidMotion.offset(a)
    if not libphx or not scratchSpin then
        libphx = require("libphx").lib
        scratchSpin = Quat.Identity()
    end
    -- The tumble first (in the rock's own frame), then its resting turn
    libphx.Quat_FromAxisAngle(m.axis, m.spin * AsteroidMotion.clock, scratchSpin)
    libphx.Quat_Mul(m.rot, scratchSpin, outRot)
    return dx, dy, dz
end

--- Only where a rock's drift has it now, as an offset from its resting
--- place (no rotation worked out: for asking where it is).
---@param a AsteroidMotionTarget a belt asteroid
---@return number dx, number dy, number dz
---@return AsteroidMotionParams motion
function AsteroidMotion.offset(a)
    local m = a.motion
    if not m then
        m = AsteroidMotion.of(a)
        a.motion = m -- asked every frame while it is near
    end
    local rate = 0.1 + 0.2 * m.phase / TWO_PI
    local d = m.drift * math.sin(AsteroidMotion.clock * rate + m.phase)
    return m.axis.x * d, m.axis.y * d, m.axis.z * d, m
end

return AsteroidMotion
