use glam::DVec3;

use crate::agent::{AXIS_COUNT, Axis, Body, DragRate, Frame, Profile};
use crate::behaviour::{TINY_SQ, Wanted};

/// A loop's response per unit of error, per second.
pub(crate) type Gain = f64;

/// Wanted acceleration per unit of velocity error: the velocity loop's gain in a step short enough
/// for it (see `StepGains`).
pub(crate) const VELOCITY_GAIN: Gain = 10.0;
/// The heading error, in radians, at which the turn asks for its full angular acceleration.
const TURN_SATURATION_ANGLE: f64 = 0.5;
/// Upper bound of the turn loop's natural frequency, in radians per second. It keeps the loop
/// stable for turning gear that is much stronger than the drag.
const MAX_TURN_FREQUENCY: f64 = 10.0;
/// Damping ratio of the turn loop, counting the angular drag.
const TURN_DAMPING_RATIO: f64 = 1.0;
/// The roll rate, in radians per second, at which the roll axis reaches full input.
const ROLL_RATE_SPAN: f64 = 1.0;
/// Upper bound of the roll damping, per second: the wanted roll deceleration per unit of roll rate.
/// Without it a body whose roll axis is light (a long thin hull) gets its whole roll torque for a
/// small rate, overshoots within a step and rocks ever harder; like `MAX_TURN_FREQUENCY`, it keeps
/// the loop stable however strong the roll gear is.
const MAX_ROLL_DAMPING: f64 = 10.0;
/// The least length of a wanted up direction across the nose, as a share of its own, for it to set
/// a roll angle: nearer the nose's line the angle is ill-defined and swings with every turn.
const MIN_UP_ACROSS_NOSE: f64 = 0.05;

/// The loop gains of one step. The control axes are held for the whole step, so a loop with a gain
/// above the step's rate (1 / its length) runs past what it steers to, and far enough above it the
/// error grows from step to step. No gain here is above that rate.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct StepGains {
    /// Gain of the velocity loop.
    pub velocity: Gain,
    /// Upper bound of the turn loop's natural frequency, in radians per second.
    turn_frequency: f64,
    /// Upper bound of the gains on a turn rate.
    turn_rate: Gain,
}

impl StepGains {
    /// The gains for a step of `dt` seconds, `dt ≥ 0`. A step of no length limits nothing.
    pub(crate) fn for_step(dt: f64) -> Self {
        let step_rate = if dt > 0.0 { dt.recip() } else { f64::INFINITY };
        Self {
            velocity: VELOCITY_GAIN.min(step_rate),
            turn_frequency: MAX_TURN_FREQUENCY.min(step_rate),
            turn_rate: step_rate,
        }
    }
}

fn clamp_axis(value: f64) -> f64 {
    value.clamp(-1.0, 1.0)
}

/// `value / limit`, or 0 for an axis without authority.
fn fraction_of(value: f64, limit: f64) -> f64 {
    if limit > 0.0 { value / limit } else { 0.0 }
}

/// The acceleration that brings the agent to the wanted velocity: a proportional term on the
/// velocity error, plus the acceleration that holds the wanted velocity against linear drag.
fn wanted_acceleration(body: &Body, profile: &Profile, wanted: &Wanted, gain: Gain) -> DVec3 {
    gain * (wanted.velocity - body.velocity) + profile.linear_drag * wanted.velocity
}

/// Thrust inputs (forward, right, up) that give `acceleration`. When an axis can't give its share,
/// all three are scaled down together, so the agent still accelerates in the wanted direction.
fn thrust_inputs(frame: &Frame, profile: &Profile, acceleration: DVec3) -> [f64; 3] {
    let inputs = [
        fraction_of(acceleration.dot(frame.forward), profile.accel_forward),
        fraction_of(acceleration.dot(frame.right), profile.accel_right),
        fraction_of(acceleration.dot(frame.up), profile.accel_up),
    ];
    let peak = inputs
        .iter()
        .fold(0.0_f64, |peak, input| peak.max(input.abs()));
    // Dividing, not multiplying by the reciprocal, so the peak axis is exactly full.
    inputs.map(|input| input / peak.max(1.0))
}

/// The unit direction the nose points along. While the agent is gaining speed toward its course
/// with more acceleration than the side thrusters give, it is the acceleration, so the main
/// thruster does the work, unless `nose_on_course`. Otherwise it is `facing` when the behaviour
/// gives one, else the course, and strafing and braking do the rest. Zero when there is nothing
/// to aim at.
fn aim_direction(
    profile: &Profile,
    wanted: &Wanted,
    acceleration: DVec3,
    facing: Option<DVec3>,
    nose_on_course: bool,
) -> DVec3 {
    let side_limit = profile.accel_right.min(profile.accel_up);
    let speeding_up = acceleration.dot(wanted.direction) > 0.0;
    if !nose_on_course && speeding_up && acceleration.length_squared() > side_limit * side_limit {
        acceleration.normalize()
    } else {
        facing.unwrap_or(wanted.direction)
    }
}

/// The rotation vector (axis times angle) that brings the nose onto the unit direction `course`.
fn heading_error(frame: &Frame, course: DVec3) -> DVec3 {
    let axis = frame.forward.cross(course);
    let sin_angle = axis.length();
    let angle = sin_angle.atan2(frame.forward.dot(course));
    if sin_angle * sin_angle < TINY_SQ {
        // On course, or exactly reversed: any axis across the nose turns it.
        frame.right * angle
    } else {
        axis * (angle / sin_angle)
    }
}

/// The input of one turning axis: a PD law on the heading error and the measured turn rate, in
/// units of the axis's angular acceleration limit. The stiffness gives the full limit at
/// `TURN_SATURATION_ANGLE`; the damping makes the loop critically damped with the angular drag
/// counted, and is 0 when the drag alone damps it more. Both stay within the step's gains.
fn turn_input(error: f64, rate: f64, limit: f64, angular_drag: DragRate, gains: StepGains) -> f64 {
    if limit <= 0.0 {
        return 0.0;
    }
    let stiffness =
        (limit / TURN_SATURATION_ANGLE).min(gains.turn_frequency * gains.turn_frequency);
    let damping = (2.0 * TURN_DAMPING_RATIO * stiffness.sqrt() - angular_drag)
        .max(0.0)
        .min(gains.turn_rate);
    clamp_axis((stiffness * error - damping * rate) / limit)
}

/// The roll input that stops a roll at `rate` radians per second: full at `ROLL_RATE_SPAN`, or at
/// the larger rate that keeps the damping within `MAX_ROLL_DAMPING` and the gain within the step's.
fn roll_input(rate: f64, limit: f64, gains: StepGains) -> f64 {
    if limit <= 0.0 {
        return 0.0;
    }
    let span = ROLL_RATE_SPAN
        .max(limit / MAX_ROLL_DAMPING)
        .max(limit / gains.turn_rate);
    clamp_axis(-rate / span)
}

/// The roll axis. With an `up` direction that lies across the nose, it turns the body's up onto
/// it, about the nose; otherwise it only stops the roll.
fn roll_axis(body: &Body, profile: &Profile, up: Option<DVec3>, gains: StepGains) -> f64 {
    let frame = &body.frame;
    let rate = body.angular_velocity.dot(frame.forward);
    let across = up.map(|up| up.normalize_or_zero().reject_from_normalized(frame.forward));
    match across {
        Some(want) if want.length_squared() >= MIN_UP_ACROSS_NOSE * MIN_UP_ACROSS_NOSE => {
            let angle = frame
                .up
                .cross(want)
                .dot(frame.forward)
                .atan2(frame.up.dot(want));
            turn_input(angle, rate, profile.turn_roll, profile.angular_drag, gains)
        }
        _ => roll_input(rate, profile.turn_roll, gains),
    }
}

/// The control axes that bring the agent's velocity to the wanted one and turn its nose to the
/// aim direction, within the profile's limits. `up` is the direction the body's up is to roll
/// toward (see `roll_axis`). `facing` is the unit direction the nose is to hold
/// when the agent isn't accelerating toward its course, or always with `nose_on_course` (see
/// `aim_direction`); with no course the agent gets no thrust, but still turns to `facing`. `gains`
/// are those of the step the axes are held for.
pub(crate) fn control(
    body: &Body,
    profile: &Profile,
    wanted: &Wanted,
    facing: Option<DVec3>,
    up: Option<DVec3>,
    nose_on_course: bool,
    gains: StepGains,
) -> [f64; AXIS_COUNT] {
    let mut axes = [0.0; AXIS_COUNT];
    let has_course = wanted.direction.length_squared() >= TINY_SQ;
    if !has_course && facing.is_none() && up.is_none() {
        return axes;
    }
    let frame = &body.frame;
    let acceleration = wanted_acceleration(body, profile, wanted, gains.velocity);

    if has_course {
        let [forward, right, up] = thrust_inputs(frame, profile, acceleration);
        axes[Axis::ThrustForward as usize] = forward;
        axes[Axis::ThrustRight as usize] = right;
        axes[Axis::ThrustUp as usize] = up;
    }

    // Positive pitch turns about the right axis, positive yaw about the down axis and positive
    // roll about the forward axis.
    let error = heading_error(
        frame,
        aim_direction(profile, wanted, acceleration, facing, nose_on_course),
    );
    let rate = body.angular_velocity;
    axes[Axis::Pitch as usize] = turn_input(
        error.dot(frame.right),
        rate.dot(frame.right),
        profile.turn_pitch,
        profile.angular_drag,
        gains,
    );
    axes[Axis::Yaw as usize] = turn_input(
        -error.dot(frame.up),
        -rate.dot(frame.up),
        profile.turn_yaw,
        profile.angular_drag,
        gains,
    );
    axes[Axis::Roll as usize] = roll_axis(body, profile, up, gains);
    axes
}

#[cfg(test)]
mod tests {
    use super::*;

    const PROFILE: Profile = Profile::TEST;

    /// A step short enough for every loop's own gain.
    fn short_step() -> StepGains {
        StepGains::for_step(0.0)
    }

    /// `super::control` without a facing, in a short step: the nose follows the course. It shadows
    /// the glob import so that the tests of that case read plainly.
    fn control(body: &Body, profile: &Profile, wanted: &Wanted) -> [f64; AXIS_COUNT] {
        super::control(body, profile, wanted, None, None, false, short_step())
    }

    /// The roll input of a body at rest that is to roll its up onto `up`.
    fn roll_toward(up: DVec3) -> f64 {
        let body = level_body(DVec3::ZERO);
        roll_axis(&body, &PROFILE, Some(up), short_step())
    }

    #[test]
    fn a_wanted_up_to_the_side_rolls_toward_it() {
        // The nose is along -z, so a positive roll takes the up axis toward +x.
        assert_eq!(roll_toward(DVec3::X), 1.0);
        assert_eq!(roll_toward(DVec3::NEG_X), -1.0);
        assert_eq!(roll_toward(DVec3::Y), 0.0);
        assert_eq!(roll_toward(DVec3::NEG_Y).abs(), 1.0);
    }

    #[test]
    fn a_wanted_up_along_the_nose_only_damps_the_roll() {
        let rolling = Body {
            angular_velocity: DVec3::new(0.0, 0.0, -0.5),
            ..level_body(DVec3::ZERO)
        };
        let damped = roll_axis(&rolling, &PROFILE, None, short_step());
        for up in [DVec3::NEG_Z, DVec3::Z, DVec3::ZERO] {
            assert_eq!(
                roll_axis(&rolling, &PROFILE, Some(up), short_step()),
                damped
            );
        }
    }

    #[test]
    fn a_roll_settles_on_the_wanted_up() {
        const STEP_S: f64 = 1.0 / 60.0;
        let (mut body, mut rate) = (level_body(DVec3::ZERO), 0.0);
        for _ in 0..600 {
            body.angular_velocity = body.frame.forward * rate;
            let input = roll_axis(&body, &PROFILE, Some(DVec3::X), StepGains::for_step(STEP_S));
            rate += (input * PROFILE.turn_roll - PROFILE.angular_drag * rate) * STEP_S;
            let turn = glam::DQuat::from_axis_angle(body.frame.forward, rate * STEP_S);
            body.frame.up = turn * body.frame.up;
            body.frame.right = turn * body.frame.right;
        }
        assert!(body.frame.up.distance(DVec3::X) < 1e-3, "{}", body.frame.up);
        assert!(rate.abs() < 1e-3, "{rate}");
    }

    fn level_body(velocity: DVec3) -> Body {
        Body {
            velocity,
            radius: 1.0,
            ..Body::AT_REST
        }
    }

    fn wanted_toward(direction: DVec3, speed: f64) -> Wanted {
        Wanted {
            velocity: direction * speed,
            direction,
            stops: false,
        }
    }

    fn axis(axes: &[f64; AXIS_COUNT], which: Axis) -> f64 {
        axes[which as usize]
    }

    #[test]
    fn nothing_wanted_gives_no_input() {
        let moving = level_body(DVec3::new(0.0, 0.0, -50.0));
        assert_eq!(control(&moving, &PROFILE, &Wanted::NONE), [0.0; AXIS_COUNT]);
    }

    #[test]
    fn a_course_to_the_right_yaws_right() {
        let axes = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(DVec3::X, 50.0),
        );
        assert_eq!(axis(&axes, Axis::Yaw), 1.0);
        assert_eq!(axis(&axes, Axis::Pitch), 0.0);
    }

    #[test]
    fn a_course_above_pitches_up() {
        let axes = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(DVec3::Y, 50.0),
        );
        assert_eq!(axis(&axes, Axis::Pitch), 1.0);
        assert_eq!(axis(&axes, Axis::Yaw), 0.0);
    }

    #[test]
    fn a_small_heading_error_gives_a_proportional_turn() {
        let angle = 0.1_f64;
        let course = DVec3::new(angle.sin(), 0.0, -angle.cos());
        let axes = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(course, 50.0),
        );
        assert!((axis(&axes, Axis::Yaw) - angle / TURN_SATURATION_ANGLE).abs() < 1e-12);
    }

    #[test]
    fn a_reversed_course_turns_about_the_right_axis() {
        let axes = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(DVec3::Z, 50.0),
        );
        assert_eq!(axis(&axes, Axis::Pitch), 1.0);
        assert_eq!(axis(&axes, Axis::Yaw), 0.0);
    }

    #[test]
    fn a_turn_already_under_way_is_damped() {
        let angle = 0.1_f64;
        let course = DVec3::new(angle.sin(), 0.0, -angle.cos());
        let wanted = wanted_toward(course, 50.0);
        let yaw_with = |rate: f64| {
            // A positive yaw rate is a turn about the down axis.
            let turning = Body {
                angular_velocity: DVec3::new(0.0, -rate, 0.0),
                ..level_body(DVec3::ZERO)
            };
            axis(&control(&turning, &PROFILE, &wanted), Axis::Yaw)
        };
        assert!(yaw_with(0.5) < yaw_with(0.0));
        assert!(yaw_with(2.0) < 0.0, "a fast turn onto the course brakes");
    }

    #[test]
    fn roll_is_damped() {
        let wanted = wanted_toward(DVec3::NEG_Z, 50.0);
        let rolling = Body {
            // About the forward axis (-z) by +0.5 rad/s.
            angular_velocity: DVec3::new(0.0, 0.0, -0.5),
            ..level_body(DVec3::ZERO)
        };
        let axes = control(&rolling, &PROFILE, &wanted);
        assert!((axis(&axes, Axis::Roll) + 0.5 / ROLL_RATE_SPAN).abs() < 1e-12);
        let still = control(&level_body(DVec3::ZERO), &PROFILE, &wanted);
        assert_eq!(axis(&still, Axis::Roll), 0.0);
    }

    #[test]
    fn strong_roll_gear_damps_the_roll_gently_enough_to_stay_stable() {
        // A light roll axis: a thousand units of roll acceleration. Full input for a small roll
        // rate would overshoot within a step; the damping stays at `MAX_ROLL_DAMPING`.
        let strong = Profile {
            turn_roll: 1000.0,
            ..PROFILE
        };
        let rolling = Body {
            angular_velocity: DVec3::new(0.0, 0.0, -0.5),
            ..level_body(DVec3::ZERO)
        };
        let roll = axis(
            &control(&rolling, &strong, &wanted_toward(DVec3::NEG_Z, 1.0)),
            Axis::Roll,
        );
        assert!(
            (roll + 0.5 * MAX_ROLL_DAMPING / 1000.0).abs() < 1e-12,
            "got {roll}"
        );
    }

    #[test]
    fn thrust_forward_is_proportional_then_clamped() {
        // At rest, wanted speed `v` gives (VELOCITY_GAIN + drag) · v of acceleration.
        let speed = 5.0;
        let accel = (VELOCITY_GAIN + PROFILE.linear_drag) * speed;
        let half = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(DVec3::NEG_Z, speed),
        );
        assert!((axis(&half, Axis::ThrustForward) - accel / PROFILE.accel_forward).abs() < 1e-12);

        let full = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(DVec3::NEG_Z, 100.0),
        );
        assert_eq!(axis(&full, Axis::ThrustForward), 1.0);
    }

    #[test]
    fn holding_the_wanted_velocity_thrusts_against_drag() {
        let speed = 50.0;
        let cruising = level_body(DVec3::new(0.0, 0.0, -speed));
        let axes = control(&cruising, &PROFILE, &wanted_toward(DVec3::NEG_Z, speed));
        let hold = PROFILE.linear_drag * speed / PROFILE.accel_forward;
        assert!((axis(&axes, Axis::ThrustForward) - hold).abs() < 1e-12);
        assert_eq!(axis(&axes, Axis::ThrustRight), 0.0);
    }

    #[test]
    fn thrust_off_course_keeps_the_direction_of_the_wanted_acceleration() {
        // Halfway between the nose and the right: both axes are asked for the same acceleration,
        // the weaker side thruster saturates, and the main thruster is scaled to match it.
        let course = DVec3::new(1.0, 0.0, -1.0).normalize();
        let axes = control(
            &level_body(DVec3::ZERO),
            &PROFILE,
            &wanted_toward(course, 50.0),
        );
        assert_eq!(axis(&axes, Axis::ThrustRight), 1.0);
        let forward = axis(&axes, Axis::ThrustForward) * PROFILE.accel_forward;
        let right = axis(&axes, Axis::ThrustRight) * PROFILE.accel_right;
        assert!((forward - right).abs() < 1e-9, "{forward} against {right}");
    }

    #[test]
    fn too_fast_brakes_with_reverse_thrust() {
        let fast = level_body(DVec3::new(0.0, 0.0, -100.0));
        let axes = control(&fast, &PROFILE, &wanted_toward(DVec3::NEG_Z, 20.0));
        assert_eq!(axis(&axes, Axis::ThrustForward), -1.0);
        assert_eq!(axis(&axes, Axis::Yaw), 0.0, "the nose stays on the course");
    }

    #[test]
    fn braking_needs_no_heading() {
        // Tail to the direction of travel: the nose thrusts along +z, which slows the agent.
        let reversed = Body {
            frame: Frame {
                forward: DVec3::Z,
                right: DVec3::NEG_X,
                up: DVec3::Y,
            },
            ..level_body(DVec3::new(0.0, 0.0, -100.0))
        };
        let axes = control(&reversed, &PROFILE, &wanted_toward(DVec3::NEG_Z, 20.0));
        assert_eq!(axis(&axes, Axis::ThrustForward), 1.0);
    }

    #[test]
    fn sideways_drift_is_cancelled_by_strafing() {
        let drifting = level_body(DVec3::new(10.0, -10.0, -50.0));
        let axes = control(&drifting, &PROFILE, &wanted_toward(DVec3::NEG_Z, 50.0));
        assert_eq!(axis(&axes, Axis::ThrustRight), -1.0);
        assert_eq!(axis(&axes, Axis::ThrustUp), 1.0);
    }

    #[test]
    fn an_axis_without_authority_gets_no_input() {
        let weak = Profile {
            accel_right: 0.0,
            turn_yaw: 0.0,
            turn_roll: 0.0,
            ..PROFILE
        };
        let rolling = Body {
            angular_velocity: DVec3::new(0.0, 0.0, -1.0),
            ..level_body(DVec3::ZERO)
        };
        let axes = control(&rolling, &weak, &wanted_toward(DVec3::X, 50.0));
        assert_eq!(axis(&axes, Axis::ThrustRight), 0.0);
        assert_eq!(axis(&axes, Axis::Yaw), 0.0);
        assert_eq!(axis(&axes, Axis::Roll), 0.0);
    }

    /// The yaw input of a body at rest that faces -z, with a course 90° to its right at `speed`
    /// and the given facing: the sign says which of the two the nose turns to.
    fn yaw_toward_facing(speed: f64, facing: Option<DVec3>) -> f64 {
        let wanted = wanted_toward(DVec3::X, speed);
        let body = level_body(DVec3::ZERO);
        let axes = super::control(&body, &PROFILE, &wanted, facing, None, false, short_step());
        axis(&axes, Axis::Yaw)
    }

    #[test]
    fn a_facing_replaces_the_course_as_the_aim_when_the_agent_is_not_speeding_up() {
        // A slow course: the wanted acceleration is within what the side thrusters give.
        let slow = 0.5;
        assert_eq!(
            yaw_toward_facing(slow, None),
            1.0,
            "the course is to the right"
        );
        assert_eq!(yaw_toward_facing(slow, Some(DVec3::NEG_X)), -1.0);
        assert_eq!(
            yaw_toward_facing(slow, Some(DVec3::NEG_Z)),
            0.0,
            "already facing it"
        );
    }

    #[test]
    fn speeding_up_beyond_the_side_thrusters_still_aims_along_the_acceleration() {
        let fast = 50.0;
        assert_eq!(yaw_toward_facing(fast, Some(DVec3::NEG_X)), 1.0);
    }

    #[test]
    fn nose_on_course_keeps_the_nose_on_the_course_while_sliding() {
        // Facing -z on course straight ahead, but sliding fast to the right: the acceleration that
        // cancels the slide points ahead and to the left.
        let sliding = level_body(DVec3::new(100.0, 0.0, 0.0));
        let wanted = wanted_toward(DVec3::NEG_Z, 50.0);
        let swinging = super::control(&sliding, &PROFILE, &wanted, None, None, false, short_step());
        assert!(
            axis(&swinging, Axis::Yaw) < 0.0,
            "by default the nose swings onto the acceleration"
        );
        let on_course = super::control(&sliding, &PROFILE, &wanted, None, None, true, short_step());
        assert_eq!(
            axis(&on_course, Axis::Yaw),
            0.0,
            "the nose stays on the course"
        );
        assert!(
            axis(&on_course, Axis::ThrustRight) < 0.0,
            "the side thrusters take off the slide"
        );
    }

    #[test]
    fn a_facing_turns_the_nose_of_an_agent_without_a_course_and_gives_it_no_thrust() {
        let drifting = level_body(DVec3::new(0.0, 0.0, -5.0));
        let facing = Some(DVec3::X);
        let axes = super::control(
            &drifting,
            &PROFILE,
            &Wanted::NONE,
            facing,
            None,
            false,
            short_step(),
        );
        assert_eq!(axis(&axes, Axis::Yaw), 1.0);
        assert_eq!(axis(&axes, Axis::ThrustForward), 0.0);
        assert_eq!(axis(&axes, Axis::ThrustRight), 0.0);
        assert_eq!(
            control(&drifting, &PROFILE, &Wanted::NONE),
            [0.0; AXIS_COUNT]
        );
    }

    #[test]
    fn a_step_within_a_loops_rate_leaves_its_gain() {
        for dt in [0.0, 1.0 / 144.0, 0.05, 1.0 / VELOCITY_GAIN] {
            let gains = StepGains::for_step(dt);
            assert_eq!(gains.velocity, VELOCITY_GAIN, "{dt}");
            assert_eq!(gains.turn_frequency, MAX_TURN_FREQUENCY, "{dt}");
        }
    }

    #[test]
    fn no_gain_of_a_long_step_is_above_its_rate() {
        let dt = 0.25;
        let gains = StepGains::for_step(dt);
        assert_eq!(gains.velocity, 4.0);
        assert_eq!(gains.turn_frequency, 4.0);
        assert_eq!(gains.turn_rate, 4.0);
    }

    #[test]
    fn a_long_step_asks_for_no_more_than_one_step_needs_to_reach_the_wanted_velocity() {
        let dt = 0.25;
        let speed = 5.0;
        let body = level_body(DVec3::ZERO);
        let wanted = wanted_toward(DVec3::NEG_Z, speed);
        let axes = super::control(
            &body,
            &PROFILE,
            &wanted,
            None,
            None,
            false,
            StepGains::for_step(dt),
        );
        let accel = (speed / dt) + PROFILE.linear_drag * speed;
        let expected = accel / PROFILE.accel_forward;
        assert!((axis(&axes, Axis::ThrustForward) - expected).abs() < 1e-12);
    }

    #[test]
    fn a_long_step_damps_a_turn_and_a_roll_less() {
        // A drag low enough that the turn loop adds damping of its own.
        let loose = Profile {
            angular_drag: 0.0,
            ..PROFILE
        };
        let long = StepGains::for_step(0.5);
        let turning = Body {
            angular_velocity: DVec3::new(0.0, -0.5, -0.5),
            ..level_body(DVec3::ZERO)
        };
        let wanted = wanted_toward(DVec3::NEG_Z, 50.0);
        let short = control(&turning, &loose, &wanted);
        let held = super::control(&turning, &loose, &wanted, None, None, false, long);
        for which in [Axis::Yaw, Axis::Roll] {
            let (short, held) = (axis(&short, which), axis(&held, which));
            assert!(
                held.abs() < short.abs(),
                "{which:?}: {held} against {short}"
            );
            assert!(held * short > 0.0, "{which:?}: still against the rate");
        }
        // One step of the held input takes off no more than the whole roll rate.
        let taken_off = axis(&held, Axis::Roll).abs() * loose.turn_roll * 0.5;
        assert!(taken_off <= 0.5 + 1e-12, "{taken_off}");
    }

    #[test]
    fn every_axis_stays_in_range() {
        let wild = Body {
            angular_velocity: DVec3::new(30.0, -20.0, 10.0),
            ..level_body(DVec3::new(900.0, -400.0, 300.0))
        };
        let axes = control(
            &wild,
            &PROFILE,
            &wanted_toward(DVec3::new(-1.0, 2.0, 3.0).normalize(), 100.0),
        );
        assert!(axes.iter().all(|a| a.abs() <= 1.0), "{axes:?}");
    }
}
