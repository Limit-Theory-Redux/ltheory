-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Physics
---@field Create fun(): Physics
Physics = {}

---@return Physics
function Physics.Create() end

-- Adds this rigid body to this physics world if it doesn't exist, otherwise do nothing.
--
-- Automatically adds all attached children.
---@param rigidBody RigidBody
function Physics:addRigidBody(rigidBody) end

-- Removes this rigid body from this physics world if it's added, otherwise do nothing.
--
-- Automatically removes all attached children.
---@param rigidBody RigidBody
function Physics:removeRigidBody(rigidBody) end

---@param dt number
function Physics:update(dt) end

-- This will fill the collision object with the collision information.
--
-- Will include results for both child and parent RigidBodys that are
-- colliding.
---@param iterator Collision
---@return boolean
function Physics:getNextCollision(iterator) end
