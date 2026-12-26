//! Where a shot meets a moving target: the time at which a shot at a given speed from a moving
//! origin reaches a point on a target whose motion is predicted from its track.
//!
//! The target's centre is predicted as a turn at a steady rate (its acceleration across its
//! velocity), with its acceleration along it, or, outside the turn rates a track trusts, as damped
//! acceleration. The aimed point is offset from the centre and carried round by the target's spin.
//! The solver brackets the first time the shot's reach covers the distance to the predicted point
//! and halves the bracket; it starts round a warm time (the mount's last intercept) when it has one,
//! else samples the horizon. With no bracket it gives the time of closest approach.

use glam::DVec3;

const ROOT_EPSILON: f64 = 0.000001;
const INTERCEPT_SAMPLES: u32 = 24;
const INTERCEPT_ITERATIONS: u32 = 20;
const WARM_STEPS: u32 = 8;
const WARM_ITERATIONS: u32 = 16;

/// `Intercept::solve`'s result kinds.
pub const INTERCEPT_NONE: u32 = 0;
pub const INTERCEPT_FOUND: u32 = 1;
pub const INTERCEPT_CLOSEST: u32 = 2;

/// The predicted motion of the aimed point.
struct Predictor {
    p: DVec3,
    v: DVec3,
    a: DVec3,
    /// The turn model: (along, dir, turn rate, along-velocity part, across part, its turned
    /// counterpart, whether it accelerates along the velocity).
    turn: Option<(f64, DVec3, f64, DVec3, DVec3, DVec3, bool)>,
    damping: f64,
    offset: DVec3,
    /// Spin axis, rate, axis x offset, axis . offset.
    spin: Option<(DVec3, f64, DVec3, f64)>,
}

impl Predictor {
    #[allow(clippy::too_many_arguments)]
    fn new(
        p: DVec3,
        v: DVec3,
        a: DVec3,
        offset: DVec3,
        w: DVec3,
        turn_floor: f64,
        turn_limit: f64,
        damping: f64,
    ) -> Self {
        let speed = v.length();
        let (mut along, mut q, mut dir) = (0.0, a, DVec3::ZERO);
        if speed > ROOT_EPSILON {
            dir = v / speed;
            along = a.dot(dir);
            q = a - dir * along;
        }
        let turn_rate = if speed > ROOT_EPSILON {
            q.length() / speed
        } else {
            0.0
        };
        let mut turn = None;
        if turn_rate >= turn_floor && turn_rate <= turn_limit {
            let k = v.cross(a);
            let kl = k.length();
            if kl > ROOT_EPSILON {
                let k = k / kl;
                let wv = v * (along / speed.max(ROOT_EPSILON));
                let u = v - wv;
                let r = k.cross(u);
                turn = Some((along, dir, turn_rate, wv, u, r, along.abs() > ROOT_EPSILON));
            }
        }
        let rate = w.length();
        let spin = (rate > ROOT_EPSILON).then(|| {
            let k = w / rate;
            (k, rate, k.cross(offset), k.dot(offset))
        });
        Self {
            p,
            v,
            a,
            turn,
            damping,
            offset,
            spin,
        }
    }

    fn at(&self, t: f64) -> DVec3 {
        let centre = match self.turn {
            Some((along, dir, rate, wv, u, r, accelerates)) => {
                let angle = rate * t;
                let si = angle.sin() / rate;
                let co = (1.0 - angle.cos()) / rate;
                let mut c = self.p + wv * t + u * si + r * co;
                if accelerates {
                    c += dir * (0.5 * along * t * t);
                }
                c
            }
            None => {
                let g = if t > ROOT_EPSILON {
                    (1.0 - (-self.damping * t).exp()) / self.damping * 0.5 * t
                } else {
                    0.0
                };
                self.p + self.v * t + self.a * g
            }
        };
        match self.spin {
            None => centre + self.offset,
            Some((k, rate, c, kd)) => {
                let angle = rate * t;
                let (si, co) = angle.sin_cos();
                centre + self.offset * co + c * si + k * (kd * (1.0 - co))
            }
        }
    }
}

pub struct Intercept;

#[luajit_ffi_gen::luajit_ffi]
impl Intercept {
    /// Solves a shot's intercept (see the module docs). The shot leaves `origin` (`ox..oz`, moving
    /// at `ovx..ovz`) at `shot_speed`; the target's track is at `p`, with velocity `v` and
    /// acceleration `a`; the aimed point is `offset` from its centre (world axes), and it spins at
    /// `w` (radians a second about its axis). `horizon` is the least time looked ahead (also 1.5
    /// times the time to the target now, and `range / shot_speed`; `range` 0 for none). The turn
    /// model holds for turn rates within `turn_floor`..`turn_limit`, else acceleration is damped by
    /// `damping`. `warm` is the mount's last intercept time (0 for none).
    ///
    /// Writes the time, the point (x, y, z) and the next warm time (0 for none) into `out` (5) and
    /// returns `INTERCEPT_FOUND`, `INTERCEPT_CLOSEST` (no intercept: the closest approach) or
    /// `INTERCEPT_NONE` (no shot speed).
    #[allow(clippy::too_many_arguments)]
    pub fn solve(
        ox: f64,
        oy: f64,
        oz: f64,
        ovx: f64,
        ovy: f64,
        ovz: f64,
        px: f64,
        py: f64,
        pz: f64,
        vx: f64,
        vy: f64,
        vz: f64,
        ax: f64,
        ay: f64,
        az: f64,
        offx: f64,
        offy: f64,
        offz: f64,
        wx: f64,
        wy: f64,
        wz: f64,
        shot_speed: f64,
        horizon: f64,
        range: f64,
        turn_floor: f64,
        turn_limit: f64,
        damping: f64,
        warm: f64,
        out: &mut [f64],
    ) -> u32 {
        if shot_speed <= ROOT_EPSILON || out.len() < 5 {
            return INTERCEPT_NONE;
        }
        let predict = Predictor::new(
            DVec3::new(px, py, pz),
            DVec3::new(vx, vy, vz),
            DVec3::new(ax, ay, az),
            DVec3::new(offx, offy, offz),
            DVec3::new(wx, wy, wz),
            turn_floor,
            turn_limit,
            damping,
        );
        let origin = DVec3::new(ox, oy, oz);
        let origin_v = DVec3::new(ovx, ovy, ovz);
        let physical = (predict.at(0.0) - origin).length() / shot_speed;
        let reach = if range > 0.0 { range / shot_speed } else { 0.0 };
        let horizon = horizon.max(physical * 1.5).max(reach);
        let residual = |t: f64| (predict.at(t) - (origin + origin_v * t)).length() - shot_speed * t;
        let mut put = |t: f64, warm: f64, kind: u32| {
            let at = predict.at(t);
            out[..5].copy_from_slice(&[t, at.x, at.y, at.z, warm]);
            kind
        };

        // Warm: bracket the intercept round the last one's time, and halve the bracket.
        if warm > 0.0 && warm < horizon {
            let mut step = (warm * 0.05).max(1e-3);
            let mut bracket = None;
            let mut t = warm;
            if residual(warm) > 0.0 {
                for _ in 0..WARM_STEPS {
                    let next = (t + step).min(horizon);
                    if residual(next) <= 0.0 {
                        bracket = Some((t, next));
                        break;
                    }
                    if next >= horizon {
                        break;
                    }
                    t = next;
                    step *= 2.0;
                }
            } else {
                for _ in 0..WARM_STEPS {
                    let prev = (t - step).max(0.0);
                    if residual(prev) > 0.0 {
                        bracket = Some((prev, t));
                        break;
                    }
                    if prev <= 0.0 {
                        break;
                    }
                    t = prev;
                    step *= 2.0;
                }
            }
            if let Some((mut lo, mut hi)) = bracket {
                for _ in 0..WARM_ITERATIONS {
                    let mid = (lo + hi) * 0.5;
                    if residual(mid) > 0.0 {
                        lo = mid;
                    } else {
                        hi = mid;
                    }
                }
                let time = (lo + hi) * 0.5;
                return put(time, time, INTERCEPT_FOUND);
            }
        }

        let (mut prev_t, mut prev_r) = (0.0, residual(0.0));
        let (mut best_t, mut best_err) = (0.0, prev_r.abs());
        let mut bracket = None;
        for i in 1..=INTERCEPT_SAMPLES {
            let t = horizon * i as f64 / INTERCEPT_SAMPLES as f64;
            let r = residual(t);
            if r.abs() < best_err {
                best_t = t;
                best_err = r.abs();
            }
            if prev_r >= 0.0 && r <= 0.0 {
                bracket = Some((prev_t, t));
                break;
            }
            prev_t = t;
            prev_r = r;
        }
        match bracket {
            Some((mut lo, mut hi)) => {
                for _ in 0..INTERCEPT_ITERATIONS {
                    let mid = (lo + hi) * 0.5;
                    if residual(mid) > 0.0 {
                        lo = mid;
                    } else {
                        hi = mid;
                    }
                }
                let time = (lo + hi) * 0.5;
                put(time, time, INTERCEPT_FOUND)
            }
            None => put(best_t, 0.0, INTERCEPT_CLOSEST),
        }
    }

    /// Steps a contact's motion track over `dt` (seconds since its last step): the track was at
    /// `p`, with velocity `v`, acceleration `a` and `confidence`; the contact is now at `c` and
    /// measured moving at `m` (used when `dt` is too short to difference). The velocity is the
    /// finite difference filtered by `velocity_response`, the acceleration the change of that
    /// velocity over the step, filtered by `acceleration_response` (both a sample at
    /// `sample_rate`); the confidence rises when the contact is where the track's motion model
    /// (see `solve`) put it and falls when not.
    ///
    /// Writes the position, velocity and acceleration (x, y, z each) and the confidence into `out`
    /// (10).
    #[allow(clippy::too_many_arguments)]
    pub fn step_track(
        px: f64,
        py: f64,
        pz: f64,
        vx: f64,
        vy: f64,
        vz: f64,
        ax: f64,
        ay: f64,
        az: f64,
        confidence: f64,
        cx: f64,
        cy: f64,
        cz: f64,
        mx: f64,
        my: f64,
        mz: f64,
        dt: f64,
        velocity_response: f64,
        acceleration_response: f64,
        sample_rate: f64,
        turn_floor: f64,
        turn_limit: f64,
        damping: f64,
        out: &mut [f64],
    ) {
        if out.len() < 10 {
            return;
        }
        let (p, v, a) = (
            DVec3::new(px, py, pz),
            DVec3::new(vx, vy, vz),
            DVec3::new(ax, ay, az),
        );
        let c = DVec3::new(cx, cy, cz);
        let stepped = dt > ROOT_EPSILON;
        let finite = if stepped {
            (c - p) / dt
        } else {
            DVec3::new(mx, my, mz)
        };
        let vr = (velocity_response * dt * sample_rate).clamp(0.0, 1.0);
        let ar = (acceleration_response * dt * sample_rate).clamp(0.0, 1.0);
        let predicted = Predictor::new(
            p,
            v,
            a,
            DVec3::ZERO,
            DVec3::ZERO,
            turn_floor,
            turn_limit,
            damping,
        )
        .at(dt);
        let residual = (c - predicted).length();
        let expected = (finite.length() * dt.max(ROOT_EPSILON) * 2.0).max(0.05);
        let delta = if residual <= expected { 0.045 } else { -0.08 };
        // The filtered velocity trails the contact's in a turn. The gap between the two isn't what the
        // velocity gained in this step: taken for that, it makes the turn several times as sharp, the
        // more so the shorter the steps are.
        let gained = (finite - v) * vr;
        let raw = if stepped { gained / dt } else { DVec3::ZERO };
        let v = v + gained;
        let a = a + (raw - a) * ar;
        out[..10].copy_from_slice(&[
            c.x,
            c.y,
            c.z,
            v.x,
            v.y,
            v.z,
            a.x,
            a.y,
            a.z,
            (confidence + delta).clamp(0.0, 1.0),
        ]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn step_track_follows_a_steady_contact() {
        // A contact moving at 100 m/s along x, stepped at 60 Hz from a still track at its place.
        let (mut p, mut v, mut a, mut confidence) = ([0.0; 3], [0.0; 3], [0.0; 3], 0.2);
        let mut out = [0.0; 10];
        let dt = 1.0 / 60.0;
        for i in 1..=120 {
            let x = 100.0 * dt * i as f64;
            Intercept::step_track(
                p[0], p[1], p[2], v[0], v[1], v[2], a[0], a[1], a[2], confidence, x, 0.0, 0.0,
                100.0, 0.0, 0.0, dt, 0.75, 0.35, 12.0, 0.0005, 8.0, 0.35, &mut out,
            );
            p.copy_from_slice(&out[0..3]);
            v.copy_from_slice(&out[3..6]);
            a.copy_from_slice(&out[6..9]);
            confidence = out[9];
        }
        assert!((v[0] - 100.0).abs() < 0.5, "velocity {v:?}");
        assert!(a[0].abs() < 1.0, "acceleration {a:?}");
        assert!(confidence > 0.99, "confidence {confidence}");
    }

    #[test]
    fn step_track_finds_a_turns_acceleration_at_any_frame_rate() {
        // A contact circling at 250 m/s and 0.35 rad/s: it accelerates by 87.5 m/s².
        let (speed, turn) = (250.0, 0.35);
        for rate in [30.0, 60.0, 120.0] {
            let dt = 1.0 / rate;
            let at = |t: f64| {
                let (s, c) = (turn * t).sin_cos();
                [speed / turn * s, 0.0, speed / turn * (1.0 - c)]
            };
            let (mut p, mut v, mut a, mut confidence) = (at(0.0), [speed, 0.0, 0.0], [0.0; 3], 0.2);
            let mut out = [0.0; 10];
            for i in 1..=(rate as usize * 4) {
                let c = at(dt * i as f64);
                Intercept::step_track(
                    p[0], p[1], p[2], v[0], v[1], v[2], a[0], a[1], a[2], confidence, c[0], c[1],
                    c[2], speed, 0.0, 0.0, dt, 0.75, 0.35, 12.0, 0.0005, 8.0, 0.35, &mut out,
                );
                p.copy_from_slice(&out[0..3]);
                v.copy_from_slice(&out[3..6]);
                a.copy_from_slice(&out[6..9]);
                confidence = out[9];
            }
            let size = DVec3::from_array(a).length();
            assert!(
                (size / (speed * turn) - 1.0).abs() < 0.05,
                "{size} m/s² at {rate} fps"
            );
        }
    }

    #[test]
    fn step_track_loses_confidence_against_its_motion() {
        // The track moves at 100 m/s along +x; the contact turns up half a metre back along -x,
        // further from where the track put it than twice the step it took.
        let mut out = [0.0; 10];
        Intercept::step_track(
            0.0,
            0.0,
            0.0,
            100.0,
            0.0,
            0.0,
            0.0,
            0.0,
            0.0,
            0.5,
            -0.5,
            0.0,
            0.0,
            100.0,
            0.0,
            0.0,
            1.0 / 60.0,
            0.75,
            0.35,
            12.0,
            0.0005,
            8.0,
            0.35,
            &mut out,
        );
        assert!((out[9] - 0.42).abs() < 1e-9, "confidence {}", out[9]);
        assert_eq!(&out[0..3], &[-0.5, 0.0, 0.0]);
    }

    fn solve_straight(warm: f64) -> (u32, [f64; 5]) {
        let mut out = [0.0; 5];
        // A target 1000 m ahead crossing at 100 m/s, a 1000 m/s shot from a still origin.
        let k = Intercept::solve(
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1000.0, 0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0, 1000.0, 8.0, 0.0, 0.0005, 8.0, 0.35, warm, &mut out,
        );
        (k, out)
    }

    #[test]
    fn a_crossing_target_is_met_where_the_shot_reaches_it() {
        // |(1000, 100 t)| = 1000 t  =>  t = 1 / sqrt(0.99)
        let want = 1.0 / 0.99f64.sqrt();
        let (k, out) = solve_straight(0.0);
        assert_eq!(k, INTERCEPT_FOUND);
        assert!((out[0] - want).abs() < 1e-4, "{}", out[0]);
        assert!((out[2] - 100.0 * want).abs() < 0.1);
        assert_eq!(out[0], out[4]);
        // From a warm start the same.
        let (k, warm) = solve_straight(want * 1.1);
        assert_eq!(k, INTERCEPT_FOUND);
        assert!((warm[0] - want).abs() < 1e-4);
    }

    #[test]
    fn a_target_out_of_reach_gives_the_closest_approach() {
        let mut out = [0.0; 5];
        // Running away faster than the shot.
        let k = Intercept::solve(
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1000.0, 0.0, 0.0, 2000.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0, 1000.0, 8.0, 0.0, 0.0005, 8.0, 0.35, 0.0, &mut out,
        );
        assert_eq!(k, INTERCEPT_CLOSEST);
        assert_eq!(out[4], 0.0);
    }

    #[test]
    fn the_aimed_point_spins_round_the_centre() {
        let p = Predictor::new(
            DVec3::ZERO,
            DVec3::ZERO,
            DVec3::ZERO,
            DVec3::X,
            DVec3::Z * std::f64::consts::FRAC_PI_2,
            0.0005,
            8.0,
            0.35,
        );
        // A quarter turn about z in a second: +x to +y.
        assert!((p.at(1.0) - DVec3::Y).length() < 1e-9);
    }
}
