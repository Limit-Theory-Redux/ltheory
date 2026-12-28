local PhysicsComponents = require("Modules.Physics.Components")

-- A rigid body's state as plain data, for an archetype's recipe (`SaveArchetypes`): where it is, how
-- it is turned, and how fast it moves and spins. Restoring it puts a rebuilt body back exactly
-- where the saved one was, still moving.

local SavedBody = {}

-- A body moving or spinning slower than this (game units or radians a second: 10 cm/s) is saved as at
-- rest: what is left of a stop, which would not come back to the last digit.
local RESTING = 1e-5

---@param v Vec3f
---@return number[]
local function motion(v)
    if v.x * v.x + v.y * v.y + v.z * v.z < RESTING * RESTING then return { 0, 0, 0 } end
    -- `+ 0` turns a -0 into 0.
    return { v.x + 0, v.y + 0, v.z + 0 }
end

---@param entity Entity
---@return table|nil
function SavedBody.capture(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body then return nil end
    local p, q = body:getPos(), body:getRot()
    local v, w = Vec3f(), Vec3f()
    body:getVelocity(v)
    body:getVelocityA(w)
    -- `+ 0` turns a -0 into 0, which a rebuilt body gives back: a save then writes the same bytes.
    return {
        pos = { p.x + 0, p.y + 0, p.z + 0 },
        rot = { q.x + 0, q.y + 0, q.z + 0, q.w + 0 },
        vel = motion(v),
        spin = motion(w),
        scale = body:getScale() + 0,
    }
end

---The saved position, for a build that places the body as it makes it.
---@param state table|nil
---@return Position
function SavedBody.position(state)
    local p = state and state.pos or { 0, 0, 0 }
    return (Position(p[1], p[2], p[3]))
end

---Puts a rebuilt body where the saved one was, turned and moving as it was.
---@param entity Entity
---@param state table|nil
---@param withScale boolean|nil Restore the scale too (a body rescaled after its build)
function SavedBody.apply(entity, state, withScale)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body or not state then return end
    if withScale and state.scale then body:setScale(state.scale) end
    body:setPos(SavedBody.position(state))
    local r = state.rot
    if r then body:setRot(Quat.Create(r[1], r[2], r[3], r[4])) end
    local v, w = state.vel or { 0, 0, 0 }, state.spin or { 0, 0, 0 }
    body:setVelocity(Vec3f(v[1], v[2], v[3]), Vec3f(w[1], w[2], w[3]))
end

return SavedBody
