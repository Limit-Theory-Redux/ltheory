-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class RigidBody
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

---@param result Vec3f [out]
function RigidBody:getVelocityA(result) end

-- The moments of inertia of this object's own collider about its principal axes: its local
-- x, y and z axes once its mass is set axis-aligned.
---@param result Vec3f [out]
function RigidBody:getInertiaLocal(result) end

-- Sets the body's linear and angular velocity (world axes), waking it: a body that comes back
-- into the world moving as something else moved it (a ship that was virtual), or at rest.
---@param linear Vec3f
---@param angular Vec3f
function RigidBody:setVelocity(linear, angular) end

-- When disabled, the object will pass through others without colliding.
-- Physics queries still return it.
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

-- How far ahead along its path, in game units, contacts are predicted (Rapier's soft
-- CCD); 0 disables it. Larger distances enlarge the body's broad-phase box.
---@param distance number
function RigidBody:setSoftCcdPrediction(distance) end

-- How far along a ray, in its own shape's space (its pose left out), the body's shape is first
-- met: from `origin` along `dir`, as a share of `dir` up to `max_share`; -1 when it is not. Hollow:
-- a ray from inside the shape meets it where it leaves. A body need not be in a world for this
-- (a trimesh of a hull, kept to test lines against the hull as it is drawn).
---@param origin Vec3f
---@param dir Vec3f
---@param maxShare number
---@return number
function RigidBody:castLocalRay(origin, dir, maxShare) end

-- The id physics queries report for this body; 0 means none.
---@return integer
function RigidBody:getUserId() end

-- Sets the id physics queries report for this body, such as the id of the entity
-- that owns it; 0 means none.
---@param id integer
function RigidBody:setUserId(id) end

---@return number
function RigidBody:getMass() end

-- The mass of child objects does not affect the mass or inertia of the parent
---@param mass number
function RigidBody:setMass(mass) end

-- Sets the mass with the inertia of a solid box the size of the collider's local bounding box,
-- its axes the body's own: a flying body turns about each of its axes on its own, as its
-- controller assumes. The inertia a hull's shape gives can have its principal axes off the
-- body's (a hull heavier on top: fins, towers), and a hard pitch or yaw then rolls it too.
---@param mass number
function RigidBody:setMassAxisAligned(mass) end

-- Children return the parent position.
---@param result Position [out]
function RigidBody:getPos(result) end

-- Local coordinates are relative to the parent *before* scaling.
---@param result Position [out]
function RigidBody:getPosLocal(result) end

---@param pos Position
function RigidBody:setPos(pos) end

-- Moves a kinematic body to `pos` and `rot` over the next physics step, so physics sees its
-- velocity: contacts push dynamic bodies and `get_velocity` reports the motion. Unlike
-- `set_position` and `set_rotation`, which teleport, the body stays where it is until then.
--
-- # Panics
-- If the body is not kinematic, which Rapier would silently ignore.
---@param pos Position
---@param rot Quat
function RigidBody:setKinematicTarget(pos, rot) end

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
