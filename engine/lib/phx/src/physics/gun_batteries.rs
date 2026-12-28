//! The guns of many batteries, each step in one call.
//!
//! The script keeps a `GunRow` for each gun of a battery, in the battery's order, and lists the
//! batteries of a frame as `GunBattery`:
//!
//! - `Guns_Place` moves the guns' bodies with their ships (they are out of the physics world),
//!   each turned as its row's yaw and pitch say.
//! - `Guns_Aim` aims every gun that has a target, as `AimField::aim` (or `AimField::point`, for a
//!   gun the script aims itself) does for one, and turns its body.
//!
//! Bodies are read and written on the calling thread, in the order of the list. Between the two only
//! the batteries' own numbers are worked on, a battery at a time, so many guns are spread over a few
//! threads and the result is the same however many there are.

use std::sync::OnceLock;

use glam::Vec3;
use rayon::prelude::*;

use super::aim_field::{MountState, TargetState};
use crate::math::{INTERCEPT_NONE, Position, Quat};
use crate::physics::{
    AIM_AMPLITUDE, AIM_DT, AIM_FREQUENCY, AIM_INPUTS, AIM_LOCAL_ROT, AIM_MIN_FACING, AIM_PITCH,
    AIM_TIME, AIM_YAW, AimField, OUT_PITCH, OUT_POINT, OUT_SIZE, OUT_YAW, RigidBody, TargetSurface,
};

/// Fewer guns than this are aimed on the calling thread: waking the others takes longer.
const PARALLEL_MIN: usize = 192;

/// The accuracy's seed of a battery's gun: its step times this, and the gun's number from 1.
const ACCURACY_STEP: u64 = 17;

/// One gun. `repr(C)`: the script declares and fills the same struct (ffi_ext/AimField.lua). The
/// pointers are read during a call only.
#[repr(C)]
pub struct GunRow {
    pub body: *mut RigidBody,
    /// The body its rotation on the ship starts from.
    pub parent: *const RigidBody,
    /// What it aims at; null: nothing, and it takes no seed of its battery's stream.
    pub target: *const RigidBody,
    pub surface: *const TargetSurface,
    pub point_seed: u64,
    /// Its place on the ship, in the ship's axes and unscaled.
    pub place: [f64; 3],
    /// `AIM_*`: the script fills all but the battery's (time, drift, facing, step). Yaw and pitch
    /// are its turn now, moved on by `Guns_Aim`.
    pub inp: [f64; AIM_INPUTS],
    /// `OUT_*`, of its last aim.
    pub out: [f64; OUT_SIZE],
    /// From the gun to the point it aims at.
    pub distance: f64,
    /// Whether it only gets the point on its target (the first 11 of `out`).
    pub point_only: u32,
    /// The intercept's kind (`INTERCEPT_*`) of its last aim; none for a point alone.
    pub kind: u32,
}

/// One battery of a call. `repr(C)`: as `GunRow`.
#[repr(C)]
pub struct GunBattery {
    pub ship: *const RigidBody,
    pub guns: *mut GunRow,
    /// Its own: no two batteries of a call share one. Read by `Guns_Aim` only.
    pub field: *mut AimField,
    /// Its target-point stream's seed (`AimField::begin_frame`).
    pub seed: u64,
    /// How many times it has aimed, for the accuracy's draws.
    pub step: u64,
    pub time: f64,
    pub amplitude: f64,
    pub frequency: f64,
    pub min_facing: f64,
    pub dt: f64,
    pub count: u32,
    pub _pad: u32,
}

// The script declares the same structs.
const _: () = {
    assert!(size_of::<GunRow>() == 8 * (5 + 3 + AIM_INPUTS + OUT_SIZE + 2));
    assert!(size_of::<GunBattery>() == 88);
};

/// What a gun's aim starts from, and the rotation it ends with.
struct Aim {
    from: MountState,
    /// None: it aims at nothing.
    target: Option<TargetState>,
    rotation: Option<Quat>,
}

/// One battery's part of the maths: nothing of it is another's.
struct Task<'a> {
    battery: &'a GunBattery,
    field: &'a mut AimField,
    guns: &'a mut [GunRow],
    aims: Vec<Aim>,
}

// SAFETY: a task reads and writes its own guns' numbers and its own field, and reads the target
// surfaces, which nothing writes. It follows none of the pointers to bodies.
#[allow(unsafe_code)]
unsafe impl Send for Task<'_> {}

impl Task<'_> {
    #[allow(unsafe_code)]
    fn run(&mut self) {
        let b = self.battery;
        self.field.begin_frame(b.seed);
        for (i, (gun, aim)) in self.guns.iter_mut().zip(&mut self.aims).enumerate() {
            gun.kind = INTERCEPT_NONE;
            let Some(target) = &aim.target else { continue };
            // SAFETY: the script holds the surface until the call returns.
            let surface = unsafe { gun.surface.as_ref() };
            let slot = i as u32;
            if gun.point_only != 0 {
                self.field.place(
                    slot,
                    aim.from.source,
                    target,
                    surface,
                    gun.point_seed,
                    b.time,
                    b.amplitude,
                    b.frequency,
                    b.min_facing,
                    &mut gun.out,
                );
            } else {
                gun.inp[AIM_TIME] = b.time;
                gun.inp[AIM_AMPLITUDE] = b.amplitude;
                gun.inp[AIM_FREQUENCY] = b.frequency;
                gun.inp[AIM_MIN_FACING] = b.min_facing;
                gun.inp[AIM_DT] = b.dt;
                let accuracy_seed = b
                    .step
                    .wrapping_mul(ACCURACY_STEP)
                    .wrapping_add(i as u64 + 1);
                (gun.kind, aim.rotation) = self.field.aim_from(
                    slot,
                    &aim.from,
                    target,
                    surface,
                    gun.point_seed,
                    accuracy_seed,
                    &gun.inp,
                    &mut gun.out,
                );
                if gun.kind != INTERCEPT_NONE {
                    gun.inp[AIM_YAW] = gun.out[OUT_YAW];
                    gun.inp[AIM_PITCH] = gun.out[OUT_PITCH];
                }
            }
            let p = &gun.out[OUT_POINT..OUT_POINT + 3];
            let s = aim.from.source;
            let (dx, dy, dz) = (s.x - p[0], s.y - p[1], s.z - p[2]);
            gun.distance = (dx * dx + dy * dy + dz * dz).sqrt();
        }
    }
}

/// The threads that help with many guns; none when they can't be made.
fn pool() -> Option<&'static rayon::ThreadPool> {
    static POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();
    POOL.get_or_init(|| {
        let cores = std::thread::available_parallelism().map_or(1, usize::from);
        rayon::ThreadPoolBuilder::new()
            .num_threads((cores / 2).clamp(1, 4))
            .thread_name(|i| format!("phx-guns-{i}"))
            .build()
            .inspect_err(|e| tracing::warn!("no threads for aiming guns: {e}"))
            .ok()
    })
    .as_ref()
}

/// `count` items at `at`; none when it is null.
///
/// # Safety
/// `at` is null or points to `count` items nothing else uses for `'a`.
#[allow(unsafe_code)]
unsafe fn items<'a, T>(at: *mut T, count: u32) -> &'a mut [T] {
    if at.is_null() {
        return &mut [];
    }
    // SAFETY: the caller's.
    unsafe { std::slice::from_raw_parts_mut(at, count as usize) }
}

/// Moves the guns of `batteries` with their ships.
///
/// # Safety
/// The pointers of the batteries and their guns are null or valid.
#[allow(unsafe_code)]
unsafe fn place(batteries: &[GunBattery]) {
    for b in batteries {
        // SAFETY: the caller's.
        let (Some(ship), guns) = (unsafe { b.ship.as_ref() }, unsafe {
            items(b.guns, b.count)
        }) else {
            continue;
        };
        let at = ship.get_position().v;
        let turned = ship.get_rotation();
        let scale = ship.get_scale() as f64;
        for gun in guns {
            // SAFETY: the caller's.
            let Some(body) = (unsafe { gun.body.as_mut() }) else {
                continue;
            };
            let [x, y, z] = gun.place;
            let out = turned.mul_v(&Vec3::new(
                (scale * x) as f32,
                (scale * y) as f32,
                (scale * z) as f32,
            ));
            body.set_position(&Position::new(
                at.x + out.x as f64,
                at.y + out.y as f64,
                at.z + out.z as f64,
            ));
            let own = &gun.inp[AIM_LOCAL_ROT..AIM_LOCAL_ROT + 4];
            let own = Quat::new(own[0] as f32, own[1] as f32, own[2] as f32, own[3] as f32);
            let mut rotation = turned.mul(&own);
            let (yaw, pitch) = (gun.inp[AIM_YAW], gun.inp[AIM_PITCH]);
            if yaw != 0.0 || pitch != 0.0 {
                rotation = rotation.mul(&Quat::from_euler(yaw as f32, pitch as f32, 0.0));
            }
            body.set_rotation(&mut rotation);
        }
    }
}

/// Aims the guns of `batteries`, on several threads from `parallel_min` guns on.
///
/// # Safety
/// As `place`; the batteries' fields and guns are their own.
#[allow(unsafe_code)]
unsafe fn aim(batteries: &[GunBattery], parallel_min: usize) {
    let mut busy = 0;
    let mut tasks: Vec<Task> = Vec::with_capacity(batteries.len());
    for battery in batteries {
        // SAFETY: the caller's.
        let (Some(field), guns) = (unsafe { battery.field.as_mut() }, unsafe {
            items(battery.guns, battery.count)
        }) else {
            continue;
        };
        let aims = guns
            .iter()
            .filter_map(|gun| {
                // SAFETY: the caller's.
                let (body, parent, target) =
                    unsafe { (gun.body.as_ref()?, gun.parent.as_ref(), gun.target.as_ref()) };
                busy += target.is_some() as usize;
                Some(Aim {
                    from: MountState::of(body, parent),
                    target: target.map(TargetState::of),
                    rotation: None,
                })
            })
            .collect::<Vec<_>>();
        assert!(aims.len() == guns.len(), "Guns_Aim: a gun without a body");
        tasks.push(Task {
            battery,
            field,
            guns,
            aims,
        });
    }

    match pool().filter(|_| busy >= parallel_min) {
        Some(pool) => pool.install(|| tasks.par_iter_mut().for_each(Task::run)),
        None => tasks.iter_mut().for_each(Task::run),
    }

    for task in tasks {
        for (gun, aim) in task.guns.iter().zip(task.aims) {
            // SAFETY: the caller's.
            if let (Some(mut rotation), Some(body)) = (aim.rotation, unsafe { gun.body.as_mut() }) {
                body.set_rotation(&mut rotation);
            }
        }
    }
}

/// `AimField.PlaceGuns(batteries, count)`: moves the guns of `count` batteries with their ships.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn Guns_Place(batteries: *mut GunBattery, count: u32) {
    // SAFETY: the script fills the array for this call and holds what it points to.
    unsafe { place(items(batteries, count)) }
}

/// `AimField.AimGuns(batteries, count)`: aims the guns of `count` batteries.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn Guns_Aim(batteries: *mut GunBattery, count: u32) {
    // SAFETY: the script fills the array for this call, holds what it points to, and gives each
    // battery its own field and guns.
    unsafe { aim(items(batteries, count), PARALLEL_MIN) }
}

#[cfg(test)]
mod tests {
    use super::super::aim_field::tests::cube;
    use super::*;
    use crate::math::Rng;
    use crate::physics::*;

    fn within(rng: &mut Rng, reach: f64) -> f64 {
        (rng.get_uniform() * 2.0 - 1.0) * reach
    }

    fn turn(rng: &mut Rng) -> Quat {
        let axis = Vec3::new(within(rng, 1.0) as f32, 1.0, within(rng, 1.0) as f32).normalize();
        Quat::from_axis_angle(&axis, within(rng, 3.0) as f32)
    }

    /// Ships with guns and the targets they aim at: the same for the same seed. The bodies are boxed, as the
    /// engine makes them: the rows point to them.
    #[allow(clippy::vec_box)]
    struct Fleet {
        ships: Vec<Box<RigidBody>>,
        bodies: Vec<Vec<Box<RigidBody>>>,
        targets: Vec<Box<RigidBody>>,
        fields: Vec<AimField>,
        rows: Vec<Vec<GunRow>>,
        surface: TargetSurface,
    }

    const PER_SHIP: usize = 7;

    impl Fleet {
        fn new(count: usize) -> Self {
            let mut rng = Rng::new(11);
            let mut fleet = Self {
                ships: (0..count).map(|_| RigidBody::new_sphere()).collect(),
                bodies: Vec::new(),
                targets: (0..5).map(|_| RigidBody::new_sphere()).collect(),
                fields: (0..count).map(|_| AimField::new()).collect(),
                rows: Vec::new(),
                surface: cube(),
            };
            for body in fleet.ships.iter_mut().chain(&mut fleet.targets) {
                body.set_scale((0.5 + rng.get_uniform() * 4.0) as f32);
            }
            for ship in &fleet.ships {
                let mut bodies: Vec<Box<RigidBody>> =
                    (0..PER_SHIP).map(|_| RigidBody::new_sphere()).collect();
                let rows = bodies.iter_mut().map(|body| {
                    let mut inp = [0.0; AIM_INPUTS];
                    let own = turn(&mut rng).0;
                    for (at, v) in [
                        (AIM_SHOT_SPEED, 200.0 + rng.get_uniform() * 900.0),
                        (AIM_HORIZON, 8.0),
                        (AIM_RANGE, 900.0),
                        (AIM_TURN_FLOOR, 0.0005),
                        (AIM_TURN_LIMIT, 8.0),
                        (AIM_DAMPING, 0.35),
                        (AIM_SPREAD, rng.get_uniform() * 0.02),
                        (AIM_JITTER, rng.get_uniform() * 0.01),
                        (AIM_LOCAL_ROT, own.x as f64),
                        (AIM_LOCAL_ROT + 1, own.y as f64),
                        (AIM_LOCAL_ROT + 2, own.z as f64),
                        (AIM_LOCAL_ROT + 3, own.w as f64),
                        (AIM_YAW_MIN, -2.5),
                        (AIM_YAW_MAX, 2.5),
                        (AIM_PITCH_MIN, -0.8),
                        (AIM_PITCH_MAX, 1.48),
                        (AIM_TRAVERSE, 0.5 + rng.get_uniform() * 4.0),
                        (AIM_TOLERANCE, 0.05),
                    ] {
                        inp[at] = v;
                    }
                    GunRow {
                        body: &mut **body,
                        parent: &**ship,
                        target: std::ptr::null(),
                        surface: std::ptr::null(),
                        point_seed: 0,
                        place: std::array::from_fn(|_| within(&mut rng, 1.0)),
                        inp,
                        out: [0.0; OUT_SIZE],
                        distance: 0.0,
                        point_only: (rng.get_uniform() < 0.2) as u32,
                        kind: INTERCEPT_NONE,
                    }
                });
                fleet.rows.push(rows.collect());
                fleet.bodies.push(bodies);
            }
            fleet
        }

        /// Places everything and picks targets, the same for the same `scene`, for step `step`.
        fn stir(&mut self, step: u64, scene: u64) -> Vec<GunBattery> {
            let mut rng = Rng::new(1000 + scene);
            for body in self.ships.iter_mut().chain(&mut self.targets) {
                body.set_position(&Position::new(
                    3e6 + within(&mut rng, 400.0),
                    within(&mut rng, 400.0),
                    within(&mut rng, 400.0),
                ));
                body.set_rotation(&mut turn(&mut rng));
            }
            for row in self.rows.iter_mut().flatten() {
                let k = (rng.get_uniform() * self.targets.len() as f64) as usize;
                let aims = rng.get_uniform() < 0.8;
                row.target = if aims {
                    &*self.targets[k]
                } else {
                    std::ptr::null()
                };
                row.surface = if rng.get_uniform() < 0.7 {
                    &self.surface
                } else {
                    std::ptr::null()
                };
                row.point_seed = k as u64 * 31;
                let p = self.targets[k].get_position().v;
                row.inp[AIM_TRACK..AIM_TRACK + 3].copy_from_slice(&p.to_array());
                for v in &mut row.inp[AIM_TRACK + 3..AIM_TRACK + 6] {
                    *v = within(&mut rng, 60.0);
                }
            }
            self.batteries(step)
        }

        /// What a call for step `step` gets: the ships there are now.
        fn batteries(&mut self, step: u64) -> Vec<GunBattery> {
            let fields = self.fields.as_mut_ptr();
            (0..self.ships.len())
                .map(|i| GunBattery {
                    ship: &*self.ships[i],
                    guns: self.rows[i].as_mut_ptr(),
                    field: fields.wrapping_add(i),
                    seed: i as u64 * 7,
                    step,
                    time: step as f64 * 0.033,
                    amplitude: 0.08,
                    frequency: 0.6,
                    min_facing: 0.15,
                    dt: 0.033,
                    count: PER_SHIP as u32,
                    _pad: 0,
                })
                .collect()
        }

        /// A target and a ship with its guns are gone, and nothing points to them any more.
        fn lose(&mut self) {
            let lost: *const RigidBody = &*self.targets[2];
            for row in self.rows.iter_mut().flatten() {
                if std::ptr::eq(row.target, lost) {
                    row.target = std::ptr::null();
                }
            }
            drop(self.targets.remove(2));
            self.rows.remove(3);
            self.fields.remove(3);
            self.bodies.remove(3);
            self.ships.remove(3);
        }

        /// A gun at a time, as the script did it.
        fn one_by_one(&mut self, batteries: &[GunBattery]) {
            for (i, b) in batteries.iter().enumerate() {
                let ship = &self.ships[i];
                for (row, body) in self.rows[i].iter().zip(&mut self.bodies[i]) {
                    let [x, y, z] = row.place;
                    let scale = ship.get_scale() as f64;
                    let base =
                        Vec3::new((scale * x) as f32, (scale * y) as f32, (scale * z) as f32);
                    let out = ship.get_rotation().mul_v(&base);
                    let at = ship.get_position().v;
                    body.set_position(&Position::new(
                        at.x + out.x as f64,
                        at.y + out.y as f64,
                        at.z + out.z as f64,
                    ));
                    let own = &row.inp[AIM_LOCAL_ROT..];
                    let own = Quat::new(own[0] as f32, own[1] as f32, own[2] as f32, own[3] as f32);
                    let aim =
                        Quat::from_euler(row.inp[AIM_YAW] as f32, row.inp[AIM_PITCH] as f32, 0.0);
                    let mut rotation = ship.get_rotation().mul(&own);
                    if row.inp[AIM_YAW] != 0.0 || row.inp[AIM_PITCH] != 0.0 {
                        rotation = rotation.mul(&aim);
                    }
                    body.set_rotation(&mut rotation);
                }
                let field = &mut self.fields[i];
                field.begin_frame(b.seed);
                for (g, row) in self.rows[i].iter_mut().enumerate() {
                    row.kind = INTERCEPT_NONE;
                    let Some(target) = self
                        .targets
                        .iter()
                        .find(|t| std::ptr::eq(&***t as *const RigidBody, row.target))
                    else {
                        continue;
                    };
                    let surface = (!row.surface.is_null()).then_some(&self.surface);
                    let body = &mut self.bodies[i][g];
                    let source = body.get_position();
                    if row.point_only != 0 {
                        field.point(
                            g as u32,
                            &source,
                            target,
                            surface,
                            row.point_seed,
                            b.time,
                            b.amplitude,
                            b.frequency,
                            b.min_facing,
                            &mut row.out,
                        );
                        continue;
                    }
                    row.inp[AIM_TIME] = b.time;
                    row.inp[AIM_AMPLITUDE] = b.amplitude;
                    row.inp[AIM_FREQUENCY] = b.frequency;
                    row.inp[AIM_MIN_FACING] = b.min_facing;
                    row.inp[AIM_DT] = b.dt;
                    row.kind = field.aim(
                        g as u32,
                        body,
                        Some(ship),
                        target,
                        surface,
                        row.point_seed,
                        b.step * 17 + g as u64 + 1,
                        &row.inp,
                        &mut row.out,
                    );
                    if row.kind != INTERCEPT_NONE {
                        row.inp[AIM_YAW] = row.out[OUT_YAW];
                        row.inp[AIM_PITCH] = row.out[OUT_PITCH];
                    }
                }
            }
        }
    }

    #[test]
    #[allow(unsafe_code)]
    fn many_guns_aim_as_one_by_one_on_any_number_of_threads() {
        let (mut old, mut alone, mut spread) = (Fleet::new(40), Fleet::new(40), Fleet::new(40));
        let (mut ready, mut turned) = (0, 0);
        for step in 1..=80 {
            // A scene stays for a while, for guns to turn onto their targets.
            let scene = step / 20;
            let batteries = old.stir(step, scene);
            old.one_by_one(&batteries);
            for (fleet, parallel_min) in [(&mut alone, usize::MAX), (&mut spread, 0)] {
                let batteries = fleet.stir(step, scene);
                // SAFETY: the fleet holds what the batteries point to, each its own.
                unsafe {
                    place(&batteries);
                    aim(&batteries, parallel_min);
                }
            }
            for new in [&alone, &spread] {
                for (i, rows) in old.rows.iter().enumerate() {
                    for (g, a) in rows.iter().enumerate() {
                        let b = &new.rows[i][g];
                        assert_eq!((a.kind, a.inp, a.out), (b.kind, b.inp, b.out));
                        let (p, q) = (&old.bodies[i][g], &new.bodies[i][g]);
                        assert_eq!(p.get_position().v, q.get_position().v);
                        assert_eq!(p.get_rotation().0, q.get_rotation().0);
                        let to = &b.out[OUT_POINT..];
                        let d = q.get_position().v - glam::DVec3::new(to[0], to[1], to[2]);
                        if !b.target.is_null() {
                            assert_eq!(b.distance, d.length());
                        }
                        ready += (b.kind != INTERCEPT_NONE && b.out[OUT_READY] != 0.0) as u32;
                        turned += (b.inp[AIM_YAW] != 0.0) as u32;
                    }
                }
            }
        }
        // The rolls reached what they are there for.
        assert!(ready > 100 && turned > 1000, "{ready} {turned}");
    }

    /// Between the two calls of a step a target and a ship go: the guns left aim as if neither had
    /// been listed, in that step and the ones after it.
    #[test]
    #[allow(unsafe_code)]
    fn what_is_gone_between_the_calls_is_not_aimed_at() {
        let (mut old, mut alone, mut spread) = (Fleet::new(12), Fleet::new(12), Fleet::new(12));
        for step in 1..=6 {
            old.stir(step, step);
            if step == 3 {
                assert!(
                    old.rows
                        .iter()
                        .flatten()
                        .any(|r| std::ptr::eq(r.target, &*old.targets[2]))
                );
                old.lose();
            }
            let batteries = old.batteries(step);
            old.one_by_one(&batteries);
            for (fleet, parallel_min) in [(&mut alone, usize::MAX), (&mut spread, 0)] {
                let batteries = fleet.stir(step, step);
                // SAFETY: the fleet holds what the batteries point to, each its own.
                unsafe { place(&batteries) };
                if step == 3 {
                    fleet.lose();
                }
                // SAFETY: as above, listed again without what is gone.
                unsafe { aim(&fleet.batteries(step), parallel_min) };
                assert_eq!(fleet.rows.len(), old.rows.len());
                for (i, (a, b)) in old
                    .rows
                    .iter()
                    .flatten()
                    .zip(fleet.rows.iter().flatten())
                    .enumerate()
                {
                    assert_eq!((a.kind, a.inp, a.out), (b.kind, b.inp, b.out));
                    let (p, q) = (
                        &old.bodies[i / PER_SHIP][i % PER_SHIP],
                        &fleet.bodies[i / PER_SHIP][i % PER_SHIP],
                    );
                    assert_eq!(p.get_rotation().0, q.get_rotation().0);
                }
            }
        }
    }

    #[test]
    #[allow(unsafe_code)]
    fn nothing_to_aim_is_no_work() {
        // SAFETY: no batteries, and one with nothing.
        unsafe {
            place(&[]);
            aim(&[], 0);
        }
        let mut fleet = Fleet::new(1);
        let mut batteries = fleet.stir(1, 1);
        batteries[0].count = 0;
        batteries[0].ship = std::ptr::null();
        // SAFETY: as above.
        unsafe {
            place(&batteries);
            aim(&batteries, 0);
        }
        assert_eq!(fleet.rows[0][0].out, [0.0; OUT_SIZE]);
    }
}
