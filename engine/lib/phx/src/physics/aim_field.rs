//! Per-battery batched weapon aiming: surface triangle pick caching, intercept
//! solving, accuracy spread/jitter, turret slew/readiness, and rigid-body
//! rotation in one Rust call per projectile mount (`AimField::aim`), plus
//! shared pick caching and seed-stream advancement for beam mounts
//! (`AimField::point`).

use glam::{DQuat, DVec3, Vec3};

use crate::math::{INTERCEPT_NONE, Intercept, Quat, Rng};
use crate::physics::RigidBody;
use crate::render::{SurfacePick, TargetSurface};

const ROOT_EPSILON: f64 = 1e-6;
/// Cosine of the view-direction change angle beyond which a mount re-picks its
/// cached surface triangle.
const PICK_VIEW_COS: f32 = 0.9;
/// Number of `f64` entries expected in `AimField::aim`'s `inputs` slice.
pub const AIM_INPUTS: usize = 34;
/// Number of `f64` entries written to `AimField::aim`'s `out` slice.
pub const OUT_SIZE: usize = 29;

// Input buffer layout (`double[34]`)
const IN_TIME: usize = 0;
const IN_MIN_FACING_DOT: usize = 1;
const IN_MOTION_AMPLITUDE: usize = 2;
const IN_MOTION_FREQUENCY: usize = 3;
const IN_TRACK_PX: usize = 4;
const IN_TRACK_PY: usize = 5;
const IN_TRACK_PZ: usize = 6;
const IN_TRACK_VX: usize = 7;
const IN_TRACK_VY: usize = 8;
const IN_TRACK_VZ: usize = 9;
const IN_TRACK_AX: usize = 10;
const IN_TRACK_AY: usize = 11;
const IN_TRACK_AZ: usize = 12;
const IN_TRACK_WX: usize = 13;
const IN_TRACK_WY: usize = 14;
const IN_TRACK_WZ: usize = 15;
const IN_TRACK_CONFIDENCE: usize = 16;
const IN_SHOT_SPEED: usize = 17;
const IN_HORIZON: usize = 18;
const IN_RANGE: usize = 19;
const IN_TURN_FLOOR: usize = 20;
const IN_TURN_LIMIT: usize = 21;
const IN_DAMPING: usize = 22;
const IN_SPREAD: usize = 23;
const IN_TRACKING_JITTER: usize = 24;
const IN_DT: usize = 25;
const IN_YAW: usize = 26;
const IN_PITCH: usize = 27;
const IN_YAW_MIN: usize = 28;
const IN_YAW_MAX: usize = 29;
const IN_PITCH_MIN: usize = 30;
const IN_PITCH_MAX: usize = 31;
const IN_TRAVERSE_RATE: usize = 32;
const IN_AIM_TOLERANCE: usize = 33;

// Output buffer layout (`double[29]`)
const OUT_SRC_X: usize = 0;
const OUT_SRC_Y: usize = 1;
const OUT_SRC_Z: usize = 2;
const OUT_TGT_X: usize = 3;
const OUT_TGT_Y: usize = 4;
const OUT_TGT_Z: usize = 5;
const OUT_HAS_LOCAL: usize = 6;
const OUT_LOC_X: usize = 7;
const OUT_LOC_Y: usize = 8;
const OUT_LOC_Z: usize = 9;
const OUT_KIND: usize = 10;
const OUT_SOL_TIME: usize = 11;
const OUT_SOL_CONF: usize = 12;
const OUT_AIM_X: usize = 13;
const OUT_AIM_Y: usize = 14;
const OUT_AIM_Z: usize = 15;
const OUT_OFF_X: usize = 16;
const OUT_OFF_Y: usize = 17;
const OUT_OFF_Z: usize = 18;
const OUT_ANG_X: usize = 19;
const OUT_ANG_Y: usize = 20;
const OUT_YAW: usize = 21;
const OUT_PITCH: usize = 22;
const OUT_DESIRED_YAW: usize = 23;
const OUT_DESIRED_PITCH: usize = 24;
const OUT_AIM_ERROR: usize = 25;
const OUT_WITHIN_LIMITS: usize = 26;
const OUT_READY: usize = 27;
const OUT_WARM_TIME: usize = 28;

#[derive(Clone, Copy, Default)]
struct MountSlot {
    surface_id: u64,
    pick_seed: u64,
    pick_min_facing_dot: f32,
    pick_view: Vec3,
    pick: Option<SurfacePick>,
    target_ptr: usize,
    warm_time: f64,
}

impl MountSlot {
    fn reset(&mut self) {
        *self = Self::default();
    }
}

/// Per-battery weapon aiming state: per-mount surface pick caches, warm
/// intercept times, and deterministic frame/accuracy RNG streams.
pub struct AimField {
    slots: Vec<MountSlot>,
    target_point_rng: Rng,
    rng_seed: Option<u64>,
    accuracy_rng: Rng,
}

#[inline]
fn to_dquat(q: Quat) -> DQuat {
    DQuat::from_xyzw(q.0.x as f64, q.0.y as f64, q.0.z as f64, q.0.w as f64)
}

#[inline]
fn clamp_f64(value: f64, lo: f64, hi: f64) -> f64 {
    value.min(hi).max(lo)
}

#[inline]
fn wrap_angle(angle: f64) -> f64 {
    if !angle.is_finite() {
        return 0.0;
    }
    if angle > std::f64::consts::PI || angle < -std::f64::consts::PI {
        (angle + std::f64::consts::PI).rem_euclid(std::f64::consts::TAU) - std::f64::consts::PI
    } else {
        angle
    }
}

#[inline]
fn step_angle(current: f64, target: f64, max_delta: f64) -> f64 {
    let delta = wrap_angle(target - current);
    if delta.abs() <= max_delta {
        target
    } else if delta > 0.0 {
        current + max_delta
    } else {
        current - max_delta
    }
}

impl Default for AimField {
    fn default() -> Self {
        Self::new()
    }
}

impl AimField {
    pub fn new() -> Self {
        Self {
            slots: Vec::new(),
            target_point_rng: Rng::new(0),
            rng_seed: None,
            accuracy_rng: Rng::new(0),
        }
    }

    #[inline]
    fn slot_mut(&mut self, slot: usize) -> &mut MountSlot {
        if slot >= self.slots.len() {
            self.slots.resize_with(slot + 1, MountSlot::default);
        }
        &mut self.slots[slot]
    }

    /// Advances the frame's target-point seed stream and samples (or reuses
    /// the cached pick on) `surface`, returning `(world_point, has_local, local_point)`.
    #[allow(clippy::too_many_arguments)]
    fn sample_surface_point(
        &mut self,
        slot_index: usize,
        src_pos: DVec3,
        target_pos: DVec3,
        target_rot: Quat,
        target_scale: f64,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        time: f32,
        min_facing_dot: f32,
        motion_amplitude: f32,
        motion_frequency: f32,
    ) -> (DVec3, bool, Vec3) {
        // Always advance the per-frame mount stream in mount order, matching
        // `WeaponTrackingSystem:update` even when a target has no surface mesh.
        let seed = self
            .target_point_rng
            .get64()
            .wrapping_add(point_seed % 1000);

        let Some(surface) = surface.filter(|s| !s.is_empty()) else {
            let slot = self.slot_mut(slot_index);
            slot.pick = None;
            slot.surface_id = 0;
            return (target_pos, false, Vec3::ZERO);
        };

        let delta = src_pos - target_pos;
        let len_sq = delta.length_squared();
        let view = if len_sq > ROOT_EPSILON * ROOT_EPSILON {
            let inv = 1.0 / len_sq.sqrt();
            let world_dir = Vec3::new(
                (delta.x * inv) as f32,
                (delta.y * inv) as f32,
                (delta.z * inv) as f32,
            );
            target_rot.0.conjugate().mul_vec3(world_dir)
        } else {
            Vec3::ZERO
        };

        let surface_id = surface.id();
        let slot = self.slot_mut(slot_index);
        let pick = match slot.pick {
            Some(cached)
                if slot.surface_id == surface_id
                    && slot.pick_seed == seed
                    && slot.pick_min_facing_dot == min_facing_dot
                    && ((view.length_squared() <= 0.0
                        && slot.pick_view.length_squared() <= 0.0)
                        || (view.length_squared() > 0.0
                            && slot.pick_view.length_squared() > 0.0
                            && slot.pick_view.dot(view) >= PICK_VIEW_COS
                            && surface.pick_faces(cached, view, min_facing_dot))) =>
            {
                cached
            }
            _ => {
                let picked = surface
                    .pick(seed, view, min_facing_dot)
                    .expect("non-empty TargetSurface always yields a pick");
                slot.surface_id = surface_id;
                slot.pick_seed = seed;
                slot.pick_min_facing_dot = min_facing_dot;
                slot.pick_view = view;
                slot.pick = Some(picked);
                picked
            }
        };

        let (local_pos, _normal) =
            surface.evaluate_pick(pick, time, motion_amplitude, motion_frequency);
        let scaled = DVec3::new(
            local_pos.x as f64 * target_scale,
            local_pos.y as f64 * target_scale,
            local_pos.z as f64 * target_scale,
        );
        let world_offset = to_dquat(target_rot).mul_vec3(scaled);
        (target_pos + world_offset, true, local_pos)
    }

    /// Apply weapon accuracy spread and tracking jitter, matching
    /// `WeaponSystem:applyAccuracyScalar`.
    fn apply_accuracy(
        &mut self,
        src: DVec3,
        sol: DVec3,
        spread: f64,
        tracking_jitter: f64,
        seed: u64,
    ) -> (DVec3, DVec3, f64, f64) {
        let delta = sol - src;
        let dist_sq = delta.length_squared();
        if dist_sq < ROOT_EPSILON {
            return (sol, DVec3::ZERO, 0.0, 0.0);
        }

        let distance = dist_sq.sqrt();
        let look = delta / distance;
        let right = if look.y.abs() < 0.9 {
            DVec3::new(-look.z, 0.0, look.x).normalize()
        } else {
            DVec3::new(0.0, look.z, -look.y).normalize()
        };
        let up = right.cross(look);

        let spread = spread.max(0.0);
        let jitter = tracking_jitter.max(0.0);
        self.accuracy_rng.reseed(seed);
        let angle_right = (self.accuracy_rng.get_uniform() * 2.0 - 1.0) * spread
            + (self.accuracy_rng.get_uniform() * 2.0 - 1.0) * jitter;
        let angle_up = (self.accuracy_rng.get_uniform() * 2.0 - 1.0) * spread
            + (self.accuracy_rng.get_uniform() * 2.0 - 1.0) * jitter;
        let right_offset = angle_right.tan() * distance;
        let up_offset = angle_up.tan() * distance;
        let offset = right * right_offset + up * up_offset;
        (sol + offset, offset, angle_right, angle_up)
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl AimField {
    /// Creates a new per-battery `AimField`.
    #[bind(name = "Create")]
    pub fn create() -> AimField {
        AimField::new()
    }

    /// Rewinds (or reseeds) the per-frame target-point seed stream for a new
    /// tracking tick. Call once at the start of `WeaponTrackingSystem:update`.
    pub fn begin_frame(&mut self, seed: u64) {
        if self.rng_seed == Some(seed) {
            self.target_point_rng.rewind();
        } else {
            self.target_point_rng.reseed(seed);
            self.rng_seed = Some(seed);
        }
    }

    /// Clears all per-mount pick caches and warm intercept times.
    pub fn clear(&mut self) {
        for slot in &mut self.slots {
            slot.reset();
        }
    }

    /// Resets a single mount slot's pick cache and warm intercept time (e.g.
    /// when a mount holds fire).
    pub fn reset_slot(&mut self, slot: u32) {
        let idx = slot as usize;
        if let Some(s) = self.slots.get_mut(idx) {
            s.reset();
        }
    }

    /// Samples (or reuses the cached triangle pick for) a mount's target point
    /// and advances the target-point seed stream in mount order. Used by beam
    /// mounts so they share pick caching with projectile mounts while keeping
    /// `BeamAimHelper` sway in Lua.
    ///
    /// Writes `srcX..Z` (0..2), `tgtX..Z` (3..5), `hasLocal` (6), and
    /// `locX..Z` (7..9) into `out` (at least 10 entries).
    #[allow(clippy::too_many_arguments)]
    pub fn point(
        &mut self,
        slot: u32,
        mount_body: &RigidBody,
        target_body: &RigidBody,
        surface: Option<&TargetSurface>,
        point_seed: u64,
        time: f32,
        min_facing_dot: f32,
        motion_amplitude: f32,
        motion_frequency: f32,
        out: &mut [f64],
    ) {
        if out.len() < 10 {
            return;
        }
        let src_p = mount_body.get_position();
        let src_pos = DVec3::new(src_p.v.x, src_p.v.y, src_p.v.z);
        let tgt_p = target_body.get_position();
        let target_pos = DVec3::new(tgt_p.v.x, tgt_p.v.y, tgt_p.v.z);
        let target_rot = target_body.get_rotation();
        let target_scale = target_body.get_scale() as f64;
        let target_ptr = target_body as *const RigidBody as usize;

        let slot_idx = slot as usize;
        {
            let s = self.slot_mut(slot_idx);
            if s.target_ptr != target_ptr {
                s.warm_time = 0.0;
                s.target_ptr = target_ptr;
            }
        }

        let (world_pt, has_local, local_pt) = self.sample_surface_point(
            slot_idx,
            src_pos,
            target_pos,
            target_rot,
            target_scale,
            surface,
            point_seed,
            time,
            min_facing_dot,
            motion_amplitude,
            motion_frequency,
        );

        out[OUT_SRC_X] = src_pos.x;
        out[OUT_SRC_Y] = src_pos.y;
        out[OUT_SRC_Z] = src_pos.z;
        out[OUT_TGT_X] = world_pt.x;
        out[OUT_TGT_Y] = world_pt.y;
        out[OUT_TGT_Z] = world_pt.z;
        out[OUT_HAS_LOCAL] = if has_local { 1.0 } else { 0.0 };
        out[OUT_LOC_X] = local_pt.x as f64;
        out[OUT_LOC_Y] = local_pt.y as f64;
        out[OUT_LOC_Z] = local_pt.z as f64;
    }

    /// Solves one projectile mount's complete aiming pipeline in a single call:
    /// surface sampling (with per-mount pick caching), intercept solving (with
    /// per-mount warm start), accuracy spread/jitter, turret yaw/pitch slew
    /// and readiness, and `mount_body:setRot`.
    ///
    /// Reads `inputs` (`double[34]`) and writes `out` (`double[29]`). Returns
    /// the intercept result kind (`0` = none, `1` = intercept, `2` = closest).
    #[allow(clippy::too_many_arguments)]
    pub fn aim(
        &mut self,
        slot: u32,
        mount_body: &mut RigidBody,
        parent_body: Option<&RigidBody>,
        target_body: &RigidBody,
        surface: Option<&TargetSurface>,
        local_rot: Option<&Quat>,
        point_seed: u64,
        accuracy_seed: u64,
        inputs: &[f64],
        out: &mut [f64],
    ) -> u32 {
        if inputs.len() < AIM_INPUTS || out.len() < OUT_SIZE {
            return INTERCEPT_NONE;
        }

        let src_p = mount_body.get_position();
        let src_pos = DVec3::new(src_p.v.x, src_p.v.y, src_p.v.z);
        let src_v = mount_body.get_velocity();
        let src_vel = DVec3::new(src_v.x as f64, src_v.y as f64, src_v.z as f64);

        let tgt_p = target_body.get_position();
        let target_pos = DVec3::new(tgt_p.v.x, tgt_p.v.y, tgt_p.v.z);
        let target_rot = target_body.get_rotation();
        let target_scale = target_body.get_scale() as f64;
        let target_ptr = target_body as *const RigidBody as usize;

        let slot_idx = slot as usize;
        let warm_time = {
            let s = self.slot_mut(slot_idx);
            if s.target_ptr != target_ptr {
                s.warm_time = 0.0;
                s.target_ptr = target_ptr;
            }
            s.warm_time
        };

        let (world_pt, has_local, local_pt) = self.sample_surface_point(
            slot_idx,
            src_pos,
            target_pos,
            target_rot,
            target_scale,
            surface,
            point_seed,
            inputs[IN_TIME] as f32,
            inputs[IN_MIN_FACING_DOT] as f32,
            inputs[IN_MOTION_AMPLITUDE] as f32,
            inputs[IN_MOTION_FREQUENCY] as f32,
        );

        out[OUT_SRC_X] = src_pos.x;
        out[OUT_SRC_Y] = src_pos.y;
        out[OUT_SRC_Z] = src_pos.z;
        out[OUT_TGT_X] = world_pt.x;
        out[OUT_TGT_Y] = world_pt.y;
        out[OUT_TGT_Z] = world_pt.z;
        out[OUT_HAS_LOCAL] = if has_local { 1.0 } else { 0.0 };
        out[OUT_LOC_X] = local_pt.x as f64;
        out[OUT_LOC_Y] = local_pt.y as f64;
        out[OUT_LOC_Z] = local_pt.z as f64;

        let shot_speed = inputs[IN_SHOT_SPEED];
        if shot_speed <= ROOT_EPSILON {
            self.slot_mut(slot_idx).warm_time = 0.0;
            out[OUT_KIND] = 0.0;
            out[OUT_SOL_TIME] = 0.0;
            out[OUT_SOL_CONF] = 0.0;
            out[OUT_AIM_X] = target_pos.x;
            out[OUT_AIM_Y] = target_pos.y;
            out[OUT_AIM_Z] = target_pos.z;
            out[OUT_WARM_TIME] = 0.0;
            return INTERCEPT_NONE;
        }

        let offset = if has_local {
            let scaled = DVec3::new(
                local_pt.x as f64 * target_scale,
                local_pt.y as f64 * target_scale,
                local_pt.z as f64 * target_scale,
            );
            to_dquat(target_rot).mul_vec3(scaled)
        } else {
            DVec3::ZERO
        };

        let mut intercept_out = [0.0f64; 5];
        let kind = Intercept::solve(
            src_pos.x,
            src_pos.y,
            src_pos.z,
            src_vel.x,
            src_vel.y,
            src_vel.z,
            inputs[IN_TRACK_PX],
            inputs[IN_TRACK_PY],
            inputs[IN_TRACK_PZ],
            inputs[IN_TRACK_VX],
            inputs[IN_TRACK_VY],
            inputs[IN_TRACK_VZ],
            inputs[IN_TRACK_AX],
            inputs[IN_TRACK_AY],
            inputs[IN_TRACK_AZ],
            offset.x,
            offset.y,
            offset.z,
            inputs[IN_TRACK_WX],
            inputs[IN_TRACK_WY],
            inputs[IN_TRACK_WZ],
            shot_speed,
            inputs[IN_HORIZON],
            inputs[IN_RANGE],
            inputs[IN_TURN_FLOOR],
            inputs[IN_TURN_LIMIT],
            inputs[IN_DAMPING],
            warm_time,
            &mut intercept_out,
        );

        let next_warm = if intercept_out[4] > 0.0 {
            intercept_out[4]
        } else {
            0.0
        };
        self.slot_mut(slot_idx).warm_time = next_warm;

        if kind == INTERCEPT_NONE {
            out[OUT_KIND] = 0.0;
            out[OUT_SOL_TIME] = 0.0;
            out[OUT_SOL_CONF] = 0.0;
            out[OUT_AIM_X] = target_pos.x;
            out[OUT_AIM_Y] = target_pos.y;
            out[OUT_AIM_Z] = target_pos.z;
            out[OUT_WARM_TIME] = 0.0;
            return INTERCEPT_NONE;
        }

        let sol_time = intercept_out[0];
        let sol_pos = DVec3::new(intercept_out[1], intercept_out[2], intercept_out[3]);
        let (aim_pos, aim_off, ang_x, ang_y) = self.apply_accuracy(
            src_pos,
            sol_pos,
            inputs[IN_SPREAD],
            inputs[IN_TRACKING_JITTER],
            accuracy_seed,
        );

        // Turret aiming in mount-local axes, matching `WeaponSystem:aimTurretScalar`.
        let parent_rot = parent_body
            .map(RigidBody::get_rotation)
            .unwrap_or_else(Quat::identity);
        let local_rot_val = local_rot.copied().unwrap_or_else(Quat::identity);
        let mount_rot = Quat(parent_rot.0.mul_quat(local_rot_val.0));

        let aim_delta = aim_pos - src_pos;
        let local_dir = to_dquat(mount_rot).conjugate().mul_vec3(aim_delta);
        let horizontal = (local_dir.x * local_dir.x + local_dir.z * local_dir.z).sqrt();
        let (raw_desired_yaw, raw_desired_pitch) =
            if horizontal >= ROOT_EPSILON || local_dir.y.abs() >= ROOT_EPSILON {
                (
                    (-local_dir.x).atan2(-local_dir.z),
                    local_dir.y.atan2(horizontal),
                )
            } else {
                (0.0, 0.0)
            };

        let desired_yaw = clamp_f64(raw_desired_yaw, inputs[IN_YAW_MIN], inputs[IN_YAW_MAX]);
        let desired_pitch = clamp_f64(
            raw_desired_pitch,
            inputs[IN_PITCH_MIN],
            inputs[IN_PITCH_MAX],
        );
        let step = inputs[IN_TRAVERSE_RATE] * inputs[IN_DT];
        let yaw = step_angle(inputs[IN_YAW], desired_yaw, step);
        let pitch = step_angle(inputs[IN_PITCH], desired_pitch, step);

        let yaw_error = wrap_angle(raw_desired_yaw - yaw).abs();
        let pitch_error = (raw_desired_pitch - pitch).abs();
        let aim_error = yaw_error.max(pitch_error);
        let within_limits = (raw_desired_yaw - desired_yaw).abs() <= ROOT_EPSILON
            && (raw_desired_pitch - desired_pitch).abs() <= ROOT_EPSILON;
        let ready = within_limits && aim_error <= inputs[IN_AIM_TOLERANCE];

        let turret_rot = Quat::from_euler(yaw as f32, pitch as f32, 0.0);
        let mut final_rot = Quat(mount_rot.0.mul_quat(turret_rot.0));
        mount_body.set_rotation(&mut final_rot);

        out[OUT_KIND] = kind as f64;
        out[OUT_SOL_TIME] = sol_time;
        out[OUT_SOL_CONF] = inputs[IN_TRACK_CONFIDENCE];
        out[OUT_AIM_X] = aim_pos.x;
        out[OUT_AIM_Y] = aim_pos.y;
        out[OUT_AIM_Z] = aim_pos.z;
        out[OUT_OFF_X] = aim_off.x;
        out[OUT_OFF_Y] = aim_off.y;
        out[OUT_OFF_Z] = aim_off.z;
        out[OUT_ANG_X] = ang_x;
        out[OUT_ANG_Y] = ang_y;
        out[OUT_YAW] = yaw;
        out[OUT_PITCH] = pitch;
        out[OUT_DESIRED_YAW] = desired_yaw;
        out[OUT_DESIRED_PITCH] = desired_pitch;
        out[OUT_AIM_ERROR] = aim_error;
        out[OUT_WITHIN_LIMITS] = if within_limits { 1.0 } else { 0.0 };
        out[OUT_READY] = if ready { 1.0 } else { 0.0 };
        out[OUT_WARM_TIME] = next_warm;

        kind
    }
}
