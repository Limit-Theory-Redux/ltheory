-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) NpcFlight
---@field Create fun(): NpcFlight
NpcFlight = {}

---@return NpcFlight
function NpcFlight.Create() end

-- Forgets the obstacles listed last step.
function NpcFlight:clearObstacles() end

-- Adds something to path round: its key (an entity id), where it is, its clearance radius
-- and its own radius.
---@param key integer|uint64
---@param x number
---@param y number
---@param z number
---@param r number
---@param surface number
function NpcFlight:addObstacle(key, x, y, z, r, surface) end

---@return integer
function NpcFlight:getObstacleCount() end

-- Drops what is kept for a ship (the side it goes round).
---@param ship integer|uint64
function NpcFlight:forget(ship) end

-- Whether the way from `from` to `goal` is blocked; true sets the point to fly at instead
-- (`getWaypoint`).
---@param ship integer|uint64
---@param fx number
---@param fy number
---@param fz number
---@param gx number
---@param gy number
---@param gz number
---@return boolean
function NpcFlight:waypoint(ship, fx, fy, fz, gx, gy, gz) end

---@param result Position [out]
function NpcFlight:getWaypoint(result) end

-- One sublight step: accelerates the velocity `vx, vy, vz` (at most `accel·dt`) toward
-- `top` along the way to the goal, slowing so as to stop `range` short of it (no goal, or
-- there already: toward a stop), moves the body by it and turns it the way it flies.
---@param ship integer|uint64
---@param body RigidBody
---@param hasGoal boolean
---@param gx number
---@param gy number
---@param gz number
---@param range number
---@param top number
---@param accel number
---@param turnRate number
---@param vx number
---@param vy number
---@param vz number
---@param dt number
function NpcFlight:steer(ship, body, hasGoal, gx, gy, gz, range, top, accel, turnRate, vx, vy, vz, dt) end

-- One step of `step` toward the goal (round what is in the way, never past the turn) at
-- `speed`, turning the body the way it goes: a ship at warp, or in a convoy.
---@param ship integer|uint64
---@param body RigidBody
---@param gx number
---@param gy number
---@param gz number
---@param speed number
---@param step number
---@param turnRate number
---@param dt number
function NpcFlight:glide(ship, body, gx, gy, gz, speed, step, turnRate, dt) end

---@return number
function NpcFlight:getVelX() end

---@return number
function NpcFlight:getVelY() end

---@return number
function NpcFlight:getVelZ() end
