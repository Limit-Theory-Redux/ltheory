#![allow(unsafe_code)] // TODO: remove

use std::cell::Cell;
use std::collections::btree_map::Entry;
use std::collections::{BTreeMap, HashSet};
use std::ptr::NonNull;

use glam::Mat4;
use rapier3d_f64::prelude as rp;
use rapier3d_f64::prelude::nalgebra as na;

use crate::math::*;
use crate::physics::*;
use crate::render::*;
use crate::rf::Rf;

pub type CollisionGroup = u32;
pub type CollisionMask = u32;

/// The id a body's owner assigns to it and physics queries report; 0 means none.
pub type BodyUserId = u64;

/*
 * The following API functions are disabled for parent objects:
 * get_position_local, set_position_local, get_rotation_local, and
 * set_rotation_local.
 *
 * The following API functions are disabled for child objects:
 * apply_force, apply_torque, get_speed, get_velocity, get_angular_velocity,
 * set_position, set_rotation, and set_kinematic_target.
 *
 * The following API functions only have an effect once the child is removed
 * from its parent: set_collidable, set_collision_group, set_collision_mask,
 * set_drag, set_friction, set_kinematic, set_restitution,
 * set_sleep_threshold, and set_soft_ccd_prediction.
 *
 * The following API functions return information only about the current part
 * when the object is part of a compound: get_bounding_box_local,
 * get_bounding_box, and get_bounding_radius.
 *
 * The following API functions are only enabled for compound objects:
 * get_bounding_box_compound, get_bounding_box_local_compound,
 * and get_bounding_radius_compound.
 *
 * The local coordinate space of a child object is not scaled by the parent.
 * However, the position of the child will be multiplied by the parents scale.
 * Thus, the scale of the parent does not affect the size of the child and
 * local position is always 'relative to the parent'. A position of (1, 1, -1)
 * will always correspond to a point that will roughly coincide with the
 * right-top-front corner of the parents bounding box (assuming the vertices
 * of the mesh are contained in a cube that goes from (-1, -1, -1) to
 * (1, 1, 1)). When a parent is scaled the positions of children will be
 * multiplied in order to maintain the same relative position.
 */

pub(crate) struct RigidBodyParent {
    pub rigid_body: NonNull<RigidBody>,
    pub offset: na::Isometry3<rp::Real>,
}

pub struct RigidBody {
    rigid_body: RigidBodyWrapper,
    collider: ColliderWrapper,

    // These contain raw pointers to stable memory addresses of RigidBody's.
    // TODO: Replace these with an index into the PhysicsWorld.
    parent: Option<RigidBodyParent>,
    children: Vec<NonNull<RigidBody>>,
    triggers: Vec<NonNull<Trigger>>,

    // Fields to allow us to reconstruct the collision shape object.
    shape_type: CollisionShapeType,
    shape_scale: f32,
    /// The shape's bounding radius, once asked for: a convex hull's takes all its corners to find.
    bounding_radius: Cell<Option<f32>>,

    mass: f32,

    collidable: bool,
    collision_group: rp::InteractionGroups,

    /// Set by the owner and reported by physics queries; 0 means none.
    user_id: BodyUserId,
}

impl RigidBody {
    pub fn new(
        shape_scale: f32,
        shape_type: CollisionShapeType,
        shape: rp::SharedShape,
    ) -> Box<RigidBody> {
        let mut rigid_body = Box::new(RigidBody {
            rigid_body: RigidBodyWrapper::Removed(rp::RigidBodyBuilder::dynamic().build()),
            collider: ColliderWrapper::Removed(
                rp::ColliderBuilder::new(shape)
                    .restitution(0.4)
                    .mass(1.0)
                    .build(),
            ),
            parent: None,
            children: vec![],
            triggers: vec![],
            shape_type,
            shape_scale,
            bounding_radius: Cell::new(None),
            mass: 1.0,
            collidable: true,
            collision_group: rp::InteractionGroups::default(),
            user_id: 0,
        });

        // The collider stores a reference to the handle for this rigid body
        // in its user data, which currently is just the stable raw pointer.
        rigid_body.collider.as_mut().user_data = RigidBody::encode_as_user_data(&rigid_body);

        rigid_body
    }

    // Adds this rigid body and any children to the world.
    pub(crate) fn add_to_world(&mut self, world: Rf<PhysicsWorld>) {
        if self.collider.is_added() {
            return;
        }

        // If we have a parent, just add the collider as a child of it.
        if let Some(parent) = &self.parent {
            // Assumption: The parent is already in the world.
            let parent_ref = unsafe { parent.rigid_body.as_ref() };
            let parent_handle = parent_ref.rigid_body.added_as_ref().unwrap().0;

            // Add the collider to the parent rigid body.
            self.collider.set_added(world.clone(), |collider, w| {
                // Add the collider, then position it correctly.
                let handle =
                    w.colliders
                        .insert_with_parent(collider, *parent_handle, &mut w.rigid_bodies);
                w.get_mut(handle).set_position_wrt_parent(parent.offset);

                handle
            });
        } else {
            // Add rigid body.
            let rb_handle = self
                .rigid_body
                .set_added(world.clone(), |rb, w| w.rigid_bodies.insert(rb));

            // Add collider.
            self.collider.set_added(world.clone(), |collider, w| {
                w.colliders
                    .insert_with_parent(collider, rb_handle, &mut w.rigid_bodies)
            });

            // Recurse on children.
            for child in self.children.iter_mut() {
                unsafe { child.as_mut() }.add_to_world(world.clone());
            }
        }

        // Add triggers.
        for trigger in self.triggers.iter_mut() {
            unsafe { trigger.as_mut() }.add_to_world(world.clone());
        }
    }

    // Removes this rigid body and any children from the physics world.
    pub(crate) fn remove_from_world(
        &mut self,
        impulse_joint_set: &mut rp::ImpulseJointSet,
        multibody_joint_set: &mut rp::MultibodyJointSet,
    ) {
        if self.collider.is_removed() {
            return;
        }

        // Remove triggers from the world.
        for trigger in self.triggers.iter_mut() {
            unsafe { trigger.as_mut() }.remove_from_world();
        }

        // Remove children from the world.
        for child in self.children.iter_mut() {
            unsafe { child.as_mut() }.remove_collider_from_world();
        }

        // Remove this collider.
        self.remove_collider_from_world();

        // Remove the rigid body if this is a parent.
        if self.is_parent() {
            self.rigid_body.set_removed(|handle, w| {
                w.rigid_bodies
                    .remove(
                        handle,
                        &mut w.island_manager,
                        &mut w.colliders,
                        impulse_joint_set,
                        multibody_joint_set,
                        false,
                    )
                    .unwrap()
            });
        }
    }

    // Like remove_from_world, but just for the collider, as it doesn't need the impulse and multibody joint sets.
    // Used as a helper function in remove_from_world and detach.
    //
    // Valid for both parents and children.
    fn remove_collider_from_world(&mut self) {
        if self.collider.is_removed() {
            return;
        }

        // Remove collider.
        self.collider.set_removed(|handle, w| {
            w.colliders
                .remove(handle, &mut w.island_manager, &mut w.rigid_bodies, false)
                .unwrap()
        });
    }

    /// Links a RigidBody to a Rapier Collider, which we can later retrieve
    /// using linked_with_collider and linked_with_collider_mut.
    #[allow(clippy::borrowed_box)]
    pub(crate) fn encode_as_user_data(rb: &Box<RigidBody>) -> u128 {
        // TODO: Replace this with an arena index into the PhysicsWorld.
        &**rb as *const RigidBody as *mut RigidBody as u128
    }

    /// Retrieves a reference to the RigidBody linked to a Rapier Collider.
    ///
    /// The rest of the physics module guarantees that as long as a given
    /// collider exists, it's corresponding linked RigidBody exists as well.
    pub(crate) fn linked_with_collider(collider: &rp::Collider) -> Option<*const RigidBody> {
        if collider.user_data != 0 {
            Some(collider.user_data as *const RigidBody)
        } else {
            None
        }
    }

    /// Retrieves a mutable reference to the RigidBody linked to a Rapier Collider.
    ///
    /// The rest of the physics module guarantees that as long as a given
    /// collider exists, it's corresponding linked RigidBody exists as well.
    pub(crate) fn linked_with_collider_mut(collider: &rp::Collider) -> Option<*mut RigidBody> {
        if collider.user_data != 0 {
            Some(collider.user_data as *mut RigidBody)
        } else {
            None
        }
    }

    /// Reads the RigidBody linked to a Rapier Collider; None for an unlinked collider (a Trigger).
    fn read_linked<T>(collider: &rp::Collider, read: impl FnOnce(&RigidBody) -> T) -> Option<T> {
        // Sound: a linked collider's RigidBody outlives it (see linked_with_collider), and the
        // shared reference doesn't escape `read`.
        Self::linked_with_collider(collider).map(|rb| read(unsafe { &*rb }))
    }

    /// The user id of the RigidBody linked to a Rapier Collider; 0 for an unlinked collider
    /// or a body without an id.
    pub(crate) fn linked_user_id(collider: &rp::Collider) -> BodyUserId {
        Self::read_linked(collider, |rb| rb.user_id).unwrap_or(0)
    }

    /// The collision group set on the RigidBody linked to a Rapier Collider, whether or
    /// not it is collidable; no group for an unlinked collider.
    pub(crate) fn linked_collision_group(collider: &rp::Collider) -> CollisionGroup {
        Self::read_linked(collider, |rb| rb.collision_group.memberships.bits()).unwrap_or(0)
    }

    /// Is this rigid body a child of another?
    pub fn is_child(&self) -> bool {
        self.parent.is_some()
    }

    /// Is this rigid body a parent?
    pub fn is_parent(&self) -> bool {
        !self.children.is_empty()
    }

    pub(crate) fn get_parent_internal(&self) -> Option<&RigidBodyParent> {
        self.parent.as_ref()
    }

    pub(crate) fn add_trigger(&mut self, trigger: &mut Trigger) {
        self.triggers.push(type_to_non_null(trigger));
    }

    pub(crate) fn remove_trigger(&mut self, trigger: &mut Trigger) {
        self.triggers.swap_remove(
            self.triggers
                .iter()
                .position(|t| std::ptr::eq(t.as_ptr(), trigger))
                .expect("trigger missing from trigger list"),
        );
    }

    /// Returns the unscaled world matrix of this rigid body.
    fn get_world_transform_unscaled(&self) -> rp::Isometry<rp::Real> {
        if let Some(parent) = self.get_parent() {
            let collider = self.collider.as_ref();
            let parent_rb = parent.rigid_body.as_ref();

            let default = rp::Isometry::default();
            let transform = collider.position_wrt_parent().unwrap_or(&default); //.expect(format!("child {:?} does not have a position_wrt parent {:?}", self as *const _, parent).as_str());
            let parent_transform = parent_rb.position();
            parent_transform * transform
        } else {
            *self.rigid_body.as_ref().position()
        }
    }

    // Returns a reference to the collider object.
    pub fn get_collider_ref(&self) -> RefOrBorrow<'_, rp::Collider> {
        self.collider.as_ref()
    }

    // Returns the rapier handle of the root rigid body if this rigid body is
    // added to the world or is attached to another, None otherwise.
    pub fn get_rigid_body_handle(&self) -> Option<rp::RigidBodyHandle> {
        if self.is_child() {
            unsafe {
                self.parent
                    .as_ref()
                    .unwrap()
                    .rigid_body
                    .as_ref()
                    .get_rigid_body_handle()
            }
        } else if self.rigid_body.is_added() {
            Some(*self.rigid_body.added_as_ref().unwrap().0)
        } else {
            None
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl RigidBody {
    #[bind(name = "CreateBox")]
    pub fn new_box() -> Box<RigidBody> {
        let shape_type = CollisionShapeType::Box {
            half_extents: Vec3::ONE,
        };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateBoxFromMesh")]
    pub fn new_box_from_mesh(mesh: &mut Mesh) -> Box<RigidBody> {
        let mut bounds = Box3::default();
        mesh.get_bound(&mut bounds);
        let shape_type = CollisionShapeType::Box {
            half_extents: Vec3::new(
                f32::max(f32::abs(bounds.upper.x), f32::abs(bounds.lower.x)),
                f32::max(f32::abs(bounds.upper.y), f32::abs(bounds.lower.y)),
                f32::max(f32::abs(bounds.upper.z), f32::abs(bounds.lower.z)),
            ),
        };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateSphere")]
    pub fn new_sphere() -> Box<RigidBody> {
        let shape_type = CollisionShapeType::Sphere { radius: 1.0 };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateSphereFromMesh")]
    pub fn new_sphere_from_mesh(mesh: &mut Mesh) -> Box<RigidBody> {
        let shape_type = CollisionShapeType::Sphere {
            radius: mesh.get_radius(),
        };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateConvexHullFromMesh")]
    pub fn new_convex_hull_from_mesh(mesh: &mut Mesh) -> Box<RigidBody> {
        let shape_type = CollisionShapeType::ConvexHull { mesh: mesh.clone() };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateConvexDecompositionFromMesh")]
    pub fn new_convex_decomposition_from_mesh(mesh: &mut Mesh) -> Box<RigidBody> {
        let shape_type = CollisionShapeType::ConvexDecomposition { mesh: mesh.clone() };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    #[bind(name = "CreateTrimeshFromMesh")]
    pub fn new_trimesh_from_mesh(mesh: &mut Mesh) -> Box<RigidBody> {
        let shape_type = CollisionShapeType::Trimesh { mesh: mesh.clone() };
        let shape = shape_type.shape(1.0);
        Self::new(1.0, shape_type, shape)
    }

    /// Return a reference to the parent rigid body, that we can guarantee
    /// has a lifetime as long as self.
    #[bind(name = "GetParentBody")]
    pub fn get_parent(&self) -> Option<&RigidBody> {
        self.parent
            .as_ref()
            .map(|parent| unsafe { &*parent.rigid_body.as_ptr() })
    }

    pub fn apply_force(&mut self, force: &Vec3) {
        self.rigid_body.as_mut().add_force(force.to_na(), true);
    }

    pub fn apply_torque(&mut self, torque: &Vec3) {
        self.rigid_body.as_mut().add_torque(torque.to_na(), true);
    }

    /// Adds another rigid body as a child of this rigid body. This means that
    /// the child's position will be controlled by `self`.
    ///
    /// Only a single level of attachment is supported. Child objects do not
    /// affect the mass or inertia of the parent. Position is relative to the
    /// unscaled parent. i.e. it will be multiplied by the current scale. This
    /// function is O(1). Warning: if one object is attached to another and a
    /// third object happens to be between them this may trap the third object.
    /// The same issue may occur when spawning one compound inside another.
    ///
    /// This function expects that the child is not already in the physics
    /// world, as it will add it if the parent is already in the world.
    ///
    /// This function assumes that `self` is not already a child.
    pub fn attach(&mut self, child: &mut RigidBody, pos: &Vec3, rot: &Quat) {
        if std::ptr::eq(self, child) {
            panic!("Cannot attach object to itself!");
        }

        if self.is_child() {
            panic!(
                "Recursive attachment is not supported. Parent is already attached to something."
            );
        }

        if child.collider.is_added() && child.rigid_body.is_added() {
            panic!("Child has not been removed from physics.");
        }

        if child.is_child() {
            panic!("Child is already attached to a parent.");
        }

        // Compute the colliders relative position, scaled by the scale of the parent shape.
        let scaled_pos = *pos * self.shape_scale;

        // Set the parent-child link.
        self.children.push(type_to_non_null(child));
        child.parent = Some(RigidBodyParent {
            rigid_body: type_to_non_null(self),
            offset: na::Isometry3::from_parts(scaled_pos.to_na().into(), (*rot).to_na()),
        });

        // Set this child's mass to a negligible value.
        child.collider.as_mut().set_mass(0.000001);

        // Multiple colliders in Rapier can be attached to a single
        // rigid body, so there's no need to create a "compound shape"

        // If the rigid body is in the world, add the child now.
        if self.rigid_body.is_added() {
            child.add_to_world(self.rigid_body.added_as_ref().unwrap().1.clone());
        }
    }

    /// Removes a rigid body as a child of this rigid body. This means that
    /// the child's will be under control of it's own position.
    ///
    /// This function will result in a child that is not in the world anymore,
    /// so it will need to be re-added with physics.add_rigid_body(...).
    ///
    /// This function assumes that `self` is not already a child.
    pub fn detach(&mut self, child: &mut RigidBody) {
        if child.parent.is_none() || child.collider.is_removed() {
            panic!("Child is not attached to parent.");
        }

        if !std::ptr::eq(child.parent.as_ref().unwrap().rigid_body.as_ptr(), self) {
            panic!("Child is attached to a different rigid body.");
        }

        // Convert current transform to world coordinates.
        let parent_transform = *self.rigid_body.as_ref().position();

        // Compute the combined transform, then update the rigid body
        // transform of the child so it's in the right place once it's
        // re-added to the world.
        let combined_transform = parent_transform * child.parent.as_ref().unwrap().offset;
        child
            .rigid_body
            .as_mut()
            .set_position(combined_transform, true);

        // Remove from the world if needed.
        if child.collider.is_added() {
            child.remove_collider_from_world();
        }

        // Reset the child collider's mass.
        child.collider.as_mut().set_mass(child.mass as rp::Real);

        // Break parent-child link.
        self.children.swap_remove(
            self.children
                .iter()
                .position(|rb| std::ptr::eq(rb.as_ptr(), child))
                .expect("child missing from children list"),
        );
        child.parent = None;
    }

    /// Calculates the bounding box.
    #[bind(out_param = true)]
    pub fn get_bounding_box(&self) -> Box3 {
        let aabb = self.collider.as_ref().compute_aabb();
        Box3::new(
            Vec3::from_na_point(&aabb.mins),
            Vec3::from_na_point(&aabb.maxs),
        )
    }

    /// Calculates the compound bounding box.
    #[bind(out_param = true)]
    pub fn get_bounding_box_compound(&self) -> Box3 {
        if !self.is_parent() {
            panic!("Only enabled for parents");
        }

        if !self.collider.is_added() {
            panic!("Only enabled when added to the world");
        }

        let (collider_handle, world) = self.collider.added_as_ref().unwrap();
        let w = &mut *world.as_mut();

        // Get AABB of the main collider.
        let mut aabb = w.get(*collider_handle).compute_aabb();
        let parent_transform = *w.get(*collider_handle).position();

        // Incorporate the AABBs of any children.
        for child in self.children.iter() {
            let collider = unsafe { child.as_ref() }.collider.as_ref();
            let child_global_transform = parent_transform * collider.position_wrt_parent().unwrap();
            let child_aabb = collider.shape().compute_aabb(&child_global_transform);
            aabb.mins = aabb.mins.inf(&child_aabb.mins);
            aabb.maxs = aabb.maxs.sup(&child_aabb.maxs);
        }

        Box3::new(
            Vec3::from_na_point(&aabb.mins),
            Vec3::from_na_point(&aabb.maxs),
        )
    }

    /// Calculates the local bounding box.
    #[bind(out_param = true)]
    pub fn get_bounding_box_local(&self) -> Box3 {
        let aabb = self.collider.as_ref().shape().compute_local_aabb();
        Box3::new(
            Vec3::from_na_point(&aabb.mins),
            Vec3::from_na_point(&aabb.maxs),
        )
    }

    /// Calculates the local compound bounding box.
    #[bind(out_param = true)]
    pub fn get_bounding_box_local_compound(&self) -> Box3 {
        if !self.is_parent() {
            panic!("Only enabled for parents");
        }

        if !self.collider.is_added() {
            panic!("Only enabled when added to the world");
        }

        let (collider_handle, world) = self.collider.added_as_ref().unwrap();
        let w = &mut *world.as_mut();

        // Get AABB of the main collider.
        let mut aabb = w.get(*collider_handle).shape().compute_local_aabb();

        // Incorporate the AABBs of any children.
        for child in self.children.iter() {
            let collider = unsafe { child.as_ref() }.collider.as_ref();
            let child_aabb = collider
                .shape()
                .compute_aabb(collider.position_wrt_parent().unwrap());
            aabb.mins = aabb.mins.inf(&child_aabb.mins);
            aabb.maxs = aabb.maxs.sup(&child_aabb.maxs);
        }

        Box3::new(
            Vec3::from_na_point(&aabb.mins),
            Vec3::from_na_point(&aabb.maxs),
        )
    }

    pub fn get_bounding_radius(&self) -> f32 {
        if let Some(radius) = self.bounding_radius.get() {
            return radius;
        }
        let sphere = self
            .collider
            .as_ref()
            .shape()
            .compute_local_bounding_sphere();
        let radius = sphere.radius() as f32;
        self.bounding_radius.set(Some(radius));
        radius
    }

    pub fn get_bounding_radius_compound(&self) -> f32 {
        // Compute the compounds bounding radius by taking the max of all child colliders bounding radii, offset by its local position.
        let mut max_radius = self.get_bounding_radius();
        for child in self.children.iter() {
            let collider = unsafe { child.as_ref() }.collider.as_ref();
            let child_bounding_sphere = collider
                .shape()
                .compute_bounding_sphere(collider.position_wrt_parent().unwrap());
            max_radius = f32::max(max_radius, child_bounding_sphere.radius() as f32);
        }
        max_radius
    }

    pub fn get_speed(&self) -> f32 {
        self.rigid_body.as_ref().linvel().norm() as f32
    }

    /// Returns the local -> world matrix for this rigid body.
    ///
    /// This assumes that the world matrix relative to the cameras frame of reference i.e. the camera is always at the origin.
    pub fn get_to_world_matrix(&self, camera_pos: &Position) -> Matrix {
        let m1 = Matrix::from_rp(&self.get_world_transform_unscaled(), camera_pos);
        let m2 = Matrix::from(Mat4::from_scale(Vec3::splat(self.get_scale())));
        m1.product(&m2)
    }

    /// Like `get_to_world_matrix`, but writes into the caller-provided
    /// matrix instead of allocating a new one (3 fewer managed Matrix
    /// allocations per call). The Lua side keeps a persistent scratch
    /// matrix per entity and reuses it every frame.
    pub fn get_to_world_matrix_into(&self, camera_pos: &Position, out: &mut Matrix) {
        let m1 = Matrix::from_rp(&self.get_world_transform_unscaled(), camera_pos);
        let m2 = Matrix::from(Mat4::from_scale(Vec3::splat(self.get_scale())));
        *out = m1;
        out.i_product(&m2);
    }

    /// Returns the world -> local matrix for this rigid body.
    ///
    /// This assumes that the world matrix relative to the cameras frame of reference i.e. the camera is always at the origin.
    pub fn get_to_local_matrix(&self, camera_pos: &Position) -> Matrix {
        self.get_to_world_matrix(camera_pos).inverse()
    }

    /// Like `get_to_local_matrix`, but writes into the caller-provided
    /// matrix (no allocation; inverse computed in place).
    pub fn get_to_local_matrix_into(&self, camera_pos: &Position, out: &mut Matrix) {
        self.get_to_world_matrix_into(camera_pos, out);
        out.i_inverse();
    }

    #[bind(out_param = true)]
    pub fn get_velocity(&self) -> Vec3 {
        Vec3::from_na(self.rigid_body.as_ref().linvel())
    }

    #[bind(name = "GetVelocityA", out_param = true)]
    pub fn get_angular_velocity(&self) -> Vec3 {
        Vec3::from_na(self.rigid_body.as_ref().angvel())
    }

    /// The moments of inertia of this object's own collider about its principal axes: its local
    /// x, y and z axes once its mass is set axis-aligned.
    #[bind(name = "GetInertiaLocal", out_param = true)]
    pub fn get_inertia_local(&self) -> Vec3 {
        Vec3::from_na(&self.collider.as_ref().mass_properties().principal_inertia())
    }

    /// Sets the body's linear and angular velocity (world axes), waking it: a body that comes back
    /// into the world moving as something else moved it (a ship that was virtual), or at rest.
    pub fn set_velocity(&mut self, linear: &Vec3, angular: &Vec3) {
        let mut rb = self.rigid_body.as_mut();
        rb.set_linvel(
            rp::Vector::new(
                linear.x as rp::Real,
                linear.y as rp::Real,
                linear.z as rp::Real,
            ),
            true,
        );
        rb.set_angvel(
            rp::Vector::new(
                angular.x as rp::Real,
                angular.y as rp::Real,
                angular.z as rp::Real,
            ),
            true,
        );
    }

    /// When disabled, the object will pass through others without colliding.
    /// Physics queries still return it.
    pub fn set_collidable(&mut self, collidable: bool) {
        self.collidable = collidable;
        let collision_group = if self.collidable {
            self.collision_group
        } else {
            rp::InteractionGroups::none()
        };
        self.collider.as_mut().set_collision_groups(collision_group);
    }

    pub fn set_collision_group(&mut self, group: u32) {
        self.collision_group.memberships = group.into();
        let collision_group = if self.collidable {
            self.collision_group
        } else {
            rp::InteractionGroups::none()
        };
        self.collider.as_mut().set_collision_groups(collision_group);
    }

    pub fn set_collision_mask(&mut self, mask: u32) {
        self.collision_group.filter = mask.into();
        let collision_group = if self.collidable {
            self.collision_group
        } else {
            rp::InteractionGroups::none()
        };
        self.collider.as_mut().set_collision_groups(collision_group);
    }

    pub fn set_drag(&mut self, linear: f32, angular: f32) {
        let mut rb = self.rigid_body.as_mut();
        rb.set_linear_damping(linear as rp::Real);
        rb.set_angular_damping(angular as rp::Real);
    }

    pub fn set_friction(&mut self, friction: f32) {
        self.collider.as_mut().set_friction(friction as rp::Real);
    }

    pub fn set_kinematic(&mut self, kinematic: bool) {
        let body_type = if kinematic {
            rp::RigidBodyType::KinematicPositionBased
        } else {
            rp::RigidBodyType::Dynamic
        };
        self.rigid_body.as_mut().set_body_type(body_type, true);
    }

    pub fn set_restitution(&mut self, restitution: f32) {
        self.collider
            .as_mut()
            .set_restitution(restitution as rp::Real);
    }

    pub fn set_sleep_threshold(&mut self, linear: f32, angular: f32) {
        let mut rb = self.rigid_body.as_mut();
        rb.activation_mut().normalized_linear_threshold = linear as rp::Real;
        rb.activation_mut().angular_threshold = angular as rp::Real;
    }

    /// How far ahead along its path, in game units, contacts are predicted (Rapier's soft
    /// CCD); 0 disables it. Larger distances enlarge the body's broad-phase box.
    pub fn set_soft_ccd_prediction(&mut self, distance: f64) {
        self.rigid_body.as_mut().set_soft_ccd_prediction(distance);
    }

    /// How far along a ray, in its own shape's space (its pose left out), the body's shape is first
    /// met: from `origin` along `dir`, as a share of `dir` up to `max_share`; -1 when it is not. Hollow:
    /// a ray from inside the shape meets it where it leaves. A body need not be in a world for this
    /// (a trimesh of a hull, kept to test lines against the hull as it is drawn).
    pub fn cast_local_ray(&self, origin: &Vec3, dir: &Vec3, max_share: f32) -> f32 {
        let ray = rp::Ray::new(
            na::Point3::new(origin.x as f64, origin.y as f64, origin.z as f64),
            na::Vector3::new(dir.x as f64, dir.y as f64, dir.z as f64),
        );
        let collider = self.get_collider_ref();
        match collider
            .shape()
            .cast_local_ray(&ray, max_share as f64, false)
        {
            Some(t) => t as f32,
            None => -1.0,
        }
    }

    /// The id physics queries report for this body; 0 means none.
    // `u64`, not `BodyUserId`: the FFI generator doesn't resolve aliases.
    pub fn get_user_id(&self) -> u64 {
        self.user_id
    }

    /// Sets the id physics queries report for this body, such as the id of the entity
    /// that owns it; 0 means none.
    // `u64`, not `BodyUserId`: the FFI generator doesn't resolve aliases.
    pub fn set_user_id(&mut self, id: u64) {
        self.user_id = id;
    }

    pub fn get_mass(&self) -> f32 {
        self.mass
    }

    /// The mass of child objects does not affect the mass or inertia of the parent
    pub fn set_mass(&mut self, mass: f32) {
        self.mass = mass;

        // Only update the colliders mass if we're not attached to something, as
        // the expectation is that a child collider's mass does not contribute
        // to the parent's mass.
        if !self.is_child() {
            self.collider.as_mut().set_mass(mass as rp::Real);
        }
    }

    /// Sets the mass with the inertia of a solid box the size of the collider's local bounding box,
    /// its axes the body's own: a flying body turns about each of its axes on its own, as its
    /// controller assumes. The inertia a hull's shape gives can have its principal axes off the
    /// body's (a hull heavier on top: fins, towers), and a hard pitch or yaw then rolls it too.
    pub fn set_mass_axis_aligned(&mut self, mass: f32) {
        self.mass = mass;
        if self.is_child() {
            return;
        }
        let mut collider = self.collider.as_mut();
        let aabb = collider.shape().compute_local_aabb();
        let com = collider.shape().mass_properties(1.0).local_com;
        let half = aabb.half_extents();
        let m = mass as rp::Real;
        let inertia = rp::Vector::new(
            m * (half.y * half.y + half.z * half.z) / 3.0,
            m * (half.x * half.x + half.z * half.z) / 3.0,
            m * (half.x * half.x + half.y * half.y) / 3.0,
        );
        collider.set_mass_properties(rp::MassProperties::new(com, m, inertia));
    }

    /// Children return the parent position.
    #[bind(name = "GetPos", out_param = true)]
    pub fn get_position(&self) -> Position {
        Position::from_na(&self.get_world_transform_unscaled().translation.vector)
    }

    /// Local coordinates are relative to the parent *before* scaling.
    #[bind(name = "GetPosLocal", out_param = true)]
    pub fn get_position_local(&self) -> Position {
        if let Some(parent) = &self.parent {
            Position::from_na(&parent.offset.translation.vector)
        } else {
            Position::ZERO
        }
    }

    #[bind(name = "SetPos")]
    pub fn set_position(&mut self, pos: &Position) {
        self.rigid_body.as_mut().set_translation(pos.to_na(), true);
    }

    /// Moves a kinematic body to `pos` and `rot` over the next physics step, so physics sees its
    /// velocity: contacts push dynamic bodies and `get_velocity` reports the motion. Unlike
    /// `set_position` and `set_rotation`, which teleport, the body stays where it is until then.
    ///
    /// # Panics
    /// If the body is not kinematic, which Rapier would silently ignore.
    pub fn set_kinematic_target(&mut self, pos: &Position, rot: &Quat) {
        let mut rigid_body = self.rigid_body.as_mut();
        assert!(
            rigid_body.is_kinematic(),
            "set_kinematic_target needs a kinematic body"
        );
        rigid_body.set_next_kinematic_position(na::Isometry3::from_parts(
            na::Translation3::from(pos.to_na()),
            rot.to_na(),
        ));
    }

    /// Local coordinates are relative to the parent *before* scaling. The
    /// given position will be multiplied by the parent's scale.
    #[bind(name = "SetPosLocal")]
    pub fn set_position_local(&mut self, pos: &Position) {
        if let Some(parent) = &mut self.parent {
            parent.offset.translation.vector = pos.to_na();
            self.collider
                .as_mut()
                .set_position_wrt_parent(parent.offset);

            for trigger in self.triggers.iter_mut() {
                unsafe { trigger.as_mut() }.refresh_collider_offset();
            }
        }
    }

    #[bind(name = "GetRot", out_param = true)]
    pub fn get_rotation(&self) -> Quat {
        Quat::from_na(&self.get_world_transform_unscaled().rotation)
    }

    #[bind(name = "GetRotLocal", out_param = true)]
    pub fn get_rotation_local(&self) -> Quat {
        if let Some(parent) = &self.parent {
            Quat::from_na(&parent.offset.rotation)
        } else {
            Quat::identity()
        }
    }

    #[bind(name = "SetRot")]
    pub fn set_rotation(&mut self, rot: &mut Quat) {
        self.rigid_body.as_mut().set_rotation(rot.to_na(), true);
    }

    #[bind(name = "SetRotLocal")]
    pub fn set_rotation_local(&mut self, rot: &Quat) {
        if let Some(parent) = &mut self.parent {
            parent.offset.rotation = Quat::to_na(rot);
            self.collider
                .as_mut()
                .set_position_wrt_parent(parent.offset);

            for trigger in self.triggers.iter_mut() {
                unsafe { trigger.as_mut() }.refresh_collider_offset();
            }
        }
    }

    pub fn get_scale(&self) -> f32 {
        self.shape_scale
    }

    /// When called on a parent object the positions of all children will be
    /// multiplied such that they retain the same relative position. Child
    /// scale is not affected by parent scale (i.e. it is not inherited).
    pub fn set_scale(&mut self, scale: f32) {
        if scale == self.shape_scale {
            return;
        }

        let scale_ratio = scale / self.shape_scale;

        // Update shape.
        self.shape_scale = scale;
        self.collider
            .as_mut()
            .set_shape(self.shape_type.shape(scale));
        self.bounding_radius.set(None);

        // Children keep the same relative position.
        for child in self.children.iter_mut() {
            let child = unsafe { child.as_mut() };
            let scaled_position = child.get_position_local() * scale_ratio as f64;
            child.set_position_local(&scaled_position);
        }

        for trigger in self.triggers.iter_mut() {
            let trigger = unsafe { trigger.as_mut() };
            let scaled_position = trigger.get_position_local() * scale_ratio as f64;
            trigger.set_position_local(&scaled_position);
        }
    }

    pub fn distance_to(&self, target: &RigidBody) -> f64 {
        let my_position = self.get_position();
        let target_position = target.get_position();

        my_position.distance(target_position)
    }

    pub fn is_sleeping(&self) -> bool {
        self.rigid_body.as_ref().is_sleeping()
    }
}

/// Names an added rigid body in a physics world by its Rapier handles. Handles are generational,
/// so they stop resolving once the body leaves the world.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct BodyHandles {
    body: rp::RigidBodyHandle,
    collider: rp::ColliderHandle,
}

/// A body's pose, motion and extent as the physics world holds them, in game units.
#[derive(Clone, Copy, Debug)]
pub(crate) struct BodyState {
    pub position: DVec3,
    pub velocity: DVec3,
    pub rotation: na::UnitQuaternion<rp::Real>,
    /// Angular velocity in world axes, in radians per second.
    pub angular_velocity: DVec3,
    /// Radius of the collider's bounding sphere.
    pub radius: f64,
    /// Mass in kilograms; 0 for a body without mass.
    pub mass: f64,
    /// The diagonal of the inverse angular inertia tensor about the body's own x, y and z axes;
    /// 0 on an axis without inertia.
    pub inverse_inertia: DVec3,
}

impl RigidBody {
    /// The handles of this body in `world`; None unless it is a root body added to that world.
    pub(crate) fn handles_in(&self, world: &Rf<PhysicsWorld>) -> Option<BodyHandles> {
        if self.is_child() {
            return None;
        }
        let (body, body_world) = self.rigid_body.added_as_ref()?;
        let (collider, _) = self.collider.added_as_ref()?;
        body_world.ptr_eq(world).then_some(BodyHandles {
            body: *body,
            collider: *collider,
        })
    }
}

/// A number that names a Rapier body for as long as it lives, and never again after it is
/// removed: the handle's index and generation.
pub(crate) type BodyKey = u64;

fn body_key(handle: rp::RigidBodyHandle) -> BodyKey {
    let (index, generation) = handle.into_raw_parts();
    (BodyKey::from(generation) << u32::BITS) | BodyKey::from(index)
}

impl BodyHandles {
    /// The key of the Rapier body (the compound's root, for a compound).
    pub(crate) fn key(&self) -> BodyKey {
        body_key(self.body)
    }
}

/// A root body found by [`PhysicsWorld::sense_ball`], as a sphere that covers all its colliders.
#[derive(Clone, Copy, Debug)]
pub(crate) struct SensedBody {
    pub position: DVec3,
    pub velocity: DVec3,
    pub radius: f64,
}

impl PhysicsWorld {
    /// Adds to `found`, by key, each root body that has a collider within `radius` of `centre`,
    /// whose collision group shares a bit with `mask` and whose key is not in `skip`. A compound
    /// is one body: its sphere covers the colliders of all its parts. Triggers are not bodies.
    /// Reads the query index as `Physics::update` last refreshed it.
    pub(crate) fn sense_ball(
        &self,
        centre: DVec3,
        radius: f64,
        mask: CollisionMask,
        skip: &HashSet<BodyKey>,
        found: &mut BTreeMap<BodyKey, SensedBody>,
    ) {
        let sensed = |collider: &rp::Collider| {
            collider
                .parent()
                .map(body_key)
                .filter(|key| !skip.contains(key))
        };
        let predicate = |_: rp::ColliderHandle, collider: &rp::Collider| {
            RigidBody::linked_collision_group(collider) & mask != 0 && sensed(collider).is_some()
        };
        let filter = rp::QueryFilter {
            predicate: Some(&predicate),
            ..Default::default()
        };
        self.query_pipeline.intersections_with_shape(
            &self.rigid_bodies,
            &self.colliders,
            &rp::Isometry::translation(centre.x, centre.y, centre.z),
            &rp::Ball::new(radius),
            filter,
            |handle| {
                let collider = self.get(handle);
                // The predicate already kept only sensed colliders, so the skip set isn't read again.
                if let Some(parent) = collider.parent() {
                    if let Entry::Vacant(slot) = found.entry(body_key(parent)) {
                        if let Some(body) = self.sphere_of(parent) {
                            slot.insert(body);
                        }
                    }
                }
                true
            },
        );
    }

    /// The sphere around the body's position that covers all its colliders; None once the body
    /// has left this world.
    fn sphere_of(&self, handle: rp::RigidBodyHandle) -> Option<SensedBody> {
        let body = self.rigid_bodies.get(handle)?;
        let origin = body.translation();
        let radius = body
            .colliders()
            .iter()
            .filter_map(|&collider| self.colliders.get(collider))
            .map(|collider| {
                let sphere = collider
                    .shape()
                    .compute_bounding_sphere(collider.position());
                (sphere.center().coords - origin).norm() + sphere.radius()
            })
            .fold(0.0, f64::max);
        let velocity = body.linvel();
        Some(SensedBody {
            position: DVec3::new(origin.x, origin.y, origin.z),
            velocity: DVec3::new(velocity.x, velocity.y, velocity.z),
            radius,
        })
    }

    /// The state of the body named by `handles`; None once it has left this world.
    pub(crate) fn body_state(&self, handles: &BodyHandles) -> Option<BodyState> {
        let body = self.rigid_bodies.get(handles.body)?;
        let collider = self.colliders.get(handles.collider)?;
        let position = body.translation();
        let velocity = body.linvel();
        let angular_velocity = body.angvel();
        let inverse_inertia = body
            .mass_properties()
            .local_mprops
            .reconstruct_inverse_inertia_matrix();
        Some(BodyState {
            position: DVec3::new(position.x, position.y, position.z),
            velocity: DVec3::new(velocity.x, velocity.y, velocity.z),
            rotation: *body.rotation(),
            angular_velocity: DVec3::new(
                angular_velocity.x,
                angular_velocity.y,
                angular_velocity.z,
            ),
            radius: collider.shape().compute_local_bounding_sphere().radius(),
            mass: body.mass(),
            inverse_inertia: DVec3::new(
                inverse_inertia[(0, 0)],
                inverse_inertia[(1, 1)],
                inverse_inertia[(2, 2)],
            ),
        })
    }
}

/// Access to Rapier body settings that the Lua API doesn't expose, for physics tests.
#[cfg(test)]
impl RigidBody {
    pub(crate) fn set_linear_velocity(&mut self, velocity: &na::Vector3<rp::Real>) {
        self.rigid_body.as_mut().set_linvel(*velocity, true);
    }

    pub(crate) fn enable_ccd(&mut self) {
        self.rigid_body.as_mut().enable_ccd(true);
    }
}

fn type_to_non_null<T>(reference: &mut T) -> NonNull<T> {
    NonNull::new(reference as *mut _).unwrap()
}
