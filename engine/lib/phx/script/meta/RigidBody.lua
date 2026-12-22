-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) RigidBody
---@field CreateBox fun(): RigidBody
---@field CreateBoxFromMesh fun(mesh: Mesh): RigidBody
---@field CreateSphere fun(): RigidBody
---@field CreateSphereFromMesh fun(mesh: Mesh): RigidBody
---@field CreateConvexHullFromMesh fun(mesh: Mesh): RigidBody
---@field CreateConvexDecompositionFromMesh fun(mesh: Mesh): RigidBody
---@field RequestConvexDecomposition fun(mesh: Mesh)
---@field CreateConvexDecompositionDeferred fun(mesh: Mesh): RigidBody
---@field CreateTrimeshFromMesh fun(mesh: Mesh): RigidBody
RigidBody = {}

---@return RigidBody
function RigidBody.CreateBox() end

---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateBoxFromMesh(mesh) end

---@return RigidBody
function RigidBody.CreateSphere() end

---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateSphereFromMesh(mesh) end

---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateConvexHullFromMesh(mesh) end

---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateConvexDecompositionFromMesh(mesh) end

-- Start working out the mesh's convex decomposition on a worker
-- thread (CreateConvexDecompositionFromMesh blocks for it otherwise).
---@param mesh Mesh
function RigidBody.RequestConvexDecomposition(mesh) end

-- A body of the mesh's convex decomposition that never waits for it:
-- when it is not worked out yet, the work goes to a worker thread and
-- the body has the mesh's convex hull meanwhile, until
-- `updateDeferredShape` finds the decomposition done.
---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateConvexDecompositionDeferred(mesh) end

-- For a body made by `CreateConvexDecompositionDeferred`: takes its
-- real shape once the worker has it. True when the body has its real
-- shape (from now on there is nothing to do).
---@return boolean
function RigidBody:updateDeferredShape() end

---@param mesh Mesh
---@return RigidBody
function RigidBody.CreateTrimeshFromMesh(mesh) end

-- Return a reference to the parent rigid body, that we can guarantee
-- has a lifetime as long as self.
---@return RigidBody?
function RigidBody:getParentBody() end

---@param force Vec3f
function RigidBody:applyForce(force) end

---@param torque Vec3f
function RigidBody:applyTorque(torque) end

-- Adds another rigid body as a child of this rigid body. This means that
-- the child's position will be controlled by `self`.
--
-- Only a single level of attachment is supported. Child objects do not
-- affect the mass or inertia of the parent. Position is relative to the
-- unscaled parent. i.e. it will be multiplied by the current scale. This
-- function is O(1). Warning: if one object is attached to another and a
-- third object happens to be between them this may trap the third object.
-- The same issue may occur when spawning one compound inside another.
--
-- This function expects that the child is not already in the physics
-- world, as it will add it if the parent is already in the world.
--
-- This function assumes that `self` is not already a child.
---@param child RigidBody
---@param pos Vec3f
---@param rot Quat
function RigidBody:attach(child, pos, rot) end

-- Removes a rigid body as a child of this rigid body. This means that
-- the child's will be under control of it's own position.
--
-- This function will result in a child that is not in the world anymore,
-- so it will need to be re-added with physics.add_rigid_body(...).
--
-- This function assumes that `self` is not already a child.
---@param child RigidBody
function RigidBody:detach(child) end

-- Calculates the bounding box.
---@param result Box3f [out]
function RigidBody:getBoundingBox(result) end

-- Calculates the compound bounding box.
---@param result Box3f [out]
function RigidBody:getBoundingBoxCompound(result) end

-- Calculates the local bounding box.
---@param result Box3f [out]
function RigidBody:getBoundingBoxLocal(result) end

-- Calculates the local compound bounding box.
---@param result Box3f [out]
function RigidBody:getBoundingBoxLocalCompound(result) end

---@return number
function RigidBody:getBoundingRadius() end

---@return number
function RigidBody:getBoundingRadiusCompound() end

---@return number
function RigidBody:getSpeed() end

-- Returns the local -> world matrix for this rigid body.
--
-- This assumes that the world matrix relative to the cameras frame of reference i.e. the camera is always at the origin.
---@param cameraPos Position
---@return Matrix
function RigidBody:getToWorldMatrix(cameraPos) end

-- Like `get_to_world_matrix`, but writes into the caller-provided
-- matrix instead of allocating a new one (3 fewer managed Matrix
-- allocations per call). The Lua side keeps a persistent scratch
-- matrix per entity and reuses it every frame.
---@param cameraPos Position
---@param out Matrix
function RigidBody:getToWorldMatrixInto(cameraPos, out) end

-- Returns the world -> local matrix for this rigid body.
--
-- This assumes that the world matrix relative to the cameras frame of reference i.e. the camera is always at the origin.
---@param cameraPos Position
---@return Matrix
function RigidBody:getToLocalMatrix(cameraPos) end

-- Like `get_to_local_matrix`, but writes into the caller-provided
-- matrix (no allocation; inverse computed in place).
---@param cameraPos Position
---@param out Matrix
function RigidBody:getToLocalMatrixInto(cameraPos, out) end

---@param result Vec3f [out]
function RigidBody:getVelocity(result) end

-- Set how fast the body moves (world axes, units a second). For a
-- correction after the physics step, such as softening the knock a
-- contact gave (the game's bump handling).
---@param velocity Vec3f
function RigidBody:setVelocity(velocity) end

---@param result Vec3f [out]
function RigidBody:getVelocityA(result) end

-- Set how fast the body turns (world axes, radians a second). Steering
-- that asks for a turn rate sets it here directly instead of working
-- out a torque, which would need the body's inertia (from its collider's
-- shape, and very different about each axis for a long hull).
---@param velocity Vec3f
function RigidBody:setVelocityA(velocity) end

-- When disabled, the object will pass through others without colliding
-- and will not be returned from ray or shape casts.
---@param collidable boolean
function RigidBody:setCollidable(collidable) end

---@param group integer
function RigidBody:setCollisionGroup(group) end

---@param mask integer
function RigidBody:setCollisionMask(mask) end

---@param linear number
---@param angular number
function RigidBody:setDrag(linear, angular) end

---@param friction number
function RigidBody:setFriction(friction) end

---@param kinematic boolean
function RigidBody:setKinematic(kinematic) end

---@param restitution number
function RigidBody:setRestitution(restitution) end

---@param linear number
---@param angular number
function RigidBody:setSleepThreshold(linear, angular) end

---@return number
function RigidBody:getMass() end

-- The mass of child objects does not affect the mass or inertia of the parent
---@param mass number
function RigidBody:setMass(mass) end

-- Children return the parent position.
---@param result Position [out]
function RigidBody:getPos(result) end

-- Local coordinates are relative to the parent *before* scaling.
---@param result Position [out]
function RigidBody:getPosLocal(result) end

---@param pos Position
function RigidBody:setPos(pos) end

-- Local coordinates are relative to the parent *before* scaling. The
-- given position will be multiplied by the parent's scale.
---@param pos Position
function RigidBody:setPosLocal(pos) end

---@param result Quat [out]
function RigidBody:getRot(result) end

---@param result Quat [out]
function RigidBody:getRotLocal(result) end

---@param rot Quat
function RigidBody:setRot(rot) end

---@param rot Quat
function RigidBody:setRotLocal(rot) end

---@return number
function RigidBody:getScale() end

-- When called on a parent object the positions of all children will be
-- multiplied such that they retain the same relative position. Child
-- scale is not affected by parent scale (i.e. it is not inherited).
---@param scale number
function RigidBody:setScale(scale) end

---@param target RigidBody
---@return number
function RigidBody:distanceTo(target) end

---@return boolean
function RigidBody:isSleeping() end
