//! Turret aiming, one call per mount.
//!
//! A `TargetSurface` is a hull's triangles by area, read from its mesh: weapons aim at points on a
//! ship's hull rather than at its centre. An `AimField` (one per battery) keeps, for each of its
//! mounts (a slot), the triangle it picked on its target's surface and its last intercept time. Each
//! frame the caller starts the battery's target-point stream (`beginFrame`), then calls, for every
//! mount in order, `aim` (a shot weapon: the point on the target, the intercept of the target's
//! track, the weapon's accuracy and the turret's turn, which sets the mount body's rotation) or
//! `point` (the point alone, for a weapon the caller aims itself). Every mount takes the stream's
//! next seed, in that order, whichever it calls.
//!
//! `gun_batteries.rs` aims the guns of many batteries in one call, by the same steps.
//!
//! The arithmetic follows the script code it replaces step by step, in the same precision (vertex,
//! normal and quaternion components are `f32`, sums in `f64`), so a seed picks the same triangle
//! and the same point.

use std::sync::atomic::{AtomicU64, Ordering};

use glam::{DVec3, Vec3};

use crate::math::{INTERCEPT_NONE, Intercept, Position, Quat, Rng};
use crate::physics::RigidBody;
use crate::render::Mesh;

const ROOT_EPSILON: f64 = 0.000001;

/// A kept pick is used again while the shooter's view of the target turns by less than this (the
/// cosine, about 25 degrees).
const PICK_VIEW_COS: f64 = 0.9;

/// Draws of a triangle by area before a pick walks the surface for the triangles facing the view.
const PICK_DRAWS: u32 = 16;

/// `aim`'s input layout (`inp`).
pub const AIM_TIME: usize = 0;
pub const AIM_AMPLITUDE: usize = 1;
pub const AIM_FREQUENCY: usize = 2;
pub const AIM_MIN_FACING: usize = 3;
/// The target's track: position, velocity, acceleration (x, y, z each).
pub const AIM_TRACK: usize = 4;
pub const AIM_SHOT_SPEED: usize = 13;
pub const AIM_HORIZON: usize = 14;
pub const AIM_RANGE: usize = 15;
pub const AIM_TURN_FLOOR: usize = 16;
pub const AIM_TURN_LIMIT: usize = 17;
pub const AIM_DAMPING: usize = 18;
pub const AIM_SPREAD: usize = 19;
pub const AIM_JITTER: usize = 20;
/// The turret's rotation on its parent (x, y, z, w).
pub const AIM_LOCAL_ROT: usize = 21;
pub const AIM_YAW_MIN: usize = 25;
pub const AIM_YAW_MAX: usize = 26;
pub const AIM_PITCH_MIN: usize = 27;
pub const AIM_PITCH_MAX: usize = 28;
pub const AIM_YAW: usize = 29;
pub const AIM_PITCH: usize = 30;
pub const AIM_TRAVERSE: usize = 31;
pub const AIM_TOLERANCE: usize = 32;
pub const AIM_DT: usize = 33;
pub const AIM_INPUTS: usize = 34;

/// The output layout (`out`) of `point` (its first 11) and `aim`.
/// The point in the world (x, y, z).
pub const OUT_POINT: usize = 0;
/// The point on the target's surface, in its own axes and unscaled (x, y, z).
pub const OUT_LOCAL: usize = 3;
/// Its triangle's normal (x, y, z), in the target's axes.
pub const OUT_NORMAL: usize = 6;
/// Its triangle's index on the surface (from 1); 0 when the target has no surface.
pub const OUT_TRIANGLE: usize = 9;
/// Whether the point is on a surface (1) or the target's centre (0).
pub const OUT_ON_SURFACE: usize = 10;
pub const OUT_TIME: usize = 11;
/// Where the shot is aimed: the intercept, moved by the weapon's accuracy (x, y, z).
pub const OUT_AIM: usize = 12;
/// The accuracy's offset (x, y, z) and its angles (right, up).
pub const OUT_OFFSET: usize = 15;
pub const OUT_ANGLES: usize = 18;
pub const OUT_YAW: usize = 20;
pub const OUT_PITCH: usize = 21;
pub const OUT_DESIRED_YAW: usize = 22;
pub const OUT_DESIRED_PITCH: usize = 23;
pub const OUT_RAW_YAW: usize = 24;
pub const OUT_RAW_PITCH: usize = 25;
pub const OUT_AIM_ERROR: usize = 26;
pub const OUT_WITHIN_LIMITS: usize = 27;
pub const OUT_READY: usize = 28;
pub const OUT_SIZE: usize = 29;

static NEXT_SURFACE_ID: AtomicU64 = AtomicU64::new(1);

struct Triangle {
    p: [Vec3; 3],
    normal: Vec3,
    area: f64,
    /// Its index among the surface's triangles, from 1.
    index: u32,
}

/// A hull's triangles by area. Degenerate triangles are left out.
pub struct TargetSurface {
    id: u64,
    triangles: Vec<Triangle>,
    /// The running sum of the triangles' areas.
    cumulative: Vec<f64>,
}

#[derive(Clone, Copy)]
struct Pick {
    triangle: usize,
    first: f64,
    second: f64,
    phase: f64,
}

#[derive(Clone, Copy, Default)]
struct Slot {
    pick: Option<Pick>,
    surface: u64,
    seed: u64,
    view: Option<Vec3>,
    warm: f64,
}

/// What aiming reads of a target's body.
#[derive(Clone, Copy)]
pub(super) struct TargetState {
    position: DVec3,
    rotation: Quat,
    scale: f32,
    spin: Vec3,
}

impl TargetState {
    pub(super) fn of(body: &RigidBody) -> Self {
        Self {
            position: body.get_position().v,
            rotation: body.get_rotation(),
            scale: body.get_scale(),
            spin: body.get_angular_velocity(),
        }
    }
}

/// What aiming reads of a mount: where it is, how fast it goes, and its parent's rotation.
#[derive(Clone, Copy)]
pub(super) struct MountState {
    pub(super) source: DVec3,
    velocity: Vec3,
    parent: Option<Quat>,
}

impl MountState {
    pub(super) fn of(mount: &RigidBody, parent: Option<&RigidBody>) -> Self {
        Self {
            source: mount.get_position().v,
            velocity: mount.get_velocity(),
            parent: parent.map(RigidBody::get_rotation),
        }
    }
}

/// One battery's mounts: their picks and intercept times, and the target-point stream.
pub struct AimField {
    slots: Vec<Slot>,
    stream: Rng,
}

/// `v` turned by the unit quaternion (`x`, `y`, `z`, `w`), in `f64`.
fn rotate(q: [f64; 4], v: DVec3) -> DVec3 {
    let [qx, qy, qz, qw] = q;
    let tx = 2.0 * (qy * v.z - qz * v.y);
    let ty = 2.0 * (qz * v.x - qx * v.z);
    let tz = 2.0 * (qx * v.y - qy * v.x);
    DVec3::new(
        v.x + qw * tx + (qy * tz - qz * ty),
        v.y + qw * ty + (qz * tx - qx * tz),
        v.z + qw * tz + (qx * ty - qy * tx),
    )
}

fn components(q: &Quat) -> [f64; 4] {
    [q.0.x as f64, q.0.y as f64, q.0.z as f64, q.0.w as f64]
}

fn conjugate(q: [f64; 4]) -> [f64; 4] {
    [-q[0], -q[1], -q[2], q[3]]
}

fn as_f32(v: DVec3) -> Vec3 {
    Vec3::new(v.x as f32, v.y as f32, v.z as f32)
}

fn as_f64(v: Vec3) -> DVec3 {
    DVec3::new(v.x as f64, v.y as f64, v.z as f64)
}

/// The angle in [-pi, pi]; a non-finite angle is 0.
fn wrap_angle(angle: f64) -> f64 {
    use std::f64::consts::{PI, TAU};
    if !angle.is_finite() {
        return 0.0;
    }
    if !(-PI..=PI).contains(&angle) {
        let mut a = (angle + PI) % TAU;
        if a < 0.0 {
            a += TAU;
        }
        return a - PI;
    }
    angle
}

fn step_angle(current: f64, target: f64, maximum_delta: f64) -> f64 {
    let delta = wrap_angle(target - current);
    if delta.abs() <= maximum_delta {
        return target;
    }
    current
        + if delta > 0.0 {
            maximum_delta
        } else {
            -maximum_delta
        }
}

impl TargetSurface {
    fn from_data(vertices: &[Vec3], indices: &[i32]) -> Self {
        let mut triangles = Vec::with_capacity(indices.len() / 3);
        let mut cumulative = Vec::with_capacity(indices.len() / 3);
        let mut sum = 0.0;
        let vertex = |i: i32| {
            usize::try_from(i)
                .ok()
                .and_then(|i| vertices.get(i))
                .copied()
        };
        for corners in indices.chunks_exact(3) {
            let (Some(p0), Some(p1), Some(p2)) =
                (vertex(corners[0]), vertex(corners[1]), vertex(corners[2]))
            else {
                continue;
            };
            let e1 = as_f64(p1) - as_f64(p0);
            let e2 = as_f64(p2) - as_f64(p0);
            let n = e1.cross(e2);
            let double_area = n.length();
            if double_area <= ROOT_EPSILON {
                continue;
            }
            let area = double_area * 0.5;
            sum += area;
            triangles.push(Triangle {
                p: [p0, p1, p2],
                normal: as_f32(n / double_area),
                area,
                index: triangles.len() as u32 + 1,
            });
            cumulative.push(sum);
        }
        Self {
            id: NEXT_SURFACE_ID.fetch_add(1, Ordering::Relaxed),
            triangles,
            cumulative,
        }
    }

    /// The first triangle whose running sum is at or above `pick`.
    fn triangle_at(&self, pick: f64) -> usize {
        self.cumulative
            .partition_point(|&sum| sum < pick)
            .min(self.cumulative.len() - 1)
    }

    fn faces(&self, i: usize, view: Vec3, min_facing: f64) -> bool {
        let n = self.triangles[i].normal;
        n.x as f64 * view.x as f64 + n.y as f64 * view.y as f64 + n.z as f64 * view.z as f64
            >= min_facing
    }

    /// A triangle facing `view` (by area) and the numbers that place the point on it. A triangle is
    /// drawn by area and kept if it faces the view, up to `PICK_DRAWS` draws; a view almost no
    /// triangle faces walks the surface for the facing ones (all of them when none does).
    fn pick(&self, seed: u64, view: Option<Vec3>, min_facing: f64) -> Pick {
        let mut rng = Rng::new(seed);
        let total = self.cumulative[self.cumulative.len() - 1];
        let mut chosen = None;
        let draws = if view.is_some() { PICK_DRAWS } else { 1 };
        for _ in 0..draws {
            let i = self.triangle_at(rng.get_uniform() * total);
            if view.is_none_or(|v| self.faces(i, v, min_facing)) {
                chosen = Some(i);
                break;
            }
        }
        let triangle = chosen.unwrap_or_else(|| {
            let view = view.unwrap_or(Vec3::ZERO);
            let facing: Vec<usize> = (0..self.triangles.len())
                .filter(|&i| self.faces(i, view, min_facing))
                .collect();
            let (candidates, facing_area) = if facing.is_empty() {
                ((0..self.triangles.len()).collect(), total)
            } else {
                let area = facing
                    .iter()
                    .fold(0.0, |sum, &i| sum + self.triangles[i].area);
                (facing, area)
            };
            let pick = rng.get_uniform() * facing_area;
            let mut accumulated = 0.0;
            for &i in &candidates {
                accumulated += self.triangles[i].area;
                if pick <= accumulated {
                    return i;
                }
            }
            candidates[candidates.len() - 1]
        });
        Pick {
            triangle,
            first: rng.get_uniform(),
            second: rng.get_uniform(),
            phase: rng.get_uniform() * std::f64::consts::PI * 2.0,
        }
    }

    /// The point of `pick` at `time`: its place on the triangle drifts by `amplitude` (of the
    /// triangle) at `frequency`.
    fn point(&self, pick: &Pick, time: f64, amplitude: f64, frequency: f64) -> Vec3 {
        use std::f64::consts::PI;
        let t = &self.triangles[pick.triangle];
        let root = pick.first.sqrt();
        let mut w1 = root * (1.0 - pick.second);
        let mut w2 = root * pick.second;
        let amplitude = amplitude.clamp(0.0, 0.25);
        w1 = (w1 + amplitude * (time * frequency * PI * 2.0 + pick.phase).sin()).clamp(0.02, 0.94);
        w2 = (w2 + amplitude * (time * frequency * PI * 1.82 + pick.phase * 1.37).cos())
            .clamp(0.02, 0.94);
        if w1 + w2 > 0.96 {
            let scale = 0.96 / (w1 + w2);
            w1 *= scale;
            w2 *= scale;
        }
        let w0 = 1.0 - w1 - w2;
        let [p0, p1, p2] = [as_f64(t.p[0]), as_f64(t.p[1]), as_f64(t.p[2])];
        as_f32(DVec3::new(
            p0.x * w0 + p1.x * w1 + p2.x * w2,
            p0.y * w0 + p1.y * w1 + p2.y * w2,
            p0.z * w0 + p1.z * w1 + p2.z * w2,
        ))
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TargetSurface {
    /// The surface of `mesh`: its triangles (all but the degenerate ones) by area.
    #[bind(name = "Create")]
    pub fn new(mesh: &Mesh) -> Self {
        let vertices: Vec<Vec3> = mesh.get_vertex_data().iter().map(|v| v.p).collect();
        Self::from_data(&vertices, &mesh.get_index_data())
    }

    pub fn get_triangle_count(&self) -> u32 {
        self.triangles.len() as u32
    }
}

impl Default for AimField {
    fn default() -> Self {
        Self {
            slots: Vec::new(),
            stream: Rng::new(0),
        }
    }
}

impl AimField {
    fn slot(&mut self, slot: u32) -> &mut Slot {
        let i = slot as usize;
        if self.slots.len() <= i {
            self.slots.resize(i + 1, Slot::default());
        }
        &mut self.slots[i]
    }

    /// The point on `target` a mount at `source` aims at (see `point`), into `out`. Takes the
    /// stream's next seed.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn place(
        &mut self,
        slot: u32,
        source: DVec3,
        target: &TargetState,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        time: f64,
        amplitude: f64,
        frequency: f64,
        min_facing: f64,
        out: &mut [f64],
    ) {
        let seed = self.stream.get64().wrapping_add(point_seed % 1000);
        let centre = target.position;
        out[OUT_POINT..OUT_POINT + 3].copy_from_slice(&centre.to_array());
        out[OUT_LOCAL..OUT_ON_SURFACE + 1].fill(0.0);
        let Some(surface) = surface.filter(|s| !s.triangles.is_empty()) else {
            return;
        };
        // The view (target to source) in the target's own axes, which its normals are in.
        let q = components(&target.rotation);
        let to_source = source - centre;
        let length = to_source.length();
        let view =
            (length > ROOT_EPSILON).then(|| as_f32(rotate(conjugate(q), to_source / length)));

        let s = self.slot(slot);
        let kept = s.pick.filter(|_| {
            s.surface == surface.id
                && s.seed == seed
                && match (s.view, view) {
                    (None, None) => true,
                    (Some(a), Some(b)) => as_f64(a).dot(as_f64(b)) >= PICK_VIEW_COS,
                    _ => false,
                }
        });
        let pick = kept.unwrap_or_else(|| {
            let pick = surface.pick(seed, view, min_facing);
            *s = Slot {
                pick: Some(pick),
                surface: surface.id,
                seed,
                view,
                warm: s.warm,
            };
            pick
        });

        let local = surface.point(&pick, time, amplitude, frequency);
        let scale = target.scale as f64;
        let world = centre + rotate(q, as_f64(local) * scale);
        let triangle = &surface.triangles[pick.triangle];
        out[OUT_POINT..OUT_POINT + 3].copy_from_slice(&world.to_array());
        out[OUT_LOCAL..OUT_LOCAL + 3].copy_from_slice(&as_f64(local).to_array());
        out[OUT_NORMAL..OUT_NORMAL + 3].copy_from_slice(&as_f64(triangle.normal).to_array());
        out[OUT_TRIANGLE] = triangle.index as f64;
        out[OUT_ON_SURFACE] = 1.0;
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl AimField {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Starts this frame's target-point stream over from `seed`: the mounts then take its seeds in
    /// the order they call `point` or `aim`.
    pub fn begin_frame(&mut self, seed: u64) {
        self.stream.reseed(seed);
    }

    /// Forgets the mount at `slot`'s pick and intercept time.
    pub fn reset(&mut self, slot: u32) {
        if let Some(s) = self.slots.get_mut(slot as usize) {
            *s = Slot::default();
        }
    }

    /// The point a mount at `source` aims at on `target`: on `surface` (in the target's axes,
    /// scaled and turned with it) when it has one, else its centre. The mount at `slot` keeps its
    /// pick of the surface's triangles while the surface and its seed (the stream's next, plus
    /// `point_seed` mod 1000) stay and its view of the target turns little; the point drifts on the
    /// triangle over `time` by `amplitude` at `frequency`. A triangle faces the mount if its normal's
    /// dot with the view is at least `min_facing`.
    ///
    /// Writes the point's outputs (`OUT_POINT` to `OUT_ON_SURFACE`) into `out`.
    #[allow(clippy::too_many_arguments)]
    pub fn point(
        &mut self,
        slot: u32,
        source: &Position,
        target: &RigidBody,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        time: f64,
        amplitude: f64,
        frequency: f64,
        min_facing: f64,
        out: &mut [f64],
    ) {
        if out.len() < OUT_ON_SURFACE + 1 {
            return;
        }
        self.place(
            slot,
            source.v,
            &TargetState::of(target),
            surface,
            point_seed,
            time,
            amplitude,
            frequency,
            min_facing,
            out,
        );
    }

    /// Aims the mount at `slot` (its body `mount`, on `parent`) at `target`: the point (`point`),
    /// the intercept of the target's track with a shot at the weapon's speed (`Intercept::solve`,
    /// started from the mount's last), the weapon's accuracy (a spread and jitter drawn from
    /// `accuracy_seed`) and the turret's turn toward it at its traverse rate, within its limits.
    /// Sets the mount body's rotation. `inp` holds the rest (`AIM_*`).
    ///
    /// Writes `OUT_*` into `out` and returns the intercept's kind: `INTERCEPT_NONE` (no shot speed:
    /// only the point is written), `INTERCEPT_FOUND` or `INTERCEPT_CLOSEST`.
    #[allow(clippy::too_many_arguments)]
    pub fn aim(
        &mut self,
        slot: u32,
        mount: &mut RigidBody,
        parent: Option<&RigidBody>,
        target: &RigidBody,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        accuracy_seed: u64,
        inp: &[f64],
        out: &mut [f64],
    ) -> u32 {
        if inp.len() < AIM_INPUTS || out.len() < OUT_SIZE {
            return INTERCEPT_NONE;
        }
        let from = MountState::of(mount, parent);
        let target = TargetState::of(target);
        let (kind, rotation) = self.aim_from(
            slot,
            &from,
            &target,
            surface,
            point_seed,
            accuracy_seed,
            inp,
            out,
        );
        if let Some(mut rotation) = rotation {
            mount.set_rotation(&mut rotation);
        }
        kind
    }
}

impl AimField {
    /// `aim` from what was read of the bodies: the intercept's kind, and the rotation the mount's body
    /// takes. `inp` and `out` are of full length.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn aim_from(
        &mut self,
        slot: u32,
        mount: &MountState,
        target: &TargetState,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        accuracy_seed: u64,
        inp: &[f64],
        out: &mut [f64],
    ) -> (u32, Option<Quat>) {
        let source = mount.source;
        self.place(
            slot,
            source,
            target,
            surface,
            point_seed,
            inp[AIM_TIME],
            inp[AIM_AMPLITUDE],
            inp[AIM_FREQUENCY],
            inp[AIM_MIN_FACING],
            out,
        );
        let speed = inp[AIM_SHOT_SPEED];
        if speed <= ROOT_EPSILON {
            return (INTERCEPT_NONE, None);
        }

        // The intercept: the aimed point off the target's centre, in world axes.
        let local = Vec3::new(
            out[OUT_LOCAL] as f32,
            out[OUT_LOCAL + 1] as f32,
            out[OUT_LOCAL + 2] as f32,
        );
        let offset = target.rotation.0 * (local * target.scale);
        let (spin, velocity) = (target.spin, mount.velocity);
        let track = &inp[AIM_TRACK..AIM_TRACK + 9];
        let warm = self.slot(slot).warm;
        let mut solved = [0.0; 5];
        let kind = Intercept::solve(
            source.x,
            source.y,
            source.z,
            velocity.x as f64,
            velocity.y as f64,
            velocity.z as f64,
            track[0],
            track[1],
            track[2],
            track[3],
            track[4],
            track[5],
            track[6],
            track[7],
            track[8],
            offset.x as f64,
            offset.y as f64,
            offset.z as f64,
            spin.x as f64,
            spin.y as f64,
            spin.z as f64,
            speed,
            inp[AIM_HORIZON],
            inp[AIM_RANGE],
            inp[AIM_TURN_FLOOR],
            inp[AIM_TURN_LIMIT],
            inp[AIM_DAMPING],
            warm,
            &mut solved,
        );
        if kind == INTERCEPT_NONE {
            return (kind, None);
        }
        self.slot(slot).warm = solved[4];
        out[OUT_TIME] = solved[0];
        let intercept = DVec3::new(solved[1], solved[2], solved[3]);

        // Accuracy: the aim turned right and up by the spread and the jitter.
        let d = intercept - source;
        let distance_squared = d.length_squared();
        let (aim, offset, angles) = if distance_squared < ROOT_EPSILON {
            (intercept, DVec3::ZERO, [0.0, 0.0])
        } else {
            let distance = distance_squared.sqrt();
            let look = d * (1.0 / distance);
            let right = if look.y.abs() < 0.9 {
                DVec3::new(-look.z, 0.0, look.x)
            } else {
                DVec3::new(0.0, look.z, -look.y)
            };
            let right = right / right.length();
            let up = DVec3::new(
                right.y * look.z - right.z * look.y,
                right.z * look.x - right.x * look.z,
                right.x * look.y - right.y * look.x,
            );
            let spread = inp[AIM_SPREAD].max(0.0);
            let jitter = inp[AIM_JITTER].max(0.0);
            let mut rng = Rng::new(accuracy_seed);
            let mut draw = || rng.get_uniform() * 2.0 - 1.0;
            let angle_right = draw() * spread + draw() * jitter;
            let angle_up = draw() * spread + draw() * jitter;
            let offset = as_f64(as_f32(
                right * (angle_right.tan() * distance) + up * (angle_up.tan() * distance),
            ));
            (intercept + offset, offset, [angle_right, angle_up])
        };
        out[OUT_AIM..OUT_AIM + 3].copy_from_slice(&aim.to_array());
        out[OUT_OFFSET..OUT_OFFSET + 3].copy_from_slice(&offset.to_array());
        out[OUT_ANGLES] = angles[0] as f32 as f64;
        out[OUT_ANGLES + 1] = angles[1] as f32 as f64;

        // The turn: yaw and pitch toward the aim in the mount's axes, stepped at the traverse rate.
        let local_rot = Quat::new(
            inp[AIM_LOCAL_ROT] as f32,
            inp[AIM_LOCAL_ROT + 1] as f32,
            inp[AIM_LOCAL_ROT + 2] as f32,
            inp[AIM_LOCAL_ROT + 3] as f32,
        );
        let base = match mount.parent {
            Some(parent) => parent.mul(&local_rot),
            None => Quat::identity().mul(&local_rot),
        };
        let d = rotate(conjugate(components(&base)), aim - source);
        let horizontal = (d.x * d.x + d.z * d.z).sqrt();
        let (raw_yaw, raw_pitch) = if horizontal >= ROOT_EPSILON || d.y.abs() >= ROOT_EPSILON {
            ((-d.x).atan2(-d.z), d.y.atan2(horizontal))
        } else {
            (0.0, 0.0)
        };
        let clamp = |v: f64, lo: f64, hi: f64| lo.max(hi.min(v));
        let desired_yaw = clamp(raw_yaw, inp[AIM_YAW_MIN], inp[AIM_YAW_MAX]);
        let desired_pitch = clamp(raw_pitch, inp[AIM_PITCH_MIN], inp[AIM_PITCH_MAX]);
        let turn = inp[AIM_TRAVERSE] * inp[AIM_DT];
        let yaw = step_angle(inp[AIM_YAW], desired_yaw, turn);
        let pitch = step_angle(inp[AIM_PITCH], desired_pitch, turn);
        let aim_error = wrap_angle(raw_yaw - yaw)
            .abs()
            .max((raw_pitch - pitch).abs());
        let within = (raw_yaw - desired_yaw).abs() <= ROOT_EPSILON
            && (raw_pitch - desired_pitch).abs() <= ROOT_EPSILON;
        let ready = within && aim_error <= inp[AIM_TOLERANCE];
        out[OUT_YAW] = yaw;
        out[OUT_PITCH] = pitch;
        out[OUT_DESIRED_YAW] = desired_yaw;
        out[OUT_DESIRED_PITCH] = desired_pitch;
        out[OUT_RAW_YAW] = raw_yaw;
        out[OUT_RAW_PITCH] = raw_pitch;
        out[OUT_AIM_ERROR] = aim_error;
        out[OUT_WITHIN_LIMITS] = within as u32 as f64;
        out[OUT_READY] = ready as u32 as f64;

        let rotation = base.mul(&Quat::from_euler(yaw as f32, pitch as f32, 0.0));
        (kind, Some(rotation))
    }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    /// A unit cube's six faces, two triangles each, wound outward.
    pub(in crate::physics) fn cube() -> TargetSurface {
        let v: Vec<Vec3> = (0..8)
            .map(|i| {
                Vec3::new(
                    if i & 1 == 0 { -1.0 } else { 1.0 },
                    if i & 2 == 0 { -1.0 } else { 1.0 },
                    if i & 4 == 0 { -1.0 } else { 1.0 },
                )
            })
            .collect();
        let quads = [
            [1, 3, 7, 5],
            [0, 4, 6, 2],
            [2, 6, 7, 3],
            [0, 1, 5, 4],
            [4, 5, 7, 6],
            [0, 2, 3, 1],
        ];
        let mut indices = Vec::new();
        for q in quads {
            indices.extend_from_slice(&[q[0], q[1], q[2], q[0], q[2], q[3]]);
        }
        // A degenerate triangle and one past the vertices, both left out.
        indices.extend_from_slice(&[0, 0, 1, 0, 1, 99]);
        TargetSurface::from_data(&v, &indices)
    }

    #[test]
    fn a_surface_keeps_its_whole_triangles_by_area() {
        let s = cube();
        assert_eq!(s.triangles.len(), 12);
        assert!((s.cumulative[11] - 24.0).abs() < 1e-9);
        assert_eq!(s.triangles[11].index, 12);
        // +x face first: its normal points out.
        assert!((s.triangles[0].normal - Vec3::X).length() < 1e-6);
    }

    #[test]
    fn a_pick_faces_the_view() {
        let s = cube();
        for seed in 0..64 {
            let pick = s.pick(seed, Some(Vec3::Y), 0.15);
            assert!(s.triangles[pick.triangle].normal.y > 0.9, "seed {seed}");
            let p = s.point(&pick, 1.5, 0.05, 0.5);
            assert!((p.y - 1.0).abs() < 1e-6 && p.x.abs() <= 1.0 && p.z.abs() <= 1.0);
        }
    }

    #[test]
    fn a_pick_is_the_seeds_own() {
        let s = cube();
        let a = s.pick(7, Some(Vec3::X), 0.15);
        let b = s.pick(7, Some(Vec3::X), 0.15);
        assert_eq!(a.triangle, b.triangle);
        assert_eq!(a.first, b.first);
        assert_eq!(a.phase, b.phase);
    }

    #[test]
    fn angles_wrap_and_step() {
        use std::f64::consts::PI;
        assert!(
            (wrap_angle(3.0 * PI) - PI).abs() < 1e-9 || (wrap_angle(3.0 * PI) + PI).abs() < 1e-9
        );
        assert_eq!(wrap_angle(f64::NAN), 0.0);
        assert_eq!(step_angle(0.0, 1.0, 0.25), 0.25);
        assert_eq!(step_angle(0.0, 0.1, 0.25), 0.1);
        // The short way round.
        assert!(step_angle(3.0, -3.0, 0.1) > 3.0);
    }
}
