//! Where many bodies are, read in one call.
//!
//! A system that asks the same of every body it knows (which contacts are near, which ships are in
//! which zone) lists the bodies in an array and gets the answers in another, in the same order.

use crate::physics::RigidBody;

/// How a body moves, and its size. `repr(C)`: the script declares the same struct
/// (ffi_ext/RigidBody.lua).
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct BodyMotion {
    /// As `RigidBody::get_position` tells it.
    pub position: [f64; 3],
    /// As `RigidBody::get_velocity` tells it.
    pub velocity: [f32; 3],
    /// As `RigidBody::get_bounding_radius` tells it.
    pub radius: f32,
}

// The script declares the same struct.
const _: () = assert!(size_of::<BodyMotion>() == 40);

/// Calls `write` for each body listed, in order, with its entry. An entry whose body is null is left
/// as it was.
///
/// # Safety
/// `bodies` and `out` hold `count` entries each (or are null, and nothing is read), and every body
/// listed is null or alive.
#[allow(unsafe_code)]
unsafe fn each<T>(
    bodies: *const *const RigidBody,
    count: u32,
    out: *mut T,
    write: impl Fn(&RigidBody, &mut T),
) {
    if bodies.is_null() || out.is_null() || count == 0 {
        return;
    }
    // SAFETY: as the caller promises.
    let (bodies, out) = unsafe {
        (
            std::slice::from_raw_parts(bodies, count as usize),
            std::slice::from_raw_parts_mut(out, count as usize),
        )
    };
    for (body, entry) in bodies.iter().zip(out) {
        // SAFETY: as the caller promises.
        if let Some(body) = unsafe { body.as_ref() } {
            write(body, entry);
        }
    }
}

/// The positions of `count` bodies, three numbers each.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn Bodies_ReadPositions(
    bodies: *const *const RigidBody,
    count: u32,
    out: *mut [f64; 3],
) {
    // SAFETY: the script passes arrays of `count` entries and holds the bodies until this returns.
    unsafe {
        each(bodies, count, out, |body, entry| {
            let p = body.get_position();
            *entry = [p.v.x, p.v.y, p.v.z];
        })
    }
}

/// Position, velocity and radius of `count` bodies.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn Bodies_ReadMotions(
    bodies: *const *const RigidBody,
    count: u32,
    out: *mut BodyMotion,
) {
    // SAFETY: the script passes arrays of `count` entries and holds the bodies until this returns.
    unsafe {
        each(bodies, count, out, |body, entry| {
            let (p, v) = (body.get_position(), body.get_velocity());
            *entry = BodyMotion {
                position: [p.v.x, p.v.y, p.v.z],
                velocity: [v.x, v.y, v.z],
                radius: body.get_bounding_radius(),
            };
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::{Position, Vec3};

    #[allow(unsafe_code)]
    #[test]
    fn many_bodies_read_as_one_by_one() {
        let mut bodies: Vec<_> = (0..9)
            .map(|i| {
                let mut body = if i % 2 == 0 {
                    RigidBody::new_sphere()
                } else {
                    RigidBody::new_box()
                };
                let at = i as f64;
                body.set_position(&Position::new(1.0e7 + at, -at * 0.3, at * at));
                body.set_velocity(&Vec3::new(i as f32, 0.5, -2.0), &Vec3::ZERO);
                body.set_scale(1.0 + i as f32);
                body
            })
            .collect();
        // A size asked before and after it changed: the kept one must go.
        assert!((bodies[2].get_bounding_radius() - 3.0).abs() < 1e-5);
        bodies[2].set_scale(5.0);
        assert!((bodies[2].get_bounding_radius() - 5.0).abs() < 1e-5);

        let mut listed: Vec<*const RigidBody> = bodies.iter().map(|b| &**b as *const _).collect();
        listed[4] = std::ptr::null();
        let count = listed.len();
        let (mut at, mut motions) = (vec![[7.0; 3]; count], vec![BodyMotion::default(); count]);
        // SAFETY: the arrays hold `count` entries each, and the bodies outlive the calls.
        unsafe {
            Bodies_ReadPositions(listed.as_ptr(), count as u32, at.as_mut_ptr());
            Bodies_ReadMotions(listed.as_ptr(), count as u32, motions.as_mut_ptr());
        }
        for (i, body) in bodies.iter().enumerate() {
            if i == 4 {
                assert_eq!((at[i], motions[i]), ([7.0; 3], BodyMotion::default()));
                continue;
            }
            let (p, v) = (body.get_position(), body.get_velocity());
            assert_eq!(at[i], [p.v.x, p.v.y, p.v.z]);
            assert_eq!(motions[i].position, at[i]);
            assert_eq!(motions[i].velocity, [v.x, v.y, v.z]);
            assert_eq!(motions[i].radius, body.get_bounding_radius());
        }
        // SAFETY: nothing is read of an empty list.
        unsafe { Bodies_ReadPositions(std::ptr::null(), 0, std::ptr::null_mut()) };
    }
}
