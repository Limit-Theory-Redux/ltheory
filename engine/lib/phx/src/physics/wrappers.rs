use std::cell::{Ref, RefMut};
use std::ops::{Deref, DerefMut};

use rapier3d_f64::prelude as rp;

use crate::physics::*;
use crate::rf::Rf;

pub enum RefOrBorrow<'a, T> {
    Ref(Ref<'a, T>),
    Borrow(&'a T),
}

impl<T> Deref for RefOrBorrow<'_, T> {
    type Target = T;

    #[inline]
    fn deref(&self) -> &T {
        match self {
            RefOrBorrow::Ref(r) => &**r,
            RefOrBorrow::Borrow(b) => *b,
        }
    }
}

pub enum RefMutOrBorrow<'a, T> {
    Ref(RefMut<'a, T>),
    Borrow(&'a mut T),
}

impl<T> Deref for RefMutOrBorrow<'_, T> {
    type Target = T;

    #[inline]
    fn deref(&self) -> &T {
        match self {
            RefMutOrBorrow::Ref(r) => &**r,
            RefMutOrBorrow::Borrow(b) => *b,
        }
    }
}

impl<T> DerefMut for RefMutOrBorrow<'_, T> {
    #[inline]
    fn deref_mut(&mut self) -> &mut T {
        match self {
            RefMutOrBorrow::Ref(r) => &mut **r,
            RefMutOrBorrow::Borrow(b) => *b,
        }
    }
}

/// A wrapper over two states:
/// - A rapier object that does not belong to a world
/// - A rapier object handle that has been added to a world
///
/// This wrapper allows us to access the underlying rapier type regardless of
/// whether it's been added to the world or not.
pub(crate) enum RapierWrapper<H: RapierHandle> {
    Removed(H::Object),
    Added(H, Rf<PhysicsWorld>),
    /// Transient sentinel used while moving ownership out of `&mut self` during
    /// state transitions without allocating a temporary `PhysicsWorld`.
    Empty,
}

impl<H: RapierHandle> RapierWrapper<H> {
    pub(crate) fn as_ref(&self) -> RefOrBorrow<'_, H::Object> {
        match self {
            RapierWrapper::Removed(t) => RefOrBorrow::Borrow(t),
            RapierWrapper::Added(handle, world) => {
                RefOrBorrow::Ref(Ref::map(world.as_ref(), |w| w.get(*handle)))
            }
            RapierWrapper::Empty => {
                unreachable!("RapierWrapper::as_ref called in transient Empty state")
            }
        }
    }

    pub(crate) fn as_mut(&mut self) -> RefMutOrBorrow<'_, H::Object> {
        match self {
            RapierWrapper::Removed(t) => RefMutOrBorrow::Borrow(t),
            RapierWrapper::Added(handle, world) => {
                RefMutOrBorrow::Ref(RefMut::map(world.as_mut(), |w| w.get_mut(*handle)))
            }
            RapierWrapper::Empty => {
                unreachable!("RapierWrapper::as_mut called in transient Empty state")
            }
        }
    }

    #[allow(dead_code)]
    pub(crate) fn removed_as_ref(&self) -> Option<&H::Object> {
        match self {
            RapierWrapper::Removed(collider) => Some(collider),
            RapierWrapper::Added(..) | RapierWrapper::Empty => None,
        }
    }

    pub(crate) fn added_as_ref(&self) -> Option<(&H, &Rf<PhysicsWorld>)> {
        match self {
            RapierWrapper::Added(handle, world) => Some((handle, world)),
            RapierWrapper::Removed(..) | RapierWrapper::Empty => None,
        }
    }

    pub(crate) fn set_added<F>(&mut self, world: Rf<PhysicsWorld>, f: F) -> H
    where
        F: FnOnce(H::Object, &mut PhysicsWorld) -> H,
    {
        if let RapierWrapper::Added(handle, _) = self {
            return *handle;
        }
        match std::mem::replace(self, RapierWrapper::Empty) {
            RapierWrapper::Removed(obj) => {
                let handle = f(obj, &mut *world.as_mut());
                *self = RapierWrapper::Added(handle, world);
                handle
            }
            RapierWrapper::Added(..) | RapierWrapper::Empty => {
                unreachable!("RapierWrapper::set_added called in transient Empty state")
            }
        }
    }

    pub(crate) fn set_removed<F>(&mut self, f: F)
    where
        F: FnOnce(H, &mut PhysicsWorld) -> H::Object,
    {
        if matches!(self, RapierWrapper::Removed(..) | RapierWrapper::Empty) {
            return;
        }
        match std::mem::replace(self, RapierWrapper::Empty) {
            RapierWrapper::Added(handle, world) => {
                *self = RapierWrapper::Removed(f(handle, &mut *world.as_mut()));
            }
            RapierWrapper::Removed(..) | RapierWrapper::Empty => {
                unreachable!("RapierWrapper::set_removed checked non-empty Added state")
            }
        }
    }

    pub(crate) fn is_added(&self) -> bool {
        match self {
            RapierWrapper::Removed(..) | RapierWrapper::Empty => false,
            RapierWrapper::Added(..) => true,
        }
    }

    pub(crate) fn is_removed(&self) -> bool {
        match self {
            RapierWrapper::Removed(..) | RapierWrapper::Empty => true,
            RapierWrapper::Added(..) => false,
        }
    }
}

pub(crate) type RigidBodyWrapper = RapierWrapper<rp::RigidBodyHandle>;
pub(crate) type ColliderWrapper = RapierWrapper<rp::ColliderHandle>;

#[cfg(test)]
mod tests {
    use std::panic::{self, AssertUnwindSafe};
    use std::time::Instant;

    use super::*;
    use crate::math::{Quat, Vec3};

    fn make_world() -> Rf<PhysicsWorld> {
        Rf::new(PhysicsWorld {
            island_manager: rp::IslandManager::new(),
            rigid_bodies: rp::RigidBodySet::new(),
            colliders: rp::ColliderSet::new(),
            narrow_phase: rp::NarrowPhase::new(),
        })
    }

    #[test]
    fn test_wrapper_transitions_and_access() {
        let world = make_world();
        let mut impulse_joints = rp::ImpulseJointSet::new();
        let mut multibody_joints = rp::MultibodyJointSet::new();

        let mut wrapper = RigidBodyWrapper::Removed(rp::RigidBodyBuilder::dynamic().build());

        assert!(wrapper.is_removed());
        assert!(!wrapper.is_added());
        assert!(wrapper.removed_as_ref().is_some());
        assert!(wrapper.added_as_ref().is_none());

        wrapper.as_mut().user_data = 42;
        assert_eq!(wrapper.as_ref().user_data, 42);

        let handle = wrapper.set_added(world.clone(), |rb, w| w.rigid_bodies.insert(rb));
        assert!(wrapper.is_added());
        assert!(!wrapper.is_removed());
        assert!(wrapper.removed_as_ref().is_none());
        assert_eq!(wrapper.added_as_ref().unwrap().0, &handle);
        assert_eq!(wrapper.as_ref().user_data, 42);

        wrapper.as_mut().user_data = 99;
        assert_eq!(wrapper.as_ref().user_data, 99);

        wrapper.set_removed(|h, w| {
            w.rigid_bodies
                .remove(
                    h,
                    &mut w.island_manager,
                    &mut w.colliders,
                    &mut impulse_joints,
                    &mut multibody_joints,
                    false,
                )
                .unwrap()
        });
        assert!(wrapper.is_removed());
        assert!(!wrapper.is_added());
        assert!(wrapper.removed_as_ref().is_some());
        assert!(wrapper.added_as_ref().is_none());
        assert_eq!(wrapper.as_ref().user_data, 99);
    }

    #[test]
    fn test_wrapper_idempotent_transitions() {
        let world = make_world();
        let mut impulse_joints = rp::ImpulseJointSet::new();
        let mut multibody_joints = rp::MultibodyJointSet::new();

        let mut wrapper = RigidBodyWrapper::Removed(rp::RigidBodyBuilder::dynamic().build());

        // Calling set_removed when already Removed should be a no-op.
        wrapper.set_removed(|_, _| panic!("set_removed closure should not run when Removed"));
        assert!(wrapper.is_removed());

        let handle = wrapper.set_added(world.clone(), |rb, w| w.rigid_bodies.insert(rb));

        // Calling set_added when already Added should return the existing handle without running f.
        let handle_again = wrapper.set_added(world.clone(), |_, _| {
            panic!("set_added closure should not run when already Added")
        });
        assert_eq!(handle, handle_again);
        assert!(wrapper.is_added());

        wrapper.set_removed(|h, w| {
            w.rigid_bodies
                .remove(
                    h,
                    &mut w.island_manager,
                    &mut w.colliders,
                    &mut impulse_joints,
                    &mut multibody_joints,
                    false,
                )
                .unwrap()
        });
        assert!(wrapper.is_removed());

        // Calling set_removed a second time should remain a no-op.
        wrapper.set_removed(|_, _| panic!("set_removed closure should not run twice"));
        assert!(wrapper.is_removed());
    }

    #[test]
    fn test_wrapper_empty_state_after_panic_is_drop_safe() {
        let world = make_world();
        let mut wrapper = RigidBodyWrapper::Removed(rp::RigidBodyBuilder::dynamic().build());

        let result = panic::catch_unwind(AssertUnwindSafe(|| {
            wrapper.set_added(world.clone(), |_, _| panic!("simulated transition panic"));
        }));
        assert!(result.is_err());

        // During stack unwinding after a panic in f, wrapper stays in Empty.
        // Query helpers and set_removed must stay safe so Drop impls do not double-panic.
        assert!(!wrapper.is_added());
        assert!(wrapper.is_removed());
        assert!(wrapper.removed_as_ref().is_none());
        assert!(wrapper.added_as_ref().is_none());
        wrapper.set_removed(|_, _| panic!("set_removed closure should not run when Empty"));
    }

    #[test]
    fn bench_add_remove_rigid_body_with_child_and_trigger() {
        const CYCLES: usize = 10_000;

        let mut physics = Physics::new();
        let mut parent = RigidBody::new(
            1.0,
            CollisionShapeType::Sphere { radius: 1.0 },
            rp::SharedShape::ball(1.0),
        );
        let mut child = RigidBody::new(
            1.0,
            CollisionShapeType::Sphere { radius: 0.5 },
            rp::SharedShape::ball(0.5),
        );
        let mut trigger = Box::new(Trigger::create_box(&Vec3::ONE));

        parent.attach(
            &mut child,
            &Vec3::new(1.0, 0.0, 0.0),
            &Quat::new(0.0, 0.0, 0.0, 1.0),
        );
        trigger.attach(&mut parent, &Vec3::ZERO);

        let start = Instant::now();
        for _ in 0..CYCLES {
            physics.add_rigid_body(&mut parent);
            physics.remove_rigid_body(&mut parent);
        }
        let elapsed = start.elapsed();

        eprintln!(
            "{CYCLES} add_to_world/remove_from_world cycles (parent + child + trigger): {:?}",
            elapsed
        );
    }
}
