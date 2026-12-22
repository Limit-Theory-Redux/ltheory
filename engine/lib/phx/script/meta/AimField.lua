-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) AimField
---@field Create fun(): AimField
AimField = {}

-- Creates a new per-battery `AimField`.
---@return AimField
function AimField.Create() end

-- Rewinds (or reseeds) the per-frame target-point seed stream for a new
-- tracking tick. Call once at the start of `WeaponTrackingSystem:update`.
---@param seed integer|uint64
function AimField:beginFrame(seed) end

-- Clears all per-mount pick caches and warm intercept times.
function AimField:clear() end

-- Resets a single mount slot's pick cache and warm intercept time (e.g.
-- when a mount holds fire).
---@param slot integer
function AimField:resetSlot(slot) end

-- Samples (or reuses the cached triangle pick for) a mount's target point
-- and advances the target-point seed stream in mount order. Used by beam
-- mounts so they share pick caching with projectile mounts while keeping
-- `BeamAimHelper` sway in Lua.
--
-- Writes `srcX..Z` (0..2), `tgtX..Z` (3..5), `hasLocal` (6), and
-- `locX..Z` (7..9) into `out` (at least 10 entries).
---@param slot integer
---@param mountBody RigidBody
---@param targetBody RigidBody
---@param surface TargetSurface?
---@param pointSeed integer|uint64
---@param time number
---@param minFacingDot number
---@param motionAmplitude number
---@param motionFrequency number
---@param out number[]
---@param out_size integer|uint64
function AimField:point(slot, mountBody, targetBody, surface, pointSeed, time, minFacingDot, motionAmplitude, motionFrequency, out, out_size) end

-- Solves one projectile mount's complete aiming pipeline in a single call:
-- surface sampling (with per-mount pick caching), intercept solving (with
-- per-mount warm start), accuracy spread/jitter, turret yaw/pitch slew
-- and readiness, and `mount_body:setRot`.
--
-- Reads `inputs` (`double[34]`) and writes `out` (`double[29]`). Returns
-- the intercept result kind (`0` = none, `1` = intercept, `2` = closest).
---@param slot integer
---@param mountBody RigidBody
---@param parentBody RigidBody?
---@param targetBody RigidBody
---@param surface TargetSurface?
---@param localRot Quat?
---@param pointSeed integer|uint64
---@param accuracySeed integer|uint64
---@param inputs number[]
---@param inputs_size integer|uint64
---@param out number[]
---@param out_size integer|uint64
---@return integer
function AimField:aim(slot, mountBody, parentBody, targetBody, surface, localRot, pointSeed, accuracySeed, inputs, inputs_size, out, out_size) end
