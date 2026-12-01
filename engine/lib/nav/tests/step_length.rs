//! Closed-loop checks over the length of a step: the control axes are held for a whole step, so a
//! long one must not make the loops overshoot what they steer to.
//!
//! The ship model integrates as the physics engine does: the damping is implicit, and a step runs
//! in equal substeps. An explicit model would go unstable on the angular drag alone at the steps
//! checked here.

use glam::{DQuat, DVec3};
use nav::{AXIS_COUNT, Axis, Behaviour, Body, Frame, Goal, NO_SPEED_CAP, Profile, World};

/// The steps checked, in seconds: a frame at 60 and 20 frames per second, and slow or
/// time-accelerated ones.
const STEPS_S: [f64; 7] = [1.0 / 60.0, 0.05, 0.1, 0.16, 0.25, 0.35, 0.5];
const SUBSTEPS: u32 = 4;
const LINEAR_DRAG: f64 = 2.0;
const ANGULAR_DRAG: f64 = 20.0;
const TOP_SPEED: f64 = 100.0;
const SIDE_THRUST_RATIO: f64 = 0.25;
/// The angular acceleration of each turning axis at full input.
const TURN_ACCELERATION: f64 = 60.0;
const ARRIVAL_RADIUS: f64 = 1.0;
const AGENT_RADIUS: f64 = 0.5;
/// A speed below which a ship counts as at rest.
const REST_SPEED: f64 = 0.5;
const TIME_LIMIT_S: f64 = 90.0;
/// How long a ship that has settled is watched for leaving again.
const SETTLED_WATCH_S: f64 = 30.0;

const PROFILE: Profile = Profile {
    speed_cap: NO_SPEED_CAP,
    linear_drag: LINEAR_DRAG,
    angular_drag: ANGULAR_DRAG,
    accel_forward: TOP_SPEED * LINEAR_DRAG,
    accel_right: TOP_SPEED * LINEAR_DRAG * SIDE_THRUST_RATIO,
    accel_up: TOP_SPEED * LINEAR_DRAG * SIDE_THRUST_RATIO,
    turn_pitch: TURN_ACCELERATION,
    turn_yaw: TURN_ACCELERATION,
    turn_roll: TURN_ACCELERATION,
};

/// The velocity after a step of `dt` under `acceleration` and `drag`, and the distance moved.
fn integrate(velocity: DVec3, acceleration: DVec3, drag: f64, dt: f64) -> (DVec3, DVec3) {
    let substeps = f64::from(SUBSTEPS);
    let gained = acceleration * dt;
    let mean = velocity + gained * ((substeps + 1.0) / (2.0 * substeps));
    let moved = mean * dt / (1.0 + dt / substeps * drag);
    ((velocity + gained) / (1.0 + dt * drag), moved)
}

#[derive(Clone, Copy)]
struct Ship {
    position: DVec3,
    velocity: DVec3,
    orientation: DQuat,
    angular_velocity: DVec3,
    profile: Profile,
}

impl Ship {
    fn at(position: DVec3) -> Self {
        Self {
            position,
            velocity: DVec3::ZERO,
            orientation: DQuat::IDENTITY,
            angular_velocity: DVec3::ZERO,
            profile: PROFILE,
        }
    }

    fn body(&self) -> Body {
        Body {
            position: self.position,
            velocity: self.velocity,
            angular_velocity: self.angular_velocity,
            frame: Frame {
                forward: self.orientation * DVec3::NEG_Z,
                right: self.orientation * DVec3::X,
                up: self.orientation * DVec3::Y,
            },
            radius: AGENT_RADIUS,
        }
    }

    fn apply(&mut self, axes: &[f64], dt: f64) {
        let axis = |which: Axis| axes[which as usize];
        let frame = self.body().frame;
        let profile = self.profile;
        let turn = frame.right * axis(Axis::Pitch) * profile.turn_pitch
            - frame.up * axis(Axis::Yaw) * profile.turn_yaw
            + frame.forward * axis(Axis::Roll) * profile.turn_roll;
        let thrust = frame.forward * axis(Axis::ThrustForward) * profile.accel_forward
            + frame.right * axis(Axis::ThrustRight) * profile.accel_right
            + frame.up * axis(Axis::ThrustUp) * profile.accel_up;

        let (spun, rotation) = integrate(self.angular_velocity, turn, profile.angular_drag, dt);
        self.angular_velocity = spun;
        if rotation.length() > 0.0 {
            self.orientation = (DQuat::from_axis_angle(rotation.normalize(), rotation.length())
                * self.orientation)
                .normalize();
        }
        let (velocity, moved) = integrate(self.velocity, thrust, profile.linear_drag, dt);
        self.velocity = velocity;
        self.position += moved;
    }
}

/// Flies one ship by `behaviour`, its nose held to `facing` if given, in steps of `dt` for
/// `seconds`, and returns it after each step with the time and whether the world reports it
/// arrived.
fn fly(
    mut ship: Ship,
    behaviour: Behaviour,
    facing: Option<DVec3>,
    dt: f64,
    seconds: f64,
) -> Vec<(f64, Ship, bool)> {
    let mut world = World::new();
    let id = world.add_agent(ship.profile);
    world.set_behaviour(id, Some(behaviour));
    world.set_facing(id, facing);
    let steps = (seconds / dt).ceil() as u32;
    (1..=steps)
        .map(|step| {
            world.set_body(id, ship.body());
            world.step(dt);
            let arrived = world.arrived(id);
            ship.apply(&world.axes()[id.index() * AXIS_COUNT..][..AXIS_COUNT], dt);
            (f64::from(step) * dt, ship, arrived)
        })
        .collect()
}

/// Flies to a resting point and checks that, within the time limit, the ship comes to rest in
/// the arrival radius for good.
fn check_arrival(start: Ship, target: DVec3, dt: f64) {
    let behaviour = Behaviour::Arrive(Goal::fixed(target, ARRIVAL_RADIUS));
    let flight = fly(start, behaviour, None, dt, TIME_LIMIT_S + SETTLED_WATCH_S);
    for (time, ship, _) in flight.iter().filter(|(time, ..)| *time > TIME_LIMIT_S) {
        let off = ship.position.distance(target);
        let speed = ship.velocity.length();
        assert!(
            off <= ARRIVAL_RADIUS && speed <= REST_SPEED,
            "step {dt}: not settled on {target} at {time}, {off} away at speed {speed}"
        );
    }
}

#[test]
fn a_ship_arrives_at_a_point_ahead_at_every_step_length() {
    for dt in STEPS_S {
        check_arrival(Ship::at(DVec3::ZERO), DVec3::new(0.0, 0.0, -500.0), dt);
    }
}

#[test]
fn a_ship_arrives_at_a_point_it_has_to_turn_to_at_every_step_length() {
    for dt in STEPS_S {
        check_arrival(Ship::at(DVec3::ZERO), DVec3::new(200.0, 100.0, 300.0), dt);
    }
}

#[test]
fn a_ship_arrives_at_a_near_point_at_every_step_length() {
    for dt in STEPS_S {
        check_arrival(Ship::at(DVec3::ZERO), DVec3::new(3.0, 2.0, 4.0), dt);
    }
}

#[test]
fn a_ship_that_runs_past_its_goal_comes_back_to_it_at_every_step_length() {
    for dt in STEPS_S {
        let fast = Ship {
            velocity: DVec3::new(10.0, 0.0, -TOP_SPEED),
            ..Ship::at(DVec3::ZERO)
        };
        check_arrival(fast, DVec3::new(0.0, 0.0, -10.0), dt);
    }
}

#[test]
fn a_ship_turns_to_a_point_and_stops_turning_at_every_step_length() {
    /// How far off the point, in radians, a settled nose may be.
    const HEADING_BAND: f64 = 0.05;
    /// A turn rate below which a ship counts as not turning, in radians per second.
    const REST_RATE: f64 = 0.1;
    let point = DVec3::new(100.0, 50.0, 80.0);
    // A drag that damps the turn alone, one that needs the loop's damping too, and none.
    for angular_drag in [ANGULAR_DRAG, 5.0, 0.0] {
        for dt in STEPS_S {
            let ship = Ship {
                angular_velocity: DVec3::new(1.0, -1.0, -3.0),
                profile: Profile {
                    angular_drag,
                    ..PROFILE
                },
                ..Ship::at(DVec3::ZERO)
            };
            let behaviour = Behaviour::hold(&ship.body(), ARRIVAL_RADIUS);
            let seconds = TIME_LIMIT_S + SETTLED_WATCH_S;
            let flight = fly(ship, behaviour, Some(point), dt, seconds);
            for (time, ship, _) in flight.iter().filter(|(time, ..)| *time > TIME_LIMIT_S) {
                let off = ship.body().frame.forward.angle_between(point.normalize());
                let rate = ship.angular_velocity.length();
                assert!(
                    off <= HEADING_BAND && rate <= REST_RATE,
                    "step {dt}, drag {angular_drag}: at {time}, {off} off, turning at {rate}"
                );
            }
        }
    }
}

#[test]
fn a_ship_passes_a_seek_point_at_every_step_length() {
    const PASS_SPEED: f64 = 20.0;
    let target = DVec3::new(100.0, 0.0, -300.0);
    for dt in STEPS_S {
        let behaviour = Behaviour::Seek {
            goal: Goal::fixed(target, ARRIVAL_RADIUS),
            pass_speed: PASS_SPEED,
        };
        let flight = fly(Ship::at(DVec3::ZERO), behaviour, None, dt, TIME_LIMIT_S);
        assert!(
            flight.iter().any(|&(_, _, arrived)| arrived),
            "step {dt}: never passed the point"
        );
    }
}

#[test]
fn a_ship_holds_an_orbit_at_every_step_length() {
    const RADIUS: f64 = 100.0;
    /// How far off the circle, as a share of its radius, the ship may be once it flies it.
    const BAND: f64 = 0.1;
    for dt in STEPS_S {
        let behaviour = Behaviour::Orbit {
            centre: Body::AT_REST,
            radius: RADIUS,
            normal: DVec3::Y,
            arrival_radius: ARRIVAL_RADIUS,
        };
        let start = Ship::at(DVec3::new(2.0 * RADIUS, 20.0, 0.0));
        let flight = fly(start, behaviour, None, dt, TIME_LIMIT_S + SETTLED_WATCH_S);
        for (time, ship, _) in flight.iter().filter(|(time, ..)| *time > TIME_LIMIT_S) {
            let off = (ship.position.length() - RADIUS).abs();
            assert!(off <= BAND * RADIUS, "step {dt}: {off} off at {time}");
            assert!(
                ship.velocity.length() > REST_SPEED,
                "step {dt}: stopped at {time}"
            );
        }
    }
}
