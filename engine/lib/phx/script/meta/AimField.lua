-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class AimField
AimField = {}

---@return AimField
function AimField.Create() end

-- Starts this frame's target-point stream over from `seed`: the mounts then take its seeds in
-- the order they call `point` or `aim`.
---@param seed integer
function AimField:beginFrame(seed) end

-- Forgets the mount at `slot`'s pick and intercept time.
---@param slot integer
function AimField:reset(slot) end

-- The point a mount at `source` aims at on `target`: on `surface` (in the target's axes,
-- scaled and turned with it) when it has one, else its centre. The mount at `slot` keeps its
-- pick of the surface's triangles while the surface and its seed (the stream's next, plus
-- `point_seed` mod 1000) stay and its view of the target turns little; the point drifts on the
-- triangle over `time` by `amplitude` at `frequency`. A triangle faces the mount if its normal's
-- dot with the view is at least `min_facing`.
--
-- Writes the point's outputs (`OUT_POINT` to `OUT_ON_SURFACE`) into `out`.
---@param slot integer
---@param source Position
---@param target RigidBody
---@param surface TargetSurface?
---@param pointSeed integer
---@param time number
---@param amplitude number
---@param frequency number
---@param minFacing number
---@param out number[]
---@param out_size integer
function AimField:point(slot, source, target, surface, pointSeed, time, amplitude, frequency, minFacing, out, out_size) end

-- Aims the mount at `slot` (its body `mount`, on `parent`) at `target`: the point (`point`),
-- the intercept of the target's track with a shot at the weapon's speed (`Intercept::solve`,
-- started from the mount's last), the weapon's accuracy (a spread and jitter drawn from
-- `accuracy_seed`) and the turret's turn toward it at its traverse rate, within its limits.
-- Sets the mount body's rotation. `inp` holds the rest (`AIM_*`).
--
-- Writes `OUT_*` into `out` and returns the intercept's kind: `INTERCEPT_NONE` (no shot speed:
-- only the point is written), `INTERCEPT_FOUND` or `INTERCEPT_CLOSEST`.
---@param slot integer
---@param mount RigidBody
---@param parent RigidBody?
---@param target RigidBody
---@param surface TargetSurface?
---@param pointSeed integer
---@param accuracySeed integer
---@param inp number[]
---@param inp_size integer
---@param out number[]
---@param out_size integer
---@return integer
function AimField:aim(slot, mount, parent, target, surface, pointSeed, accuracySeed, inp, inp_size, out, out_size) end
